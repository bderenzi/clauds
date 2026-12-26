import SwiftUI

/// The number or first letter of an account on its color.
struct Badge: View {
    let label: String
    let tint: RGB
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
        shape
            .fill(LinearGradient(colors: [tint.color, tint.mixed(.black, 0.32).color],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(.white.opacity(0.28), lineWidth: 0.75))
            .overlay(
                Text(label)
                    .font(.system(size: size * 0.52, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A limit as a line. `color` is the level color.
struct Bar: View {
    let percent: Int
    let color: RGB
    var height: CGFloat = 5

    @Environment(\.panelTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.track.color)
                Capsule()
                    .fill(LinearGradient(colors: [color.opacity(0.75).color, color.color],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: percent > 0 ? max(height, proxy.size.width * CGFloat(min(percent, 100)) / 100) : 0)
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.5), value: percent)
        }
        .frame(height: height)
    }
}

/// The 5-hour limit as a ring with its percent in the middle.
struct Ring: View {
    let percent: Int
    let color: RGB
    var size: CGFloat = 104
    var lineWidth: CGFloat = 10

    @Environment(\.panelTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = min(percent, 100)
        ZStack {
            Circle().stroke(theme.track.color, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(shown) / 100)
                .stroke(AngularGradient(colors: [color.opacity(0.55).color, color.color], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(3.6 * Double(shown))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(theme.dark ? 0.55 : 0.25).color, radius: 7)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(percent)")
                        .font(.system(size: size * 0.31, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("%")
                        .font(.system(size: size * 0.135, weight: .semibold, design: .rounded))
                        .foregroundStyle(theme.dim.color)
                }
                Text("of 5 hours")
                    .font(.system(size: size > 90 ? 10 : 9, weight: .medium))
                    .foregroundStyle(theme.dim.color)
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.5), value: percent)
        .frame(width: size, height: size)
        .padding(lineWidth / 2)
    }
}

/// A small, soft colored box with an icon: a problem that is not an alarm.
struct Notice: View {
    let icon: String
    let tint: Color
    let title: String
    var detail: String? = nil
    /// Small buttons below the text.
    var actions: [(title: String, run: () -> Void)] = []

    @Environment(\.panelTheme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(theme.dim.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !actions.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(actions, id: \.title) { action in Button(action.title, action: action.run) }
                    }
                    .controlSize(.small)
                    .padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// A button whose label draws itself. It keeps its colors when it is disabled: its numbers must stay
/// readable while Clauds switches.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The same, and pale when it is disabled: for a button that is only a button.
struct PaleButtonStyle: ButtonStyle {
    private struct Label: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label.opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
        }
    }

    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }
}

extension View {
    /// The rounded card of the panel.
    func panelCard(_ theme: PanelTheme) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return background(theme.card.color, in: shape)
            .overlay(shape.strokeBorder(theme.line.color).allowsHitTesting(false))
    }

    /// Liquid Glass on macOS 26 and later. Before that, and where `glass` is false, a filled capsule.
    @ViewBuilder func glassCapsule(fill: Color, tint: Color? = nil, glass: Bool) -> some View {
        // The compiler test keeps the build of older Xcode versions, which do not know Liquid Glass.
        #if compiler(>=6.2)
        if glass, #available(macOS 26, *) {
            glassEffect(tint.map { Glass.regular.tint($0).interactive() } ?? Glass.regular.interactive(), in: Capsule())
        } else {
            background(fill, in: Capsule())
        }
        #else
        background(fill, in: Capsule())
        #endif
    }
}

/// The color of the panel: the background, and a glow with the color of the current account.
struct PanelBackground: View {
    /// Nil: no account card, so no glow.
    let color: Int?

    @Environment(\.panelTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            theme.background.color
            if let color, theme.glowOpacity > 0 {
                let wash = theme.wash(PanelTheme.tint(color))
                RadialGradient(colors: [wash.opacity(theme.glowOpacity).color, wash.opacity(0).color],
                               center: UnitPoint(x: 0.15, y: 0), startRadius: 0, endRadius: PanelTheme.glowRadius)
                    .id(color)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: color)
    }
}

/// The column of the panel. When it is taller than `limit`, the views marked `GivesWay` get less height.
struct FitColumn: Layout {
    struct GivesWay: LayoutValueKey {
        static let defaultValue = false
    }

    var spacing: CGFloat
    var limit: CGFloat?

    private func heights(width: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        var heights = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }
        guard let limit else { return heights }
        var excess = total(heights) - limit
        for index in subviews.indices where subviews[index][GivesWay.self] && excess > 0 {
            // The view takes the height that suits it, down to its least one.
            // Half a point less, because it can take that much more than its room.
            let room = max(0, heights[index] - excess - 0.5)
            let height = min(heights[index], subviews[index].sizeThatFits(.init(width: width, height: room)).height)
            excess -= heights[index] - height
            heights[index] = height
        }
        return heights
    }

    private func total(_ heights: [CGFloat]) -> CGFloat {
        heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width,
               height: total(heights(width: proposal.width, subviews)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (subview, height) in zip(subviews, heights(width: bounds.width, subviews)) {
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: .init(width: bounds.width, height: height))
            y += height + spacing
        }
    }
}

/// The height of a list that scrolls. The last view is the scroll view, the ones before it are hidden copies
/// of the rows that show without a scroll. With less room, the list ends in the middle of a row, so that
/// nobody takes the part in sight for the whole list.
struct ScrollingRows: Layout {
    /// Added when there are more rows, so that a part of the next one shows.
    var more: CGFloat
    /// At least this many rows show, and half of the next one.
    private static let least = 2

    /// The highest list that fits in `room`. Nil: no limit.
    static func height(rows: [CGFloat], more: CGFloat, room: CGFloat?) -> CGFloat {
        let full = rows.reduce(0, +) + more
        // The layout rounds, so a height that it gave back still fits.
        guard let room, room < full - 0.5 else { return full }
        var above: CGFloat = 0, height = full
        for (index, row) in rows.enumerated() {
            let cut = above + row / 2
            if index == least || (index > least && cut <= room + 0.5) { height = cut }
            above += row
        }
        return height
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = subviews.dropLast().map {
            $0.sizeThatFits(.init(width: proposal.width, height: nil)).height
        }
        return CGSize(width: proposal.replacingUnspecifiedDimensions().width,
                      height: Self.height(rows: rows, more: more, room: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: .init(width: bounds.width, height: bounds.height))
        }
    }
}

/// The look of the menu bar panel: round corners, a thin edge, and a soft shadow.
///
/// The panel draws its own shadow. The shadow that macOS gives a window comes with a thin edge
/// line, so the window shadow is off, and the window is larger than the panel by `margin` on
/// each side to give the shadow room.
struct PanelChrome: ViewModifier {
    static let radius: CGFloat = 28
    /// Clear space around the panel for the shadow.
    static let margin: CGFloat = 44

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let theme = PanelTheme(dark: colorScheme == .dark, solidLines: contrast == .increased)
        content
            .clipShape(shape)
            .overlay(shape.strokeBorder(theme.edge.color).allowsHitTesting(false))
            .background(
                shape.fill(theme.background.color)
                    .shadow(color: .black.opacity(0.30), radius: 20, y: 10)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2))
            .padding(Self.margin)
    }
}
