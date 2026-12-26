import SwiftUI

/// The settings that change how Clauds switches.
struct SettingsCard: View {
    let mode: AutoSwitch.Mode
    let modeDisabled: Bool
    let onMode: (AutoSwitch.Mode) -> Void
    let sideBySide: Binding<Bool>
    let shared: Binding<Bool>
    /// The two toggles.
    let disabled: Bool

    @Environment(\.panelTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            row("arrow.triangle.2.circlepath") {
                Text("Near a limit").accessibilityHidden(true)
                Spacer()
                ModeControl(mode: mode, onMode: onMode)
                    .disabled(modeDisabled)
                    .opacity(modeDisabled ? 0.45 : 1)
            }
            divider
            row("rectangle.split.2x1") {
                Text("Side by Side").accessibilityHidden(true)
                Spacer()
                toggle("Side by Side", sideBySide)
            }
            divider
            row("link") {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Share Code sessions")
                    if sideBySide.wrappedValue {
                        Text("Risky in Side by Side")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.dim.color)
                    }
                }
                .accessibilityHidden(true)
                Spacer()
                toggle("Share Code sessions", shared)
                    .accessibilityHint(sideBySide.wrappedValue ? "Risky in Side by Side" : "")
            }
        }
        .panelCard(theme)
    }

    private func row<Content: View>(_ icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(theme.dim.color)
                .frame(width: 20)
                .accessibilityHidden(true)
            content()
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(minHeight: 38)
    }

    private var divider: some View {
        Rectangle().fill(theme.line.color).frame(height: 1).padding(.leading, 42)
    }

    private func toggle(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(disabled)
    }
}

/// Off, Ask, Always. The selected segment comes from `mode` only, so that a no to a question leaves it.
private struct ModeControl: View {
    let mode: AutoSwitch.Mode
    let onMode: (AutoSwitch.Mode) -> Void

    @Environment(\.panelTheme) private var theme
    @Environment(\.panelGlass) private var glass

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AutoSwitch.Mode.allCases) { segment($0) }
        }
        .padding(2)
        .background(theme.track.color, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Near a limit")
    }

    private func segment(_ value: AutoSwitch.Mode) -> some View {
        let selected = value == mode
        let title: String
        switch value {
        case .off: title = "Off"
        case .ask: title = "Ask"
        case .auto: title = "Always"
        }
        let label = Text(title)
            .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
            .foregroundStyle((selected ? theme.text : theme.dim).color)
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .contentShape(Capsule())
        // The same mode again would ask its question again.
        return Button { if !selected { onMode(value) } } label: {
            if selected {
                label.glassCapsule(fill: theme.pill.color, glass: glass)
            } else {
                label
            }
        }
        .buttonStyle(CardButtonStyle())
        .help(value.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
