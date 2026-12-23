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
- [ ] Release 1.0.0 (real certificate, Sparkle keys, update server; after the hardware test)
