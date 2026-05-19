#!/usr/bin/env node
import { spawn } from "node:child_process";
import { chmod, mkdir, mkdtemp, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import process from "node:process";

const tempDir = await mkdtemp(join(tmpdir(), "thisthat-mcp-launch-fail-"));
const fakeOpenPath = join(tempDir, "fake-open-fail.sh");
const fakeAppParent = join(tempDir, "buyer@example.com");
const fakeAppPath = join(fakeAppParent, "4111111111111111-ThisThat.app");
await writeFile(fakeOpenPath, "#!/bin/sh\nexit 42\n");
await chmod(fakeOpenPath, 0o755);
await mkdir(fakeAppParent);
await mkdir(join(fakeAppPath, "Contents/MacOS"), { recursive: true });
await writeFile(join(fakeAppPath, "Contents/Info.plist"), "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict></dict></plist>");

const child = spawn(process.execPath, ["./thisthat-mcp.mjs"], {
  cwd: new URL(".", import.meta.url),
  env: {
    ...process.env,
    THISTHAT_OPEN_BIN: fakeOpenPath,
    THISTHAT_APP_PATH: fakeAppPath,
    THISTHAT_START_TIMEOUT_MS: "100",
    THISTHAT_BRIDGE_PORT: "9"
  },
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
    const header = buffer.subarray(0, headerEnd).toString("utf8");
    const length = Number(header.split(/\r?\n/).find((line) => line.toLowerCase().startsWith("content-length:"))?.split(":").slice(1).join(":").trim());
    const bodyStart = headerEnd + 4;
    const bodyEnd = bodyStart + length;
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

try {
  await request("initialize", { protocolVersion: "2025-06-18" });
  const invalidPathResponse = await request("tools/call", {
    name: "launch_companion",
    arguments: { app_path: "/tmp/DefinitelyMissingThisThat.app", timeout_ms: 100 }
  });
  if (invalidPathResponse.result?.isError !== true) {
    throw new Error("launch_companion did not return an MCP error for a missing app_path");
  }
  const invalidPathPayload = JSON.parse(invalidPathResponse.result.content.find((item) => item.type === "text").text);
  if (invalidPathPayload.error !== "invalid_app_path") {
    throw new Error(`Expected invalid_app_path, got ${invalidPathPayload.error ?? "missing"}`);
  }
  if (!invalidPathPayload.guidance?.some?.((line) => line.includes("absolute path to an existing signed ThisThat app"))) {
    throw new Error("invalid app path did not include signed app path guidance");
  }
  if (invalidPathPayload.recovery?.next_tool !== "codex_readiness") {
    throw new Error("invalid app path did not include codex_readiness recovery context");
  }
  if (!invalidPathPayload.recovery?.checklist?.some?.((step) => step.tool === "launch_companion")) {
    throw new Error("invalid app path did not include retry launch recovery step");
  }
  if (!invalidPathPayload.recommended_next_steps?.some?.((step) => step.tool === "codex_readiness")) {
    throw new Error("invalid app path did not expose executable recommended recovery steps");
  }

  const response = await request("tools/call", {
    name: "launch_companion",
    arguments: { app_path: fakeAppPath, timeout_ms: 100 }
  });

  if (response.result?.isError !== true) {
    throw new Error("launch_companion did not return an MCP error for a failed app launch");
  }

  const payload = JSON.parse(response.result.content.find((item) => item.type === "text").text);
  if (payload.error !== "companion_launch_failed") {
    throw new Error(`Expected companion_launch_failed, got ${payload.error ?? "missing"}`);
  }
  if (payload.launch?.ok !== false || payload.launch?.exit_code !== 42) {
    throw new Error("launch_companion did not preserve failed open exit code");
  }
  if (!payload.guidance?.some?.((line) => line.includes("THISTHAT_APP_PATH"))) {
    throw new Error("launch failure did not include app-path guidance");
  }
  if (payload.recovery?.launch?.open_bin !== fakeOpenPath) {
    throw new Error("launch failure did not preserve the open binary in recovery context");
  }
  if (payload.recovery?.launch?.app_path !== fakeAppPath) {
    throw new Error("launch failure did not preserve app_path in recovery context");
  }
  const launchRecoveryTools = payload.recovery?.checklist?.map?.((step) => step.tool).filter(Boolean) ?? [];
  if (!launchRecoveryTools.includes("codex_readiness") || !launchRecoveryTools.includes("permission_preflight")) {
    throw new Error("launch failure did not include readiness and permission recovery tools");
  }
  const launchRecommendedTools = payload.recommended_next_steps?.map?.((step) => step.tool).filter(Boolean) ?? [];
  if (!launchRecommendedTools.includes("codex_readiness") || !launchRecommendedTools.includes("permission_preflight")) {
    throw new Error("launch failure did not expose machine-readable recommended_next_steps");
  }

  const bridgeHealthResponse = await request("tools/call", {
    name: "bridge_health",
    arguments: {}
  });
  if (bridgeHealthResponse.result?.isError !== true) {
    throw new Error("bridge_health did not return an MCP error when the companion bridge was unavailable");
  }
  const bridgeHealthPayload = JSON.parse(bridgeHealthResponse.result.content.find((item) => item.type === "text").text);
  if (bridgeHealthPayload.error !== "companion_launch_failed") {
    throw new Error(`Expected companion_launch_failed from automatic recovery, got ${bridgeHealthPayload.error ?? "missing"}`);
  }
  if (!bridgeHealthPayload.guidance?.some?.((line) => line.includes("THISTHAT_APP_PATH"))) {
    throw new Error("automatic launch failure did not include app-path recovery guidance");
  }
  if (bridgeHealthPayload.bridge?.port !== 9) {
    throw new Error("automatic launch failure did not preserve bridge connection metadata");
  }
  if (bridgeHealthPayload.recovery?.next_tool !== "codex_readiness") {
    throw new Error("automatic launch failure did not include machine-readable readiness recovery");
  }
  if (bridgeHealthPayload.recovery?.bridge?.port !== 9) {
    throw new Error("automatic launch failure recovery did not preserve bridge port");
  }
  if (bridgeHealthPayload.recovery?.launch?.app_path !== fakeAppPath) {
    throw new Error("automatic launch failure recovery did not preserve machine-readable app_path");
  }
  if (bridgeHealthPayload.message?.includes?.("buyer@example.com") || bridgeHealthPayload.message?.includes?.("4111111111111111")) {
    throw new Error("automatic launch failure message leaked sensitive app_path fragments");
  }
  if (!bridgeHealthPayload.message?.includes?.("[redacted-email]") || !bridgeHealthPayload.message?.includes?.("[redacted-card]")) {
    throw new Error("automatic launch failure message did not redact sensitive app_path fragments");
  }
  if (!bridgeHealthPayload.recovery?.checklist?.some?.((step) => step.command?.includes("install-thisthat-mcp.sh --force --app-path"))) {
    throw new Error("automatic launch failure did not include MCP reinstall recovery command");
  }
  if (!bridgeHealthPayload.recommended_next_steps?.some?.((step) => step.tool === "launch_companion")) {
    throw new Error("automatic launch failure did not expose executable launch recovery step");
  }

  console.log(JSON.stringify({
    ok: true,
    invalid_path_error: invalidPathPayload.error,
    launch_failure_error: payload.error,
    automatic_recovery_error: bridgeHealthPayload.error,
    exit_code: payload.launch.exit_code,
    recovery_next_tool: payload.recovery.next_tool
  }, null, 2));
} finally {
  child.kill();
}
