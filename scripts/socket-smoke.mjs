// Node 22+ supplies the browser WebSocket API used by the React Native client.
const socket = new WebSocket(process.env.LOCAL_WS_URL || "ws://127.0.0.1:18082/v1/ws");
const timeout = setTimeout(() => { console.error("WebSocket timed out"); process.exit(1); }, 10000);
const commands = [
  { operation: "chat.send", payload: { conversationId: "local-test" } },
  { operation: "game.create", payload: { conversationId: "local-test", gameKind: "pick-together" } },
];
let completed = 0;
function sendNext() {
  const command = commands[completed];
  socket.send(JSON.stringify({
    ...command, type: "command", request_id: command.operation, idempotency_key: "smoke-" + command.operation,
  }));
}
socket.onopen = () => socket.send(JSON.stringify({ type: "authenticate", token: process.env.LOCAL_TEST_TOKEN }));
socket.onmessage = ({ data }) => {
  const frame = JSON.parse(data);
  if (frame.type === "authenticated" && completed === 0) {
    sendNext();
    return;
  }
  if (frame.type !== "result" || frame.request_id !== commands[completed]?.operation ||
      frame.status !== 501 || frame.body?.error?.code !== "NOT_IMPLEMENTED") {
    socket.close();
    return;
  }
  completed++;
  if (completed === commands.length) socket.close();
  else sendNext();
};
socket.onclose = () => {
  clearTimeout(timeout);
  if (completed === commands.length) console.log("WebSocket authenticated; chat and game commands reached interaction-rpc.");
  else { console.error("WebSocket smoke failed"); process.exitCode = 1; }
};
socket.onerror = () => { console.error("WebSocket connection error"); process.exitCode = 1; };
