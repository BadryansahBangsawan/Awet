#!/bin/bash
# Build build/Awet.app with the Command Line Tools. Usage: scripts/build-app.sh [debug|release]
#
#   AWET_SIGN_ID    "Awet Signing" (or a certificate SHA-1). Unset: ad-hoc, for development only,
#                   because macOS forgets Full Disk Access after every ad-hoc rebuild.
#   AWET_FEED_URL   update feed, default Packaging/FEED_URL. Unset: the app never checks for updates.
#   AWET_ED_PUBLIC_KEY  Sparkle public key, default Packaging/SPARKLE_PUBLIC_KEY.
#   AWET_ARCHS      default "arm64" (debug) or "arm64 x86_64" (release).
#   AWET_VERSION_FILE   default Packaging/VERSION.
#   AWET_BUNDLE_ID  default com.awet.app; the local update test uses its own so it leaves no preferences.
set -euo pipefail
source "$(dirname "$0")/env.sh"
source "$(dirname "$0")/signing.sh"
cd "$ROOT"

die() { echo "build-app: $*" >&2; exit 1; }

CONFIG="${1:-debug}"
case "$CONFIG" in debug | release) ;; *) die "usage: build-app.sh [debug|release]" ;; esac
if [ "$CONFIG" = release ]; then ARCHS="${AWET_ARCHS:-arm64 x86_64}"; else ARCHS="${AWET_ARCHS:-arm64}"; fi
SIGN_ID="${AWET_SIGN_ID:--}"

VERSION_FILE="${AWET_VERSION_FILE:-$ROOT/Packaging/VERSION}"
VERSION="$(sed -n 's/^MARKETING_VERSION=//p' "$VERSION_FILE")"
BUILD="$(sed -n 's/^BUILD_NUMBER=//p' "$VERSION_FILE")"
[[ "$VERSION" =~ ^(0|[1-9][0-9]{0,3})(\.(0|[1-9][0-9]{0,3})){2}$ ]] || die "bad MARKETING_VERSION in $VERSION_FILE"
[[ "$BUILD" =~ ^[1-9][0-9]*$ ]] || die "bad BUILD_NUMBER in $VERSION_FILE"

from_file() { if [ -f "$1" ]; then tr -d '[:space:]' <"$1"; fi; }
FEED_URL="${AWET_FEED_URL-$(from_file Packaging/FEED_URL)}"
PUBLIC_KEY="${AWET_ED_PUBLIC_KEY-$(from_file Packaging/SPARKLE_PUBLIC_KEY)}"
if [ -n "$FEED_URL" ]; then
  # Plain http only for a server on this Mac (the local update test).
  [[ "$FEED_URL" =~ ^https://|^http://(127\.0\.0\.1|localhost)[:/] ]] || die "the feed URL must be https: $FEED_URL"
  if [ -z "$PUBLIC_KEY" ]; then
    [ "$SIGN_ID" = - ] || die "a feed URL needs the Sparkle public key (Packaging/SPARKLE_PUBLIC_KEY)"
    echo "build-app: no Packaging/SPARKLE_PUBLIC_KEY yet, so this development build never checks for updates" >&2
    FEED_URL=""
  fi
fi

# 1. Compile each architecture on its own (SwiftPM needs Xcode to do both at once).
BINARIES=()
for arch in $ARCHS; do
  scratch="$SCRATCH/app-$arch"
  flags=(-c "$CONFIG" --triple "$arch-apple-macosx14.0" --scratch-path "$scratch")
  swift build "${flags[@]}" 2>&1 | grep -vE '^\[[0-9]+/' || die "swift build failed for $arch"
  BINARIES+=("$(swift build "${flags[@]}" --show-bin-path)")
done
SPARKLE="$scratch/artifacts/sparkle/Sparkle"
FRAMEWORK="$SPARKLE/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
[ -d "$FRAMEWORK" ] || die "Sparkle.framework not found at $FRAMEWORK"

# 2. Assemble.
APP="$ROOT/build/Awet.app"
CONTENTS="$APP/Contents"
EXECUTABLE="$CONTENTS/MacOS/Awet"
HELPER="$CONTENTS/Library/LaunchServices/awet-helper"
COOLER="$CONTENTS/MacOS/awet-cooler"
rm -rf "$APP" "$ROOT/build/Awet.dSYM"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Library/LaunchServices" "$CONTENTS/Resources/Licenses" "$CONTENTS/Frameworks"

combine() { # product destination
  local inputs=() dir
  for dir in "${BINARIES[@]}"; do inputs+=("$dir/$1"); done
  lipo -create "${inputs[@]}" -output "$2"
}
combine Awet "$EXECUTABLE"
combine awet-helper "$HELPER"
combine awet-cooler "$COOLER"

if [ -d Resources ]; then ditto Resources "$CONTENTS/Resources"; else echo "build-app: WARNING: no Resources folder" >&2; fi
# macOS reads the permission texts and the Services menu title in other languages from here.
ditto Packaging/en.lproj "$CONTENTS/Resources/en.lproj"
find "$CONTENTS/Resources" -name .DS_Store -delete
cp Packaging/Awet.icns "$CONTENTS/Resources/Awet.icns"
cp LICENSE "$CONTENTS/Resources/Licenses/Awet.txt"
cp THIRD-PARTY-NOTICES.md "$CONTENTS/Resources/Licenses/Third-party.md"
cp "$SPARKLE/LICENSE" "$CONTENTS/Resources/Licenses/Sparkle.txt"

cp Packaging/Info.plist "$CONTENTS/Info.plist"
set_plist() { plutil -replace "$1" -string "$2" "$CONTENTS/Info.plist"; }
set_plist CFBundleIdentifier "${AWET_BUNDLE_ID:-com.awet.app}"
set_plist CFBundleShortVersionString "$VERSION"
set_plist CFBundleVersion "$BUILD"
set_plist SUFeedURL "$FEED_URL"
set_plist SUPublicEDKey "$PUBLIC_KEY"
printf 'APPL????' >"$CONTENTS/PkgInfo"

# Awet is not sandboxed, so Sparkle's XPC services are not used; headers are only for compiling.
EMBEDDED="$CONTENTS/Frameworks/Sparkle.framework"
ditto "$FRAMEWORK" "$EMBEDDED"
for extra in XPCServices Headers PrivateHeaders Modules; do
  rm -rf "${EMBEDDED:?}/$extra" "${EMBEDDED:?}/Versions/B/$extra"
done
# Sparkle ships no Indonesian, and no English may be on screen.
mkdir -p "$EMBEDDED/Versions/B/Resources/id.lproj"
cp Packaging/sparkle-id.strings "$EMBEDDED/Versions/B/Resources/id.lproj/Sparkle.strings"

# 3. Search paths: only the system, plus the app's own Frameworks for the app. Anything else
#    (build folder, Command Line Tools) would let a file planted there be loaded.
rpaths() { otool -l "$1" | awk '/cmd LC_RPATH/ {r=1} r && $1 == "path" {sub(/^ *path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print; r=0}' | sort -u; }
# The "signature is now invalid" warning is expected: everything is signed below.
retool() { install_name_tool "$@" 2>&1 | { grep -v 'invalidate the code signature' || true; } >&2; }
only_rpaths() { # binary keep...
  local binary="$1" path keep found
  shift
  while IFS= read -r path; do
    found=0
    for keep in "$@"; do [ "$path" = "$keep" ] && found=1; done
    # Once per architecture slice; -delete_rpath removes it from all of them.
    [ "$found" = 1 ] || retool -delete_rpath "$path" "$binary"
  done < <(rpaths "$binary")
}
only_rpaths "$EXECUTABLE" /usr/lib/swift '@executable_path/../Frameworks'
rpaths "$EXECUTABLE" | grep -qxF '@executable_path/../Frameworks' ||
  retool -add_rpath '@executable_path/../Frameworks' "$EXECUTABLE"
# The helper runs as root and the cooler's guard must outlive a broken app: they may load nothing but system libraries.
for program in "$HELPER" "$COOLER"; do
  only_rpaths "$program" /usr/lib/swift
  FOREIGN="$(otool -L "$program" | awk '/^\t/ {print $1}' | grep -vE '^(/usr/lib/|/System/)' || true)"
  [ -z "$FOREIGN" ] || die "$(basename "$program") links non-system libraries: $FOREIGN"
done

if [ "$CONFIG" = release ]; then
  dsymutil "$EXECUTABLE" -o "$ROOT/build/Awet.dSYM" 2>/dev/null || echo "build-app: WARNING: no dSYM" >&2
  strip -rSTx "$EXECUTABLE" "$HELPER" "$COOLER"
  # #filePath puts this folder, with the builder's name in it, into the binary, and no compiler flag
  # remaps it. Overwrite it with a neutral path of the same length, so nothing else moves.
  FROM="$ROOT" perl -pi -e 'BEGIN { $to = "/awet" . "/" x (length($ENV{FROM}) - 5) } s/\Q$ENV{FROM}\E/$to/g' \
    "$EXECUTABLE" "$HELPER" "$COOLER"
  ! grep -aqF -e "$ROOT" -e "$HOME/" "$EXECUTABLE" "$HELPER" "$COOLER" || die "the binary still contains paths of this Mac"
fi

# 4. Sign from the inside out. The hardened runtime blocks injected libraries and debuggers, which matters
#    because the root helper trusts this app. Library validation is off (see Awet.entitlements): a
#    self-signed certificate has no team ID, so macOS would refuse to load Sparkle.
xattr -cr "$APP"
if [ "$SIGN_ID" != - ]; then
  trap close_signing_keychain EXIT
  open_signing_keychain
else
  echo "build-app: ad-hoc signature (development only)"
fi
sign() { codesign --force --sign "$SIGN_ID" --options runtime --timestamp=none "$@"; }
sign "$EMBEDDED/Versions/B/Autoupdate"
sign "$EMBEDDED/Versions/B/Updater.app"
sign "$EMBEDDED"
sign --identifier com.awet.helper "$HELPER"
sign --identifier com.awet.cooler "$COOLER"
sign --entitlements Packaging/Awet.entitlements "$APP"
codesign --verify --deep --strict "$APP"

echo "Awet $VERSION ($BUILD) $CONFIG: $APP"
echo "  architectures: $(lipo -archs "$EXECUTABLE")"
echo "  size: $(du -sh "$APP" | cut -f1) (executable $(du -h "$EXECUTABLE" | cut -f1), helper $(du -h "$HELPER" | cut -f1))"
echo "  feed: ${FEED_URL:-none (updates off)}"
codesign -d -r- "$APP" 2>&1 | grep '^designated' || true
