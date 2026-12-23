import AwetCore
import Foundation

extension LiveSetupService {
    private struct Call {
        var setup: WorkSetup
        var trigger: SetupTrigger
        var reason: SetupOffer.Reason
        var expires: Date
        var late = false
    }

    func startTriggers() {
        let stream = events.events()
        background.append(Task { [weak self] in
            await self?.survey()
            for await event in stream {
                guard let self, !Task.isCancelled else { return }
                self.handle(event)
            }
        })
        restartTimer()
    }

    /// The next time is counted from the present clock and time zone, so a change of either starts over.
    private func restartTimer() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard let next = self?.checkSchedules(), let clock = self?.outside.clock else { return }
                await clock.wait(until: next)
            }
        }
    }

    private func survey() async {
        let displays = await outside.survey.displays(), disks = await outside.survey.disks(), wifi = await outside.survey.wifi()
        let outer = displays.filter { !$0.isBuiltIn }.map(\.reference)
        watch = ConnectionWatch(displays: outer, disks: disks, wifi: wifi)
        surroundings = Surroundings(displays: outer, disks: disks, wifi: wifi.name)
    }

    private func handle(_ event: MacEvent) {
        switch event {
        case .willSleep:
            isAwake = false
            settling?.cancel()
            watch?.sleeps(at: outside.clock.now)
        case .didWake:
            watch?.wakes(at: outside.clock.now)
            settling?.cancel()
            settling = Task { [weak self] in
                // Displays, disks and Wi-Fi need a moment. Then only what was not there before the sleep is new.
                await self?.outside.clock.sleep(10)
                guard let self, !Task.isCancelled else { return }
                self.isAwake = true
                for kind in [MacEvent.displays, .disks, .wifi] { await self.look(at: kind) }
                // Times that came during the sleep, now that there is something to open them on.
                self.restartTimer()
            }
        case .clockChanged: restartTimer()
        case .displays, .disks, .wifi: Task { [weak self] in await self?.look(at: event) }
        }
    }

    func look(at event: MacEvent) async {
        guard isAwake, watch != nil else { return }
        let now = outside.clock.now
        var new: Set<ConnectionWatch.Thing> = []
        switch event {
        case .displays:
            surroundings.displays = await outside.survey.displays().filter { !$0.isBuiltIn }.map(\.reference)
            new = watch?.update(displays: surroundings.displays, at: now) ?? []
        case .disks:
            surroundings.disks = await outside.survey.disks()
            new = watch?.update(disks: surroundings.disks, at: now) ?? []
        case .wifi:
            let reading = await outside.survey.wifi()
            surroundings.wifi = reading.name
            new = watch?.update(wifi: reading, at: now) ?? []
        case .willSleep, .didWake, .clockChanged: return
        }
        dropStaleOffers()
        guard !new.isEmpty else { return }
        fire(setups.flatMap { setup in
            setup.triggers.filter(\.enabled).compactMap { trigger in
                let match: (ConnectionWatch.Thing, SetupOffer.Reason)? = switch trigger.kind {
                case .schedule: nil
                case .display(let display): (.display(display.id), .display(display.name))
                case .disk(let disk): (.disk(disk.id), .disk(disk.name))
                case .wifi(let name): (.wifi(name), .wifi(name))
                }
                guard let match, new.contains(match.0) else { return nil }
                return Call(setup: setup, trigger: trigger, reason: match.1, expires: now.addingTimeInterval(ScheduleWatch.grace))
            }
        })
    }

    /// Returns when to look again. While asleep or just awake nothing starts; waking looks again.
    private func checkSchedules() -> Date {
        let now = outside.clock.now, calendar = outside.clock.calendar
        guard isAwake else { return now.addingTimeInterval(86400) }
        var next = now.addingTimeInterval(86400), calls: [Call] = []
        for setup in setups {
            for trigger in setup.triggers where trigger.enabled {
                guard case .schedule(let days, let minute) = trigger.kind else { continue }
                if let due = ScheduleWatch.due(days: days, minute: minute, fired: memory.fired[trigger.id], at: now, calendar: calendar) {
                    memory.fired[trigger.id] = due.fired
                    calls.append(Call(
                        setup: setup, trigger: trigger, reason: .schedule(minute: minute, late: due.late),
                        expires: due.date.addingTimeInterval(ScheduleWatch.grace), late: due.late))
                }
                if let date = ScheduleWatch.next(days: days, minute: minute, after: now, calendar: calendar) { next = min(next, date) }
            }
        }
        dropStaleOffers()
        // On the disk before anything opens, so a crash cannot start it a second time.
        if !calls.isEmpty, remember() { fire(calls) }
        return next
    }

    func passSchedules(of setup: WorkSetup, changedFrom before: WorkSetup?) {
        let now = outside.clock.now, calendar = outside.clock.calendar
        var changed = false
        for trigger in setup.triggers where before?.triggers.contains(trigger) != true {
            guard case .schedule(let days, let minute) = trigger.kind else { continue }
            memory.fired[trigger.id] = ScheduleWatch.latest(days: days, minute: minute, at: now, calendar: calendar)
                .map { SetupMemory.Fired(day: $0.day, minute: minute) }
            changed = true
        }
        if changed { remember() }
    }

    private func dropStaleOffers() {
        let now = outside.clock.now
        waitingOffers.removeAll { offer in
            switch offer.reason {
            case _ where offer.expires <= now: true
            case .display(let name): !surroundings.displays.contains { $0.name == name }
            case .disk(let name): !surroundings.disks.contains { $0.name == name }
            case .wifi(let name): surroundings.wifi != name
            case .schedule, .closeOthers: false
            }
        }
    }

    private func fire(_ calls: [Call]) {
        guard let active = calls.first(where: { $0.setup.id == activeID })?.setup else { return start(calls) }
        // "Selesai" is easily forgotten, and the setup stays the active one for days. It is open while one of its apps runs.
        Task { [weak self] in
            guard let self else { return }
            let isOpen = await self.isOpen(active)
            self.start(calls, closed: isOpen ? nil : active.id)
        }
    }

    private func isOpen(_ setup: WorkSetup) async -> Bool {
        let apps = await planner.apps(of: setup), running = await outside.apps.running()
        return apps.contains { app in running.contains { $0.app.isSameApp(as: app) } }
    }

    /// At most one setup opens by itself. Everything else at the same moment, or during a switch, becomes an offer.
    /// - Parameter closed: the active setup when none of its apps runs any more.
    private func start(_ calls: [Call], closed: UUID? = nil) {
        var mayOpen = run == nil
        for call in calls where (call.setup.id != activeID || call.setup.id == closed) && run?.setup.id != call.setup.id {
            if call.trigger.start == .atOnce, !call.late, mayOpen {
                mayOpen = false
                Task { [weak self] in await self?.openByItself(call) }
            } else {
                offer(call)
            }
        }
    }

    private func offer(_ call: Call) {
        guard !waitingOffers.contains(where: { $0.setupID == call.setup.id }) else { return }
        waitingOffers.append(SetupOffer(setupID: call.setup.id, name: call.setup.name, reason: call.reason, expires: call.expires))
    }

    private func openByItself(_ call: Call) async {
        // A dock brings a display and a disk moments apart, and both may start the same setup.
        let last = lastReport
        func isOpenAlready() -> Bool {
            run?.setup.id == call.setup.id || activeID == call.setup.id && lastReport?.setupID == call.setup.id && lastReport != last
        }
        guard var plan = await plan(for: call.setup.id, only: nil), !isOpenAlready() else { return }
        let others = plan.closes
        // Closing waits for a yes, unless the user allowed it for this setup. Running work always waits.
        if !call.setup.automaticMayClose { plan.closes = [] }
        plan.questions.removeAll { if case .runningWork = $0 { !call.setup.automaticMayClose } else { false } }
        guard await open(plan, answers: SwitchAnswers(), automatic: true) != nil else {
            if !isOpenAlready() { offer(call) }
            return
        }
        guard !call.setup.automaticMayClose, !others.isEmpty else { return }
        waitingOffers.append(SetupOffer(
            setupID: call.setup.id, name: call.setup.name, reason: .closeOthers(others),
            expires: outside.clock.now.addingTimeInterval(ScheduleWatch.grace)))
    }

    public func accept(_ offer: SetupOffer.ID) async -> SwitchPlan? {
        guard let taken = offers.first(where: { $0.id == offer }) ?? (accepted?.id == offer ? accepted : nil) else { return nil }
        dismiss(offer)
        guard case .closeOthers(let named) = taken.reason else { return await plan(for: taken.setupID, only: nil) }
        guard activeID == taken.setupID, taken.expires > outside.clock.now else { return nil }
        accepted = taken
        return await plan(for: taken.setupID, only: nil)?.onlyClosing(named, for: taken.id)
    }

    public func dismiss(_ offer: SetupOffer.ID) {
        waitingOffers.removeAll { $0.id == offer }
        if accepted?.id == offer { accepted = nil }
    }

    /// Another setup, or none: what did not belong to the last one is no longer a question.
    func dropCloseOffers() {
        waitingOffers.removeAll(where: \.closesOthers)
        accepted = nil
    }
}

extension SwitchPlan {
    /// Leaves out everything but quitting these apps, as far as they are still in the plan.
    func onlyClosing(_ apps: [AppReference], for offer: SetupOffer.ID) -> SwitchPlan {
        func isNamed(_ app: AppReference) -> Bool { apps.contains { $0.isSameApp(as: app) } }
        return SwitchPlan(
            setup: setup, opens: [], closes: closes.filter(isNamed),
            questions: questions.filter { if case .runningWork(let app, _) = $0 { isNamed(app) } else { false } }, closeOffer: offer)
    }
    /// Every app this plan may quit, also those that need a yes.
    var leaving: [AppReference] { closes + questions.compactMap { if case .runningWork(let app, _) = $0 { app } else { nil } } }
}

private extension WiFiReading {
    var name: String? { if case .network(let name) = self { name } else { nil } }
}
