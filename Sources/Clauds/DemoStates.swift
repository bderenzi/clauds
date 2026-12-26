import AppKit

/// Check pictures: one for each state of the panel, dark on the left and light on the right.
extension Demo {
    private static func seat(_ number: Int, _ name: String? = nil) -> Account {
        // The first byte of the id gives the badge color.
        let id = UUID(uuidString: String(format: "%02X000000-0000-4000-8000-%012d", (number - 1) % 8, number))!
        return Account(id: id, name: name ?? "Team Seat \(number)")
    }

    static func renderStates(to dir: URL, root: URL) throws {
        let seats = (1...5).map { seat($0) }
        let (one, two, three, four, five) = (seats[0], seats[1], seats[2], seats[3], seats[4])
        let normal: [UUID: Usage] = [
            one.id: usage(0, 50, 0, minutesLeft: 300, weekDays: 1.6),
            two.id: usage(84, 71, 33, minutesLeft: 65, weekDays: 2.8),
            three.id: usage(0, 8, 0, minutesLeft: 300, weekDays: 5.7),
            four.id: usage(62, 38, 12, minutesLeft: 130, weekDays: 4.6),
            five.id: usage(0, 97, 41, minutesLeft: 300, weekDays: 6.4),
        ]
        /// Numbers from the file of the Claude app: no reset times.
        func old(_ five: Int, _ week: Int) -> Usage {
            Usage(limits: [.init(label: "5h", fullName: "5-hour limit", percent: five, resetsAt: nil),
                           .init(label: "Week", fullName: "Weekly limit, all models", percent: week, resetsAt: nil)],
                  sampledAt: Date().addingTimeInterval(-1500), isLive: false)
        }

        func picture(_ name: String, _ store: AccountStore, highContrast: Bool = false,
                     maxHeight: CGFloat? = nil) throws {
            let images = [true, false].compactMap {
                panel(store, dark: $0, highContrast: highContrast, maxHeight: maxHeight)
            }
            try write(sideBySide(images), to: dir.appendingPathComponent("\(name).png"))
        }

        try picture("accounts", try store(root, seats, active: four, usage: normal))
        try picture("loading", try store(
            root, seats, active: four,
            usage: [one.id: old(40, 22), two.id: normal[two.id]!, three.id: old(5, 8)],
            loading: [one, two, four, five]))
        try picture("old-numbers", try store(
            root, seats, active: four,
            usage: [one.id: old(0, 50), two.id: old(84, 71), three.id: old(0, 8), four.id: old(62, 38),
                    five.id: old(0, 97)]))
        try picture("sign-in-needed", try store(
            root, [one, two, three], active: one, usage: [one.id: old(40, 22), three.id: normal[three.id]!],
            states: [one.id: .needsSignIn, two.id: .needsSignIn]))
        try picture("read-failed", try store(
            root, [one, two, three], active: one, usage: [one.id: old(40, 22), three.id: old(5, 8)],
            states: [one.id: .failed("claude.ai did not load"), two.id: .failed("claude.ai answered 500 (usage)"),
                     three.id: .failed("usage format changed")]))
        try picture("no-numbers", try store(root, [one, two, three], active: one))
        try picture("one-account", try store(root, [four], active: four, usage: normal))
        try picture("no-accounts", try store(root, [], active: nil))
        try picture("two-accounts", try store(root, [four, one], active: four, usage: normal))

        let names = ["Marketing and Communications Team", "Engineering Platform Shared Seat",
                     "Customer Support Night Shift Account", "Research Lab Long Running Jobs",
                     "Finance Department Quarterly Reports", "Design System Working Group",
                     "Quality Assurance Automation 7"]
        let long = names.enumerated().map { seat($0.offset + 1, $0.element) }
        var longUsage: [UUID: Usage] = [:]
        for (index, account) in long.enumerated() {
            // All resets close together, so that the week line needs more rows.
            longUsage[account.id] = usage(index * 13, index * 15, index * 9, minutesLeft: 40 + Double(index) * 50,
                                          weekDays: index < 4 ? 2.0 + Double(index) * 0.1 : Double(index))
        }
        var withEmail = long
        withEmail[0].email = "marketing-and-communications@company.example"
        try picture("seven-long-names", try store(root, withEmail, active: withEmail[0], usage: longUsage))

        let many = (1...9).map { seat($0) }
        var manyUsage: [UUID: Usage] = [:]
        for (index, account) in many.enumerated() {
            manyUsage[account.id] = usage(index * 11, index * 9, index * 4, minutesLeft: 30 + Double(index) * 40,
                                          weekDays: 0.5 + Double(index) * 0.7)
        }
        try picture("many-accounts", try store(root, many, active: many[0], usage: manyUsage))
        try picture("small-screen", try store(root, many, active: many[0], usage: manyUsage), maxHeight: 660)
        try picture("very-small-screen", try store(root, many, active: many[0], usage: manyUsage), maxHeight: 420)

        try picture("no-model-limit", try store(
            root, [one, two, four], active: four,
            usage: [one.id: usage(0, 50, nil, minutesLeft: 300), two.id: usage(84, 71, nil, minutesLeft: 65),
                    four.id: usage(62, 38, nil, minutesLeft: 130, weekDays: 4.6)]))
        try picture("all-limits-reached", try store(
            root, seats, active: four,
            usage: [one.id: usage(100, 50, 0, minutesLeft: 45), two.id: usage(96, 71, 33, minutesLeft: 65),
                    three.id: usage(10, 99, 0, minutesLeft: 90, weekDays: 2.2),
                    four.id: usage(97, 98, 100, minutesLeft: 130, weekDays: 4.6),
                    five.id: usage(0, 100, 41, minutesLeft: 300, weekDays: 6.4)]))

        let waiting = try store(root, seats, active: four, usage: normal)
        waiting.applyDemoSwitch(SafeSwitch.Status(stage: .waiting, title: SwitchText.waitingTitle(one.name),
                                                  detail: SwitchText.waitingDetail(2, background: true)))
        try picture("switch-waits", waiting)
        let asking = try store(root, seats, active: four, usage: normal)
        asking.applyDemoSwitch(SafeSwitch.Status(stage: .asking, title: SwitchText.waitingTitle(one.name), detail: ""))
        try picture("question", asking)

        try picture("side-by-side", try store(root, seats, active: four, sideBySide: true, running: [four, two],
                                              usage: normal))
        try picture("none-current", try store(root, seats, active: nil, usage: normal))
        try picture("increase-contrast", try store(root, seats, active: four, usage: normal), highContrast: true)
    }

    /// The panels next to each other on a plain backdrop.
    private static func sideBySide(_ panels: [NSBitmapImageRep]) -> NSBitmapImageRep? {
        let gap: CGFloat = 30
        let width = panels.reduce(gap) { $0 + $1.size.width + gap }
        let size = CGSize(width: width, height: (panels.map(\.size.height).max() ?? 0) + 2 * gap)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor(white: 0.55, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        var x = gap
        for panel in panels {
            let frame = NSRect(x: x, y: size.height - gap - panel.size.height,
                               width: panel.size.width, height: panel.size.height)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: frame, xRadius: PanelChrome.radius, yRadius: PanelChrome.radius).addClip()
            panel.draw(in: frame)
            NSGraphicsContext.restoreGraphicsState()
            x += panel.size.width + gap
        }
        return rep
    }
}
