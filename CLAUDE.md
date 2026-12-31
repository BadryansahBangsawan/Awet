# CLAUDE.md

Awet is a macOS app (14 or later, SwiftUI and AppKit): it stops charging at a limit, cleans the disk, uninstalls apps
completely, watches the Mac and its SSD, opens work setups, and lives in the notch with a pixel mascot. A Swift package, no Xcode
project. Updates come from the releases of this repository on GitHub.

## Commands

```sh
scripts/build.sh                 # debug build
scripts/build-app.sh             # build/Awet.app (ad-hoc signed; AWET_SIGN_ID="Awet Signing" for the real certificate)
open build/Awet.app --args --demo      # sample data, cleans and changes nothing; --welcome adds the first run.
                                       # The island's sound, downloads, camera and control pages are real.
scripts/test.sh [filter]         # all tests; NEVER plain `swift test`: without Xcode it runs nothing and exits 0
python3 scripts/strings.py       # every text has an English one; must say 0 problems
scripts/tests/update-e2e.sh      # a release and a real update against a stand-in for GitHub; after changes to release.sh or Sparkle
```

`scripts/env.sh` keeps build output in `~/Library/Caches/awet-build/<worktree>`; the repository lies on an external disk. After removing an enum
case or changing a stored type, a test run can crash (exit 139) or loop for ever, writing gigabytes, on old objects: delete that folder and build again.
A debug `awet-cooler <folder> --simulated <log>` steers a simulated cooler that goes on from its log; it is out of reach while `<log>.away` exists.

## Where things are

| Module | Holds |
|---|---|
| `AwetCore` | contracts (one protocol per service), `Demo/` services, `t()`, formatting |
| `AwetBattery`, `AwetHelper` | reading, hold engine, history; the root daemon `com.awet.helper`, the only thing that writes charge keys |
| `AwetEngine` | scanning, cleaning, duplicates, space map, uninstalling, app updates |
| `AwetMonitor`, `AwetStorage`, `AwetSetups`, `AwetAgents` | the Mac's vitals; SSD health and writes; work setups; Claude Code and Codex |
| `AwetCooler`, `AwetCoolerGuard` | the FunCooler: air and places, the ladder, the service; `awet-cooler`, the program that holds the connection and every safety rule (`GuardCore`) |
| `AwetUI`, `AwetScreens`, `AwetIsland` | parts, rooms of the window, notch island and mascot |
| `AwetApp` | `Composition.swift` joins real services and screens; menu bar, updates, notifications, removal |

Screens know only the protocols of `AwetCore`. Decisions: `docs/adr/`. Specs with checklists: `docs/specs/`. Progress: `docs/PLAN.md`.

## Rules

- Texts are casual Indonesian inside `t("...")`; the Indonesian text is the key in `Resources/strings/en.json`.
- Nothing is deleted without being listed first. Caches that rebuild themselves are deleted, everything else goes to the Trash, and the
  weekly clean puts all of it there. The scan decides, the click only confirms.
- The app runs all day: no timer, poll or animation while nobody looks. Measure with `footprint` before and after.
- Waiting for a `Process` that another thread started: `await process.waitForEnd()`. `waitUntilExit` can hang there for good.
- Blocking reads and waits run on a dispatch queue, not in a `Task`: Swift has only a few shared threads.
- A new file or setting outside the app goes into `Packaging/UNINSTALL.md` and into "Copot Awet" (`AwetRemoval`).

## Release

`docs/releasing.md`. The version is in `Packaging/VERSION`.

## Never

- Connect to the real cooler, or loosen a rule in `GuardCore`, without the owner at the Mac: it lies against the Mac, and a plate under the dew point
  makes water. `docs/specs/alat.md` has the commands that may be sent.
- Write an SMC key, install the helper or run it as root without the owner at the Mac (`docs/hardware-test.md`).
- Change or replace the signing certificate or the Sparkle key: installed copies would refuse every update. Never print or commit them.
- Test against real apps, real Library folders or the owner's windows. Fixtures and `--demo` only.
- Add a third-party dependency without asking.
