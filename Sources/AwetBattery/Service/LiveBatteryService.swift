import AwetCore
import Foundation
import Observation

/// The battery for the screens. With the helper it shows what the helper decided; without it, it only reads.
@MainActor @Observable
public final class LiveBatteryService: BatteryService {
    public private(set) var status: BatteryStatus?
    public private(set) var settings: ChargeSettings
    public private(set) var rules: [ChargeRule]
    public private(set) var lowPowerModeBelow: Int?
    public private(set) var lastError: String?
    /// The installed helper is older than the one in this app. `installHelper()` replaces it.
    public private(set) var helperUpdateAvailable = false
    public private(set) var isHelperInstalled = false

    @ObservationIgnored private let probe: BatteryProbe
    @ObservationIgnored private let link: any HelperLink
    @ObservationIgnored private let installer: any HelperInstalling
    @ObservationIgnored private let choices: ChoiceStore
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private let interval: Duration
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var notifications: BatteryNotifications?
    @ObservationIgnored private var wasPluggedIn: Bool?
    @ObservationIgnored private var lastMode: PowerMode?
    @ObservationIgnored private var fetchedHistoryAt: Date?
    @ObservationIgnored private var lastSnapshot: HelperSnapshot?
    @ObservationIgnored private var toldPassedLimit: Date?
    /// The `lastError` that is only news, and when it was told. Seen once or half a day old, it goes.
    @ObservationIgnored private var news: (text: String, told: Date)?
    private static let newsLasts: TimeInterval = 12 * 3600
    /// The helper may answer before it has the user's choices, so nothing is taken over from it.
    @ObservationIgnored private var isInstalling = false

    /// Settings and history live in the user's Application Support folder; the helper is the one in this app's bundle.
    public convenience init() {
        let folder = URL.applicationSupportDirectory.appendingPathComponent("Awet/Battery", isDirectory: true)
        self.init(
            probe: .live(), link: XPCHelperLink(),
            installer: HelperInstaller(bundled: HelperInstaller.bundledProgram(in: .main)), folder: folder)
    }

    init(
        probe: BatteryProbe, link: any HelperLink, installer: any HelperInstalling, folder: URL, interval: Duration = .seconds(5),
        now: @escaping () -> Date = Date.init
    ) {
        self.probe = probe
        self.link = link
        self.installer = installer
        self.interval = interval
        self.now = now
        choices = ChoiceStore(file: folder.appendingPathComponent("choices.json"))
        history = HistoryStore(folder: folder)
        let saved = choices.load()
        settings = saved.settings
        rules = saved.rules
        lowPowerModeBelow = saved.lowPowerModeBelow
        toldPassedLimit = saved.toldPassedLimit
    }

    /// Starts reading. Call once at launch; `stop()` ends it.
    public func start() {
        guard loop == nil else { return }
        notifications = BatteryNotifications(queue: .main) { [weak self] in
            Task { @MainActor in await self?.refresh() }
        }
        loop = Task { [weak self, interval] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        notifications = nil
    }

    // MARK: BatteryService

    public func apply(_ settings: ChargeSettings) async {
        self.settings = settings.checked
        await change(.apply(self.settings))
    }

    public func setMode(_ mode: PowerMode) async {
        guard installer.isInstalled else {
            lastError = t("Pasang pembantu Awet dulu, baru mode ini bisa dipakai.")
            return
        }
        await change(.setMode(mode))
    }

    public func save(rule: ChargeRule) async {
        guard rule.isSound else {
            lastError = t("Aturan ini belum lengkap. Cek hari, jam, dan batasnya.")
            return
        }
        if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = rule } else { rules.append(rule) }
        await change(.saveRules(rules))
    }

    public func delete(ruleID: UUID) async {
        rules.removeAll { $0.id == ruleID }
        await change(.saveRules(rules))
    }

    public func setLowPowerMode(below level: Int?) async {
        lowPowerModeBelow = level.map { min(max($0, 5), 95) }
        await change(.setLowPowerMode(below: lowPowerModeBelow))
    }

    public func retryCutoff() async {
        await probe.forgetConflicts()
        await change(.retry)
    }

    public func samples(since: Date) async -> [BatterySample] {
        let history = history
        return await Task.detached { history.samples(since: since) }.value
    }

    public func events(since: Date) async -> [BatteryEvent] {
        let history = history
        return await Task.detached { history.events(since: since) }.value
    }

    public func installHelper() async {
        let others = await probe.look().conflicts
        guard others.isEmpty else {
            lastError = t("Matikan dulu %@, biar pengisian nggak diatur dua aplikasi.", others.joined(separator: ", "))
            return
        }
        isInstalling = true
        do {
            try await installer.install(prompt: t("Awet mau memasang pembantu untuk mengatur pengisian baterai."))
            guard await helperAnswers() else { throw HelperInstallError.notStarted }
            try await sendChoices()
            lastError = nil
        } catch {
            lastError = Self.sentence(for: error)
        }
        isInstalling = false
        await refresh()
    }

    /// The settings go last: with them the helper starts to control, and it must know the rules by then.
    private func sendChoices() async throws {
        for command in [HelperCommand.saveRules(rules), .setLowPowerMode(below: lowPowerModeBelow), .apply(settings)] {
            try await link.send(command)
        }
    }

    public func removeHelper() async {
        // A helper that no longer answers is still removed: the script restores charging itself.
        try? await link.send(.prepareForRemoval)
        do {
            try await installer.remove(prompt: t("Awet mau melepas pembantu dan mengembalikan pengisian normal."))
            lastError = nil
        } catch {
            lastError = Self.sentence(for: error)
        }
        await refresh()
    }

    public func dismissNotice() {
        guard let news else { return }
        if lastError == news.text { lastError = nil }
        self.news = nil
    }

    public func diagnosticReport() async -> String {
        let look = await probe.look()
        return DiagnosticReport.text(
            look: look, support: probe.support, status: status, helper: installer.isInstalled ? lastSnapshot : nil,
            events: await events(since: Date(timeIntervalSinceNow: -86_400)), error: lastError)
    }

    // MARK: Refreshing

    func refresh() async {
        if let news, now().timeIntervalSince(news.told) >= Self.newsLasts { dismissNotice() }
        isHelperInstalled = installer.isInstalled
        if installer.isInstalled, let snapshot = try? await link.snapshot() {
            lastSnapshot = snapshot
            await show(snapshot)
            await copyHistory()
            return
        }
        helperUpdateAvailable = false
        let look = await probe.look()
        guard let reading = look.sample?.reading else {
            // Never read: this Mac may have no battery. Read before: the battery stopped answering.
            status?.phase = .unreadable
            return
        }
        let phase: ChargePhase
        if !look.conflicts.isEmpty {
            phase = .conflict(look.conflicts)
        } else if case .unsupported = probe.support {
            phase = .unsupported
        } else {
            phase = .helperMissing
        }
        status = BatteryStatus(
            reading: reading, phase: phase, effectiveLimit: settings.limit, effectiveResume: settings.resume)
        record(reading)
    }

    private func show(_ snapshot: HelperSnapshot) async {
        status = snapshot.status
        if let status { record(mode: status) }
        helperUpdateAvailable = snapshot.build < HelperInfo.build
        guard !isInstalling else { return }
        // Another error goes first; this one waits for the next look.
        if let passed = snapshot.status?.passedLimitAsleepAt, passed != toldPassedLimit, lastError == nil {
            toldPassedLimit = passed
            saveChoices()
            let text = t("Waktu Mac tidur, baterai sempat keisi lewat batas. Sekarang udah dijaga lagi.")
            (lastError, news) = (text, (text, now()))
        }
        guard let chosen = snapshot.settings else {
            // A helper that lost its file, or whose install ended too early.
            try? await sendChoices()
            return
        }
        guard (settings, rules, lowPowerModeBelow) != (chosen, snapshot.rules, snapshot.lowPowerModeBelow) else { return }
        settings = chosen
        rules = snapshot.rules
        lowPowerModeBelow = snapshot.lowPowerModeBelow
        saveChoices()
    }

    private func change(_ command: HelperCommand) async {
        lastError = nil
        saveChoices()
        guard installer.isInstalled else { return await refresh() }
        do { try await link.send(command) } catch { lastError = Self.sentence(for: error) }
        await refresh()
    }

    private func saveChoices() {
        let saved = choices.save(Choices(
            settings: settings, rules: rules, lowPowerModeBelow: lowPowerModeBelow, toldPassedLimit: toldPassedLimit))
        if !saved { lastError = t("Pilihan ini nggak bisa disimpan. Cek ruang kosong di disk.") }
    }

    private func record(_ reading: BatteryReading) {
        history.add(BatterySample(
            date: reading.date, level: reading.level, limit: settings.limit, watts: reading.batteryWatts,
            temperatureC: reading.temperatureC))
        if let before = wasPluggedIn, before != reading.adapterConnected {
            history.add(BatteryEvent(
                date: reading.date, kind: reading.adapterConnected ? .plugged : .unplugged, level: reading.level,
                temperatureC: reading.temperatureC))
        }
        wasPluggedIn = reading.adapterConnected
    }

    /// Only a change seen while Awet runs: the modes are chosen in Awet. "Back to normal" is left out where another
    /// event already says it, at a full battery and at an unplugged charger.
    private func record(mode status: BatteryStatus) {
        let before = lastMode
        lastMode = status.mode
        guard let before, before != status.mode else { return }
        let reading = status.reading
        let kind: BatteryEvent.Kind
        switch status.mode {
        case .adapterOnly: kind = .tapClosed
        case .batteryOnly: kind = .adapterCut
        case .chargeToFull: kind = .fillStarted
        case .normal:
            if before == .chargeToFull, reading.percent >= 100 || !reading.adapterConnected { return }
            kind = .backToNormal
        }
        history.add(BatteryEvent(date: reading.date, kind: kind, level: reading.level, temperatureC: reading.temperatureC))
    }

    /// The helper also records while the app is closed, so its history is copied, once a minute at most.
    private func copyHistory() async {
        if let last = fetchedHistoryAt, Date().timeIntervalSince(last) < 60 { return }
        // Set before waiting, so a second refresh does not copy the same events again.
        fetchedHistoryAt = Date()
        let history = history
        let known = await Task.detached { history.newestDates(before: Date()) }.value
        // Each from its own newest: a Mac that stays plugged in has no event for weeks, but a sample every minute.
        let answer = try? await link.history(
            samplesSince: known.sample ?? .distantPast, eventsSince: known.event ?? .distantPast)
        guard let page = answer else { return }
        await Task.detached { history.merge(samples: page.samples, events: page.events) }.value
    }

    private func helperAnswers() async -> Bool {
        for _ in 0..<10 {
            if (try? await link.snapshot()) != nil { return true }
            try? await Task.sleep(for: .seconds(1))
        }
        return false
    }

    private static func sentence(for error: Error) -> String? {
        switch error {
        case HelperInstallError.cancelled: nil
        case HelperInstallError.notBundled: t("Pembantu nggak ada di aplikasi ini. Pasang ulang Awet.")
        case HelperInstallError.notSigned, HelperInstallError.changedFile:
            t("Pembantu di aplikasi ini nggak cocok dengan tanda tangannya. Pasang ulang Awet.")
        case HelperInstallError.developmentBuild:
            t("Ini Awet versi uji coba, jadi pembantunya nggak dipasang. Pakai versi rilis.")
        case HelperInstallError.notStarted: t("Pembantu sudah dipasang tapi belum jalan. Restart Mac, lalu coba lagi.")
        case HelperInstallError.notRestored:
            t("Pengisian normal belum bisa dikembalikan, jadi pembantu belum dilepas. Restart Mac, lalu coba lagi.")
        case HelperLinkError.refused: t("Pembantu menolak pengaturan ini.")
        case is HelperLinkError: t("Pembantu Awet nggak menjawab. Coba lagi sebentar.")
        default: t("Nggak berhasil. Coba lagi.")
        }
    }
}
