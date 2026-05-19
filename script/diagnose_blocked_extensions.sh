#!/usr/bin/env bash
set -euo pipefail

SEARCH_HOURS="${1:-24}"

if [[ ! "$SEARCH_HOURS" =~ ^[0-9]+$ || "$SEARCH_HOURS" -eq 0 ]]; then
  echo "usage: $0 [hours]" >&2
  exit 2
fi

echo "Blocked extension diagnostic"
echo "  Window: last ${SEARCH_HOURS}h"
echo

echo "Currently registered system extensions:"
systemextensionsctl list 2>&1 || true
echo

echo "Installed third-party kernel/system extensions:"
find /Applications /Library /Users/"$USER"/Applications "$HOME/Library" -maxdepth 7 \
  \( -name '*.systemextension' -o -name '*.dext' -o -name '*.kext' \) -print 2>/dev/null |
while IFS= read -r path; do
  details="$(codesign -dvvv "$path" 2>&1 || true)"
  identifier="$(printf "%s\n" "$details" | awk -F= '/^Identifier=/{print $2; exit}')"
  authority="$(printf "%s\n" "$details" | awk -F= '/^Authority=Developer ID Application:/{print $2; exit}')"
  team="$(printf "%s\n" "$details" | awk -F= '/^TeamIdentifier=/{print $2; exit}')"
  modified="$(stat -f '%Sm' "$path" 2>/dev/null || echo unknown)"
  printf '  - %s\n' "${identifier:-unknown}"
  printf '    signer: %s\n' "${authority:-unknown}"
  printf '    team: %s\n' "${team:-unknown}"
  printf '    modified: %s\n' "$modified"
  printf '    path: %s\n' "$path"
done
echo

echo "Recent extension/security log hits:"
log show --last "${SEARCH_HOURS}h" --style compact \
  --predicate 'eventMessage CONTAINS[c] "System Extension Blocked" OR eventMessage CONTAINS[c] "developer needs to update" OR eventMessage CONTAINS[c] "system extension" OR eventMessage CONTAINS[c] "kext" OR eventMessage CONTAINS[c] "HoRNDIS" OR eventMessage CONTAINS[c] "Joshua Wise" OR process == "sysextd" OR process == "kernelmanagerd"' \
  2>/dev/null |
tail -n 240 || true

