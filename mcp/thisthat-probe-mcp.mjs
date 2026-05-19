#!/usr/bin/env node
import { readFile } from "node:fs/promises";
import { resolve } from "node:path";
import process from "node:process";

let input = Buffer.alloc(0);

const tools = [
  {
    name: "thisthat_probe",
    description: "Minimal ThisThat MCP registration probe. Use this only to confirm Codex Desktop can launch and index the local ThisThat MCP server.",
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false
    }
  },
  {
    name: "thisthat_probe_config",
    description: "Report the ThisThat probe process path, Codex config path, app path environment, and whether the full ThisThat MCP binary exists.",
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false
    }
  }
];

function send(id, result) {
  const body = JSON.stringify({ jsonrpc: "2.0", id, result });
  process.stdout.write(`Content-Length: ${Buffer.byteLength(body, "utf8")}\r\n\r\n${body}`);
}

function sendError(id, code, message) {
  const body = JSON.stringify({ jsonrpc: "2.0", id, error: { code, message } });
  process.stdout.write(`Content-Length: ${Buffer.byteLength(body, "utf8")}\r\n\r\n${body}`);
}

async function fullServerReadable() {
  try {
    await readFile(resolve(new URL(".", import.meta.url).pathname, "thisthat-mcp.mjs"), "utf8");
    return true;
  } catch {
    return false;
  }
}

async function callTool(name) {
  if (name === "thisthat_probe") {
    return {
      content: [
        {
          type: "text",
          text: JSON.stringify({
            ok: true,
            server: "thisthat_probe",
            message: "Codex Desktop launched and indexed the minimal ThisThat MCP probe."
          }, null, 2)
        }
      ]
    };
  }

  if (name === "thisthat_probe_config") {
    return {
      content: [
        {
          type: "text",
          text: JSON.stringify({
            ok: true,
            exec_path: process.execPath,
            script_path: new URL(import.meta.url).pathname,
            cwd: process.cwd(),
            codex_config: process.env.CODEX_CONFIG ?? `${process.env.HOME}/.codex/config.toml`,
            thisthat_app_path: process.env.THISTHAT_APP_PATH ?? null,
            thisthat_bundle_id: process.env.THISTHAT_BUNDLE_ID ?? "com.milindsoni.thisthat",
            full_server_readable: await fullServerReadable()
          }, null, 2)
        }
      ]
    };
  }

  throw new Error(`Unknown probe tool: ${name}`);
}

async function handle(message) {
  if (message.method === "initialize") {
    send(message.id, {
      protocolVersion: message.params?.protocolVersion ?? "2024-11-05",
      capabilities: { tools: {} },
      serverInfo: { name: "thisthat-probe-mcp", version: "0.1.0" }
    });
    return;
  }

  if (message.method === "notifications/initialized") return;

  if (message.method === "tools/list") {
    send(message.id, { tools });
    return;
  }

  if (message.method === "tools/call") {
    try {
      send(message.id, await callTool(message.params?.name));
    } catch (error) {
      sendError(message.id, -32602, error.message);
    }
    return;
  }

  sendError(message.id, -32601, `Method not found: ${message.method}`);
}

function drain() {
  while (true) {
    const headerEnd = input.indexOf("\r\n\r\n");
    if (headerEnd === -1) return;

    const header = input.subarray(0, headerEnd).toString("utf8");
    const match = header.match(/Content-Length:\s*(\d+)/i);
    if (!match) {
      input = input.subarray(headerEnd + 4);
      continue;
    }

    const length = Number(match[1]);
    const bodyStart = headerEnd + 4;
    const bodyEnd = bodyStart + length;
    if (input.length < bodyEnd) return;

    const body = input.subarray(bodyStart, bodyEnd).toString("utf8");
    input = input.subarray(bodyEnd);
    handle(JSON.parse(body)).catch((error) => {
      process.stderr.write(`thisthat probe failed: ${error.stack ?? error.message}\n`);
    });
  }
}

process.stdin.on("data", (chunk) => {
  input = Buffer.concat([input, chunk]);
  drain();
});
