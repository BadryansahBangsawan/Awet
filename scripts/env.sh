# Sourced by the other scripts. Build products live outside the repo: the project disk is small,
# and each worktree keeps its own folder so parallel builds never share one.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="${AWET_SCRATCH:-$HOME/Library/Caches/awet-build/$(basename "$ROOT")}"
mkdir -p "$SCRATCH"

# Testing.framework ships with the Command Line Tools but is not on the default search path.
# Builds and tests pass the same flags so they share one cache.
SWIFT_FLAGS=()
if ! xcode-select -p | grep -q 'Xcode.*\.app'; then
  CLT=/Library/Developer/CommandLineTools
  FW=$CLT/Library/Developer/Frameworks
  LIB=$CLT/Library/Developer/usr/lib
  SWIFT_FLAGS=(-Xswiftc -F -Xswiftc "$FW"
    -Xswiftc -plugin-path -Xswiftc "$CLT/usr/lib/swift/host/plugins/testing"
    -Xlinker -F -Xlinker "$FW" -Xlinker -rpath -Xlinker "$FW" -Xlinker -rpath -Xlinker "$LIB")
fi
