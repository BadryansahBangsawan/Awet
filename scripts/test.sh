#!/bin/bash
# Run the tests. Usage: scripts/test.sh [filter]   e.g. scripts/test.sh AwetBatteryTests
# Never use plain `swift test`: without Xcode it builds an empty runner, runs nothing and exits 0.
# The last check fails this script when no test was executed.
set -uo pipefail
source "$(dirname "$0")/env.sh"
cd "$ROOT"
[ $# -gt 0 ] && SWIFT_FLAGS+=(--filter "$1")
OUT="$SCRATCH/last-test.txt"
swift test --scratch-path "$SCRATCH" --disable-xctest "${SWIFT_FLAGS[@]}" 2>&1 | tee "$OUT" | grep -vE '^(◇|✔|\[[0-9]+/)'
status=${PIPESTATUS[0]}
ran=$(grep -oE 'Test run with [0-9]+ tests?' "$OUT" | grep -oE '[0-9]+' | tail -1)
echo "tests run: ${ran:-0}, exit: $status"
[ "$status" -eq 0 ] && [ "${ran:-0}" -gt 0 ]
