#!/bin/bash
# Publish a release on GitHub. Sparkle in the app reads the feed of the release that is marked as the latest.
#
#   scripts/release.sh <version> [--dry-run]    build, sign, package, upload as a draft, check, publish, check again
#   scripts/release.sh rollback <version> [--dry-run]
#                                               offer an earlier release again (see the note it prints)
#
# <version> must match Packaging/VERSION. --dry-run does everything except upload. Needs `gh auth login` once.
#   AWET_FEED_URL   default Packaging/FEED_URL, "https://github.com/<owner>/<repository>/releases/latest/download/appcast.xml"
#   AWET_SIGN_ID    default "Awet Signing"
#   AWET_ED_KEY_FILE    Sparkle private key in a file; default is the keychain account "awet"
#   AWET_SKIP_TESTS=1   only with --dry-run or a loopback feed
# A loopback feed is for scripts/tests/update-e2e.sh, which puts a stand-in for `gh` first in PATH.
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
LOCAL=0
if [[ "$FEED_URL" =~ ^http://127\.0\.0\.1:[0-9]+/([^/]+/[^/]+)/releases/latest/download/appcast\.xml$ ]]; then
  LOCAL=1
elif [[ "$FEED_URL" =~ ^https://github\.com/([^/]+/[^/]+)/releases/latest/download/appcast\.xml$ ]]; then
  [ -z "${AWET_BUNDLE_ID:-}" ] || die "AWET_BUNDLE_ID is only for local tests"
else
  die "Packaging/FEED_URL must be https://github.com/<owner>/<repository>/releases/latest/download/appcast.xml"
fi
REPO="${BASH_REMATCH[1]}"
BASE="${FEED_URL%/latest/download/appcast.xml}"
TAG="v$VERSION"
command -v gh >/dev/null || die "gh is missing: brew install gh, then gh auth login"

OUT="$ROOT/build/release/$VERSION"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/awet-release.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

same_file() { cmp -s "$1" "$2" || die "$3 does not match what was built"; }
same_as_public() { # url file
  local try
  # GitHub can need a moment until a release that was just published is the latest one everywhere.
  for try in 1 2 3 4 5 6 7 8 9 10; do
    if curl -fsSL --max-time 600 -o "$WORK/public" "$1" 2>/dev/null && cmp -s "$WORK/public" "$2"; then
      echo "checked $1"
      return 0
    fi
    sleep 3
  done
  die "$1 is not what was uploaded. The release is public already: look at $BASE"
}
# One line for each release on GitHub, the newest first: tag, then "draft" or "public".
list_releases() {
  gh api "repos/$REPO/releases?per_page=100" >"$WORK/releases.json" || return 1
  python3 -I - "$WORK/releases.json" >"$WORK/releases" <<'PY'
import json, sys
releases = json.load(open(sys.argv[1]))
for r in sorted(releases, key=lambda r: r["published_at"] or "", reverse=True):
    print(r["tag_name"], "draft" if r["draft"] else "public")
PY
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

if [ "$MODE" = rollback ]; then
  list_releases || die "cannot read the releases of $REPO"
  grep -qxF "$TAG public" "$WORK/releases" || die "$VERSION was never published"
  mkdir "$WORK/old"
  gh release download "$TAG" --repo "$REPO" --dir "$WORK/old" || die "cannot download $TAG"
  for file in "Awet-$VERSION.zip" "Awet-$VERSION.dmg" appcast.xml; do
    [ -s "$WORK/old/$file" ] || die "$file is missing in the release $TAG"
  done
  if [ "$DRY" = 1 ]; then echo "dry run: the feed would offer $VERSION (build $(build_number "$WORK/old/appcast.xml"))"; exit 0; fi
  gh release edit "$TAG" --repo "$REPO" --latest >/dev/null || die "cannot mark $TAG as the latest"
  same_as_public "$FEED_URL" "$WORK/old/appcast.xml"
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
HEAD_COMMIT="$(git rev-parse HEAD)"
HELPER_BUILD="$(helper_build)" HELPER_HASH="$(helper_hash)"
[[ "$HELPER_BUILD" =~ ^[1-9][0-9]*$ ]] || die "cannot read HelperInfo.build"
SIGN_ID="${AWET_SIGN_ID:-Awet Signing}"
[ "$SIGN_ID" != - ] || die "a release cannot be ad-hoc signed"
[ "$LOCAL" = 1 ] || [ -d Resources ] || die "no Resources folder"
[ -n "${AWET_ED_PUBLIC_KEY:-}" ] || [ -s Packaging/SPARKLE_PUBLIC_KEY ] ||
  die "no Packaging/SPARKLE_PUBLIC_KEY: without it nobody could ever update (docs/releasing.md)"
awk -v version="$VERSION" '/^## /{on = ($2 == version); next} on' CHANGELOG.md >"$WORK/notes.md"
[ "$LOCAL" = 1 ] || grep -q '[^[:space:]]' "$WORK/notes.md" || die "CHANGELOG.md says nothing about $VERSION"

# A version goes out once, and Sparkle only offers a higher build.
if list_releases; then
  ! grep -qxF "$TAG public" "$WORK/releases" || die "$VERSION is already released: raise the version"
  ! grep -qxF "$TAG draft" "$WORK/releases" ||
    die "an unpublished draft of $TAG is on GitHub, maybe from a run that broke off: gh release delete $TAG --repo $REPO"
  # Without this check GitHub would quietly publish the commit of the old tag.
  ! gh api "repos/$REPO/git/ref/tags/$TAG" >/dev/null 2>&1 || die "the tag $TAG exists without a release: delete it or raise the version"
  newest="$(sed -n 's/ public$//p' "$WORK/releases" | head -1)"
  if [ -n "$newest" ]; then
    gh release download "$newest" --repo "$REPO" --pattern release-state --dir "$WORK" || die "cannot read release-state of $newest"
    mv "$WORK/release-state" "$WORK/state"
    highest="$(state_value BUILD)"
    [[ "$highest" =~ ^[0-9]+$ ]] || die "release-state of $newest holds no build number"
    [ "$BUILD" -gt "$highest" ] || die "BUILD_NUMBER $BUILD is not higher than $highest, which some copies already have"
    if [ "$HELPER_HASH" != "$(state_value HELPER_HASH)" ] && [ "$HELPER_BUILD" -le "$(state_value HELPER_BUILD)" ]; then
      die "the helper changed since the last release: raise HelperInfo.build, or installed helpers stay as they are"
    fi
  fi
  if [ "$DRY" = 0 ]; then
    [ "$(gh api "repos/$REPO" | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["private"])')" = False ] ||
      die "$REPO is not public: nobody could download the release"
    gh api "repos/$REPO/commits/$HEAD_COMMIT" >/dev/null 2>&1 || die "this commit is not on GitHub yet: push it first"
  fi
elif [ "$DRY" = 1 ]; then
  echo "release: WARNING: cannot read the releases of $REPO, earlier versions not checked" >&2
else
  die "cannot read the releases of $REPO (gh auth login?)"
fi

if [ "${AWET_SKIP_TESTS:-0}" = 1 ]; then
  [ "$DRY" = 1 ] || [ "$LOCAL" = 1 ] || die "tests cannot be skipped for a real release"
else
  scripts/test.sh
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
      <enclosure url="$BASE/download/$TAG/Awet-$VERSION.zip" length="$(stat -f%z "$ZIP")" type="application/octet-stream" sparkle:edSignature="$SIGNATURE"/>
    </item>
  </channel>
</rss>
XML
xmllint --noout "$APPCAST"

echo "built $OUT"
(cd "$OUT" && du -h ./* && shasum -a 256 ./*)
if [ "$DRY" = 1 ]; then echo "dry run: nothing uploaded"; exit 0; fi

# Nobody sees a draft, and publishing shows all of its files at once: no copy is ever offered half a release.
STATE="$OUT/release-state"
printf 'BUILD=%s\nHELPER_BUILD=%s\nHELPER_HASH=%s\n' "$BUILD" "$HELPER_BUILD" "$HELPER_HASH" >"$STATE"
gh release create "$TAG" "$APPCAST" "$STATE" --repo "$REPO" --draft --target "$HEAD_COMMIT" \
  --title "Awet $VERSION" --notes-file "$WORK/notes.md" >/dev/null || die "upload failed; nothing is public"
# One after another: gh sends the files of one command at the same time, and on a slow line GitHub gives up on the large ones (HTTP 408).
for file in "$ZIP" "$DMG"; do
  for try in 1 2 3 4; do
    gh release upload "$TAG" "$file" --repo "$REPO" --clobber && continue 2
    sleep 3
  done
  die "upload of $(basename "$file") failed; nothing is public. Delete the draft and try again: gh release delete $TAG --repo $REPO"
done
mkdir "$WORK/draft"
gh release download "$TAG" --repo "$REPO" --dir "$WORK/draft" || die "cannot read the draft back; nothing is public"
for file in "$ZIP" "$DMG" "$APPCAST" "$STATE"; do
  same_file "$file" "$WORK/draft/$(basename "$file")" "$(basename "$file") in the draft"
done
echo "uploaded $TAG as a draft"
gh release edit "$TAG" --repo "$REPO" --draft=false --latest >/dev/null || die "cannot publish the draft of $TAG"
same_as_public "$BASE/download/$TAG/Awet-$VERSION.zip" "$ZIP"
same_as_public "$BASE/download/$TAG/Awet-$VERSION.dmg" "$DMG"
same_as_public "$FEED_URL" "$APPCAST"
echo "released Awet $VERSION ($BUILD): $BASE/tag/$TAG"
