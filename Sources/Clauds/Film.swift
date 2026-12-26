import AppKit
import SwiftUI

/// The film for the README and the update window. The panel, the icon, and the menu bar mark are the real ones.
/// The accounts are not. `docs/film.sh` makes both files: `film.webp` for the README, and `film-small.webp` for the
/// update window. `CS_FILM` is the number of pictures for each second.
enum Film {
    static let size = CGSize(width: 1200, height: 750)
    /// The scenes about the work log are `logLength` long and come at `logStart`. The clock of all other scenes stops there.
    private static let logStart = 19.45, logLength = 9.2
    /// The story ends here. Then the icon draws itself again for the next round.
    private static let story = 26.0 + logLength
    /// The film starts with the finished title, and holds it. So its first picture is a good still picture, and
    /// the end meets the start.
    private static let title = 2.2, hold = 1.0
    static let length = story + hold

    private static func storyTime(_ time: Double) -> Double {
        let t = max(title, title + time - hold)
        return t < story ? t : t - story
    }

    // MARK: Time

    private static func part(_ t: Double, _ from: Double, _ to: Double) -> Double { max(0, min(1, (t - from) / (to - from))) }
    /// Slow at both ends.
    private static func ease(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    /// Fast, then slow.
    private static func out(_ x: Double) -> Double { 1 - pow(1 - x, 4) }
    /// A little too far, then back.
    private static func pop(_ x: Double) -> Double {
        x <= 0 ? 0 : x >= 1 ? 1 : 1 - exp(-6.5 * x) * cos(8.5 * x) * (1 - x)
    }
    private static func mix(_ a: Double, _ b: Double, _ x: Double) -> Double { a + (b - a) * x }
    /// 0 to 1 at the start of a scene and back to 0 at its end.
    private static func during(_ t: Double, _ from: Double, _ to: Double, fade: Double = 0.45) -> Double {
        ease(part(t, from, from + fade)) * (1 - ease(part(t, to - fade, to)))
    }

    // MARK: Pictures that are made one time

    private struct Assets: @unchecked Sendable {
        var background: CGImage
        /// The current account fills up.
        var filling: [CGImage]
        var waiting: CGImage
        var switched: CGImage
        var icon: CGImage
        /// Panel points from the top: the Switch button.
        var button: CGPoint
        /// The point of the pointer in its picture, in points.
        var tip: CGPoint
        var pointer: CGImage
    }

    private static func bitmap(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        draw(c)
        return c.makeImage()!
    }

    @MainActor private static func assets(_ root: URL) throws -> Assets {
        func account(_ n: Int, _ name: String) -> Account {
            Account(id: UUID(uuidString: String(format: "%02X000000-0000-4000-8000-%012d", n, n))!, name: name)
        }
        let work = account(3, "Work"), personal = account(0, "Personal"), client = account(1, "Client Project")
        let studio = account(4, "Studio"), research = account(2, "Research")
        let all = [work, personal, client, studio, research]
        func numbers(_ k: Double, afterSwitch: Bool = false) -> [UUID: Usage] {
            [work.id: Demo.usage(Int(88 * k), Int(46 * k), Int(18 * k), minutesLeft: 72, weekDays: 4.6),
             personal.id: Demo.usage(afterSwitch ? 1 : 0, 58, 21, minutesLeft: 300, weekDays: 1.4),
             client.id: Demo.usage(84, 71, 33, minutesLeft: 65, weekDays: 2.8),
             studio.id: Demo.usage(0, 97, 41, minutesLeft: 300, weekDays: 6.2),
             research.id: Demo.usage(12, 9, 4, minutesLeft: 210, weekDays: 5.3)]
        }
        func picture(_ store: AccountStore) -> CGImage {
            let image = Demo.panel(store, dark: true)!.cgImage!
            let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            return bitmap(whole.size) { c in
                let shape = CGPath(roundedRect: whole, cornerWidth: 56, cornerHeight: 56, transform: nil)
                c.addPath(shape)
                c.clip()
                c.draw(image, in: whole)
                c.addPath(shape)
                c.setStrokeColor(CGColor(gray: 1, alpha: 0.22))
                c.setLineWidth(3)
                c.strokePath()
            }
        }
        let filling = try (0...44).map { step in
            picture(try Demo.store(root, all, active: work, usage: numbers(out(Double(step) / 44))))
        }
        let waiting = try Demo.store(root, all, active: work, usage: numbers(1))
        waiting.applyDemoSwitch(.init(stage: .switching, title: "", detail: ""))
        let switched = try Demo.store(root, all, active: personal, usage: numbers(1, afterSwitch: true))
        let cursor = NSCursor.arrow.image
        return Assets(
            background: background(), filling: filling, waiting: picture(waiting), switched: picture(switched),
            icon: bitmap(CGSize(width: 640, height: 640)) { IconArt.drawAppIcon($0, pixels: 640) },
            button: CGPoint(x: 314, y: 254), tip: NSCursor.arrow.hotSpot,
            pointer: bitmap(CGSize(width: cursor.size.width * 4, height: cursor.size.height * 4)) { c in
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
                cursor.draw(in: NSRect(x: 0, y: 0, width: cursor.size.width * 4, height: cursor.size.height * 4))
                NSGraphicsContext.restoreGraphicsState()
            })
    }

    private static func background() -> CGImage {
        bitmap(size) { c in
            let night = IconArt.gradient([IconArt.color(0x2A1F6B), IconArt.color(0x130F33), IconArt.color(0x0B091F)], at: [0, 0.55, 1])!
            c.drawLinearGradient(night, start: CGPoint(x: 200, y: 750), end: CGPoint(x: 800, y: 0),
                                 options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            for (hex, x, y, r, a) in [(0xFF4F9A, 1010.0, 640.0, 560.0, 0.24), (0x7A45FF, 110.0, 90.0, 620.0, 0.30),
                                      (0xFFB067, 1180.0, 120.0, 420.0, 0.12)] {
                let glow = IconArt.gradient([IconArt.color(hex, a), IconArt.color(hex, a * 0.35), IconArt.color(hex, 0)], at: [0, 0.45, 1])!
                let center = CGPoint(x: x, y: y)
                c.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: r, options: [])
            }
        }
    }

    // MARK: Drawing. The origin is at the top left.

    private struct Stage {
        let c: CGContext

        func faded(_ alpha: Double, _ draw: () -> Void) {
            guard alpha > 0.003 else { return }
            guard alpha < 0.997 else { return draw() }
            c.saveGState()
            c.setAlpha(alpha)
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            draw()
            c.endTransparencyLayer()
            c.restoreGState()
        }

        /// `draw` has its origin at the bottom left of a square of `side` with the middle at `center`.
        func upright(center: CGPoint, side: Double, units: Double, _ draw: () -> Void) {
            c.saveGState()
            c.translateBy(x: center.x - side / 2, y: center.y + side / 2)
            c.scaleBy(x: side / units, y: -side / units)
            draw()
            c.restoreGState()
        }

        func image(_ image: CGImage, _ rect: CGRect, shadow: Bool = false) {
            c.saveGState()
            if shadow { c.setShadow(offset: CGSize(width: 0, height: -26), blur: 70, color: CGColor(gray: 0, alpha: 0.55)) }
            c.translateBy(x: rect.minX, y: rect.maxY)
            c.scaleBy(x: 1, y: -1)
            c.draw(image, in: CGRect(origin: .zero, size: rect.size))
            c.restoreGState()
        }

        func text(_ string: String, _ size: Double, _ weight: NSFont.Weight, at point: CGPoint, width: Double = 460,
                  color: NSColor = .white, centered: Bool = false, rounded: Bool = false, lines: Double = 1) {
            var font = NSFont.systemFont(ofSize: size, weight: weight)
            if rounded, let d = font.fontDescriptor.withDesign(.rounded) { font = NSFont(descriptor: d, size: size) ?? font }
            let style = NSMutableParagraphStyle()
            style.alignment = centered ? .center : .left
            style.lineHeightMultiple = lines
            NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style,
                                                            .kern: size > 40 ? -size * 0.018 : 0])
                .draw(with: CGRect(x: centered ? point.x - width / 2 : point.x, y: point.y, width: width, height: 500),
                      options: [.usesLineFragmentOrigin])
        }

        func card(_ rect: CGRect, radius: Double) {
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -18), blur: 46, color: CGColor(gray: 0, alpha: 0.45))
            c.addPath(path)
            c.setFillColor(CGColor(srgbRed: 0.15, green: 0.13, blue: 0.27, alpha: 1))
            c.fillPath()
            c.restoreGState()
            c.addPath(path)
            c.setStrokeColor(CGColor(gray: 1, alpha: 0.14))
            c.setLineWidth(1.5)
            c.strokePath()
        }

        /// The words on the left: each line comes up a little later than the one before.
        func words(_ lines: [String], _ sub: String, t: Double, from: Double, to: Double) {
            let leave = ease(part(t, to - 0.4, to))
            for (i, line) in lines.enumerated() {
                let k = out(part(t, from + 0.1 * Double(i), from + 0.1 * Double(i) + 0.75))
                // In steps: the compiler of Xcode 16 gives up on one long expression.
                let place: Double = 236 + 70 * Double(i)
                let move: Double = 34 * (1 - k) - 22 * leave
                faded(k * (1 - leave)) {
                    text(line, 62, .bold, at: CGPoint(x: 72, y: place + move), width: 540, rounded: true)
                }
            }
            let k = out(part(t, from + 0.3, from + 1.1))
            let place: Double = 236 + 70 * Double(lines.count) + 22
            let move: Double = 26 * (1 - k) - 16 * leave
            faded(k * (1 - leave)) {
                text(sub, 24, .regular, at: CGPoint(x: 74, y: place + move),
                     width: 410, color: NSColor(white: 1, alpha: 0.72), lines: 1.18)
            }
        }
    }

    /// The ring of the icon with its bright point `turn` times around from its place, and a tail of `length`.
    private static func comet(_ c: CGContext, turn: Double, length: Double) {
        let n = IconArt.ring.count, steps = max(1, Int(Double(IconArt.ringSteps) * length))
        let head = IconArt.head + Int(turn * Double(n))
        func at(_ i: Int) -> CGPoint { IconArt.ring[((i % n) + n) % n] }
        c.setLineCap(.round)
        for k in stride(from: 0, to: steps, by: 8) {
            let share = CGFloat(k) / CGFloat(steps), eased = share * share * (3 - 2 * share)
            c.setStrokeColor(IconArt.ramp(share))
            c.setLineWidth(IconArt.ringWidth * (0.40 + 0.60 * min(1, eased * 1.15)))
            c.move(to: at(head - steps + k))
            c.addLine(to: at(head - steps + min(steps, k + 10)))
            c.strokePath()
        }
        let point = at(head), home = IconArt.orbCenter
        c.saveGState()
        c.translateBy(x: point.x - home.x, y: point.y - home.y)
        IconArt.drawGlow(c)
        IconArt.drawOrb(c)
        c.translateBy(x: home.x, y: home.y)
        c.rotate(by: -turn * 2 * .pi)
        c.translateBy(x: -home.x, y: -home.y)
        IconArt.drawStar(c)
        c.restoreGState()
    }

    // MARK: Frames

    /// Where the panel is: its scale, and its top left.
    private static func camera(_ t: Double) -> (scale: Double, x: Double, y: Double) {
        let keys: [(t: Double, s: Double, x: Double, y: Double)] = [
            (3.1, 1.42, 590, 800), (4.3, 1.42, 590, 52), (6.0, 1.42, 590, 52), (7.5, 1.42, 590, -410), (8.5, 1.42, 590, -410),
            (9.6, 1.68, 512, -80), (12.0, 1.68, 512, -80), (13.0, 1.30, 640, 96), (17.6, 1.30, 640, 96),
            (18.4, 1.42, 590, 52), (19.4, 1.42, 590, 52), (20.2, 1.30, 640, 96), (22.6, 1.30, 640, 96), (23.4, 1.24, 660, 820),
        ]
        guard let next = keys.firstIndex(where: { $0.t > t }) else { let k = keys[keys.count - 1]; return (k.s, k.x, k.y) }
        guard next > 0 else { return (keys[0].s, keys[0].x, keys[0].y) }
        let a = keys[next - 1], b = keys[next]
        let x = next == 1 ? out(part(t, a.t, b.t)) : ease(part(t, a.t, b.t))
        return (mix(a.s, b.s, x), mix(a.x, b.x, x), mix(a.y, b.y, x))
    }

    private static func frame(_ t: Double, _ art: Assets) -> CGImage {
        bitmap(size) { c in
            c.draw(art.background, in: CGRect(origin: .zero, size: size))
            c.translateBy(x: 0, y: size.height)
            c.scaleBy(x: 1, y: -1)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
            let s = Stage(c: c)
            let main = t < logStart ? t : max(logStart, t - logLength)
            // The panel stays dark from the work log until the question comes.
            let dark = main < 20.3 ? ease(part(t, logStart, logStart + 0.7)) : 0
            intro(s, main)
            panel(s, main, art, dark: dark)
            saving(s, main)
            workLog(s, t - logStart, art)
            question(s, main, art)
            menuBar(s, main)
            NSGraphicsContext.current = nil
        }
    }

    private static func intro(_ s: Stage, _ t: Double) {
        let leave = ease(part(t, 2.85, 3.45))
        guard leave < 1 else { return }
        let drawn = ease(part(t, 0.05, 1.55))
        s.faded(part(t, 0, 0.2) * (1 - leave)) {
            s.upright(center: CGPoint(x: 600, y: 268 - 60 * leave), side: 430 * (1 - 0.25 * leave), units: 1024) {
                // The point goes once around the cloud and leaves the ring behind it.
                comet(s.c, turn: drawn - 1, length: max(0.02, drawn))
            }
        }
        for (string, size, weight, y, from, alpha) in [("Clauds", 88.0, NSFont.Weight.bold, 478.0, 1.15, 1.0),
                                                       ("All your Claude accounts, one click apart.", 27.0, .regular, 598.0, 1.4, 0.75)] {
            let k = out(part(t, from, from + 0.8))
            s.faded(k * (1 - leave)) {
                s.text(string, size, weight, at: CGPoint(x: 600, y: y + 30 * (1 - k) - 30 * leave), width: 900,
                       color: NSColor(white: 1, alpha: alpha), centered: true, rounded: size > 40)
            }
        }
    }

    private static func panel(_ s: Stage, _ t: Double, _ art: Assets, dark: Double) {
        s.words(["Every limit.", "One look."], "5-hour, weekly, and model limits of all your accounts, with their reset times.",
                t: t, from: 3.4, to: 8.5)
        s.words(["It knows", "who is next."], "The account with room now, whose unused week would be lost first.",
                t: t, from: 8.8, to: 12.3)
        guard t > 3.1, t < 23.4 else { return }
        let place = camera(t)
        func draw(_ image: CGImage) {
            s.image(image, CGRect(x: place.x, y: place.y, width: Double(image.width) / 2 * place.scale,
                                  height: Double(image.height) / 2 * place.scale), shadow: true)
        }
        let step = Int((part(t, 4.0, 5.6) * Double(art.filling.count - 1)).rounded())
        let dim = max(dark, during(t, 12.3, 17.9, fade: 0.7), during(t, 19.5, 24, fade: 0.7))
        s.faded(1 - 0.72 * dim) {
            let after = ease(part(t, 17.2, 17.9))
            if after < 1 { draw(t < 12.1 ? art.filling[step] : art.waiting) }
            if after > 0 { s.faded(after) { draw(art.switched) } }
        }
        // The pointer clicks Switch.
        let come = ease(part(t, 9.8, 11.1)), gone = part(t, 12.0, 12.4)
        if come > 0, gone < 1 {
            let target = CGPoint(x: place.x + art.button.x * place.scale, y: place.y + art.button.y * place.scale)
            let press = part(t, 11.3, 11.85)
            if press > 0, press < 1 {
                let r = 14 + 54 * out(press)
                s.c.setStrokeColor(CGColor(gray: 1, alpha: 0.7 * (1 - press)))
                s.c.setLineWidth(4)
                s.c.strokeEllipse(in: CGRect(x: target.x - r, y: target.y - r, width: 2 * r, height: 2 * r))
            }
            let k = 1 - 0.14 * sin(.pi * part(t, 11.2, 11.5))
            let w = Double(art.pointer.width) * 0.5 * k, h = Double(art.pointer.height) * 0.5 * k
            s.faded(min(1, come * 3) * (1 - gone)) {
                s.image(art.pointer, CGRect(x: mix(1150, target.x, come) - art.tip.x * 2 * k, y: mix(700, target.y, come) - art.tip.y * 2 * k,
                                            width: w, height: h))
            }
        }
    }

    private static func saving(_ s: Stage, _ t: Double) {
        s.words(["Your sessions", "come with you."], "They save their work and pause. Then they go on in the next account.",
                t: t, from: 12.6, to: 19.4)
        for (i, name) in ["Fix the login page", "Write the tests", "Plan the release"].enumerated() {
            let start = 12.8 + 0.13 * Double(i), saved = 14.0 + 0.55 * Double(i)
            let come = pop(part(t, start, start + 0.9)), leave = ease(part(t, 15.7 + 0.07 * Double(i), 16.2 + 0.07 * Double(i)))
            s.faded(part(t, start, start + 0.3) * (1 - leave)) {
                let rect = CGRect(x: 640 + 90 * (1 - come), y: 212 + 116 * Double(i) - 24 * leave, width: 480, height: 96)
                s.card(rect, radius: 24)
                s.text(name, 24, .semibold, at: CGPoint(x: rect.minX + 88, y: rect.minY + 18), width: 370)
                session(s, t, at: rect, done: part(t, saved, saved + 0.45), check: ease(part(t, saved + 0.12, saved + 0.42)))
            }
        }
        // The switch: the point goes around the cloud, and the new account comes out of it.
        let turn = ease(part(t, 15.9, 17.6)) * 2
        s.faded(during(t, 15.9, 17.7, fade: 0.4)) {
            s.upright(center: CGPoint(x: 880, y: 385), side: 330 + 40 * part(t, 17.2, 17.7), units: 1024) {
                comet(s.c, turn: turn, length: 0.62)
            }
        }
    }

    /// The state of a session: a turning arc, and then a check mark.
    private static func session(_ s: Stage, _ t: Double, at rect: CGRect, done: Double, check: Double) {
        let c = s.c, line = CGPoint(x: rect.minX + 88, y: rect.minY + 51), middle = CGPoint(x: rect.minX + 48, y: rect.midY)
        s.faded(1 - min(1, done * 2)) {
            s.text("Saving…", 19, .regular, at: line, color: NSColor(white: 1, alpha: 0.62))
            c.setStrokeColor(CGColor(srgbRed: 1, green: 0.55, blue: 0.62, alpha: 1))
            c.setLineWidth(4.5)
            c.setLineCap(.round)
            c.addArc(center: middle, radius: 16, startAngle: t * 7, endAngle: t * 7 + 4.2, clockwise: false)
            c.strokePath()
        }
        s.faded(min(1, done * 2)) {
            let green = NSColor(srgbRed: 0.36, green: 0.86, blue: 0.62, alpha: 1)
            s.text("Work saved", 19, .medium, at: line, color: green)
            let r = 20 * pop(done)
            c.setFillColor(green.cgColor)
            c.fillEllipse(in: CGRect(x: middle.x - r, y: middle.y - r, width: 2 * r, height: 2 * r))
            guard check > 0 else { return }
            let points = [CGPoint(x: middle.x - 8.5, y: middle.y + 0.5), CGPoint(x: middle.x - 2, y: middle.y + 7),
                          CGPoint(x: middle.x + 9, y: middle.y - 6.5)]
            let first = min(1, check / 0.4), second = max(0, (check - 0.4) / 0.6)
            c.setStrokeColor(CGColor(srgbRed: 0.05, green: 0.2, blue: 0.14, alpha: 1))
            c.setLineWidth(4)
            c.setLineJoin(.round)
            c.setLineCap(.round)
            c.move(to: points[0])
            c.addLine(to: CGPoint(x: mix(points[0].x, points[1].x, first), y: mix(points[0].y, points[1].y, first)))
            if second > 0 {
                c.addLine(to: CGPoint(x: mix(points[1].x, points[2].x, second), y: mix(points[1].y, points[2].y, second)))
            }
            c.strokePath()
        }
    }

    /// What the plugin writes down, and then what Clauds and the plugin do together. `t` starts at 0 here.
    private static func workLog(_ s: Stage, _ t: Double, _ art: Assets) {
        guard t > 0, t < logLength else { return }
        s.words(["A log of", "every session."], "The work log plugin writes down what the session must not forget.", t: t, from: 0.15, to: 4.3)
        s.words(["Better", "together."], "Clauds and the plugin. Claude does not start again from zero.", t: t, from: 4.4, to: 9.1)

        let come = pop(part(t, 0.3, 1.2)), leave = ease(part(t, 3.9, 4.4))
        s.faded(part(t, 0.3, 0.6) * (1 - leave)) {
            let page = CGRect(x: 640 + 90 * (1 - come), y: 128 - 24 * leave, width: 480, height: 494)
            s.card(page, radius: 30)
            logMark(s, center: CGPoint(x: page.minX + 62, y: page.minY + 62), side: 60)
            s.text("Work log", 27, .bold, at: CGPoint(x: page.minX + 110, y: page.minY + 28), rounded: true)
            s.text("Fix the login page", 19, .regular, at: CGPoint(x: page.minX + 110, y: page.minY + 65), color: NSColor(white: 1, alpha: 0.62))
            let lines = [("Goal", "People can log in on a phone."), ("State", "The page works. Two tests fail."),
                         ("Decision", "Keep the old address."), ("Next step", "Repair the two tests.")]
            for (i, line) in lines.enumerated() {
                let start: Double = 1.0 + 0.55 * Double(i), row: Double = 122 + 90 * Double(i)
                let y: Double = page.minY + row
                s.faded(part(t, start, start + 0.2)) {
                    s.text(line.0, 17, .semibold, at: CGPoint(x: page.minX + 34, y: y), color: NSColor(srgbRed: 1, green: 0.62, blue: 0.68, alpha: 1))
                    let shown = Int((part(t, start + 0.05, start + 0.6) * Double(line.1.count)).rounded())
                    s.text(String(line.1.prefix(shown)), 23, .medium, at: CGPoint(x: page.minX + 34, y: y + 25), width: 430)
                }
            }
        }

        let steps = [(true, "Sees that a limit is near"), (false, "Saves the work and pauses"),
                     (true, "Switches the account"), (false, "Continues the work")]
        for (i, step) in steps.enumerated() {
            let start = 4.6 + 0.6 * Double(i), end = 8.6 + 0.05 * Double(i)
            let come = pop(part(t, start, start + 0.9)), leave = ease(part(t, end, end + 0.4))
            s.faded(part(t, start, start + 0.3) * (1 - leave)) {
                let x: Double = 640 + 90 * (1 - come), y: Double = 150 + 114 * Double(i) - 24 * leave
                let rect = CGRect(x: x, y: y, width: 480, height: 98)
                s.card(rect, radius: 24)
                let middle = CGPoint(x: rect.minX + 54, y: rect.midY)
                if step.0 {
                    s.image(art.icon, CGRect(x: middle.x - 36, y: middle.y - 36, width: 72, height: 72))
                } else {
                    logMark(s, center: middle, side: 58)
                }
                s.text(step.0 ? "Clauds" : "Work log plugin", 18, .medium, at: CGPoint(x: rect.minX + 104, y: rect.minY + 18),
                       color: NSColor(white: 1, alpha: 0.6))
                s.text(step.1, 24, .semibold, at: CGPoint(x: rect.minX + 104, y: rect.minY + 43), width: 370)
            }
        }
    }

    /// The sign of the plugin in the film: a page with lines.
    private static func logMark(_ s: Stage, center: CGPoint, side: Double) {
        let c = s.c, half = side / 2
        let shape = CGRect(x: center.x - half, y: center.y - half, width: side, height: side)
        c.addPath(CGPath(roundedRect: shape, cornerWidth: side * 0.25, cornerHeight: side * 0.25, transform: nil))
        c.setFillColor(CGColor(srgbRed: 0.45, green: 0.32, blue: 0.98, alpha: 1))
        c.fillPath()
        c.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
        c.setLineWidth(side * 0.075)
        c.setLineCap(.round)
        for (i, length) in [0.48, 0.48, 0.28].enumerated() {
            let row: Double = side * 0.18 * Double(i - 1)
            let y: Double = center.y + row, x: Double = center.x - side * 0.24
            c.move(to: CGPoint(x: x, y: y))
            c.addLine(to: CGPoint(x: x + side * length, y: y))
        }
        c.strokePath()
    }

    private static func question(_ s: Stage, _ t: Double, _ art: Assets) {
        s.words(["Near a limit?", "It switches."], "By itself, or only after your yes. You also choose the limit.", t: t, from: 19.7, to: 23.0)
        let come = pop(part(t, 20.0, 20.9)), leave = ease(part(t, 22.6, 23.0))
        guard come > 0, leave < 1 else { return }
        s.faded(part(t, 20.0, 20.25) * (1 - leave)) {
            let k = 0.86 + 0.14 * come
            s.c.saveGState()
            s.c.translateBy(x: 880, y: 378)
            s.c.scaleBy(x: k, y: k)
            s.card(CGRect(x: -210, y: -240, width: 420, height: 480), radius: 38)
            s.image(art.icon, CGRect(x: -56, y: -222, width: 112, height: 112))
            s.text("Personal is near a limit", 25, .bold, at: CGPoint(x: 0, y: -98), width: 380, centered: true)
            s.text("5-hour limit: 95% used", 19, .regular, at: CGPoint(x: 0, y: -60), width: 380,
                   color: NSColor(white: 1, alpha: 0.7), centered: true)
            let light = 0.2 * sin(.pi * part(t, 21.75, 22.05))
            for (i, title) in ["Switch Once", "Always Switch", "Not Now"].enumerated() {
                let up = pop(part(t, 20.35 + 0.1 * Double(i), 21.1 + 0.1 * Double(i)))
                s.faded(min(1, up * 1.5)) {
                    let rect = CGRect(x: -174, y: -8 + 76 * Double(i) + 30 * (1 - up), width: 348, height: 62)
                    s.c.addPath(CGPath(roundedRect: rect, cornerWidth: 31, cornerHeight: 31, transform: nil))
                    s.c.setFillColor(i == 0 ? CGColor(srgbRed: 0.45 + light, green: 0.32 + light, blue: 0.98, alpha: 1)
                                            : CGColor(gray: 1, alpha: 0.12))
                    s.c.fillPath()
                    s.text(title, 22, .semibold, at: CGPoint(x: 0, y: rect.minY + 17), width: 340, centered: true)
                }
            }
            s.c.restoreGState()
        }
    }

    private static func menuBar(_ s: Stage, _ t: Double) {
        s.words(["Your limit,", "in the menu bar."], "The star goes around the cloud as your 5 hours fill up.", t: t, from: 23.1, to: 25.9)
        let used = ease(part(t, 23.5, 25.0)), full = used >= 1
        s.faded(during(t, 23.3, 25.9, fade: 0.4)) {
            s.card(CGRect(x: 640, y: 190, width: 480, height: 370), radius: 44)
            let beat = 1 + 0.10 * sin(.pi * part(t, 25.0, 25.3))
            let w = 300 * beat, h = 225 * beat
            // The mark is black on clear, as macOS wants it. Here it is white.
            let mark = bitmap(CGSize(width: 600, height: 450)) { c in
                let whole = CGRect(x: 0, y: 0, width: 600, height: 450)
                IconArt.drawMark(c, in: whole, used: used, full: full)
                c.setBlendMode(.sourceIn)
                c.setFillColor(CGColor(gray: 1, alpha: 1))
                c.fill(whole)
            }
            s.image(mark, CGRect(x: 880 - w / 2, y: 332 - h / 2, width: w, height: h))
            s.text(full ? "Limit reached" : "\(Int(used * 100))%", 30, .semibold, at: CGPoint(x: 880, y: 480), centered: true, rounded: true)
        }
    }

    /// `fps`: pictures for each second.
    @MainActor static func render(to dir: URL, fps: Double) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clauds-film-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let art = try assets(root)
        let times = Array(stride(from: 0, to: length - 0.0001, by: 1 / fps))
        let files = times.indices.map { dir.appendingPathComponent(String(format: "f%04d.png", $0)) }
        // A folder that cannot be written ends the work here, and not after all pictures.
        try Data().write(to: files[0])
        DispatchQueue.concurrentPerform(iterations: times.count) { i in
            autoreleasepool {
                let rep = NSBitmapImageRep(cgImage: frame(storyTime(times[i]), art))
                try? rep.representation(using: .png, properties: [:])?.write(to: files[i])
            }
        }
        print("\(times.count) frames")
    }
}
