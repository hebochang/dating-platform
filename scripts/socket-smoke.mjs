// Node 22 及以上提供 React Native 客户端使用的浏览器 WebSocket API。
const socket = new WebSocket(process.env.LOCAL_WS_URL || "ws://127.0.0.1:18082/v1/ws");
const timeout = setTimeout(() => { console.error("WebSocket timed out"); process.exit(1); }, 10000);
const chatUnavailable = process.env.LOCAL_EXPECT_CHAT_UNAVAILABLE === "1";
const commands = [
  { operation: "chat.send", payload: { conversationId: "local-test" }, status: chatUnavailable ? 503 : 400, code: chatUnavailable ? "UNAVAILABLE" : "INVALID_REQUEST" },
  { operation: "game.create", payload: { conversationId: "local-test", gameKind: "pick-together" }, status: 501, code: "NOT_IMPLEMENTED" },
];
let completed = 0;
function sendNext() {
  const { operation, payload } = commands[completed];
  socket.send(JSON.stringify({
    operation, payload, type: "command", request_id: operation, idempotency_key: "smoke-" + operation,
  }));
}
socket.onopen = () => socket.send(JSON.stringify({ type: "authenticate", token: process.env.LOCAL_TEST_TOKEN }));
socket.onmessage = ({ data }) => {
  const frame = JSON.parse(data);
  if (frame.type === "authenticated" && completed === 0) {
    sendNext();
    return;
  }
  const command = commands[completed];
  if (frame.type !== "result" || frame.request_id !== command?.operation ||
      frame.status !== command.status || frame.body?.error?.code !== command.code) {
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
