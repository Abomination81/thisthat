#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/build/DerivedData/Build/Products/Debug/ThisThat.app"
EXPECTED_DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
SELECTED_DEVELOPER_DIR="$(/usr/bin/xcode-select -p 2>/dev/null || true)"
CODEX_CONFIG_PATH="${CODEX_CONFIG:-${CODEX_HOME:-$HOME/.codex}/config.toml}"

usage() {
  cat <<EOF
usage: $0 [--skip-live]

Builds and verifies the signed ThisThat companion, installs the thisthat MCP
entry pinned to the built app bundle, verifies Codex can launch the MCP daemon,
and prints the final live validation command.

Options:
  --skip-live   Build and install without running the live MCP visual harness.
EOF
}

SKIP_LIVE=0
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --skip-live)
      SKIP_LIVE=1
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ ! -d "$EXPECTED_DEVELOPER_DIR" ]]; then
  echo "full Xcode is not installed at $EXPECTED_DEVELOPER_DIR." >&2
  echo "install Xcode from the App Store or Apple Developer downloads, then select it with:" >&2
  echo "sudo xcode-select -s $EXPECTED_DEVELOPER_DIR" >&2
  exit 69
fi

if [[ "$SELECTED_DEVELOPER_DIR" != "$EXPECTED_DEVELOPER_DIR" ]]; then
  echo "full Xcode is not selected." >&2
  echo "selected developer dir: ${SELECTED_DEVELOPER_DIR:-unknown}" >&2
  echo "select full Xcode with: sudo xcode-select -s $EXPECTED_DEVELOPER_DIR" >&2
  exit 69
fi

"$ROOT_DIR/script/build_and_run.sh" --verify

if [[ "$SKIP_LIVE" -ne 1 ]]; then
  PERMISSION_RESPONSE="$(mktemp "${TMPDIR:-/tmp}/thisthat-finalize-permissions.XXXXXX")"
  trap 'rm -f "$PERMISSION_RESPONSE"' EXIT

  if ! "$ROOT_DIR/script/open_permission_setup.sh" --json-only > "$PERMISSION_RESPONSE" || ! node -e '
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
        console.error(`Live MCP validation cannot run yet. Missing macOS permissions: ${missing}`);
        process.exit(1);
      }
    });
  ' < "$PERMISSION_RESPONSE"; then
    echo "Opening ThisThat permission setup and waiting for macOS approvals..." >&2
    if ! "$ROOT_DIR/script/open_permission_setup.sh" --wait 300 --interval 2 --restart-before-request --restart-after-ready; then
      echo "Run permission setup, then rerun finalization:" >&2
      echo "$ROOT_DIR/script/open_permission_setup.sh --wait 300 --interval 2 --restart-before-request --restart-after-ready" >&2
      echo "$ROOT_DIR/script/finalize_local_codex_install.sh" >&2
      exit 1
    fi
  elif ! "$ROOT_DIR/script/open_permission_setup.sh" --json-only --restart-after-ready > "$PERMISSION_RESPONSE"; then
    echo "ThisThat permissions are ready, but relaunching the signed companion failed before live validation." >&2
    echo "$ROOT_DIR/script/open_permission_setup.sh --wait 300 --interval 2 --restart-before-request --restart-after-ready" >&2
    exit 1
  fi

  if ! THISTHAT_APP_PATH="$APP_BUNDLE" npm --prefix "$ROOT_DIR/mcp" run test:live; then
    echo "Live MCP validation failed. Non-mutating readiness report:" >&2
    node "$ROOT_DIR/script/live_readiness_report.mjs" "$APP_BUNDLE" >&2 || true
    echo "For companion logs, run: $ROOT_DIR/script/build_and_run.sh --telemetry" >&2
    exit 1
  fi
fi

"$ROOT_DIR/scripts/install-thisthat-mcp.sh" --force --app-path "$APP_BUNDLE"
if ! npm --prefix "$ROOT_DIR/mcp" run verify:install; then
  echo "Final Codex MCP verification failed after writing $CODEX_CONFIG_PATH." >&2
  echo "Repair command: \"$ROOT_DIR/scripts/install-thisthat-mcp.sh\" --force --app-path \"$APP_BUNDLE\"" >&2
  echo "Diagnostic command: CODEX_CONFIG=\"$CODEX_CONFIG_PATH\" npm --prefix \"$ROOT_DIR/mcp\" run verify:install" >&2
  echo "Readiness report: node \"$ROOT_DIR/script/live_readiness_report.mjs\" \"$APP_BUNDLE\"" >&2
  exit 1
fi

echo
echo "ThisThat MCP is installed and verified."
echo "Restart Codex so it reloads the MCP config, then call codex_readiness or launch_companion."
if [[ "$SKIP_LIVE" -eq 1 ]]; then
  echo "Live validation command: THISTHAT_APP_PATH=\"$APP_BUNDLE\" npm --prefix \"$ROOT_DIR/mcp\" run test:live"
fi
