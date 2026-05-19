#!/usr/bin/env node
import { spawn } from "node:child_process";
import process from "node:process";

const child = spawn(process.execPath, ["./thisthat-mcp.mjs"], {
  cwd: new URL(".", import.meta.url),
  stdio: ["pipe", "pipe", "inherit"],
  env: { ...process.env }
});

let nextId = 1;
let buffer = Buffer.alloc(0);
const pending = new Map();
let initialized = false;

child.stdout.on("data", (chunk) => {
  buffer = Buffer.concat([buffer, chunk]);
  while (true) {
    const headerEnd = buffer.indexOf("\r\n\r\n");
    if (headerEnd === -1) return;
    const headerText = buffer.subarray(0, headerEnd).toString("utf8");
    const contentLength = Number(headerText.split(/\r?\n/).find((line) => line.toLowerCase().startsWith("content-length:"))?.split(":").slice(1).join(":").trim());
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

function text(response) {
  const raw = response.result?.content?.find?.((item) => item.type === "text")?.text ?? "{}";
  return JSON.parse(raw);
}

async function tool(name, args = {}) {
  return request("tools/call", { name, arguments: args });
}

try {
  await request("initialize", {
    protocolVersion: "2025-06-18",
    capabilities: {},
    clientInfo: { name: "thisthat-live-visual", version: "0.1.0" }
  });
  initialized = true;

  const list = await request("tools/list");
  const toolNames = list.result?.tools?.map?.((tool) => tool.name) ?? [];
  for (const removed of ["act", "validate_visual_action", "resolve_target", "activate_window"]) {
    if (toolNames.includes(removed)) throw new Error(`removed control tool is still advertised: ${removed}`);
  }

  const health = text(await tool("bridge_health"));
  await tool("open_visual_test_harness", { action: "close" }).catch(() => undefined);
  const harness = text(await tool("open_visual_test_harness", { action: "show" }));
  const windows = text(await tool("list_windows"));
  const visual = text(await tool("visual_grounding_frame", {
    instruction: "Live ThisThat visual-only smoke test for the deterministic harness",
    include_image: true,
    image_format: "png"
  }));

  if (health.ok === false) throw new Error(`bridge health failed: ${health.error ?? "unknown"}`);
  if (harness.ok === false) throw new Error(`visual harness failed: ${harness.error ?? "unknown"}`);
  if (windows.ok === false) throw new Error(`list_windows failed: ${windows.error ?? "unknown"}`);
  if (visual.ok === false || !visual.observation_id) throw new Error(`visual_grounding_frame failed: ${visual.error ?? "missing observation_id"}`);

  console.log(JSON.stringify({
    ok: true,
    tool_count: toolNames.length,
    harness_status: harness.status ?? harness.ok,
    visible_window_count: windows.windows?.length ?? 0,
    observation_id: visual.observation_id,
    image_format: visual.capture_policy?.image_format ?? "unknown"
  }, null, 2));
} finally {
  if (initialized) {
    await tool("open_visual_test_harness", { action: "close" }).catch(() => undefined);
  }
  child.kill();
}
