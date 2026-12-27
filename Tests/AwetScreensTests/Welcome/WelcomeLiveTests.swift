import AppKit
import AwetCore
import AwetUI
import SwiftUI
import Testing
@testable import AwetScreens

/// The first run in a real window: the whole way through, and out into Ringkas.
@MainActor
@Suite(.serialized)
struct WelcomeLiveTests {
    @MainActor
    private struct Run {
        let stage: WelcomeStage
        let model: WelcomeModel
        let services: AppServices
        let navigator = Navigator()

        init(still: Bool) throws {
            let defaults = try #require(UserDefaults.temporary())
            var services = Demo.services(permissions: DemoPermissions(.notAsked))
            services.battery = WelcomeDemoBattery()
            services.preferences = Preferences(defaults: defaults)
            self.services = services
            let model = WelcomeModel(services: services, defaults: defaults)
            self.model = model
            // As in the app: the registry wraps the first run, the shell swaps it for the window.
            let registry = RoomRegistry()
            SummaryRoom.register(in: registry)
            registry.setWelcome { WelcomeView(model: model) }
            navigator.open(.apps)
            stage = WelcomeStage(ShellView(services: services, registry: registry, navigator: navigator, reduceMotion: still))
        }

        /// Waits for a step and for its water to be gone, then lets the objects land where a click expects them.
        func arrives(at step: WelcomeStep) async {
            await stage.until { model.step == step && !model.isWashing }
            await stage.rest(0.6)
        }
    }

    private static let folder = ProcessInfo.processInfo.environment["AWET_FRAMES"]

    private func keep(_ picture: NSBitmapImageRep?, _ name: String) {
        guard let folder = Self.folder, let data = picture?.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @Test(arguments: [true, false]) func keysWalkThroughAndEscapeOnlyGoesBack(still: Bool) async throws {
        let run = try Run(still: still)
        await run.stage.rest(0.5)
        await run.stage.press(.escape)
        #expect(run.model.step == .hello && !run.services.preferences.onboardingDone)
        await run.stage.press(.returnKey)
        await run.arrives(at: .permissions)
        #expect(run.model.step == .permissions)
        await run.stage.press(.returnKey)
        await run.arrives(at: .limit)
        #expect(run.model.step == .limit)
        await run.stage.press(.escape)
        await run.arrives(at: .permissions)
        #expect(run.model.step == .permissions)
        await run.stage.press(.escape)
        await run.arrives(at: .hello)
        #expect(run.model.step == .hello && !run.services.preferences.onboardingDone)
        run.stage.window.close()
    }

    @Test(arguments: [true, false]) func clicksChooseALimitAndLeave(still: Bool) async throws {
        let run = try Run(still: still)
        await run.stage.rest(0.5)
        await run.stage.click(404, 526)
        await run.arrives(at: .permissions)
        #expect(run.model.step == .permissions)
        // "Izinkan semua", the last object.
        await run.stage.click(683, 380)
        await run.stage.until { run.model.permissions.isComplete }
        #expect(run.model.permissions.isComplete)
        await run.stage.click(404, 548)
        await run.arrives(at: .limit)
        #expect(run.model.step == .limit)
        // The house: 60%.
        await run.stage.click(234, 430)
        #expect(run.services.battery.settings.limit == 60 && run.services.battery.settings.resume == 50)
        await run.stage.click(404, 548)
        await run.stage.until { run.services.preferences.onboardingDone }
        #expect(run.services.preferences.onboardingDone && run.navigator.room == .summary)
        run.stage.window.close()
    }

    /// Tab reaches the limit first and the lower float next; the arrows move each by one.
    @Test func arrowKeysMoveBothFloats() async throws {
        let run = try Run(still: true)
        _ = run.model.advance()
        _ = run.model.advance()
        await run.stage.rest(0.5)
        await run.stage.press(.tab)
        await run.stage.press(.up)
        #expect(run.services.battery.settings.limit == 81 && run.services.battery.settings.resume == 70)
        await run.stage.press(.tab)
        await run.stage.press(.down)
        #expect(run.services.battery.settings.limit == 81 && run.services.battery.settings.resume == 69)
        run.stage.window.close()
    }

    /// The water has to sink over Ringkas: for a while the top shows Ringkas and the bottom is still water.
    @Test func leavingDrainsIntoRingkas() async throws {
        let run = try Run(still: false)
        _ = run.model.advance()
        _ = run.model.advance()
        await run.stage.rest(1)
        await run.stage.press(.returnKey)
        // Water is the only thing on the left edge that is light blue; the display's own profile shifts it a little.
        func isWater(_ color: [Int]) -> Bool { color.count == 3 && color[1] > 200 && color[2] > 200 && color[1] - color[0] > 30 }
        var wasFull = false
        var steps: [Int] = [], seen: [String] = []
        let began = Date()
        for i in 0..<60 {
            let picture = run.stage.picture(width: Self.folder == nil ? 8 : Metrics.windowSize.width)
            keep(picture, String(format: "keluar-%02d-%04d", i, Int(Date().timeIntervalSince(began) * 1000)))
            if let picture {
                // Down the left edge, beside the rail, where Ringkas has only canvas.
                let first = stride(from: 4, through: 596, by: 8).first { isWater(picture.color(3, CGFloat($0))) }
                if first == 4 { wasFull = true }
                seen.append("\(first ?? -1) \(picture.color(3, 4))@\(Int(Date().timeIntervalSince(began) * 1000))")
                if wasFull, let first, first > 20, first < 580 { steps.append(first) }
            }
            await run.stage.rest(0.02)
        }
        #expect(wasFull, "the water covers the window")
        #expect(steps.count >= 3 && steps == steps.sorted(), "the water line on its way down: \(steps) of \(seen)")
        #expect(run.services.preferences.onboardingDone)
        run.stage.window.close()
    }

    @Test(arguments: [true, false]) func nothingRunsAtRest(still: Bool) async throws {
        let run = try Run(still: still)
        for _ in WelcomeStep.allCases {
            var waited = 0.0
            while waited < 15, FrameClock.shared.isRunning || waited < 0.5 {
                await run.stage.rest(0.25)
                waited += 0.25
            }
            #expect(!FrameClock.shared.isRunning, "\(run.model.step) after \(waited) s")
            _ = run.model.advance()
        }
        run.stage.window.close()
    }
}
