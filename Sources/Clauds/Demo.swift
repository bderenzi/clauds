import AppKit
import SwiftUI

/// Makes the pictures for the README: `Clauds --render-demo <dir>`. The film is in Film.swift.
/// Uses fake accounts. Reads and writes no Claude data.
@MainActor
enum Demo {
    static let work = Account(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                              name: "Work", email: "you@company.example")
    static let personal = Account(id: UUID(uuidString: "02000000-0000-4000-8000-000000000002")!,
                                  name: "Personal", email: "you@home.example")
    static let client = Account(id: UUID(uuidString: "03000000-0000-4000-8000-000000000003")!,
                                name: "Client Project", email: "you@client.example")

    static func usage(_ fiveHour: Int, _ week: Int, _ fable: Int?, minutesLeft: Double,
                              weekDays: Double = 3.4) -> Usage {
        // Half a minute more: the texts cut the seconds off.
        let fiveReset = Date().addingTimeInterval(minutesLeft * 60 + 30)
        let weekReset = Date().addingTimeInterval(weekDays * 86400)
        var limits: [Usage.Limit] = [
            .init(label: "5h", fullName: "5-hour limit", percent: fiveHour, resetsAt: fiveReset),
            .init(label: "Week", fullName: "Weekly limit, all models", percent: week, resetsAt: weekReset),
        ]
        if let fable {
            limits.append(.init(label: "Fable wk", fullName: "Weekly limit, Fable only", percent: fable, resetsAt: weekReset))
        }
        return Usage(limits: limits, sampledAt: Date(), isLive: true)
    }

    /// A store with fake accounts. Each account gets an empty data folder below `root`, so that it counts as
    /// one that Claude opened before.
    static func store(_ root: URL, _ accounts: [Account], active: Account?, sideBySide: Bool = false,
                              running: [Account] = [], usage: [UUID: Usage] = [:], loading: [Account] = [],
                              states: [UUID: LiveUsage.State] = [:]) throws -> AccountStore {
        let store = AccountStore(demo: true, root: root)
        for account in accounts {
            try FileManager.default.createDirectory(at: store.profileDir(for: account.id), withIntermediateDirectories: true)
        }
        store.applyDemo(accounts: accounts, activeID: active?.id, sideBySide: sideBySide,
                        running: Set(running.map(\.id)), usage: usage, loading: Set(loading.map(\.id)), states: states)
        // The mode of a new installation.
        store.setAutoSwitch(.ask)
        return store
    }

    private static func readmeStore(_ root: URL, active: Account, sideBySide: Bool = false,
                                    running: [Account] = []) throws -> AccountStore {
        try store(root, [work, personal, client], active: active, sideBySide: sideBySide, running: running,
                  usage: [work.id: usage(72, 41, 18, minutesLeft: 64, weekDays: 2.6),
                          personal.id: usage(12, 6, 3, minutesLeft: 227, weekDays: 4.4),
                          client.id: usage(88, 63, 35, minutesLeft: 19, weekDays: 5.7)])
    }

    /// Draws the panel at 2x. Liquid Glass does not draw in an offscreen view, so the pictures have the
    /// filled capsules.
    static func panel(_ store: AccountStore, dark: Bool, highContrast: Bool = false,
                              maxHeight: CGFloat? = nil) -> NSBitmapImageRep? {
        let name: NSAppearance.Name = highContrast
            ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (dark ? .darkAqua : .aqua)
        let appearance = NSAppearance(named: name)
        let host = NSHostingView(rootView: MenuContent(store: store, maxHeight: maxHeight)
            .environment(\.panelGlass, false)
            .environment(\.panelSolidLines, highContrast))
        host.appearance = appearance
        let fitting = host.fittingSize
        host.frame = NSRect(x: 0, y: 0, width: fitting.width.rounded(.up), height: fitting.height.rounded(.up))
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // One turn of the run loop: the views that appear change their state then.
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        let size = host.bounds.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    /// The width of each README picture, and the space above and below the panel.
    private static let canvasWidth: CGFloat = 470
    private static let above: CGFloat = 30
    private static let below: CGFloat = 50

    /// One picture: the panel with round corners and a shadow, on a clear background.
    private static func scene(_ panel: NSBitmapImageRep, dark: Bool) -> NSBitmapImageRep? {
        let canvas = CGSize(width: canvasWidth, height: panel.size.height + above + below)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * 2), pixelsHigh: Int(canvas.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        // Set the point size first, so that the context draws at 2x.
        rep.size = canvas
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }

        let size = panel.size
        let origin = CGPoint(x: (canvas.width - size.width) / 2, y: below)
        let frame = NSRect(origin: origin, size: size)
        let shape = NSBezierPath(roundedRect: frame, xRadius: PanelChrome.radius, yRadius: PanelChrome.radius)

        // Two shadows, as a real macOS window has: a wide soft one and a small close one.
        let fill = dark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.93, alpha: 1)
        for (blur, offset, alpha) in [(46.0, -18.0, dark ? 0.60 : 0.30), (10.0, -3.0, dark ? 0.45 : 0.18)] {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(alpha)
            shadow.shadowBlurRadius = blur
            shadow.shadowOffset = NSSize(width: 0, height: offset)
            shadow.set()
            fill.setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        panel.draw(in: frame)
        NSGraphicsContext.restoreGraphicsState()
        // The edge line of PanelChrome.
        let edge = PanelTheme(dark: dark).edge
        NSColor(srgbRed: edge.r, green: edge.g, blue: edge.b, alpha: edge.a).setStroke()
        NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5),
                     xRadius: PanelChrome.radius, yRadius: PanelChrome.radius).stroke()
        return rep
    }

    static func write(_ rep: NSBitmapImageRep?, to url: URL) throws {
        guard let data = rep?.representation(using: .png, properties: [:]) else {
            throw SwitchError.message("Could not draw \(url.lastPathComponent)")
        }
        try data.write(to: url)
    }

    static func renderAll(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clauds-demo-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // Check pictures of each state of the panel: `CS_PANEL_CHECK=1 Clauds --render-demo <dir>`.
        if ProcessInfo.processInfo.environment["CS_PANEL_CHECK"] != nil {
            try renderStates(to: dir, root: root)
            return
        }

        // The pictures of the film: `CS_FILM=30 Clauds --render-demo <dir>`.
        if let fps = ProcessInfo.processInfo.environment["CS_FILM"].flatMap(Double.init), (1...120).contains(fps) {
            try Film.render(to: dir, fps: fps)
            return
        }

        let restartWork = try readmeStore(root, active: work)
        let sideBySide = try readmeStore(root, active: personal, sideBySide: true, running: [personal, work])

        // Screenshots.
        for dark in [true, false] {
            let suffix = dark ? "dark" : "light"
            for (name, store) in [("panel", restartWork), ("side-by-side", sideBySide)] {
                guard let image = panel(store, dark: dark) else { continue }
                try write(scene(image, dark: dark), to: dir.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }

        try IconArt.png(width: 256, height: 256) { IconArt.drawAppIcon($0, pixels: 256) }?
            .write(to: dir.appendingPathComponent("icon.png"))
        // The menu bar icon in white on a dark plate, so that it shows on a light and on a dark page.
        let marks: [(String, CGFloat?, Bool)] = [("25", 0.25, false), ("75", 0.75, false), ("reached", 1, true), ("resting", nil, false)]
        for (name, used, full) in marks {
            try IconArt.png(width: 192, height: 144) { c in
                let whole = CGRect(x: 0, y: 0, width: 192, height: 144)
                c.beginTransparencyLayer(auxiliaryInfo: nil)
                IconArt.drawMark(c, in: whole.insetBy(dx: 16, dy: 12), used: used, full: full)
                c.setBlendMode(.sourceIn)
                c.setFillColor(CGColor(gray: 1, alpha: 1))
                c.fill(whole)
                c.endTransparencyLayer()
                c.setBlendMode(.destinationOver)
                c.addPath(CGPath(roundedRect: whole, cornerWidth: 34, cornerHeight: 34, transform: nil))
                c.setFillColor(CGColor(srgbRed: 0.15, green: 0.13, blue: 0.27, alpha: 1))
                c.fillPath()
            }?.write(to: dir.appendingPathComponent("menubar-\(name).png"))
        }
    }
}
