import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";

const api = new URL(process.env.LOCAL_CHAT_API_URL || "http://127.0.0.1:18080");
const senderURL = new URL(process.env.LOCAL_CHAT_SENDER_WS || "ws://127.0.0.1:18082/v1/ws");
const receiverURL = new URL(process.env.LOCAL_CHAT_RECEIVER_WS || senderURL);
const load = process.argv.includes("--load");
const projector = process.env.LOCAL_CHAT_PROJECTOR;
const run = randomBytes(5).toString("hex");
const sockets = [];
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const allowRemote = load && process.env.LOCAL_CHAT_ALLOW_REMOTE === "1";
for (const url of [api, senderURL, receiverURL]) {
  assert.ok(allowRemote || ["127.0.0.1", "localhost", "[::1]"].includes(url.hostname), "Use a local test stack");
}

async function call(path, payload, token) {
  const response = await fetch(new URL("/v1/" + path, api), {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Idempotency-Key": randomUUID(),
      ...(token ? { Authorization: "Bearer " + token } : {}),
    },
    body: JSON.stringify(payload),
    signal: AbortSignal.timeout(15_000),
  });
  const body = await response.json();
  assert.equal(response.status, 200, path + " failed (" + (body.error?.code || response.status) + ")");
  return body;
}

async function createAccount(number) {
  const deviceId = randomUUID();
  const account = await call("account/password/register", {
    username: "ws_" + run + "_" + number,
    password: randomBytes(18).toString("base64url"),
    deviceId,
  });
  await call("profile/update", {
    profile: { displayName: "WS Smoke " + number, age: 25, city: "ws_smoke_" + run },
  }, account.accessToken);
  return { ...account, deviceId };
}

class ChatSocket {
  constructor(url, account) {
    this.socket = new WebSocket(url);
    this.frames = [];
    this.changed = new EventTarget();
    this.closed = "";
    this.socket.addEventListener("open", () => this.send({
      type: "authenticate", token: account.accessToken, device_id: account.deviceId,
    }));
    this.socket.addEventListener("message", ({ data }) => {
      const frame = JSON.parse(data);
      if (this.onFrame) this.onFrame(frame);
      else {
        this.frames.push(frame);
        this.changed.dispatchEvent(new Event("change"));
      }
    });
    this.socket.addEventListener("close", ({ code, reason }) => {
      this.closed = "WebSocket closed (" + code + ") " + reason;
      this.changed.dispatchEvent(new Event("change"));
    });
  }

  consume(handler) {
    this.onFrame = handler;
    for (const frame of this.frames.splice(0)) handler(frame);
  }

  send(frame) {
    this.socket.send(JSON.stringify(frame));
  }

  ack(delivery) {
    assert.match(delivery.delivery_sequence, /^[1-9][0-9]*$/);
    this.send({ type: "ack", delivery_sequence: delivery.delivery_sequence });
  }

  async next(matches, timeout = 20_000, required = true) {
    const deadline = Date.now() + timeout;
    for (;;) {
      const index = this.frames.findIndex(matches);
      if (index >= 0) return this.frames.splice(index, 1)[0];
      assert.equal(this.closed, "");
      const remaining = deadline - Date.now();
      if (remaining <= 0) {
        assert.equal(required, false, "Expected WebSocket frame did not arrive");
        return null;
      }
      await new Promise((resolve) => {
        const notify = () => {
          clearTimeout(timer);
          this.changed.removeEventListener("change", notify);
          resolve();
        };
        const timer = setTimeout(notify, remaining);
        this.changed.addEventListener("change", notify, { once: true });
      });
    }
  }

  async close() {
    if (this.socket.readyState === WebSocket.CLOSED) return;
    const closed = new Promise((resolve) => this.socket.addEventListener("close", resolve, { once: true }));
    this.socket.close();
    await closed;
  }
}

async function connect(url, account) {
  const connection = new ChatSocket(url, account);
  sockets.push(connection);
  await connection.next((frame) => frame.type === "authenticated");
  return connection;
}

function sendTextCommand(connection, requestId, payload, idempotencyKey) {
  connection.send({
    type: "command", operation: "chat.send", request_id: requestId,
    idempotency_key: idempotencyKey, payload,
  });
}

async function sendText(connection, payload, idempotencyKey) {
  const requestID = randomUUID();
  sendTextCommand(connection, requestID, payload, idempotencyKey);
  const response = await connection.next((frame) => frame.type === "result" && frame.request_id === requestID);
  assert.equal(response.status, 200, JSON.stringify(response.body?.error || response.error));
  assert.ok(response.body.acceptedMessage.messageId);
  return response.body.acceptedMessage;
}

function deliveryOf(message) {
  return (frame) => frame.type === "chat.message" && frame.message?.messageId === message.messageId;
}

async function awaitPeerSequence(account, conversationId, field, sequence) {
  const deadline = Date.now() + 15_000;
  do {
    const result = await call("inbox/conversations", {}, account.accessToken);
    const row = result.conversations?.find((entry) => entry.conversationId === conversationId);
    if (BigInt(row?.[field] ?? 0) >= BigInt(sequence)) return;
    await wait(250);
  } while (Date.now() < deadline);
  throw new Error(field + " was not persisted");
}

function docker(...args) {
  return execFileSync("docker", args, { encoding: "utf8", timeout: 20_000 }).trim();
}

async function createMatchedPair(index) {
  const [sender, recipient] = await Promise.all([createAccount(index * 2 + 1), createAccount(index * 2 + 2)]);
  await call("interaction/like", { targetUserId: recipient.userId }, sender.accessToken);
  const match = await call("interaction/like", { targetUserId: sender.userId }, recipient.accessToken);
  assert.ok(match.matched && match.conversationId);
  const conversationId = match.conversationId;
  const [sendSocket, recvSocket] = await Promise.all([connect(senderURL, sender), connect(receiverURL, recipient)]);
  return { sender, recipient, conversationId, sendSocket, recvSocket };
}

function loadSetting(name, fallback) {
  const value = Number(process.env[name] ?? fallback);
  assert.ok(Number.isSafeInteger(value) && value > 0, name + " must be a positive integer");
  return value;
}

function percentiles(values) {
  if (values.length === 0) return { p95: null, p99: null };
  values.sort((a, b) => a - b);
  const rank = (fraction) => Number(values[Math.ceil(values.length * fraction) - 1].toFixed(1));
  return { p95: rank(0.95), p99: rank(0.99) };
}

async function runLoad() {
  const pairCount = loadSetting("LOCAL_CHAT_LOAD_PAIRS", 4);
  const duration = loadSetting("LOCAL_CHAT_LOAD_SECONDS", 10);
  const rate = loadSetting("LOCAL_CHAT_LOAD_RATE", 4);
  const target = rate * duration;
  assert.ok(Number.isSafeInteger(target), "Load sample count is outside the supported range");
  console.log("Preparing " + pairCount + " matched account pairs.");

  const pairs = [];
  for (let i = 0; i < pairCount; i += 4) {
    const count = Math.min(4, pairCount - i);
    const batch = await Promise.all(Array.from({ length: count }, (_, j) => createMatchedPair(i + j)));
    pairs.push(...batch);
  }

  const requests = new Map();
  const samples = new Map();
  const statuses = new Map();
  let duplicateDeliveries = 0;
  let invalidDeliveries = 0;
  let inFlight = 0;
  let pendingDelivery = 0;

  for (const pair of pairs) {
    pair.inFlight = 0;
    pair.sequences = new Set();
    pair.sendSocket.consume((frame) => {
      if (frame.type === "chat.message" && frame.delivery_sequence) pair.sendSocket.ack(frame);
      if (frame.type !== "result") return;
      const sample = requests.get(frame.request_id);
      if (!sample) return;
      requests.delete(frame.request_id);
      inFlight--;
      pair.inFlight--;
      if (frame.status === 200 && frame.body?.acceptedMessage?.messageId) {
        sample.result = frame.body.acceptedMessage;
        sample.acceptedAt = performance.now();
        if (!sample.message) pendingDelivery++;
      } else {
        const status = frame.status || 0;
        statuses.set(status, (statuses.get(status) || 0) + 1);
      }
    });
    pair.recvSocket.consume((frame) => {
      if (frame.type !== "chat.message") return;
      const message = frame.message;
      const sample = samples.get(message?.clientMessageId);
      if (!sample || message.conversationId !== pair.conversationId ||
          !message.messageId || !/^[1-9][0-9]*$/.test(message.sequence)) {
        invalidDeliveries++;
        return;
      }
      pair.recvSocket.ack(frame);
      if (sample.message) {
        duplicateDeliveries++;
        if (sample.message.messageId !== message.messageId || sample.message.sequence !== message.sequence) {
          invalidDeliveries++;
        }
        return;
      }
      if (pair.sequences.has(message.sequence)) invalidDeliveries++;
      pair.sequences.add(message.sequence);
      sample.message = message;
      sample.visibleAt = performance.now();
      if (sample.result) pendingDelivery--;
    });
  }

  const started = performance.now();
  const deadline = started + duration * 1000;
  for (let index = 0; index < target; index++) {
    const delay = started + index * 1000 / rate - performance.now();
    if (delay > 0) await wait(delay);
    if (performance.now() >= deadline) break;
    const pair = pairs[index % pairCount];
    if (pair.sendSocket.closed || pair.inFlight >= 8) continue;
    const clientMessageId = randomUUID();
    const requestId = randomUUID();
    const sample = { sentAt: performance.now() };
    samples.set(clientMessageId, sample);
    requests.set(requestId, sample);
    inFlight++;
    pair.inFlight++;
    sendTextCommand(pair.sendSocket, requestId, {
      conversationId: pair.conversationId, clientMessageId, content: { text: "WS load probe" },
    }, clientMessageId);
  }
  await wait(Math.max(0, deadline - performance.now()));
  const drainDeadline = performance.now() + 15_000;
  while ((inFlight > 0 || pendingDelivery > 0) && performance.now() < drainDeadline) await wait(50);

  const accepted = [...samples.values()].filter((sample) => sample.result);
  const observed = accepted.filter((sample) => sample.message);
  for (const sample of observed) {
    if (sample.message.messageId !== sample.result.messageId || sample.message.sequence !== sample.result.sequence) {
      invalidDeliveries++;
    }
  }
  const gapCount = pairs.reduce((total, pair) => {
    let highest = 0n;
    for (const value of pair.sequences) {
      if (BigInt(value) > highest) highest = BigInt(value);
    }
    return total + highest - BigInt(pair.sequences.size);
  }, 0n);
  const summary = {
    pairs: pairCount, durationSeconds: duration, targetPerSecond: rate,
    scheduled: target, sent: samples.size, skipped: target - samples.size,
    accepted: accepted.length, observed: observed.length,
    observedWithoutAcceptance: [...samples.values()].filter((sample) => sample.message && !sample.result).length,
    unobserved: accepted.length - observed.length,
    duplicateDeliveries, sequenceGaps: gapCount.toString(), invalidDeliveries,
    noResponse: inFlight, rejectedByStatus: Object.fromEntries(statuses),
    acceptedPerSecond: Number((accepted.filter((sample) => sample.acceptedAt <= deadline).length / duration).toFixed(2)),
    acceptedLatencyMs: percentiles(accepted.map((sample) => sample.acceptedAt - sample.sentAt)),
    visibleLatencyMs: percentiles(observed.map((sample) => sample.visibleAt - sample.sentAt)),
  };
  console.log(JSON.stringify(summary, null, 2));
  if (summary.skipped || summary.accepted !== summary.sent || summary.unobserved || gapCount || invalidDeliveries) {
    process.exitCode = 1;
  }
}

let restoreProjector = false;
async function runSmoke() {
  const { sender, recipient, conversationId, sendSocket, recvSocket } = await createMatchedPair(0);
  const admirer = await createAccount(3);
  await call("interaction/like", { targetUserId: sender.userId }, admirer.accessToken);
  const unmatchedInbox = await call("inbox/conversations", {}, admirer.accessToken);
  assert.deepEqual(unmatchedInbox.conversations ?? [], []);
  const matchedInbox = await call("inbox/conversations", {}, sender.accessToken);
  assert.deepEqual(matchedInbox.conversations.map((row) => row.conversationId), [conversationId]);

  if (projector) {
    assert.match(projector, /^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/);
    const state = docker("inspect", "--format",
      '{{index .Config.Labels "com.docker.compose.service"}} {{.State.Running}}', projector);
    assert.equal(state, "chat-projector true", "Use a running local chat-projector container");
    restoreProjector = true;
    docker("stop", "--timeout", "5", projector);
  }

  const payload = { conversationId, clientMessageId: randomUUID(), content: { text: "durable WS " + run } };
  const key = randomUUID();
  const accepted = await sendText(sendSocket, payload, key);
  const isDelivery = deliveryOf(accepted);

  if (projector) {
    assert.equal(await recvSocket.next(isDelivery, 700, false), null);
    docker("start", projector);
    restoreProjector = false;
    console.log("Accepted the message with chat-projector stopped and restarted it.");
  }

  const received = await recvSocket.next(isDelivery, 45_000);
  assert.deepEqual(received.message, accepted);
  const retransmitted = await recvSocket.next(isDelivery, 12_000);
  assert.equal(retransmitted.delivery_sequence, received.delivery_sequence);

  await recvSocket.close();
  const resumed = await connect(receiverURL, recipient);
  const replay = await resumed.next(isDelivery);
  assert.equal(replay.delivery_sequence, received.delivery_sequence);
  resumed.ack(replay);
  await awaitPeerSequence(sender, conversationId, "peerDeliveredSequence", accepted.sequence);
  await resumed.close();

  const afterAck = await connect(receiverURL, recipient);
  assert.equal(await afterAck.next(isDelivery, 1200, false), null);

  const retried = await sendText(sendSocket, payload, key);
  assert.deepEqual(retried, accepted);
  assert.equal(await afterAck.next(isDelivery, 1200, false), null);
  const history = await call("inbox/messages", { conversationId, afterSequence: "0" }, recipient.accessToken);
  assert.deepEqual(history.messages, [accepted]);

  await call("inbox/read", { conversationId, readSequence: accepted.sequence }, recipient.accessToken);
  await awaitPeerSequence(sender, conversationId, "peerReadSequence", accepted.sequence);
  console.log("PASS WebSocket push, missing-ACK retransmission, reconnect replay, durable ACK, duplicate send and read receipt.");
}

try {
  if (load) await runLoad();
  else await runSmoke();
} finally {
  try {
    if (restoreProjector) docker("start", projector);
  } finally {
    await Promise.all(sockets.map((socket) => socket.close()));
  }
}
