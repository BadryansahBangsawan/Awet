/// Memory the way macOS states it. A Mac has a whole number of 1024 based gigabytes.
public struct MemoryScale {
    public let gigabyte: Double

    public init(total: Int64) { gigabyte = total > 0 && total % (1 << 30) == 0 ? Double(1 << 30) : 1e9 }

    public func size(_ bytes: Int64) -> (value: String, unit: String) {
        let gigabytes = Double(max(0, bytes)) / gigabyte
        if gigabytes < 0.1 { return (Fmt.number(gigabytes * (gigabyte == 1e9 ? 1000 : 1024)), "MB") }
        return (Fmt.number(gigabytes, digits: gigabytes < 100 ? 1 : 0), "GB")
    }

    public func text(_ bytes: Int64) -> String { let s = size(bytes); return "\(s.value) \(s.unit)" }
    public func total(_ bytes: Int64) -> String { Fmt.number(Double(bytes) / gigabyte) }
}
