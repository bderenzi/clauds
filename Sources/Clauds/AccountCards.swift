import SwiftUI

/// One account, as a card or a row shows it.
struct AccountInfo: Identifiable {
    var account: Account
    /// The index of its badge color.
    var color: Int
    var usage: Usage?
    /// The user's limit for the 5-hour window.
    var stop: Int
    var needsSignIn = false
    /// A live usage read is in progress for this account.
    var isLoading = false
    /// The last live read failed. A short text that says why, in plain words.
    var failure: String? = nil

    var id: UUID { account.id }
    var tint: RGB { PanelTheme.tint(color) }
    var badge: String { PanelFacts.badgeLabel(account.name) }
    var limits: [Usage.Limit] { usage?.limits ?? [] }
    var email: String? {
        guard let email = account.email, !email.isEmpty, email != account.name else { return nil }
        return email
    }
    var note: PanelFacts.UsageNote? {
        PanelFacts.note(usage: usage, isLoading: isLoading, failure: failure, needsSignIn: needsSignIn)
    }
    /// The user can do something about it, or wait for the next try.
    var hasProblem: Bool {
        switch note {
        case .failed, .signIn: return true
        default: return false
        }
    }
}

/// The … button of an account.
private struct AccountMenu<Items: View>: View {
    let name: String
    var width: CGFloat = 28
    @ViewBuilder var items: Items

    @Environment(\.panelTheme) private var theme

    var body: some View {
        Menu { items } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.dim.color)
                .frame(width: width, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Actions for \(name)")
    }
}

/// Loading, a problem, or where old numbers come from.
private struct UsageNoteView: View {
    let note: PanelFacts.UsageNote

    @Environment(\.panelTheme) private var theme

    var body: some View {
        switch note {
        case .loading:
            busy(.small)
        case .loadingOld:
            busy(.mini)
        case .failed(let title, let detail):
            Notice(icon: "wifi.exclamationmark", tint: .orange, title: title, detail: detail)
        case .signIn(let detail):
            Notice(icon: "person.crop.circle.badge.exclamationmark", tint: .blue,
                   title: "Sign in for live usage", detail: detail)
        case .fromFile, .noNumbers:
            line
        }
    }

    private var line: some View {
        Text(note.texts[0])
            .font(.system(size: 10.5))
            .foregroundStyle(theme.dim.color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func busy(_ size: ControlSize) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(size)
            line
        }
    }
}

/// The card of the current account, or in Side by Side of an account with an open Claude copy.
struct HeroCard<MenuItems: View>: View {
    let info: AccountInfo
    /// "In use now" or "Open now".
    let status: String
    /// Smaller, for Side by Side.
    var compact = false
    var suggestion: AutoSwitch.Suggestion? = nil
    /// The account that the suggestion names.
    var next: AccountInfo? = nil
    let now: Date
    let disabled: Bool
    let onSelect: () -> Void
    let onSwitch: (Account) -> Void
    @ViewBuilder var menuItems: MenuItems

    @Environment(\.panelTheme) private var theme

    /// The fullest limit, when it is high.
    private var level: PanelFacts.Level {
        info.limits.map { PanelFacts.level(of: $0, stop: info.stop, now: now) }.max() ?? .normal
    }

    var body: some View {
        VStack(spacing: compact ? 10 : 14) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                    header
                    meters
                    if let note = info.note { UsageNoteView(note: note) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
            .disabled(disabled)
            .accessibilityLabel(PanelFacts.spoken(
                name: info.account.name, email: info.email,
                status: [status, PanelFacts.levelWord(level)].compactMap { $0 } + (info.note?.texts ?? []),
                usage: info.usage, now: now))
            .overlay(alignment: .topTrailing) {
                AccountMenu(name: info.account.name) { menuItems }
                    .padding(.top, compact ? 2 : 6)
            }
            if let suggestion, let next {
                NextCapsule(suggestion: suggestion, info: next, now: now, disabled: disabled, onSwitch: onSwitch)
            }
        }
        .padding(compact ? 12 : 16)
        .background(background)
        .contextMenu { menuItems }
    }

    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let wash = theme.wash(info.tint)
        let edge = theme.solidLines ? [theme.line.color, theme.line.color]
                                    : [info.tint.opacity(0.55).color, theme.line.color]
        return shape.fill(theme.card.color)
            .overlay(shape.fill(LinearGradient(
                colors: [wash.opacity(theme.cardTintOpacity).color, wash.opacity(theme.noTint ? 0 : 0.02).color],
                startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(shape.strokeBorder(LinearGradient(colors: edge, startPoint: .topLeading, endPoint: .bottomTrailing),
                                        lineWidth: 1))
    }

    private var header: some View {
        HStack(spacing: 11) {
            Badge(label: info.badge, tint: info.tint, size: compact ? 32 : 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.account.name)
                    .font(.system(size: compact ? 15 : 17, weight: .semibold))
                    .lineLimit(1)
                if let email = info.email {
                    Text(email)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.dim.color)
                        .lineLimit(1)
                }
                HStack(spacing: 5) {
                    Circle().fill(.green).frame(width: 6, height: 6)
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.dim.color)
                    if let word = PanelFacts.levelWord(level) {
                        Text("· \(word)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.levelText(level).color)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        // The room of the … button.
        .padding(.trailing, 34)
    }

    @ViewBuilder private var meters: some View {
        let fiveHour = info.limits.first(where: AutoSwitch.isFiveHour)
        let weekly = info.limits.filter { !AutoSwitch.isFiveHour($0) }
        if !info.limits.isEmpty {
            HStack(spacing: compact ? 14 : 20) {
                if let fiveHour { ring(fiveHour) }
                if !weekly.isEmpty {
                    VStack(spacing: compact ? 9 : 15) {
                        ForEach(weekly) { meter($0) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func ring(_ limit: Usage.Limit) -> some View {
        let percent = limit.currentPercent(at: now)
        return VStack(spacing: compact ? 4 : 9) {
            Ring(percent: percent, color: theme.bar(PanelFacts.level(of: limit, stop: info.stop, now: now), tint: info.tint),
                 size: compact ? 72 : 104, lineWidth: compact ? 7 : 10)
            if let reset = PanelFacts.resetText(limit, now: now) {
                Text(reset)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.dim.color)
            }
        }
        .help(limit.tip)
    }

    private func meter(_ limit: Usage.Limit) -> some View {
        let percent = limit.currentPercent(at: now)
        let level = PanelFacts.level(of: limit, stop: info.stop, now: now)
        let reset = PanelFacts.resetText(limit, now: now).map {
            Text($0).font(.system(size: 10.5)).foregroundStyle(theme.dim.color)
        }
        return VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(PanelFacts.barTitle(limit.label)).font(.system(size: 12, weight: .medium))
                if compact { reset }
                Spacer(minLength: 0)
                Text("\(percent)%")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.levelText(level).color)
            }
            .lineLimit(1)
            Bar(percent: percent, color: theme.bar(level, tint: info.tint), height: compact ? 5 : 6)
            if !compact { reset }
        }
        .help(limit.tip)
    }
}

/// The account that comes next, below the current account.
private struct NextCapsule: View {
    let suggestion: AutoSwitch.Suggestion
    let info: AccountInfo
    let now: Date
    let disabled: Bool
    let onSwitch: (Account) -> Void

    @Environment(\.panelTheme) private var theme
    @Environment(\.panelGlass) private var glass

    private var isReady: Bool {
        if case .ready = suggestion { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.dim.color)
                    .accessibilityHidden(true)
                Text(isReady ? "Next" : "First back")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.dim.color)
                Badge(label: info.badge, tint: info.tint, size: 20)
                Text(info.account.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            switch suggestion {
            case .ready(let account):
                Button { onSwitch(account) } label: {
                    Text("Switch")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 5.5)
                        .glassCapsule(fill: theme.button(info.tint).color, tint: theme.button(info.tint).color,
                                      glass: glass)
                }
                .buttonStyle(PaleButtonStyle())
                .disabled(disabled)
                .fixedSize()
                .accessibilityLabel("Switch to \(account.name)")
            case .firstBack(_, let date):
                Text(PanelFacts.backText(date, now: now))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.levelText(
                        PanelFacts.state(of: info.usage, stop: info.stop, now: now)?.level ?? .high).color)
                    .padding(.trailing, 7)
                    .fixedSize()
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(minHeight: 37)
        .background(theme.well.color, in: Capsule())
        .help(isReady ? "Has room now, and its unused weekly limit would be lost first."
                      // Accounts without new numbers are left out, and can have room.
                      : "Of the accounts with live numbers, no other one has room now. This one is back first.")
    }
}

/// The other accounts, one line each, with a column for each limit.
struct OtherAccountsCard<MenuItems: View>: View {
    /// This many rows show without a scroll.
    private static var rowsShown: Int { 6 }

    let infos: [AccountInfo]
    let now: Date
    let disabled: Bool
    /// True: the list can be lower than its rows, and then it scrolls.
    let fitsScreen: Bool
    /// True: the … buttons stay in sight, for a user who moves with the keyboard.
    let showsMenus: Bool
    let onSelect: (Account) -> Void
    @ViewBuilder var menuItems: (Account) -> MenuItems

    @Environment(\.panelTheme) private var theme

    var body: some View {
        let columns = PanelFacts.columns(infos.map(\.usage))
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Other accounts")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                ForEach(columns, id: \.label) { column in
                    Text(column.title)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.dim.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: AccountRow<MenuItems>.columnWidth)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 11)
            .padding(.bottom, 3)
            if fitsScreen || infos.count > Self.rowsShown {
                ScrollingRows(more: infos.count > Self.rowsShown ? 24 : 0) {
                    rows(infos.prefix(Self.rowsShown), columns).hidden()
                    ScrollView { VStack(spacing: 0) { rows(infos[...], columns) } }
                        // A bar that always shows takes width, and the numbers leave their column titles.
                        .scrollIndicators(.never)
                        .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                rows(infos[...], columns)
            }
        }
        .padding(.bottom, 4)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .panelCard(theme)
    }

    private func rows(_ list: ArraySlice<AccountInfo>, _ columns: [PanelFacts.Column]) -> some View {
        ForEach(list) { info in
            AccountRow(info: info, columns: columns, now: now, disabled: disabled, showsMenu: showsMenus,
                       onSelect: { onSelect(info.account) }) {
                menuItems(info.account)
            }
        }
    }
}

/// One account of the list. A click on the row selects the account.
private struct AccountRow<MenuItems: View>: View {
    static var columnWidth: CGFloat { 44 }

    let info: AccountInfo
    let columns: [PanelFacts.Column]
    let now: Date
    let disabled: Bool
    let showsMenu: Bool
    let onSelect: () -> Void
    @ViewBuilder var menuItems: MenuItems

    @Environment(\.panelTheme) private var theme
    @State private var hovering = false
    @FocusState private var menuFocused: Bool

    private static var menuWidth: CGFloat { 22 }

    private var menuShows: Bool { hovering || menuFocused || showsMenu || info.hasProblem }

    var body: some View {
        let state = PanelFacts.state(of: info.usage, stop: info.stop, now: now)
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Badge(label: info.badge, tint: info.tint, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.account.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        stateLine(state)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // The room of the … button, only while it shows: a long name is cut less without it.
                    if menuShows { Color.clear.frame(width: Self.menuWidth, height: 1) }
                    ForEach(columns, id: \.label) { cell($0) }
                }
                // "Loading" and "no numbers" stand in the line under the name.
                if let note = info.note, note != .loading, note != .noNumbers {
                    UsageNoteView(note: note).padding(.leading, 40)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardButtonStyle())
        .disabled(disabled)
        .help(tip)
        .accessibilityLabel(PanelFacts.spoken(
            name: info.account.name, email: info.email,
            status: [state?.text].compactMap { $0 } + (info.note?.texts ?? []),
            usage: info.usage, now: now))
        .accessibilityActions { menuItems }
        .overlay(alignment: .topTrailing) {
            AccountMenu(name: info.account.name, width: Self.menuWidth) { menuItems }
                .focused($menuFocused)
                .opacity(menuShows ? 1 : 0)
                .padding(.top, 9)
                .padding(.trailing, 12 + CGFloat(columns.count) * (Self.columnWidth + 10))
        }
        .background(hovering && !disabled ? theme.text.opacity(0.05).color : .clear)
        .onHover { hovering = $0 }
        .contextMenu { menuItems }
    }

    /// The full name, the email and all limits, also the ones that have no column.
    private var tip: String {
        ([info.account.name, info.email].compactMap { $0 } + info.limits.map(\.tip)).joined(separator: "\n")
    }

    @ViewBuilder private func stateLine(_ state: PanelFacts.AccountState?) -> some View {
        if let state {
            Text(state.text)
                .font(.system(size: 10.5))
                .foregroundStyle((state.level == .normal ? theme.dim : theme.levelText(state.level)).color)
                .lineLimit(1)
        } else if info.note == .loading || info.note == .noNumbers {
            UsageNoteView(note: info.note ?? .noNumbers)
        }
    }

    private func cell(_ column: PanelFacts.Column) -> some View {
        let limit = info.limits.first { $0.label == column.label }
        let percent = limit?.currentPercent(at: now)
        let level = limit.map { PanelFacts.level(of: $0, stop: info.stop, now: now) } ?? .normal
        return VStack(spacing: 5) {
            Text(percent.map { "\($0)%" } ?? "–")
                .font(.system(size: 12.5, weight: level == .normal ? .medium : .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle((percent ?? 0 == 0 ? theme.dim : theme.levelText(level)).color)
                .lineLimit(1)
            Bar(percent: percent ?? 0, color: theme.bar(level, tint: info.tint), height: 4)
        }
        .frame(width: Self.columnWidth)
        .help(limit?.tip ?? "")
    }
}
