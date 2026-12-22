# Releasing Awet

Users get updates from the update server in `server/`, because this repository is private. Sparkle in the app reads
`https://<host>/appcast.xml` once a day.

## Once, before the first release

1. `scripts/make-certificate.sh` makes the certificate "Awet Signing" and a backup. Keep the backup in a second place. All
   versions must be signed with it: macOS keeps permissions, and the battery helper trusts the app, by this certificate.
2. The Sparkle key: `generate_keys --account awet` (in Sparkle's `bin` folder below the build folder). The private key stays in
   the login keychain; the public one goes into `Packaging/SPARKLE_PUBLIC_KEY`. Export a backup too.
3. The server: create the private R2 bucket `awet-releases`, then `cd server && bun install && bunx wrangler deploy`, and
   give the Worker its host name. Write `https://<host>/appcast.xml` into `Packaging/FEED_URL`.

A version that goes out without `FEED_URL` can never be updated: everyone has to download the next one by hand.

## Every release

1. Raise `MARKETING_VERSION` and `BUILD_NUMBER` in `Packaging/VERSION`; add the version to `CHANGELOG.md`; commit. When the helper's
   code changed, raise `HelperInfo.build` too: only then Awet offers to replace the installed one. The script refuses to go on
   when either was forgotten; it compares with `release-state` in the bucket, which a rollback does not touch.
2. `scripts/release.sh <version> --dry-run` runs every test, builds, signs and packs, and uploads nothing.
3. `scripts/release.sh <version>` does the same and uploads. The feed goes last, so nobody is offered a half-uploaded version.
   It downloads each file again from the public address and compares it.
4. `git tag v<version>`, push. Open an older Awet and let it update itself.

First launch on another Mac needs "Open Anyway" (there is no Developer ID); the disk image holds a note that explains it.

## Take a release back

`scripts/release.sh rollback <version>` offers an earlier version again to new downloads. Copies that already updated stay where they
are, because Sparkle never goes back: release the good code again with a higher version.
