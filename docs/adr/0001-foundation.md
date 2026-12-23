# 0001: how Awet is built, signed and updated

Date: 2026-12-22. Status: accepted (the owner delegated these decisions).

| Decision | Why |
|---|---|
| Swift package, no Xcode project | The Mac has only the Command Line Tools. Everything compiles there; a script assembles the .app |
| Small modules, contracts in `AwetCore` | Screens depend on protocols, so screens and engines are built at the same time |
| macOS 14 or later | `@Observable` needs it |
| Swift Testing, not XCTest | XCTest ships only with Xcode. `swift test` alone runs nothing and exits 0, so use `scripts/test.sh` |
| New app `com.awet.app`, nothing migrated from the owner's earlier cleaning app | That app keeps its own updates. Awet starts with new permissions |
| One self-signed certificate for all releases | No Developer ID. A stable signature lets macOS keep Full Disk Access across updates; ad-hoc signing loses it every time |
| Helper as a LaunchDaemon installed with one admin prompt | `SMAppService` is not proven without a Developer ID. The helper accepts only callers signed with the same certificate |
| Updates with Sparkle from a Cloudflare Worker and R2 | The repository is private, so GitHub release files cannot be downloaded by users |
| Watt cap by switching charging on and off | No documented current limit exists on this hardware (2,126 SMC keys listed; `CHTL` and `CHTU` are writable but their meaning is unknown, so they are never written) |

Accepted risk: library validation is off, because Sparkle's framework has no team to match. A program that already runs as the user
can load its own code into Awet and then talk to the helper. The helper therefore offers nothing worth stealing: charge
settings with fixed bounds, no path, no command, no text that it runs. The worst such a program can do is charge the
battery to 100 % or let it run down to the safe floor. A Developer ID would close this.

Consequences: without notarization, the first launch on another Mac needs "Open Anyway". Selling Awet needs the paid Apple program.
