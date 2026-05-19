#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import { join, resolve } from "node:path";
import process from "node:process";

const rootDir = resolve(new URL("..", import.meta.url).pathname);
const appPath = resolve(process.env.THISTHAT_APP_PATH ?? process.argv[2] ?? join(rootDir, "build/DerivedData/Build/Products/Debug/ThisThat.app"));
const codexConfig = process.env.CODEX_CONFIG ?? join(process.env.CODEX_HOME ?? join(process.env.HOME ?? "", ".codex"), "config.toml");
const expectedXcodeDeveloperDir = "/Applications/Xcode.app/Contents/Developer";

function command(commandPath, args) {
  const result = spawnSync(commandPath, args, { cwd: rootDir, encoding: "utf8" });
  return {
    ok: result.status === 0,
    status: result.status,
    stdout: result.stdout?.trim() ?? "",
    stderr: result.stderr?.trim() ?? ""
  };
}

const developerDir = command("/usr/bin/xcode-select", ["-p"]);
const nodeSyntax = command(process.execPath, ["--check", join(rootDir, "mcp/thisthat-mcp.mjs")]);
const installVerify = existsSync(codexConfig)
  ? command(process.execPath, [join(rootDir, "mcp/verify-codex-install.mjs")])
  : { ok: false, status: null, stdout: "", stderr: "Codex config not found" };
const signature = existsSync(appPath)
  ? command(process.execPath, [join(rootDir, "script/verify_app_signature.mjs"), appPath])
  : { ok: false, status: null, stdout: "", stderr: "ThisThat.app not built" };

const report = {
  ok: nodeSyntax.ok && installVerify.ok && existsSync(appPath),
  app_path: appPath,
  codex_config: codexConfig,
  full_xcode_installed: existsSync(expectedXcodeDeveloperDir),
  full_xcode_selected: developerDir.stdout === expectedXcodeDeveloperDir,
  checks: {
    node_syntax: nodeSyntax,
    installed_mcp_config: installVerify,
    app_signature: signature
  },
  next_steps: []
};

if (!report.full_xcode_installed) {
  report.next_steps.push("Install full Xcode.");
} else if (!report.full_xcode_selected) {
  report.next_steps.push("Run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer");
}
if (!existsSync(appPath)) {
  report.next_steps.push("Build ThisThat.app with: xcodebuild -project thisthat-macos.xcodeproj -scheme thisthat-macos -configuration Debug -derivedDataPath build/DerivedData build");
}
if (!installVerify.ok) {
  report.next_steps.push("Reinstall the MCP with: ./scripts/install-thisthat-mcp.sh --force --app-path \"$PWD/build/DerivedData/Build/Products/Debug/ThisThat.app\"");
}

console.log(JSON.stringify(report, null, 2));
process.exit(report.ok ? 0 : 1);
