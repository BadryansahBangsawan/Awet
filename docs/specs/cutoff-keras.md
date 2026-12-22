# Spec: hard cutoff

Status: built and proven in a simulator, 2026-12-22. Not yet run on real hardware: `../hardware-test.md`. Part of `app-gabungan.md`.

**Owner's request:** the cutoff must be aggressive and solid. With another app, the battery still gained a little while the Mac
ran from the adapter.

## Measured on the owner's Mac (BatFi 4.2.1, limit 80, history 15-22 December, read-only)

- 37 holds on the charger. In 2 of them the level rose from 80 to 81 while charging was reported as stopped: 70 minutes after
  the cutoff on 15 December, 23 minutes after it on 16 December. The other 35 never rose.
- In most holds the "is charging" flag stayed on for some seconds after the stop command, up to 56. macOS updates that flag late, so
  this is not proof of current flowing.
- BatFi's history has no current (mA), so the cause of the two rises is **not proven**. Candidates, to be separated by logging:
  1. the percentage is a rounded estimate and is corrected while the battery rests;
  2. a small current still enters the battery;
  3. the stop came at the top of a percent (80.9 shows as 80).

## Why the usual method leaks

The app sends "stop" and trusts it. BatFi decides on the whole percent, checks an ordinary drift for a minute before it re-applies, and
does not treat a level above the limit as a fault while the firmware names a hold (`ChargeHoldDrift.swift`). batt loops every 10 s
(`daemon.go:104`).

## Design: five locks

| Lock | What it does |
|---|---|
| 1. Early stop | Decide on raw mAh (`AppleRawCurrentCapacity` / `AppleRawMaxCapacity`), not the rounded percent, and stop slightly before the limit |
| 2. Proof | After each command read the signed battery current (mA) every second until it settles. Held = no inflow above the noise measured on this Mac |
| 3. Repeat | Inflow found: send again at once, then with growing gaps, and look for another app or macOS changing the same control |
| 4. Cut the adapter | Still flowing, or above the limit: run from the battery until back at the limit, then hold again |
| 5. Tell the truth | If lock 4 fails too, say "Masih ngecas" and offer to unplug. Never show the limit as holding |

- **Lock 4 is not run all the time.** Emptying and refilling costs battery wear, so it needs a dead band (start: 1% above the limit).
  With the lid closed, cutting the adapter can put the Mac to sleep; there, use locks 1-3 only and say "Turun pas layar dibuka".
- **The helper decides, not the window.** It keeps working when the app is closed. Before sleep it stops charging and checks
  again on wake. On crash, uninstall or a level under the safe floor it restores normal charging.
- **One controller only.** Awet finds BatFi, AlDente, batt and Apple's own limit and asks to turn them off before it starts.
- **Cannot promise:** exactly 0 mA at every instant, a hold while the Mac is off, or stopping macOS's own calibration charge.

## Settled while building (2026-12-22)

- Before sleep the helper stops charging and waits up to 25 seconds for the proof; macOS allows 30.
- A limit that was passed while the Mac slept is told once after waking.
- A temporary place (a mode with an end time) counts as present until it ends, also after a restart.
- The limit keeps working when Awet is closed. A removed app gives normal charging back.
- With FileVault nothing runs before the login after a restart, so charging is normal until then.

## Done when

- A 72-hour log on the owner's Mac (awake, asleep, lid closed, replugged, restarted) shows no rise above the limit, with
  raw mAh and mA for every sample. BatFi must be off during the run.
- Tests drive a fake battery that ignores the stop command, reports late, sleeps mid-charge, and crashes the helper.

BatFi is MIT and batt is GPL-2.0: behaviour may be studied, but no batt code may be copied.
