import Foundation

/// Plan usage of one account.
struct Usage: Equatable {
    /// One limit of the plan.
    struct Limit: Equatable, Identifiable {
        /// "5h", "Week", "Fable wk".
        var label: String
        /// Full name for the mouse-over tip: "5-hour limit", "Weekly limit, all models", "Weekly limit, Fable".
        var fullName: String
        var percent: Int
        var resetsAt: Date?

        var id: String { label }

        /// After the reset time, the window is empty.
        var currentPercent: Int {
            if let resetsAt, Date() >= resetsAt { return 0 }
            return percent
        }

        var tip: String {
            var text = "\(fullName): \(currentPercent)% used"
            if let resetsAt {
                text += "\nResets: " + resetsAt.formatted(date: .abbreviated, time: .shortened)
            }
            return text
        }
    }

    /// In display order: 5-hour, weekly (all models), then weekly limits for one model.
    var limits: [Limit]
    var sampledAt: Date
    /// True: live from claude.ai. False: from the file that the Claude app saves on this Mac.
    var isLive = false
    /// False: claude.ai named a limit that the app could not read. Then the account can be full
    /// although the numbers show room.
    var isComplete = true

    /// "now", "12m ago", "3h ago", "2d ago".
    var age: String {
        let seconds = max(0, Date().timeIntervalSince(sampledAt))
        switch seconds {
        case ..<90: return "now"
        case ..<3600: return "\(Int(seconds / 60))m ago"
        case ..<(48 * 3600): return "\(Int(seconds / 3600))h ago"
        default: return "\(Int(seconds / 86400))d ago"
        }
    }

    /// Reads the newest sample from `<Claude data>/plan-usage-history.json`.
    /// That file has percent numbers only: 5-hour and weekly (all models). No reset times.
    static func read(dataDir: URL) -> Usage? {
        struct File: Decodable { var samples: [Sample] }
        struct Sample: Decodable { var t: Double; var u: [String: Double] }
        let file = dataDir.appendingPathComponent("plan-usage-history.json")
        guard let data = try? Data(contentsOf: file),
              let history = try? JSONDecoder().decode(File.self, from: data),
              let last = history.samples.max(by: { $0.t < $1.t }) else { return nil }
        let sampledAt = Date(timeIntervalSince1970: last.t / 1000)
        var limits: [Limit] = []
        // The 5-hour number is only true while the sample is younger than 5 hours.
        if Date().timeIntervalSince(sampledAt) < 5 * 3600, let fiveHour = last.u["fh"] {
            limits.append(Limit(label: "5h", fullName: "5-hour limit", percent: Int(fiveHour.rounded()), resetsAt: nil))
        }
        if let week = last.u["sd"] {
            limits.append(Limit(label: "Week", fullName: "Weekly limit, all models", percent: Int(week.rounded()), resetsAt: nil))
        }
        return Usage(limits: limits, sampledAt: sampledAt, isLive: false)
    }
}
