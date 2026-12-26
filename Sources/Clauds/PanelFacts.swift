import Foundation

/// What the panel says about an account, worked out from its name and numbers. No views and no state, so
/// that `PanelCheck` can test it.
enum PanelFacts {
    // MARK: Badge

    /// The number at the end of the name if it is 1 to 99, if not the first letter.
    static func badgeLabel(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = String(name.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        if let number = Int(digits), (1...99).contains(number) { return String(number) }
        return (name.first(where: \.isLetter) ?? name.first).map { String($0).uppercased() } ?? "?"
    }

    static let badgeColorCount = 8

    struct BadgeColor: Equatable {
        var id: UUID
        var color: Int
    }

    /// One color for each account. `saved` is what an earlier call gave, the account that got its color first
    /// at the front: that is the order in which the accounts were made. A color stays, and the first 8
    /// accounts of the list have different ones. A color that two of them have stays with the older account.
    static func badgeColors(_ ids: [UUID], saved: [BadgeColor]) -> [BadgeColor] {
        let listed = Set(ids)
        var seen: Set<UUID> = []
        var result: [(id: UUID, color: Int?)] = saved
            .filter { listed.contains($0.id) && seen.insert($0.id).inserted }
            .map { ($0.id, (0..<badgeColorCount).contains($0.color) ? $0.color : nil) }
        result += ids.filter { !seen.contains($0) }.map { ($0, nil) }

        let first = Set(ids.prefix(badgeColorCount))
        var used: Set<Int> = []
        for index in result.indices where first.contains(result[index].id) {
            guard let color = result[index].color else { continue }
            if !used.insert(color).inserted { result[index].color = nil }
        }
        return result.map { entry in
            if let color = entry.color { return BadgeColor(id: entry.id, color: color) }
            // From the account id, so that it does not depend on the name or the place in the list.
            var color = Int(entry.id.uuid.0) % badgeColorCount
            if first.contains(entry.id) {
                let free = (0..<badgeColorCount).map { (color + $0) % badgeColorCount }.first { !used.contains($0) }
                color = free ?? color
                used.insert(color)
            }
            return BadgeColor(id: entry.id, color: color)
        }
    }

    // MARK: Levels

    enum Level: Int, Comparable {
        case normal, high, full
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    /// `stop`: the percent from which a limit is full. High starts at 80, or 15 points below `stop` if that
    /// is less.
    static func level(_ percent: Int, stop: Int) -> Level {
        percent >= stop ? .full : percent >= AutoSwitch.fiveHourEntry(stop: stop) ? .high : .normal
    }

    /// The level of a limit. The user's `stop` is for the 5-hour limit only: a weekly limit keeps the default.
    static func level(of limit: Usage.Limit, stop: Int, now: Date) -> Level {
        level(limit.currentPercent(at: now),
              stop: AutoSwitch.isFiveHour(limit) ? stop : AutoSwitch.fiveHourStop)
    }

    static func levelWord(_ level: Level) -> String? {
        switch level {
        case .normal: return nil
        case .high: return "Almost full"
        case .full: return "Full"
        }
    }

    // MARK: Account state

    struct AccountState: Equatable {
        var text: String
        var level: Level
    }

    /// The line under the name of another account. An account that no switch would go to now says when it is
    /// back, if that is known. Nil: there are no numbers, or a limit that could not be read can be full.
    static func state(of usage: Usage?, stop: Int, now: Date) -> AccountState? {
        guard let usage, !usage.limits.isEmpty else { return nil }
        let limits = usage.limits
        func worst(_ limits: [Usage.Limit]) -> Level {
            limits.map { level(of: $0, stop: stop, now: now) }.max() ?? .normal
        }
        let blocking = AutoSwitch.overEntry(limits, stop: stop, now: now)
        guard !blocking.isEmpty else {
            let all = worst(limits)
            guard let text = levelWord(all) ?? (usage.isComplete ? "Ready" : nil) else { return nil }
            return AccountState(text: text, level: all)
        }
        let held = worst(blocking)
        if let back = AutoSwitch.freeAt(blocking) { return AccountState(text: backText(back, now: now), level: held) }
        return AccountState(text: held == .full ? "Full" : "Almost full", level: held)
    }

    /// The suggestion to show. "First back" says that no other account has room. Its choice leaves out
    /// accounts with old numbers, but their rows can say "Ready", so then the panel shows no suggestion.
    static func shown(_ suggestion: AutoSwitch.Suggestion?, others: [Usage?], stop: Int,
                      now: Date) -> AutoSwitch.Suggestion? {
        guard case .firstBack = suggestion else { return suggestion }
        let hasRoom = others.contains { usage in
            guard let usage, usage.isComplete, !usage.limits.isEmpty else { return false }
            return AutoSwitch.overEntry(usage.limits, stop: stop, now: now).isEmpty
        }
        return hasRoom ? nil : suggestion
    }

    // MARK: Times

    /// "45m" or "2h 05m". Nil: a day or more.
    private static func duration(until date: Date, now: Date) -> String? {
        let minutes = max(1, Int(date.timeIntervalSince(now) / 60))
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 24 * 60 { return "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m" }
        return nil
    }

    static func dayTime(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    static func backText(_ date: Date, now: Date) -> String {
        duration(until: date, now: now).map { "Back in \($0)" } ?? "Back \(dayTime(date))"
    }

    /// Nil: the reset time is not known.
    static func resetText(_ limit: Usage.Limit, now: Date) -> String? {
        guard let date = limit.resetsAt else { return nil }
        if date <= now { return "Reset" }
        return duration(until: date, now: now).map { "Resets in \($0)" } ?? "Resets \(dayTime(date))"
    }

    // MARK: Columns and bars

    static let maxColumns = 3

    struct Column: Equatable {
        /// The label of the limit.
        var label: String
        var title: String
    }

    /// The columns of the list: 5 hours, week, and each model limit that one of these accounts has.
    static func columns(_ usages: [Usage?]) -> [Column] {
        let labels = usages.flatMap { $0?.limits.map(\.label) ?? [] }
        guard !labels.isEmpty else { return [] }
        var all = ["5h", "Week"]
        for label in labels where !all.contains(label) { all.append(label) }
        return all.prefix(maxColumns).map { label in
            Column(label: label, title: label == "5h" ? "5 h" : modelName(label) ?? label)
        }
    }

    /// The model of a label such as "Fable wk". Nil: not a model limit.
    private static func modelName(_ label: String) -> String? {
        label.hasSuffix(" wk") ? String(label.dropLast(3)) : nil
    }

    static func barTitle(_ label: String) -> String {
        modelName(label).map { "\($0), week" } ?? label
    }

    // MARK: Spoken text

    /// One VoiceOver text for an account: its name, its state, and all its limits.
    static func spoken(name: String, email: String?, status: [String], usage: Usage?, now: Date) -> String {
        let limits = (usage?.limits ?? []).map { limit in
            ["\(limit.fullName): \(limit.currentPercent(at: now))% used", resetText(limit, now: now)]
                .compactMap { $0 }.joined(separator: ", ")
        }
        return ([name, email].compactMap { $0 } + status + limits).joined(separator: ". ")
    }

    // MARK: Week line

    struct WeekReset: Equatable {
        var id: UUID
        var date: Date
    }

    /// The next weekly reset of each account that has a known one in the next 7 days: the limit for all
    /// models, and if there is none, the first other weekly limit with a time.
    static func weekResets(_ accounts: [Account], usage: [UUID: Usage], now: Date) -> [WeekReset] {
        accounts.compactMap { account in
            let weekly = (usage[account.id]?.limits ?? []).filter { !AutoSwitch.isFiveHour($0) }
            let limit = weekly.first { $0.label == "Week" } ?? weekly.first { $0.resetsAt != nil }
            guard let date = limit?.resetsAt, date > now, date <= now.addingTimeInterval(7 * 86400) else { return nil }
            return WeekReset(id: account.id, date: date)
        }
    }

    /// Calendar days from today to the day of `date`.
    private static func dayIndex(_ date: Date, now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// Today and the 6 days after it, and one more when a reset is on this weekday of the next week.
    static func weekDays(_ resets: [WeekReset], now: Date, calendar: Calendar = .current) -> Int {
        max(7, 1 + (resets.map { dayIndex($0.date, now: now, calendar: calendar) }.max() ?? 0))
    }

    /// Where a reset is on a line of `days` days that starts at the start of today: 0 to 1.
    static func weekPosition(_ date: Date, now: Date, days: Int, calendar: Calendar = .current) -> Double {
        let inDay = date.timeIntervalSince(calendar.startOfDay(for: date)) / 86400
        return (Double(dayIndex(date, now: now, calendar: calendar)) + inDay) / Double(days)
    }

    struct Mark: Equatable {
        /// The middle of the badge.
        var x: Double
        var row: Int
    }

    /// One mark for each position, in the same order. A badge stays inside the line, and one that would cover
    /// a badge of a row goes to the next row.
    static func weekMarks(_ positions: [Double], width: Double, size: Double, gap: Double) -> [Mark] {
        let places = positions.map { min(max($0 * width, size / 2), width - size / 2) }
        var marks = places.map { Mark(x: $0, row: 0) }
        /// The last place in each row.
        var rows: [Double] = []
        for index in places.indices.sorted(by: { (places[$0], $0) < (places[$1], $1) }) {
            let x = places[index]
            if let row = rows.firstIndex(where: { x - $0 >= size + gap }) {
                rows[row] = x
                marks[index].row = row
            } else {
                marks[index].row = rows.count
                rows.append(x)
            }
        }
        return marks
    }
}

// MARK: - What is wrong with the numbers

extension PanelFacts {
    /// The line that says why an account has no numbers, or old ones.
    enum UsageNote: Equatable {
        case loading
        case loadingOld(age: String)
        case failed(title: String, detail: String)
        case signIn(detail: String)
        case fromFile(age: String)
        case noNumbers

        /// The words of the note.
        var texts: [String] {
            switch self {
            case .loading: return ["Loading usage…"]
            case .loadingOld(let age): return ["Old numbers (\(age)). Loading new numbers…"]
            case .failed(let title, let detail): return [title, detail]
            case .signIn(let detail): return ["Sign in for live usage", detail]
            case .fromFile(let age): return ["From the Claude app's file, \(age)"]
            case .noNumbers: return ["No usage numbers yet"]
            }
        }
    }

    static func note(usage: Usage?, isLoading: Bool, failure: String?, needsSignIn: Bool) -> UsageNote? {
        let hasNumbers = !(usage?.limits.isEmpty ?? true)
        let old = usage.map { "Numbers from \($0.age)." } ?? ""
        if isLoading {
            guard hasNumbers else { return .loading }
            return usage?.isLive == false ? .loadingOld(age: usage?.age ?? "") : nil
        }
        if let failure {
            return .failed(title: failure, detail: hasNumbers ? "\(old) The app tries again in 2 minutes."
                                                              : "The app tries again in 2 minutes.")
        }
        if needsSignIn {
            return .signIn(detail: hasNumbers ? "\(old) Open the … menu on this card." : "Open the … menu on this card.")
        }
        if hasNumbers, usage?.isLive == false { return .fromFile(age: usage?.age ?? "") }
        return hasNumbers ? nil : .noNumbers
    }
}

// MARK: - Saved colors

/// The badge colors are kept in the preferences, so that they stay when accounts move.
enum BadgeColorStore {
    static let key = "badgeColors"

    static func read(_ defaults: UserDefaults = .standard) -> [PanelFacts.BadgeColor] {
        (defaults.stringArray(forKey: key) ?? []).compactMap(decode)
    }

    static func write(_ colors: [PanelFacts.BadgeColor], _ defaults: UserDefaults = .standard) {
        defaults.set(colors.map(encode), forKey: key)
    }

    static func encode(_ entry: PanelFacts.BadgeColor) -> String { "\(entry.id.uuidString) \(entry.color)" }

    static func decode(_ text: String) -> PanelFacts.BadgeColor? {
        let parts = text.split(separator: " ")
        guard parts.count == 2, let id = UUID(uuidString: String(parts[0])), let color = Int(parts[1]) else { return nil }
        return PanelFacts.BadgeColor(id: id, color: color)
    }
}
