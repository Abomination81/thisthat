#!/usr/bin/env node
import { spawn } from "node:child_process";
import process from "node:process";

const child = spawn(process.execPath, ["./thisthat-mcp.mjs"], {
  cwd: new URL(".", import.meta.url),
  stdio: ["pipe", "pipe", "inherit"]
});

let nextId = 1;
let buffer = Buffer.alloc(0);
const pending = new Map();

child.stdout.on("data", (chunk) => {
  buffer = Buffer.concat([buffer, chunk]);
  while (true) {
    const headerEnd = buffer.indexOf("\r\n\r\n");
    if (headerEnd === -1) return;

    const headerText = buffer.subarray(0, headerEnd).toString("utf8");
    const contentLength = Number(
      headerText
        .split(/\r?\n/)
        .find((line) => line.toLowerCase().startsWith("content-length:"))
        ?.split(":")
        .slice(1)
        .join(":")
        .trim()
    );
    const bodyStart = headerEnd + 4;
    const bodyEnd = bodyStart + contentLength;
    if (buffer.length < bodyEnd) return;

    const message = JSON.parse(buffer.subarray(bodyStart, bodyEnd).toString("utf8"));
    buffer = buffer.subarray(bodyEnd);
    const resolver = pending.get(message.id);
    if (resolver) {
      pending.delete(message.id);
      resolver(message);
    }
  }
});

function request(method, params = {}) {
  const id = nextId++;
  const body = JSON.stringify({ jsonrpc: "2.0", id, method, params });
  child.stdin.write(`Content-Length: ${Buffer.byteLength(body, "utf8")}\r\n\r\n${body}`);
  return new Promise((resolve) => pending.set(id, resolve));
}

const init = await request("initialize", {
  protocolVersion: "2025-06-18",
  capabilities: {},
  clientInfo: { name: "smoke", version: "0.1.0" }
});
const list = await request("tools/list");

if (!init.result?.serverInfo?.name) throw new Error("initialize failed");
if (!Array.isArray(list.result?.tools) || list.result.tools.length < 4) {
  throw new Error("tools/list returned too few tools");
}

console.log(JSON.stringify({
  ok: true,
  server: init.result.serverInfo,
  tool_count: list.result.tools.length,
  tools: list.result.tools.map((tool) => tool.name)
}, null, 2));

child.kill();
