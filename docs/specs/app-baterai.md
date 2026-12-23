# Spec: macOS battery limiter (working name: Ambang)

Status: superseded on 2026-12-22 by `app-gabungan.md` (merged with the cleaning app). The feature table below still applies (12, slowing apps down on battery, uses macOS's own background mode); name, logo and design do not.

**User and job.** A MacBook owner who stays plugged in most of the day and wants the battery held at a
level they choose, without checking on it. Done = the limit holds, and the app says why the Mac is or is not charging.

**Design idea.** An Indonesian water tank (tandon) with its two hanging floats. Water = charge, upper
float = where charging stops, lower float = where it starts again. The floats are the control: drag them.

| # | Feature | Taken from | Release |
|---|---|---|---|
| 1 | Limit 50-100% and resume level, on every backend | BatFi, AlDente Pro | 1 |
| 2 | Verified cutoff: read the real battery current after each command; retry, then say so if it does not hold | BatFi (drift check), extended | 1 |
| 3 | Restore normal charging on crash and uninstall (quitting keeps the limit); always charge below a safe floor | BatFi, batt | 1 |
| 4 | Charge to 100%, run on battery, hold | BatFi, AlDente | 1 |
| 5 | Heat hold with a release margin | AlDente Pro, BatFi | 1 |
| 6 | "Kenapa": one plain sentence for the current state, plus a log of every change | not seen in the apps checked | 1 |
| 7 | Update guard: warn before a macOS update that is known to remove charge control | not seen in the apps checked | 1 |
| 8 | Clean uninstaller | requested in BatFi #32, #142 | 1 |
| 9 | Rules by time and place | BatFi | 2 |
| 10 | Full by a set time, also from a calendar event | Chargeberry (time); calendar not seen in the apps checked | 2 |
| 11 | Long history, calibration, settings export and import, CLI, Shortcuts | AlDente Pro, batt; export requested in AlDente #1103 | 2 |
| 12 | Low Power Mode at a level, slow down apps on battery | BatFi | 2 |

**Not built in 1.0.0:** the update guard (7; a macOS that breaks the limit is noticed by the proof of 2 and told), rules by place (9: a
place is only a name, day and hour decide), full by a set time (10), and of 11 calibration, settings export, CLI and Shortcuts.

**Not promised:** holding a limit while the Mac is off, stopping macOS's own calibration charge, limiting charge speed.

**Technology:** native Swift/SwiftUI + AppKit, `SMAppService` root helper, backend chosen by probing SMC keys. See `2-kelayakan-teknis.md`.

**"Not seen"** means not found in the products listed in `4-kompetitor.md` and one web search on 2026-12-22; it is not proof that nobody has it.
