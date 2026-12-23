# Setup kerja

**Goal:** the owner clicks the mascot, picks a setup, and everything for that work opens in its place; or Awet offers it at the right moment.
**Status:** approved 2026-12-22 (features chosen by the owner; the decisions below are the lead's)

**Owner's words:** "maskot itu bukan sekadar maskot, kita bisa setup template work kita, nanti kebuka otomatis saat kita mau setupnya";
"saat ganti mode app lain di close otomatis jangan cuma sembunyikan".

## Decisions
- A setup holds: apps, files, folders, websites (with the browser to use), Terminal commands with their folder, window places, and a Mac
  mode (charge limit, keep awake, island pages).
- Switching closes the apps that are not in the new setup with a normal quit, as the owner asked. Never forced: an app with unsaved work asks
  by itself, and the switch goes on without it.
- Never closed: Finder, Awet, menu bar apps, apps on the user's "jangan ditutup" list, and a terminal that is still running something. The
  last one is asked first ("Herdr masih jalanin 6 kerjaan"), because closing it would kill running work.
- Opening is safe to repeat: what is already open is brought forward, not opened twice. Terminal commands run only once per opening.
- Commands run exactly as the user typed them, only in setups made on this Mac. A setup that came from a file shows its commands and asks
  before the first run. A "folder" in such a file that is really a program counts as a command. The yes covers only the items the question named;
  the setup counts as approved once nothing is left to ask. Export, import and copies never carry a yes to other items.
- Windows: Accessibility permission, asked when the user first adds window places. Without it everything else works. Places are stored per
  display set; a missing display puts windows on the main one. Moving windows between Spaces and full screen is not possible in a supported way.
- Automatic start: schedule, device plugged in (display or disk), Wi-Fi name. Each one either offers through the mascot (default) or opens at
  once. An automatic start never closes apps without offering first, unless the user switched that on for this setup. The yes to
  "Tutup yang lain?" closes only the apps it named (more than three are shown in the window first) and opens nothing again; the
  offer ends with the setup.
- After waking, automatic starts wait about ten seconds. A device that was connected before the sleep and comes back within a minute is not new.
- Wi-Fi needs the Location permission (macOS hides the name without it), asked only when the user adds a Wi-Fi trigger.
- Mac mode: the values from before are kept and come back on "Selesai", also after a crash or restart. The battery's hard safety rules win.
- A retry updates the last report instead of replacing it. An app that stayed open makes it unclean, unless the user chose to leave it.
- The active setup counts as open only while one of its apps runs; otherwise its triggers work again.
- The undo of a deletion leaves after 8 seconds on screen.

## Where it lives
- Its own room in the rail, between Aplikasi and Mac, because it is used every day; the quick doors are the mascot and the island. The approved
  frames of the other rooms still show five rooms; the app shows six.
- Screens: `riset-app-baterai/design`, `app-baterai.fig` page "Layar", previews 57 to 65 (dark: 57b to 65b); `awet-island.fig`, previews 66 to 68.

## Milestone 1: engine (`SetupService` in the core, own module)
- [x] Create, edit, duplicate, reorder, delete with undo; stored in one versioned file, written atomically, readable after damage
- [x] "Rekam yang lagi kebuka": running apps, Finder folders, and window places when permitted; browser tabs only from browsers that allow it
- [x] Opens items in order, waits for a slow app up to 20 s, reports each item: open, already open, not found, failed
- [x] Missing app, moved file, disk not plugged in: the rest still opens, and the report names what is missing
- [x] Switching: plan first (opens, closes, asks), then does it; a cancelled quit leaves that app alone; tests with fake apps
- [x] A terminal with running work is never closed without a yes
- [x] Window places restored within 2 points on one and on two displays, tested with Awet's own test windows
- [x] Terminal commands in Terminal.app and in the user's default terminal; quotes, spaces and apostrophes in a path are safe
- [x] Schedule: days and time, missed while asleep is offered after waking within 2 hours, time zone change, no double start
- [x] Device and Wi-Fi triggers fire once per connection, never at Awet's own start for something already connected
- [x] "Selesai" gives the Mac mode back; proven after a killed process
- [x] Export and import of one setup as a file; an unknown or newer version is refused with a clear text

Checked 2026-12-22: 70 tests, three of them live with small test apps. Only with stand-ins so far: two displays, a real Wi-Fi or
display trigger, tabs of a real browser, a command in the real Terminal.app.

## Milestone 2: screens
- [x] List of setups, with four templates: Ngoding, Kuliah, Bengkel, Meeting; a template proposes only apps that are installed
- [x] Editor: add by drop or picker, order by drag, triggers, Mac mode, "jangan ditutup"
- [x] Record flow with a choice of what to keep
- [x] Before switching: what opens, what closes; can be switched off per setup
- [x] While opening: progress per item; after: what is missing, with a fix
- [x] States: no setup, no Accessibility, no Location, missing item, import with commands
- [x] Mascot: click shows the setups, the bubble offers one ("Jam 9. Buka Ngoding?"), the mascot acts it out
- [x] Island page and a keyboard shortcut per setup; search finds setups
- [x] Indonesian and English, VoiceOver, keyboard, Reduce Motion

## Not in this feature
- Question at login: proposed, not chosen
- Sync between Macs: one Mac; the export file covers a move
- Restoring the page state inside a browser tab: only its address can be opened
