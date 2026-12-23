import AppKit
import AwetCore

struct MacCapture: CaptureSource {
    /// Where macOS puts its own screenshots.
    /// Read each time, because the user can choose another one while Awet runs.
    var folder: URL? {
        chosen().map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    }
    var chosen: @Sendable () -> String? = { UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") }
    static let most = 8

    func mayRecord() -> Bool { ScreenRecording.isAllowedHere }
    func mayRecordNow() async -> Bool { await ScreenRecording.isAllowedNow() }
    func askToRecord() { ScreenRecording.request() }

    static func arguments(_ kind: CaptureKind) -> [String] {
        switch kind {
        case .area: ["-i"]
        case .window: ["-i", "-W"]
        case .screen: ["-m"]
        }
    }

    static func name(at date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(t("Tangkapan")) \(format.string(from: date)).png"
    }

    func take(_ kind: CaptureKind) async -> CaptureResult {
        guard let file = folder?.appendingPathComponent(Self.name(at: Date())) else { return .failed }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = Self.arguments(kind) + [file.path]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: .failed) }
                process.waitUntilExit()
                if FileManager.default.fileExists(atPath: file.path) { return done.resume(returning: .taken) }
                // Escape leaves no file, and no error either.
                done.resume(returning: kind == .screen || process.terminationStatus > 1 ? .failed : .cancelled)
            }
        }
    }

    func scan() async -> CaptureScan {
        guard let folder else { return .missing }
        return await Task.detached(priority: .userInitiated) { Self.scan(folder) }.value
    }

    static func scan(_ folder: URL) -> CaptureScan {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey]
        let found: [URL]
        do {
            found = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            return .denied
        } catch { return .missing }
        let pictures = found.filter { ["png", "jpg", "jpeg", "heic", "tiff", "tif"].contains($0.pathExtension.lowercased()) && isCapture($0) }
        let dated = pictures.map { file in
            let values = try? file.resourceValues(forKeys: Set(keys))
            return CaptureItem(url: file, date: values?.addedToDirectoryDate ?? values?.contentModificationDate ?? .distantPast)
        }
        return .items(dated.sorted { $0.date > $1.date }.prefix(most).map { item in
            var item = item
            item.picture = Thumbnail.of(item.url)
            return item
        })
    }

    /// The mark macOS puts on every screenshot. Other pictures in the folder are left out.
    private static func isCapture(_ file: URL) -> Bool { getxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0 }

    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject { FolderToken(folder, changed) }
}
