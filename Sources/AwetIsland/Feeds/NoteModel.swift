import AppKit
import Observation

/// One quick note. Saved a moment after the last key, when the page closes, and before the app quits.
@MainActor
@Observable
final class NoteModel: PageFeed {
    enum State: Equatable { case loading, ready, unreadable }

    private(set) var state: State = .loading
    private(set) var text = ""
    /// The disk refused the last save. The words are still here and go along with the next one.
    private(set) var isUnsaved = false
    @ObservationIgnored private let file: SavedFile
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var quitting: NoticeToken?
    @ObservationIgnored private var isDirty = false
    @ObservationIgnored private var isOpen = false

    init(file: SavedFile = SavedFile(name: "catatan.txt"), pause: Duration = .milliseconds(400), fixed: String? = nil, state: State? = nil, isUnsaved: Bool = false) {
        (self.file, self.pause, self.isUnsaved) = (file, pause, isUnsaved)
        if let fixed { (text, self.state) = (fixed, .ready) }
        if let state { self.state = state }
    }

    var isListening: Bool { isOpen }

    func start() {
        guard !isOpen else { return }
        isOpen = true
        // Words that never reached the disk are newer than what is there.
        if isDirty { return save() }
        reading = Task { [weak self, file] in
            let answer: State
            var found = ""
            do {
                let data = try await file.read() ?? Data()
                if let text = String(data: data, encoding: .utf8) { (answer, found) = (.ready, text) } else { answer = .unreadable }
            } catch { answer = .unreadable }
            guard !Task.isCancelled, let self, !self.isDirty else { return }
            (self.text, self.state) = (found, answer)
        }
    }

    func stop() {
        isOpen = false
        reading?.cancel()
        if isDirty { save() }
    }

    func write(_ next: String) {
        guard state == .ready, next != text else { return }
        text = next
        isDirty = true
        if quitting == nil {
            quitting = NoticeToken(.default, NSApplication.willTerminateNotification) { [weak self] in
                MainActor.assumeIsolated { self?.saveBeforeQuitting() }
            }
        }
        saving?.cancel()
        saving = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        saving?.cancel()
        let text = text
        saving = nil
        Task { [weak self, file] in
            let done = await file.write(Data(text.utf8))
            guard let self else { return }
            self.isUnsaved = !done
            if done, self.text == text { self.settled() }
        }
    }

    private func saveBeforeQuitting() {
        if isDirty, file.writeNow(Data(text.utf8)) { settled() }
    }

    private func settled() {
        isDirty = false
        quitting = nil
    }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
