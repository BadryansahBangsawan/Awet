import AppKit
import Observation

enum CaptureKind: CaseIterable, Sendable { case area, window, screen }
enum CaptureResult: Equatable, Sendable { case taken, cancelled, failed }

struct CaptureItem: Identifiable, Sendable {
    var url: URL
    var date: Date
    var picture: CGImage?
    var id: URL { url }
}

enum CaptureScan: Sendable { case items([CaptureItem]), denied, missing }

protocol CaptureSource: Sendable {
    /// macOS lets this app record the screen. Without it a capture shows only the wallpaper.
    func mayRecord() -> Bool
    /// Also knows what the user allowed after Awet started. Slower.
    func mayRecordNow() async -> Bool
    func askToRecord()
    func take(_ kind: CaptureKind) async -> CaptureResult
    func scan() async -> CaptureScan
    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject
}

/// Takes screenshots with the tool of macOS and shows the latest ones, also those taken with the keys of the Mac.
@MainActor
@Observable
final class CaptureModel: PageFeed {
    private(set) var scan: CaptureScan?
    private(set) var needsPermission = false
    private(set) var hasFailed = false
    private(set) var isTaking = false
    @ObservationIgnored private let source: any CaptureSource
    /// Allowed after Awet started. macOS closes Awet when the user takes it back.
    @ObservationIgnored private var isAllowed = false
    @ObservationIgnored private var token: AnyObject?
    @ObservationIgnored private var looking: Task<Void, Never>?

    init(source: any CaptureSource = MacCapture(), fixed: CaptureScan? = nil, needsPermission: Bool = false, hasFailed: Bool = false) {
        self.source = source
        (scan, self.needsPermission, self.hasFailed) = (fixed, needsPermission, hasFailed)
    }

    var isListening: Bool { token != nil }

    func start() {
        guard token == nil else { return }
        if needsPermission { Task { await checkPermission() } }
        token = source.watch { [weak self] in Task { @MainActor in self?.look() } }
        look()
    }

    func stop() {
        token = nil
        looking?.cancel()
        // The small pictures are read again the next time.
        scan = nil
        hasFailed = false
    }

    func look() {
        guard isListening else { return }
        looking?.cancel()
        looking = Task { [weak self, source] in
            let scan = await source.scan()
            if !Task.isCancelled { self?.scan = scan }
        }
    }

    var mayTake: Bool { isAllowed || source.mayRecord() }

    /// For a no that may be old.
    @discardableResult
    func checkPermission() async -> Bool {
        isAllowed = await source.mayRecordNow()
        if needsPermission == isAllowed { needsPermission = !isAllowed }
        return isAllowed
    }

    func askPermission() { source.askToRecord() }

    func take(_ kind: CaptureKind) async -> CaptureResult {
        guard !isTaking else { return .cancelled }
        isTaking = true
        let result = await source.take(kind)
        isTaking = false
        return result
    }

    func fail() { hasFailed = true }
}
