import AwetBattery
import Foundation

// Without arguments: the root daemon. `--log <file> [seconds]` only reads. `--restore` gives charging back to macOS.
setvbuf(stdout, nil, _IOLBF, 0)
switch Array(CommandLine.arguments.dropFirst()) {
case []:
    guard getuid() == 0 else { exitWithUsage() }
    HelperDaemon().run()
case ["--restore"]:
    guard getuid() == 0 else { exitWithUsage() }
    exit(restoreCharging() ? 0 : 1)
case let arguments where arguments.first == "--log" && (2...3).contains(arguments.count):
    let seconds = arguments.count == 3 ? Double(arguments[2]) : 5
    guard let seconds, (1...600).contains(seconds) else { exitWithUsage() }
    LogCommand(path: arguments[1], every: seconds).run()
default:
    exitWithUsage()
}

func exitWithUsage() -> Never {
    FileHandle.standardError.write(Data("usage: awet-helper --log <file> [seconds 1-600]\nThe daemon and --restore need root.\n".utf8))
    exit(64)
}

/// True also when this Mac has nothing Awet could have changed.
func restoreCharging() -> Bool {
    guard let smc = AppleSMC(), case .supported(let hardware) = ChargeSupport.probe(smc) else { return true }
    return ChargeController(smc: smc, hardware: hardware).restore()
}
