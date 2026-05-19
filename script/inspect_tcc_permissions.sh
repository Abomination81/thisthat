#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="${THISTHAT_APP_PATH:-$ROOT_DIR/build/DerivedData/Build/Products/Debug/ThisThat.app}"
USER_TCC_DB="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
SYSTEM_TCC_DB="/Library/Application Support/com.apple.TCC/TCC.db"
JSON_ONLY=0

usage() {
  cat <<EOF
usage: $0 [--json-only]

Inspect ThisThat-related macOS TCC rows without mutating privacy state. This is
a diagnostic helper for stale Accessibility / Screen Recording rows when the
signed companion is missing from System Settings or appears to be stuck.

Options:
  --json-only   Print only JSON.
EOF
}

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --json-only)
      JSON_ONLY=1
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

INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
BUNDLE_ID="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$INFO_PLIST" 2>/dev/null || echo "com.milindsoni.thisthat")"
EXECUTABLE_NAME="$(/usr/bin/plutil -extract CFBundleExecutable raw "$INFO_PLIST" 2>/dev/null || echo "ThisThat")"
EXECUTABLE_PATH="$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
SIGNING_DETAILS="$(/usr/bin/codesign -dvvv "$APP_BUNDLE" 2>&1 >/dev/null || true)"
SIGNING_AUTHORITY="$(printf "%s\n" "$SIGNING_DETAILS" | awk -F= '/^Authority=/{print $2; exit}')"
TEAM_IDENTIFIER="$(printf "%s\n" "$SIGNING_DETAILS" | awk -F= '/^TeamIdentifier=/{print $2; exit}')"

json_escape() {
  /usr/bin/python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'
}

sql_escape() {
  printf "%s" "$1" | sed "s/'/''/g"
}

inspect_db() {
  local label="$1"
  local db_path="$2"
  local escaped_bundle escaped_bundle_path escaped_executable
  escaped_bundle="$(sql_escape "$BUNDLE_ID")"
  escaped_bundle_path="$(sql_escape "$APP_BUNDLE")"
  escaped_executable="$(sql_escape "$EXECUTABLE_PATH")"

  if [[ ! -e "$db_path" ]]; then
    printf '{"label":%s,"path":%s,"readable":false,"exists":false,"error":"database_missing","rows":[]}' \
      "$(printf "%s" "$label" | json_escape)" \
      "$(printf "%s" "$db_path" | json_escape)"
    return
  fi

  if [[ ! -r "$db_path" ]]; then
    printf '{"label":%s,"path":%s,"readable":false,"exists":true,"error":"database_not_readable_without_full_disk_access_or_sudo","rows":[]}' \
      "$(printf "%s" "$label" | json_escape)" \
      "$(printf "%s" "$db_path" | json_escape)"
    return
  fi

  local query
  query="
    SELECT *
    FROM access
    WHERE client = '$escaped_bundle'
       OR client = '$escaped_bundle_path'
       OR client = '$escaped_executable'
       OR client LIKE '%ThisThat%'
       OR client LIKE '%thisthat%'
       OR client LIKE '%milindsoni.thisthat%'
    ORDER BY service, client, last_modified DESC;
  "

  local rows
  if ! rows="$(/usr/bin/sqlite3 -readonly -json "$db_path" "$query" 2>&1)"; then
    printf '{"label":%s,"path":%s,"readable":false,"exists":true,"error":%s,"rows":[]}' \
      "$(printf "%s" "$label" | json_escape)" \
      "$(printf "%s" "$db_path" | json_escape)" \
      "$(printf "%s" "$rows" | json_escape)"
    return
  fi

  printf '{"label":%s,"path":%s,"readable":true,"exists":true,"error":null,"rows":%s}' \
    "$(printf "%s" "$label" | json_escape)" \
    "$(printf "%s" "$db_path" | json_escape)" \
    "${rows:-[]}"
}

USER_RESULT="$(inspect_db "user" "$USER_TCC_DB")"
SYSTEM_RESULT="$(inspect_db "system" "$SYSTEM_TCC_DB")"

JSON_OUTPUT="$(
  printf '{"app_bundle_path":%s,' "$(printf "%s" "$APP_BUNDLE" | json_escape)"
  printf '"bundle_identifier":%s,' "$(printf "%s" "$BUNDLE_ID" | json_escape)"
  printf '"executable_path":%s,' "$(printf "%s" "$EXECUTABLE_PATH" | json_escape)"
  printf '"signing_authority":%s,' "$(printf "%s" "${SIGNING_AUTHORITY:-unknown}" | json_escape)"
  printf '"team_identifier":%s,' "$(printf "%s" "${TEAM_IDENTIFIER:-not set}" | json_escape)"
  printf '"databases":[%s,%s],' "$USER_RESULT" "$SYSTEM_RESULT"
  printf '"safe_reset_commands":[%s,%s],' \
    "$(printf "tccutil reset Accessibility %s" "$BUNDLE_ID" | json_escape)" \
    "$(printf "tccutil reset ScreenCapture %s" "$BUNDLE_ID" | json_escape)"
  printf '"notes":[%s,%s]}' \
    "$(printf "This script is read-only and does not change macOS privacy state." | json_escape)" \
    "$(printf "If TCC databases are unreadable, grant permissions through System Settings or run the printed tccutil reset commands manually, then rerun open_permission_setup.sh." | json_escape)"
)"

if [[ "$JSON_ONLY" -eq 1 ]]; then
  printf "%s\n" "$JSON_OUTPUT"
  exit 0
fi

echo "ThisThat TCC inspection"
echo "  App bundle: $APP_BUNDLE"
echo "  Bundle id: $BUNDLE_ID"
echo "  Executable: $EXECUTABLE_PATH"
echo "  Signing authority: ${SIGNING_AUTHORITY:-unknown}"
echo "  Team identifier: ${TEAM_IDENTIFIER:-not set}"
echo
echo "$JSON_OUTPUT" | /usr/bin/python3 -m json.tool
echo
echo "This is read-only. To clear stale ThisThat rows manually:"
echo "  tccutil reset Accessibility $BUNDLE_ID"
echo "  tccutil reset ScreenCapture $BUNDLE_ID"
