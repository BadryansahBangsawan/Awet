import AwetCore

/// What a page reads while it is on screen. The island starts it when the page opens and stops it when the page goes,
/// so a page that is closed or switched off costs nothing.
@MainActor
protocol PageFeed: AnyObject {
    var isListening: Bool { get }
    func start()
    func stop()
}

/// The models behind the pages. Making them starts nothing.
@MainActor
struct PageModels {
    var music = MusicModel()
    var timer = TimerModel()
    var log = NewsLog()
    var agenda = AgendaModel()
    var downloads = DownloadsModel()
    var sound = SoundModel()
    var control = ControlModel()
    var clipboard = ClipboardModel()
    var note = NoteModel()
    var camera = CameraModel()
    var capture = CaptureModel()
    var shelf = ShelfModel()
    var tools = ToolsModel()
    var watch = WatchModel()
    var accessories = AccessoryModel()
    var lyrics = LyricsModel()

    func feed(_ page: IslandPage) -> (any PageFeed)? {
        switch page {
        case .music: music
        case .calendar: agenda
        case .downloads: downloads
        case .sound: sound
        case .notes: note
        case .camera: camera
        case .capture: capture
        case .files: shelf
        case .accessories: accessories
        default: nil
        }
    }

    /// Readers that can go on while the island is closed. `IslandModel` says when; a page that is switched off reads nothing.
    func background(_ page: IslandPage) -> (any PageFeed)? {
        switch page {
        case .clipboard: clipboard
        case .watch: watch
        case .music: music
        case .sound: sound
        default: nil
        }
    }
}

/// Holds the reader's token, which keeps the vitals running for as long as it lives.
@MainActor
final class VitalsFeed: PageFeed {
    private let system: any SystemService
    private var token: AnyObject?
    var isListening: Bool { token != nil }

    init(system: any SystemService) { self.system = system }
    func start() { token = token ?? system.startVitals() }
    func stop() { token = nil }
}

/// Holds the cooler's token: the chip is read while the page is on screen, also with the cooler off.
@MainActor
final class CoolerFeed: PageFeed {
    private let cooler: any CoolerService
    private var token: AnyObject?
    var isListening: Bool { token != nil }

    init(cooler: any CoolerService) { self.cooler = cooler }
    func start() { token = token ?? cooler.watch() }
    func stop() { token = nil }
}
