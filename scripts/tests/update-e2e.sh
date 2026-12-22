#!/bin/bash
# The whole release path on this Mac, with throwaway keys: two releases through scripts/release.sh into a
# local `wrangler dev`, then a real Sparkle update from 1.0.0 to 1.0.1, a tampered download, and a rollback.
# Needs a clean working tree and `bun install` in server/. Leaves nothing behind.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/awet-e2e.XXXXXX")"
PORT="${AWET_E2E_PORT:-8791}"
BASE="http://127.0.0.1:$PORT"
BUNDLE_ID="com.awet.e2e$$"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

export AWET_CERT_NAME="Awet E2E $$"
export AWET_KEYCHAIN="$WORK/signing.keychain-db"
export AWET_SECRETS_KEYCHAIN="$WORK/secrets.keychain-db"
export AWET_BACKUP_P12="$WORK/backup.p12"
export AWET_BUNDLE_ID="$BUNDLE_ID"
export AWET_FEED_URL="$BASE/appcast.xml"
export AWET_R2_LOCAL="$WORK/r2"
export AWET_SIGN_ID="$AWET_CERT_NAME"
export AWET_ED_KEY_FILE="$WORK/ed.key"
export AWET_VERSION_FILE="$WORK/VERSION"
export AWET_SKIP_TESTS=1
source "$ROOT/scripts/env.sh"
source "$ROOT/scripts/signing.sh"

SERVER=""
stop_server() {
  [ -n "$SERVER" ] || return 0
  pkill -P "$SERVER" 2>/dev/null || true
  kill "$SERVER" 2>/dev/null || true
  wait "$SERVER" 2>/dev/null || true
  SERVER=""
}
cleanup() {
  stop_server
  close_signing_keychain
  "$LSREGISTER" -u "$WORK/installed/Awet.app" 2>/dev/null || true
  "$LSREGISTER" -u "$ROOT/build/Awet.app" 2>/dev/null || true
  security delete-keychain "$AWET_KEYCHAIN" 2>/dev/null || true
  security delete-keychain "$AWET_SECRETS_KEYCHAIN" 2>/dev/null || true
  defaults delete "$BUNDLE_ID" 2>/dev/null || true
  rm -rf "$HOME/Library/Caches/$BUNDLE_ID" "$HOME/Library/HTTPStorages/$BUNDLE_ID" \
    "$HOME/Library/Preferences/$BUNDLE_ID.plist" "$ROOT/build/Awet.app" "$ROOT/build/Awet.dSYM" "$ROOT/build/release/1.0.0" "$ROOT/build/release/1.0.1" "$WORK"
}
trap cleanup EXIT
fail() { echo "update-e2e: FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

security create-keychain -p throwaway "$AWET_SECRETS_KEYCHAIN"
security set-keychain-settings "$AWET_SECRETS_KEYCHAIN" # no auto-lock: the builds take longer than 5 minutes
"$ROOT/scripts/make-certificate.sh" >/dev/null || fail "certificate"
head -c 32 /dev/urandom | base64 >"$AWET_ED_KEY_FILE"
cat >"$WORK/public.swift" <<'SWIFT'
import CryptoKit
import Foundation
let text = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let seed = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines))!
print(try Curve25519.Signing.PrivateKey(rawRepresentation: seed).publicKey.rawRepresentation.base64EncodedString())
SWIFT
AWET_ED_PUBLIC_KEY="$(swift "$WORK/public.swift" "$AWET_ED_KEY_FILE")"
export AWET_ED_PUBLIC_KEY

(cd "$ROOT/server" && exec bunx wrangler dev --local --persist-to "$AWET_R2_LOCAL" --ip 127.0.0.1 --port "$PORT") \
  >"$WORK/server.log" 2>&1 &
SERVER=$!
for _ in $(seq 60); do curl -fs "$BASE/health" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$BASE/health" || { cat "$WORK/server.log"; fail "server did not start"; }
echo

version() { printf 'MARKETING_VERSION=%s\nBUILD_NUMBER=%s\n' "$1" "$2" >"$AWET_VERSION_FILE"; }
release() { "$ROOT/scripts/release.sh" "$@" >"$WORK/release.log" 2>&1; }
show() { grep -E '^(Awet |  |build-app|release|uploaded|checked|released|dry run|rolled)' "$WORK/release.log" || true; }
status() { curl -s -o /dev/null -w '%{http_code}' "$1"; }

version 1.0.0 1
release 1.0.0 --dry-run || { tail -30 "$WORK/release.log"; fail "dry run"; }
[ "$(status "$AWET_FEED_URL")" = 404 ] || fail "a dry run uploaded something"
ok "dry run uploads nothing"
release 1.0.0 || { tail -30 "$WORK/release.log"; fail "release 1.0.0"; }
show
ditto "$ROOT/build/Awet.app" "$WORK/installed/Awet.app"
version 1.0.1 2
release 1.0.1 || { tail -30 "$WORK/release.log"; fail "release 1.0.1"; }
show
ZIP="$ROOT/build/release/1.0.1/Awet-1.0.1.zip"
cp "$ZIP" "$WORK/good.zip"

if release 1.0.1; then fail "the same version was uploaded twice"; fi
version 1.0.2 2
if release 1.0.2; then fail "a release with an old build number was accepted"; fi
ok "a published version and a build number that does not grow are refused"

# What a client sees, served by the real Workers runtime.
curl -fsS -D "$WORK/h" "$AWET_FEED_URL" -o "$WORK/appcast.xml"
grep -iE '^(content-type|cache-control|etag|x-content-type)' "$WORK/h"
etag="$(sed -n 's/^[Ee][Tt]ag: *//p' "$WORK/h" | tr -d '\r')"
[ "$(curl -s -o /dev/null -w '%{http_code}' -H "If-None-Match: $etag" "$AWET_FEED_URL")" = 304 ] || fail "no 304"
url="$(xmllint --xpath 'string(//enclosure/@url)' "$WORK/appcast.xml")"
signature="$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$WORK/appcast.xml")"
length="$(xmllint --xpath 'string(//enclosure/@length)' "$WORK/appcast.xml")"
[ "$(xmllint --xpath 'string(//*[local-name()="version"])' "$WORK/appcast.xml")" = 2 ] || fail "feed build number"
[ "$url" = "$BASE/download/1.0.1/Awet-1.0.1.zip" ] || fail "feed url $url"
curl -fsS -D "$WORK/h" "$url" -o "$WORK/downloaded.zip"
grep -iE '^(content-type|content-length|content-disposition|cache-control)' "$WORK/h"
[ "$(stat -f%z "$WORK/downloaded.zip")" = "$length" ] || fail "length"
[ "$(curl -s -r 0-99 -o "$WORK/part" -w '%{http_code}' "$url")" = 206 ] || fail "no range"
[ "$(stat -f%z "$WORK/part")" = 100 ] || fail "range length"
curl -sI "$url" | grep -iqx "content-length: $length"$'\r' || fail "HEAD length"
[ "$(status "$BASE/download/1.0.1/latest")" = 404 ] || fail "unexpected path served"
ok "feed and download headers, 304, range, HEAD"

SIGN_UPDATE="$(find "$SCRATCH" -path '*/artifacts/sparkle/Sparkle/bin/sign_update' -type f | head -1)"
"$SIGN_UPDATE" --verify --ed-key-file "$AWET_ED_KEY_FILE" "$WORK/downloaded.zip" "$signature" || fail "sign_update --verify"
python3 -I -c 'import sys; p=sys.argv[1]; d=bytearray(open(p,"rb").read()); d[len(d)//2]^=1; open(sys.argv[2],"wb").write(d)' \
  "$WORK/good.zip" "$WORK/bad.zip"
if "$SIGN_UPDATE" --verify --ed-key-file "$AWET_ED_KEY_FILE" "$WORK/bad.zip" "$signature" 2>/dev/null; then
  fail "a changed byte passed sign_update"
fi
ok "sign_update --verify accepts the download and rejects one changed bit"

# A real update, by Sparkle: the installed 1.0.0 gets the test executable and is signed again.
SPARKLE_DIR="$(dirname "$(dirname "$SIGN_UPDATE")")/Sparkle.xcframework/macos-arm64_x86_64"
mkdir -p "$WORK/mod"
CORE=()
while IFS= read -r file; do CORE+=("$file"); done < <(find "$ROOT/Sources/AwetCore" -name '*.swift')
swiftc -parse-as-library -emit-module -emit-library -static -module-name AwetCore \
  -emit-module-path "$WORK/mod/AwetCore.swiftmodule" -o "$WORK/mod/libAwetCore.a" "${CORE[@]}"
swiftc -parse-as-library -module-name Harness -I "$WORK/mod" -L "$WORK/mod" -lAwetCore \
  -F "$SPARKLE_DIR" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
  "$ROOT/Sources/AwetApp/Update/LiveUpdater.swift" "$ROOT/Sources/AwetApp/Update/UpdateRecord.swift" "$ROOT/scripts/tests/update-harness.swift" -o "$WORK/harness"
APP="$WORK/installed/Awet.app"
cp "$WORK/harness" "$APP/Contents/MacOS/Awet"
plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$APP/Contents/Info.plist"
open_signing_keychain
codesign --force --sign "$AWET_SIGN_ID" --options runtime --timestamp=none \
  --entitlements "$ROOT/Packaging/Awet.entitlements" "$APP"
close_signing_keychain
requirement() { codesign -d -r- "$1" 2>/dev/null | grep '^designated'; }
before="$(requirement "$APP")"
installed_version() { plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist"; }

probe="$("$APP/Contents/MacOS/Awet" probe)"
echo "$probe"
[[ "$probe" == *"current=1.0.0 available=1.0.1 lastChecked=set"* ]] || fail "LiveUpdater did not see 1.0.1"
ok "LiveUpdater reports the new version"

put_zip() {
  (cd "$ROOT/server" && bunx wrangler r2 object put awet-releases/releases/1.0.1/Awet-1.0.1.zip --file "$1" \
    --local --persist-to "$AWET_R2_LOCAL" >/dev/null 2>&1) || fail "upload"
}
put_zip "$WORK/bad.zip"
code=0
"$APP/Contents/MacOS/Awet" install -AppleLanguages '(id)' >"$WORK/bad.log" 2>&1 || code=$?
grep '^harness' "$WORK/bad.log"
[ "$code" = 1 ] || fail "the tampered update ended with $code"
[ "$(installed_version)" = 1.0.0 ] || fail "the tampered update was installed"
grep -q "Update nggak lolos cek tanda tangan" "$WORK/bad.log" || fail "Sparkle did not speak Indonesian"
ok "Sparkle refuses the tampered download, and says so in Indonesian"

put_zip "$WORK/good.zip"
"$APP/Contents/MacOS/Awet" install >"$WORK/good.log" 2>&1 || true
grep '^harness' "$WORK/good.log" || true
for _ in $(seq 60); do [ "$(installed_version 2>/dev/null)" = 1.0.1 ] && break; sleep 1; done
[ "$(installed_version)" = 1.0.1 ] || { cat "$WORK/good.log"; fail "Sparkle did not install 1.0.1"; }
codesign --verify --deep --strict "$APP" || fail "installed app does not verify"
[ "$(requirement "$APP")" = "$before" ] || fail "designated requirement changed"
echo "$before"
ok "Sparkle installed 1.0.1 over 1.0.0; same designated requirement"
sleep 5
! pgrep -f "$APP/Contents/MacOS/Awet" >/dev/null || fail "the real Awet was opened: it would write into this user's Library"
ok "the installed update stayed closed"
# What one update leaves in the user's Library (the list in Packaging/UNINSTALL.md).
(cd "$HOME/Library" && find . -maxdepth 3 -name "*$BUNDLE_ID*" 2>/dev/null | sed 's/^/  left behind: /') || true

"$ROOT/scripts/release.sh" rollback 1.0.0 >"$WORK/release.log" 2>&1 || { cat "$WORK/release.log"; fail "rollback"; }
show
[ "$(curl -fsS "$AWET_FEED_URL" | xmllint --xpath 'string(//*[local-name()="version"])' -)" = 1 ] || fail "feed not rolled back"
curl -sI "$BASE/download/latest" | grep -i '^location: /download/1.0.0/Awet-1.0.0.dmg' || fail "latest not rolled back"
curl -fsSL "$BASE/download/latest" -o "$WORK/latest.dmg"
ok "rollback offers 1.0.0 again"

version 1.0.2 2
if release 1.0.2; then fail "a build that broken copies already have was accepted after the rollback"; fi
grep -q "which some copies already have" "$WORK/release.log" || { cat "$WORK/release.log"; fail "refused for another reason"; }
state() { (cd "$ROOT/server" && bunx wrangler r2 object "$1" awet-releases/release-state --file "$WORK/state" --local --persist-to "$AWET_R2_LOCAL" >/dev/null 2>&1); }
state get || fail "no release-state"
sed -i '' 's/^HELPER_HASH=.*/HELPER_HASH=other/' "$WORK/state"
state put || fail "release-state upload"
version 1.0.2 3
if release 1.0.2; then fail "a changed helper with the same HelperInfo.build was accepted"; fi
grep -q "raise HelperInfo.build" "$WORK/release.log" || { cat "$WORK/release.log"; fail "refused for another reason"; }
ok "after a rollback the build number still has to grow, and a changed helper needs a new build"

mkdir "$WORK/mount"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$WORK/mount" "$WORK/latest.dmg"
ls -l "$WORK/mount" | sed '1d' | awk '{ $1=$2=$3=$4=$5=$6=$7=$8=""; sub(/^ +/, ""); print "  dmg: " $0 }'
[ -L "$WORK/mount/Applications" ] && [ -d "$WORK/mount/Awet.app" ] || { hdiutil detach -quiet "$WORK/mount"; fail "dmg contents"; }
codesign --verify --deep --strict "$WORK/mount/Awet.app"
echo "  dmg app: $(lipo -archs "$WORK/mount/Awet.app/Contents/MacOS/Awet"), $(du -sh "$WORK/mount/Awet.app" | cut -f1)"
if strings -a "$WORK/mount/Awet.app/Contents/MacOS/Awet" | grep -F -e "$HOME" -e "$ROOT"; then
  hdiutil detach -quiet "$WORK/mount"
  fail "the release binary contains paths of this Mac"
fi
hdiutil detach -quiet "$WORK/mount"
ok "dmg holds Awet, an Applications link and the first-open notes; no local paths in the binary"

stop_server
# The stand-in again (the update replaced it): an unreachable feed must end quietly.
cp "$WORK/harness" "$APP/Contents/MacOS/Awet"
plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" 2>/dev/null
probe="$("$APP/Contents/MacOS/Awet" probe)"
echo "$probe"
[[ "$probe" == *"available=nil"* ]] || fail "unreachable feed"
ok "unreachable feed: no crash, no version offered"
echo "update-e2e: PASS"
