# Sourced by the signing scripts. The certificate lives in its own keychain (scripts/make-certificate.sh);
# that keychain's password is an item in the login keychain.
AWET_CERT_NAME="${AWET_CERT_NAME:-Awet Signing}"
AWET_KEYCHAIN="${AWET_KEYCHAIN:-$HOME/Library/Keychains/awet-signing.keychain-db}"
# Empty means the login keychain (the default for `security`).
AWET_SECRETS_KEYCHAIN="${AWET_SECRETS_KEYCHAIN:-}"
AWET_SECRET_ACCOUNT="awet"
AWET_KEYCHAIN_SECRET="Awet Signing keychain"
AWET_BACKUP_SECRET="Awet Signing backup"

read_secret() { # service
  security find-generic-password -a "$AWET_SECRET_ACCOUNT" -s "$1" -w ${AWET_SECRETS_KEYCHAIN:+"$AWET_SECRETS_KEYCHAIN"}
}

# Commands that carry a password go through `security -i`, so the password never appears in `ps`.
security_stdin() { security -i >/dev/null; }

user_keychains() { security list-keychains -d user | sed -E 's/^[[:space:]]*"(.*)"$/\1/'; }

# codesign only finds identities in keychains on the search list, so ours is added for this run.
SAVED_KEYCHAINS=()
open_signing_keychain() {
  [ -f "$AWET_KEYCHAIN" ] || { echo "signing: no keychain at $AWET_KEYCHAIN (run scripts/make-certificate.sh)" >&2; return 1; }
  local password line
  password="$(read_secret "$AWET_KEYCHAIN_SECRET")" || { echo "signing: keychain password not found" >&2; return 1; }
  printf 'unlock-keychain -p "%s" "%s"\n' "$password" "$AWET_KEYCHAIN" | security_stdin
  SAVED_KEYCHAINS=()
  while IFS= read -r line; do SAVED_KEYCHAINS+=("$line"); done < <(user_keychains)
  for line in "${SAVED_KEYCHAINS[@]}"; do
    [ "$line" = "$AWET_KEYCHAIN" ] && { SAVED_KEYCHAINS=(); return 0; }
  done
  security list-keychains -d user -s "${SAVED_KEYCHAINS[@]}" "$AWET_KEYCHAIN"
}

close_signing_keychain() {
  [ "${#SAVED_KEYCHAINS[@]}" -gt 0 ] || return 0
  security list-keychains -d user -s "${SAVED_KEYCHAINS[@]}"
  SAVED_KEYCHAINS=()
}
