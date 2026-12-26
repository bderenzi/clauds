import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Makes the pictures for the README: `Clauds --render-demo <dir>`.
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
    private static let captionHeight: CGFloat = 44

    /// One picture: soft background, the panel with round corners and a shadow, a caption, and a pointer.
    /// `pointer` is in panel points from the top left of the panel.
    /// `clearBackground`: no backdrop, only the panel and its shadow (for the README screenshots).
    private static func scene(_ panel: NSBitmapImageRep, caption: String?, pointer: CGPoint?,
                              dark: Bool, canvas: CGSize, clearBackground: Bool = false) -> NSBitmapImageRep? {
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

        let full = NSRect(origin: .zero, size: canvas)
        let colors = dark
            ? [NSColor(red: 0.16, green: 0.13, blue: 0.20, alpha: 1), NSColor(red: 0.07, green: 0.09, blue: 0.14, alpha: 1)]
            : [NSColor(red: 0.99, green: 0.93, blue: 0.86, alpha: 1), NSColor(red: 0.86, green: 0.90, blue: 0.98, alpha: 1)]
        if !clearBackground { NSGradient(colors: colors)?.draw(in: full, angle: -60) }

        let top = above + (caption == nil ? 0 : captionHeight)
        if let caption {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let text = NSAttributedString(string: caption, attributes: [
                .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
                .foregroundColor: dark ? NSColor.white : NSColor(white: 0.12, alpha: 1),
                .paragraphStyle: style,
            ])
            text.draw(in: NSRect(x: 0, y: canvas.height - 46, width: canvas.width, height: 24))
        }

        let size = panel.size
        let origin = CGPoint(x: (canvas.width - size.width) / 2, y: canvas.height - top - size.height)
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
        if let pointer {
            let image = NSCursor.arrow.image
            let spot = NSCursor.arrow.hotSpot
            let scale: CGFloat = 1.4
            let w = image.size.width * scale, h = image.size.height * scale
            image.draw(in: NSRect(x: origin.x + pointer.x - spot.x * scale,
                                  y: origin.y + size.height - pointer.y - h + spot.y * scale,
                                  width: w, height: h))
        }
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

        let restartWork = try readmeStore(root, active: work)
        let restartPersonal = try readmeStore(root, active: personal)
        let sideBySide = try readmeStore(root, active: personal, sideBySide: true, running: [personal, work])

        // Screenshots.
        for dark in [true, false] {
            let suffix = dark ? "dark" : "light"
            for (name, store) in [("panel", restartWork), ("side-by-side", sideBySide)] {
                guard let image = panel(store, dark: dark) else { continue }
                let shot = CGSize(width: canvasWidth, height: image.size.height + above + below)
                try write(scene(image, caption: nil, pointer: nil, dark: dark, canvas: shot, clearBackground: true),
                          to: dir.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }

        // GIF: a short tour.
        let steps: [(AccountStore, String, CGPoint?, Double)] = [
            (restartWork, "All your Claude accounts in the menu bar", nil, 2.2),
            (restartWork, "See each limit and when it resets", CGPoint(x: 262, y: 147), 2.4),
            (restartWork, "Click an account to switch", CGPoint(x: 145, y: 362), 1.8),
            (restartPersonal, "Claude opens again, signed in", CGPoint(x: 170, y: 68), 2.2),
            (restartPersonal, "Or turn on Side by Side", CGPoint(x: 340, y: 612), 1.8),
            (sideBySide, "All accounts open at the same time", CGPoint(x: 340, y: 651), 2.8),
        ]
        let images = steps.map { panel($0.0, dark: true) }
        // Every frame has the size of the tallest panel.
        let tallest = images.compactMap { $0?.size.height }.max() ?? 0
        let canvas = CGSize(width: canvasWidth, height: tallest + captionHeight + above + below)
        let url = dir.appendingPathComponent("demo.gif")
        guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, steps.count, nil) else {
            throw SwitchError.message("Could not make demo.gif")
        }
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (step, image) in zip(steps, images) {
            guard let image,
                  let frame = scene(image, caption: step.1, pointer: step.2, dark: true, canvas: canvas),
                  let cg = frame.cgImage else { continue }
            CGImageDestinationAddImage(gif, cg, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: step.3]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(gif) else { throw SwitchError.message("Could not save demo.gif") }
    }
}
