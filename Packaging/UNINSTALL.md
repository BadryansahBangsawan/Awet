# What Awet leaves on a Mac

For "Copot Awet". `ID` is `com.awet.app`. Keep this list current: whoever adds a file that outlives the app adds it here.

## Order

1. Ask the helper to restore normal charging (all SMC charge keys back), and check it did.
2. Turn off the login item, if Awet added one (`SMAppService.mainApp.unregister()`).
3. Remove the helper (one admin prompt): `launchctl bootout system/com.awet.helper`, then its plist and binary.
4. Remove the user files below, reset permissions, then move the app to the Trash and quit.

## Needs admin (created by the helper installer)

| Path | What |
|---|---|
| `/Library/LaunchDaemons/com.awet.helper.plist` | the daemon job |
| `/Library/PrivilegedHelperTools/com.awet.helper` | the daemon binary, copied from `Awet.app/Contents/Library/LaunchServices/awet-helper` |

The two paths are the usual ones; the helper installer (battery) decides them, plus any state, log or socket files of
the daemon. Add those here when the installer is written.

## The user's files

| Path | Written by |
|---|---|
| `~/Library/Preferences/com.awet.app.plist` | settings, Sparkle's choices and last check (`defaults delete com.awet.app`, so the cache daemon forgets it too) |
| `~/Library/Caches/com.awet.app/` | URL cache and Sparkle's downloads (`org.sparkle-project.Sparkle`) |
| `~/Library/HTTPStorages/com.awet.app/` (and `.binarycookies`) | the update checks |
| `~/Library/Saved Application State/com.awet.app.savedState/` | window restoration |
| `~/Library/Application Support/Awet/` | `Setups/` (work setups), battery and SSD history, writes ledger. Goes to the Trash, so setups can be put back |
| `~/Library/Application Support/Sift/history.json` | cleanup history of the engine taken from Sift. **Shared with Sift.app**: rename it to `Awet` in the engine; until then never delete this folder while Sift is installed |
| `~/Library/Logs/Sift/cleanup.log` | the engine's cleanup log. Same warning |

## Permissions and system records

| What | How |
|---|---|
| Full Disk Access, Accessibility, Location, Automation, Calendar, Camera, folder access | `tccutil reset All com.awet.app`, while the app is still on disk (it fails for an unknown id). The Full Disk Access row can stay in the list; say so |
| Notifications entry | macOS drops it on its own after the app is gone |
| Finder service "Hapus pakai Awet" | comes from the app's Info.plist; goes with the app |
| Apple Intelligence profile (`com.sift.appleintelligence`), if the user installed it | cannot be removed silently: send the user to System Settings > General > Device Management |

## Not written by Awet itself

- `~/.claude` and `~/.codex` belong to those tools. If the agents feature ever adds a hook or a setting there, it must
  remove exactly that entry and nothing else.
- Files Awet moved to the Trash stay there.

## On the Mac that builds releases only (not on users' Macs)

`~/Library/Keychains/awet-signing.keychain-db`, `~/Library/Application Support/Awet-signing/` (certificate backup), the
login keychain items of account `awet`, and the Sparkle key. These are not leftovers: **never delete them**, losing them
breaks updates.
