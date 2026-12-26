import Foundation

/// Auto-switch: when a limit of the current account is reached, stay, switch, or wait.
/// The contract is docs/SAFE-SWITCH.md, "Clauds: which account is next".
/// Only for the restart mode. In Side by Side all accounts are open, so there is nothing to switch.
enum AutoSwitch {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        /// Never switch by itself.
        case off
        /// Show a question first. You say yes or no.
        case ask
        /// Switch without a question. Claude restarts by itself.
        case auto

        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: return "Off"
            case .ask: return "Ask"
            case .auto: return "Always"
            }
        }
    }

    /// The 5-hour limit of the current account is reached at this percent, unless the user chose another one.
    /// The plugin pauses at the same percent. Each decision gets the number as `stop`.
    static let fiveHourStop = 95
    /// What the user can choose or write by hand. Any other value counts as not set.
    static let stopRange = 50...99
    /// The choices of the menu.
    static let stopChoices = [70, 75, 80, 85, 90, 95, 98]
    /// The same for a weekly limit. Higher, because one point of a week is much more work.
    /// It is also the part of a week that Clauds plans to use.
    static let weeklyStop = 98
    /// Another account is a target only at this percent of its 5-hour limit or less, so that it has
    /// room for real work. This prevents a switch back and forth, also with a low `stop`.
    static func fiveHourEntry(stop: Int) -> Int { min(80, stop - 15) }
    /// The same for every weekly limit of a target.
    static let weeklyEntry = 93
    /// When the reset is this near, a wait costs less than a restart of Claude.
    static let shortWait: TimeInterval = 10 * 60
    /// Numbers that are this old are not used for a decision.
    static let maxAge: TimeInterval = 15 * 60
    /// The shortest time to a weekly reset in a score, so that a near reset cannot make it endless.
    static let minHours = 1.0
    /// The time to the weekly reset when it is not known: a whole week of 168 hours.
    static let unknownHours = 168.0
    /// Scores within 10% of the best one count as equal.
    static let tieShare = 0.10
    /// Time between two questions or two automatic switches.
    static let pause: TimeInterval = 20 * 60

    struct Proposal: Equatable {
        var target: Account
        /// The limit of the current account that is reached.
        var limit: Usage.Limit
        /// The fullest limit of the target account, in percent.
        var targetPercent: Int
    }

    enum Decision: Equatable {
        /// No limit is reached, or the numbers of the current account are not known.
        case stay
        case switchTo(Proposal)
        /// Do not switch. At this time an account can work again.
        case wait(until: Date, limit: Usage.Limit)
        /// No account can work, and no time is known when one can.
        case noRoom(limit: Usage.Limit)
    }

    /// The account that the panel names as the next one.
    enum Suggestion: Equatable {
        /// It has room now.
        case ready(Account)
        /// No other account has room. This one has room again first, at this time.
        case firstBack(Account, Date)
    }

    /// Another account with known numbers.
    private typealias Other = (account: Account, limits: [Usage.Limit])

    /// The labels come from `LiveUsage.parse`. Every limit that is not the 5-hour one is weekly.
    static func isFiveHour(_ limit: Usage.Limit) -> Bool { limit.label == "5h" }

    /// The limits of an account, from live and new numbers only. Nil: not known.
    private static func known(_ value: Usage?, now: Date) -> [Usage.Limit]? {
        // `abs`: after the clock is set back, old numbers have a time in the future.
        guard let value, value.isLive, value.isComplete,
              abs(now.timeIntervalSince(value.sampledAt)) < maxAge,
              !value.limits.isEmpty else { return nil }
        return value.limits
    }

    private static func reached(_ limits: [Usage.Limit], stop: Int, now: Date) -> [Usage.Limit] {
        limits.filter { $0.currentPercent(at: now) >= (isFiveHour($0) ? stop : weeklyStop) }
    }

    /// Whether a limit of the current account is reached. Nil: not known. `decide` gives `stay` for
    /// both "not reached" and "not known".
    static func isReached(activeID: UUID?, usage: [UUID: Usage], stop: Int, now: Date) -> Bool? {
        guard let activeID, let mine = known(usage[activeID], now: now) else { return nil }
        return !reached(mine, stop: stop, now: now).isEmpty
    }

    /// The limits that keep an account from being a target.
    static func overEntry(_ limits: [Usage.Limit], stop: Int, now: Date) -> [Usage.Limit] {
        limits.filter { $0.currentPercent(at: now) > (isFiveHour($0) ? fiveHourEntry(stop: stop) : weeklyEntry) }
    }

    /// When all these limits are reset. Nil when there is no limit or one reset time is not known.
    static func freeAt(_ blocking: [Usage.Limit]) -> Date? {
        let resets = blocking.compactMap(\.resetsAt)
        return resets.count == blocking.count ? resets.max() : nil
    }

    /// The other accounts whose numbers are known, in the order of the panel.
    private static func others(accounts: [Account], activeID: UUID, usage: [UUID: Usage], now: Date,
                               withoutData: Set<UUID>) -> [Other] {
        accounts
            .filter { $0.id != activeID && !withoutData.contains($0.id) }
            .compactMap { account in known(usage[account.id], now: now).map { (account: account, limits: $0) } }
    }

    /// Rules 3 to 5: the account to switch to, and its fullest limit. Nil: no other account has room.
    private static func pick(_ others: [Other], stop: Int, now: Date) -> (account: Account, fullest: Int)? {
        let candidates = others
            .filter { overEntry($0.limits, stop: stop, now: now).isEmpty }
            .map { (account: $0.account,
                    score: score($0.limits, now: now),
                    fiveHour: $0.limits.first(where: isFiveHour)?.currentPercent(at: now) ?? 0,
                    fullest: $0.limits.map { $0.currentPercent(at: now) }.max() ?? 0) }
        // `min` gives the first of equal values, so the order in the panel decides last.
        guard let best = candidates.map(\.score).max(),
              let pick = candidates.filter({ $0.score >= best * (1 - tieShare) }).min(by: { $0.fiveHour < $1.fiveHour })
        else { return nil }
        return (pick.account, pick.fullest)
    }

    /// The next account for the panel, also while no limit is reached. It does not need the numbers of the
    /// current account. Nil: there is nothing to name, or nothing is known.
    static func suggestion(accounts: [Account], activeID: UUID?, usage: [UUID: Usage], stop: Int, now: Date,
                           withoutData: Set<UUID> = [], sideBySide: Bool = false) -> Suggestion? {
        guard !sideBySide, let activeID, accounts.contains(where: { $0.id == activeID }) else { return nil }
        let others = others(accounts: accounts, activeID: activeID, usage: usage, now: now, withoutData: withoutData)
        if let pick = pick(others, stop: stop, now: now) { return .ready(pick.account) }
        let back = others.compactMap { other in
            freeAt(overEntry(other.limits, stop: stop, now: now)).map { (account: other.account, date: $0) }
        }
        // `min` gives the first of equal times: the order in the panel.
        return back.min { $0.date < $1.date }.map { .firstBack($0.account, $0.date) }
    }

    /// The decision for now. Uses only live and new numbers.
    /// `withoutData`: accounts that Claude never opened. They are as if they were not there.
    static func decide(accounts: [Account], activeID: UUID?, usage: [UUID: Usage], stop: Int, now: Date,
                       withoutData: Set<UUID> = []) -> Decision {
        func percent(_ limit: Usage.Limit) -> Int { limit.currentPercent(at: now) }

        guard let activeID, accounts.contains(where: { $0.id == activeID }),
              let mine = known(usage[activeID], now: now) else { return .stay }
        let reached = reached(mine, stop: stop, now: now)
        guard let limit = reached.max(by: { percent($0) < percent($1) }) else { return .stay }
        let mineFreeAt = freeAt(reached)
        if let mineFreeAt, mineFreeAt.timeIntervalSince(now) <= shortWait {
            return .wait(until: mineFreeAt, limit: limit)
        }

        let others = others(accounts: accounts, activeID: activeID, usage: usage, now: now, withoutData: withoutData)
        if let pick = pick(others, stop: stop, now: now) {
            return .switchTo(Proposal(target: pick.account, limit: limit, targetPercent: pick.fullest))
        }

        let times = [mineFreeAt] + others.map { freeAt(overEntry($0.limits, stop: stop, now: now)) }
        guard let first = times.compactMap({ $0 }).min() else { return .noRoom(limit: limit) }
        return .wait(until: first, limit: limit)
    }

    /// How soon the weekly allowance of an account would be lost: percent left for each hour until
    /// the reset. The highest score goes first.
    private static func score(_ limits: [Usage.Limit], now: Date) -> Double {
        let weekly = limits.filter { !isFiveHour($0) }
        let allModels = weekly.first { $0.label == "Week" }
        guard let week = allModels ?? weekly.max(by: { $0.currentPercent(at: now) < $1.currentPercent(at: now) })
        else { return Double(weeklyStop) / unknownHours }
        // A reset time in the past says nothing about the next one.
        var hours = unknownHours
        if let resetsAt = week.resetsAt, resetsAt > now {
            hours = max(minHours, resetsAt.timeIntervalSince(now) / 3600)
        }
        return Double(weeklyStop - week.currentPercent(at: now)) / hours
    }

    /// Check hook: Clauds --auto-switch-check. Runs the decision on fixed numbers. Prints "ok" or the failures.
    static func selfCheck() -> [String] {
        let all = ["A", "B", "C", "D", "E"].map { Account(id: UUID(), name: $0) }
        let a = all[0], b = all[1], c = all[2]
        // A fixed time in the past: a use of the system clock in the decision makes checks fail.
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        func after(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }
        func minutes(_ value: Double) -> Double { value / 60 }
        func limit(_ label: String, _ percent: Int, _ hours: Double?) -> Usage.Limit {
            .init(label: label, fullName: label, percent: percent, resetsAt: hours.map(after))
        }
        func usage(_ limits: [Usage.Limit], live: Bool = true, age: TimeInterval = 60) -> Usage {
            Usage(limits: limits, sampledAt: now.addingTimeInterval(-age), isLive: live)
        }
        func use(_ five: Int, _ week: Int, fiveIn: Double? = 3, weekIn: Double? = 72, model: Int? = nil,
                 modelIn: Double? = 72, live: Bool = true, age: TimeInterval = 60) -> Usage {
            var limits = [limit("5h", five, fiveIn), limit("Week", week, weekIn)]
            if let model { limits.append(limit("Fable wk", model, modelIn)) }
            return usage(limits, live: live, age: age)
        }
        /// The values are for A (the current account), B, C, D, E.
        func run(_ values: [Usage?], accounts: [Account]? = nil, withoutData: [Account] = [],
                 stop: Int = fiveHourStop) -> Decision {
            var byID: [UUID: Usage] = [:]
            for (account, value) in zip(all, values) { byID[account.id] = value }
            return decide(accounts: accounts ?? all, activeID: a.id, usage: byID, stop: stop, now: now,
                          withoutData: Set(withoutData.map(\.id)))
        }
        func goes(_ decision: Decision, _ account: Account) -> Bool {
            if case .switchTo(let proposal) = decision { return proposal.target == account }
            return false
        }
        func waits(_ decision: Decision, _ hours: Double) -> Bool {
            if case .wait(let until, _) = decision { return until == after(hours) }
            return false
        }
        func noRoom(_ decision: Decision) -> Bool {
            if case .noRoom = decision { return true }
            return false
        }
        var failures: [String] = []
        func expect(_ name: String, _ ok: Bool) { if !ok { failures.append(name) } }

        let full = use(96, 10), empty = use(0, 0)

        // Rule 1: stay while no limit of the current account is reached.
        expect("5-hour 94: stay", run([use(94, 10), empty]) == .stay)
        expect("5-hour 95: switch", goes(run([use(95, 10), empty]), b))
        expect("weekly 97: stay", run([use(10, 97), empty]) == .stay)
        expect("weekly 98: switch", goes(run([use(10, 98), empty]), b))
        expect("model weekly 97: stay", run([use(10, 10, model: 97), empty]) == .stay)
        expect("model weekly 98: switch", goes(run([use(10, 10, model: 98), empty]), b))
        if case .switchTo(let plan) = run([use(96, 99), use(40, 30)]) {
            expect("the fullest reached limit is named", plan.limit.label == "Week")
            expect("the fullest limit of the target is given", plan.targetPercent == 40)
        } else {
            expect("two limits reached: switch", false)
        }
        if case .switchTo(let plan) = run([full, use(40, 60)]) {
            expect("the fullest limit of the target can be a weekly one", plan.targetPercent == 60)
        } else {
            expect("target with a fuller weekly limit: switch", false)
        }
        if case .switchTo(let plan) = run([use(95, 97), empty]) {
            expect("a limit that is not reached is not named", plan.limit.label == "5h")
        } else {
            expect("5-hour 95 with weekly 97: switch", false)
        }

        // Rule 2: wait when every reached limit resets within 10 minutes.
        expect("reset in 10 minutes: wait", waits(run([use(95, 10, fiveIn: minutes(10)), empty]), minutes(10)))
        expect("reset in more than 10 minutes: switch",
               goes(run([use(95, 10, fiveIn: minutes(10) + 1.0 / 3600), empty]), b))
        expect("two reached limits soon: wait for the later one",
               waits(run([use(95, 98, fiveIn: minutes(5), weekIn: minutes(8)), empty]), minutes(8)))
        expect("one reached limit late: switch", goes(run([use(95, 98, fiveIn: minutes(5)), empty]), b))
        expect("reached limit without a reset time: switch", goes(run([use(95, 10, fiveIn: nil), empty]), b))
        expect("one reached limit without a reset time: switch",
               goes(run([use(95, 98, fiveIn: minutes(5), weekIn: nil), empty]), b))

        // Rule 3: candidates have room in every limit.
        expect("target 5-hour 80: switch", goes(run([full, use(80, 0)]), b))
        expect("target 5-hour 81: wait", waits(run([full, use(81, 0, fiveIn: 1)]), 1))
        expect("target weekly 93: switch", goes(run([full, use(0, 93)]), b))
        expect("target weekly 94: wait", waits(run([full, use(0, 94, weekIn: 1)]), 1))
        expect("target model weekly 93: switch", goes(run([full, use(0, 0, model: 93)]), b))
        expect("target model weekly 94: wait", waits(run([full, use(0, 0, model: 94, modelIn: 1)]), 1))
        expect("target without a 5-hour limit: switch", goes(run([full, usage([limit("Week", 10, 72)])]), b))

        // Rule 4: the weekly allowance that would be lost soonest.
        let real = run([use(95, 50, weekIn: 5.7 * 24),
                        use(0, 16, fiveIn: nil, weekIn: 3.7 * 24),
                        use(0, 0, fiveIn: nil, weekIn: 6.0 * 24),
                        use(0, 0, fiveIn: nil, weekIn: 6.1 * 24),
                        use(0, 0, fiveIn: nil, weekIn: 6.8 * 24)],
                       accounts: [a, c, all[3], b, all[4]])
        expect("the sooner reset wins over the emptier account", goes(real, b))
        expect("less than 1 hour counts as 1 hour",
               goes(run([full, use(0, 0, weekIn: 1), use(10, 0, weekIn: 0.1)]), b))
        expect("more than 1 hour counts as it is",
               goes(run([full, use(0, 0, weekIn: 1.2), use(0, 0, weekIn: 1)]), c))
        let soon = use(10, 0, weekIn: 0.5)
        expect("the floor is 1 hour, not less", goes(run([full, soon, use(0, 0, weekIn: 1.105)]), c))
        expect("the floor is 1 hour, not more", goes(run([full, soon, use(0, 0, weekIn: 1.12)]), b))
        // Four ways to have no reset time. 152 hours is within 10% of 168 hours, 151 is not.
        let noReset = [("no reset time", use(0, 0, weekIn: nil)),
                       ("reset time passed", use(0, 99, weekIn: -1)),
                       ("reset time is now", use(0, 99, weekIn: 0)),
                       ("no weekly limit", usage([limit("5h", 0, 3)]))]
        for (name, value) in noReset {
            expect("\(name): 168 hours, not fewer", goes(run([full, value, use(0, 0, weekIn: 152)]), b))
            expect("\(name): 168 hours, not more", goes(run([full, value, use(0, 0, weekIn: 151)]), c))
        }
        expect("the score uses 98, not less",
               goes(run([full, use(0, 93, weekIn: 5.4), use(0, 0, weekIn: 98)]), b))
        expect("the score uses 98, not more",
               goes(run([full, use(0, 93, weekIn: 5.7), use(0, 0, weekIn: 98)]), c))
        expect("the score uses the all-models limit",
               goes(run([full, use(0, 0, weekIn: 10, model: 90, modelIn: 100), use(0, 0, weekIn: 20)]), b))
        let models = usage([limit("5h", 0, 3), limit("Fable wk", 10, 10), limit("Opus wk", 90, 100)])
        expect("without an all-models limit the score uses the fullest weekly limit",
               goes(run([full, models, use(0, 0, weekIn: 168)]), c))

        let expired = usage([limit("5h", 0, 3), limit("Fable wk", 10, 10), limit("Opus wk", 99, -1)])
        expect("a limit after its reset is not the fullest one",
               goes(run([full, expired, use(0, 0, weekIn: 20)]), b))

        // Rule 5: scores within 10% of the best are equal.
        expect("10% below the best: more 5-hour room wins",
               goes(run([full, use(50, 18, weekIn: 10), use(10, 26, weekIn: 10)]), c))
        expect("more than 10% below the best: the best wins",
               goes(run([full, use(50, 0, weekIn: 10), use(10, 10, weekIn: 10)]), b))
        expect("no 5-hour limit is a full 5-hour room",
               goes(run([full, use(10, 0), usage([limit("Week", 0, 72)])]), c))
        expect("equal scores: more 5-hour room wins", goes(run([full, use(10, 0), use(0, 0)]), c))
        expect("all equal: the order in the panel", goes(run([full, empty, empty]), b))
        expect("all equal: the order in the panel, turned", goes(run([full, empty, empty], accounts: [a, c, b]), c))
        expect("equal means near the best, not near another one",
               goes(run([full, use(50, 0, weekIn: 10), use(30, 9, weekIn: 10), use(0, 17, weekIn: 10)]), c))

        // Rule 6: no candidate, so wait for the first account that can work again.
        expect("another account is free first", waits(run([full, use(81, 0, fiveIn: 2)]), 2))
        expect("the current account is free first", waits(run([full, use(81, 0, fiveIn: 4)]), 3))
        let late = use(10, 98, weekIn: 100)
        expect("an account is free after its last blocking limit",
               waits(run([late, use(81, 94, fiveIn: 1, weekIn: 50)]), 50))
        expect("a limit that does not block does not count",
               waits(run([late, use(81, 93, fiveIn: 1, weekIn: 50)]), 1))
        expect("the current account waits only for reached limits",
               waits(run([use(95, 95, fiveIn: 1, weekIn: 100), use(0, 99, weekIn: 50)]), 1))
        expect("no reset time: the account is left out", waits(run([full, use(81, 0, fiveIn: nil)]), 3))
        expect("one blocking limit without a reset time: left out",
               waits(run([full, use(81, 94, fiveIn: 1, weekIn: nil)]), 3))
        expect("current without a reset time: wait for another",
               waits(run([use(96, 10, fiveIn: nil), use(81, 0, fiveIn: 5)]), 5))
        let stuck = run([use(96, 10, fiveIn: nil), use(81, 0, fiveIn: nil)])
        if case .noRoom(let reachedLimit) = stuck {
            expect("no room names the reached limit", reachedLimit.label == "5h")
        } else {
            expect("no reset time anywhere: no room", false)
        }
        if case .wait(_, let reachedLimit) = run([use(10, 98), use(81, 0, fiveIn: 1)]) {
            expect("wait names the reached limit", reachedLimit.label == "Week")
        } else {
            expect("no candidate: wait", false)
        }
        expect("one account only: wait for its reset", waits(run([full], accounts: [a]), 3))

        // A limit after its reset time is empty.
        expect("current limit after its reset: stay", run([use(99, 10, fiveIn: minutes(-1)), empty]) == .stay)
        expect("current limit at its reset: stay", run([use(99, 10, fiveIn: 0), empty]) == .stay)
        if case .switchTo(let plan) = run([full, use(99, 0, fiveIn: -1)]) {
            expect("target limit after its reset counts as empty", plan.targetPercent == 0)
        } else {
            expect("target limit after its reset: switch", false)
        }

        // Only live numbers that are less than 15 minutes old.
        expect("current numbers not live: stay", run([use(96, 10, live: false), empty]) == .stay)
        expect("current numbers almost 15 minutes old: switch", goes(run([use(96, 10, age: 899), empty]), b))
        expect("current numbers 15 minutes old: stay", run([use(96, 10, age: 900), empty]) == .stay)
        expect("target numbers almost 15 minutes old: switch", goes(run([full, use(0, 0, age: 899)]), b))
        expect("target numbers 15 minutes old: wait", waits(run([full, use(0, 0, age: 900)]), 3))
        expect("target numbers not live: wait", waits(run([full, use(0, 0, live: false)]), 3))
        expect("old numbers give no reset time", waits(run([full, use(81, 0, fiveIn: 1, age: 3600)]), 3))
        expect("numbers that are not live give no reset time",
               waits(run([full, use(81, 0, fiveIn: 1, live: false)]), 3))
        expect("target without limits: wait", waits(run([full, usage([])]), 3))
        expect("no numbers for the target: wait", waits(run([full, nil]), 3))
        expect("no numbers for any account: no room", noRoom(run([use(96, 10, fiveIn: nil)])))

        expect("target numbers from the future: wait", waits(run([full, use(0, 0, age: -900)]), 3))
        expect("target numbers from almost now: switch", goes(run([full, use(0, 0, age: -899)]), b))

        // An account with a limit that could not be read is not known.
        var unread = empty
        unread.isComplete = false
        expect("target with an unread limit: wait", waits(run([full, unread]), 3))
        unread = full
        unread.isComplete = false
        expect("current with an unread limit: stay", run([unread, empty]) == .stay)

        // The answer of claude.ai: every limit reaches the decision.
        func entry(_ kind: String, _ percent: Int?, _ model: String? = nil) -> [String: Any] {
            var entry: [String: Any] = ["kind": kind, "percent": percent.map { $0 as Any } ?? NSNull()]
            if let model { entry["scope"] = ["model": ["display_name": model]] }
            return entry
        }
        func parsed(_ entries: [[String: Any]]) -> Usage? { LiveUsage.parse(["limits": entries]) }
        let base = [entry("session", 1), entry("weekly_all", 2)]
        let four = parsed(base + [entry("weekly_scoped", 3, "Fable"), entry("weekly_scoped", 100, "Opus")])
        expect("a fourth limit is kept", four?.limits.map(\.percent) == [1, 2, 3, 100] && four?.isComplete == true)
        expect("two limits with one name: the fuller one",
               parsed(base + [entry("weekly_scoped", 3, "Fable"), entry("weekly_scoped", 9, "Fable"),
                              entry("weekly_scoped", 4, "Fable")])?.limits.map(\.percent) == [1, 2, 9])
        expect("a limit without a percent: not complete",
               parsed([entry("session", 1), entry("weekly_all", nil)])?.isComplete == false)
        expect("a model limit without a name: not complete",
               parsed(base + [entry("weekly_scoped", 100)])?.isComplete == false)
        for value in [nil, 93] {
            expect("an unknown kind with room does not count",
                   parsed(base + [entry("new_kind", value)]).map { $0.isComplete && $0.limits.count == 2 } == true)
        }
        expect("an unknown kind that is full: not complete",
               parsed(base + [entry("new_kind", 94)])?.isComplete == false)
        expect("an entry without a kind that is full: not complete",
               parsed(base + [["percent": 100]])?.isComplete == false)
        for broken in [base + [NSNull()], "none", [NSNull()]] as [Any] {
            let usage = LiveUsage.parse(["limits": broken, "five_hour": ["utilization": 5]])
            expect("a damaged list: not complete", usage?.isComplete == false && usage?.limits.isEmpty == false)
        }
        for missing in [NSNull(), [Any]()] as [Any] {
            expect("no list: the older format is complete",
                   LiveUsage.parse(["limits": missing, "five_hour": ["utilization": 5]])?.isComplete == true)
        }
        expect("a very large and a negative percent do not crash",
               parsed([["kind": "session", "percent": 1e19], ["kind": "weekly_all", "percent": -1e19]])?
                   .limits.map(\.percent) == [1000, 0])
        let exact = parsed([["kind": "weekly_all", "percent": 94.5, "resets_at": "2099-01-02T03:04:05.678901+00:00"],
                            ["kind": "session", "percent": 94.4, "resets_at": "2099-01-01T00:00:00Z"]])
        expect("5-hour limit first, whole percents, live",
               exact?.limits.map(\.label) == ["5h", "Week"] && exact?.limits.map(\.percent) == [94, 95]
                   && exact?.isLive == true)
        let resets = exact?.limits.compactMap { $0.resetsAt?.timeIntervalSince1970.rounded(.down) }
        expect("reset times are read", resets == [4_070_908_800, 4_071_006_245])
        expect("two limits with one name: a full one after its reset does not count",
               parsed([["kind": "session", "percent": 100, "resets_at": "2001-01-01T00:00:00Z"],
                       entry("session", 97)])?.limits.map(\.percent) == [97])
        func older(_ value: Any, opus: Any = NSNull()) -> Usage? {
            LiveUsage.parse(["five_hour": ["utilization": 5, "resets_at": "2099-01-01T00:00:00Z"],
                             "seven_day": ["utilization": value], "seven_day_opus": opus])
        }
        expect("older format: names and reset time",
               older(7)?.limits.map(\.label) == ["5h", "Week"]
                   && older(7)?.limits.first?.resetsAt?.timeIntervalSince1970 == 4_070_908_800)
        expect("older format, model limit with room: complete", older(7, opus: ["utilization": 93])?.isComplete == true)
        expect("older format, full model limit: not complete", older(7, opus: ["utilization": 94])?.isComplete == false)
        expect("older format: complete", older(7).map { $0.isComplete && $0.limits.map(\.percent) == [5, 7] } == true)
        expect("older format without a percent: not complete", older(NSNull())?.isComplete == false)

        // An account that Claude never opened has no data folder.
        expect("a target without data is left out", goes(run([full, empty, use(50, 0)], withoutData: [b]), c))
        expect("the current account needs no saved data", goes(run([full, empty], withoutData: [a]), b))
        expect("all other accounts without data: as with no other account",
               run([full, empty, empty], withoutData: [b, c]) == run([full], accounts: [a]))
        expect("no other account and no reset time: no room also with accounts without data",
               noRoom(run([use(96, 10, fiveIn: nil), use(0, 0), use(81, 0, fiveIn: 1)], withoutData: [b, c])))
        expect("an account without data gives no wait time",
               waits(run([full, use(81, 0, fiveIn: 1), use(81, 0, fiveIn: 2)], withoutData: [b]), 2))

        // The limit that the user chose moves the point of a switch and the room that a target needs.
        for stop in [50, 70, 80, 95, 98, 99] {
            expect("stop \(stop): one percent below it stays", run([use(stop - 1, 10), empty], stop: stop) == .stay)
            expect("stop \(stop): reached", goes(run([use(stop, 10), empty], stop: stop), b))
            let entry = stop == 50 ? 35 : stop == 70 ? 55 : stop == 80 ? 65 : 80
            expect("stop \(stop): a target at \(entry)", goes(run([use(100, 10), use(entry, 0)], stop: stop), b))
            expect("stop \(stop): a target at \(entry + 1) is too full",
                   waits(run([use(100, 10, fiveIn: 3), use(entry + 1, 0, fiveIn: 1)], stop: stop), 1))
            expect("stop \(stop): the weekly stop stays 98",
                   run([use(10, 97), empty], stop: stop) == .stay && goes(run([use(10, 98), empty], stop: stop), b))
            expect("stop \(stop): the weekly entry stays 93",
                   goes(run([use(100, 10), use(0, 93)], stop: stop), b)
                       && waits(run([use(100, 10), use(0, 94, weekIn: 1)], stop: stop), 1))
            expect("stop \(stop): isReached",
                   isReached(activeID: a.id, usage: [a.id: use(stop, 10)], stop: stop, now: now) == true
                       && isReached(activeID: a.id, usage: [a.id: use(stop - 1, 10)], stop: stop, now: now) == false)
        }
        expect("the default stop is 95 and its entry is 80", fiveHourStop == 95 && fiveHourEntry(stop: 95) == 80)

        // The suggestion of the panel.
        func suggest(_ values: [Usage?], accounts: [Account]? = nil, activeID: UUID? = a.id,
                     withoutData: [Account] = [], sideBySide: Bool = false,
                     stop: Int = fiveHourStop) -> Suggestion? {
            var byID: [UUID: Usage] = [:]
            for (account, value) in zip(all, values) { byID[account.id] = value }
            return suggestion(accounts: accounts ?? all, activeID: activeID, usage: byID, stop: stop, now: now,
                              withoutData: Set(withoutData.map(\.id)), sideBySide: sideBySide)
        }
        expect("stop 70: an account at 56 is not ready, one at 55 is",
               suggest([empty, use(56, 0, fiveIn: 2)], stop: 70) == .firstBack(b, after(2))
                   && suggest([empty, use(55, 0)], stop: 70) == .ready(b))
        expect("below the limit: the account whose week is lost first is ready",
               suggest([use(10, 10), use(0, 0, weekIn: 100), use(0, 0, weekIn: 10)]) == .ready(c))
        expect("suggestion without numbers of the current account", suggest([nil, empty]) == .ready(b))
        expect("an account without data is never ready",
               suggest([empty, empty, use(50, 0)], withoutData: [b]) == .ready(c))
        expect("only accounts without data: no suggestion",
               suggest([empty, empty, use(81, 0)], withoutData: [b, c]) == nil)
        expect("no candidate: the account that is back first",
               suggest([full, use(81, 0, fiveIn: 2), use(81, 0, fiveIn: 1)]) == .firstBack(c, after(1)))
        expect("the current account is not named as back first",
               suggest([use(96, 10, fiveIn: 0.5), use(81, 0, fiveIn: 2)]) == .firstBack(b, after(2)))
        expect("back after the last blocking limit",
               suggest([empty, use(81, 94, fiveIn: 1, weekIn: 50)]) == .firstBack(b, after(50)))
        expect("equal times: the order in the panel",
               suggest([full, use(81, 0, fiveIn: 1), use(81, 0, fiveIn: 1)]) == .firstBack(b, after(1)))
        expect("an account without data is not back first",
               suggest([full, use(81, 0, fiveIn: 1), use(81, 0, fiveIn: 2)], withoutData: [b]) == .firstBack(c, after(2)))
        expect("no candidate and no reset time: no suggestion", suggest([full, use(81, 0, fiveIn: nil)]) == nil)
        expect("unknown numbers: no suggestion",
               suggest([empty, nil, use(0, 0, live: false), use(0, 0, age: 900)]) == nil)
        expect("unknown accounts are left out",
               suggest([empty, nil, use(81, 0, fiveIn: 2)]) == .firstBack(c, after(2)))
        expect("Side by Side: no suggestion", suggest([full, empty], sideBySide: true) == nil)
        expect("no current account: no suggestion", suggest([full, empty], activeID: nil) == nil)
        expect("a current account that is not in the list: no suggestion",
               suggest([full, empty], accounts: [b, c]) == nil)
        expect("one account: no suggestion", suggest([empty], accounts: [a]) == nil)
        expect("no accounts: no suggestion", suggest([], accounts: []) == nil)

        // At a limit, the suggestion and the decision name the same account. Random numbers from a fixed seed.
        var seed: UInt64 = 1
        func roll(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        /// Often near the entry numbers.
        func anyPercent() -> Int { roll(2) == 0 ? 75 + roll(26) : roll(75) }
        var picks = 0, waitsSeen = 0, differences = 0
        var picksAtChosen = 0, tooFull = 0
        for turn in 0..<5000 {
            let list = Array(all.prefix(2 + roll(4)))
            var byID: [UUID: Usage] = [:]
            for account in list.dropFirst() where roll(10) != 0 {
                byID[account.id] = use(anyPercent(), anyPercent(),
                                       fiveIn: roll(8) == 0 ? nil : Double(roll(60)) / 10 - 0.5,
                                       weekIn: roll(8) == 0 ? nil : Double(roll(1700)) / 10 - 5,
                                       model: roll(2) == 0 ? nil : anyPercent(),
                                       live: roll(12) != 0, age: roll(12) == 0 ? 1000 : 60)
            }
            // The current account is at a limit that resets in 3 hours.
            let stop = fiveHourStop
            byID[a.id] = use(stop + roll(6), roll(98))
            let without = Set(list.filter { _ in roll(6) == 0 }.map(\.id))
            let decision = decide(accounts: list, activeID: a.id, usage: byID, stop: stop, now: now,
                                  withoutData: without)
            let named = suggestion(accounts: list, activeID: a.id, usage: byID, stop: stop, now: now,
                                   withoutData: without)
            // A switch with a stop of its own never goes to an account that is within 15 points of it.
            let chosen = 50 + turn % 50
            if case .switchTo(let plan) = decide(accounts: list, activeID: a.id,
                                                 usage: byID.merging([a.id: use(100, 10)]) { $1 },
                                                 stop: chosen, now: now, withoutData: without) {
                picksAtChosen += 1
                let five = byID[plan.target.id]?.limits.first(where: isFiveHour)?.currentPercent(at: now) ?? 0
                if five > chosen - 15 || five > 80 { tooFull += 1 }
            }
            byID[a.id] = nil
            if suggestion(accounts: list, activeID: a.id, usage: byID, stop: stop, now: now,
                          withoutData: without) != named {
                differences += 1
            }
            switch decision {
            case .switchTo(let plan):
                picks += 1
                if named != .ready(plan.target) { differences += 1 }
            case .wait(let until, _):
                waitsSeen += 1
                switch named {
                case .ready: differences += 1
                case .firstBack(_, let date): if until != min(date, after(3)) { differences += 1 }
                case nil: if until != after(3) { differences += 1 }
                }
            case .stay, .noRoom:
                differences += 1
            }
        }
        expect("no switch goes to an account within 15 points of the stop", tooFull == 0 && picksAtChosen > 300)
        expect("at a limit, the suggestion agrees with the decision", differences == 0)
        expect("the random cases have picks and waits", picks > 500 && waitsSeen > 300)

        // No accounts.
        expect("the current account is not in the list: stay", run([full, empty], accounts: [b, c]) == .stay)
        expect("no numbers for the current account: stay", run([nil, empty]) == .stay)
        expect("no current account: stay",
               decide(accounts: all, activeID: nil, usage: [b.id: empty], stop: fiveHourStop, now: now) == .stay)
        expect("no accounts: stay",
               decide(accounts: [], activeID: nil, usage: [:], stop: fiveHourStop, now: now) == .stay)
        return failures
    }
}

extension Usage.Limit {
    /// `currentPercent` at a given time, for the decision and its checks.
    func currentPercent(at time: Date) -> Int {
        if let resetsAt, time >= resetsAt { return 0 }
        return percent
    }
}
