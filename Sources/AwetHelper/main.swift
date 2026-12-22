import AwetBattery
import Foundation

// Without arguments: the root daemon. `--log <file> [seconds]` and `--status` only read. `--restore` gives charging back to macOS.
switch Array(CommandLine.arguments.dropFirst()) {
case []:
    guard getuid() == 0 else { exitWithUsage() }
    HelperDaemon().run()
case ["--status"]:
    guard let state = HelperStore.runState() else {
        FileHandle.standardError.write(Data("No state: the helper has not run on this Mac.\n".utf8))
        exit(1)
    }
    FileHandle.standardOutput.write(Data((state.report + "\n").utf8))
case ["--restore"]:
    guard getuid() == 0 else { exitWithUsage() }
    exit(RestoreCommand.run())
case let arguments where arguments.first == "--log" && (2...3).contains(arguments.count):
    let seconds = arguments.count == 3 ? Double(arguments[2]) : 5
    guard let seconds, (1...600).contains(seconds) else { exitWithUsage() }
    LogCommand(path: arguments[1], every: seconds).run()
default:
    exitWithUsage()
}

func exitWithUsage() -> Never {
    FileHandle.standardError.write(Data("usage: awet-helper --log <file> [seconds 1-600]\n       awet-helper --status\n       sudo awet-helper --restore   stops the helper and gives charging back to macOS\nThe daemon and --restore need root.\n".utf8))
    exit(64)
}

/// True when the keys were read back as normal, or when the firmware said that it has none Awet could have changed.
@Sendable func restoreCharging() -> Bool {
    for _ in 0..<3 {
        let smc = AppleSMC()
        switch ChargeSupport.probe(smc) {
        case .supported(let hardware): return smc.map { ChargeController(smc: $0, hardware: hardware).restore() } ?? false
        case .unsupported(.noSMC): Thread.sleep(forTimeInterval: 0.5)
        case .unsupported: return true
        }
    }
    return false
}
