#!/bin/bash
# Uses Tray with a pretend pointer, in windows nobody sees, and leaves pictures: scripts/check-tray.sh <folder>
set -uo pipefail
[[ $# -eq 1 ]] || { sed -n 2p "$0" | cut -c3-; exit 2; }
mkdir -p "$1"; OUT="$(cd "$1" && pwd)"; cd "$(dirname "$0")/.."
swift build --product TrayCheck 2>&1 | grep -E "(error|warning):"; [[ "${PIPESTATUS[0]}" = 0 ]] || { echo "Doesn’t build"; exit 1; }
BIN="$(swift build --show-bin-path)/TrayCheck"; LOGS="$(mktemp -d)"; trap 'rm -rf "$LOGS"' EXIT; FAILED=0
# The groups don't depend on each other.
for n in 1 2 3 4 5; do "$BIN" "$OUT" "$n" >"$LOGS/$n" 2>&1 & PIDS[n]=$!; done
for n in 1 2 3 4 5; do wait "${PIDS[n]}" || { FAILED=1; echo "Group $n failed"; }; done
cat "$LOGS"/* | grep -E "FAIL|PASSED|note|TIME LIMIT"
echo "$(cat "$LOGS"/* | grep -c '^  ok') checks passed in $SECONDS s"; exit $FAILED
