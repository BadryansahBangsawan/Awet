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
| Updates with Sparkle from GitHub Releases (changed 2026-12-28, before the first release; it was a Cloudflare Worker with R2 while the repository was private) | The repository is public now. No server to run or pay for, and a release appears with all of its files at once |
| Watt cap by switching charging on and off, so it caps the average and not the peak | No documented current limit exists on this hardware (2,126 SMC keys listed). `CHTL` and `CHTU` hold 3600 and 4100, the same numbers as the voltages of `CarrierMode` in the battery's registry entry, so most likely no current. `D1IC`, `D2IC` and `D3IC` are writable, read 65535 and sit beside the current of the port (`D3IR`), so they looked like an input limit. Tried once with the owner on 2026-12-23: with `D3IC` at 2000 (40 W) the Mac kept drawing 67.5 W and the battery 45 W for as long as it was watched, about 18 seconds after the value could be read back. Not tried: a new plug-in with the value set. The value takes 14 to 20 seconds to read back, also on the way to 65535. Awet never writes it. Searched again the same day for any other way to hold the peak: the system libraries and `powerd` of macOS only know a limit in percent, the Asahi Linux driver only reads the input limits (`AC-i`, `ACPW`), and AlDente's developers found no way either (their issue 426, open since 2021). A sure cap on the peak is a smaller adapter, or a charger whose own app limits the port |
| "Otomatis" caps at half the battery per hour (0.5C) | Apple publishes no charging power for the battery, only adapters (support.apple.com/109509), and calls any wattage safe. 0.5C is the low end of the advised 0.5C to 1C (batteryuniversity.com, BU-409). The sizes per model are in `MacBookPower.swift` |

Accepted risk: library validation is off, because Sparkle's framework has no team to match. A program that already runs as the user
can load its own code into Awet and then talk to the helper. The helper therefore offers nothing worth stealing: charge
settings with fixed bounds, no path, no command, no text that it runs. The worst such a program can do is charge the
battery to 100 % or let it run down to the safe floor. A Developer ID would close this.

Consequences: without notarization, the first launch on another Mac needs "Open Anyway". Selling Awet needs the paid Apple program.
