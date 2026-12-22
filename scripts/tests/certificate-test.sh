#!/bin/bash
# Proves, with a throwaway certificate in throwaway keychains, that two different builds signed with it
# have the same designated requirement (what macOS remembers Full Disk Access by), that the script
# never overwrites or prints a secret, and that the backup restores the same identity.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/awet-cert.XXXXXX")"
export AWET_CERT_NAME="Awet Test $$"
export AWET_KEYCHAIN="$WORK/signing.keychain-db"
export AWET_SECRETS_KEYCHAIN="$WORK/secrets.keychain-db"
export AWET_BACKUP_P12="$WORK/backup/test.p12"
export AWET_FEED_URL=""
export AWET_VERSION_FILE="$WORK/VERSION"
cleanup() {
  security delete-keychain "$AWET_KEYCHAIN" 2>/dev/null || true
  security delete-keychain "$AWET_SECRETS_KEYCHAIN" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT
fail() { echo "certificate-test: $*" >&2; exit 1; }
keychains_before="$(security list-keychains -d user)"
security create-keychain -p throwaway "$AWET_SECRETS_KEYCHAIN"
security set-keychain-settings "$AWET_SECRETS_KEYCHAIN" # no auto-lock: the builds take longer than 5 minutes

"$ROOT/scripts/make-certificate.sh" >"$WORK/out.txt" 2>&1 || { cat "$WORK/out.txt"; fail "create failed"; }
cat "$WORK/out.txt"
for service in "Awet Signing keychain" "Awet Signing backup"; do
  secret="$(security find-generic-password -a awet -s "$service" -w "$AWET_SECRETS_KEYCHAIN")"
  ! grep -qF "$secret" "$WORK/out.txt" || fail "the output contains a password"
done
if "$ROOT/scripts/make-certificate.sh" >/dev/null 2>&1; then fail "a second create was not refused"; fi
echo "ok: second create refused, no password printed"

requirement() { codesign -d -r- "$1" 2>/dev/null | grep '^designated'; }
cdhash() { codesign -dvvv "$1" 2>&1 | grep '^CDHash='; }
build() { # version build
  printf 'MARKETING_VERSION=%s\nBUILD_NUMBER=%s\n' "$1" "$2" >"$AWET_VERSION_FILE"
  AWET_SIGN_ID="$AWET_CERT_NAME" "$ROOT/scripts/build-app.sh" debug >"$WORK/build-$1.log" 2>&1 ||
    { tail -30 "$WORK/build-$1.log"; fail "build $1 failed"; }
}
snapshot() {
  APP_REQUIREMENT="$(requirement "$ROOT/build/Awet.app")"
  HELPER_REQUIREMENT="$(requirement "$ROOT/build/Awet.app/Contents/Library/LaunchServices/awet-helper")"
  HASH="$(cdhash "$ROOT/build/Awet.app")"
}
build 1.0.0 1
snapshot
first_app="$APP_REQUIREMENT" first_helper="$HELPER_REQUIREMENT" first_hash="$HASH"

# The second build is signed with the identity restored from the backup.
security delete-keychain "$AWET_KEYCHAIN"
"$ROOT/scripts/make-certificate.sh" restore "$AWET_BACKUP_P12" >/dev/null || fail "restore failed"
build 1.0.1 2
snapshot
echo "app:    $APP_REQUIREMENT"
echo "helper: $HELPER_REQUIREMENT"
[ "$first_app" = "$APP_REQUIREMENT" ] || fail "app requirement changed: $first_app"
[ "$first_helper" = "$HELPER_REQUIREMENT" ] || fail "helper requirement changed: $first_helper"
[ "$first_hash" != "$HASH" ] || fail "both builds are the same binary"
[[ "$APP_REQUIREMENT" == *'identifier "com.awet.app" and certificate leaf = H"'* ]] || fail "unexpected requirement"
[[ "$HELPER_REQUIREMENT" == *'identifier "com.awet.helper" and certificate leaf = H"'* ]] || fail "unexpected requirement"
codesign --verify --deep --strict "$ROOT/build/Awet.app" || fail "verify failed"
security delete-keychain "$AWET_KEYCHAIN"
security delete-keychain "$AWET_SECRETS_KEYCHAIN"
[ "$(security list-keychains -d user)" = "$keychains_before" ] || fail "the keychain search list was not restored"
echo "PASS: two builds, same designated requirement; keychain search list unchanged"
