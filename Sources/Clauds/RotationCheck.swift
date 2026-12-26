import Foundation

/// Check hook: Clauds --rotation-check. Simulates weeks of work on several accounts, and runs the
/// real auto-switch decision and the rule of version 1.0.1 on the same input. The numbers are fixed,
/// so each run gives the same result.
enum RotationCheck {
    private static let days = 28.0
    /// Time between two looks at the limits.
    private static let step: TimeInterval = 5 * 60
    private static let window: TimeInterval = 5 * 3600
    private static let week: TimeInterval = 7 * 86400

    private struct Scenario {
        /// Percent of a 5-hour window that one hour of work uses.
        var rate: Double
        /// Percent of the weekly limit that one percent of the 5-hour window uses.
        var weekShare: Double
        var hoursPerDay: Int
        var resetName: String
        /// Days from the start to the first weekly reset, one value for each account.
        var resetDays: [Double]
    }

    private enum Rule: String, CaseIterable {
        case old = "1.0.1"
        case new = "new"
    }

    private struct Tally {
        /// Hours of wanted work without a usable account.
        var blocked = 0.0
        /// Sum of the weekly percent that was not used at the resets.
        var lost = 0.0
        var switches = 0

        var text: String {
            String(format: "blocked %7.1f h  lost %6.0f%%  switches %5d", blocked, lost, switches)
        }
    }

    /// The use of one account. The rules see whole percents, as claude.ai gives them.
    private struct Meter {
        var five = 0.0
        /// Nil until the first use of a window.
        var fiveEnds: Date?
        var weekUsed = 0.0
        var weekEnds: Date
    }

    private struct Broken: Error, CustomStringConvertible {
        let description: String
    }

    static func run() throws {
        var totals: [Rule: Tally] = [:]
        let resets = [("even", [1.4, 2.8, 4.2, 5.6, 7.0]), ("bunched", [5.7, 3.7, 6.0, 6.1, 6.8])]
        for rate in [25.0, 50, 100] {
            for weekShare in [0.1, 0.2] {
                for hoursPerDay in [24, 12] {
                    for (resetName, resetDays) in resets {
                        let scenario = Scenario(rate: rate, weekShare: weekShare, hoursPerDay: hoursPerDay,
                                                resetName: resetName, resetDays: resetDays)
                        for rule in Rule.allCases {
                            let tally = try simulate(scenario, rule: rule)
                            print(String(format: "r=%3.0f k=%.1f %2dh ", rate, weekShare, hoursPerDay)
                                + "\(scenario.resetName.padding(toLength: 8, withPad: " ", startingAt: 0))"
                                + "\(rule.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0))\(tally.text)")
                            totals[rule, default: Tally()].blocked += tally.blocked
                            totals[rule, default: Tally()].lost += tally.lost
                            totals[rule, default: Tally()].switches += tally.switches
                        }
                    }
                }
            }
        }
        for rule in Rule.allCases {
            print("TOTAL \(rule.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0))\(totals[rule, default: Tally()].text)")
        }
    }

    private static func simulate(_ scenario: Scenario, rule: Rule) throws -> Tally {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let accounts = scenario.resetDays.indices.map { Account(id: UUID(), name: "\($0 + 1)") }
        var meters = scenario.resetDays.map { Meter(weekEnds: start.addingTimeInterval($0 * 86400)) }
        var active = 0
        var tally = Tally()
        let steps = Int(days * 86400 / step), stepsPerDay = Int(86400 / step)

        // The last turn of the loop only counts the resets at the end.
        for index in 0...steps {
            let now = start.addingTimeInterval(Double(index) * step)
            for i in meters.indices {
                if let end = meters[i].fiveEnds, now >= end {
                    meters[i].five = 0
                    meters[i].fiveEnds = nil
                }
                if now >= meters[i].weekEnds {
                    tally.lost += 100 - meters[i].weekUsed
                    meters[i].weekUsed = 0
                    meters[i].weekEnds += week
                }
            }
            // Both rules are asked only while there is work to do.
            guard index < steps, index % stepsPerDay < stepsPerDay * scenario.hoursPerDay / 24 else { continue }

            var usage: [UUID: Usage] = [:]
            for (account, meter) in zip(accounts, meters) {
                usage[account.id] = Usage(limits: [
                    .init(label: "5h", fullName: "5-hour limit", percent: Int(meter.five.rounded()),
                          resetsAt: meter.fiveEnds),
                    .init(label: "Week", fullName: "Weekly limit, all models", percent: Int(meter.weekUsed.rounded()),
                          resetsAt: meter.weekEnds),
                ], sampledAt: now, isLive: true)
            }

            var target: UUID?
            /// The new rule does not work on an account that reached its stop number.
            var held = false
            switch rule {
            case .old:
                target = oldTarget(accounts: accounts, activeID: accounts[active].id, usage: usage, now: now)
            case .new:
                switch AutoSwitch.decide(accounts: accounts, activeID: accounts[active].id, usage: usage,
                                         stop: AutoSwitch.fiveHourStop, now: now) {
                case .stay: break
                case .switchTo(let proposal): target = proposal.target.id
                case .wait(let until, _):
                    guard until > now else { throw Broken(description: "wait until a time that is not later") }
                    held = true
                case .noRoom: held = true
                }
            }
            if let target {
                guard let next = accounts.firstIndex(where: { $0.id == target }), next != active else {
                    throw Broken(description: "switch to no other account")
                }
                let (fiveMost, weekMost) = rule == .new
                    ? (AutoSwitch.fiveHourEntry(stop: AutoSwitch.fiveHourStop), AutoSwitch.weeklyEntry) : (80, 80)
                guard Int(meters[next].five.rounded()) <= fiveMost, Int(meters[next].weekUsed.rounded()) <= weekMost else {
                    throw Broken(description: "switch to an account without room (rule \(rule.rawValue))")
                }
                active = next
                tally.switches += 1
            }

            // In percent of a 5-hour window. A part that does not fit counts as time without an account.
            let wanted = scenario.rate * step / 3600
            var meter = meters[active]
            let done = held ? 0 : max(0, min(wanted, 100 - meter.five, (100 - meter.weekUsed) / scenario.weekShare))
            if done > 0 {
                meter.fiveEnds = meter.fiveEnds ?? now.addingTimeInterval(window)
                meter.five += done
                meter.weekUsed += done * scenario.weekShare
                meters[active] = meter
            }
            guard (0...100.000001).contains(meter.five), (0...100.000001).contains(meter.weekUsed) else {
                throw Broken(description: "percent out of range: \(meter.five), \(meter.weekUsed)")
            }
            tally.blocked += (1 - done / wanted) * step / 3600
        }
        return tally
    }

    /// The rule of version 1.0.1, a copy only for this comparison: at 90% of a limit, go to the account
    /// whose fullest limit is the lowest, if that is 80% or less. The numbers here are always live and new.
    private static func oldTarget(accounts: [Account], activeID: UUID, usage: [UUID: Usage], now: Date) -> UUID? {
        func fullest(_ id: UUID) -> Int? { usage[id]?.limits.map { $0.currentPercent(at: now) }.max() }
        guard let mine = fullest(activeID), mine >= 90 else { return nil }
        return accounts
            .filter { $0.id != activeID }
            .compactMap { account in fullest(account.id).map { (id: account.id, percent: $0) } }
            .filter { $0.percent <= 80 }
            .min { $0.percent < $1.percent }?.id
    }
}
