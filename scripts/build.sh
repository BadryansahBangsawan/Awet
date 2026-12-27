#!/bin/bash
# Debug build. Usage: scripts/build.sh [target]   e.g. scripts/build.sh AwetUI
set -uo pipefail
source "$(dirname "$0")/env.sh"
cd "$ROOT"
[ $# -gt 0 ] && SWIFT_FLAGS+=(--target "$1")
swift build --scratch-path "$SCRATCH" ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} 2>&1 | grep -vE '^\[[0-9]+/'
exit "${PIPESTATUS[0]}"
