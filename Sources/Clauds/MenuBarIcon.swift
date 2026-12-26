import AppKit
import Combine

/// The icon in the menu bar: what it shows, its tooltip and VoiceOver text, and its movement during a switch.
/// The star goes around the cloud as the 5-hour limit of the current account fills up. The drawing is in
/// `IconArt`.
@MainActor
final class MenuBarIcon {
    enum State: Equatable {
        /// Whole percent of the 5-hour limit of the current account.
        case percent(Int)
        /// A limit of the current account is reached.
        case reached
        /// The numbers are not known, there is no current account, or Side by Side.
        case resting
        case switching
    }

    static let framesPerSecond = 12.0
    /// Frames for one time around the cloud.
    static let framesPerTurn = 24

    /// The same numbers count as known as for auto-switch (`AutoSwitch.isReached`).
    static func state(accounts: [Account], activeID: UUID?, usage: [UUID: Usage], sideBySide: Bool,
                      switching: Bool, stop: Int, now: Date) -> State {
        if switching { return .switching }
        guard !sideBySide, let activeID, accounts.contains(where: { $0.id == activeID }),
              let reached = AutoSwitch.isReached(activeID: activeID, usage: usage, stop: stop, now: now)
        else { return .resting }
        if reached { return .reached }
        guard let fiveHour = usage[activeID]?.limits.first(where: AutoSwitch.isFiveHour) else { return .resting }
        return .percent(fiveHour.currentPercent(at: now))
    }

    /// The tooltip and the VoiceOver text. `account`: the name of the current account.
    static func text(_ state: State, account: String?) -> String {
        guard let account else { return "Clauds" }
        switch state {
        case .percent(let percent): return "Clauds. \(account): \(percent)% of the 5-hour limit used."
        case .reached: return "Clauds. \(account): limit reached."
        case .resting, .switching: return "Clauds"
        }
    }

    /// A template image: macOS colors it for light and dark menu bars.
    /// `turn`: where the star is during a switch, as a part of the way around.
    nonisolated static func image(_ state: State, turn: CGFloat = 0) -> NSImage {
        let used: CGFloat?
        switch state {
        case .percent(let percent): used = CGFloat(percent) / 100
        case .reached: used = 1
        case .resting: used = nil
        case .switching: used = turn
        }
        let full = state == .reached
        let image = NSImage(size: NSSize(width: 24, height: 18), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            IconArt.drawMark(context, in: rect, used: used, full: full)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The timer of the movement. It is there only while the star goes around.
    private(set) var timer: Timer?
    private var frame = 0
    private var shown: (state: State, still: Bool)?
    private var shownText: String?
    private var changes: AnyCancellable?
    private let store: AccountStore
    private let reduceMotion: () -> Bool
    private let now: () -> Date
    private let setImage: (NSImage, _ alpha: CGFloat) -> Void
    private let setText: (String) -> Void

    init(store: AccountStore,
         reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
         now: @escaping () -> Date = { Date() },
         setImage: @escaping (NSImage, CGFloat) -> Void, setText: @escaping (String) -> Void) {
        self.store = store
        self.reduceMotion = reduceMotion
        self.now = now
        self.setImage = setImage
        self.setText = setText
        // A change in the store, a change of Reduce Motion, and each minute: numbers get old and limits
        // reset while nothing else changes.
        changes = Publishers.Merge3(
            store.objectWillChange.map { _ in () },
            NSWorkspace.shared.notificationCenter
                .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification).map { _ in () },
            Timer.publish(every: 60, tolerance: 5, on: .main, in: .common).autoconnect().map { _ in () }
        ).sink { [weak self] in
            // Later, because the store tells of a change before it makes it. From the run loop, so that
            // the icon also changes while a dialog is open.
            Prompt.later { self?.update() }
        }
        update()
    }

    convenience init(item: NSStatusItem, store: AccountStore) {
        let button = item.button
        self.init(store: store,
                  setImage: { image, alpha in
                      button?.image = image
                      button?.alphaValue = alpha
                  },
                  setText: { text in
                      button?.toolTip = text
                      button?.setAccessibilityLabel(text)
                  })
    }

    /// Shows the state of the store. It draws again only when the whole percent or the state changes.
    func update() {
        let state = Self.state(accounts: store.accounts, activeID: store.activeID, usage: store.usage,
                               sideBySide: store.sideBySide, switching: store.isMoving, stop: store.stop,
                               now: now())
        let text = Self.text(state, account: store.activeAccount?.name)
        if text != shownText {
            shownText = text
            setText(text)
        }
        // With Reduce Motion the star stands still during a switch, and the icon is at half strength.
        let still = state == .switching && reduceMotion()
        if state == .switching, !still { startTurning() } else { stopTurning() }
        if let shown, shown.state == state, shown.still == still { return }
        shown = (state, still)
        setImage(Self.image(still ? .resting : state), still ? 0.5 : 1)
    }

    private func startTurning() {
        guard timer == nil else { return }
        frame = 0
        let timer = Timer(timeInterval: 1 / Self.framesPerSecond, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                self.frame = (self.frame + 1) % Self.framesPerTurn
                self.setImage(Self.image(.switching, turn: CGFloat(self.frame) / CGFloat(Self.framesPerTurn)), 1)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTurning() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Check

    /// Check hook: part of Clauds --auto-switch-check. Uses a demo store and no menu bar.
    static func selfCheck() -> [String] {
        var failures: [String] = []
        func expect(_ name: String, _ ok: Bool) { if !ok { failures.append("menu bar icon: \(name)") } }
        let account = Account(id: UUID(), name: "Work")
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        func usage(_ five: Int, week: Int = 10, live: Bool = true, age: TimeInterval = 60,
                   resetIn: TimeInterval = 3600) -> Usage {
            Usage(limits: [.init(label: "5h", fullName: "5h", percent: five, resetsAt: now.addingTimeInterval(resetIn)),
                           .init(label: "Week", fullName: "Week", percent: week, resetsAt: now.addingTimeInterval(86_400))],
                  sampledAt: now.addingTimeInterval(-age), isLive: live)
        }
        func state(_ value: Usage?, activeID: UUID? = account.id, sideBySide: Bool = false,
                   switching: Bool = false, stop: Int = AutoSwitch.fiveHourStop) -> State {
            Self.state(accounts: [account], activeID: activeID, usage: value.map { [account.id: $0] } ?? [:],
                       sideBySide: sideBySide, switching: switching, stop: stop, now: now)
        }

        // The state.
        for percent in [0, 50, 94] {
            expect("\(percent)%", state(usage(percent)) == .percent(percent))
        }
        expect("95%: reached", state(usage(95)) == .reached)
        expect("100%: reached", state(usage(100)) == .reached)
        expect("weekly limit reached", state(usage(10, week: 98)) == .reached)
        expect("stop 70: 72% is reached", state(usage(72), stop: 70) == .reached)
        expect("stop 70: 69% is not", state(usage(69), stop: 70) == .percent(69))
        expect("stop 99: 98% is not reached", state(usage(98), stop: 99) == .percent(98))
        expect("stop 50: a weekly 97 is not reached", state(usage(10, week: 97), stop: 50) == .percent(10))
        expect("no numbers: resting", state(nil) == .resting)
        expect("numbers that are not live: resting", state(usage(100, live: false)) == .resting)
        expect("old numbers: resting", state(usage(50, age: 3600)) == .resting)
        expect("no 5-hour limit: resting",
               state(Usage(limits: [.init(label: "Week", fullName: "Week", percent: 10, resetsAt: nil)],
                           sampledAt: now, isLive: true)) == .resting)
        expect("after the reset: 0%", state(usage(100, resetIn: -1)) == .percent(0))
        expect("Side by Side: resting", state(usage(100), sideBySide: true) == .resting)
        expect("no current account: resting", state(usage(100), activeID: nil) == .resting)
        expect("current account not in the list: resting",
               Self.state(accounts: [], activeID: account.id, usage: [account.id: usage(50)], sideBySide: false,
                          switching: false, stop: 95, now: now) == .resting)
        expect("switching", state(usage(50), switching: true) == .switching)
        expect("switching in Side by Side", state(nil, sideBySide: true, switching: true) == .switching)

        // The text.
        expect("text with a percent", text(.percent(62), account: "Work") == "Clauds. Work: 62% of the 5-hour limit used.")
        expect("text at a limit", text(.reached, account: "Work") == "Clauds. Work: limit reached.")
        expect("text at rest", text(.resting, account: "Work") == "Clauds")
        expect("text during a switch", text(.switching, account: "Work") == "Clauds")
        expect("text without an account", text(.percent(62), account: nil) == "Clauds")

        // The pictures.
        func pixels(_ image: NSImage) -> Data? {
            IconArt.png(width: 48, height: 36) { c in
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
                image.draw(in: NSRect(x: 0, y: 0, width: 48, height: 36))
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        let marks: [State] = [.percent(0), .percent(25), .percent(50), .percent(75), .percent(92), .reached, .resting]
        expect("a different picture for each state", Set(marks.compactMap { pixels(image($0)) }).count == marks.count)
        let resting = pixels(image(.resting))
        expect("the resting mark is no reading", !(0...100).contains { pixels(image(.percent($0))) == resting })
        expect("the star moves during a switch", pixels(image(.switching)) != pixels(image(.switching, turn: 0.5)))
        expect("a template image of 24 x 18", image(.resting).isTemplate && image(.resting).size == NSSize(width: 24, height: 18))

        // The icon with a store: what it draws, and its timer.
        func wait(_ seconds: TimeInterval = 0.05) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        let store = AccountStore(demo: true)
        var clock = now
        var reduce = false
        var alphas: [CGFloat] = []
        var texts: [String] = []
        let icon = MenuBarIcon(store: store, reduceMotion: { reduce }, now: { clock },
                               setImage: { alphas.append($1) }, setText: { texts.append($0) })
        func show(_ value: Usage, switching: Bool = false) {
            store.applyDemo(accounts: [account], activeID: account.id, sideBySide: false, running: [],
                            usage: [account.id: value], isSwitching: switching)
            wait()
        }
        expect("first picture at once", alphas == [1] && texts == ["Clauds"])
        show(usage(62))
        expect("a change in the store is drawn", alphas.count == 2 && texts.last == "Clauds. Work: 62% of the 5-hour limit used.")
        show(usage(62, age: 30))
        expect("same whole percent: no redraw", alphas.count == 2 && texts.count == 2)
        show(usage(63))
        expect("next percent: redraw", alphas.count == 3)
        show(usage(95))
        show(usage(100))
        expect("still reached: no redraw", alphas.count == 4 && texts.last == "Clauds. Work: limit reached.")

        func show(_ value: Usage, stop: Int) {
            store.applyDemo(accounts: [account], activeID: account.id, sideBySide: false, running: [],
                            usage: [account.id: value], stop: stop)
            wait()
        }
        show(usage(72), stop: 70)
        expect("the store's stop: 72% is reached at 70", texts.last == "Clauds. Work: limit reached.")
        show(usage(72), stop: 80)
        expect("and not at 80", texts.last == "Clauds. Work: 72% of the 5-hour limit used.")

        expect("no timer before a switch", icon.timer == nil)
        show(usage(10), switching: true)
        let turning = icon.timer
        expect("a switch starts the timer", turning?.isValid == true)
        expect("at most 12 frames a second", (turning?.timeInterval ?? 0) >= 1 / 12.0)
        expect("text while switching", texts.last == "Clauds")
        let before = alphas.count
        wait(0.5)
        let frames = alphas.count - before
        expect("the star goes around during a switch", frames >= 2 && frames <= 7)
        show(usage(10))
        expect("no timer after a switch", icon.timer == nil && turning?.isValid == false)
        let after = alphas.count
        wait(0.3)
        expect("no frames after a switch", alphas.count == after)

        reduce = true
        show(usage(10), switching: true)
        expect("Reduce Motion: no timer", icon.timer == nil)
        expect("Reduce Motion: half strength", alphas.last == 0.5)
        let still = alphas.count
        wait(0.3)
        expect("Reduce Motion: no frames", alphas.count == still)
        show(usage(10))
        expect("full strength after the switch", alphas.last == 1)

        reduce = false
        show(usage(10), switching: true)
        reduce = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                   object: nil)
        wait()
        expect("Reduce Motion turned on during a switch: the timer stops", icon.timer == nil && alphas.last == 0.5)
        reduce = false
        show(usage(10))

        store.applyDemoSwitch(.init(stage: .waiting, title: "", detail: ""))
        wait()
        expect("a switch that only waits: no movement", icon.timer == nil)
        store.applyDemoSwitch(.init(stage: .switching, title: "", detail: ""))
        wait()
        expect("the safe switch that moves: movement", icon.timer != nil)
        store.applyDemoSwitch(nil)
        wait()
        expect("no timer after the safe switch", icon.timer == nil)

        clock = now.addingTimeInterval(3600)
        icon.update()
        expect("numbers that got old: resting", texts.last == "Clauds")
        return failures
    }
}
