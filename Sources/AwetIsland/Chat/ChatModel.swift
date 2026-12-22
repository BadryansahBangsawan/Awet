import AwetCore
import Foundation
import Observation

/// The conversation with the mascot: bubble, field, local answers and the agent's stream.
@MainActor
@Observable
final class ChatModel {
    private(set) var bubble: Bubble?
    private(set) var isThinking = false
    /// Letters of the bubble shown so far.
    private(set) var typed = 0
    private(set) var isFieldOpen = false
    private(set) var isWorking = false
    var draft = ""

    let services: AppServices
    @ObservationIgnored var onTrick: (LocalQuestion.Trick) -> Void = { _ in }
    @ObservationIgnored var onDone: () -> Void = {}
    @ObservationIgnored var openMainWindow: (String) -> Void = { _ in }
    @ObservationIgnored var pickFolder: () async -> URL? = { nil }
    @ObservationIgnored var announce: (String) -> Void = Announcer.say
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored var typesOut = true
    @ObservationIgnored private var typing: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var stream: Task<Void, Never>?
    /// Goes up with every new conversation, so an old one can never write into the present bubble.
    @ObservationIgnored private var turn = 0

    static let lettersPerSecond = 36.0

    init(services: AppServices) { self.services = services }

    var isTalking: Bool { bubble.map { typed < $0.text.count } ?? false }
    var isVisible: Bool { bubble != nil || isThinking }

    // MARK: bubble

    func say(_ text: String, actions: [BubbleAction] = [], isOpenEnded: Bool = false) {
        isThinking = false
        bubble = Bubble(text, actions: actions, isOpenEnded: isOpenEnded)
        typed = typesOut ? 0 : text.count
        if !isOpenEnded { announce(text) }
        type()
    }

    /// A bubble nobody asked for. It never talks over a conversation.
    func remark(_ text: String, actions: [BubbleAction] = [], about news: News? = nil) {
        guard !isFieldOpen, !isWorking, !isThinking, bubble?.actions.isEmpty ?? true else { return }
        say(text, actions: actions)
        bubble?.news = news
    }

    /// Takes back a remark that no longer holds, such as a question that was answered elsewhere.
    func review(_ facts: CompanionFacts) {
        if let news = bubble?.news, !news.stillHolds(facts) { hush() }
    }

    // MARK: setups

    /// The list under a click on the mascot. A question that waits for an answer stays.
    func showSetups(_ setups: [WorkSetup], active: UUID?, pick: @escaping @MainActor (UUID) -> Void) {
        guard !setups.isEmpty, !isWorking, !isThinking, bubble?.actions.isEmpty ?? true else { return }
        hush()
        var made = Bubble("")
        (made.setups, made.active, made.pick) = (setups.map(BubbleSetup.init), active, pick)
        bubble = made
        announce(t("Pilih setup: %@", setups.map(\.name).joined(separator: ", ")))
    }

    /// True when a new offer would not talk over anything.
    var canOffer: Bool { !isFieldOpen && !isWorking && !isThinking && (bubble?.actions.isEmpty ?? true) }

    func offer(_ offer: SetupOffer, logos: [AppReference], actions: [BubbleAction]) {
        guard canOffer else { return }
        say(offer.text, actions: actions)
        bubble?.logos = logos
        bubble?.offerID = offer.id
    }

    func hush() {
        typing?.cancel()
        leaving?.cancel()
        bubble = nil
        isThinking = false
        typed = 0
    }

    private func think() {
        hush()
        isThinking = true
    }

    private func append(_ text: String) {
        guard var now = bubble, now.isOpenEnded else { return say(text, isOpenEnded: true) }
        now.text += text
        bubble = now
        if !typesOut { typed = now.text.count }
        if typing == nil { type() }
    }

    private func type() {
        typing?.cancel()
        leaving?.cancel()
        guard isTalking else {
            typing = nil
            return leaveLater()
        }
        typing = Task { [weak self] in
            let pause = 1.0 / SpritePlayer.fastest
            while let self, let bubble = self.bubble, self.typed < bubble.text.count {
                // Long answers speed up, so reading never waits for typing.
                let behind = bubble.text.count - self.typed
                let step = max(Int(Self.lettersPerSecond * pause), behind / 24)
                self.typed = min(bubble.text.count, self.typed + step)
                try? await Task.sleep(for: .seconds(pause))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            self.typing = nil
            self.leaveLater()
        }
    }

    private func leaveLater() {
        guard let bubble, bubble.actions.isEmpty, bubble.setups.isEmpty, !bubble.isOpenEnded else { return }
        let seconds = (isFieldOpen ? 9 : 3.6) + Double(bubble.text.count) * 0.045
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.hush() }
        }
    }

    // MARK: field

    func openField() {
        isFieldOpen = true
        if !isVisible { say(services.agents.installedTools.isEmpty ? t("Tanya kuota, baterai, atau sampah.") : t("Mau ngerjain apa?")) }
    }

    func closeField() {
        isFieldOpen = false
        if !isWorking, bubble?.actions.isEmpty ?? true { hush() }
    }

    func escape() { isWorking ? stopWork() : closeField() }

    /// Stops the agent. What it already changed stays as it is.
    func stopWork() {
        guard isWorking else { return }
        services.agents.cancelChat()
        endWork()
        say(t("Oke, saya stop."))
    }

    private func endWork() {
        turn += 1
        stream?.cancel()
        stream = nil
        isWorking = false
    }

    // MARK: sending

    func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isWorking else { return }
        if let question = LocalQuestion.match(text) {
            draft = ""
            answer(question)
        } else {
            Task { await prompt(text) }
        }
    }

    func answer(_ question: LocalQuestion) {
        let reply = LocalAnswer(services: services, now: now())
        switch question {
        case .quota(let tool): say(reply.quota(tool))
        case .battery: say(reply.battery)
        case .junk:
            let total = JunkTotal(services.cleanup)
            if !total.isKnown { offerScan(reply.junk) } else if total.suggested.bytes > 0 {
                say(reply.junk, actions: [
                    BubbleAction(title: t("Sapu"), isPrimary: true) { [weak self] in self?.offerSweep() },
                    BubbleAction(title: t("Nanti")) { [weak self] in self?.hush() },
                ])
            } else { say(reply.junk) }
        case .clean: offerSweep()
        case .setLimit(let limit): setLimit(limit)
        case .chargeFull:
            act({ await $0.setMode(.chargeToFull) }, done: t("Oke, saya isi sampai penuh sekali ini."))
        case .hello: say(t("Halo! Mau ngerjain apa hari ini?"))
        case .trick(let trick):
            onTrick(trick)
            switch trick {
            case .hop: say(t("Hup! Hup!"))
            case .sit: say(t("Duduk dulu, ya."))
            case .nap: say(t("Oke, bangunin kalau perlu."))
            case .walk: say(t("Siap, jalan."))
            }
        }
    }

    private func setLimit(_ limit: Int) {
        act({ battery in
            if !battery.settings.enabled {
                var settings = battery.settings
                settings.enabled = true
                await battery.apply(settings)
            }
            await battery.changeLimit(to: limit)
        }, done: t("Oke, cas saya potong di %d%%.", limit))
    }

    private func act(_ work: @escaping (any BatteryService) async -> Void, done: String) {
        guard let status = services.battery.status else { return say(t("Baterainya belum kebaca.")) }
        switch status.phase {
        case .helperMissing, .unsupported, .conflict:
            return say(LocalAnswer(services: services, now: now()).battery, actions: [
                BubbleAction(title: t("Buka Awet"), isPrimary: true) { [weak self] in self?.leave(for: "battery") },
                BubbleAction(title: t("Nanti")) { [weak self] in self?.hush() },
            ])
        default: break
        }
        think()
        turn += 1
        let mine = turn
        Task {
            await work(services.battery)
            guard mine == turn else { return }
            say(services.battery.lastError ?? done)
        }
    }

    // MARK: cleaning, always behind a click

    private func offerScan(_ text: String) {
        say(text, actions: [
            BubbleAction(title: t("Cek sekarang"), isPrimary: true) { [weak self] in self?.scan() },
            BubbleAction(title: t("Nanti")) { [weak self] in self?.hush() },
        ])
    }

    private func scan() {
        think()
        turn += 1
        let mine = turn
        Task {
            await services.cleanup.scan()
            if mine == turn { answer(.junk) }
        }
    }

    private func offerSweep() {
        let cleanup = services.cleanup
        let total = JunkTotal(cleanup).suggested
        let reply = LocalAnswer(services: services, now: now())
        guard total.isKnown else { return offerScan(reply.junk) }
        guard total.bytes > 0 else { return say(reply.junk) }
        let items = total.items
        say(reply.sweep(total), actions: [
            BubbleAction(title: t("Hapus"), isPrimary: true) { [weak self] in self?.sweep(items) },
            BubbleAction(title: t("Lihat dulu")) { [weak self] in self?.leave(for: "cleanup") },
            BubbleAction(title: t("Nanti")) { [weak self] in self?.hush() },
        ])
    }

    private func sweep(_ items: [JunkItem]) {
        guard !services.cleanup.isCleaning else { return }
        say(t("Bentar ya, saya sapu dulu."))
        turn += 1
        let mine = turn
        Task {
            let result = await services.cleanup.clean(items)
            guard mine == turn else { return }
            say(Self.words(for: result))
            if result.failures.isEmpty { onDone() }
        }
    }

    static func words(for result: CleanResult) -> String {
        var text =
            result.freedBytes > 0
            ? t("Bersih! %@ lega.", Fmt.bytes(result.freedBytes)) : result.trashedBytes > 0 ? t("Udah saya pindahin.") : t("Nggak ada yang kehapus.")
        if result.trashedBytes > 0 { text += t(" %@ ada di Trash kalau berubah pikiran.", Fmt.bytes(result.trashedBytes)) }
        if !result.failures.isEmpty { text += t(" %d nggak bisa dihapus.", result.failures.count) }
        return text
    }

    private func leave(for room: String) {
        hush()
        openMainWindow(room)
    }

    // MARK: agent

    private func prompt(_ text: String) async {
        let agents = services.agents
        guard agents.installedTools.contains(agents.chatTool) else {
            return say(t("%@ belum kepasang di Mac ini. Saya cuma bisa jawab soal kuota, baterai, sama sampah.", agents.chatTool.name))
        }
        if agents.projectFolder == nil {
            guard let folder = await pickFolder() else {
                return say(t("Pilih folder proyeknya dulu, biar saya tahu kerja di mana."))
            }
            agents.projectFolder = folder
        }
        draft = ""
        turn += 1
        let mine = turn
        isWorking = true
        think()
        stream = Task { [weak self] in
            for await event in agents.send(text) {
                guard let self, self.turn == mine else { return }
                self.receive(event)
            }
            guard let self, self.turn == mine else { return }
            self.finishWork()
        }
    }

    private func receive(_ event: ChatEvent) {
        switch event {
        case .text(let text): append(text)
        case .permission(let id, let summary): askPermission(id, summary)
        case .finished: finishWork()
        case .failed(let reason):
            endWork()
            say(reason)
        }
    }

    private func askPermission(_ id: String, _ summary: String) {
        let reply: (Bool) -> Void = { [weak self] allow in
            guard let self else { return }
            self.services.agents.answer(id, allow: allow)
            if self.isWorking { self.think() } else { self.hush() }
        }
        say(t("Boleh jalanin %@?", summary), actions: [
            BubbleAction(title: t("Boleh"), isPrimary: true) { reply(true) },
            BubbleAction(title: t("Jangan")) { reply(false) },
        ])
    }

    private func finishWork() {
        guard isWorking else { return }
        endWork()
        // A question that is still open keeps its buttons.
        if let bubble, !bubble.actions.isEmpty { return }
        if var last = bubble, last.isOpenEnded {
            last.isOpenEnded = false
            bubble = last
            announce(last.text)
            if typing == nil { leaveLater() }
        } else {
            say(t("Beres!"))
        }
        onDone()
    }
}
