import AwetCore
import Foundation

/// The NVMe SMART / Health log page (NVM Express, log 02h): 512 bytes, little endian.
enum SMARTReport {
    static func parse(_ data: Data) -> SSDHealth? {
        let b = [UInt8](data)
        guard b.count >= 512 else { return nil }
        /// Counters are 16 bytes wide; anything past 64 bits is far beyond a real drive.
        func number(_ offset: Int) -> UInt64 { (0..<8).reduce(0) { $0 | UInt64(b[offset + $1]) << (8 * $1) } }
        func int(_ value: UInt64) -> Int { Int(min(value, UInt64(Int.max))) }
        let spare = Int(b[3])
        let kelvin = Int(b[1]) | Int(b[2]) << 8
        // An all-zero or garbage page is not a healthy drive.
        guard b.contains(where: { $0 != 0 }), spare <= 100, Int(b[4]) <= 100 else { return nil }
        // One data unit is 1000 blocks of 512 bytes.
        let (written, overflow) = number(48).multipliedReportingOverflow(by: 512_000)
        return SSDHealth(
            percentUsed: Int(b[5]), sparePercent: spare, spareThresholdPercent: Int(b[4]),
            temperatureC: kelvin > 0 ? Double(kelvin - 273) : nil,
            bytesWritten: overflow ? Int64.max : Int64(min(written, UInt64(Int64.max))), unsafeShutdowns: int(number(144)),
            mediaErrors: int(number(160)), powerOnHours: int(number(128)), criticalWarning: b[0] != 0)
    }
}
