# Spec: Awet, one Mac care app

Status: built, not released. Name **Awet** and logo **Dua bejana** approved by the owner on 2026-12-22. 
Uninstall and junk scan are reworked: see `hapus-tuntas.md`.
Scope (owner, 2026-12-22): three things, all solid: cleaning, battery cutoff (`cutoff-keras.md`) and the island with its mascot (`island-maskot.md`).
Replaces the standalone battery app: `app-baterai.md` stays the source for the battery features (its table still applies).

**Decision (owner, 2026-12-22):** the owner's earlier cleaning app and the battery limiter become one app. The code lives in the private
repository `Awet` (public since 2026-12-27; folder `awet/`), started from the cleaning app's code with a fresh history. The old look and navigation are replaced; the scanning and removal engines are kept.

**User and job.** A MacBook owner who wants the battery held at a safe level and the disk kept roomy, without
watching either. Done = the limit holds, free space is known, and every removal is explained before it happens.

**Design idea.** Two water tanks. Battery: water is charge, two floats set where charging stops and starts again.
Disk: water is used space, sand at the bottom is what can safely go, and cleaning is "kuras" (draining the tank).

## Navigation: 19 menu items become 5, plus Settings

| Room | Holds | From the cleaning app |
|---|---|---|
| Ringkas | both tanks, live vitals, what needs attention | Overview, menu bar monitor |
| Baterai | Sekarang, Jadwal, Riwayat, Hemat daya | battery card in Performance; the rest is new |
| Bersihkan | Bisa dikuras, File kembar, Peta ruang | System junk, AI tools, Developer caches, Project junk, Installers, Large & old files, Mail files, Trash, Duplicates, Similar photos, Space explorer, device backups |
| Aplikasi | Terpasang, Update, Sisa app | Uninstaller, App updates, Leftovers |
| Mac | performance, startup items, local snapshots, protection, Apple features | Performance, Protection, Apple features |
| Setelan | scheduled cleaning, exclusions, history, language, permissions | Settings, schedule card in the sidebar |

Outside the window, also kept: menu bar monitor (now the popover), Finder service "Hapus pakai Awet". The old command-line tool is not part of Awet.

Peers read: CleanMyMac has six modules (MacStories review), Mole's menu has five entries (`mole` script, lines 237-241),
Pearcleaner has ten pages (`AppState.swift`, `CurrentPage`). Uninstalling has its own entry in 3 of 3, cleanup in 2 of 3.

## Sidebar

A slim dark rail. Each room is a vessel drawn from the logo's w, and it shows live state: the battery vessel holds the real
charge, the cleanup vessel shows sand only while there is something to drain, the apps vessel shows an orange block when an
update waits. An orange cord runs down from the top; its float carries the name of the open room, the only name on the rail, and slides there on a
change (instant with Reduce Motion). Name and exact numbers of the others appear in the tooltip and the VoiceOver label. Cmd+1 to Cmd+6 open the
rooms, Cmd+, opens Settings. The rail does not collapse: it is already 84 wide.

## Icons before text (owner, 2026-12-22)

- Objects are vessels (owner, 2026-12-22): no white box with an icon in it. The object itself is drawn as a container and its
  level is the data. A house filled to 60% is the 60% rule; a folder of sand is 24.6 GB of project leftovers. It stands on a
  thin shelf, with the number and one word below.
- Water is good or on, sand is junk, an orange residue is a warning, an empty vessel is off. A solid ink object holds no level:
  it is a plain setting or something Awet does not touch.
- App logos float in a jar. The switch is a small tube: water rises and lifts an orange ball.
- Content is centered. The tick or small action sits in the top right corner. The number in every tank is centered too.
- Tabs are icons; only the open tab also shows its name. No screen title, the rail already names the room.
- Readings are icon plus number. A status is icons too: bolt 80%, clock 14.20.
- Every icon has a tip on hover and on keyboard focus (what it is, plus the explanation that used to be on screen) and the
  same text as its VoiceOver label. Frame `Petunjuk ikon` shows the look.
- These stay in words: what is deleted for good and what goes to the Trash, delete buttons, app names the user must check,
  errors and permission requests.

## Rules kept from the cleaning app

- Nothing risky is preselected: large and old files, device backups and mail attachments start unchecked.
- The confirmation says what is deleted for good and what goes to the Trash, with sizes.
- Space counts as free only when it is: items in the Trash stay visible as sand until the Trash is emptied in Finder.

## Sizes

Window 808 x 600 (sidebar 84), menu bar panel 300 wide, body text 13, secondary 12, axis labels 12, tiles 138 x 166 (three across), objects 62-130, one shelf height per row.

## Special views

- **Aliran listrik** (Baterai, menu bar): plug, Mac and battery joined by pipes with a valve each. Adaptor closes the battery
  valve, Baterai closes the plug valve, 100 fills once. A second click returns to normal. This replaces the three mode buttons.
- **Peta ruang**: bubbles in one tank, area equals size, white is macOS and cannot be cleaned. A click opens the folder.
- **Hapus app**: the app is a plant and its leftovers are roots in three soil layers. See `hapus-tuntas.md`.
- **Fitur Apple**: bubbles that open System Settings.

## Motion

`design/demo-gerak.html` is the reference: open it in a browser and click. It is a demo, not app code.

| Moment | Motion |
|---|---|
| Water level changes | spring, with a ripple that starts where the cause is (inflow, float) |
| Limit float | hangs on a cord, follows the drag, swings and settles |
| Mode change | valve turns 90 degrees, flow stops or reverses, the plug drains |
| Kuras | objects empty one after another, grains fall, the tank drops with them |
| Peta ruang | bubbles push each other; the clicked one bursts into its contents |
| Hapus app | roots grow while scanning, then are pulled out bottom layer first |
| Sidebar | the orange float slides along its cord to the open room |

- Reduce Motion: every change jumps to its end state, no ripple, no grains.
- An app that saves battery must not spend it on waves: draw only while the window is visible, stop once the water is still,
  and keep the menu bar panel still when it is closed. Measure the energy use of the first build against this.
- Motion never delays an action or hides a result; numbers are right even if the animation is skipped.

## Screens

All drawn on page `Layar`: light in `design/app-baterai.fig`, dark in `design/app-baterai-gelap.fig` (one file per theme,
because Pairdraw refuses links above 10,000 nodes in a file).

| Room | Frames |
|---|---|
| Ringkas | baterai, disk, Cari (search, Cmd+K) |
| Baterai | sekarang (normal, 100%, adaptor, baterai), jadwal, Aturan baru, riwayat, hemat daya, cutoff gagal, Petunjuk ikon |
| Bersihkan | Bersihkan, konfirmasi, sudah, Rincian cache, File kembar, Foto mirip, Peta ruang, kosong, memindai, tanpa izin |
| Aplikasi | Aplikasi, Hapus app, Hapus selesai, Update app, Sisa app |
| Mac | kinerja, pengaman, fitur Apple |
| Setelan | Setelan, Pilih maskot, Halaman island |
| First run | Mulai, izin, limit |
| Menu bar | eight popover states |

- Apple features open the matching pane in System Settings; Awet does not claim to know or change their state.
- Update has an App Store tile because Awet cannot update those apps itself.
- A failed cutoff says "Masih ngecas" and offers retry, unplug and a copyable report. It never shows the limit as holding.
- File kembar always keeps one copy (lock); Foto mirip keeps the best shot (star).

## Settled while building (2026-12-22)

- Login and chat data are ticked by default on uninstall; they go to the Trash.
- Awet is a new app (`com.awet.app`) with new permissions; the earlier cleaning app keeps its own updates (`../adr/0001-foundation.md`).
- Two languages: Indonesian and English. The cleaning app's other eleven are not carried over.
- Added later: the room Setup (`setup-kerja.md`) and the SSD tab in Mac (`jaga-ssd.md`).
- After an update of the app the installed helper stays. Awet then offers to replace it (one admin prompt).
- The battery helper works without a Developer ID in the simulator; the real Mac is `../hardware-test.md`.

## Completeness

| Part | Verdict | Where | Proven |
|---|---|---|---|
| Updates: check, download, install, take back | Must-have | `scripts/tests/update-e2e.sh`: 1.0.0 updates itself to 1.0.1, a changed byte is refused, a rollback works | 2026-12-31, `45846de`, clean Mac at GitHub (run 52925737347): `update-e2e: PASS`, a real Sparkle update, a changed byte refused, a rollback |
| Update of the root helper | Must-have | offered on the battery page, panel, permission page and as a notification; `offersANewerHelper`, `anOldHelperIsToldOnceUntilItIsReplaced` | 2026-12-31: both tests pass; the button seen in a snapshot of the release build. Not yet replaced on a real Mac: the helper is the same as in 1.0.0 |
| Failure of the limit is told | Must-have | "Masih ngecas" on every surface and as a notification; helper tests with a battery that ignores the stop | 2026-12-31: `saysStillChargingWhenNothingWorks`, `cutoffFailureIsSaidOnceAndOnlyWhenItStays` pass; "Masih ngecas" seen in a snapshot. Simulated battery only |
| Restore after a mistake | Must-have | everything but caches goes to the Trash, "Balikin" for cleaning and uninstalling | 2026-12-31: `puttingBackRestoresTheFileTheHistoryAndNeverOverwrites`, `putBackRestoresFromTrashAndNeverOverwrites` pass on real files in test folders |
| Removal of Awet itself | Must-have | "Copot Awet", `RemovalTests`, `Packaging/UNINSTALL.md` | 2026-12-31: `removesInTheWrittenOrderAndLeavesOtherAppsAlone`, `removalRestoresChargingBeforeDeletingAnything` pass. Not run on a real installation |
| Data format changes | Must-have | new fields are optional; a file that cannot be read is kept aside | 2026-12-31: no stored type or setting of 1.0.0 was renamed or dropped (`git diff fondasi..alat`); the tests of damaged, older and newer files pass |
| Reports of faults | Must-have | a report of the whole app to copy: Setelan > Versi, the Help menu or search ("Salin laporan masalah"). States, counts and the last crashes, no names or paths (`ProblemReportTests`). A battery fault offers the battery part alone. Nothing is sent by itself | 2026-12-31: `ProblemReportTests` pass. Read on the owner's Mac on 2026-12-23: no name, path or disk name in it |
| A battery that stays empty by mistake is told | Must-have | "Keran baterai ketutup" on Ringkas; on the island, else as a notification, when the charger comes back or two hours after the tap was closed; `aClosedTapIsToldWhenTheChargerComesBack` | 2026-12-31: the test passes; "Keran baterai ketutup" seen in a snapshot of the release build |
| Backup of work setups | Must-have | export and import of a setup as a file | 2026-12-31: `a setup goes through a file ...` exports one and reads it back; damaged and foreign files are refused |
| Release and rollback from the docs | Must-have | `docs/releasing.md` | 2026-12-31: `release.sh 1.1.0 --dry-run` with the real certificate and key, exit 0; rollback in `update-e2e.sh` |
| Licences | Must-have | `THIRD-PARTY-NOTICES.md`, Setelan > Lisensi | 2026-12-31: the page seen in a snapshot of the release build, the files are in the app; Sparkle is the only package |
| Accounts, server data, roles | Not needed | the server only hands out files | |
| Usage statistics, crash upload | Not needed | nothing leaves the Mac | |
