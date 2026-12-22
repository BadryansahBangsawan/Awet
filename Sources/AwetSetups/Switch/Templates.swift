import AwetCore
import Foundation

/// Four starting points. Each place in a template takes the first app of its list that is installed, or stays empty.
struct Templates: Sendable {
    let apps: any AppControl

    private static let editors = [
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.apple.dt.Xcode", "com.google.android.studio",
        "com.jetbrains.intellij", "com.jetbrains.intellij.ce", "com.jetbrains.WebStorm", "com.jetbrains.pycharm", "com.sublimetext.4", "com.panic.Nova",
    ]
    private static let notes = ["md.obsidian", "notion.id", "com.apple.Notes"]
    private static let documents = ["com.microsoft.Word", "com.apple.Pages", "com.apple.iWork.Pages"]
    private static let sheets = ["com.microsoft.Excel", "com.apple.Numbers", "com.apple.iWork.Numbers"]
    private static let chats = ["net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "com.apple.MobileSMS"]
    private static let calls = ["us.zoom.xos", "com.microsoft.teams2", "com.cisco.webexmeetingsapp", "com.apple.FaceTime"]
    private static let calendars = ["com.apple.iCal"]
    private static let calculators = ["com.apple.calculator"]

    func all() async -> [WorkSetup] {
        let browser = await usual(.web), terminal = await usual(.terminal)
        return [
            WorkSetup(
                name: t("Ngoding"), symbol: "chevron.left.forwardslash.chevron.right",
                items: items([await first(Self.editors), terminal, browser]), mode: MacMode(keepAwake: true)),
            WorkSetup(
                name: t("Kuliah"), symbol: "graduationcap", items: items([browser, await first(Self.notes), await first(Self.documents)])),
            WorkSetup(
                name: t("Bengkel"), symbol: "wrench.and.screwdriver",
                items: items([browser, await first(Self.sheets), await first(Self.chats), await first(Self.calculators)])),
            WorkSetup(
                name: t("Meeting"), symbol: "video",
                items: items([await first(Self.calls), await first(Self.calendars), await first(Self.notes)]), mode: MacMode(keepAwake: true)),
        ]
    }

    private func items(_ apps: [AppReference?]) -> [SetupItem] { apps.compactMap { $0 }.map { SetupItem(.app($0)) } }

    private func first(_ ids: [String]) async -> AppReference? {
        for id in ids {
            if let url = await apps.locate(AppReference(bundleID: id, name: "")), let app = await apps.describe(url) { return app }
        }
        return nil
    }
    private func usual(_ kind: DefaultApp) async -> AppReference? {
        guard let url = await apps.defaultApp(for: kind) else { return nil }
        return await apps.describe(url)
    }
}
