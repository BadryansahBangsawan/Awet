# 0002: how apps are slowed down on battery

Date: 2026-12-22. Status: accepted.

Awet puts chosen apps into macOS's own background mode (`setpriority`, `PRIO_DARWIN_PROCESS`) while the Mac runs on battery. On test
processes the share of CPU time on performance cores went from 23-69 % to 0 %, and back after restoring. Pausing an app
(`SIGSTOP`) was rejected: it breaks connections and looks like a hang.

- **A child inherits the mode.** One that is born while its parent is slowed stays slow when only the parent is restored. Restoring
  therefore always covers descendants and the rest of the app's bundle.
- **Noted before it happens.** The processes are written to `saver-slowed.json` before they are slowed, with their start time, because a
  process number is reused. The next start of Awet restores what a crash left behind.
- **One private call.** `responsibility_get_pid_responsible_for_pid` finds helpers outside the bundle, such as Safari's pages. It is looked
  up at run time; when Apple removes it, only those helpers are missed.
- **Never slowed:** the app in front, Awet and what it started, Finder, the Dock, other system parts, and other users' processes.
- **Never watched for nothing:** with an empty list nothing runs; on the charger only the charger is watched.

An app chosen in the picker is slowed from then on; the switch on its jar turns that off.
