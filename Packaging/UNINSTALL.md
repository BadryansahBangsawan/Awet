# What Awet leaves on a Mac

For "Copot Awet". `ID` is `com.awet.app`. Keep this list current: whoever adds a file that outlives the app adds it here.

## Order

1. Ask the helper to restore normal charging (all SMC charge keys back), and check it did.
2. Turn off the login item, if Awet added one (`SMAppService.mainApp.unregister()`).
3. Remove the helper (one admin prompt): `launchctl bootout system/com.awet.helper`, then its plist and binary.
4. Stop the cooler's guard and wait until it ended, at most 25 s. A cooler out of reach stops the removal once: the user has to unplug it.
5. Remove the user files below, reset permissions, then move the app to the Trash and quit.

## Needs admin (created by the helper installer)

| Path | What |
|---|---|
| `/Library/LaunchDaemons/com.awet.helper.plist` | the daemon job |
| `/Library/PrivilegedHelperTools/com.awet.helper` | the daemon binary, copied from `Awet.app/Contents/Library/LaunchServices/awet-helper` |
| `/Library/Application Support/Awet/` | the helper's settings and state |

## The user's files

| Path | Written by |
|---|---|
| `~/Library/Preferences/com.awet.app.plist` | settings (the cooler's places are Wi-Fi names), Sparkle's choices and last check (`defaults delete com.awet.app`, so the cache daemon forgets it too) |
| `~/Library/Caches/com.awet.app/` | URL cache and Sparkle's downloads (`org.sparkle-project.Sparkle`) |
| `~/Library/HTTPStorages/com.awet.app/` (and `.binarycookies`) | the update checks |
| `~/Library/Saved Application State/com.awet.app.savedState/` | window restoration |
| `~/Library/Application Support/Awet/` | `Setups/` (work setups), battery, SSD and cleaning history, writes ledger, `saver-slowed.json`, `cooler.lock`, `cooler.running` (there while a cooler may run). Goes to the Trash, so setups can be put back |
| `~/Library/Logs/Awet/cleanup.log` | what was cleaned, one line each |

Only the paths above are Awet's. Never touch the folders of other apps.

Apps that Awet slowed down on battery run normally again as soon as it quits.

## Permissions and system records

| What | How |
|---|---|
| Full Disk Access, Accessibility, Bluetooth, Location, Automation, Calendar, Camera, folder access | `tccutil reset All com.awet.app`, while the app is still on disk (it fails for an unknown id). The Full Disk Access row can stay in the list; say so |
| Notifications entry | macOS drops it on its own after the app is gone |
| Finder service "Hapus pakai Awet" | comes from the app's Info.plist; goes with the app |

## Not written by Awet itself

- `~/.claude` and `~/.codex` belong to those tools. If the agents feature ever adds a hook or a setting there, it must
  remove exactly that entry and nothing else.
- Files Awet moved to the Trash stay there.

## On the Mac that builds releases only (not on users' Macs)

`~/Library/Keychains/awet-signing.keychain-db`, `~/Library/Application Support/Awet-signing/` (certificate backup), the
login keychain items of account `awet`, and the Sparkle key. These are not leftovers: **never delete them**, losing them
breaks updates.
