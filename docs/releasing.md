# Releasing Awet

Users get updates from the releases of this repository on GitHub. Sparkle in the app reads the file `appcast.xml` of the release that
is marked as the latest, once a day. The address is in `Packaging/FEED_URL` and is built into every copy, so the repository has to stay
public and keep its name.

## Once, before the first release

1. `scripts/make-certificate.sh` makes the certificate "Awet Signing" and a backup. Keep the backup in a second place. All
   versions must be signed with it: macOS keeps permissions, and the battery helper trusts the app, by this certificate.
2. The Sparkle key: `generate_keys --account awet` (in Sparkle's `bin` folder below the build folder). The private key stays in
   the login keychain; the public one is in `Packaging/SPARKLE_PUBLIC_KEY`. Made on 2026-12-31: never make another one, or no installed
   copy can update again. Its backup lies beside the one of the certificate, in `~/Library/Application Support/Awet-signing/`, encrypted
   with the same password (keychain item "Awet Signing backup"). Keep both files and that password in a second place too.
3. `gh auth login`, with an account that may write to this repository.

A version that goes out without the public key could never be updated, so the script refuses to make one.

## Every release

1. Raise `MARKETING_VERSION` and `BUILD_NUMBER` in `Packaging/VERSION`; add the version to `CHANGELOG.md`, whose text becomes the text
   of the release; commit and push. When the helper's code changed, raise `HelperInfo.build` too: only then Awet offers to replace
   the installed one. The script refuses to go on when either was forgotten; it compares with `release-state`, a small file in the
   newest release.
2. `scripts/release.sh <version> --dry-run` runs every test, builds, signs and packs, and uploads nothing.
3. `scripts/release.sh <version>` does the same, uploads everything as a draft, reads it back and compares it, and then publishes.
   Nobody sees a draft, so nobody is offered a half-uploaded version. GitHub makes the tag `v<version>`.
   The large files go up one after another, each with up to four tries. It still stops? Delete the draft and run it again.
4. Open an older Awet and let it update itself. 1.0.0 cannot: it was built without a feed and has to be replaced by hand.

`sign_update` asks once for the key in the keychain: "Always Allow". Where nobody can click, or on a new Mac, take the key from the backup
into a file that you delete afterwards, and pass it as `AWET_ED_KEY_FILE`:

```sh
export P="$(security find-generic-password -a awet -s "Awet Signing backup" -w)"
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass env:P -in Awet-Sparkle-key-backup.enc -out <file>
```

On a new Mac `generate_keys --account awet -f <file>` puts it back into the keychain.

First launch on another Mac needs "Open Anyway" (there is no Developer ID); the disk image holds a note that explains it.

Do not delete a release or change its files by hand: `release-state` of the newest one is how the next one knows what is already out.
`scripts/tests/update-e2e.sh` runs all of this with throwaway keys against a stand-in for GitHub.

## Take a release back

`scripts/release.sh rollback <version>` marks an earlier version as the latest again, for new downloads. Copies that already updated stay
where they are, because Sparkle never goes back: release the good code again with a higher version.
