import AwetCore
import AwetUI
import SwiftUI

extension WelcomeRoom {
    private struct Scene {
        var step: WelcomeStep
        var phase: ChargePhase = .helperMissing
        var diskGiven = true
        var size = Metrics.windowSize
        var limit = 80
        var prepare: @MainActor (WelcomeModel, WelcomeDemoBattery) async -> Void = { _, _ in }
    }

    static func registerSnapshots(in registry: RoomRegistry) {
        let wide = CGSize(width: 1280, height: 900)
        let scenes: [(String, Scene)] = [
            ("mulai", Scene(step: .hello)),
            ("mulai-lebar", Scene(step: .hello, size: wide)),
            ("mulai-izin", Scene(step: .permissions)),
            ("mulai-izin-lebar", Scene(step: .permissions, size: wide)),
            ("mulai-izin-belum", Scene(step: .permissions, diskGiven: false)),
            ("mulai-izin-nunggu", Scene(step: .permissions, diskGiven: false) { model, battery in
                model.openDiskSettings()
                battery.answer = .never
                Task { await model.allowBattery() }
            }),
            ("mulai-izin-gagal", Scene(step: .permissions, diskGiven: false) { model, battery in
                model.openDiskSettings()
                await model.recheckDisk()
                battery.answer = .refuse(t("Pembantu sudah dipasang tapi belum jalan. Restart Mac, lalu coba lagi."))
                await model.allowBattery()
            }),
            ("mulai-izin-lengkap", Scene(step: .permissions, phase: .charging(to: 80))),
            ("mulai-izin-tanpa-baterai", Scene(step: .permissions, phase: .unsupported)),
            ("mulai-limit", Scene(step: .limit)),
            ("mulai-limit-lebar", Scene(step: .limit, size: wide)),
            ("mulai-limit-73", Scene(step: .limit, limit: 73)),
            ("mulai-limit-100", Scene(step: .limit, limit: 100)),
            ("mulai-limit-gagal", Scene(step: .limit) { model, battery in
                battery.applyError = t("Pilihan ini nggak bisa disimpan. Cek ruang kosong di disk.")
                await model.set(limit: 80)
            }),
        ]
        for (name, scene) in scenes { registry.snapshot(name, size: scene.size) { stage(scene) } }
    }

    private static func stage(_ scene: Scene) -> some View {
        let battery = WelcomeDemoBattery(phase: scene.phase)
        battery.settings.limit = scene.limit
        battery.settings.resume = scene.limit - 10
        let system = DemoSystem()
        if !scene.diskGiven, let i = system.protection.firstIndex(where: { $0.kind == .diskAccess }) {
            system.protection[i].state = .attention
        }
        var services = Demo.services()
        services.battery = battery
        services.system = system
        // A name of its own, emptied first, so a snapshot never depends on an earlier run.
        let suite = "awet.demo.welcome"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let model = WelcomeModel(services: services, defaults: defaults)
        while model.step != scene.step, model.advance() {}
        return AwetRoot { WelcomeView(model: model) }
            .environment(Navigator())
            .services(services)
            .task {
                // After the first look at the permissions, which runs when the view appears.
                try? await Task.sleep(for: .milliseconds(80))
                await scene.prepare(model, battery)
            }
    }
}

/// The demo battery, with a helper that can be refused or keep everyone waiting.
@MainActor @Observable
final class WelcomeDemoBattery: BatteryService {
    enum Answer { case accept, refuse(String?), never }
    var answer: Answer = .accept
    var applyError: String?
    private(set) var installs = 0
    var status: BatteryStatus?
    var settings = ChargeSettings()
    var rules: [ChargeRule] = []
    var lowPowerModeBelow: Int?
    var lastError: String?
    var helperUpdateAvailable = false

    init(phase: ChargePhase = .helperMissing) { status = DemoBattery(phase: phase).status }

    func apply(_ settings: ChargeSettings) async {
        self.settings = settings.normalized
        lastError = applyError
    }
    func installHelper() async {
        installs += 1
        switch answer {
        case .accept: status?.phase = .charging(to: settings.limit)
        case .refuse(let reason): lastError = reason
        case .never: while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
        }
    }
    func setMode(_ mode: PowerMode) async {}
    func save(rule: ChargeRule) async {
        rules.removeAll { $0.id == rule.id }
        rules.append(rule)
        lastError = applyError
    }
    func delete(ruleID: UUID) async {}
    func setLowPowerMode(below level: Int?) async {}
    func samples(since: Date) async -> [BatterySample] { [] }
    func events(since: Date) async -> [BatteryEvent] { [] }
    func removeHelper() async { status?.phase = .helperMissing }
    func retryCutoff() async {}
    func diagnosticReport() async -> String { "" }
}
