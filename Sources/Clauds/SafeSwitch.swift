import Darwin
import Foundation

/// The safe switch: ask the open Code sessions to save and pause, wait until all are ready, quit Claude,
/// switch, and let the paused sessions continue. The contract is docs/SAFE-SWITCH.md, "Clauds: the switch".
///
/// Claude quits only when every open session is ready, or when the user chose that.
/// Everything that touches the world comes in through `World`, so that `--safe-switch-check` runs the same code.
@MainActor
final class SafeSwitch {
    static let lookEvery: TimeInterval = 5
    /// The least time between the two looks that must both find all sessions ready.
    static let readyGap: TimeInterval = 4
    /// The background work and the subagents of a session can need this long to stop after they are told.
    static let stopTime: TimeInterval = 5 * 60
    /// Two times that, so that a session that only needs to stop brings no question.
    static let questionAfter: TimeInterval = 2 * stopTime
    static let requestLife: TimeInterval = 5 * 60

    /// The state of the app at one moment.
    struct State {
        var accounts: [Account]
        var activeID: UUID?
        var usage: [UUID: Usage]
        var mode: AutoSwitch.Mode
        /// The percent of the 5-hour limit at which the current account is at its limit.
        var stop: Int
        var sideBySide: Bool
        /// All accounts use the same Code session files.
        var shared: Bool
        var claudeIsOpen: Bool
        /// A change of the data folders runs.
        var isSwitching: Bool
        /// Accounts that Claude never opened: they are no target for a switch that Clauds starts.
        var withoutData: Set<UUID> = []
    }

    struct World {
        var now: @MainActor () -> Date
        /// Seconds that only go forward: a change of the clock of the Mac does not count.
        var uptime: @MainActor () -> TimeInterval
        var state: @MainActor () -> State
        /// Nil: not known.
        var sessions: @MainActor () -> [SessionWatch.Session]?
        /// Whether the `paused` file of a session is there, also when the session is not open.
        var isPaused: @MainActor (_ sessionID: String) -> Bool
        var files: SwitchFiles
        /// Shows a question. `afterClick`: it answers a click of the user in Clauds.
        var ask: @MainActor (SwitchQuestion, _ afterClick: Bool, @escaping (SwitchQuestion.Choice) -> Void) -> Shown
        /// Quits Claude and moves the data folders. Claude stays closed. Returns the folder that keeps
        /// Claude data of no saved account, if there was such data.
        var swap: @MainActor (Account) async throws -> String?
        /// True when Claude runs.
        var openClaude: @MainActor () async -> Bool
        /// Opens a `claude://` link in the Claude app.
        var open: @MainActor (URL) async -> Void
        var report: @MainActor (Error) -> Void
        /// Turns on the mode Always and saves it. Only the user's yes comes here.
        var turnOnAutomatic: @MainActor () -> Void
        var show: @MainActor (Status?) -> Void
        /// The note in the panel after a switch that Clauds started.
        var note: @MainActor (String, String) -> Void
    }

    /// A question on the screen.
    struct Shown {
        /// New title and text, with the same buttons.
        var change: @MainActor (SwitchQuestion) -> Void
        var close: @MainActor () -> Void
    }

    /// What the panel shows while a switch is under way.
    struct Status: Equatable {
        enum Stage { case asking, waiting, switching }
        var stage: Stage
        var title: String
        var detail: String
    }

    private enum Kind {
        /// Mode Always, mode Ask, and a click on an account.
        case auto, ask, byHand
    }

    /// Paused sessions: session id to the id in its link, nil when it has none.
    private typealias Paused = [String: String?]

    private struct Flow {
        var kind: Kind
        /// The account that was active at the start.
        var from: UUID?
        var target: UUID
        /// The decision that started it. Nil for a switch by hand.
        var plan: AutoSwitch.Proposal?
        /// Sessions were shared at the start.
        var shared: Bool
        var requestID = UUID().uuidString.lowercased()
        var createdAt = Date.distantPast
        /// The uptime at which the question comes.
        var askAt = TimeInterval.infinity
        /// The uptime at the first of the looks in a row that found all sessions ready.
        var readySince: TimeInterval?
        var askedAtOnce = false
        /// The last check found the usage numbers too old to decide.
        var awaitsNumbers = false
        /// Sessions that were paused at a look. They are known also when they close later.
        var paused: Paused = [:]
    }

    private struct Open {
        var question: SwitchQuestion
        /// The question for the facts of now. Nil: there is nothing to ask at this moment.
        var make: () -> SwitchQuestion?
        var answer: (SwitchQuestion.Choice) -> Void
        var shown: Shown
    }

    /// Paused sessions of this account continue when its limit is reset, or at the next switch that works.
    private struct Due {
        var account: UUID?
        /// Paused when this was set: they continue also when they are not open at that time.
        var paused: Paused = [:]
        /// The kind of the switch that did not happen. Nil: the decision was to wait, in the mode Always.
        var stopped: Kind?
    }

    /// The decision of now for a switch that Clauds started. `unsure`: the numbers are not known.
    private enum Verdict { case go, unsure, stop }

    private let world: World
    /// One flow at a time. Nil: watching.
    private var flow: Flow?
    private var stage = Status.Stage.asking
    private var detail = ""
    private var open: Open?
    private var questionID = 0
    /// The uptime until which no new switch starts.
    private var pausedUntil: TimeInterval = 0
    private var resetDue: Due?
    /// The quit and switch that runs now. The checks wait for it.
    private(set) var task: Task<Void, Never>?

    init(world: World) {
        self.world = world
    }

    var isBusy: Bool { flow != nil }

    // MARK: Events

    /// After each live usage read.
    func usageRead() {
        guard let current = flow else {
            watchReset()
            startIfDue()
            return
        }
        guard stage != .switching, current.kind != .byHand else { return }
        switch follow() {
        case .stop:
            return stop()
        case .go:
            flow?.awaitsNumbers = false
        case .unsure:
            break
        }
        if flow?.target != current.target { retarget() } else { refreshQuestion() }
    }

    /// Every 5 seconds.
    func tick() {
        if flow != nil, stage == .waiting { return look() }
        conditionsChanged()
        refreshQuestion()   // a question before the wait follows the sessions too
    }

    /// After a change in the app: ends a flow whose switch is not possible any more. It does not look at
    /// the sessions, so that it never counts as a look.
    func conditionsChanged() {
        checkResetDue(world.state())
        guard let current = flow, stage != .switching else { return }
        // A question before a switch by hand stays when the user closes Claude.
        let needsClaude = stage == .waiting || current.kind != .byHand
        if !isPossible(current, world.state(), needsClaude: needsClaude) { abandon() }
    }

    /// A change of the data folders is about to quit Claude, so a wait is over.
    func layoutWillChange() {
        if flow != nil, stage != .switching { abandon() }
    }

    /// A click on an account in the panel.
    func switchByHand(to target: Account) {
        let state = world.state()
        guard flow == nil, !state.isSwitching, target.id != state.activeID else { return }
        flow = Flow(kind: .byHand, from: state.activeID, target: target.id, shared: state.shared)
        // With Claude closed there is no session to stop.
        guard state.claudeIsOpen else { return perform([:]) }
        askByHand()
    }

    /// "Switch Now" in the panel, while Clauds waits.
    func switchWithoutWaiting() {
        guard stage == .waiting, let current = flow else { return }
        guard isPossible(current, world.state(), needsClaude: true) else { return abandon() }
        // Nothing on the screen says that work stops, so this switches only when all sessions are ready.
        // Asked first: the last check calls the sessions ready when only the usage numbers are missing.
        if Self.allReady(world.sessions()), switchNow(onlyIfReady: true) { return }
        askWhileWaiting(afterClick: true)
    }

    /// The user's Cancel or "Not Now". Ends the flow. Paused sessions stay paused. A quit and switch that
    /// started goes on.
    func cancel() {
        guard flow != nil, stage != .switching else { return }
        // While Clauds only asks, no session was asked to pause: what an earlier switch left stays due.
        if stage == .waiting { resetDue = nil }
        end()
    }

    func resetPause() { pausedUntil = 0 }

    /// At the start of the app: a request that was left over after a crash.
    func removeLeftOver() {
        world.files.removeRequest()
    }

    // MARK: Watching

    private func decide(_ state: State) -> AutoSwitch.Decision {
        AutoSwitch.decide(accounts: state.accounts, activeID: state.activeID, usage: state.usage, stop: state.stop,
                          now: world.now(), withoutData: state.withoutData)
    }

    private func isReached(_ state: State) -> Bool? {
        AutoSwitch.isReached(activeID: state.activeID, usage: state.usage, stop: state.stop, now: world.now())
    }

    private func startIfDue() {
        let state = world.state()
        guard state.mode != .off, !state.sideBySide, !state.isSwitching, state.claudeIsOpen,
              // Auto-switch needs shared sessions: the next account must see the same ones.
              state.shared,
              world.uptime() >= pausedUntil,
              case .switchTo(let plan) = decide(state) else { return }
        flow = Flow(kind: state.mode == .auto ? .auto : .ask, from: state.activeID, target: plan.target.id,
                    plan: plan, shared: state.shared)
        if state.mode == .auto {
            startWaiting()
        } else {
            askToSwitch()
        }
    }

    /// Drops a due reset that the state of the app does not allow any more.
    private func checkResetDue(_ state: State) {
        guard let due = resetDue else { return }
        let allowed: Bool
        switch due.stopped {
        case nil: allowed = state.mode == .auto && !state.sideBySide && state.shared
        // The sessions paused for a switch that did not happen: the account and its sessions are the same.
        case .byHand: allowed = true
        case .auto, .ask: allowed = state.mode != .off
        }
        if !allowed || due.account != state.activeID { resetDue = nil }
    }

    /// After a wait, the paused sessions continue without a switch when the limit is reset.
    private func watchReset() {
        let state = world.state()
        checkResetDue(state)
        switch decide(state) {
        case .wait, .noRoom:
            guard state.mode == .auto, !state.sideBySide, state.shared else { return }
            var due = resetDue ?? Due(account: state.activeID)
            due.paused = Self.joined(due.paused, Self.paused(world.sessions() ?? [], cause: "limit"))
            resetDue = due
        case .switchTo:
            break
        case .stay:
            // `stay` also means "not known". Only known numbers can say that the limit is reset. But the user
            // chose a switch by hand without a look at them: only a limit that is known to be reached holds it.
            // With no account active there is nothing to continue: the sessions wait for the next switch.
            guard let due = resetDue, state.activeID != nil, !state.isSwitching, state.claudeIsOpen,
                  due.stopped == .byHand ? isReached(state) != true : isReached(state) == false,
                  let sessions = world.sessions() else { return }
            resetDue = nil
            // After a stop, the sessions paused because Clauds asked them to, whatever their cause says.
            let openNow = Self.paused(sessions, cause: due.stopped == nil ? "limit" : nil)
            for session in stillPaused(Self.joined(due.paused, openNow)) {
                _ = world.files.writeTicket(session: session.id, cause: "reset", now: world.now())
            }
        }
    }

    private static func paused(_ sessions: [SessionWatch.Session], cause: String? = nil) -> Paused {
        let found = sessions.filter { $0.isPaused && (cause == nil || $0.pauseCause == cause) }
        return found.reduce(into: [:]) { result, session in
            if let id = session.sessionId { result.updateValue(session.hostSessionId, forKey: id) }
        }
    }

    /// Each session one time, with a link id if one of the two has it.
    private static func joined(_ first: Paused, _ second: Paused) -> Paused {
        first.merging(second) { $1 ?? $0 }
    }

    /// The ones whose `paused` file is still there, in a fixed order. The user can have answered in the others.
    private func stillPaused(_ paused: Paused) -> [(id: String, host: String?)] {
        paused.keys.sorted().filter { world.isPaused($0) }.map { ($0, paused[$0] ?? nil) }
    }

    // MARK: The flow

    private func isPossible(_ flow: Flow, _ state: State, needsClaude: Bool) -> Bool {
        guard state.activeID == flow.from, state.accounts.contains(where: { $0.id == flow.target }),
              !state.sideBySide, !state.isSwitching, state.claudeIsOpen || !needsClaude,
              state.shared || !flow.shared else { return false }
        switch flow.kind {
        case .byHand: return true
        case .ask: return state.mode != .off
        case .auto: return state.mode == .auto
        }
    }

    /// Ends a flow whose switch is not possible or not necessary any more. The sessions that paused for it
    /// must not stay paused: they continue when the limit is reset.
    private func abandon() {
        // While Clauds only asks, no session was asked to pause.
        if let current = flow, stage == .waiting {
            makeDue(current, paused: Self.paused(world.sessions() ?? []), account: current.from)
        }
        end()
    }

    /// The sessions of a switch that did not happen continue when the limit of `account` is reset.
    private func makeDue(_ flow: Flow, paused: Paused, account: UUID?) {
        let earlier = resetDue?.account == account ? resetDue?.paused ?? [:] : [:]
        resetDue = Due(account: account, paused: Self.joined(Self.joined(earlier, flow.paused), paused),
                       stopped: flow.kind)
        checkResetDue(world.state())   // the mode Off ends it at once
    }

    /// The decision ends the wait, and the limit can be reset already.
    private func stop() {
        abandon()
        watchReset()
    }

    private func follow() -> Verdict {
        let state = world.state()
        switch decide(state) {
        case .switchTo(let plan):
            flow?.plan = plan
            flow?.target = plan.target.id
            return .go
        case .wait, .noRoom:
            return .stop
        case .stay:
            return isReached(state) == false ? .stop : .unsure
        }
    }

    /// The best account is a different one now.
    private func retarget() {
        publish()
        // All ready: there is nothing to ask about the new account, and the next looks switch.
        if let open, open.make() == nil { return dismissQuestion() }
        refreshQuestion()
    }

    private func askToSwitch() {
        stage = .asking
        publish()
        ask(afterClick: false, { [unowned self] in
            guard let flow, let plan = flow.plan else { return nil }
            return SwitchText.ask(current: name(flow.from), plan: plan, sessions: world.sessions(), now: world.now())
        }) { [weak self] choice in
            switch choice {
            case .confirm: self?.startWaiting()
            // "Switch Once" under a text that said that unfinished work stops: nothing to wait for.
            case .switchNow: self?.switchNow(onlyIfReady: false)
            case .always: self?.askAutomatic()
            default: self?.cancel()
            }
        }
    }

    /// "Always Switch": one more question that says what the automatic mode means.
    private func askAutomatic() {
        ask(afterClick: true, { [unowned self] in SwitchText.automatic(stop: world.state().stop) }) { [weak self] choice in
            guard let self else { return }
            guard choice == .confirm else { return self.cancel() }
            self.world.turnOnAutomatic()
            self.flow?.kind = .auto
            self.startWaiting()
        }
    }

    private func startWaiting() {
        guard flow != nil else { return }
        flow?.createdAt = world.now()
        flow?.askAt = world.uptime() + Self.questionAfter
        stage = .waiting
        look()
    }

    /// One look at the sessions while Clauds waits.
    private func look() {
        guard var current = flow else { return }
        guard isPossible(current, world.state(), needsClaude: true) else { return abandon() }
        let now = world.now()
        let uptime = world.uptime()
        // Written again at each look, so that no request outlives Clauds. When it cannot be written,
        // sessions are not asked, and they count as not ready until they are.
        world.files.writeRequest(id: current.requestID, created: current.createdAt,
                                 expires: now.addingTimeInterval(Self.requestLife))
        let sessions = world.sessions()
        let notReady = sessions?.filter { $0.notReady != nil }
        current.paused = Self.joined(current.paused, Self.paused(sessions ?? []))
        current.readySince = notReady?.isEmpty == true ? current.readySince ?? uptime : nil
        flow = current
        detail = SwitchText.waitingDetail(notReady?.count, reports: notReady?.contains(where: \.hasStatus) == true,
                                          background: notReady?.contains { $0.notReady == .background } == true,
                                          awaitsNumbers: current.awaitsNumbers)
        publish()
        // Ready two times in a row: a session can be between two turns at one look.
        if let since = current.readySince, uptime - since >= Self.readyGap,
           switchNow(onlyIfReady: true) {
            return
        }
        refreshQuestion()
        guard open == nil, let waiting = flow else { return }
        if notReady?.isEmpty == true {
            if waiting.awaitsNumbers, uptime >= waiting.askAt { askWhileWaiting() }
            return
        }
        // Sessions without the plugin never report ready: no need to wait 10 minutes to say that.
        let noneReports = notReady.map { !$0.contains(where: \.hasStatus) } ?? false
        if uptime >= waiting.askAt || (noneReports && !waiting.askedAtOnce) { askWhileWaiting() }
    }

    private func askWhileWaiting(afterClick: Bool = false) {
        flow?.askedAtOnce = true
        ask(afterClick: afterClick, { [unowned self] in waitingQuestion() }) { [weak self] choice in
            guard let self else { return }
            switch choice {
            case .switchNow: self.switchNow(onlyIfReady: false)
            // The text said that all sessions are ready: it switches only when they still are.
            case .switchIfReady:
                if !self.switchNow(onlyIfReady: true, decides: false) { self.askWhileWaiting(afterClick: true) }
            case .cancel: self.cancel()
            default: self.flow?.askAt = self.world.uptime() + Self.questionAfter
            }
        }
    }

    /// Nil: all are ready, and the next looks switch.
    private func waitingQuestion() -> SwitchQuestion? {
        guard let flow else { return nil }
        let notReady = world.sessions()?.filter { $0.notReady != nil }
        guard notReady?.isEmpty == true else {
            return SwitchText.notReady(target: name(flow.target), sessions: notReady)
        }
        return flow.awaitsNumbers ? SwitchText.noNumbers(target: name(flow.target)) : nil
    }

    private func askByHand() {
        guard flow != nil else { return }
        stage = .asking
        publish()
        ask(afterClick: true, { [unowned self] in byHandQuestion() }) { [weak self] choice in
            guard let self else { return }
            switch choice {
            case .confirm:
                // The sessions can have changed while the question was open.
                if !self.switchNow(onlyIfReady: true) { self.askByHand() }
            case .saveAndSwitch: self.startWaiting()
            case .switchNow: self.switchNow(onlyIfReady: false)
            case .always, .keepWaiting, .switchIfReady, .cancel: self.cancel()
            }
        }
    }

    private func byHandQuestion() -> SwitchQuestion? {
        guard let flow else { return nil }
        let target = name(flow.target)
        let neverOpened = world.state().withoutData.contains(flow.target)
        let sessions = world.sessions()
        let notReady = sessions?.filter { $0.notReady != nil }
        if let sessions, notReady?.isEmpty == true {
            return SwitchText.byHandReady(target: target, anyOpen: !sessions.isEmpty, neverOpened: neverOpened,
                                          shared: flow.shared)
        }
        // Saving helps only when a session has the plugin, and continuing needs shared sessions.
        let reporting = sessions?.filter(\.hasStatus).count ?? 0
        return SwitchText.byHandNotReady(target: target, sessions: notReady, canSave: flow.shared && reporting > 0,
                                         someSilent: reporting < sessions?.count ?? 0, neverOpened: neverOpened,
                                         shared: flow.shared)
    }

    /// The last check. Everything is read again here, directly before the quit.
    /// False: it must not quit yet, because not all sessions are ready.
    /// `decides`: a switch that Clauds started makes the decision again first.
    @discardableResult
    private func switchNow(onlyIfReady: Bool, decides: Bool = true) -> Bool {
        guard let current = flow, stage != .switching else { return true }
        guard isPossible(current, world.state(), needsClaude: current.kind != .byHand) else {
            abandon()
            return true
        }
        if onlyIfReady, decides, current.kind != .byHand {
            switch follow() {
            case .go: flow?.awaitsNumbers = false
            case .stop:
                stop()
                return true
            case .unsure:
                flow?.readySince = nil
                flow?.awaitsNumbers = true
                detail = SwitchText.waitingDetail(0, awaitsNumbers: true)
                publish()
                return false
            }
        }
        let sessions = world.sessions()
        if onlyIfReady, !Self.allReady(sessions) {
            flow?.readySince = nil
            return false
        }
        perform(Self.paused(sessions ?? []))
        return true
    }

    /// A list that is not known is not ready.
    private static func allReady(_ sessions: [SessionWatch.Session]?) -> Bool {
        sessions?.allSatisfy { $0.notReady == nil } == true
    }

    /// `openNow`: the paused sessions that are open.
    private func perform(_ openNow: Paused) {
        let state = world.state()
        guard let current = flow, let target = state.accounts.first(where: { $0.id == current.target }) else {
            return abandon()
        }
        dismissQuestion()
        stage = .switching
        publish()
        // Gone before the first ticket: a session that continues must not be asked to pause again.
        world.files.removeRequest()
        let fromName = name(current.from)
        // Also the sessions that an earlier switch left paused. Taken now, so that nothing drops them while
        // the folders move.
        checkResetDue(state)
        let paused = Self.joined(Self.joined(resetDue?.paused ?? [:], current.paused), openNow)
        resetDue = nil
        // An account that Claude never opened starts at the sign-in screen: no session continues there.
        // Without shared sessions the next account does not have them.
        let continues = current.shared && !state.withoutData.contains(target.id)
        task = Task {
            let kept: String?
            do {
                kept = try await world.swap(target)
            } catch {
                // Without shared sessions, a new account that stays active does not have the paused ones.
                var elsewhere = false
                if case SwitchError.notUndone(true, _) = error { elsewhere = !current.shared }
                // The user opened Claude again after the quit: the paused sessions are not open in it.
                var isNew = false
                if case SwitchError.claudeOpened = error { isNew = true }
                // A failed switch must not leave the user without Claude. Not when no account's data is in
                // Claude's folder: Claude would make a new, empty one there.
                if state.claudeIsOpen, isNew || !world.state().claudeIsOpen,
                   (error as? SwitchError)?.leavesNoData != true, await world.openClaude(), !elsewhere {
                    // Open again, so that the ticket of a later reset finds them.
                    await openLinks(stillPaused(paused).map(\.host))
                }
                if !elsewhere { makeDue(current, paused: paused, account: world.state().activeID) }
                finish()
                world.report(error)
                return
            }
            // Only now: the folders are swapped, and Claude is not open yet.
            let continuing = (continues ? stillPaused(paused) : []).filter {
                world.files.writeTicket(session: $0.id, cause: "switched", now: world.now())
            }
            if let kept {
                world.note("The earlier Claude login is kept", SwitchText.kept(kept))
            } else if current.kind != .byHand, let plan = current.plan {
                world.note("Switched to \(target.name)",
                           SwitchText.note(current: fromName, limit: plan.limit, continuing: continuing.count, now: world.now()))
            }
            if await world.openClaude() { await openLinks(continuing.map(\.host)) }
            finish()
        }
    }

    private func openLinks(_ hosts: [String?]) async {
        for host in hosts {
            if let link = host.flatMap(Self.link) { await world.open(link) }
        }
    }

    /// Ends the flow without a switch.
    private func end() {
        world.files.removeRequest()
        finish()
    }

    private func finish() {
        dismissQuestion()
        flow = nil
        detail = ""
        pausedUntil = world.uptime() + AutoSwitch.pause
        world.show(nil)
    }

    // MARK: Helpers

    private func ask(afterClick: Bool, _ make: @escaping () -> SwitchQuestion?,
                     answer: @escaping (SwitchQuestion.Choice) -> Void) {
        dismissQuestion()
        guard let question = make() else { return }
        let id = questionID
        let shown = world.ask(question, afterClick) { [weak self] choice in
            // An answer of a question that is closed does nothing.
            guard let self, self.questionID == id else { return }
            self.dismissQuestion()
            answer(choice)
        }
        open = Open(question: question, make: make, answer: answer, shown: shown)
    }

    /// The open question says the facts of now. With the same buttons the window stays.
    private func refreshQuestion() {
        guard let old = open, let question = old.make(), question != old.question else { return }
        // A new window that the user did not ask for.
        guard question.buttons == old.question.buttons else {
            return ask(afterClick: false, old.make, answer: old.answer)
        }
        open?.question = question
        old.shown.change(question)
    }

    private func dismissQuestion() {
        questionID += 1
        let close = open?.shown.close
        open = nil
        close?()
    }

    private func publish() {
        guard let flow else { return world.show(nil) }
        world.show(Status(stage: stage, title: SwitchText.waitingTitle(name(flow.target)), detail: detail))
    }

    private func name(_ id: UUID?) -> String {
        world.state().accounts.first { $0.id == id }?.name ?? ""
    }

    static func link(_ hostSessionId: String) -> URL? {
        guard SessionWatch.isHostID(hostSessionId) else { return nil }
        return URL(string: "claude://claude.ai/epitaxy/\(hostSessionId)")
    }
}

/// The files that Clauds writes for the plugin, in `~/.claude/worklog-guard`: each one is written to a
/// temporary file and renamed, only the user can read it, and nothing goes through a link.
struct SwitchFiles {
    static let ticketLife: TimeInterval = 30 * 60

    /// `~/.claude`
    var claudeHome: URL

    @discardableResult
    func writeRequest(id: String, created: Date, expires: Date) -> Bool {
        withFolder(nil, create: true) { folder in
            write(["v": 1, "id": id, "created_at": Self.milliseconds(created),
                   "expires_at": Self.milliseconds(expires)], to: "request.json", in: folder)
        }
    }

    func removeRequest() {
        _ = withFolder(nil, create: false) { unlinkat($0, "request.json", 0) == 0 }
    }

    /// `cause`: "switched" or "reset".
    func writeTicket(session: String, cause: String, now: Date) -> Bool {
        guard SessionWatch.isSessionID(session) else { return false }
        return withFolder("continue", create: true) { folder in
            write(["v": 1, "session_id": session, "id": UUID().uuidString.lowercased(), "cause": cause,
                   "created_at": Self.milliseconds(now),
                   "expires_at": Self.milliseconds(now.addingTimeInterval(Self.ticketLife))],
                  to: session + ".json", in: folder)
        }
    }

    /// The limit that the user chose, from `settings.json`. Nil: no usable value. The plugin reads it by the
    /// same rules: a whole number from 50 to 99, `v` 1, no link.
    func readStop() -> Int? {
        guard let record = settings(), Self.number(record["v"]) == 1,
              let stop = Self.number(record["five_hour_stop"]), let whole = Int(exactly: stop),
              AutoSwitch.stopRange.contains(whole) else { return nil }
        return whole
    }

    /// Other keys of the file stay. A user who only chats has no `~/.claude` yet.
    func writeStop(_ stop: Int) -> Bool {
        mkdir(claudeHome.path, 0o700)
        var record = settings() ?? [:]
        record["v"] = 1
        record["five_hour_stop"] = stop
        // A number that is too large for JSON can be read, but not written: then only the two keys stay.
        if !JSONSerialization.isValidJSONObject(record) { record = ["v": 1, "five_hour_stop": stop] }
        return withFolder(nil, create: true) { write(record, to: "settings.json", in: $0) }
    }

    private func settings() -> [String: Any]? {
        var record: [String: Any]?
        _ = withFolder(nil, create: false) { folder in
            guard var data = SessionWatch.readFile("settings.json", in: folder) else { return false }
            // One byte order mark, which an editor can add.
            if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
            guard !data.starts(with: [0xEF, 0xBB, 0xBF]) else { return false }
            // The plugin reads UTF-8 only, and one wrong byte does not stop it.
            record = (try? JSONSerialization.jsonObject(with: Data(String(decoding: data, as: UTF8.self).utf8)))
                as? [String: Any]
            return true
        }
        return record
    }

    /// A JSON number. `true` is no number here.
    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private static func milliseconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

    private func withFolder(_ sub: String?, create: Bool, _ body: (Int32) -> Bool) -> Bool {
        var folder = open(claudeHome.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { return false }
        for name in ["worklog-guard", sub].compactMap({ $0 }) {
            if create { mkdirat(folder, name, 0o700) }
            let next = SessionWatch.openFolder(name, in: folder)
            close(folder)
            guard let next else { return false }
            folder = next
            if create { fchmod(folder, 0o700) }
        }
        defer { close(folder) }
        return body(folder)
    }

    private func write(_ record: [String: Any], to name: String, in folder: Int32) -> Bool {
        // The first check, because the writer stops the program for a value that it cannot write.
        guard JSONSerialization.isValidJSONObject(record),
              let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return false }
        let temporary = ".\(UUID().uuidString).tmp"
        let descriptor = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        fchmod(descriptor, 0o600)
        // A rename takes the place of a link at the name; it does not write through it.
        guard (try? handle.write(contentsOf: data)) != nil, renameat(folder, temporary, folder, name) == 0 else {
            unlinkat(folder, temporary, 0)
            return false
        }
        return true
    }
}

/// The texts of the safe switch.
enum SwitchText {
    static func sessions(_ count: Int) -> String { count == 1 ? "1 Code session" : "\(count) Code sessions" }

    static func waitingTitle(_ target: String) -> String { "Switching to \(target)" }

    /// Added where some open sessions have the plugin and some do not.
    static let notAsked = " Sessions without the worklog-guard plugin are not asked."

    /// Added where the sessions are asked to save.
    static let takesTime = " This can take 5 minutes or more."

    /// `notReady` nil: not known. `reports`: a session that is not ready has the plugin. `background`: one has
    /// background work. `awaitsNumbers`: all are ready, but the usage numbers are too old.
    static func waitingDetail(_ notReady: Int?, reports: Bool = true, background: Bool = false,
                              awaitsNumbers: Bool = false) -> String {
        guard let notReady else { return "Clauds cannot tell which Code sessions are open." }
        if notReady == 0 {
            return awaitsNumbers
                ? "All Code sessions are ready. Clauds waits for new usage numbers."
                : "All Code sessions are ready."
        }
        guard reports else { return "\(sessions(notReady)) can still be working." }
        let waiting = "Waiting for \(sessions(notReady)) to save and pause."
        return background ? waiting + " Background work can need 5 minutes or more to stop." : waiting
    }

    /// One short sentence for each kind of reason that occurs.
    static func reasons(_ notReady: [SessionWatch.Session]) -> String {
        SessionWatch.Reason.allCases.compactMap { reason -> String? in
            let count = notReady.filter { $0.notReady == reason }.count
            guard count > 0 else { return nil }
            switch reason {
            case .working: return "\(count) still working."
            case .background: return "\(count) with background work or a scheduled wake-up."
            case .unsaved: return "\(count) paused without a saved work log."
            case .failed: return "\(count) stopped by an error."
            case .waiting: return "\(count) waiting for your answer."
            case .unknown: return "\(count) with an unknown state."
            }
        }.joined(separator: " ")
    }

    /// The question while Clauds waits. `sessions`: the ones that are not ready, nil when not known.
    static func notReady(target: String, sessions notReady: [SessionWatch.Session]?) -> SwitchQuestion {
        var title = "Code sessions are not ready"
        var why = "Clauds cannot tell which Code sessions are open."
        if let notReady {
            title = "\(sessions(notReady.count)) \(notReady.count == 1 ? "is" : "are") not ready"
            why = reasons(notReady)
        }
        return SwitchQuestion(
            title: title,
            message: "Clauds wants to switch to \(target). \(why)\n\nIf you switch now, Claude quits, and work that is not saved in these sessions stops. If you keep waiting, Clauds switches when all sessions are ready.",
            buttons: waitingButtons(.switchNow))
    }

    /// `switchNow`: what "Switch Now" does under the text of this question.
    private static func waitingButtons(_ switchNow: SwitchQuestion.Choice) -> [SwitchQuestion.Button] {
        [.init(title: "Keep Waiting", choice: .keepWaiting),
         .init(title: "Switch Now", choice: switchNow, isDestructive: true),
         .init(title: "Cancel", choice: .cancel)]
    }

    /// All sessions are ready, but Clauds cannot decide.
    static func noNumbers(target: String) -> SwitchQuestion {
        SwitchQuestion(
            title: "Clauds cannot read the usage limits",
            message: "All Code sessions are ready, and Clauds wants to switch to \(target). But it has no new usage numbers, so it does not know if the switch is still necessary.\n\nIf you switch now, Claude quits and opens again with \(target), and the paused sessions continue. If you keep waiting, Clauds switches when it has new numbers.",
            buttons: waitingButtons(.switchIfReady))
    }

    /// What a switch by hand does with Claude. An account that Claude never opened has no login there yet.
    private static func opens(_ target: String, neverOpened: Bool) -> String {
        neverOpened
            ? "Claude quits and opens again at the sign-in screen, because \(target) was never opened in Claude"
            : "Claude quits and opens again with this account"
    }

    /// By hand without shared sessions: what the next account does not have.
    private static func unseen(_ target: String, shared: Bool) -> String {
        shared ? "" : " Without Share Code sessions, \(target) does not see the Code sessions that you have now."
    }

    static func byHandReady(target: String, anyOpen: Bool, neverOpened: Bool, shared: Bool) -> SwitchQuestion {
        SwitchQuestion(
            title: "Switch to \(target)?",
            message: opens(target, neverOpened: neverOpened) + "."
                + (anyOpen ? " All open Code sessions are ready." : "") + unseen(target, shared: shared),
            buttons: [.init(title: "Switch", choice: .confirm), .init(title: "Cancel", choice: .cancel)])
    }

    static func byHandNotReady(target: String, sessions notReady: [SessionWatch.Session]?,
                               canSave: Bool, someSilent: Bool, neverOpened: Bool, shared: Bool) -> SwitchQuestion {
        let title = "Switch to \(target)?"
        if canSave, let notReady {
            let then = neverOpened
                ? " Then Claude quits and opens again at the sign-in screen, because \(target) was never opened in Claude. The paused sessions do not continue by themselves: answer in them later."
                : " Then Claude quits and opens again with this account, and the paused sessions continue."
            return SwitchQuestion(
                title: title,
                message: "\(sessions(notReady.count)) \(notReady.count == 1 ? "is" : "are") not ready. \(reasons(notReady))\n\nSave and Switch asks them to save their work and pause.\(takesTime)\(someSilent ? notAsked : "")\(then) Switch Now stops them.",
                buttons: [.init(title: "Save and Switch", choice: .saveAndSwitch),
                          .init(title: "Switch Now", choice: .switchNow, isDestructive: true),
                          .init(title: "Cancel", choice: .cancel)])
        }
        let effect = opens(target, neverOpened: neverOpened) + ", and unfinished work in open sessions stops."
            + unseen(target, shared: shared)
        let message = notReady.map { "\(sessions($0.count)) can still be working. \(effect)" }
            ?? "Clauds cannot tell which Code sessions are open. \(effect)"
        // Cancel first: Escape cancels, and Return does nothing.
        return SwitchQuestion(title: title, message: message,
                              buttons: [.init(title: "Cancel", choice: .cancel),
                                        .init(title: "Switch Now", choice: .switchNow, isDestructive: true)])
    }

    /// The question of the mode Ask.
    /// `sessions`: all open ones, nil when not known.
    static func ask(current: String, plan: AutoSwitch.Proposal, sessions all: [SessionWatch.Session]?,
                    now: Date) -> SwitchQuestion {
        let target = plan.target.name
        let numbers = "\(reason(plan.limit, now: now)) The best account to use next is \(target). Its fullest limit is at \(plan.targetPercent)%."
        let reporting = all?.filter(\.hasStatus).count ?? 0
        // Sessions not known, or none with the plugin: none can be asked to save. The button does what
        // the text says.
        let stops = all?.isEmpty != true && reporting == 0
        let effect: String
        if all == nil {
            effect = "If you switch, Claude quits and opens again with \(target). Clauds cannot tell which Code sessions are open. Unfinished work in them stops."
        } else if all?.isEmpty == true {
            effect = "If you switch, Claude quits and opens again with \(target)."
        } else if stops {
            effect = "If you switch, Claude quits and opens again with \(target). Clauds cannot ask the open Code sessions to save their work, because the worklog-guard plugin is not active in them. Unfinished work in them stops."
        } else {
            let silent = reporting < all?.count ?? 0 ? notAsked : ""
            effect = "If you switch, Clauds asks the open Code sessions to save their work and pause.\(takesTime) Then Claude quits and opens again with \(target), and the paused sessions continue.\(silent)"
        }
        return SwitchQuestion(title: "\(current) is near a limit", message: "\(numbers)\n\n\(effect)",
                              buttons: [.init(title: "Switch Once", choice: stops ? .switchNow : .confirm),
                                        .init(title: "Always Switch", choice: .always),
                                        .init(title: "Not Now", choice: .cancel)])
    }

    /// Before the mode Always is turned on, from the panel or from "Always Switch".
    static func automatic(stop: Int) -> SwitchQuestion {
        SwitchQuestion(
            title: "Switch automatically?",
            message: "When the current account reaches \(stop)% of its 5-hour limit or \(AutoSwitch.weeklyStop)% of a weekly limit, Clauds goes to an account that has room. To pick one, it looks at how much of each weekly limit is left and how soon that limit resets, so that less of it is lost. It does not ask. First, it asks the open Code sessions to save their work and pause, and it waits until they are ready. Then Claude quits and opens again, and the paused sessions continue. This needs the worklog-guard plugin and Share Code sessions.\n\nAnthropic's terms do not say if automatic switching is allowed. Anthropic could restrict an account. You can turn this off in the panel at any time.\n\nChoose Ask in the panel if you want to decide each time.",
            buttons: [.init(title: "Always Switch", choice: .confirm), .init(title: "Cancel", choice: .cancel)])
    }

    private static let restarts = "Claude quits and opens again, and running Code sessions stop. "
    private static let sharesSessions = "Then every account uses the same Code sessions. For each session, the newer version is kept."

    /// Before a mode of auto-switch is selected while sharing is off.
    static func turnOnSharing(claudeIsOpen: Bool) -> SwitchQuestion {
        yesOrCancel("Turn on Share Code sessions?",
                    "Auto-switch needs it, because the next account must see the same Code sessions.\n\n"
                        + (claudeIsOpen ? restarts : "") + sharesSessions,
                    claudeIsOpen ? "Restart Claude" : "Turn On")
    }

    /// The question before the switch "Share Code sessions" changes. Nil: there is nothing to ask.
    /// Not for turning it on in Side by Side: that has its own warning.
    static func sharing(on: Bool, claudeIsOpen: Bool, sideBySide: Bool, mode: AutoSwitch.Mode) -> SwitchQuestion? {
        // In Side by Side auto-switch keeps its mode: it does not work there anyway.
        let ends = !on && !sideBySide && mode != .off
            ? " Auto-switch turns off, because it needs shared sessions." : ""
        guard claudeIsOpen || !ends.isEmpty else { return nil }
        let message: String
        if !claudeIsOpen {
            message = "Each account then has its own separate copy of the Code sessions."
        } else if on {
            message = restarts + sharesSessions
        } else {
            message = restarts + "Then each account has its own separate copy of the Code sessions."
        }
        return yesOrCancel(on ? "Share Code sessions?" : "Stop sharing Code sessions?", message + ends,
                           claudeIsOpen ? "Restart Claude" : "Stop Sharing")
    }

    private static func yesOrCancel(_ title: String, _ message: String, _ yes: String) -> SwitchQuestion {
        SwitchQuestion(title: title, message: message,
                       buttons: [.init(title: yes, choice: .confirm), .init(title: "Cancel", choice: .cancel)])
    }

    /// After a switch that found Claude data of no saved account.
    static func kept(_ folder: String) -> String {
        "It belonged to no saved account. Its data is in Profiles/\(folder), in ~/Library/Application Support/Clauds."
    }

    static func note(current: String, limit: Usage.Limit, continuing: Int, now: Date) -> String {
        var text = "\(current) was near a limit. \(reason(limit, now: now))"
        if continuing > 0 {
            text += " \(continuing) paused \(continuing == 1 ? "session" : "sessions") will continue."
        }
        return text
    }

    private static func reason(_ limit: Usage.Limit, now: Date) -> String {
        "\(limit.fullName): \(limit.currentPercent(at: now))% used."
    }
}
