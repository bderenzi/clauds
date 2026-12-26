import AppKit

/// The app's own icon art, drawn in code: a ring in the shape of a cloud, with a star on it.
/// The star is our own drawing (10 uneven rays in the app icon, 8 even rays in the menu bar).
/// It is not a copy of the logo of Claude or of anyone else.
enum IconArt {
    // MARK: Shapes. All spaces have y up.

    /// A cloud with a flat base. `half`: about half of its width. `soft`: how round the inner corners are.
    private static func cloud(center: CGPoint, half s: CGFloat, soft: CGFloat) -> CGPath {
        let x0 = center.x, y0 = center.y
        var path: CGPath = CGPath(rect: CGRect(x: x0 - 0.62 * s, y: y0 - 0.60 * s, width: 1.17 * s, height: 0.62 * s),
                                  transform: nil)
        let lobes: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [(-0.62, -0.22, 0.38), (-0.10, 0.17, 0.53), (0.55, -0.09, 0.45)]
        for lobe in lobes {
            let r = lobe.r * s
            path = path.union(CGPath(ellipseIn: CGRect(x: x0 + lobe.x * s - r, y: y0 + lobe.y * s - r,
                                                       width: 2 * r, height: 2 * r), transform: nil))
        }
        // The corner of the base below the right lobe.
        path = path.union(CGPath(roundedRect: CGRect(x: x0 + 0.1 * s, y: y0 - 0.60 * s, width: 0.90 * s, height: 0.9 * s),
                                 cornerWidth: 0.44 * s, cornerHeight: 0.44 * s, transform: nil))
        guard soft > 0 else { return path }
        // Grow, then shrink by the same amount: the inner corners become round.
        let width = soft * s * 2
        let big = path.union(path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4))
        return big.subtracting(big.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4))
    }

    /// `count` points at equal distances around the longest closed part of `path`, clockwise.
    private static func walk(_ path: CGPath, count: Int) -> [CGPoint] {
        var parts: [[CGPoint]] = []
        var part: [CGPoint] = []
        func curve(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) {
            for i in 1...24 {
                let t = CGFloat(i) / 24, u = 1 - t
                let x = u * u * u * a.x + 3 * u * u * t * b.x + 3 * u * t * t * c.x + t * t * t * d.x
                let y = u * u * u * a.y + 3 * u * u * t * b.y + 3 * u * t * t * c.y + t * t * t * d.y
                part.append(CGPoint(x: x, y: y))
            }
        }
        path.applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                if part.count > 2 { parts.append(part) }
                part = [p[0]]
            case .addLineToPoint:
                part.append(p[0])
            case .addQuadCurveToPoint:
                let a = part[part.count - 1]
                curve(a, CGPoint(x: a.x + 2 / 3 * (p[0].x - a.x), y: a.y + 2 / 3 * (p[0].y - a.y)),
                      CGPoint(x: p[1].x + 2 / 3 * (p[0].x - p[1].x), y: p[1].y + 2 / 3 * (p[0].y - p[1].y)), p[1])
            case .addCurveToPoint:
                curve(part[part.count - 1], p[0], p[1], p[2])
            case .closeSubpath:
                if let first = part.first { part.append(first) }
            @unknown default:
                break
            }
        }
        if part.count > 2 { parts.append(part) }

        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
        func length(_ points: [CGPoint]) -> CGFloat { zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) } }
        guard let line = parts.max(by: { length($0) < length($1) }) else { return [] }
        let total = length(line)
        var out: [CGPoint] = []
        var i = 0
        var passed: CGFloat = 0
        for k in 0..<count {
            let d = total * CGFloat(k) / CGFloat(count)
            while i < line.count - 2, passed + distance(line[i], line[i + 1]) < d {
                passed += distance(line[i], line[i + 1])
                i += 1
            }
            let step = distance(line[i], line[i + 1])
            let t = step > 0 ? (d - passed) / step : 0
            out.append(CGPoint(x: line[i].x + (line[i + 1].x - line[i].x) * t,
                               y: line[i].y + (line[i + 1].y - line[i].y) * t))
        }
        var area: CGFloat = 0
        for k in 0..<count {
            let a = out[k], b = out[(k + 1) % count]
            area += a.x * b.y - b.x * a.y
        }
        if area > 0 { out.reverse() }
        return out
    }

    private static func nearest(_ points: [CGPoint], to target: CGPoint) -> Int {
        points.indices.min {
            hypot(points[$0].x - target.x, points[$0].y - target.y) < hypot(points[$1].x - target.x, points[$1].y - target.y)
        } ?? 0
    }

    /// Our own star: rays that get wider to the outside, joined in the middle. The first ray points up.
    /// `uneven`: how much the lengths of the rays differ. `width`: of a ray, as a part of the radius.
    private static func star(center: CGPoint, radius: CGFloat, rays: Int, uneven: CGFloat, width: CGFloat) -> CGPath {
        var path: CGPath = CGPath(ellipseIn: CGRect(x: center.x - radius * 0.20, y: center.y - radius * 0.20,
                                                    width: radius * 0.40, height: radius * 0.40), transform: nil)
        let shorter: [CGFloat] = [0, 1, 0.25, 0.8, 0.1, 0.95, 0.35, 0.7, 0.05, 1, 0.3, 0.85]
        for k in 0..<rays {
            let angle = .pi / 2 + CGFloat(k) * 2 * .pi / CGFloat(rays)
            let length = radius * (1 - uneven * shorter[k % shorter.count])
            let inner = radius * width * 0.62, outer = radius * width
            let along = CGPoint(x: cos(angle), y: sin(angle)), side = CGPoint(x: -sin(angle), y: cos(angle))
            let end = length - outer
            let tip = CGPoint(x: center.x + along.x * end, y: center.y + along.y * end)
            let ray = CGMutablePath()
            ray.move(to: CGPoint(x: center.x + side.x * inner, y: center.y + side.y * inner))
            ray.addLine(to: CGPoint(x: tip.x + side.x * outer, y: tip.y + side.y * outer))
            ray.addLine(to: CGPoint(x: tip.x - side.x * outer, y: tip.y - side.y * outer))
            ray.addLine(to: CGPoint(x: center.x - side.x * inner, y: center.y - side.y * inner))
            ray.closeSubpath()
            path = path.union(ray)
            path = path.union(CGPath(ellipseIn: CGRect(x: tip.x - outer, y: tip.y - outer, width: 2 * outer, height: 2 * outer),
                                     transform: nil))
        }
        return path
    }

    private static func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    private static func gradient(_ colors: [CGColor], at locations: [CGFloat]) -> CGGradient? {
        CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: locations)
    }

    // MARK: Menu bar mark. The grid is 24 x 18 units.

    private static let markCloud = cloud(center: CGPoint(x: 12, y: 8.5), half: 8.35, soft: 0.20)
    private static let markPoints = walk(markCloud, count: 720)
    /// Bottom left. Clockwise from here goes up and around.
    private static let markStart = nearest(markPoints, to: CGPoint(x: 6.9, y: 3.5))

    /// The menu bar mark, black on clear. `used`: how far around the cloud the star is, 0 to 1. Nil: not
    /// known. Then the whole line is solid, which no known value shows, and the star is where the orb of the
    /// app icon is. `full`: the solid cloud with "!" in place of it.
    static func drawMark(_ c: CGContext, in rect: CGRect, used: CGFloat?, full: Bool) {
        let scale = rect.height / 18
        let points = markPoints, n = points.count
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: rect.minX, y: rect.minY)
        c.scaleBy(x: scale, y: scale)
        // A layer of its own: the parts that are cut out must not cut what is behind the icon.
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { c.endTransparencyLayer() }
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setLineWidth(1.9)
        c.setFillColor(color(0))
        c.setStrokeColor(color(0))

        if full {
            c.addPath(markCloud)
            c.drawPath(using: .fillStroke)
            c.setBlendMode(.clear)
            c.move(to: CGPoint(x: 11.4, y: 11.4))
            c.addLine(to: CGPoint(x: 11.4, y: 7.9))
            c.strokePath()
            c.fillEllipse(in: CGRect(x: 10.3, y: 4.0, width: 2.2, height: 2.2))
            return
        }

        // The faint way around.
        c.saveGState()
        c.setAlpha(0.38)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.addPath(markCloud)
        c.strokePath()
        c.endTransparencyLayer()
        c.restoreGState()

        // The part behind the star.
        let head = markStart + Int(CGFloat(n) * max(0, min(1, used ?? 0.5)))
        let solidEnd = used == nil ? markStart + n : head
        if solidEnd > markStart {
            c.setBlendMode(.copy)
            c.move(to: points[markStart % n])
            for i in (markStart + 1)...solidEnd { c.addLine(to: points[i % n]) }
            c.strokePath()
        }

        // The star, with clear space around it.
        let at = points[head % n]
        c.setBlendMode(.clear)
        c.fillEllipse(in: CGRect(x: at.x - 4.1, y: at.y - 4.1, width: 8.2, height: 8.2))
        c.setBlendMode(.normal)
        c.addPath(star(center: at, radius: 3.3, rays: 8, uneven: 0, width: 0.135))
        c.fillPath()
    }

    // MARK: App icon. All numbers are in a 1024 canvas.

    private static let ring = walk(cloud(center: CGPoint(x: 486, y: 470), half: 372, soft: 0.27), count: 2880)
    /// The head of the ring: the orb is here.
    private static let head = nearest(ring, to: CGPoint(x: 784, y: 561))
    private static var orbCenter: CGPoint { ring[head] }
    private static let orbRadius: CGFloat = 148
    private static let ringWidth: CGFloat = 126
    /// The ring from its tail to its head.
    private static let dawn = [0x4A35D6, 0x7A45FF, 0xC04BFF, 0xFF4F9A, 0xFF7A4A, 0xFFD36B]
    /// The part of the way around that the ring leaves open, at the orb.
    private static let ringGap: CGFloat = 0.055
    private static var ringSteps: Int { Int(CGFloat(ring.count) * (1 - ringGap)) }

    /// The layers of the layered icon (AppIcon.icon), front to back.
    static let layers: [(name: String, draw: (CGContext) -> Void)] = [
        ("star", drawStar), ("orb", drawOrb), ("comet", drawRing), ("glow", drawGlow),
    ]

    private static func ramp(_ t: CGFloat) -> CGColor {
        let x = max(0, min(1, t)) * CGFloat(dawn.count - 1)
        let i = min(Int(x), dawn.count - 2)
        let f = x - CGFloat(i)
        func mix(_ shift: Int) -> CGFloat {
            let a = CGFloat(dawn[i] >> shift & 255) / 255, b = CGFloat(dawn[i + 1] >> shift & 255) / 255
            return a + (b - a) * f
        }
        return CGColor(srgbRed: mix(16), green: mix(8), blue: mix(0), alpha: 1)
    }

    /// Step `k` of the ring: the point on the middle line, the directions to the side and forward, and
    /// half of the width there.
    private static func ringStep(_ k: Int) -> (at: CGPoint, side: CGPoint, ahead: CGPoint, half: CGFloat) {
        let n = ring.count, m = ringSteps
        let i = ((head - m + k) % n + n) % n
        let u = ring[(i + n - 3) % n], v = ring[(i + 3) % n]
        let dx = v.x - u.x, dy = v.y - u.y, length = hypot(dx, dy)
        let t = CGFloat(k) / CGFloat(m)
        let eased = t * t * (3 - 2 * t)
        // Thin at the tail.
        let half = ringWidth / 2 * (0.40 + 0.60 * min(1, eased * 1.15))
        return (ring[i], CGPoint(x: -dy / length, y: dx / length), CGPoint(x: dx / length, y: dy / length), half)
    }

    private static func drawRing(_ c: CGContext) {
        let tail = ringStep(0)
        c.setFillColor(ramp(0))
        c.fillEllipse(in: CGRect(x: tail.at.x - tail.half, y: tail.at.y - tail.half, width: 2 * tail.half, height: 2 * tail.half))
        for k in 0..<ringSteps {
            let a = ringStep(k), b = ringStep(k + 1)
            // Each piece reaches a little into the next one, so that no thin lines show between them.
            let over = CGPoint(x: a.ahead.x * 1.2, y: a.ahead.y * 1.2)
            c.setFillColor(ramp(CGFloat(k) / CGFloat(ringSteps)))
            c.beginPath()
            c.move(to: CGPoint(x: a.at.x + a.side.x * a.half, y: a.at.y + a.side.y * a.half))
            c.addLine(to: CGPoint(x: b.at.x + b.side.x * b.half + over.x, y: b.at.y + b.side.y * b.half + over.y))
            c.addLine(to: CGPoint(x: b.at.x - b.side.x * b.half + over.x, y: b.at.y - b.side.y * b.half + over.y))
            c.addLine(to: CGPoint(x: a.at.x - a.side.x * a.half, y: a.at.y - a.side.y * a.half))
            c.closePath()
            c.fillPath()
        }
    }

    /// The edge of the ring as one path. Only the old-style icon needs it: for the layered icon macOS
    /// draws its own light edge.
    private static func ringOutline() -> CGPath {
        let steps = (0...ringSteps).map(ringStep)
        let path = CGMutablePath()
        path.addLines(between: steps.map { CGPoint(x: $0.at.x + $0.side.x * $0.half, y: $0.at.y + $0.side.y * $0.half) })
        for step in steps.reversed() {
            path.addLine(to: CGPoint(x: step.at.x - step.side.x * step.half, y: step.at.y - step.side.y * step.half))
        }
        // The round end of the tail, from the one side over the back to the other.
        let tail = steps[0]
        for i in 1..<12 {
            let angle = CGFloat(i) / 12 * .pi
            let side = -cos(angle), back = -sin(angle)
            path.addLine(to: CGPoint(x: tail.at.x + (tail.side.x * side + tail.ahead.x * back) * tail.half,
                                     y: tail.at.y + (tail.side.y * side + tail.ahead.y * back) * tail.half))
        }
        path.closeSubpath()
        return path
    }

    private static func orbPath() -> CGPath {
        CGPath(ellipseIn: CGRect(x: orbCenter.x - orbRadius, y: orbCenter.y - orbRadius,
                                 width: 2 * orbRadius, height: 2 * orbRadius), transform: nil)
    }

    private static func drawOrb(_ c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        c.addPath(orbPath())
        c.clip()
        guard let fill = gradient([color(0xFFFFFF), color(0xFFF6DF), color(0xFFE2A6)], at: [0, 0.55, 1]) else { return }
        c.drawRadialGradient(fill, startCenter: CGPoint(x: orbCenter.x - 24, y: orbCenter.y + 34), startRadius: 0,
                             endCenter: orbCenter, endRadius: orbRadius * 1.05, options: [.drawsAfterEndLocation])
    }

    private static func drawStar(_ c: CGContext) {
        c.addPath(star(center: orbCenter, radius: orbRadius * 0.72, rays: 10, uneven: 0.18, width: 0.10))
        c.setFillColor(color(0xD9572F))
        c.fillPath()
    }

    private static func drawGlow(_ c: CGContext) {
        guard let light = gradient([color(0xFFC46B, 0.80), color(0xFF6A5C, 0.34), color(0xFF4F9A, 0)], at: [0, 0.42, 1])
        else { return }
        c.drawRadialGradient(light, startCenter: orbCenter, startRadius: 0, endCenter: orbCenter, endRadius: 420, options: [])
    }

    /// The icon for macOS before 26, in a square of `pixels`: a rounded plate on Apple's old grid with
    /// the same parts as the layered icon.
    private static func drawAppIcon(_ c: CGContext, pixels: Int) {
        let side = CGFloat(pixels)
        let plate = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 0.098, dy: side * 0.098)
        let shape = CGPath(roundedRect: plate, cornerWidth: plate.width * 0.225, cornerHeight: plate.width * 0.225, transform: nil)
        /// Pixels for one unit of the art, which fills the plate.
        let unit = plate.width / 1024

        // Shadows are in pixels: the scale of the context does not change them.
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -side * 0.012), blur: side * 0.03, color: color(0, 0.28))
        c.addPath(shape)
        c.setFillColor(color(0x0D0B26))
        c.fillPath()
        c.restoreGState()

        c.saveGState()
        defer { c.restoreGState() }
        c.addPath(shape)
        c.clip()
        if let night = gradient([color(0x33257D), color(0x0D0B26)], at: [0, 1]) {
            c.drawLinearGradient(night, start: CGPoint(x: plate.midX, y: plate.maxY),
                                 end: CGPoint(x: plate.midX, y: plate.minY), options: [])
        }
        c.translateBy(x: plate.minX, y: plate.minY)
        c.scaleBy(x: unit, y: unit)
        drawGlow(c)

        /// Draws one part as a whole, with a soft shadow below it.
        func raised(shadow alpha: CGFloat, _ draw: () -> Void) {
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -12 * unit), blur: 34 * unit, color: color(0, alpha))
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            draw()
            c.endTransparencyLayer()
            c.restoreGState()
        }
        raised(shadow: 0.35) {
            drawRing(c)
            // The thin light edge: the inner half of a stroke along the outline.
            let outline = ringOutline()
            c.saveGState()
            c.addPath(outline)
            c.clip()
            c.addPath(outline)
            c.setStrokeColor(color(0xFFFFFF, 0.34))
            c.setLineWidth(9)
            c.strokePath()
            c.restoreGState()
        }
        raised(shadow: 0.45) { drawOrb(c) }
        // At 16 pixels the rays are only noise.
        if pixels > 16 { drawStar(c) }
    }

    // MARK: Files

    static func png(width: Int, height: Int, draw: (CGContext) -> Void) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(c)
        guard let image = c.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Build step: writes the layer PNG files and the AppIcon.iconset PNG files into `dir`, with previews
    /// of the menu bar icon.
    static func renderAll(to dir: URL) throws {
        let iconset = dir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
        try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
                let pixels = points * scale
                try png(width: pixels, height: pixels) { drawAppIcon($0, pixels: pixels) }?
                    .write(to: iconset.appendingPathComponent(name))
            }
        }
        for layer in layers {
            try png(width: 1024, height: 1024, draw: layer.draw)?
                .write(to: dir.appendingPathComponent("\(layer.name).png"))
        }
        // Previews, only to look at.
        let states: [(String, MenuBarIcon.State)] = [
            ("0", .percent(0)), ("25", .percent(25)), ("50", .percent(50)), ("75", .percent(75)), ("92", .percent(92)),
            ("reached", .reached), ("resting", .resting),
        ]
        for (name, state) in states {
            let mark = MenuBarIcon.image(state)
            for (suffix, scale) in [("@2x", 2), ("-big", 8)] {
                let width = Int(mark.size.width) * scale, height = Int(mark.size.height) * scale
                try png(width: width, height: height) { c in
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
                    mark.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
                    NSGraphicsContext.restoreGraphicsState()
                }?.write(to: dir.appendingPathComponent("menubar-\(name)\(suffix).png"))
            }
        }
    }
}
