import AVFoundation
import Observation

enum CameraAccess: Sendable { case notAsked, granted, denied }

/// A camera that is running. Whoever holds it must stop it.
protocol CameraFeed: AnyObject {
    @MainActor var layer: CALayer { get }
    /// Called when the camera is unplugged or taken away.
    @MainActor func onLost(_ run: @escaping @MainActor () -> Void)
    func stop()
}

protocol CameraSource: Sendable {
    func access() -> CameraAccess
    func ask() async -> CameraAccess
    /// Turns the camera on. nil when there is none, or it does not start.
    func open() async -> (any CameraFeed)?
}

/// A mirror. The camera is on exactly while the page is open; nothing is recorded or kept.
@MainActor
@Observable
final class CameraModel: PageFeed {
    enum State: Equatable { case off, needsPermission, denied, starting, running, failed }

    private(set) var state: State = .off
    private(set) var feed: (any CameraFeed)?
    @ObservationIgnored private let source: any CameraSource
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var isOpen = false

    init(source: any CameraSource = MacCamera(), fixed: State? = nil) {
        self.source = source
        if let fixed { state = fixed }
    }

    /// True from the moment the camera is asked to start.
    var isListening: Bool { feed != nil || opening != nil }

    func start() {
        guard !isOpen else { return }
        isOpen = true
        switch source.access() {
        case .notAsked: state = .needsPermission
        case .denied: state = .denied
        case .granted: run()
        }
    }

    func stop() {
        isOpen = false
        opening?.cancel()
        opening = nil
        feed?.stop()
        feed = nil
        state = .off
    }

    func ask() {
        Task { [weak self, source] in
            let answer = await source.ask()
            guard let self, self.isOpen else { return }
            if answer == .granted { self.run() } else { self.state = .denied }
        }
    }

    func run() {
        guard isOpen, !isListening else { return }
        state = .starting
        opening = Task { [weak self, source] in
            let made = await source.open()
            // The page may be gone by now, and then the light must go out again.
            guard !Task.isCancelled, let self, self.isOpen else {
                made?.stop()
                return
            }
            self.opening = nil
            self.feed = made
            self.state = made == nil ? .failed : .running
            made?.onLost { [weak self] in
                guard let self, self.isOpen else { return }
                self.feed?.stop()
                (self.feed, self.state) = (nil, .failed)
            }
        }
    }
}

struct MacCamera: CameraSource {
    func access() -> CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    func ask() async -> CameraAccess { await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied }

    func open() async -> (any CameraFeed)? {
        await withCheckedContinuation { done in
            MacCameraFeed.queue.async { done.resume(returning: MacCameraFeed()) }
        }
    }
}

/// Starting and stopping a session blocks, so both happen on one queue, in order.
private final class MacCameraFeed: CameraFeed, @unchecked Sendable {
    static let queue = DispatchQueue(label: "awet.camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    @MainActor private var tokens: [NoticeToken] = []
    @MainActor private(set) lazy var layer: CALayer = {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        return layer
    }()

    init?() {
        guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input)
        else { return nil }
        session.beginConfiguration()
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        session.addInput(input)
        session.commitConfiguration()
        session.startRunning()
        guard session.isRunning else { return nil }
    }

    @MainActor
    func onLost(_ run: @escaping @MainActor () -> Void) {
        let lost: @Sendable () -> Void = { Task { @MainActor in run() } }
        tokens = [
            NoticeToken(.default, AVCaptureSession.runtimeErrorNotification, object: session, lost),
            NoticeToken(.default, AVCaptureDevice.wasDisconnectedNotification) { [weak self] in
                guard let self, self.session.inputs.contains(where: { ($0 as? AVCaptureDeviceInput)?.device.isConnected == false }) else { return }
                lost()
            },
        ]
    }

    func stop() {
        Self.queue.async { [self] in
            session.stopRunning()
            session.inputs.forEach(session.removeInput)
        }
    }
}
