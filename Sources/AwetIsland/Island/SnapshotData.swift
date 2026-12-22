import AwetCore
import Foundation

/// Invented contents for the pages in pictures. Nothing here reads the Mac.
@MainActor
enum SnapshotData {
    static func models(_ name: String) -> PageModels {
        let song = Track(
            app: .spotify, title: "Hujan di Serui", artist: "Contoh artis", isPlaying: true, position: 100, length: 228, readAt: Demo.now)
        var models = PageModels()
        models.music = MusicModel(fixed: .playing(song))
        if name == "notifications" { fill(models.log) }
        models.agenda = AgendaModel(fixed: agenda(name))
        return models
    }

    private static func agenda(_ name: String) -> AgendaModel.State {
        func event(_ id: String, _ title: String, in minutes: Double, long: Double = 60, color: [Double], link: String? = nil, day: Bool = false) -> AgendaEvent {
            let start = Demo.now + minutes * 60
            return AgendaEvent(
                id: id, title: title, start: start, end: start + long * 60, isAllDay: day, color: color, link: link.flatMap(URL.init(string:)))
        }
        return switch name {
        case "calendar-ask": .needsPermission
        case "calendar-denied": .denied
        case "calendar-empty": .ready([])
        default: .ready([
            event("1", "Bahas stok akhir tahun", in: 24, color: [0.98, 0.45, 0.35], link: "https://meet.google.com/abc-defg-hij"),
            event("2", "Kontrol gigi", in: 174, color: [0.45, 0.75, 0.98]),
            event("3", "Rapat koordinasi seluruh cabang Papua, Maluku dan Sulawesi bagian utara", in: 1224, long: 90, color: [0.55, 0.85, 0.5],
                  link: "https://zoom.us/j/1"),
            event("4", "Hari Ibu", in: 1100, color: [0.8, 0.6, 0.95], day: true),
        ])
        }
    }

    private static func fill(_ log: NewsLog) {
        func session(_ project: String, _ tool: AgentTool) -> AgentSession {
            AgentSession(id: project, tool: tool, project: project, state: .done, since: Demo.now)
        }
        log.add([.finished(session("landing-page-toko-bangunan-cabang-serui-utama", .claudeCode), worked: 300)], at: Demo.now - 18000)
        log.add([.timerDone(minutes: 25)], at: Demo.now - 9000)
        log.add([.quotaLow(.codex, remaining: 0.18, resetsAt: nil)], at: Demo.now - 5400)
        log.add([.finished(session("toko-online", .claudeCode), worked: 840)], at: Demo.now - 1500)
        log.add([.needsYou(session("api-kasir", .codex))], at: Demo.now - 240)
    }
}
