#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_LIVE="${THISTHAT_RUN_LIVE:-0}"

for arg in "$@"; do
  case "$arg" in
    --live)
      RUN_LIVE=1
      ;;
    --no-live)
      RUN_LIVE=0
      ;;
    *)
      echo "usage: $0 [--live|--no-live]" >&2
      exit 2
      ;;
  esac
done

echo "== Node syntax =="
node --check "$ROOT_DIR/mcp/thisthat-mcp.mjs"
node --check "$ROOT_DIR/mcp/smoke-test.mjs"
node --check "$ROOT_DIR/mcp/tool-surface-test.mjs"
node --check "$ROOT_DIR/mcp/bridge-route-contract-test.mjs"
node --check "$ROOT_DIR/mcp/launch-failure-test.mjs"
node --check "$ROOT_DIR/mcp/verify-codex-install.mjs"
node --check "$ROOT_DIR/script/verify_app_signature.mjs"
node --check "$ROOT_DIR/script/live_readiness_report.mjs"
bash -n "$ROOT_DIR/script/finalize_local_codex_install.sh"
bash -n "$ROOT_DIR/script/open_permission_setup.sh"
bash -n "$ROOT_DIR/script/inspect_tcc_permissions.sh"
xmllint --noout "$ROOT_DIR/thisthat-macos.xcodeproj/xcshareddata/xcschemes/thisthat-macos.xcscheme"

echo "== Script permissions =="
test -x "$ROOT_DIR/script/live_readiness_report.mjs"
test -x "$ROOT_DIR/script/verify_app_signature.mjs"
test -x "$ROOT_DIR/script/finalize_local_codex_install.sh"
test -x "$ROOT_DIR/script/open_permission_setup.sh"
test -x "$ROOT_DIR/script/inspect_tcc_permissions.sh"

echo "== MCP tests =="
npm --prefix "$ROOT_DIR/mcp" test

echo "== Swift parse =="
swiftc -parse "$ROOT_DIR"/ThisThat/*.swift

echo "== Live readiness report =="
THISTHAT_ALLOW_ADHOC_SIGNING=1 node "$ROOT_DIR/script/live_readiness_report.mjs" >/dev/null || true

echo "== Installer dry run =="
TMP_CODEX_HOME="$(mktemp -d)"
TMP_OLD_NODE_BIN="$TMP_CODEX_HOME/old-node-bin"
mkdir -p "$TMP_OLD_NODE_BIN"
cat > "$TMP_OLD_NODE_BIN/node" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-e" ]]; then
  printf '18'
  exit 0
fi
if [[ "${1:-}" == "-v" || "${1:-}" == "--version" ]]; then
  printf 'v18.19.0\n'
  exit 0
fi
exit 99
EOF
chmod +x "$TMP_OLD_NODE_BIN/node"
if PATH="$TMP_OLD_NODE_BIN:$PATH" CODEX_HOME="$TMP_CODEX_HOME/old-node-home" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" >/tmp/thisthat-old-node-install.log 2>&1; then
  echo "installer accepted Node <20 for the MCP runtime" >&2
  exit 1
fi
grep -q 'Node 20+ is required' /tmp/thisthat-old-node-install.log
CODEX_HOME="$TMP_CODEX_HOME" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" >/dev/null
test -s "$TMP_CODEX_HOME/config.toml"
grep -q '^\[mcp_servers\.thisthat\]' "$TMP_CODEX_HOME/config.toml"
grep -q 'thisthat-mcp.mjs' "$TMP_CODEX_HOME/config.toml"
CODEX_HOME="$TMP_CODEX_HOME" npm --prefix "$ROOT_DIR/mcp" run verify:install >/dev/null
CODEX_HOME="$TMP_CODEX_HOME" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" >/tmp/thisthat-existing-install.log
grep -q 'already exists and verifies' /tmp/thisthat-existing-install.log
TMP_CODEX_CONFIG="$TMP_CODEX_HOME/custom-config.toml"
CODEX_CONFIG="$TMP_CODEX_CONFIG" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" >/dev/null
test -s "$TMP_CODEX_CONFIG"
grep -q '^\[mcp_servers\.thisthat\]' "$TMP_CODEX_CONFIG"
CODEX_CONFIG="$TMP_CODEX_CONFIG" npm --prefix "$ROOT_DIR/mcp" run verify:install >/dev/null
TMP_STALE_CONFIG="$TMP_CODEX_HOME/stale-config.toml"
cat > "$TMP_STALE_CONFIG" <<EOF
[mcp_servers.thisthat]
command = "/usr/bin/env"
args = ["node", "/tmp/stale-thisthat-mcp.mjs"]
cwd = "/tmp"
EOF
if CODEX_CONFIG="$TMP_STALE_CONFIG" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" >/tmp/thisthat-stale-install.log 2>&1; then
  echo "installer accepted an existing stale MCP entry without --force" >&2
  exit 1
fi
grep -q 'already exists' /tmp/thisthat-stale-install.log
grep -q 'did not verify' /tmp/thisthat-stale-install.log
CODEX_CONFIG="$TMP_STALE_CONFIG" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" --force >/dev/null
CODEX_CONFIG="$TMP_STALE_CONFIG" npm --prefix "$ROOT_DIR/mcp" run verify:install >/dev/null
if CODEX_HOME="$TMP_CODEX_HOME" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" --force --app-path "$TMP_CODEX_HOME/MissingThisThat.app" >/dev/null 2>&1; then
  echo "installer accepted a missing --app-path without --allow-missing-app-path" >&2
  exit 1
fi
MALFORMED_APP="$TMP_CODEX_HOME/MalformedThisThat.app"
mkdir -p "$MALFORMED_APP"
if CODEX_HOME="$TMP_CODEX_HOME" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" --force --app-path "$MALFORMED_APP" >/tmp/thisthat-malformed-app-install.log 2>&1; then
  echo "installer accepted a malformed .app bundle without Contents/Info.plist and Contents/MacOS" >&2
  exit 1
fi
grep -q 'Contents/Info.plist and Contents/MacOS' /tmp/thisthat-malformed-app-install.log
CODEX_HOME="$TMP_CODEX_HOME" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" --force --allow-missing-app-path --app-path "$TMP_CODEX_HOME/MissingThisThat.app" >/tmp/thisthat-missing-app-install.log
grep -q 'Skipped install verification because --allow-missing-app-path' /tmp/thisthat-missing-app-install.log
FAKE_APP="$TMP_CODEX_HOME/ThisThat.app"
mkdir -p "$FAKE_APP/Contents/MacOS"
printf '%s\n' '<?xml version="1.0"?><plist version="1.0"><dict></dict></plist>' > "$FAKE_APP/Contents/Info.plist"
CODEX_HOME="$TMP_CODEX_HOME" "$ROOT_DIR/scripts/install-thisthat-mcp.sh" --force --app-path "$FAKE_APP" >/dev/null
grep -q 'THISTHAT_APP_PATH[[:space:]]*=' "$TMP_CODEX_HOME/config.toml"
CODEX_HOME="$TMP_CODEX_HOME" npm --prefix "$ROOT_DIR/mcp" run verify:install >/dev/null

echo "== Native build gate =="
if "$ROOT_DIR/script/build_and_run.sh" --verify; then
  echo "native build/run verification passed"
  if [[ "$RUN_LIVE" == "1" ]]; then
    echo "== Live permission gate =="
    if "$ROOT_DIR/script/open_permission_setup.sh" --json-only | node -e '
      let input = "";
      process.stdin.on("data", (chunk) => input += chunk);
      process.stdin.on("end", () => {
        const result = JSON.parse(input);
        const permissions = result.permissions ?? {};
        const ready = permissions.accessibility === true
          && permissions.screen_recording === true
          && permissions.screen_content === true;
        if (!ready) {
          const missing = result.missing_permissions?.join(", ") || "unknown";
          console.error(`live MCP validation skipped: missing macOS permissions: ${missing}`);
          process.exit(1);
        }
      });
    '; then
      echo "== Live MCP validation =="
      THISTHAT_APP_PATH="$ROOT_DIR/build/DerivedData/Build/Products/Debug/ThisThat.app" npm --prefix "$ROOT_DIR/mcp" run test:live
    else
      echo "Run permission setup, then rerun the live gate:" >&2
      echo "$ROOT_DIR/script/open_permission_setup.sh --wait 300 --interval 2 --restart-before-request --restart-after-ready" >&2
      echo "THISTHAT_APP_PATH=\"$ROOT_DIR/build/DerivedData/Build/Products/Debug/ThisThat.app\" npm --prefix \"$ROOT_DIR/mcp\" run test:live" >&2
    fi
  else
    echo "== Live MCP validation skipped =="
    echo "Run live harness validation only when visual bridge changes need it:"
    echo "THISTHAT_RUN_LIVE=1 $0"
  fi
else
  status=$?
  if [[ "$status" -eq 69 ]]; then
    if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
      echo "native build/run verification skipped: full Xcode is not selected" >&2
      echo "select full Xcode with: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
    else
      echo "native build/run verification skipped: full Xcode is not installed" >&2
      echo "install Xcode from the App Store or Apple Developer downloads, then run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
    fi
  else
    exit "$status"
  fi
fi

echo "verify_all completed"
