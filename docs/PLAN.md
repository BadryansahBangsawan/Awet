# Build plan

Tick a box only after the check was run by the lead. Specs: `docs/specs/`. Decisions: `docs/adr/0001-foundation.md`.

## 1. Services (parallel)

- [x] A Battery: reader, SMC, five locks, watt cap, rules, history, helper, installer, simulator tests (nothing written to real hardware yet; see step 4)
- [ ] B Cleanup: `CleanupService`, `DuplicateService`, `SpaceMapService` on the Sift engine, extra junk places
- [ ] C Apps: `AppsService`, three-layer uninstall with proof, leftovers, updates
- [x] D Old tests converted to Swift Testing
- [x] E Monitor: `SystemService`
- [x] F Agents: `AgentService`, quota, sessions, prompts
- [x] G Packaging: app bundle, certificate script, Sparkle, update server, release script (proven on a local server; real certificate, keys and deploy are in step 4)

## 2. Look (parallel with 1)

- [x] H Design system, window shell, Ringkas, Baterai/Sekarang, snapshots (a float drag with a real mouse is still to be tried)
- [x] I Island and mascot windows (six pages; full screen, external display, real music and trackpad swipes still to be tried live)
- [x] J Mascot sprite sheets (14 mascots x 16 states; checker passes; motion still to be watched live)

## 3. Screens (after H)

- [ ] K Baterai: Jadwal, Aturan baru, Riwayat, cutoff gagal, batas watt, Hemat daya (still open: the row of apps that are slowed down on battery, app-baterai.md row 12, needs a service)
- [ ] L Bersihkan: all states, File kembar, Foto mirip, Peta ruang
- [ ] M Aplikasi: Terpasang, Hapus app, Hapus selesai, Update, Sisa app
- [ ] N Mac, Setelan, Pilih maskot, Halaman island
- [ ] O First run, search, menu bar panel

## 3b. Added by the owner on 2026-12-22 (after the screens above)

- [x] P Jaga SSD: engine, then screens (`specs/jaga-ssd.md`); mascot and island telling it comes with piece "news"
- [x] Q Setup kerja: engine, then screens (`specs/setup-kerja.md`); still to be clicked through in the running app

## 4. Together

- [ ] App wired with real services, menu bar, Finder service, notifications
- [ ] English strings
- [ ] Every screen clicked through, light and dark, Reduce Motion, VoiceOver labels
- [ ] Performance pass over the whole app, last of all: memory first (80 MB target, measured with `footprint` over 24 hours), then energy, start time and own disk writes
- [x] Island pages of order 2 and 3
- [ ] Hard cutoff tested on the owner's Mac (BatFi off, needs the owner), then the 72-hour log
- [ ] Legacy folder removed, README, CHANGELOG, LICENSE notices rewritten for Awet
- [ ] Code review, security review, release 1.0.0
