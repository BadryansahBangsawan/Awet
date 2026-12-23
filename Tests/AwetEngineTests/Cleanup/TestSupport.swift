import AwetCore
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Testing
@testable import AwetEngine

struct TestFailure: Error, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
}

/// One throwaway directory per test: `home` is the fake user folder, `trash` is
/// the fake Trash the injected trash operation moves items into.
struct TestSandbox {
    let root: URL
    let home: URL
    let trash: FakeTrash

    init(shared: Bool = false) throws {
        // Tests that exercise the O_NOFOLLOW device-backup walk cannot use a
        // path under `/var` or `/tmp` because those are symlinks; `/Users/Shared`
        // is a real, world-writable directory and is cleaned up afterwards.
        let base: URL = shared
            ? URL(fileURLWithPath: "/Users/Shared", isDirectory: true)
            : FileManager.default.temporaryDirectory
        let raw = base.appendingPathComponent("awet-cleanup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        let root = raw.standardizedFileURL
        let home = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let trash = FakeTrash(
            directory: root.appendingPathComponent("trash", isDirectory: true)
        )
        self.root = root
        self.home = home
        self.trash = trash
    }

    func cleanUp() {
        removeTestDirectory(root)
    }
}

final class FakeTrash: @unchecked Sendable {
    let directory: URL
    private let lock = NSLock()
    private var moved: [String] = []
    var failure: Error?

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var movedPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return moved
    }

    func trash(_ url: URL) throws -> String? {
        if let failure { throw failure }
        let destination = directory.appendingPathComponent(
            "\(UUID().uuidString)-\(url.lastPathComponent)"
        )
        try FileManager.default.moveItem(at: url, to: destination)
        lock.lock()
        moved.append(url.path)
        lock.unlock()
        return destination.path
    }
}

@discardableResult
func makeFixtureFile(_ url: URL, size: Int = 4096, fill: UInt8 = 7) throws -> URL {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try Data(repeating: fill, count: size).write(to: url)
    return url
}

@discardableResult
func makeSparseFile(_ url: URL, size: Int64) throws -> URL {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
        throw TestFailure("cannot create sparse file at \(url.path)")
    }
    let handle = try FileHandle(forWritingTo: url)
    try handle.truncate(atOffset: UInt64(size))
    try handle.close()
    return url
}

func setModifiedDaysAgo(_ url: URL, _ days: Double) throws {
    let date = Date().addingTimeInterval(-days * 24 * 60 * 60)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
}

func trashedDestination(in result: CleanResult, for url: URL) -> URL? {
    result.trashed.first {
        $0.key.standardizedFileURL.path == url.standardizedFileURL.path
    }?.value
}

func samePath(_ lhs: URL, _ rhs: URL) -> Bool {
    lhs.standardizedFileURL.path == rhs.standardizedFileURL.path
}

func removeTestDirectory(_ url: URL) {
    let manager = FileManager.default
    if let enumerator = manager.enumerator(at: url, includingPropertiesForKeys: nil) {
        for case let item as URL in enumerator {
            _ = chflags(item.path, 0)
        }
    }
    _ = chflags(url.path, 0)
    try? manager.removeItem(at: url)
}

/// Writes a small solid-colour PNG so the similar-photo scanner has real image
/// data to hash.
func writeTestPNG(to url: URL, width: Int = 64, height: Int = 64, gray: CGFloat = 0.5) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw TestFailure("cannot make image context")
    }
    context.setFillColor(CGColor(red: gray, green: gray, blue: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else {
        throw TestFailure("cannot make image")
    }
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL,
        "public.png" as CFString,
        1,
        nil
    ) else {
        throw TestFailure("cannot create PNG destination")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw TestFailure("cannot write PNG")
    }
}

@MainActor
func makeCleanupService(
    sandbox: TestSandbox,
    defaults: UserDefaults,
    varFolderRoots: [URL] = [],
    tmpRoots: [String] = [],
    projectFolders: [URL]? = [],
    engineCategories: Set<CleaningCategory>? = nil,
    runningIdentifiers: @escaping @MainActor () async -> Set<String> = { [] },
    hasDiskAccess: @escaping () -> Bool = { true },
    now: @escaping () -> Date = Date.init,
    calendar: Calendar = .current,
    disk: DiskSpace = DiskSpace(totalBytes: 1_000_000_000, freeBytes: 500_000_000),
    historyFileURL: URL? = nil,
    beforeGroup: (@Sendable (JunkKind) async -> Void)? = nil,
    trash: ((URL) throws -> String?)? = nil,
    diskProvider: (() -> DiskSpace)? = nil,
    schedulePollInterval: Duration = .seconds(3600),
    openFiles: @escaping @Sendable () -> OpenFiles = { .none },
    // Fixtures are written right before a scan, so this rule is on only in the tests about it.
    quietTime: TimeInterval = 0,
    homebrew: HomebrewVersions? = nil,
    unavailableSimulators: @escaping @Sendable () -> String? = { nil }
) -> LiveCleanupService {
    LiveCleanupService(
        homeDirectory: sandbox.home,
        defaults: defaults,
        now: now,
        calendar: calendar,
        varFolderRoots: varFolderRoots,
        systemScanPaths: [],
        tmpRoots: tmpRoots,
        engineCategories: engineCategories,
        projectFolders: projectFolders,
        historyFileURL: historyFileURL,
        hasDiskAccess: hasDiskAccess,
        openDiskAccessSettings: {},
        diskProvider: diskProvider ?? { disk },
        runningIdentifiers: runningIdentifiers,
        isAppRunning: { _ in false },
        trashOperation: trash ?? { try sandbox.trash.trash($0) },
        beforeGroup: beforeGroup,
        schedulePollInterval: schedulePollInterval,
        openFiles: openFiles,
        quietTime: quietTime,
        homebrew: homebrew,
        unavailableSimulators: unavailableSimulators
    )
}

@MainActor
extension LiveCleanupService {
    func items(_ kind: JunkKind) -> [JunkItem] {
        groups.first { $0.kind == kind }?.items ?? []
    }

    /// A picked folder starts a scan of its own, which can take the place of the one a test waits for.
    func waitUntilRead() async {
        for _ in 0..<500 {
            try? await Task.sleep(for: .milliseconds(10))
            if groups.allSatisfy({ $0.state == .ready }) { return }
        }
    }
}

func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
}

/// Many empty files, a thousand per folder, for tests about time and memory.
func fillWithEmptyFiles(_ folder: URL, count: Int) throws {
    for index in 0..<count {
        try autoreleasepool {
            let part = folder.appendingPathComponent("d\(index / 1000)")
            if index % 1000 == 0 {
                try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
            }
            let descriptor = open(part.path + "/f\(index)", O_CREAT | O_WRONLY, mode_t(0o644))
            guard descriptor >= 0 else { throw TestFailure("cannot create a file in \(part.path)") }
            close(descriptor)
        }
    }
}

/// Processor time this test process has used so far.
func processorSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let seconds = usage.ru_utime.tv_sec + usage.ru_stime.tv_sec
    return Double(seconds) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
}

func memoryMegabytes() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}
