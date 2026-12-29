# Alat: the cooler and the keyboard

**Goal:** the owner's FunCooler 6 Max follows the heat of the Mac by itself, without ever making the Mac wet, and stops
when nobody watches it. Later the same room takes over everything OpenHE does for the keyboard.
**Status:** approved 2026-12-29 (drawings, the order of the work; the decisions below are the lead's)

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
  a request to quit, the Mac going to sleep, no reading for 6 s, hot side 60° or more.
- **The dew limit is enforced inside the guard**, in every mode. It is told the lowest plate temperature; without one it takes 29°. It never
  accepts less than 10°. It looks at every reading (one a second) and at how fast the plate falls, and changes to fan only before the limit is reached.
- Lowest plate = dew point + 2°. Dew point: a room with AC is taken as 25° and 65 % = 18°, so 20°. "Ikut cuaca" uses Open-Meteo. Data older
  than 3 hours, no internet or no permission: 29°.
- A place belongs to a Wi-Fi name. New Wi-Fi, a hotspot and no Wi-Fi follow the weather, the careful choice; one tap changes it for good.
- Open-Meteo gets coordinates rounded to 0.1° (about 11 km) and nothing else. Asked at most once an hour, and only while cooling. Its name with a
  link stands on the page (CC BY 4.0). Free for non-commercial use only: selling Awet needs their paid plan.
- Chip temperature is the hottest of CPU and GPU, read without admin from keys Apple does not document. No readable key: fan only, and the user is told.
- Automatic: fan only below 50°, then 8 W from 50°, 14 from 57°, 18 from 64°, 25 from 70°, 40 from 75°. Up at once, down only after 30 s below
  the step minus 3°. "Senyap" is the same ladder up to level 2. "Maksimal" is level 5. All of them obey the dew limit.
- "Mati" turns off, checks 0 W and lets go of the connection, so the phone app can have it and nothing is read any more.
- No search runs by itself: a cooler that was found once is waited for by its identifier, which costs nothing. "Cari lagi" searches 15 s.
- The light is a plain switch, not "Ikut suhu chip" as drawn: the 6 Max only knows on and off.

## Milestone 1: heat, connection, dew, guard
- [ ] Chip temperature: CPU, GPU and the hottest, found on this Mac without a fixed list per model; compared with the load over a minute; nil, not 0, when unreadable
- [ ] The battery's temperature is no longer passed off as the Mac's: where a chip temperature exists the island shows that
- [ ] Every command and reading is encoded and decoded as in the table, negative plate temperatures and broken or short frames included
- [ ] Finds only names with `6max`; a phone of the same maker is never connected
- [ ] States: Bluetooth off, no permission, searching, not found, connected, lost and coming back, let go
- [ ] A lost link comes back by itself and the cooler gets the last wish again, but only if Awet still wants it
- [ ] Fan only from off goes through level 1; each command is checked in the readings and repeated, and a command that never works is reported
- [ ] Dew: the plate never goes below the limit in a simulated cooler that falls 2° a second; back to cooling only 3° above it
- [ ] Off and 0 W, each with its own test: pipe closed, Awet killed with SIGKILL, Awet frozen, SIGTERM, sleep, no readings, hot side
- [ ] A second guard waits until the first has finished, so a restart of Awet cannot mix two voices
- [ ] A guard that dies is started again, at most 3 times in 5 minutes, then the user is told
- [ ] Dew point per place: AC, weather, old data, no internet, no permission, new Wi-Fi, hotspot
- [ ] Mac asleep: the guard holds sleep back until 0 W, at most 10 s; after waking it stays off until Awet asks again
- [ ] After the work: two minutes of fan only, so the plate dries
- [ ] `awet-cooler` is in the app, signed, links system libraries only; Bluetooth text in Indonesian and English
- [ ] Nothing runs while the cooler is off or let go; CPU of Awet and guard measured while cooling
- [ ] **With the owner:** the real cooler finds, follows levels 1 to 5, turns off after Awet is killed, and after sleep
- [ ] **With the owner:** plate against the Mac under load, the fall per second is measured and the margin of 2° checked

## Milestone 2: automatic mode and screens
- [ ] The ladder with its fast up and slow down, "Senyap", "Maksimal", "Mati"; battery from 35° counts too; quiet at night; what happens without the charger
- [ ] Weak adapter: watts stay far under the level, so it goes down a step and says so
- [ ] Room "Alat" in the rail before Setelan, Cmd+7, found by search
- [ ] Page Pendingin: rig, big temperature, the 75° float, CPU, GPU and watts, modes, place, plate against dew, level, fan, last hour
- [ ] Rules page: ladder with handles, six cards, "Pakai aturan ini", "Balikin awal"
- [ ] Place page: lowest plate here, room and outside, places per Wi-Fi
- [ ] Not connected, searching, Bluetooth off, no permission, held back by dew, chip unreadable, weak adapter, guard failed; light and dark; long Wi-Fi names
- [ ] Island page and closed island; one line of news when dew holds it back; a switch in Setelan
- [ ] Problem report holds the cooler's state without names or places
- [ ] "Copot Awet" and `UNINSTALL.md` know the new files; Bluetooth is reset with the other permissions
- [ ] The keyboard tab is not shown before milestone 3

## Milestone 3: the keyboard (OpenHE), later
- [ ] Gets its own spec before it is built: all features of OpenHE v0.2.1 (owner, 2026-12-29), screens kb1 to kb7

## Completeness
| Part | Verdict | Where | Proven |
|---|---|---|---|
| Updates | Exists | Sparkle replaces the app; the guard ends with the old Awet and the new one waits for it (milestone 1) | |
| Fails halfway | Must-have | Milestone 1, the off list | |
| Who notices silence | Must-have | Milestone 1: guard restarts, then a notice | |
| Permissions | Must-have | Bluetooth asked when the user first searches, Location when they choose the weather | |
| Privacy | Must-have | Milestone 1: rounded coordinates only; test on the request | |
| Uninstall | Must-have | Milestone 2 | |
| Backup of rules and places | Not needed | Few settings, quick to set again | |

## Not in this feature
- Other Black Shark coolers: the 6 Pro has no command that really turns it off
- Humidity measured in the room: the cooler has no sensor for it. A cheap Bluetooth hygrometer could give the real number later

## Known limits
- The Mac loses power or crashes completely while cooling: nobody is left to turn the cooler off, and it probably keeps its level.
  Whether it does is part of the test with the owner. Taking its USB-C power from the Mac itself does not help either while the Mac sleeps.
- The AC room is an assumption, not a measurement. Doors open or AC off for long: choose "Ikut cuaca".
