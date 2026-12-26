import AppKit
import SwiftUI

/// Check hook: part of `Clauds --auto-switch-check`. Tests what the panel shows: `PanelFacts` and the
/// contrast of the texts in `PanelTheme`.
enum PanelCheck {
    static func selfCheck() -> [String] {
        var failures: [String] = []
        func expect(_ name: String, _ ok: Bool) { if !ok { failures.append("panel: " + name) } }
        checkBadges(expect)
        checkStates(expect)
        checkLists(expect)
        checkWeek(expect)
        checkContrast(expect)
        for dark in [false, true] {
            let (plain, solid) = (PanelTheme(dark: dark), PanelTheme(dark: dark, solidLines: true))
            expect("Increase Contrast gives solid lines",
                   solid.edge.a == 1 && solid.line.a == 1 && plain.edge.a < 1 && plain.line.a < 1)
        }
        return failures
    }

    /// The parts that need the panel itself.
    @MainActor static func viewCheck() -> [String] {
        var failures: [String] = []
        func expect(_ name: String, _ ok: Bool) { if !ok { failures.append("panel: " + name) } }
        checkRowsInSight(expect)
        checkQuestionInFront(expect)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clauds-panel-check-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do { try checkPanel(root, expect) } catch { expect("a store for the check: \(error)", false) }
        return failures
    }

    private typealias Expect = (String, Bool) -> Void

    /// A list with less room than its rows ends in the middle of a row.
    private static func checkRowsInSight(_ expect: Expect) {
        let lists: [([CGFloat], CGFloat)] = [
            ([49, 49, 49], 0), ([49, 49, 49, 49], 0), ([49, 80, 49, 65, 49, 49], 24),
            (Array(repeating: 49, count: 6), 24),
        ]
        for (rows, more) in lists {
            let full = rows.reduce(0, +) + more
            func height(_ room: CGFloat?) -> CGFloat { ScrollingRows.height(rows: rows, more: more, room: room) }
            let least = rows[0] + rows[1] + rows[2] / 2
            expect("a list with room is complete", height(nil) == full && height(full) == full && height(full + 9) == full)
            expect("the least height is 2 rows and a half", height(0) == least)
            for room in stride(from: CGFloat(0), to: full - 1, by: 1) {
                let cut = height(room)
                var above: CGFloat = 0
                let isMiddle = rows.contains { row in
                    defer { above += row }
                    return cut == above + row / 2
                }
                guard isMiddle, cut <= max(room + 0.5, least), height(cut) == cut else {
                    expect("a list with room for \(room) of \(full) ends in the middle of a row", false)
                    break
                }
            }
        }
        expect("2 rows do not scroll", ScrollingRows.height(rows: [49, 49], more: 0, room: 0) == 98)
    }

    /// "Show" in the panel needs the question that is open. No window comes on the screen here.
    @MainActor private static func checkQuestionInFront(_ expect: Expect) {
        let question = SwitchQuestion(title: "Check", message: "", buttons: [.init(title: "OK", choice: .cancel)])
        let window = QuestionWindow.open(question) { _ in }
        expect("the open question is known", QuestionWindow.onScreen === window)
        window.close()
        expect("a closed question is not", QuestionWindow.onScreen == nil)
    }

    @MainActor private static func checkPanel(_ root: URL, _ expect: Expect) throws {
        let accounts = (1...12).map { Account(id: UUID(), name: "Team Seat \($0)") }
        func numbers(_ list: [Account]) -> [UUID: Usage] {
            Dictionary(uniqueKeysWithValues: list.enumerated().map { index, account in
                (account.id, Demo.usage(index * 8, index * 7, index * 4, minutesLeft: 60 + Double(index) * 20,
                                        weekDays: 0.5 + Double(index) * 0.5))
            })
        }
        func height(_ store: AccountStore, _ limit: CGFloat?) -> CGFloat {
            autoreleasepool { NSHostingView(rootView: MenuContent(store: store, maxHeight: limit)).fittingSize.height }
        }
        for count in [0, 1, 2, 4, 6, 7, 9, 12] {
            let list = Array(accounts.prefix(count))
            let store = try Demo.store(root, list, active: list.first, usage: numbers(list))
            let full = height(store, nil)
            for limit in stride(from: CGFloat(300), through: 1000, by: 35) {
                let got = height(store, limit)
                // The list gives way in steps of a row, and never more than it must.
                guard got <= limit + 0.5, got >= min(full, limit) - 50 else {
                    expect("\(count) accounts, room for \(limit): the panel is \(got) high", false)
                    break
                }
            }
        }

        // With less room, the list ends in the middle of a row, so the possible heights are far apart. A panel
        // that does not fit is cut at its limit, and then some heights are almost the same.
        let nine = Array(accounts.prefix(9))
        var withoutNotes: CGFloat = 0
        for notes in [false, true] {
            let failed = notes ? [nine[2], nine[5]] : []
            let store = try Demo.store(root, nine, active: nine[0], usage: numbers(nine),
                                       states: Dictionary(uniqueKeysWithValues: failed.map { ($0.id, .failed("No answer")) }))
            let full = height(store, nil)
            let heights = Set(stride(from: full - 130, to: full - 10, by: 1).map { height(store, $0) }).sorted()
            expect("the list ends in the middle of a row\(notes ? ", with notes" : "")",
                   heights.count >= 2 && zip(heights, heights.dropFirst()).allSatisfy { $1 - $0 > 20 })
            // The panel counts the real height of each row: a note makes a row higher.
            if notes { expect("two notes make the panel higher", full > withoutNotes + 40) } else { withoutNotes = full }
        }

        // An account that Claude never opened is no suggestion.
        let two = Array(accounts.prefix(2))
        let store = try Demo.store(root, two, active: two[0], usage: numbers(two))
        let withSuggestion = height(store, nil)
        try FileManager.default.removeItem(at: store.profileDir(for: two[1].id))
        expect("no suggestion of an account without data", height(store, nil) < withSuggestion - 20)

        // The cards and the offer of the plugin use what the store says.
        store.setStop(70) { _ in }
        let cards = two.map { MenuContent(store: store, maxHeight: nil).info($0, color: 0) }
        expect("the cards have the user's limit", store.stop == 70 && cards.allSatisfy { $0.stop == 70 })
        store.applyDemoSwitch(.init(stage: .waiting, title: "", detail: ""))
        expect("no offer of the plugin while a switch waits", store.plugin.isBusy)
        store.applyDemoSwitch(nil)

        let normal = Demo.panel(store, dark: true)?.tiffRepresentation
        expect("a picture of the panel", normal != nil && Demo.panel(store, dark: true)?.tiffRepresentation == normal)
        // With that setting on, each picture has the solid lines.
        expect("Increase Contrast shows in the panel",
               NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                   || Demo.panel(store, dark: true, highContrast: true)?.tiffRepresentation != normal)
    }

    private static func checkBadges(_ expect: Expect) {
        let labels = [("Team Seat 4", "4"), ("Seat 12", "12"), ("team2", "2"), ("Lab 99", "99"), ("Lab 100", "L"),
                      ("Lab 0", "L"), ("2nd seat", "N"), ("work", "W"), (" you@company.example ", "Y"),
                      ("42", "42"), ("2026", "2"), ("", "?")]
        for (name, label) in labels {
            expect("badge of \"\(name)\" is \(label)", PanelFacts.badgeLabel(name) == label)
        }

        /// Ids that start with the same byte all want the same color.
        func id(_ first: Int, _ number: Int) -> UUID {
            UUID(uuidString: String(format: "%02X000000-0000-4000-8000-%012d", first, number))!
        }
        func colors(_ ids: [UUID], _ saved: [PanelFacts.BadgeColor]) -> [UUID: Int] {
            Dictionary(PanelFacts.badgeColors(ids, saved: saved).map { ($0.id, $0.color) }) { a, _ in a }
        }
        let same = (1...8).map { id(3, $0) }
        expect("8 accounts that want one color get 8 colors", Set(colors(same, []).values).count == 8)
        expect("the first account has the color of its id", colors(same, [])[same[0]] == 3)
        for turn in 0..<200 {
            let ids = (0..<8).map { id((turn * 7 + $0 * $0 * 3) % 5, turn * 100 + $0) }
            guard Set(colors(ids, []).values).count == 8 else {
                expect("the first 8 accounts have different colors", false)
                break
            }
        }

        // Accounts are added one after the other. A move, a removal and a new account change no color.
        var saved: [PanelFacts.BadgeColor] = []
        var list: [UUID] = []
        for number in 1...6 {
            list.append(id(2, number))
            saved = PanelFacts.badgeColors(list, saved: saved)
        }
        let before = colors(list, saved)
        let turned = Array(list.reversed())
        expect("a move keeps the colors", colors(turned, saved) == before)
        let moved = PanelFacts.badgeColors(turned, saved: saved)
        expect("a move keeps the order in which the accounts got a color", moved.map(\.id) == list)
        let without = list.filter { $0 != list[1] }
        expect("a removal keeps the colors", colors(without, saved).allSatisfy { before[$0.key] == $0.value })
        let added = [id(2, 99)] + turned
        expect("a new account keeps the colors of the others", before.allSatisfy { colors(added, saved)[$0.key] == $0.value })
        expect("and gets one of its own", Set(colors(added, saved).values).count == 7)

        // Ten accounts: two colors are twice. A later account that moves to the top gives its color up.
        let ten = (1...10).map { id(1, $0) }
        saved = []
        for count in 1...10 { saved = PanelFacts.badgeColors(Array(ten.prefix(count)), saved: saved) }
        let old = colors(ten, saved)
        let lifted = [ten[8]] + ten.filter { $0 != ten[8] }
        let new = colors(lifted, saved)
        expect("first 8 after a move of the 9th: different colors",
               Set(lifted.prefix(8).compactMap { new[$0] }).count == 8)
        expect("an older account keeps its color then", new[ten[0]] == old[ten[0]])

        for entry in PanelFacts.badgeColors(same, saved: []) {
            expect("a saved color can be read again", BadgeColorStore.decode(BadgeColorStore.encode(entry)) == entry)
        }
        expect("a damaged saved color is left out", BadgeColorStore.decode("x 1") == nil)
        expect("a saved color out of range is given again",
               colors([same[0]], [.init(id: same[0], color: 30)])[same[0]] == 3)
        let suite = "clauds-panel-check-\(UUID().uuidString)"
        if let defaults = UserDefaults(suiteName: suite) {
            BadgeColorStore.write(saved, defaults)
            expect("the colors come back from the preferences", BadgeColorStore.read(defaults) == saved)
            defaults.removePersistentDomain(forName: suite)
        } else {
            expect("a preferences suite for the check", false)
        }
    }

    private static let now = Date(timeIntervalSince1970: 1_000_000_000)

    private static func limit(_ label: String, _ percent: Int, _ minutes: Double?) -> Usage.Limit {
        .init(label: label, fullName: label == "5h" ? "5-hour limit" : label, percent: percent,
              resetsAt: minutes.map { now.addingTimeInterval($0 * 60) })
    }

    private static func usage(_ limits: [Usage.Limit], live: Bool = true) -> Usage {
        Usage(limits: limits, sampledAt: now, isLive: live)
    }

    private static func checkStates(_ expect: Expect) {
        let levels: [(Int, Int, PanelFacts.Level)] = [
            (79, 95, .normal), (80, 95, .high), (94, 95, .high), (95, 95, .full),
            (80, 98, .high), (97, 98, .high), (98, 98, .full),
            (54, 70, .normal), (55, 70, .high), (69, 70, .high), (70, 70, .full), (72, 70, .full),
            (34, 50, .normal), (35, 50, .high), (50, 50, .full), (98, 99, .high), (99, 99, .full),
        ]
        for (percent, stop, level) in levels {
            expect("level of \(percent) with stop \(stop)", PanelFacts.level(percent, stop: stop) == level)
        }
        expect("the user's stop is for the 5-hour limit",
               PanelFacts.level(of: limit("5h", 72, 60), stop: 70, now: now) == .full
                   && PanelFacts.level(of: limit("Week", 72, 60), stop: 70, now: now) == .normal
                   && PanelFacts.level(of: limit("Week", 95, 60), stop: 99, now: now) == .full
                   && PanelFacts.level(of: limit("5h", 95, 60), stop: 99, now: now) == .high)

        func state(_ five: Int, _ week: Int, fiveIn: Double? = 65, weekIn: Double? = 4000,
                   stop: Int = AutoSwitch.fiveHourStop) -> PanelFacts.AccountState? {
            PanelFacts.state(of: usage([limit("5h", five, fiveIn), limit("Week", week, weekIn)]), stop: stop, now: now)
        }
        expect("stop 70: 72% is full", state(72, 10, fiveIn: nil, stop: 70) == .init(text: "Full", level: .full))
        expect("stop 70: 72% used says when it is back",
               state(72, 10, stop: 70) == .init(text: "Back in 1h 05m", level: .full))
        expect("stop 70: 56% is almost full", state(56, 10, stop: 70) == .init(text: "Back in 1h 05m", level: .high))
        expect("stop 70: 55% has room", state(55, 10, stop: 70) == .init(text: "Almost full", level: .high))
        expect("stop 70: a weekly 72% is ready", state(10, 72, stop: 70) == .init(text: "Ready", level: .normal))
        expect("Ready", state(79, 50) == .init(text: "Ready", level: .normal))
        expect("Ready has room for a switch at 80", state(50, 79) == .init(text: "Ready", level: .normal))
        expect("Almost full at 80", state(80, 10) == .init(text: "Almost full", level: .high))
        expect("Almost full at a weekly 93", state(0, 93) == .init(text: "Almost full", level: .high))
        expect("Back in, for the 5-hour limit", state(84, 10) == .init(text: "Back in 1h 05m", level: .high))
        expect("Back in minutes", state(96, 10, fiveIn: 45) == .init(text: "Back in 45m", level: .full))
        expect("a reset in seconds is 1 minute", state(96, 10, fiveIn: 0.5)?.text == "Back in 1m")
        expect("after the last limit that blocks",
               state(96, 97, fiveIn: 65, weekIn: 180)?.text == "Back in 3h 00m")
        let later = now.addingTimeInterval(4000 * 60)
        let day = later.formatted(.dateTime.weekday(.abbreviated))
        let week = state(0, 97)
        expect("Back on a day", week?.level == .full && week?.text.hasPrefix("Back ") == true
               && week?.text.hasPrefix("Back in") == false && week?.text.contains(day) == true)
        expect("a weekly 94 is high and blocks", state(0, 94, weekIn: 90) == .init(text: "Back in 1h 30m", level: .high))
        expect("Full without a reset time", state(96, 10, fiveIn: nil) == .init(text: "Full", level: .full))
        expect("Almost full without a reset time", state(85, 10, fiveIn: nil) == .init(text: "Almost full", level: .high))
        expect("a limit after its reset is empty", state(99, 10, fiveIn: -1) == .init(text: "Ready", level: .normal))
        expect("no numbers: no state",
               PanelFacts.state(of: nil, stop: 95, now: now) == nil
                   && PanelFacts.state(of: usage([]), stop: 95, now: now) == nil)

        func unread(_ five: Int, _ week: Int) -> Usage {
            var value = usage([limit("5h", five, 65), limit("Week", week, 4000)])
            value.isComplete = false
            return value
        }
        expect("a limit that could not be read: not Ready", PanelFacts.state(of: unread(5, 5), stop: 95, now: now) == nil)
        expect("but the ones that were read still count",
               PanelFacts.state(of: unread(5, 85), stop: 95, now: now)?.text == "Almost full"
               && PanelFacts.state(of: unread(96, 5), stop: 95, now: now)?.text == "Back in 1h 05m")

        expect("Resets in", PanelFacts.resetText(limit("5h", 1, 130), now: now) == "Resets in 2h 10m")
        let reset = PanelFacts.resetText(limit("Week", 1, 4000), now: now)
        expect("Resets on a day", reset?.hasPrefix("Resets ") == true && reset?.contains(day) == true
               && reset?.hasPrefix("Resets in") == false)
        expect("a passed reset", PanelFacts.resetText(limit("5h", 1, -1), now: now) == "Reset")
        expect("no reset time: no text", PanelFacts.resetText(limit("5h", 1, nil), now: now) == nil)

        // "First back" never stands next to a row that shows room.
        let seat = Account(id: UUID(), name: "Seat 2")
        let firstBack = AutoSwitch.Suggestion.firstBack(seat, now)
        let full = usage([limit("5h", 96, 60)]), oldWithRoom = usage([limit("5h", 5, nil)], live: false)
        func shown(_ suggestion: AutoSwitch.Suggestion?, _ others: [Usage?],
                   stop: Int = AutoSwitch.fiveHourStop) -> AutoSwitch.Suggestion? {
            PanelFacts.shown(suggestion, others: others, stop: stop, now: now)
        }
        expect("first back shows when no row has room", shown(firstBack, [full, nil, usage([])]) == firstBack)
        expect("first back is hidden when old numbers show room", shown(firstBack, [full, oldWithRoom]) == nil)
        expect("a limit that could not be read is no room", shown(firstBack, [full, unread(5, 5)]) == firstBack)
        expect("a ready account always shows", shown(.ready(seat), [full, oldWithRoom]) == .ready(seat))
        expect("no suggestion stays none", shown(nil, [full]) == nil)
        let at56 = usage([limit("5h", 56, 60)])
        expect("first back follows the stop: 56% is room at 95, not at 70",
               shown(firstBack, [at56]) == nil && shown(firstBack, [at56], stop: 70) == firstBack)

        // What is wrong with the numbers is never left out.
        let live = usage([limit("5h", 1, 60)])
        let file = Usage(limits: [limit("5h", 1, nil)], sampledAt: Date().addingTimeInterval(-1500), isLive: false)
        func note(_ value: Usage?, loading: Bool = false, failure: String? = nil, signIn: Bool = false)
            -> PanelFacts.UsageNote? {
            PanelFacts.note(usage: value, isLoading: loading, failure: failure, needsSignIn: signIn)
        }
        expect("live numbers: no note", note(live) == nil)
        expect("loading without numbers", note(nil, loading: true) == .loading)
        expect("loading with old numbers", note(file, loading: true) == .loadingOld(age: "25m ago"))
        expect("loading with live numbers: no note", note(live, loading: true) == nil)
        expect("a failed read", note(nil, failure: "No connection to claude.ai")
               == .failed(title: "No connection to claude.ai", detail: "The app tries again in 2 minutes."))
        expect("a failed read says how old the numbers are", note(file, failure: "x")
               == .failed(title: "x", detail: "Numbers from 25m ago. The app tries again in 2 minutes."))
        expect("sign in", note(nil, signIn: true) == .signIn(detail: "Open the … menu on this card."))
        expect("sign in with old numbers", note(file, signIn: true)
               == .signIn(detail: "Numbers from 25m ago. Open the … menu on this card."))
        expect("old numbers", note(file) == .fromFile(age: "25m ago"))
        expect("no numbers", note(nil) == .noNumbers)

        let spoken = PanelFacts.spoken(
            name: "Seat 1", email: "a@b.example", status: ["Ready"],
            usage: usage([limit("5h", 12, 130), limit("Week", 34, nil), limit("A wk", 5, nil), limit("B wk", 6, nil)]),
            now: now)
        expect("the spoken text has the name, the state and all limits",
               spoken == "Seat 1. a@b.example. Ready. 5-hour limit: 12% used, Resets in 2h 10m. "
                   + "Week: 34% used. A wk: 5% used. B wk: 6% used")
    }

    private static func checkLists(_ expect: Expect) {
        func columns(_ labels: [[String]]) -> [String] {
            PanelFacts.columns(labels.map { list in usage(list.map { limit($0, 1, nil) }) }).map(\.title)
        }
        expect("columns without a model limit", columns([["5h", "Week"]]) == ["5 h", "Week"])
        expect("a model limit of one account is a column", columns([["5h"], ["Week", "Fable wk"]]) == ["5 h", "Week", "Fable"])
        expect("at most 3 columns", columns([["5h", "Week", "Fable wk", "Opus wk"]]) == ["5 h", "Week", "Fable"])
        expect("the 5 hours come first", columns([["Fable wk"], ["Week", "5h"]]) == ["5 h", "Week", "Fable"])
        expect("no numbers: no columns", PanelFacts.columns([nil, usage([])]).isEmpty)
        expect("bar titles", PanelFacts.barTitle("Week") == "Week" && PanelFacts.barTitle("Fable wk") == "Fable, week")
    }

    private static func checkWeek(_ expect: Expect) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let noon = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 86400) + 43200)
        func after(_ days: Double) -> Date { noon.addingTimeInterval(days * 86400) }
        let accounts = (1...4).map { Account(id: UUID(), name: "\($0)") }
        func resets(_ limits: [[(String, Double?)]]) -> [PanelFacts.WeekReset] {
            var byID: [UUID: Usage] = [:]
            for (account, list) in zip(accounts, limits) {
                byID[account.id] = usage(list.map { label, days in
                    .init(label: label, fullName: label, percent: 1, resetsAt: days.map(after))
                })
            }
            return PanelFacts.weekResets(accounts, usage: byID, now: noon)
        }
        expect("the all-models limit gives the week",
               resets([[("5h", 0.1), ("A wk", 1), ("Week", 2)]]).map(\.date) == [after(2)])
        expect("without it another weekly limit",
               resets([[("5h", 0.1), ("A wk", nil), ("B wk", 3)]]).map(\.date) == [after(3)])
        expect("only resets in the next 7 days",
               resets([[("Week", 7)], [("Week", 7.01)], [("Week", -1)], [("Week", nil)]]).map(\.date) == [after(7)])
        expect("the 5-hour limit is no week", resets([[("5h", 1)]]).isEmpty)

        let week = resets([[("Week", 0.25)], [("Week", 6.4)]])
        expect("7 days", PanelFacts.weekDays(week, now: noon, calendar: calendar) == 7)
        expect("8 days when a reset is on today's weekday of the next week",
               PanelFacts.weekDays(resets([[("Week", 6.99)], [("Week", 7)]]), now: noon, calendar: calendar) == 8)
        expect("noon today is half of the first day",
               PanelFacts.weekPosition(noon, now: noon, days: 7, calendar: calendar) == 0.5 / 7)
        expect("6 hours after the next midnight",
               PanelFacts.weekPosition(after(0.75), now: noon, days: 7, calendar: calendar) == 1.25 / 7)

        let width = 328.0, size = 22.0, gap = 4.0
        let far = PanelFacts.weekMarks([0.1, 0.5, 0.9], width: width, size: size, gap: gap)
        expect("badges apart stay in one row", far.map(\.row) == [0, 0, 0])
        let near = PanelFacts.weekMarks([0.52, 0.5, 0.9], width: width, size: size, gap: gap)
        expect("close badges: the later one goes to the second row", near.map(\.row) == [1, 0, 0])
        let ends = PanelFacts.weekMarks([0, 1], width: width, size: size, gap: gap)
        expect("badges stay inside the line", ends.map(\.x) == [11, 317])
        var seed: UInt64 = 7
        func random() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 33) / Double(UInt64(1) << 31)
        }
        var covered = 0, outside = 0, order = 0
        for turn in 0..<2000 {
            let positions = (0..<(2 + turn % 9)).map { _ in turn % 3 == 0 ? random() * 0.1 : random() }
            let marks = PanelFacts.weekMarks(positions, width: width, size: size, gap: gap)
            if marks.count != positions.count { order += 1 }
            for (index, mark) in marks.enumerated() {
                if mark.x < size / 2 || mark.x > width - size / 2 { outside += 1 }
                if abs(mark.x - min(max(positions[index] * width, 11), 317)) > 0.001 { order += 1 }
                covered += marks[..<index].filter { $0.row == mark.row && abs($0.x - mark.x) < size }.count
            }
        }
        expect("no badge covers another", covered == 0)
        expect("no badge is outside", outside == 0)
        expect("each mark is at its own position", order == 0)
    }

    /// Every text of the panel on the darkest or brightest background that it can have, at least 4.5:1.
    /// Not covered: Liquid Glass, whose color the system makes, and the label in a badge.
    private static func checkContrast(_ expect: Expect) {
        var low: [String: Double] = [:]
        for dark in [false, true] {
            for theme in [PanelTheme(dark: dark), PanelTheme(dark: dark, solidLines: true),
                          PanelTheme(dark: dark, noTint: true)] {
                for tint in PanelTheme.tints {
                    measure(theme, tint: tint) { name, text, background in
                        let ratio = RGB.contrast(text.over(background), background)
                        let key = "\(dark ? "dark" : "light"): \(name)"
                        low[key] = min(low[key] ?? ratio, ratio)
                    }
                }
            }
        }
        expect("the contrast check measured", low.count > 50)
        for (name, ratio) in low.sorted(by: { $0.key < $1.key }) where ratio < 4.5 {
            expect(String(format: "contrast of %@ is %.2f", name, ratio), false)
        }
        expect("contrast formula", abs(RGB.contrast(.black, .white) - 21) < 0.001
               && RGB.contrast(.white, .white) == 1)
    }

    /// Calls `measure` with each text color and its background, for an account with this tint.
    private static func measure(_ theme: PanelTheme, tint: RGB, _ measure: (String, RGB, RGB) -> Void) {
        let wash = theme.wash(tint)
        let panel = wash.opacity(theme.glowOpacity).over(theme.background)
        let underCard = wash.opacity(theme.glowOpacity * (1 - PanelTheme.nearestCard / PanelTheme.glowRadius))
            .over(theme.background)
        let card = theme.card.over(underCard)
        let hero = wash.opacity(theme.cardTintOpacity).over(theme.card.over(panel))
        let well = theme.well.over(hero)
        for (place, background) in [("panel", panel), ("card", card), ("current card", hero), ("next", well)] {
            measure("text on \(place)", theme.text, background)
            measure("dim text on \(place)", theme.dim, background)
            guard place != "panel" else { continue }
            measure("almost full on \(place)", theme.levelText(.high), background)
            measure("full on \(place)", theme.levelText(.full), background)
        }
        // The notices: the colors of their boxes, as SwiftUI draws blue, orange and green.
        for (name, box) in [("blue", RGB(0, 0.48, 1)), ("orange", RGB(1, 0.58, 0)), ("green", RGB(0.16, 0.8, 0.25))] {
            for (place, below) in [("panel", panel), ("current card", hero), ("card", card)] {
                let background = box.opacity(0.13).over(below)
                measure("text in a \(name) notice on \(place)", theme.text, background)
                measure("dim text in a \(name) notice on \(place)", theme.dim, background)
            }
        }
        let track = theme.track.over(card)
        measure("unselected segment", theme.dim, track)
        measure("selected segment", theme.text, theme.pill.over(track))
        measure("Switch button", .white, theme.button(tint))
    }
}
