# Spec: island and mascot

Status: built 2026-12-22. Direction set by the owner: island and mascot together, many mascots to choose from, pixel art, adjustable size,
and a mascot that moves, talks and takes prompts. Drawn in `design/awet-island.fig` (11 frames); working demo in
`design/demo-maskot.html` (its source is in `design/maskot-sumber/`); settings screens `Pilih maskot` and `Halaman island` in the app files.

**Decision:** both run at the same time by default ("Dobel"). The island sits at the camera, the mascot stands on the desktop and
can be dragged anywhere. In settings the user can also choose only the island or only the desktop. Both read the same data.

**14 pixel mascots to start (chosen by the owner on 2026-12-22):** Oyen (cat) is Awet's own mascot and the default. The other 13 are original
characters: Tobi (frog raincoat), Luna (astronaut), Sekar (librarian), Jamu (mushroom), Pelita (lantern), Selam (diver), Duri (cactus),
Mendung (cloud), Bip (radio robot), Sengat (beekeeper), Ki Ombak (lighthouse keeper), Tala (astronomer), Bang Adon (baker). The seven
earlier ones besides Oyen were dropped. Characters from existing shows, games and films are not used, also not as a private pack. Every
mascot carries a small jar: its water is the lowest remaining AI quota. The laptop is plain silver with Awet's water drop, without Apple's logo.

**Size:** 7 steps, about 90 to 300 points tall, always a whole number of screen pixels so the art stays sharp. Slider in
`Pilih maskot`, plus `+` and `-` while the mascot has focus.

**Movement:** walks along the bottom of the screen, sits, naps, waves, hops; can be dragged and dropped on top of a window, where it stands and
walks. The eyes follow the pointer. States: santai, kerja (laptop), selesai, butuh kamu, kuota tipis, kuota habis (sleeps),
ngecas (cable), bersih-bersih (broom). No mascot may look like Vorssaint's (a coloured ball or robot); compare Bip with it before release.

**Bubble:** above the mascot; beside it when the open island would cover it.

**Hover:** a pointer that rests on the closed island for 0.2 seconds opens it on the page used last, and leaving closes it (owner,
2026-12-23). Passing over it, dragging across it or a full-screen app opens nothing. The keyboard stays with the app in front
until the first click inside. Closed with Escape or a swipe, it stays closed until the pointer comes back. The camera never starts
by hover, and news is only held, not opened.

**Always on, and the other ways to rest** (asked by the owner, 2026-12-27; Setelan > Halaman island > Cara tampil, and a right click on
the island). Automatic: gone while an app fills the screen, as before. Always on: also over full-screen apps. Hidden: only the pointer or
news brings it out. The pin keeps an open island open: a pointer that leaves and a click elsewhere do nothing, and it comes back after
a locked screen or a full-screen app. Escape, a swipe up or the pin itself end it. Opening on hover can be switched off, and
⌃⌥⌘I can open and close it from any app (off at first). A closed copy can stand on every other screen (off at first); a click brings
the island over.

**What the closed island shows** is a choice: the AI quota (default) or what goes on now: timer, song, a Mac kept awake.

**Glances.** A new song and a changed volume can be told for a moment (off at first). They follow events, never a poll. They make no
sound, wait in no line, are not kept in Notifikasi and never cover other news.

**Lyrics** come from lrclib.net and send the title, artist and length of the song, so they are off until the user switches them on, and
the switch says so.

**Accessories** reads macOS's own Bluetooth report (`system_profiler SPBluetoothDataType`) once when its page opens.

**Clicks and swipes:** the whole island answers a click, up to the edge of the screen and between two rows or tabs. Its window never
changes size while the button is down, and not at all when only a number changes. A list scrolls from anywhere on its page; a row
that goes on sideways moves before the page turns; only a page that fits closes with a swipe up. A page that ends above a pointer
that did not move stays open. `IslandLiveTests` holds all of this with real events.

**Opening and closing** is one movement (2026-12-31). The shape hangs from the edge of the screen in every frame; the page is laid out once at its
full size and drawn as large as the shape is at that moment; the logo and the number ride on the shape's edges. Opening swings a little, closing never does:
smaller than closed, the island would show the camera's edge. The window gets its room before the shape moves, and the island in it is as large as
the screen, so a window that changes its size moves nothing. (Until 1.1.0 the island took part in that change and came down from the edge by 129 points.)
With Reduce Motion it is a short fade. `IslandLiveTests` looks at the frames.

**Talking and prompting:** click the mascot, type, send. It answers in a speech bubble, typed out letter by letter.
- Questions about quota, battery and junk are answered by Awet itself, with live data and without using any AI quota.
- Other prompts go to the tool the user picked, Claude Code or Codex, in the project folder the user picked. Awet starts the
  unmodified tool that is already installed and signed in on the Mac (`claude -p --output-format stream-json`, `codex app-server --stdio`). It uses the
  user's own quota. Awet never offers a Claude login and never reads or stores a sign-in
  (https://code.claude.com/docs/en/legal-and-compliance).
- When the agent asks for permission, the bubble shows what it wants to run, with "Boleh" and "Jangan". Permission checks are never skipped.
  Requests queue: a second one waits behind the first.
- Deleting files always needs a click in the bubble, never only a typed sentence.
- Every bubble is also announced to VoiceOver.

**Adding mascots later:** Awet plays a sprite sheet per mascot (PNG, cells of 80 x 78, with a small JSON beside it in
`Resources/mascots`), so a new one needs no new code. Codex pet files have another layout and cannot be imported.
Characters shipped with Awet must be our own.

**Before selling:** the Claude logo in the island and the prompt field needs Anthropic's written permission; the plain text name "Claude Code" does
not. Check OpenAI's rules for its logo the same way. Without permission, use a neutral icon with the name.

**Island.** Closed: the logo of the AI tool in use left, what is left of its quota right, nothing else (owner, 2026-12-23). In use is the
tool at work, of two the one asked last; at rest the one used last. A tool that gives no answer shows "–", never the number of another.
A quota disappears at its reset, with one wake-up and no poll; Codex, which can be asked again, also 15 minutes after it was read.
Claude Code renews its own figure rarely (once after almost six hours, 2026-12-23), so that one stays and says how old it is.
Only without any AI tool: the mascot left, the timer or the battery right. The width never changes. It grows only for news: agent finished or needs you, quota low, cutoff failed, timer done, a watched
thing changed, SSD notices, safe to unplug, and setup offers when there is no mascot. News waits its turn, most urgent first.
Open: Agent, Mac, Baterai, Setup, Musik, Semua, Setelan.
A click on a session brings its app to the front, else opens the mascot chat, else the agent page.
A click on the mascot also shows the work setups (`setup-kerja.md`). Notifikasi shows only the news of Awet and the agents: macOS lets no app
read the notifications of others. Brightness has no control for the same reason: there is no supported way.

## All Vorssaint island pages, from its source (`NotchModule`, 16 pages)

| Order | Pages |
|---|---|
| 1, used by the owner today | agents, system |
| 1, Awet's own | battery and cutoff, cleaning |
| 2 | music (lyrics, equalizer), notifications, calendar, timer, downloads, volume and brightness, keep awake |
| 3 | clipboard, captures, files, scratchpad, mixer, camera, controls, tools, watch, lock screen, gestures, accessories |

The whole list is in scope. The order only says what is built first. **Not built yet:** equalizer and mixer per app (both need the
permission to record sound), lock screen (needs a private interface of macOS), brightness and keyboard light (no supported way), and
gestures other than swiping between pages. Awet has 20 pages, its own ones included.

## Rules

- **No Vorssaint code.** It is GPL-3.0-or-later; copying it would force Awet's source under the same licence for every buyer. Awet's
  island is written from scratch from observed behaviour. Its name, logo and look are protected separately (`TRADEMARKS.md`).
- **Quota source:** ask the installed Claude Code and Codex tools for the account's limits. Awet never reads or stores their
  sign-in. If a tool gives no answer, show "belum kebaca", never an old number as if it were new.
- **Off means not loaded.** A page that is off starts no timer, reader or window.
- **Memory:** on 2026-12-22 Vorssaint used 97 MB (peak 252 MB) and BatFi 30 MB plus its helper. Target for Awet with Agent, Mac and Baterai on and
  the main window closed: 80 MB or less in total, measured with `footprint`. This is a target, not a result.
- **Cheap movement:** at most 12 sprite frames a second. The mascot stops completely when the screen sleeps or is locked, or a full-screen app
  covers it. Reduce Motion keeps it standing and shows bubble text at once.
- Macs without a notch get a drawn one or the desktop mascot.
