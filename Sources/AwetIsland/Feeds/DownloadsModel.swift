import AppKit
import Observation

/// One entry of the folder as it is right now.
struct DownloadItem: Identifiable, Equatable, Sendable {
    var url: URL
    var name: String
    /// nil for a folder, whose size would take a walk through it.
    var bytes: Int64?
    var added: Date
    var isRunning = false
    /// Only Safari writes down how large the whole will be.
    var total: Int64?
    var id: URL { url }
    var share: Double? { total.flatMap { $0 > 0 ? min(1, Double(bytes ?? 0) / Double($0)) : nil } }
}

enum DownloadScan: Equatable, Sendable { case items([DownloadItem]), denied, missing }

protocol DownloadSource: Sendable {
    func scan() async -> DownloadScan
    /// Calls back when something appears, goes or gets another name, until the token is released.
    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject
}

/// Bytes a second from two looks at the same file.
struct DownloadMeter {
    private var last: [URL: (bytes: Int64, at: Date, speed: Double)] = [:]

    mutating func read(_ items: [DownloadItem], at now: Date) {
        var next: [URL: (bytes: Int64, at: Date, speed: Double)] = [:]
        for item in items where item.isRunning {
            let bytes = item.bytes ?? 0
            guard let old = last[item.url] else {
                next[item.url] = (bytes, now, 0)
                continue
            }
            let time = now.timeIntervalSince(old.at)
            // Two events right after each other say nothing about speed.
            guard time >= 0.5 else {
                next[item.url] = old
                continue
            }
            let speed = Double(max(0, bytes - old.bytes)) / time
            next[item.url] = (bytes, now, old.speed == 0 || speed == 0 ? speed : old.speed * 0.5 + speed * 0.5)
        }
        last = next
    }

    func speed(_ item: DownloadItem) -> Double { last[item.url]?.speed ?? 0 }
    var total: Double { last.values.reduce(0) { $0 + $1.speed } }
}

/// Listens to the folder while the page is open. File sizes give no event, so it looks again only while something runs.
@MainActor
@Observable
final class DownloadsModel: PageFeed {
    private(set) var scan: DownloadScan?
    private(set) var meter = DownloadMeter()
    @ObservationIgnored private let source: any DownloadSource
    @ObservationIgnored private var token: AnyObject?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored let pause: Duration

    init(source: any DownloadSource = DownloadFolder(), pause: Duration = .seconds(1), fixed: [DownloadScan] = []) {
        (self.source, self.pause) = (source, pause)
        for (i, scan) in fixed.enumerated() { take(scan, at: Date(timeIntervalSinceReferenceDate: Double(i))) }
    }

    var isListening: Bool { token != nil }

    func start() {
        guard token == nil else { return }
        token = source.watch { [weak self] in Task { @MainActor in self?.look() } }
        look()
    }

    func stop() {
        token = nil
        looking?.cancel()
        looking = nil
        meter = DownloadMeter()
    }

    func look() {
        guard isListening else { return }
        looking?.cancel()
        looking = Task { [weak self, source, pause] in
            while !Task.isCancelled {
                let scan = await source.scan()
                guard !Task.isCancelled, let self else { return }
                self.take(scan, at: self.now())
                guard case .items(let items) = scan, items.contains(where: \.isRunning) else { return }
                try? await Task.sleep(for: pause)
            }
        }
    }

    private func take(_ scan: DownloadScan, at now: Date) {
        if case .items(let items) = scan { meter.read(items, at: now) }
        if self.scan != scan { self.scan = scan }
    }

    func open(_ item: DownloadItem) {
        if item.isRunning { reveal(item) } else { NSWorkspace.shared.open(item.url) }
    }
    func reveal(_ item: DownloadItem) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") else { return }
        NSWorkspace.shared.open(url)
    }
}
