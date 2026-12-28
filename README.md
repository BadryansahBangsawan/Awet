# Awet

Awet keeps a Mac in good shape: it stops charging at a limit you choose, cleans the disk, removes apps completely, looks after the
SSD, and opens everything for a kind of work with one click. It lives in the menu bar and in the notch, together with a pixel mascot.
The app speaks casual Indonesian, and English.

![The charge limit](docs/images/battery.png)

macOS 14 or later. Charging control needs an Apple silicon MacBook; everything else works on any Mac.

## What it does

| Room | |
|---|---|
| **Ringkas** | The state of the Mac on one screen |
| **Baterai** | A limit and a level to start charging again, a cap on the watts that go into the battery, rules by day and hour, a pause when the battery is hot, history, Low Power Mode by itself, and chosen apps slowed down on battery. The limit holds while Awet is closed and while the Mac sleeps |
| **Bersihkan** | Caches, logs, developer and AI-tool leftovers, project folders, twin files, similar photos, and a map of what fills the disk. Everything is listed first. Caches that rebuild themselves are deleted, the rest goes to the Trash; the weekly clean puts all of it in the Trash |
| **Aplikasi** | Removes an app with everything that provably belongs to it, finds what removed apps left behind, updates apps |
| **Setup** | Apps, files, websites, Terminal commands, window places and a Mac mode for one kind of work. Opens by click, shortcut, schedule, display, disk or Wi-Fi |
| **Mac** | Processor, memory, temperature and network; the health of the SSD, what wrote to it today, a daily budget, safe unplugging |

| | |
|---|---|
| ![Cleaning](docs/images/clean.png) | ![Removing an app](docs/images/uninstall.png) |
| ![What fills the disk](docs/images/map.png) | ![The SSD](docs/images/ssd.png) |

The island in the notch shows agents (Claude Code, Codex), the battery, music, the calendar and more. The mascot tells what needs you.

![The island](docs/images/island.png)

## How the charge limit works

A small helper (`com.awet.helper`) runs as root and is the only part that writes charge keys. It checks the real battery current after
every change and says so when charging does not stop. When Awet is removed, normal charging comes back. One limit it cannot keep:
a Mac that is switched off charges to 100 %. Details: `docs/specs/cutoff-keras.md`.

## Install

Download the disk image from the [latest release](https://github.com/BadryansahBangsawan/Awet/releases/latest), drag Awet to Applications, then open it once through System Settings > Privacy &
Security > **Open Anyway**: Awet has no Apple Developer ID. After that it updates itself.

To remove it completely: Setelan > Copot Awet.

## Build

Only the Command Line Tools are needed, no Xcode.

```sh
scripts/build-app.sh                  # build/Awet.app
open build/Awet.app --args --demo     # sample data, cleans and changes nothing
scripts/test.sh                       # every test; plain `swift test` runs nothing without Xcode
gh workflow run mac.yml               # the same on a clean Mac at GitHub; also runs weekly and for every release
```

`CLAUDE.md` says where things are and which rules hold, `docs/releasing.md` how a version goes out.

## Licence

MIT. The cleaning engine began as PureMac. Other people's work and
its terms: `THIRD-PARTY-NOTICES.md`, also in the app under Setelan > Lisensi.
