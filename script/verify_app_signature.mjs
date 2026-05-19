#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import { join, resolve } from "node:path";
import process from "node:process";

const appPath = resolve(process.argv[2] ?? "build/DerivedData/Build/Products/Debug/ThisThat.app");
const expectedBundleId = process.env.THISTHAT_EXPECTED_BUNDLE_ID ?? "com.milindsoni.thisthat";
const allowAdHocLocalSigning = process.env.THISTHAT_ALLOW_ADHOC_SIGNING === "1";

function run(command, args) {
  const result = spawnSync(command, args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
  return {
    ok: result.status === 0,
    stdout: result.stdout ?? "",
    stderr: result.stderr ?? result.error?.message ?? ""
  };
}

function plistValue(path, key) {
  const result = run("/usr/bin/plutil", ["-extract", key, "raw", path]);
  return result.ok ? result.stdout.trim() : null;
}

function entitlementsText(path) {
  const result = run("/usr/bin/codesign", ["-d", "--entitlements", ":-", path]);
  return `${result.stdout}\n${result.stderr}`;
}

function entitlementEnabled(xml, key) {
  const escapedKey = key.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  return new RegExp(`<key>\\s*${escapedKey}\\s*</key>\\s*<true\\s*/>`, "m").test(xml);
}

function entitlementPresent(xml, value) {
  return xml.includes(value);
}

const infoPlist = join(appPath, "Contents", "Info.plist");
const executableName = existsSync(infoPlist) ? plistValue(infoPlist, "CFBundleExecutable") : null;
const executablePath = executableName ? join(appPath, "Contents", "MacOS", executableName) : null;
const bundleId = existsSync(infoPlist) ? plistValue(infoPlist, "CFBundleIdentifier") : null;
const screenCaptureUsage = existsSync(infoPlist) ? plistValue(infoPlist, "NSScreenCaptureUsageDescription") : null;
const microphoneUsage = existsSync(infoPlist) ? plistValue(infoPlist, "NSMicrophoneUsageDescription") : null;
const cameraUsage = existsSync(infoPlist) ? plistValue(infoPlist, "NSCameraUsageDescription") : null;

const verifySignature = existsSync(appPath)
  ? run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--verbose=2", appPath])
  : { ok: false, stdout: "", stderr: "App bundle does not exist." };
const signingDetails = existsSync(appPath)
  ? run("/usr/bin/codesign", ["-dvvv", appPath])
  : { ok: false, stdout: "", stderr: "App bundle does not exist." };
const spctl = existsSync(appPath)
  ? run("/usr/sbin/spctl", ["-a", "-vv", appPath])
  : { ok: false, stdout: "", stderr: "App bundle does not exist." };
const entitlements = existsSync(appPath) ? entitlementsText(appPath) : "";

const signingText = `${signingDetails.stdout}\n${signingDetails.stderr}`;
const spctlText = `${spctl.stdout}\n${spctl.stderr}`;
const isAdHocSigned = /flags=.*adhoc/.test(signingText);

const checks = [
  {
    id: "app_bundle_exists",
    ok: existsSync(appPath),
    detail: `App bundle exists at ${appPath}`
  },
  {
    id: "info_plist_exists",
    ok: existsSync(infoPlist),
    detail: "Info.plist exists inside the app bundle."
  },
  {
    id: "bundle_identifier",
    ok: bundleId === expectedBundleId,
    detail: `Bundle id is ${bundleId ?? "missing"}; expected ${expectedBundleId}.`
  },
  {
    id: "executable_exists",
    ok: executablePath ? existsSync(executablePath) : false,
    detail: `Executable is ${executablePath ?? "missing"}.`
  },
  {
    id: "codesign_verify",
    ok: verifySignature.ok,
    detail: verifySignature.ok ? "codesign --verify passed." : verifySignature.stderr.trim()
  },
  {
    id: "hardened_runtime",
    ok: /flags=.*runtime/.test(signingText) || (allowAdHocLocalSigning && isAdHocSigned),
    detail: allowAdHocLocalSigning && isAdHocSigned
      ? "Ad-hoc local build allowed for verification; hardened runtime requires a real signing identity."
      : "codesign details include hardened runtime flag."
  },
  {
    id: "screen_capture_usage_string",
    ok: screenCaptureUsage !== null,
    detail: "Screen capture usage string is present."
  },
  {
    id: "no_microphone_usage_string",
    ok: microphoneUsage === null,
    detail: "Microphone usage string is absent from the Codex-native companion."
  },
  {
    id: "no_camera_usage_string",
    ok: cameraUsage === null,
    detail: "Camera usage string is absent from the Codex-native companion."
  },
  {
    id: "menu_bar_agent",
    ok: plistValue(infoPlist, "LSUIElement") === "true",
    detail: "LSUIElement is true."
  },
  {
    id: "app_sandbox_disabled",
    ok: !entitlementEnabled(entitlements, "com.apple.security.app-sandbox"),
    detail: "App sandbox entitlement is absent or false so the signed companion can own native desktop control."
  },
  {
    id: "no_audio_entitlement",
    ok: !entitlementEnabled(entitlements, "com.apple.security.device.audio-input"),
    detail: "Audio input entitlement is absent."
  },
  {
    id: "no_camera_entitlement",
    ok: !entitlementEnabled(entitlements, "com.apple.security.device.camera"),
    detail: "Camera entitlement is absent."
  },
  {
    id: "network_client_entitlement",
    ok: entitlementEnabled(entitlements, "com.apple.security.network.client"),
    detail: "Network client entitlement is present for local/MCP bridge behavior."
  },
  {
    id: "disable_library_validation",
    ok: entitlementEnabled(entitlements, "com.apple.security.cs.disable-library-validation"),
    detail: "Library validation is disabled so local development signing can load embedded frameworks consistently."
  },
  {
    id: "screencapturekit_picker_exception",
    ok: entitlementPresent(entitlements, "com.apple.screencapturekit.picker"),
    detail: "ScreenCaptureKit picker mach-lookup exception is present for screen-content permission flows."
  }
];

const result = {
  ok: checks.every((check) => check.ok),
  app_path: appPath,
  expected_bundle_id: expectedBundleId,
  bundle_id: bundleId,
  executable: executablePath,
  checks,
  codesign_summary: signingText
    .split(/\r?\n/)
    .filter((line) => /Authority=|TeamIdentifier=|Identifier=|Runtime|flags=/.test(line)),
  spctl_summary: spctlText
    .split(/\r?\n/)
    .filter(Boolean)
    .slice(0, 8)
};

console.log(JSON.stringify(result, null, 2));
process.exitCode = result.ok ? 0 : 1;
