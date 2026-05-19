#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="${THISTHAT_APP_PATH:-$ROOT_DIR/build/DerivedData/Build/Products/Debug/ThisThat.app}"
BRIDGE_TOKEN_FILE="${THISTHAT_BRIDGE_TOKEN_FILE:-$HOME/Library/Application Support/ThisThat/CodexBridge/bridge-token}"
BRIDGE_HOST="${THISTHAT_BRIDGE_HOST:-127.0.0.1}"
BRIDGE_PORT="${THISTHAT_BRIDGE_PORT:-46789}"

usage() {
  cat <<EOF
usage: $0 [--check-only] [--json-only] [--no-open-settings] [--no-reveal] [--no-request-prompts] [--wait seconds] [--interval seconds] [--restart-before-request] [--restart-after-ready]

Reveals the exact signed ThisThat.app bundle that must receive macOS privacy
permissions, asks the running companion to trigger Accessibility, Screen
Recording, and ScreenCaptureKit prompts, opens the relevant System Settings
panes, and prints the live permission state reported by the bridge.

Options:
  --check-only        Only print live permission state; do not reveal, prompt, or open settings.
  --json-only         Print only the bridge JSON response. Implies --check-only.
  --no-open-settings  Do not ask ThisThat to open Privacy & Security panes.
  --no-reveal         Do not reveal the ThisThat.app bundle in Finder.
  --no-request-prompts
                      Do not ask ThisThat to trigger native permission prompts.
  --wait seconds      Keep polling until all permissions are ready or the timeout expires.
  --interval seconds  Polling interval for --wait. Defaults to 2.
  --restart-before-request
                      Relaunch the exact ThisThat.app bundle before triggering prompts.
  --restart-after-ready
                      Relaunch the exact ThisThat.app bundle after permissions become ready.
EOF
}

OPEN_SETTINGS=1
REVEAL_APP=1
REQUEST_PROMPTS=1
JSON_ONLY=0
WAIT_SECONDS=0
WAIT_INTERVAL=2
RESTART_BEFORE_REQUEST=0
RESTART_AFTER_READY=0
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --check-only)
      OPEN_SETTINGS=0
      REVEAL_APP=0
      REQUEST_PROMPTS=0
      shift
      ;;
    --json-only)
      OPEN_SETTINGS=0
      REVEAL_APP=0
      REQUEST_PROMPTS=0
      JSON_ONLY=1
      shift
      ;;
    --no-open-settings)
      OPEN_SETTINGS=0
      shift
      ;;
    --no-reveal)
      REVEAL_APP=0
      shift
      ;;
    --no-request-prompts)
      REQUEST_PROMPTS=0
      shift
      ;;
    --wait)
      WAIT_SECONDS="${2:-}"
      if [[ -z "$WAIT_SECONDS" || ! "$WAIT_SECONDS" =~ ^[0-9]+$ ]]; then
        echo "--wait requires a non-negative integer number of seconds" >&2
        exit 2
      fi
      shift 2
      ;;
    --interval)
      WAIT_INTERVAL="${2:-}"
      if [[ -z "$WAIT_INTERVAL" || ! "$WAIT_INTERVAL" =~ ^[0-9]+$ || "$WAIT_INTERVAL" -eq 0 ]]; then
        echo "--interval requires a positive integer number of seconds" >&2
        exit 2
      fi
      shift 2
      ;;
    --restart-after-ready)
      RESTART_AFTER_READY=1
      shift
      ;;
    --restart-before-request)
      RESTART_BEFORE_REQUEST=1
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

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "ThisThat app bundle is missing: $APP_BUNDLE" >&2
  echo "Build it first with: $ROOT_DIR/script/build_and_run.sh --verify" >&2
  exit 1
fi

if [[ "$REVEAL_APP" -eq 1 ]]; then
  /usr/bin/open -R "$APP_BUNDLE"
fi

if [[ "$RESTART_BEFORE_REQUEST" -eq 1 ]]; then
  if [[ "$JSON_ONLY" -eq 0 ]]; then
    echo "Restarting ThisThat before permission requests so prompts come from the exact signed app bundle..." >&2
  fi
  /usr/bin/osascript -e 'tell application id "com.milindsoni.thisthat" to quit' >/dev/null 2>&1 || true
  for _ in {1..20}; do
    if ! pgrep -x ThisThat >/dev/null 2>&1; then
      break
    fi
    sleep 0.5
  done
  if pgrep -x ThisThat >/dev/null 2>&1; then
    if [[ "$JSON_ONLY" -eq 0 ]]; then
      echo "ThisThat did not quit gracefully; terminating the old process before permission requests." >&2
    fi
    /usr/bin/pkill -x ThisThat >/dev/null 2>&1 || true
    for _ in {1..20}; do
      if ! pgrep -x ThisThat >/dev/null 2>&1; then
        break
      fi
      sleep 0.5
    done
  fi
  rm -f "$BRIDGE_TOKEN_FILE"
  /usr/bin/open -n "$APP_BUNDLE"
elif ! pgrep -x ThisThat >/dev/null 2>&1; then
  /usr/bin/open -n "$APP_BUNDLE"
fi

for _ in {1..20}; do
  [[ -f "$BRIDGE_TOKEN_FILE" ]] && break
  sleep 0.5
done

if [[ ! -f "$BRIDGE_TOKEN_FILE" ]]; then
  echo "ThisThat bridge token is missing: $BRIDGE_TOKEN_FILE" >&2
  echo "Make sure the signed ThisThat app is running, then retry." >&2
  exit 1
fi

TOKEN="$(cat "$BRIDGE_TOKEN_FILE")"

permission_payload() {
  local request_prompts="$1"
  local open_settings="$2"
  printf '{"permissions":["accessibility","screen_recording","screen_content"],"request_prompts":%s,"open_settings":%s}' \
    "$request_prompts" \
    "$open_settings"
}

call_permissions() {
  local request_prompts="$1"
  local open_settings="$2"
  /usr/bin/curl -sS \
    -X POST "http://$BRIDGE_HOST:$BRIDGE_PORT/permissions" \
    -H "content-type: application/json" \
    -H "x-thisthat-bridge-token: $TOKEN" \
    --data "$(permission_payload "$request_prompts" "$open_settings")"
}

validate_app_bundle_match() {
  local response_file="$1"
  APP_BUNDLE="$APP_BUNDLE" node -e '
    const fs = require("fs");
    const expected = process.env.APP_BUNDLE;
    const result = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    const actual = result.app_bundle_path;
    if (actual && actual !== expected) {
      console.error(`Running ThisThat bridge belongs to a different app bundle.\nExpected: ${expected}\nActual:   ${actual}\nQuit the old ThisThat process and rerun this script.`);
      process.exit(1);
    }
  ' "$response_file"
}

permission_ready() {
  node -e '
    const fs = require("fs");
    const result = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    const permissions = result.permissions ?? {};
    const ready = permissions.accessibility === true
      && permissions.screen_recording === true
      && permissions.screen_content === true;
    process.exit(ready ? 0 : 1);
  ' "$1"
}

missing_permissions_text() {
  node -e '
    const fs = require("fs");
    const result = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    const missing = result.missing_permissions ?? [];
    console.log(missing.length ? missing.join(", ") : "unknown");
  ' "$1"
}

print_response() {
  local response_file="$1"
  if [[ "$JSON_ONLY" -eq 1 ]]; then
    cat "$response_file"
    echo
  else
    cat "$response_file"
    echo
  fi
}

print_app_identity_summary() {
  local info_plist="$APP_BUNDLE/Contents/Info.plist"
  local bundle_id=""
  local executable_name=""
  local authority=""
  local team_identifier=""

  if [[ -f "$info_plist" ]]; then
    bundle_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$info_plist" 2>/dev/null || true)"
    executable_name="$(/usr/bin/plutil -extract CFBundleExecutable raw "$info_plist" 2>/dev/null || true)"
  fi

  local signing_details
  signing_details="$(/usr/bin/codesign -dvvv "$APP_BUNDLE" 2>&1 >/dev/null || true)"
  authority="$(printf "%s\n" "$signing_details" | awk -F= '/^Authority=/{print $2; exit}')"
  team_identifier="$(printf "%s\n" "$signing_details" | awk -F= '/^TeamIdentifier=/{print $2; exit}')"

  echo "Signed app identity:"
  echo "  Bundle id: ${bundle_id:-unknown}"
  echo "  Executable: ${executable_name:-unknown}"
  echo "  Signing authority: ${authority:-unknown}"
  echo "  Team identifier: ${team_identifier:-not set}"
  echo
}

print_tcc_troubleshooting() {
  local bundle_id="com.milindsoni.thisthat"
  local info_plist="$APP_BUNDLE/Contents/Info.plist"
  if [[ -f "$info_plist" ]]; then
    bundle_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$info_plist" 2>/dev/null || echo "$bundle_id")"
  fi

  echo "If ThisThat is still missing or stuck in System Settings:"
  echo "  1. Use the Finder window opened by this script and add this exact app bundle."
  echo "  2. Remove any older ThisThat entries that point at a different build path."
  echo "  3. If macOS still keeps a stale privacy decision, reset only ThisThat's TCC rows, then rerun this script:"
  echo "     tccutil reset Accessibility $bundle_id"
  echo "     tccutil reset ScreenCapture $bundle_id"
  echo "  4. For read-only TCC diagnostics, run:"
  echo "     ./script/inspect_tcc_permissions.sh"
  echo
}

restart_companion() {
  if [[ "$JSON_ONLY" -eq 0 ]]; then
    echo "Restarting ThisThat so macOS applies the approved privacy grants to this signed app bundle..." >&2
  fi
  /usr/bin/osascript -e 'tell application id "com.milindsoni.thisthat" to quit' >/dev/null 2>&1 || true
  for _ in {1..20}; do
    if ! pgrep -x ThisThat >/dev/null 2>&1; then
      break
    fi
    sleep 0.5
  done
  if pgrep -x ThisThat >/dev/null 2>&1; then
    if [[ "$JSON_ONLY" -eq 0 ]]; then
      echo "ThisThat did not quit gracefully; terminating the old process before relaunch." >&2
    fi
    /usr/bin/pkill -x ThisThat >/dev/null 2>&1 || true
    for _ in {1..20}; do
      if ! pgrep -x ThisThat >/dev/null 2>&1; then
        break
      fi
      sleep 0.5
    done
  fi
  rm -f "$BRIDGE_TOKEN_FILE"
  /usr/bin/open -n "$APP_BUNDLE"
  for _ in {1..30}; do
    [[ -f "$BRIDGE_TOKEN_FILE" ]] && break
    sleep 0.5
  done
  if [[ ! -f "$BRIDGE_TOKEN_FILE" ]]; then
    echo "ThisThat bridge token did not reappear after restart: $BRIDGE_TOKEN_FILE" >&2
    exit 1
  fi
  TOKEN="$(cat "$BRIDGE_TOKEN_FILE")"
}

if [[ "$JSON_ONLY" -eq 0 ]]; then
  echo "ThisThat app bundle for macOS permissions:"
  echo "$APP_BUNDLE"
  echo
  echo "Grant permissions to ThisThat, not Codex and not node:"
  echo "  System Settings > Privacy & Security > Accessibility"
  echo "  System Settings > Privacy & Security > Screen Recording"
  echo
  print_app_identity_summary
  print_tcc_troubleshooting
fi

REQUEST_PROMPTS_VALUE=$([[ "$REQUEST_PROMPTS" -eq 1 ]] && echo true || echo false)
OPEN_SETTINGS_VALUE=$([[ "$OPEN_SETTINGS" -eq 1 ]] && echo true || echo false)
RESPONSE_FILE="$(mktemp "${TMPDIR:-/tmp}/thisthat-permissions.XXXXXX")"
trap 'rm -f "$RESPONSE_FILE"' EXIT

call_permissions "$REQUEST_PROMPTS_VALUE" "$OPEN_SETTINGS_VALUE" > "$RESPONSE_FILE"
validate_app_bundle_match "$RESPONSE_FILE"

if [[ "$WAIT_SECONDS" -le 0 ]]; then
  if [[ "$RESTART_AFTER_READY" -eq 1 ]] && permission_ready "$RESPONSE_FILE"; then
    restart_companion
    call_permissions false false > "$RESPONSE_FILE"
    validate_app_bundle_match "$RESPONSE_FILE"
  fi
  print_response "$RESPONSE_FILE"
  exit 0
fi

deadline=$((SECONDS + WAIT_SECONDS))
while ! permission_ready "$RESPONSE_FILE"; do
  if [[ "$SECONDS" -ge "$deadline" ]]; then
    if [[ "$JSON_ONLY" -eq 0 ]]; then
      echo "Timed out waiting for ThisThat permissions. Still missing: $(missing_permissions_text "$RESPONSE_FILE")" >&2
    fi
    print_response "$RESPONSE_FILE"
    exit 1
  fi
  if [[ "$JSON_ONLY" -eq 0 ]]; then
    echo "Waiting for ThisThat permissions. Still missing: $(missing_permissions_text "$RESPONSE_FILE")" >&2
  fi
  sleep "$WAIT_INTERVAL"
  call_permissions false false > "$RESPONSE_FILE"
  validate_app_bundle_match "$RESPONSE_FILE"
done

if [[ "$RESTART_AFTER_READY" -eq 1 ]]; then
  restart_companion
  call_permissions false false > "$RESPONSE_FILE"
  validate_app_bundle_match "$RESPONSE_FILE"
fi

print_response "$RESPONSE_FILE"
