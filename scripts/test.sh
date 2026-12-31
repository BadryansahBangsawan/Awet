#!/bin/bash
# Run the tests. Usage: scripts/test.sh [filter]   e.g. scripts/test.sh AwetBatteryTests
# Never use plain `swift test`: without Xcode it builds an empty runner, runs nothing and exits 0.
# Builds once, then runs the groups as separate processes, at the same time on a Mac with enough cores (SwiftPM would queue them).
# Fails when a group fails or runs no test. The last group takes whatever the others leave out,
# so a new test target is never missed.
set -uo pipefail
source "$(dirname "$0")/env.sh"
cd "$ROOT"
swift build --build-tests --scratch-path "$SCRATCH" ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} 2>&1 | grep -vE '^\[[0-9]+/'
[ "${PIPESTATUS[0]}" -eq 0 ] || { echo "tests run: 0, build failed"; exit 1; }

BUNDLE="$(swift build --show-bin-path --scratch-path "$SCRATCH")/AwetPackageTests.xctest/Contents/MacOS/AwetPackageTests"
HELPER="$(dirname "$(dirname "$(xcrun --find swift)")")/libexec/swift/pm/swiftpm-testing-helper"
# With Xcode the flags of env.sh are not needed for the build, but the runner does not find Testing.framework by itself.
if [ "${#SWIFT_FLAGS[@]}" -eq 0 ]; then
  PLATFORM="$(xcrun --sdk macosx --show-sdk-platform-path)"
  export DYLD_FRAMEWORK_PATH="$PLATFORM/Developer/Library/Frameworks" DYLD_LIBRARY_PATH="$PLATFORM/Developer/usr/lib"
fi
OUT="$SCRATCH/test-output"
rm -rf "$OUT" && mkdir -p "$OUT"

group() { # name, then the runner's own arguments
  local name=$1; shift
  "$HELPER" --test-bundle-path "$BUNDLE" "$@" "$BUNDLE" --testing-library swift-testing >"$OUT/$name.txt" 2>&1
  echo $? >"$OUT/$name.exit"
}
if [ $# -gt 0 ]; then
  group filter --filter "$1"
else
  LIVE='Awet(Screens|Island)Tests\..*Live'
  # Side by side only where there is room. On a Mac with few cores, such as GitHub's with three, the groups starve each
  # other and tests that wait for something run out of time.
  CORES="$(sysctl -n hw.ncpu)"
  turn() { [ "$CORES" -ge 8 ] || wait; }
  # The engine tests share the user's settings, so they run one after another.
  group engine --filter AwetEngineTests --no-parallel &
  turn
  group screens --filter AwetScreensTests --skip "$LIVE" &
  turn
  # Weeks of simulated charging keep every core busy, and tests that wait for something would run out of time.
  group battery --filter AwetBatteryTests &
  turn
  # Real shells and commands, which hold threads while they wait, and the agent readers, which wait for the main
  # thread: the drawing tests of "rest" keep it busy for seconds.
  group setups --filter 'AwetSetupsTests|AwetAgentsTests' &
  turn
  # The real guard of the cooler, in real time: it turns off after 10 seconds without a word from the main thread.
  group cooler --filter AwetCoolerTests &
  turn
  group rest --skip AwetEngineTests --skip AwetScreensTests --skip AwetBatteryTests --skip AwetSetupsTests \
    --skip AwetAgentsTests --skip AwetCoolerTests --skip "$LIVE" &
  turn
  wait
  # Last and alone: the live tests click and type in real windows while animations play. Beside a busy Mac their clicks
  # land before a card is there.
  # One after another where cores are few: all windows share the main thread.
  if [ "$CORES" -ge 8 ]; then group live --filter "$LIVE"; else group live --filter "$LIVE" --no-parallel; fi
fi

total=0 failed=0
for file in "$OUT"/*.txt; do
  name=$(basename "$file" .txt)
  status=$(cat "$OUT/$name.exit")
  ran=$(grep -oE 'Test run with [0-9]+ tests?' "$file" | grep -oE '[0-9]+' | tail -1)
  total=$((total + ${ran:-0}))
  if [ "$status" -ne 0 ] || [ "${ran:-0}" -eq 0 ]; then failed=1; grep -vE '^(◇|✔)' "$file"; fi
  echo "$name: $(grep -E 'Test run with' "$file" | tail -1 | sed 's/^[^T]*//') exit $status"
done
echo "tests run: $total, exit: $failed"
exit $failed
