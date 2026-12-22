import AwetCore
import Foundation

/// What the user made. Everything else can be found again, this cannot.
struct SetupLibrary: Codable {
    var setups: Salvaged<WorkSetup> = Salvaged([])
    var keptApps: Salvaged<AppReference> = Salvaged([])
}

/// What Awet must still know after a crash or a restart.
struct SetupMemory: Codable {
    struct Before: Codable {
        var values: MacModeValues
        /// The parts a setup changed, so the parts to put back.
        var parts: Set<MacMode.Part>
    }
    /// The date a schedule last fired or was offered, as day and minute, so a new time zone cannot fire it again.
    struct Fired: Codable, Equatable {
        var day: String
        var minute: Int
    }
    var activeID: UUID?
    var before: Before?
    var fired: [UUID: Fired] = [:]
    /// Web pages this opening showed, with the browser process that has them.
    var pages: [UUID: Int32] = [:]
    var asked: Set<String> = []
}

struct SetupStore {
    let library: DurableFile<SetupLibrary>
    let memory: DurableFile<SetupMemory>

    init(folder: URL) {
        library = DurableFile(url: folder.appendingPathComponent("setups.json"), version: 1)
        memory = DurableFile(url: folder.appendingPathComponent("state.json"), version: 1)
    }
}
