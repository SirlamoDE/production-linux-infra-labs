const http = require("node:http");

const PORT = Number(process.env.PORT || 8000);
const HOST = "127.0.0.1";

const server = http.createServer((req, res) => {
  console.log(`${new Date().toISOString()} ${req.method} ${req.url} pid=${process.pid}`);
  if (req.url === "/healthz") {
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ status: "ok", pid: process.pid }));
    return;
  }
  res.writeHead(200, { "Content-Type": "application/json" });
  res.end(JSON.stringify({ service: "devops-api", message: "Running under systemd" }));
});

server.listen(PORT, HOST, () => {
  console.log(`devops-api listening on http://${HOST}:${PORT} (pid=${process.pid})`);
});
