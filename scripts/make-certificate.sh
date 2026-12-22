#!/bin/bash
# Create the one certificate every Awet release is signed with, or restore it from its backup.
#
#   scripts/make-certificate.sh                  create (refuses when anything already exists)
#   scripts/make-certificate.sh restore <p12>    rebuild the keychain from the backup
#
# macOS ties Full Disk Access to this certificate: losing it, or making a new one, means every user
# grants the permission again and Sparkle updates need the Sparkle key alone to carry them over.
#
# Writes: a keychain of its own (AWET_KEYCHAIN), a .p12 backup (AWET_BACKUP_P12), and two generated
# passwords as items in the login keychain. No secret is printed.
set -euo pipefail
source "$(dirname "$0")/signing.sh"
umask 077

OPENSSL=/usr/bin/openssl # the system LibreSSL writes a .p12 that `security` can read
BACKUP="${AWET_BACKUP_P12:-$HOME/Library/Application Support/Awet-signing/Awet-Signing-backup.p12}"

die() { echo "make-certificate: $*" >&2; exit 1; }

has_secret() {
  security find-generic-password -a "$AWET_SECRET_ACCOUNT" -s "$1" ${AWET_SECRETS_KEYCHAIN:+"$AWET_SECRETS_KEYCHAIN"} >/dev/null 2>&1
}
store_secret() { # service value
  printf 'add-generic-password -U -a "%s" -s "%s" -w "%s"%s\n' "$AWET_SECRET_ACCOUNT" "$1" "$2" \
    "${AWET_SECRETS_KEYCHAIN:+ \"$AWET_SECRETS_KEYCHAIN\"}" | security_stdin
  [ "$(read_secret "$1")" = "$2" ] || die "could not store \"$1\" in the keychain"
}

new_keychain() { # p12 p12-password
  local password
  password="$($OPENSSL rand -hex 32)"
  store_secret "$AWET_KEYCHAIN_SECRET" "$password"
  mkdir -p "$(dirname "$AWET_KEYCHAIN")"
  printf 'create-keychain -p "%s" "%s"\n' "$password" "$AWET_KEYCHAIN" | security_stdin
  printf 'import "%s" -k "%s" -f pkcs12 -P "%s" -T /usr/bin/codesign\n' "$1" "$AWET_KEYCHAIN" "$2" | security_stdin
  # Lets codesign use the key without a dialog.
  printf 'set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "%s" "%s"\n' "$password" "$AWET_KEYCHAIN" | security_stdin
  security find-identity -p codesigning "$AWET_KEYCHAIN" | grep -qF "\"$AWET_CERT_NAME\"" ||
    die "the identity \"$AWET_CERT_NAME\" did not arrive in $AWET_KEYCHAIN"
}

report() {
  echo "identity: $AWET_CERT_NAME"
  security find-certificate -c "$AWET_CERT_NAME" -p "$AWET_KEYCHAIN" | $OPENSSL x509 -noout -fingerprint -sha1 -enddate
  echo "keychain: $AWET_KEYCHAIN"
}

case "${1:-create}" in
  create)
    [ ! -e "$AWET_KEYCHAIN" ] || die "refusing to overwrite $AWET_KEYCHAIN"
    [ ! -e "$BACKUP" ] || die "refusing to overwrite $BACKUP (use: restore \"$BACKUP\")"
    for item in "$AWET_KEYCHAIN_SECRET" "$AWET_BACKUP_SECRET"; do
      ! has_secret "$item" || die "a \"$item\" password already exists; restore from the backup instead"
    done
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    cat >"$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $AWET_CERT_NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF
    $OPENSSL req -x509 -newkey rsa:3072 -sha256 -nodes -days 3653 -config "$WORK/cert.cnf" \
      -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null || die "openssl could not make the certificate"
    BACKUP_PASSWORD="$($OPENSSL rand -hex 32)"
    export BACKUP_PASSWORD
    $OPENSSL pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$AWET_CERT_NAME" \
      -out "$WORK/backup.p12" -passout env:BACKUP_PASSWORD || die "openssl could not write the backup"
    store_secret "$AWET_BACKUP_SECRET" "$BACKUP_PASSWORD"
    new_keychain "$WORK/backup.p12" "$BACKUP_PASSWORD"
    mkdir -p "$(dirname "$BACKUP")"
    cp "$WORK/backup.p12" "$BACKUP"
    report
    echo "backup:   $BACKUP"
    echo
    echo "Now copy the backup file AND its password somewhere off this Mac. The password is shown by:"
    echo "  security find-generic-password -a $AWET_SECRET_ACCOUNT -s \"$AWET_BACKUP_SECRET\" -w"
    ;;
  restore)
    SOURCE="${2:?usage: make-certificate.sh restore <p12>}"
    [ -f "$SOURCE" ] || die "no file at $SOURCE"
    [ ! -e "$AWET_KEYCHAIN" ] || die "refusing to overwrite $AWET_KEYCHAIN"
    if ! PASSWORD="$(read_secret "$AWET_BACKUP_SECRET" 2>/dev/null)"; then
      read -r -s -p "Password of the backup: " PASSWORD
      echo
    fi
    new_keychain "$SOURCE" "$PASSWORD"
    report
    ;;
  *) die "usage: make-certificate.sh [restore <p12>]" ;;
esac
