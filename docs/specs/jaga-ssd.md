# Jaga SSD

**Goal:** the owner sees how healthy each SSD is, what wears it, and gets told in time; the external SSD comes off without damage.
**Status:** approved 2026-12-22 (features chosen by the owner; the decisions below are the lead's)

## Decisions
- Health of the internal SSD comes from its own report (percentage used, spare, temperature, bytes written, errors), read without admin.
- A USB SSD does not report its health to macOS: the screen says "nggak bisa dibaca lewat USB" and never shows an estimate.
- Bytes per day come from the counters of each disk; the app list from the counters of each process. macOS hides
  those of system processes, so they are one row "Sistem". A process that lives shorter than one reading can be missed: the list says "sekitar".
- Readings: every 60 s while the feature is on, every 5 s only while the page is open. History: one row per disk, app and day, 90 days;
  of a finished day the 30 apps that wrote most, from 10 MB.
- Awet never stops a writer by itself. The user gets "Tutup app", a normal quit.
- A disk and its copy, which share a volume UUID, are two disks. After waking a volume is mounted again by its UUID, because macOS
  may have given its old name to another disk.
- Unmounting is always the normal kind, never forced. No defragmenting, no switching off swap: both do harm or nothing.
- Unusual writing: one app writes 5 GB in 10 minutes. One notice per app per 6 hours. "Biarkan app ini" silences it for good.

## Where it lives
- Tab SSD in the room Mac, second after Kinerja. Screens: `riset-app-baterai/design`, `app-baterai.fig` page "Layar", previews 50 to 56 (dark: 50b to 56b).

## Milestone 1: engine (`StorageService` in the core, own module)
- [x] Reports the internal SSD's health; a test feeds recorded raw reports, including a broken and an empty one
- [x] Lists external disks with "health not readable"; a disk that comes or goes appears and disappears without polling
- [x] Bytes written per disk per day; right after a restart (counter back at 0), after sleep, across midnight and after a time zone change
- [x] Bytes per app per day, helpers counted with their app; a reused process number never counts twice
- [x] Share of writing caused by full memory (swap), labelled as an estimate
- [x] Daily budget per disk: one notice when passed, none again that day, again the next day
- [x] Free space: notice under 10 %, once until it is above 12 % again
- [x] Safe eject: names the apps that hold the disk, ejects when free, reports the macOS reason when refused
- [x] Eject before sleep: off by default; when the disk is in use it stays mounted and the user is told after waking; remounted after waking
- [x] TRIM of an external SSD: read from the log of the last mount; answers yes, no or "belum ketahuan", also on macOS 27's new wording
- [x] History file is written at most every 10 minutes, atomically, and survives a damaged file (Awet must not wear the SSD itself)
- [x] CPU and bytes written by the feature itself measured over 10 minutes and put in the result

Checked 2026-12-22: 45 tests, health equal to smartctl, 0.87 s of CPU and 4 KB written in 10 minutes, a real eject on a disk image.
Not tried: a real sleep with eject before sleep on, a physical unplug, macOS 27's TRIM wording.

## Milestone 2: screens
- [x] Page SSD: one object per disk with life used (total written, hours, damaged data on hover; damaged data warns), temperature, written today against the budget, free space
- [x] Apps that write most today, with "Tutup app" and "Biarkan app ini"
- [x] History of 7, 30 and 90 days
- [x] Eject flow: free, in use (which apps), ejected, refused
- [x] States: first day without history, no external disk, health unreadable, life used above 80 %
- [x] Mascot and island tell it: budget passed, unusual writing, safe to unplug
- [x] Search finds the page; notices have a switch; Indonesian and English

## Not in this feature
- Backup reminder: proposed, not chosen by the owner
- Health of USB SSDs: macOS gives no way
- Slowing an app's writing down: no supported way per app

## Who tells it

One voice: island or mascot says an SSD notice, and macOS only when neither can be seen. A kind that is switched off is told nowhere.
"Masih ngecas" is the exception: it always goes to macOS notifications too, because it must not be missed.
