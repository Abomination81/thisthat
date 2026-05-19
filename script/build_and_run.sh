#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT_DIR/thisthat-macos.xcodeproj"
SCHEME="thisthat-macos"
CONFIGURATION="Debug"
DERIVED_DATA="$ROOT_DIR/build/DerivedData"
APP_NAME="ThisThat"
BUNDLE_ID="com.milindsoni.thisthat"
APP_BUNDLE="$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app"
EXPECTED_DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
USED_LOCAL_SIGNING=0

if [[ ! -d "$EXPECTED_DEVELOPER_DIR" ]]; then
  echo "full Xcode is not installed at $EXPECTED_DEVELOPER_DIR." >&2
  echo "install Xcode from the App Store or Apple Developer downloads, then select it with:" >&2
  echo "sudo xcode-select -s $EXPECTED_DEVELOPER_DIR" >&2
  exit 69
fi

SELECTED_DEVELOPER_DIR="$(/usr/bin/xcode-select -p 2>/dev/null || true)"
if [[ "$SELECTED_DEVELOPER_DIR" != "$EXPECTED_DEVELOPER_DIR" ]]; then
  echo "full Xcode is not selected." >&2
  echo "selected developer dir: ${SELECTED_DEVELOPER_DIR:-unknown}" >&2
  echo "select full Xcode with: sudo xcode-select -s $EXPECTED_DEVELOPER_DIR" >&2
  exit 69
fi

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "xcodebuild requires full Xcode. Select it with: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
  exit 69
fi

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

echo "Building $SCHEME ($CONFIGURATION) with developer dir: $SELECTED_DEVELOPER_DIR"
SIGNING_ARGS=()
SIGNING_IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
SELECTED_SIGNING_IDENTITY=""
if printf "%s\n" "$SIGNING_IDENTITIES" | grep -q "Apple Development"; then
  SELECTED_SIGNING_IDENTITY="$(printf "%s\n" "$SIGNING_IDENTITIES" | awk -F '"' '/Apple Development/ { print $2; exit }')"
elif [[ -n "${THISTHAT_CODE_SIGN_IDENTITY:-}" ]] && printf "%s\n" "$SIGNING_IDENTITIES" | grep -Fq "\"$THISTHAT_CODE_SIGN_IDENTITY\""; then
  SELECTED_SIGNING_IDENTITY="$THISTHAT_CODE_SIGN_IDENTITY"
elif printf "%s\n" "$SIGNING_IDENTITIES" | grep -qE '^[[:space:]]*[0-9]+[)]'; then
  SELECTED_SIGNING_IDENTITY="$(printf "%s\n" "$SIGNING_IDENTITIES" | awk -F '"' '/^[[:space:]]*[0-9]+\)/ { print $2; exit }')"
fi

if [[ -n "$SELECTED_SIGNING_IDENTITY" ]]; then
  echo "Using local code signing identity: $SELECTED_SIGNING_IDENTITY"
  USED_LOCAL_SIGNING=1
  SIGNING_ARGS=(
    CODE_SIGN_STYLE=Manual
    DEVELOPMENT_TEAM=
    "CODE_SIGN_IDENTITY=$SELECTED_SIGNING_IDENTITY"
  )
else
  echo "No valid code signing identity was found; using ad-hoc signing for local build verification."
  SIGNING_ARGS=(
    CODE_SIGN_STYLE=Manual
    DEVELOPMENT_TEAM=
    CODE_SIGN_IDENTITY=-
  )
fi
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED_DATA" \
  ENABLE_DEBUG_DYLIB=NO \
  "${SIGNING_ARGS[@]}" \
  build

if [[ "$USED_LOCAL_SIGNING" -eq 1 ]]; then
  echo "Normalizing embedded signatures for local development identity..."
  if [[ -d "$APP_BUNDLE/Contents/Frameworks" ]]; then
    while IFS= read -r -d '' item; do
      /usr/bin/codesign --force --sign "$SELECTED_SIGNING_IDENTITY" --options runtime --timestamp=none "$item"
    done < <(find "$APP_BUNDLE/Contents/Frameworks" -maxdepth 4 \( -name '*.framework' -o -name '*.dylib' \) -print0)
  fi
  if [[ -d "$APP_BUNDLE/Contents/Resources" ]]; then
    while IFS= read -r -d '' item; do
      /usr/bin/codesign --force --sign "$SELECTED_SIGNING_IDENTITY" --timestamp=none "$item"
    done < <(find "$APP_BUNDLE/Contents/Resources" -maxdepth 2 -name '*.bundle' -print0)
  fi
  /usr/bin/codesign \
    --force \
    --sign "$SELECTED_SIGNING_IDENTITY" \
    --options runtime \
    --entitlements "$ROOT_DIR/ThisThat/ThisThat.entitlements" \
    --timestamp=none \
    "$APP_BUNDLE"
fi

echo "Verifying app signature, hardened runtime, privacy usage strings, and entitlements..."
if [[ "${SIGNING_ARGS[*]-}" == *"CODE_SIGN_IDENTITY=-"* ]]; then
  THISTHAT_ALLOW_ADHOC_SIGNING=1 node "$ROOT_DIR/script/verify_app_signature.mjs" "$APP_BUNDLE"
else
  node "$ROOT_DIR/script/verify_app_signature.mjs" "$APP_BUNDLE"
fi

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

verify_running() {
  if ! pgrep -x "$APP_NAME" >/dev/null; then
    echo "$APP_NAME did not remain running after launch." >&2
    echo "Run logs with: $0 --telemetry" >&2
    exit 1
  fi
}

run_live_test() {
  if THISTHAT_APP_PATH="$APP_BUNDLE" npm --prefix "$ROOT_DIR/mcp" run test:live; then
    return 0
  else
    status=$?
    echo "Live MCP validation failed. Non-mutating readiness report:" >&2
    node "$ROOT_DIR/script/live_readiness_report.mjs" "$APP_BUNDLE" >&2 || true
    echo "For companion logs, run: $0 --telemetry" >&2
    exit "$status"
  fi
}

case "$MODE" in
  --build-only|build)
    ;;
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\" OR process == \"$APP_NAME\""
    ;;
  --verify|verify)
    open_app
    sleep 2
    verify_running
    ;;
  --verify-live|verify-live)
    open_app
    sleep 2
    verify_running
    run_live_test
    ;;
  *)
    echo "usage: $0 [run|--build-only|--debug|--logs|--telemetry|--verify|--verify-live]" >&2
    exit 2
    ;;
esac
