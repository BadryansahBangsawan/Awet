# Build plan

Tick a box only after the check was run by the lead. Specs: `docs/specs/`. Decisions: `docs/adr/0001-foundation.md`.

## 1. Services (parallel)

- [x] A Battery: reader, SMC, five locks, watt cap, rules, history, helper, installer, simulator tests (nothing written to real hardware yet; see step 4)
- [x] B Cleanup: `CleanupService`, `DuplicateService`, `SpaceMapService` on the existing engine, extra junk places
- [x] C Apps: `AppsService`, three-layer uninstall with proof, leftovers, updates
- [x] D Old tests converted to Swift Testing
- [x] E Monitor: `SystemService`
- [x] F Agents: `AgentService`, quota, sessions, prompts
- [x] G Packaging: app bundle, certificate script, Sparkle, update server, release script (proven on a local server; real certificate, keys and deploy are in step 4)

## 2. Look (parallel with 1)

- [x] H Design system, window shell, Ringkas, Baterai/Sekarang, snapshots (a float drag with a real mouse is still to be tried)
- [x] I Island and mascot windows (six pages; full screen, external display, real music and trackpad swipes still to be tried live)
- [x] J Mascot sprite sheets (14 mascots x 16 states; checker passes; motion still to be watched live)

## 3. Screens (after H)

- [x] K Baterai: Jadwal, Aturan baru, Riwayat, cutoff gagal, batas watt, Hemat daya
- [x] L Bersihkan: all states, File kembar, Foto mirip, Peta ruang
- [x] M Aplikasi: Terpasang, Hapus app, Hapus selesai, Update, Sisa app
- [x] N Mac, Setelan, Pilih maskot, Halaman island
- [x] O First run, search, menu bar panel

## 3b. Added by the owner on 2026-12-22 (after the screens above)

- [x] P Jaga SSD: engine, then screens (`specs/jaga-ssd.md`); mascot and island tell it
- [x] Q Setup kerja: engine, then screens (`specs/setup-kerja.md`)

## 4. Together

- [x] App wired with real services, menu bar, Finder service, notifications
- [x] English strings
- [x] Every screen clicked through, light and dark, Reduce Motion, VoiceOver labels
- [x] Performance pass with sample data (Apple silicon, 2026-12-23): a minute after the window closes `footprint` says 36 MB, or 54 MB after
  every room was opened, the same after a second round (target 80 MB); open window 107 to 164 MB; about 0.2 s of CPU in five minutes; window on screen
  after 0.3 to 0.8 s. Tried and dropped: `malloc_zone_pressure_relief` after closing, no difference
- [ ] The same with the real services: memory over 24 hours, energy, own disk writes (together with the 72-hour log)
- [x] Island pages of order 2 and 3, except lyrics, equalizer, mixer, lock screen and accessories (`specs/island-maskot.md`)
- [ ] Hard cutoff tested on the owner's Mac (BatFi off, needs the owner), then the 72-hour log
- [x] Legacy folder removed, README, CHANGELOG, LICENSE notices rewritten for Awet
- [x] Code review, security review of the helper, audits of deletion, battery, setups and storage; every finding fixed or written down
- [x] First release: 1.1.0, 2026-12-31. The owner chose not to wait for the hardware test; the release text says so. 1.0.0 was only ever on the
  owner's Mac, without a feed, so it is replaced by hand once
- [x] The first update between two public versions, seen on the owner's Mac: 1.1.0 to 1.1.1 inside the app, 2027-01-01, settings and cooler kept

## 5. Small bugs and gaps (2026-12-23)

Asked by the owner: permissions once for everything, a deeper clean, and every small bug or missing part. Found by reading every module and by two
read-only audits. A box is ticked when the fix is merged with its test.

**Permissions**
- [x] One place that walks through every permission, in the first run and in Settings
- [x] Screen recording, calendar, camera and disk access given while Awet runs are noticed without a restart
- [x] Disk access counts as given only when TCC.db can be read
- [x] The notifications switch says so when macOS does not allow them
- [x] Open at login works for every app, not only for Awet (`402f161`)

**Clean**
- [x] More places: Chromium and Electron caches, old app versions, package stores, AI tools, Homebrew, simulators
- [x] Nothing in use is deleted: open files, running build tools, caches written a moment ago
- [x] The Trash is shown and can be emptied
- [x] A new exception takes its items off the list at once; an old scan is repeated
- [x] Clearing an app's cache frees the space; it only moved it to the Trash (`402f161`)

**Old or wrong numbers**
- [x] "Udah bersih" only after a scan (Ringkas, panel, rail)
- [x] Memory in the unit of the Mac: 16, not 17 GB
- [x] Free space, protection, snapshots, app updates and leftovers are read again while the app keeps running
- [x] Links open the page they name; search knows new and removed apps
- [x] Last opened is filled in, sizes stay between visits, the list keeps its order while measuring (`402f161`)

**Setups and agents**
- [x] Approving one command of an imported setup approves only that one
- [x] A retry keeps the other failures in the report; apps that stayed open are told
- [x] An active setup of days ago no longer blocks its own schedule
- [x] Opening an agent brings its window to the front; quotas expire; a tool installed later is found

**Island**
- [x] Opens on hover (`0239313`)
- [x] Timer and watch news make a sound and are said by the mascot
- [x] Changing the language keeps "Melek", the timer and a running chat
- [x] Pantau notices a process or folder that appears later
- [x] A click that needs disk access asks for it, instead of offering a check that finds nothing
- [x] A Mac without a battery says so; free space and an old junk size are told as they are

**Found while merging**
- [x] No internet is said, instead of "all apps are up to date"
- [x] A macOS update that is already installed is no longer offered
- [x] Started behind a locked screen, the island and the mascot rest at once; they kept moving until the next unlock
- [x] An open window rests behind a locked screen; macOS calls it visible there, so it kept reading and drawing every second

**Warning, report, memory, checks**
- [x] A closed battery tap is told: Ringkas, the island (else a notification) when the charger comes back or two hours later, never behind
  a locked screen; the modes the user chose are in the battery history
- [x] A problem report for the whole app (Setelan > Versi, Help menu, search), read on the owner's Mac: no name, path or disk name in it
- [x] Memory after a real scan of the owner's Mac: 130 MB with the window open, 73 MB a minute after it closed (was 250 to 275 MB, peak
  405 MB; now 139 MB). `malloc_zone_pressure_relief` was tried and gives nothing back on macOS 26
- [x] The live window tests run after the other groups, so a busy Mac no longer fails them
- [x] The whole test suite on a clean Mac at GitHub (`mac.yml`, on since 2026-12-27)
- [ ] The quick checks there are still switched off: `gh workflow enable checks.yml`

**Known, not started**
- [x] Update feed: GitHub Releases instead of a server of our own (2026-12-28)
- [x] Sparkle key (2026-12-31, with the owner's yes; the backup signs what the public key accepts)

## 6. A fuller island (2026-12-27)

Asked by the owner: the features Vorssaint's island has, in Awet's own look, and above all an island that is always on.

- [x] Always visible, also over full-screen apps; hidden until the pointer comes; a pin that keeps it open; right-click menu
- [x] A shortcut from any app, hover on or off, a copy on every screen
- [x] Closed island: AI quota or what goes on now; glances for a new song and the volume
- [x] Music: shuffle, repeat, lyrics
- [x] Accessories page
- [ ] By hand on a real Mac: full-screen apps, two screens, Spotify and Music, Bluetooth devices, `footprint` before and after

## 7. Cooling that holds, an island that flows (2026-12-31)

Asked by the owner after a day with 1.1.0: the cooling does not feel solid, the island is stiff when it opens and closes.

- [x] Level 1 comes back 5 s after a dew stop instead of 30 (`specs/alat.md`); "Ini ruang AC" beside the reason; a calm chip temperature
- [x] The island hangs from the edge in every frame, its page grows and shrinks with it, closing never swings (`specs/island-maskot.md`)
- [x] 1.1.1 on the real cooler, Mac idle: it fluttered, six starts a minute. Level 1 now needs 8° of room to come back early (1.1.2)
- [ ] 1.1.2 on the real cooler, idle and under load: share of the time it cools, plate dry
