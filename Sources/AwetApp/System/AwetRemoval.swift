import AwetCore
import AwetScreens
import Foundation

/// "Copot Awet", in the order of Packaging/UNINSTALL.md. Every step that touches the Mac is passed in.
@MainActor
struct AwetRemoval {
    var helperIsInstalled: () -> Bool
    /// Restores charging and removes the helper. Returns words for the user when it could not.
    var removeHelper: () async -> String?
    var opensAtLogin: () -> Bool
    var removeLoginItem: () throws -> Void
    /// Stops the cooler's service and waits until its guard is gone, so the cooler is off before its files go.
    /// False when the guard still runs, because it cannot reach the cooler.
    var stopCooler: () async -> Bool
    /// Takes the cooler back up when the removal stops there.
    var resumeCooler: () -> Void
    /// The user is told once. The next try goes on.
    let coolerWarning = Warning()
    /// Ends what would write files again after they are gone.
    var stopWork: () -> Void
    var home: URL
    var app: URL
    var exists: (URL) -> Bool
    var delete: (URL) throws -> Void
    var trash: (URL) throws -> Void
    var forgetSettings: () -> Void
    var resetPermissions: () async -> Void
    var quit: () -> Void

    /// Caches and logs, which nobody wants back. Folders of other apps stay.
    static let ownFiles = [
        "Library/Caches/com.awet.app", "Library/HTTPStorages/com.awet.app", "Library/HTTPStorages/com.awet.app.binarycookies",
        "Library/Saved Application State/com.awet.app.savedState", "Library/Logs/Awet",
    ]
    /// Holds what the user wrote (the note on the island), so it goes to the Trash.
    static let keptFiles = ["Library/Application Support/Awet"]

    final class Warning { fileprivate var isGiven = false }

    func run() async throws {
        if helperIsInstalled() {
            if let words = await removeHelper() { throw SettingsHookError(words) }
            if helperIsInstalled() { throw SettingsHookError(t("Pembantu baterai belum kecabut. Coba lagi.")) }
        }
        if opensAtLogin() { try removeLoginItem() }
        if await !stopCooler(), !coolerWarning.isGiven {
            coolerWarning.isGiven = true
            resumeCooler()
            throw SettingsHookError(t("Pendinginnya nggak kejangkau. Cabut dayanya, terus copot Awet lagi."))
        }
        stopWork()
        for path in Self.ownFiles { try remove(path, with: delete) }
        for path in Self.keptFiles { try remove(path, with: trash) }
        forgetSettings()
        // Before the app goes: macOS only resets an id it can still find on disk.
        await resetPermissions()
        try trash(app)
        quit()
    }

    private func remove(_ path: String, with action: (URL) throws -> Void) throws {
        let url = home.appendingPathComponent(path)
        guard exists(url) else { return }
        do { try action(url) } catch { throw SettingsHookError(t("Nggak bisa hapus %@", "~/\(path)")) }
    }
}
