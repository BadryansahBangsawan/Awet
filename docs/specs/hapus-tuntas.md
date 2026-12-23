# Spec: complete uninstall and deeper junk scan (Awet)

Status: built 2026-12-22, proven on fixtures only. The real password step, `tccutil`, `launchctl bootout` and `pkgutil --forget` have not run on a real app yet. Part of `app-gabungan.md`.

## What was measured

The old finder (`AppPathFinder`, `UninstallSelection`) was compiled outside the app and run read-only over the
24 third-party apps on the owner's Mac. Its result was compared with files whose owner is proven by the app bundle:
nested bundle identifiers, `com.apple.security.application-groups`, and launchd jobs that start a program inside the bundle.

| | Count |
|---|---|
| Files with a proven owner | 100 |
| Not found by the old finder | 4 (shared group containers of Zoom and WhatsApp) |
| Found, but not ticked by default | 37 |

Large folders found but not ticked: Claude 12.6 GB, Brave 6.8 GB, Recordly 4.3 GB, WhatsApp 2.0 GB, Discord 1.9 GB, Telegram 1.7 GB.

Fixture test (fake home, 7 files of one app): 4 of 7 stay behind with the default selection. Same result on two runs.

## Causes, in order of effect

1. `UninstallSelection.isHighConfidence` ticks only exact bundle-id names. Folders named after the app, embedded
   extensions, group containers and `<id>.updater` jobs are listed but unticked. This was a deliberate safety choice.
2. `OrphanSafetyPolicy` limits Leftovers to caches, logs, saved state, HTTP storage, WebKit and crash reports. What step 1
   leaves in Application Support, Containers, Preferences or LaunchAgents is never offered again.
3. The sensitivity setting is not connected: `settings.general.searchSensitivity` is only read by `SettingsView`;
   `AppState.defaultAppFileScanner` always uses the default and passes `entitlements: nil, teamIdentifier: nil`.
   The README promises both.
4. Background jobs are not stopped. No uninstall code calls `launchctl bootout`. With Zoom, three plists stay unticked,
   including `/Library/LaunchDaemons/us.zoom.ZoomDaemon.plist`.
5. Speed: a scan takes 7 to 12 seconds per app in an optimised build with five scans running at once;
   `matchesApp` recomputes the per-app conditions for every file.

## Second measurement: how deep the leftovers go (2026-12-22)

Read-only, names and sizes only, same 24 third-party apps. "Reach" was checked against `Locations.swift` and `AppPathFinder`.

| Layer | Found on this Mac | Before the rework |
|---|---|---|
| Per-user system cache `/var/folders/../C` | 41 folders of 23 apps, 310 MB | Never searched. `Locations.darwinCT()` (`Locations.swift:148`) means this folder but asks for `.cachesDirectory`, which is `~/Library/Caches` |
| System extensions | 3 still "activated enabled" for Proton VPN and Tailscale, neither app is installed | Not handled |
| Updater jobs of removed apps | 2 Google Keystone jobs and `GoogleUpdater`, Chrome is not installed | Listed at best, never stopped |
| Files of makers with no installed app | 25 items of 16 makers, 10 MB | Only caches, logs and similar are offered |
| Caches inside app folders (Application Support, containers) | 2,241 folders, 5.0 GB, 3.3 GB of it Brave | Mostly not scanned |
| Search depth | - | Two levels, three under `Library` (`AppPathFinder.swift:126`) |

The makers list is a name match, not proof; each item needs the evidence rules below before it is offered.

Do not trust apparent size. `com.brave.Browser.code_sign_clone` shows 8.4 GB but frees 0.7 MB: it is an APFS clone of the app.
Sizes must use the private size (`getattrlist`, `ATTR_CMNEXT_PRIVATESIZE`), or Awet promises space it cannot free.

## Three layers, as drawn on the uninstall screen

| Layer on screen | What | How it is removed |
|---|---|---|
| Permukaan | app bundle, caches | Trash |
| Dalam | login and data, settings, containers, app scripts, saved state, web storage | Trash |
| Akar | launch agents and daemons, login items, privileged helpers, system extensions, permissions, installer receipts, `/var/folders` items | stop first, then remove; see below |

- **Jobs and helpers:** `launchctl bootout`, then the plist and its program together.
- **Permissions:** `tccutil reset All <bundle id>` before the bundle goes, because the tool fails for an unknown id. Local
  Network access is reported not to be cleared by it.
- **Receipts:** use `pkgutil --files` as evidence first; `pkgutil --forget` only after the files are gone. It cannot be undone.
- **System extensions:** Awet cannot remove another maker's extension silently. Apple supports deleting the app in Finder or
  MDM; developers report that the first one can fail. So check `systemextensionsctl list` again
  after removing the app, and if the extension is still active say so and offer Login Items & Extensions. Never claim it is gone.
- **Background item list:** `sfltool resetbtm` resets every app's items, so Awet must not run it. `sfltool dumpbtm` asks for the
  administrator password every time; Awet reads `BackgroundItems-v<n>.btm` instead.
- **"0 File tertinggal"** is shown only after a second scan of all three layers. Otherwise the screen shows the real number.

## Rules for the new uninstall

- Collect evidence from the bundle before anything is removed: nested bundle ids, app groups, executable and product
  names (`CrProductDirName` for Chromium browsers), launchd jobs.
- Three groups: **Pasti milik app ini** (evidence, ticked), **Dibiarkan** (shared with another installed app, or the
  user's own files, unticked with the reason), and unclear matches (unticked).
- A name match counts as evidence only for an exact folder name that no other installed app also claims.
- Chat and login data is part of the app, is named on screen, and goes to the Trash.
- Order: scan again, quit the app, ask for the password once, stop its jobs, reset permissions, move files to the Trash, forget
  receipts, scan again, report what is left. No password: nothing is touched.
- Root only moves, never deletes and never changes an owner. It works only in folders no other program can swap, and puts back
  only the very same file. Such items stay owned by root in the Trash, so Finder may ask for the password when it is emptied.
- Root-owned apps in a subfolder of `/Applications` are refused, with the advice to use Finder.
- "Hapus cache" takes caches only, never cookies or web data, and only while the app is closed.
- "Balikin" brings back files. Permissions, services and receipts do not come back.
- Leftovers of a maker that still has another app here are shown unticked.
- Leftovers may offer Application Support, containers, preferences and jobs whose program is gone. They start ticked only with a
  sign that an app was here and left: a container it made, its installer record, or a service whose program is gone. An id
  that no app has is listed unticked, because command line tools have such folders too.

Simulated on the same 24 apps, these rules tick 58 more items, 18.4 GB. Two apps share the name "Claude", so that
12.6 GB stays unticked until the user decides.

## Rules for updating other apps

An update is installed only when the app is closed and the download has the same app id, a newer version, a macOS it runs on, and a
certificate from Apple for the same team. The swap is one step (`renamex_np`), so a power cut leaves the old or the new app.
App Store apps are only listed.

## Junk beyond the usual caches

| Place | Size on this Mac | Default |
|---|---|---|
| Browser and Electron caches inside Application Support (service worker, GPU, code cache) | 3.4 GB, 2.7 GB of it Brave | ticked when the app is closed |
| Gradle, Cargo, Maven caches | 4.6 GB | ticked, except Maven (may hold local builds) |
| Per-user system cache and temp (`/var/folders`) | 2.6 GB | only items older than 3 days, unticked at first |
| Android emulators (`~/.android/avd`) | 9.2 GB | unticked: they hold the emulator's data |

Sizes are upper bounds: some Claude caches are already covered by the AI catalogue. Each new root needs its own entry in the
allow-list of `CleaningEngine`.

### Project folders (chosen by the owner on 2026-12-23)

The user picks the folders; nothing is guessed on other disks. One item per project (the nearest repository, else the highest folder
with a project file), only for build folders git ignores. Ticked when nothing in the project changed for 14 days. Everything goes to the
Trash of its own disk, and what is on another disk does not count for the tank of this Mac. The other tiles do not wait for this scan:
3 million files take about a minute.

### Nothing in use

Before it ticks or deletes, Awet reads which files, folders and command lines all processes use. A cache whose owner is not known to be
closed must be quiet for 10 minutes. Old versions, models and recordings are never ticked. A list older than 6 hours is scanned
again when the page opens, and a new exception takes its items off the list at once.

### The Trash

Its size stands on the tank of the disk. Emptying it asks first, names the size and the number of items, and removes only what was
counted. The weekly clean never empties it. The button is hidden while a clean runs and on its result, where "Balikin" still works.

### Temporary files of agent sessions

`/private/tmp/claude-<user>` is one folder for all sessions, so it is never judged as a whole. Each session is one item in "Alat AI",
unticked, to the Trash. Left alone:

- a session with a running process (`~/.claude/sessions`), and a numbered folder that a running session names in its history;
- a closed session that changed less than a day ago, or three days when nothing says whose folder it is;
- anything with a repository, a socket or a mounted disk inside. All of this is checked again right before it goes.

### Old versions of developer tools

Only tools that say themselves which version they use. In "Developer", unticked, to the Trash, checked again right before it goes.
Rust is listed only when project folders are picked and all of them can be read: before that nobody knows which version is needed.

| Tool | Never listed |
|---|---|
| Rust (`~/.rustup/toolchains`) | the default, folder overrides, `stable` and the like, versions a picked project asks for, running ones |
| Claude Code (`~/.local/share/claude/versions`) | the version its command starts, running ones |
| Android system images | images an emulator starts from |
| Android NDK | the newest one |

Android build tools are left out: the Gradle plugin picks one by its own version, so an older one is not a sign that it is unused.

## Tests to write first

- `/var/folders/../C` is in the search list and an app's folder there is found.
- A cloned file reports its private size, not its apparent size.
- An active system extension after removal keeps the result above zero.
- The seven-file fixture: every proven file ticked, a shared group container not ticked.
- Two apps with the same name: neither gets the folder ticked.
- A job is stopped before its plist is removed; a failed stop is reported.
- After removal a second scan lists zero proven files.
- Existing `UninstallSelectionTests` and `OrphanPolicyTests` encode today's rules and must be changed knowingly.

## Sources

- System extensions stay after the app is deleted: https://developer.apple.com/forums/thread/785261 and https://obdev.at/blog/deletion-impossible-2
- Resetting permissions: https://developer.apple.com/documentation/xcode/resetting-access-to-protected-resources-in-macos
- Login and background items: https://support.apple.com/guide/deployment/depdca572563
- Clone sizes: https://eclecticlight.co/2026/09/05/when-the-finders-size-on-disk-is-misleading/
- Homebrew Cask Cookbook, `uninstall` (launchctl, quit, pkgutil): https://docs.brew.sh/Cask-Cookbook
- App Groups entitlement: https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.application-groups
- Mole, read for behaviour only (GPL-3.0, do not copy code): https://github.com/tw93/Mole
- Pearcleaner, read for behaviour only (Commons Clause, do not copy code): https://github.com/alienator88/Pearcleaner
