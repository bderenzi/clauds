import SwiftUI

/// The settings that change how Clauds switches.
struct SettingsCard: View {
    let mode: AutoSwitch.Mode
    let modeDisabled: Bool
    let onMode: (AutoSwitch.Mode) -> Void
    /// The percent of the 5-hour limit at which sessions pause.
    let stop: Int
    let onStop: (Int) -> Void
    let sideBySide: Binding<Bool>
    let shared: Binding<Bool>
    /// The two toggles and the limit.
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
            row("gauge.with.dots.needle.67percent") {
                Text("Pause at").accessibilityHidden(true)
                Spacer()
                StopMenu(stop: stop, onStop: onStop)
                    .disabled(disabled)
                    .opacity(disabled ? 0.45 : 1)
            }
            // It works in each mode and in Side by Side: the plugin pauses sessions there too.
            .help("At this part of the 5-hour limit, Code sessions save their work and pause, and Clauds looks for the next account. Weekly limits: \(AutoSwitch.weeklyStop)%.")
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

/// The limit as a menu that shows the value.
private struct StopMenu: View {
    let stop: Int
    let onStop: (Int) -> Void

    @Environment(\.panelTheme) private var theme

    /// The choices, and the present value when a person wrote another one.
    private var choices: [Int] { Set(AutoSwitch.stopChoices + [stop]).sorted() }

    var body: some View {
        Menu {
            Picker("Pause at", selection: Binding(get: { stop }, set: onStop)) {
                ForEach(choices, id: \.self) { Text("\($0)%").tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Text("\(stop)%").monospacedDigit()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(theme.dim.color)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(theme.text.color)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(theme.track.color, in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Pause at")
        .accessibilityValue("\(stop) percent")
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
        let label = Text(value.title)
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
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
