import AwetCore
import CoreGraphics
import Foundation

/// Invented contents for the pages in pictures. Nothing here reads the Mac.
@MainActor
enum SnapshotData {
    static func models(_ name: String) -> PageModels {
        let song = Track(
            app: .spotify, title: "Hujan di Serui", artist: "Contoh artis", isPlaying: true, position: 100, length: 228, readAt: Demo.now,
            isShuffled: true, repeats: .off)
        var models = PageModels()
        models.music = MusicModel(fixed: .playing(song))
        if name == "notifications" { fill(models.log) }
        models.agenda = AgendaModel(fixed: agenda(name))
        models.downloads = DownloadsModel(fixed: downloads(name))
        models.sound = SoundModel(fixed: sound(name))
        models.control = control(name)
        models.clipboard = clipboard(name)
        models.note = note(name)
        models.camera = CameraModel(fixed: camera(name))
        models.capture = capture(name)
        models.shelf = shelf(name)
        models.tools = ToolsModel(fixed: tools(name))
        models.watch = watch(name)
        models.accessories = AccessoryModel(fixed: accessories(name))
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

    /// Two looks, so the meter has a speed to show.
    private static func downloads(_ name: String) -> [DownloadScan] {
        func file(_ name: String, _ bytes: Int64?, minutesAgo: Double, total: Int64? = nil, running: Bool = false) -> DownloadItem {
            DownloadItem(
                url: URL(fileURLWithPath: "/demo/\(name)"), name: name, bytes: bytes, added: Demo.now - minutesAgo * 60, isRunning: running, total: total)
        }
        let done = [
            file("Laporan-penjualan-toko-bangunan-cabang-serui-kuartal-empat-2026.pdf", 2_400_000, minutesAgo: 12),
            file("Foto stok.zip", 184_000_000, minutesAgo: 95), file("Undangan.docx", 48_000, minutesAgo: 2000), file("Font", nil, minutesAgo: 3000),
        ]
        func running(_ part: Int64) -> [DownloadItem] {
            [file("Xcode.xip", 1_300_000_000 + part, minutesAgo: 3, total: 3_100_000_000, running: true),
             file("video-katalog.mp4", 52_000_000 + part / 6, minutesAgo: 1, running: true)]
        }
        return switch name {
        case "downloads-denied": [.denied]
        case "downloads-empty": [.items([])]
        case "downloads-idle": [.items(done)]
        default: [.items(running(0) + done), .items(running(7_200_000) + done)]
        }
    }

    private static func sound(_ name: String) -> SoundState {
        let outputs = [
            SoundDevice(id: 1, name: "Speaker MacBook Pro", kind: .builtIn), SoundDevice(id: 2, name: "TWS", kind: .wireless),
            SoundDevice(id: 3, name: "Monitor meja kasir lantai dua dengan nama yang panjang sekali", kind: .screen),
        ]
        return switch name {
        case "sound-none": SoundState()
        case "sound-screen": SoundState(outputs: outputs, current: 3)
        case "sound-muted": SoundState(outputs: outputs, current: 1, volume: 0.62, isMuted: true, isMicMuted: true)
        default: SoundState(outputs: outputs, current: 2, volume: 0.62, isMicMuted: false)
        }
    }

    private static func control(_ name: String) -> ControlModel {
        switch name {
        case "controls-awake": ControlModel(awake: .hour, ends: Demo.now + 41 * 60)
        case "controls-open": ControlModel(awake: .open)
        case "controls-denied": ControlModel(problem: .appearanceDenied)
        default: ControlModel()
        }
    }

    private static func clipboard(_ name: String) -> ClipboardModel {
        func clip(_ content: Clip.Content, _ minutesAgo: Double) -> Clip { Clip(content, date: Demo.now - minutesAgo * 60) }
        let clips = [
            clip(.text("Alamat kirim: Jl. Diponegoro 12, Serui, Kepulauan Yapen, Papua, dekat pelabuhan lama"), 2),
            clip(.link(URL(string: "https://example.com/katalog/semen") ?? URL(fileURLWithPath: "/")), 9),
            clip(.files([URL(fileURLWithPath: "/demo/Nota Desember.pdf"), URL(fileURLWithPath: "/demo/b.pdf")]), 31),
            clip(.text("Semen 12\nPaku 3\nCat 5"), 48), clip(.text("0812"), 60),
        ]
        return ClipboardModel(fixed: name == "clipboard" ? clips : [], isDenied: name == "clipboard-denied")
    }

    private static func note(_ name: String) -> NoteModel {
        let text = "Beli cat tembok putih 5 kg\nTelepon tukang listrik sebelum jam 4\n\nIde: rak kedua dekat kasir buat barang kecil, biar pembeli lihat sambil antre bayar dan nggak perlu nanya."
        return NoteModel(
            file: SavedFile(nil), fixed: name == "notes-empty" ? "" : text, state: name == "notes-unreadable" ? .unreadable : nil,
            isUnsaved: name == "notes-unsaved")
    }

    private static func camera(_ name: String) -> CameraModel.State {
        switch name {
        case "camera-ask": .needsPermission
        case "camera-denied": .denied
        case "camera-failed": .failed
        default: .starting
        }
    }

    private static func capture(_ name: String) -> CaptureModel {
        func shot(_ name: String, _ minutesAgo: Double, _ color: CGColor) -> CaptureItem {
            let space = CGColorSpaceCreateDeviceRGB()
            let paper = CGContext(
                data: nil, width: 68, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            paper?.setFillColor(color)
            paper?.fill(CGRect(x: 0, y: 0, width: 68, height: 48))
            return CaptureItem(url: URL(fileURLWithPath: "/demo/\(name).png"), date: Demo.now - minutesAgo * 60, picture: paper?.makeImage())
        }
        let scan: CaptureScan = switch name {
        case "capture-denied": .denied
        case "capture-empty": .items([])
        default: .items([
            shot("Tangkapan 2026-12-22 13.31.08", 5, CGColor(red: 0.3, green: 0.6, blue: 0.9, alpha: 1)),
            shot("Screenshot 2026-12-22 at 11.02.44 halaman laporan penjualan cabang Serui", 154, CGColor(red: 0.9, green: 0.5, blue: 0.3, alpha: 1)),
            shot("Screenshot 2026-12-19 at 08.10.12", 4700, CGColor(red: 0.5, green: 0.8, blue: 0.5, alpha: 1)),
        ])
        }
        return CaptureModel(fixed: scan, needsPermission: name == "capture-ask", hasFailed: name == "capture-failed")
    }

    private static func shelf(_ name: String) -> ShelfModel {
        func file(_ name: String, folder: Bool = false, missing: Bool = false) -> ShelfFile {
            ShelfFile(url: URL(fileURLWithPath: "/demo/\(name)"), isFolder: folder, isMissing: missing)
        }
        let files = [
            file("Katalog produk toko bangunan cabang Serui dan Biak edisi akhir tahun 2026.pdf"), file("Foto rak", folder: true),
            file("nota-lama.xlsx", missing: true),
        ]
        let shelf = ShelfModel(saved: SavedFile(nil), fixed: name == "files" ? files : [])
        shelf.isInviting = name == "files-drop"
        return shelf
    }

    private static func tools(_ name: String) -> ToolsModel.Result? {
        switch name {
        case "tools-color": .color(PickedColor(red: 0.23, green: 0.48, blue: 0.84))
        case "tools-plain": .plain
        case "tools-code": .code("https://example.com/katalog/semen-putih-40kg?cabang=serui&halaman=2&urut=termurah")
        case "tools-nothing": .nothingCopied
        default: nil
        }
    }

    private static func watch(_ name: String) -> WatchModel {
        func page(_ text: String) -> Watched.Target { .web(URL(string: text) ?? URL(fileURLWithPath: "/")) }
        let folder = Watched.Target.folder(URL(fileURLWithPath: "/demo/Pesanan masuk dari semua cabang Papua dan Maluku tahun 2026"))
        let items: [(Watched.Target, WatchState)] = switch name {
        case "watch-empty": []
        case "watch-calm": [(page("https://toko.example.com/"), .up), (.process("ffmpeg"), .running)]
        default: [
            (page("https://toko.example.com/"), .down(Demo.now - 240)), (folder, .changed(Demo.now - 3000)), (.process("ffmpeg"), .ended(Demo.now - 900)),
            (page("https://api.example.com/health"), .up),
        ]
        }
        return WatchModel(saved: SavedFile(nil), fixed: items)
    }

    private static func accessories(_ name: String) -> AccessoryModel.State {
        name == "accessories-empty" ? .ready([]) : .ready([
            Accessory(id: "1", name: "Keyboard meja", kind: .keyboard, level: 0.14),
            Accessory(id: "2", name: "Mouse", kind: .mouse, level: 0.71),
            Accessory(id: "3", name: "TWS buat rapat panjang dan dengerin lagu di jalan pulang", kind: .headphones, level: 0.52, left: 0.52, right: 0.58, box: 0.9),
            Accessory(id: "4", name: "Stik game", kind: .other),
        ])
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
