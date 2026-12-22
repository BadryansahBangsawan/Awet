import AwetBattery
import Foundation

/// Writes one CSV line per interval until it is stopped. Makes no writes to the hardware.
struct LogCommand {
    let path: String
    let every: TimeInterval

    func run() -> Never {
        guard let log = RunLog(path: path) else { fail("cannot write \(path)") }
        let smc = AppleSMC()
        let reader = BatteryReader(smc: smc)
        var controller: ChargeController?
        if let smc, case .supported(let hardware) = ChargeSupport.probe(smc) {
            controller = ChargeController(smc: smc, hardware: hardware)
        }
        while true {
            let written = log.write(
                reader.sample(), observed: controller?.observe() ?? ControlState(), state: HelperStore.runState(), at: Date())
            guard written else { fail("cannot write \(path)") }
            Thread.sleep(forTimeInterval: every)
        }
    }

    private func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("awet-helper: \(message)\n".utf8))
        exit(74)
    }
}
