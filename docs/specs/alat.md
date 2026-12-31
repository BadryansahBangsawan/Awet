# Alat: the cooler and the keyboard

**Goal:** the owner's FunCooler 6 Max follows the heat of the Mac by itself, without ever making the Mac wet, and stops
when nobody watches it. Later the same room takes over everything OpenHE does for the keyboard.
**Status:** approved 2026-12-29 (drawings, the order of the work; the decisions below are the lead's). Milestones 1 and 2 are built and tested
against a simulated cooler only. The real one was not steered by this code yet: that is what the open boxes are

Drawings: `riset-app-baterai/design/app-baterai.fig`, page "Alat: Pendingin"; previews `alat-*.png`.

## What the cooler can do (measured on the owner's own, 2026-12-29)

Bluetooth LE without pairing. Name contains `6max`: the only thing Awet searches by, because the maker's id also matches Xiaomi phones.
Service `0000A0A0-3C17-D293-8E48-14FE2E4DA212`, write `A001` without response, notify `A002`, first write 1.6 s after it is ready.

| Send | Effect |
|---|---|
| `05 06 20 00 00` | `8B 06 20 00 <plate> <hot side> <rpm lo> <rpm hi> <watts> ..`; temperatures are signed bytes |
| `06 05 00 00 04 <1-5>` | 8, 14, 18, 25, 40 W, seen in the readings within about 1 s |
| `06 05 00 00 FB 00` | off: 0 W, the fan stops within 2 to 3 s |
| `05 07 00 00 01` / `00` | fan only (2 W, about 3,400 rpm) / back to the level before. From off the fan stays still, so level 1 goes first |
| `05 01 00 00 00` / `03` | light on / off (from BlackSharkLib's notes, not tried here). There is no colour |

Never sent: `05 06 00 00 00`, and anything to the update characteristic `00010203-...2B12`.
No humidity comes from it. It takes one connection: while Shark Arsenal is open on the phone the Mac cannot see it.

## Decisions
- **The guard owns the connection**, not Awet: `awet-cooler`, a small program inside the app that Awet starts. Awet only tells it what it
  wants. So when Awet dies the link is still open, and off is one message away; nothing has to be found again first.
  Tried 2026-12-29: a child of a killed app keeps its Bluetooth permission and may even open a new session.
- The guard turns the cooler off, and checks for 0 W, on any of: the pipe to Awet closes, Awet's process ends, no word from Awet for 10 s (it hangs),
  a request to quit, the Mac going to sleep, no reading for 6 s, hot side 60° or more. Without a link it keeps trying for 5 minutes before it ends.
- **A mark on disk** (`cooler.running`, with the cooler's identifier) is written before the first command that starts anything and removed at a read 0 W.
  It outlives a crash of the guard, of Awet and a restart of the Mac: the next guard turns that cooler off, also when the mode is off.
- **Out of reach**: a cooler that may run and has had no link for 10 s is never shown as off. The user is told to unplug it, always as a macOS
  notification too. "Udah dicabut" ends the warning, because 0 W can no longer be read.
- **The dew limit is enforced inside the guard**, in every mode. It is told the lowest plate temperature; without one it takes 29°. It never
  accepts less than 10°. It looks at every reading (one a second) and at how fast the plate falls, and changes to fan only before the limit is reached.
  A higher level needs more room above the limit, 0.25° per watt: 3° for level 1, 10° for level 5. After the limit took a level back it climbs one
  level per 30 s, and for 10 minutes not to the level that was too much. A cooler that stands still within 2° of the limit stays off, because the fan
  only starts through level 1.
- **After a stop level 1 comes back after 5 s** once the plate is 8° above the limit again, else after 30 s. Measured on the owner's Mac at a limit of
  26°, chip 85 to 100° (2026-12-31): with 30 s every time it cooled 5 s and idled 30, a fifth of the time, and the plate swung between 28 and 38°. In a
  simulation fitted to that recording it now cools half of the time, plate 28 to 35°. What stops it did not change.
  1.1.1 asked for 5° only. Measured with it at 20°, chip 42°, "Maksimal" (2027-01-01): six starts a minute, most of them one second long, because the
  first second of level 1 takes up to 6°, and once the plate read 19°, one under the limit and one above the dew point. With 8° an idle Mac gets two starts
  a minute. Under a hot chip it is about five instead of 1.6, with smaller swings: fewer and smaller swings are what a Peltier lives longer with
  ([Ferrotec](https://thermal.ferrotec.com/technology/thermoelectric-reference-guide/thermalref10/)).
- **"Ini ruang AC"** stands beside the reason, on the page and on the island, while the weather's dew point holds the cooler back in a place whose air
  nobody chose. Awet cannot measure humidity: only the user knows that the AC is on.
- **The shown chip temperature is the mean of 5 s.** The sensors jumped between 65 and 100° from second to second. The ladder uses the readings.
- **Level 1 has a gentler dew rule** (measured on the Mac with the owner, 2026-12-30, limit 20°). The plate drops up to 5° in the first second, then at
  most 2° a second, and on a warm Mac it settles at 21 to 22°. Looking 4.2 s ahead took that start for a fall that goes on and stopped level 1 after one
  second, every time. It now looks 1.6 s ahead, at the last two seconds and at no more than 2° a second, and stops at the limit itself. If two writes in a
  row get lost the plate may dip 1° under the limit, still 1° above the dew point; none of 1516 questions got lost. Levels 2 to 5 fell 2 to 3° a second
  straight to the limit and keep the strict rule, so at 20° the cooler mostly works at level 1.
- Lowest plate = dew point + 2°. Dew point: a room with AC is taken as 25° and 65 % = 18°, so 20°. "Ikut cuaca" uses Open-Meteo. Data older
  than 3 hours, no internet or no permission: 29°.
- A place belongs to a Wi-Fi name. New Wi-Fi, a hotspot and no Wi-Fi follow the weather, the careful choice; one tap changes it for good.
  Without a Wi-Fi name (no permission, a cable) a choice lasts until the network changes. A name is stored only when chosen or while cooling.
- Open-Meteo gets coordinates rounded to 0.1° (about 11 km) and nothing else. Asked at most once an hour, and only while cooling. Its name with a
  link stands on the page (CC BY 4.0). Free for non-commercial use only: selling Awet needs their paid plan.
- Chip temperature is the hotter of CPU and GPU, read without admin from keys Apple does not document. For the CPU it is the sensor at 70 % from the
  coldest to the hottest: the hottest single ones jump 15° and more on an idle Mac. Under load it reads about 5° lower than those. No readable key: fan only, and the user is told.
- Automatic: fan only below 50°, then 8 W from 50°, 14 from 57°, 18 from 64°, 25 from 70°, 40 from 75°. Up at once, down only after 30 s below
  the step minus 3°. "Senyap" is the same ladder up to level 2. "Maksimal" is level 5. All of them obey the dew limit.
  Night makes Automatic quiet, not "Maksimal". With a closed lid it cools only when an external display is on.
- The cooler starts by itself as soon as it gets power (owner, 2026-12-30; the first reading was 18 W with the plate at 10°). So "Mati" turns off,
  checks 0 W and **keeps** the connection, or waits for the cooler, to turn it off when it is plugged in. The phone app cannot have it while Awet
  runs: the owner does not use that any more. With Awet closed, Bluetooth off or the Mac asleep nothing can stop it, and the page says so.
- No search runs by itself: a cooler that was found once is waited for by its identifier, which costs nothing. "Cari lagi" searches 15 s.
- The light is a plain switch, not "Ikut suhu chip" as drawn: the 6 Max only knows on and off.

## Milestone 1: heat, connection, dew, guard
- [x] Chip temperature: CPU, GPU and the hottest, found on this Mac without a fixed list per model; compared with the load over a minute; nil, not 0, when unreadable
- [x] The battery's temperature is no longer passed off as the Mac's: where a chip temperature exists the island shows that
- [x] Every command and reading is encoded and decoded as in the table, negative plate temperatures and broken or short frames included
- [x] Finds only names with `6max`; a phone of the same maker is never connected
- [x] States: Bluetooth off, no permission, searching, not found, connected, lost and coming back, let go
- [x] A lost link comes back by itself and the cooler gets the last wish again, but only if Awet still wants it
- [x] Fan only from off goes through level 1; each command is checked in the readings and repeated, and a command that never works is reported
- [x] Dew: the plate never goes below the limit in a simulated cooler that falls 2° a second; back to cooling only 3° above it
- [x] Off and 0 W, each with its own test: pipe closed, Awet killed with SIGKILL, Awet frozen, SIGTERM, sleep, no readings, hot side
- [x] A second guard waits until the first has finished, so a restart of Awet cannot mix two voices
- [x] A guard that dies is started again, at most 3 times in 5 minutes, then the user is told
- [x] Dew point per place: AC, weather, old data, no internet, no permission, new Wi-Fi, hotspot
- [x] Mac asleep: the guard holds sleep back until 0 W, at most 10 s; after waking it stays off until Awet asks again
- [x] After the work, "Mati" included: two minutes of fan only, so the plate dries
- [x] `awet-cooler` is in the app, signed, links system libraries only; Bluetooth text in Indonesian and English
- [x] No guard runs without a known cooler; with "Mati" it only waits, and the chip is not read unless someone looks
- [x] Plugged in while the mode is "Mati", it goes off by itself. On the real cooler the guard reconnected 4.5 s after a lost link, and found one that had
  started by itself at 8 W with the plate at 14°: 0 W read 2.8 s after connecting
- [ ] CPU of Awet measured while cooling. Measured (debug build, real chip sensors, simulated cooler): 0.06 s in 60 s for the service, 0.04 s for the
  guard. Still open: the island drawing the temperature, and Bluetooth's own share
- [x] The real cooler is found and turned off after the program that started the guard is killed with SIGKILL, from fan only and from level 1
- [ ] With the real cooler: the Mac going to sleep. Not tried, the owner has no time for it. What speaks for it: the rule is tested with a simulated cooler,
  the numbers of the system messages match Apple's header, and 15 real switch-offs took 1.7 s at most, of the 10 s that sleep is held back
- [ ] With the real cooler: levels 2 to 5 for longer. At a limit of 20° the dew rule stops them after seconds
- [x] Plate against the Mac under load: the fall per second is measured (2° at levels 1 to 3, 3° at level 5), and off shows in the next reading. With the
  guard and "Maksimal": level 1 ran 171 s in a row at 21° or more, chip under load, then 0 W read. The owner saw a dry plate after the first tests

## Milestone 2: automatic mode and screens
- [x] The ladder with its fast up and slow down, "Senyap", "Maksimal", "Mati"; battery from 35° counts too; quiet at night; what happens without the charger
- [x] Weak adapter: watts stay far under the level, so it goes down a step and says so
- [x] Room "Alat" in the rail before Setelan, Cmd+7, found by search
- [x] Page Pendingin: rig, big temperature, the 75° float, CPU, GPU and watts, modes, place, plate against dew, level, fan, last hour
- [x] Rules page: ladder with handles, six cards, "Pakai aturan ini", "Balikin awal"
- [x] Place page: lowest plate here, room and outside, places per Wi-Fi
- [x] Not connected, searching, Bluetooth off, no permission, held back by dew, chip unreadable, weak adapter, guard failed; light and dark; long Wi-Fi names
- [x] Island page and closed island; one line of news when dew holds it back; a switch in Setelan
- [x] Problem report holds the cooler's state without names or places
- [x] "Copot Awet" and `UNINSTALL.md` know the new files; Bluetooth is reset with the other permissions
- [x] The keyboard tab is not shown before milestone 3

- [ ] **With the owner:** the handles of the ladder with a real mouse and keyboard, the island page clicked, VoiceOver

Checked 2026-12-30: 1,775 tests; 3,000 random runs with guards killed at any moment, all ending at 0 W; two independent reviews.
Screens looked at as snapshots, light and dark.

## Milestone 3: the keyboard (OpenHE), later
- [ ] Gets its own spec before it is built: all features of OpenHE v0.2.1 (owner, 2026-12-29), screens kb1 to kb7

## Completeness
| Part | Verdict | Where | Proven |
|---|---|---|---|
| Updates | Exists | Sparkle replaces the app; the guard ends with the old Awet and the new one waits for it (milestone 1) |  |
| Fails halfway | Must-have | Milestone 1, the off list | 2026-12-30: simulated cooler, real processes, SIGKILL and freeze: 0 W |
| Who notices silence | Must-have | Milestone 1: guard restarts, then a notice | 2026-12-30: tests of the restarts and of the notice |
| Permissions | Must-have | Bluetooth asked when the user first searches, Location when they choose the weather | 2026-12-31: `bluetoothStartsOnlyWithAnOrderThatNeedsIt`, `unknownUntilWeatherIsNeeded`, `permissionIsAskedOrSettingsOpened` pass; both texts are in the app. macOS asked for Bluetooth at the first scan of the test program (2026-12-30), not yet inside Awet |
| Privacy | Must-have | Milestone 1: rounded coordinates only; test on the request | 2026-12-29: the real headers read by a local listener; one request for Jakarta |
| Uninstall | Must-have | Milestone 2 | 2026-12-30: tests of the order, the wait and the warning |
| Backup of rules and places | Not needed | Few settings, quick to set again | |

## Not in this feature
- Other Black Shark coolers: the 6 Pro has no command that really turns it off
- Humidity measured in the room: the cooler has no sensor for it. A cheap Bluetooth hygrometer could give the real number later

## Known limits
- The Mac loses power, or Awet and the guard are both killed, while cooling: until Awet runs again nobody is left to turn the cooler off, and it probably keeps its level.
  Whether it does is part of the test with the owner. Taking its USB-C power from the Mac itself does not help either while the Mac sleeps.
- While the link is lost nothing holds the dew limit.
- The mark holds one cooler. With two, one left on out of reach could be forgotten.
- The AC room is an assumption, not a measurement. Doors open or AC off for long: choose "Ikut cuaca".
