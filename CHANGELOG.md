# Changelog

What changed for the people who use Awet.

## 1.1.2

- **FunCooler:** on a Mac that is already cool it no longer switches on and off every few seconds. That came with 1.1.1. Under load it cools as much as
  in 1.1.1.

## 1.1.1

- **FunCooler:** cools much more of the time in humid air. After the dew guard stopped it, it waited half a minute every time; now it goes on as soon as
  the plate is warm enough. The limit that keeps the Mac dry is the same.
- **FunCooler:** when the weather outside holds it back, one press on "AC is on" tells Awet that you sit in a room with AC, where the plate may get colder.
- **Chip temperature:** a calm mean of the last five seconds instead of a number that jumps.
- **Island:** opens and closes in one movement. It no longer comes loose from the edge of the screen, and what is on it grows and shrinks with it.

## 1.1.0

The first version on GitHub. It holds everything listed under 1.0.0 in `CHANGELOG.md`, and:

- **Tools:** a new room for the Black Shark FunCooler 6 Max. It follows the temperature of the chip, stays above the dew point so the Mac does not get
  wet, and is turned off when Awet quits, crashes or the Mac sleeps. Your own steps, quiet nights, and a place per Wi-Fi: a room with AC, or the
  weather. For the weather your area, rounded to about 11 km, goes to Open-Meteo. Awet tells you to unplug a cooler it cannot reach.
  The cooler starts by itself when it is plugged in: while Awet runs it stays connected, also when switched off, so the phone app cannot find it.
- **Temperature:** Ringkas and the island show the chip's. What they called the Mac's temperature was the battery's.
- **Island, always on:** let it stay over full-screen apps, or hide until the pointer comes. Pin it to keep it open. Open it from any app
  with a shortcut, and show it on every screen.
- **Closed island:** choose between your AI quota and what goes on now: the timer, the song or a Mac kept awake.
- **Music:** shuffle, repeat and lyrics. Lyrics are off at first, because they send the title, artist and length of the song to lrclib.net.
- **Accessories:** the battery of your Bluetooth devices.
- **Short notices** when a new song starts or the volume changes, if you want them.

Still being tested, so keep an eye on them:

- **The charging limit** passed its tests with a simulated battery. The long test on a real Mac is not done yet. If the battery goes past your
  limit, unplug the charger: that always stops it.
- **The FunCooler** was tested on one MacBook Air M4, not yet through a real sleep of the Mac. Unplug the cooler when you do not use it.
- Awet has no Apple Developer ID. The first time, macOS asks you to confirm it under System Settings > Privacy & Security ("Open Anyway").

## 1.0.0

First version.

- **Battery:** charging stops at your limit and starts again at the level you choose, also while Awet is closed or the Mac sleeps. A cap
  on the watts that go into the battery, rules by day and hour, a pause when it is hot, discharge to the limit,
  history of level and health, and a plain sentence that says why the Mac is or is not charging.
  Awet tells you when the battery tap is still closed and nothing charges.
- **Cleaning:** caches, logs, developer and AI-tool leftovers, project folders, twin files, similar photos and a map of the disk. You
  see every file first. Caches that rebuild themselves are deleted, the rest goes to the Trash. Pick the folders your projects are in,
  also on an external disk, to clean what their builds left behind. Temporary files of closed agent sessions and old versions of
  developer tools are listed too, never ticked for you. Nothing a running app or build uses is touched, and the Trash can be emptied here.
- **Permissions:** one page shows every permission Awet can use and asks for them one after the other. What you allow while Awet runs is
  noticed.
- **Apps:** remove an app with everything that provably belongs to it, clean up after apps that are gone, update apps.
- **SSD:** health, temperature, what wrote to it today, a daily budget, a warning about unusual writing, and safe unplugging that names
  the app that still holds the disk.
- **Work setups:** open apps, files, websites, commands and windows for one kind of work together, and close the rest.
- **Island and mascot:** agents, battery, music, calendar, timer and more in the notch; 14 pixel mascots that walk on your screen.
- **Something wrong?** "Copy problem report" puts the state of Awet on the clipboard, without names or paths. Nothing is sent.
- **Updates** arrive inside the app.
