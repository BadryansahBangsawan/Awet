#!/bin/bash
# Publish a release to the update server.
#
#   scripts/release.sh <version> [--dry-run]    build, sign, package, upload, check the public URLs
#   scripts/release.sh rollback <version> [--dry-run]
#                                               offer an earlier release again (see the note it prints)
#
# <version> must match Packaging/VERSION. --dry-run does everything except upload.
#   AWET_FEED_URL   default Packaging/FEED_URL, ".../appcast.xml"
#   AWET_SIGN_ID    default "Awet Signing"
#   AWET_ED_KEY_FILE    Sparkle private key in a file; default is the keychain account "awet"
#   AWET_BUCKET     default awet-releases
#   AWET_R2_LOCAL   a wrangler --persist-to folder: publish to a local `wrangler dev` (testing)
#   AWET_SKIP_TESTS=1   only with --dry-run or AWET_R2_LOCAL
set -euo pipefail
source "$(dirname "$0")/env.sh"
cd "$ROOT"

die() { echo "release: $*" >&2; exit 1; }
usage() { die "usage: release.sh <version> [--dry-run] | release.sh rollback <version> [--dry-run]"; }

MODE=release DRY=0 VERSION=""
while [ $# -gt 0 ]; do
  case "$1" in
    rollback) MODE=rollback ;;
    --dry-run) DRY=1 ;;
    -*) usage ;;
    *) [ -z "$VERSION" ] || usage; VERSION="$1" ;;
  esac
  shift
done
[[ "$VERSION" =~ ^(0|[1-9][0-9]{0,3})(\.(0|[1-9][0-9]{0,3})){2}$ ]] || usage

FEED_URL="${AWET_FEED_URL:-$(if [ -f Packaging/FEED_URL ]; then tr -d '[:space:]' <Packaging/FEED_URL; fi)}"
BUCKET="${AWET_BUCKET:-awet-releases}"
if [ -n "${AWET_R2_LOCAL:-}" ]; then
  [[ "$FEED_URL" =~ ^http://(127\.0\.0\.1|localhost)[:/].*/?appcast\.xml$ ]] || die "a local run needs a loopback AWET_FEED_URL"
  R2=(--local --persist-to "$AWET_R2_LOCAL")
else
  [[ "$FEED_URL" =~ ^https://.+/appcast\.xml$ ]] || die "set Packaging/FEED_URL to https://<host>/appcast.xml"
  [ -z "${AWET_BUNDLE_ID:-}" ] || die "AWET_BUNDLE_ID is only for local tests"
  R2=(--remote)
fi
BASE="${FEED_URL%/appcast.xml}"

OUT="$ROOT/build/release/$VERSION"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/awet-release.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

r2() { (cd "$ROOT/server" && bunx wrangler r2 object "$@" "${R2[@]}"); }
put() { # key file content-type
  r2 put "$BUCKET/$1" --file "$2" --content-type "$3" >"$WORK/wrangler.log" 2>&1 ||
    { cat "$WORK/wrangler.log" >&2; die "upload of $1 failed"; }
  echo "uploaded $1"
}
http_status() { curl -sS --max-time 30 -o "$2" -w '%{http_code}' "$1" 2>/dev/null || true; }
same_as_public() { # url file
  curl -fsSL --max-time 600 -H 'Cache-Control: no-cache' -o "$WORK/public" "$1" || die "cannot download $1"
  cmp -s "$WORK/public" "$2" || die "$1 does not match what was uploaded"
  echo "checked $1"
}
# What was ever released, also after a rollback: Sparkle offers only a build above the one a copy has, and the app
# offers its helper again only when HelperInfo.build is higher.
state_value() { sed -n "s/^$1=//p" "$WORK/state" | head -1; }
helper_build() { sed -n 's/.*static let build = \([0-9]*\)$/\1/p' Sources/AwetBattery/Helper/HelperMessages.swift; }
helper_hash() {
  git ls-files -s Sources/AwetHelper Sources/AwetBattery/Control Sources/AwetBattery/Engine Sources/AwetBattery/Helper \
    Sources/AwetBattery/Reading Sources/AwetBattery/SMC Sources/AwetCore/Battery.swift Sources/AwetCore/ChargeRuleSchedule.swift |
    shasum -a 256 | cut -c1-64
}
build_number() { sed -n 's:.*<sparkle\:version>\([0-9]*\)</sparkle\:version>.*:\1:p' "$1" | head -1; }

publish_feed() { # version appcast
  printf '%s\n' "$1" >"$WORK/latest"
  put latest "$WORK/latest" text/plain
  put appcast.xml "$2" application/xml
  same_as_public "$FEED_URL" "$2"
}

if [ "$MODE" = rollback ]; then
  r2 get "$BUCKET/releases/$VERSION/appcast.xml" --file "$WORK/appcast.xml" >"$WORK/wrangler.log" 2>&1 ||
    { cat "$WORK/wrangler.log" >&2; die "$VERSION was never published"; }
  code="$(http_status "$BASE/download/$VERSION/Awet-$VERSION.zip" "$WORK/zip")"
  [ "$code" = 200 ] || die "the zip of $VERSION is not on the server (HTTP $code)"
  if [ "$DRY" = 1 ]; then echo "dry run: the feed would offer $VERSION (build $(build_number "$WORK/appcast.xml"))"; exit 0; fi
  publish_feed "$VERSION" "$WORK/appcast.xml"
  curl -fsSL --max-time 600 -o "$WORK/dmg" "$BASE/download/latest" || die "/download/latest fails"
  echo "rolled back: new downloads and not-yet-updated copies now get $VERSION."
  echo "Copies already on a newer build stay there (Sparkle never downgrades): to fix those,"
  echo "release the good code again with a higher version and BUILD_NUMBER."
  exit 0
fi

VERSION_FILE="${AWET_VERSION_FILE:-$ROOT/Packaging/VERSION}"
[ "$(sed -n 's/^MARKETING_VERSION=//p' "$VERSION_FILE")" = "$VERSION" ] || die "$VERSION_FILE does not say $VERSION"
BUILD="$(sed -n 's/^BUILD_NUMBER=//p' "$VERSION_FILE")"
[[ "$BUILD" =~ ^[1-9][0-9]*$ ]] || die "bad BUILD_NUMBER in $VERSION_FILE"
[ -z "$(git status --porcelain)" ] || die "the working tree is not clean"
HELPER_BUILD="$(helper_build)" HELPER_HASH="$(helper_hash)"
[[ "$HELPER_BUILD" =~ ^[1-9][0-9]*$ ]] || die "cannot read HelperInfo.build"
SIGN_ID="${AWET_SIGN_ID:-Awet Signing}"
[ "$SIGN_ID" != - ] || die "a release cannot be ad-hoc signed"
[ -n "${AWET_R2_LOCAL:-}" ] || [ -d Resources ] || die "no Resources folder"

# Versioned files are cached for a year, so a version is uploaded once. And Sparkle only offers a higher build.
code="$(http_status "$BASE/download/$VERSION/Awet-$VERSION.zip" "$WORK/zip")"
case "$code" in
  404) ;;
  200) die "$VERSION is already on the server: raise the version" ;;
  *) [ "$DRY" = 1 ] || die "the update server does not answer (HTTP $code): $BASE"
     echo "release: WARNING: $BASE does not answer, published versions not checked" >&2 ;;
esac
code="$(http_status "$FEED_URL" "$WORK/published.xml")"
if [ "$code" = 200 ]; then
  published="$(build_number "$WORK/published.xml")"
  [ -n "$published" ] || die "cannot read the build number of the published feed"
  [ "$BUILD" -gt "$published" ] || die "BUILD_NUMBER $BUILD is not higher than the published $published"
  if r2 get "$BUCKET/release-state" --file "$WORK/state" >"$WORK/wrangler.log" 2>&1; then
    highest="$(state_value BUILD)"
    [[ "$highest" =~ ^[0-9]+$ ]] || die "cannot read release-state in the bucket"
    [ "$BUILD" -gt "$highest" ] || die "BUILD_NUMBER $BUILD is not higher than $highest, which some copies already have"
    if [ "$HELPER_HASH" != "$(state_value HELPER_HASH)" ] && [ "$HELPER_BUILD" -le "$(state_value HELPER_BUILD)" ]; then
      die "the helper changed since the last release: raise HelperInfo.build, or installed helpers stay as they are"
    fi
  elif [ "$DRY" = 1 ]; then
    echo "release: WARNING: release-state not readable, highest build and helper not checked" >&2
  else
    cat "$WORK/wrangler.log" >&2
    die "cannot read release-state in the bucket"
  fi
elif [ "$code" != 404 ] && [ "$DRY" = 0 ]; then
  die "cannot read the published feed (HTTP $code)"
fi

if [ "${AWET_SKIP_TESTS:-0}" = 1 ]; then
  [ "$DRY" = 1 ] || [ -n "${AWET_R2_LOCAL:-}" ] || die "tests cannot be skipped for a real release"
else
  scripts/test.sh
  (cd server && bun install --frozen-lockfile && bun test && bun run typecheck)
fi

AWET_SIGN_ID="$SIGN_ID" AWET_FEED_URL="$FEED_URL" AWET_VERSION_FILE="$VERSION_FILE" scripts/build-app.sh release
APP="$ROOT/build/Awet.app"

rm -rf "$OUT"
mkdir -p "$OUT" "$WORK/dmg-root"
ZIP="$OUT/Awet-$VERSION.zip" DMG="$OUT/Awet-$VERSION.dmg" APPCAST="$OUT/appcast.xml"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
ditto "$APP" "$WORK/dmg-root/Awet.app"
ln -s /Applications "$WORK/dmg-root/Applications"
cp "Packaging/Cara buka pertama kali.txt" "$WORK/dmg-root/"
hdiutil create -quiet -volname Awet -srcfolder "$WORK/dmg-root" -fs HFS+ -format UDZO "$DMG"
hdiutil verify -quiet "$DMG"

SIGN_UPDATE="$(find "$SCRATCH" -path '*/artifacts/sparkle/Sparkle/bin/sign_update' -type f | head -1)"
[ -x "$SIGN_UPDATE" ] || die "sign_update not found under $SCRATCH"
if [ -n "${AWET_ED_KEY_FILE:-}" ]; then KEY=(--ed-key-file "$AWET_ED_KEY_FILE"); else KEY=(--account awet); fi
SIGNATURE="$("$SIGN_UPDATE" "${KEY[@]}" -p "$ZIP")" || die "sign_update failed"
# A key that does not match the app's public key would leave every installed copy unable to update.
PUBLIC_KEY="$(plutil -extract SUPublicEDKey raw "$APP/Contents/Info.plist")"
swift scripts/verify-update.swift "$ZIP" "$SIGNATURE" "$PUBLIC_KEY" ||
  die "the signature does not match the public key inside the app (wrong Sparkle key)"

cat >"$APPCAST" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Awet</title>
    <item>
      <title>$VERSION</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="$BASE/download/$VERSION/Awet-$VERSION.zip" length="$(stat -f%z "$ZIP")" type="application/octet-stream" sparkle:edSignature="$SIGNATURE"/>
    </item>
  </channel>
</rss>
XML
xmllint --noout "$APPCAST"

echo "built $OUT"
(cd "$OUT" && du -h ./* && shasum -a 256 ./*)
if [ "$DRY" = 1 ]; then echo "dry run: nothing uploaded"; exit 0; fi

# The feed goes last: until then installed copies keep seeing the previous release.
put "releases/$VERSION/Awet-$VERSION.zip" "$ZIP" application/zip
put "releases/$VERSION/Awet-$VERSION.dmg" "$DMG" application/x-apple-diskimage
same_as_public "$BASE/download/$VERSION/Awet-$VERSION.zip" "$ZIP"
same_as_public "$BASE/download/$VERSION/Awet-$VERSION.dmg" "$DMG"
put "releases/$VERSION/appcast.xml" "$APPCAST" application/xml
printf 'BUILD=%s\nHELPER_BUILD=%s\nHELPER_HASH=%s\n' "$BUILD" "$HELPER_BUILD" "$HELPER_HASH" >"$WORK/state"
put release-state "$WORK/state" text/plain
publish_feed "$VERSION" "$APPCAST"
same_as_public "$BASE/download/latest" "$DMG"
echo "released Awet $VERSION ($BUILD). Tag it: git tag v$VERSION"
