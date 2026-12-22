import Foundation
import IOKit

/// The internal disk's SMART page, read without admin through Apple's NVMe SMART plug-in
/// (`NVMeSMARTLibExternal.h` in the SDK). The header is not importable from Swift, so the two
/// interface ids and the one function used are declared here.
struct NVMeSMARTReader: HealthSource {
    private typealias ReadData = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> IOReturn
    private typealias Query = @convention(c) (UnsafeMutableRawPointer, CFUUIDBytes, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32
    private typealias Release = @convention(c) (UnsafeMutableRawPointer) -> UInt32

    // Offsets in the COM-style tables: reserved, QueryInterface, AddRef, Release, version + revision, SMARTReadData.
    private static let queryOffset = 8
    private static let releaseOffset = 24
    private static let readOffset = 40

    private static func uuid(_ text: String) -> CFUUID? { CFUUIDCreateFromString(nil, text as CFString) }

    func report() async -> Data? {
        guard let service = Self.internalDevice() else { return nil }
        defer { IOObjectRelease(service) }
        guard let userClient = Self.uuid("AA0FA6F9-C2D6-457F-B10B-59A13253292F"),
            let pluginType = Self.uuid("C244E858-109C-11D4-91D4-0050E4C6426F"),
            let interfaceID = Self.uuid("CCD1DB19-FD9A-4DAF-BF95-12454B230AB6") else { return nil }
        var plugin: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(service, userClient, pluginType, &plugin, &score) == KERN_SUCCESS, let plugin else {
            return nil
        }
        defer { IODestroyPlugInInterface(plugin) }
        let object = UnsafeMutableRawPointer(plugin)
        guard let table = object.load(as: UnsafeMutableRawPointer?.self) else { return nil }
        let query = table.load(fromByteOffset: Self.queryOffset, as: Query.self)
        var interface: UnsafeMutableRawPointer?
        guard query(object, CFUUIDGetUUIDBytes(interfaceID), &interface) == 0, let interface,
            let functions = interface.load(as: UnsafeMutableRawPointer?.self) else { return nil }
        defer { _ = functions.load(fromByteOffset: Self.releaseOffset, as: Release.self)(interface) }
        let read = functions.load(fromByteOffset: Self.readOffset, as: ReadData.self)
        var page = [UInt8](repeating: 0, count: 512)
        let status = page.withUnsafeMutableBytes { bytes in
            bytes.baseAddress.map { read(interface, $0) } ?? kIOReturnNoMemory
        }
        return status == kIOReturnSuccess ? Data(page) : nil
    }

    /// The SMART capable device on the internal bus. The caller releases it.
    private static func internalDevice() -> io_service_t? {
        var iterator: io_iterator_t = 0
        let matching = [kIOPropertyMatchKey: ["NVMe SMART Capable": true]] as CFDictionary
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            let found = IORegistryEntrySearchCFProperty(
                service, kIOServicePlane, "Protocol Characteristics" as CFString, nil,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? [String: Any]
            if found?["Physical Interconnect Location"] as? String == "Internal" { return service }
            IOObjectRelease(service)
        }
        return nil
    }
}
