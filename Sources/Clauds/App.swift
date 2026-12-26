import AppKit
import Combine
import ServiceManagement
import SwiftUI

@main
struct ClaudsApp {
    /// The app has no SwiftUI scene. A scene would give it a window (for example an empty Settings
    /// window). The menu bar icon and the panel come from PanelController.
    static func main() {
        let app = NSApplication.shared
        runHooks()
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.mainMenu = AppDelegate.mainMenu()
        app.run()
    }

    /// Command line hooks, then the checks before a normal start.
    private static func runHooks() {
        // Test hook: Clauds --link-sessions <claude data dir> <shared dir>
        // Every file and folder that this app makes is for this macOS user only.
        umask(0o077)
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "--render-panel" {
            MainActor.assumeIsolated { Self.renderPanel(to: URL(fileURLWithPath: args[2])) }
            exit(0)
        }
        // Docs: Clauds --render-demo <dir>. Pictures with fake accounts.
        if args.count == 3, args[1] == "--render-demo" {
            do { try MainActor.assumeIsolated { try Demo.renderAll(to: URL(fileURLWithPath: args[2])) }; exit(0) }
            catch { print("error: \(error)"); exit(1) }
        }
        // Check: Clauds --show-panel. Asks the running app to open its panel.
        if args.count == 2, args[1] == "--show-panel" {
            DistributedNotificationCenter.default().postNotificationName(
                PanelController.showRequest, object: nil, userInfo: nil, deliverImmediately: true)
            exit(0)
        }
        // Check: Clauds --login-item [on|off]. Prints the state of the login item.
        if args.count >= 2, args[1] == "--login-item" {
            if args.count == 3 {
                do {
                    if args[2] == "on" { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch { print("error: \(error)") }
            }
            print("status: \(SMAppService.mainApp.status.rawValue) (0 off, 1 on, 2 needs approval, 3 not found)")
            exit(0)
        }
        // Build step: Clauds --render-icons <dir>
        if args.count == 3, args[1] == "--render-icons" {
            do { try IconArt.renderAll(to: URL(fileURLWithPath: args[2])); exit(0) }
            catch { print("error: \(error)"); exit(1) }
        }
        // Test hook: Clauds --unlink-sessions <claude data dir> <shared dir> [account tag]
        if args.count >= 4, args[1] == "--unlink-sessions" {
            do {
                let n = try SessionLinker.unlink(claudeDir: URL(fileURLWithPath: args[2]),
                                                 sharedDir: URL(fileURLWithPath: args[3]),
                                                 accountTag: args.count > 4 ? args[4] : nil)
                print("unlinked \(n) folder(s)")
                exit(0)
            } catch { print("error: \(error)"); exit(1) }
        }
        if args.count >= 4, args[1] == "--link-sessions" {
            do {
                let n = try SessionLinker.link(claudeDir: URL(fileURLWithPath: args[2]),
                                               sharedDir: URL(fileURLWithPath: args[3]),
                                               accountTag: args.count > 4 ? args[4] : nil)
                print("linked \(n) folder(s)")
                exit(0)
            } catch {
                print("error: \(error)")
                exit(1)
            }
        }
        // Test hook: Clauds --migrate-check <application support dir> <claude data dir> [open]
        // Runs the move of the old data folder on a test tree. "open" acts as if Claude is open.
        if args.count >= 4, args[1] == "--migrate-check" {
            let used = Migration.supportFolder(in: URL(fileURLWithPath: args[2]), claudeDir: URL(fileURLWithPath: args[3]),
                                               claudeIsOpen: args.count > 4 && args[4] == "open")
            print("uses: \(used.lastPathComponent)")
            exit(0)
        }
        // Check: Clauds --rotation-check. Compares the auto-switch decision with the rule of 1.0.1 on simulated weeks.
        if args.count == 2, args[1] == "--rotation-check" {
            do { try RotationCheck.run(); exit(0) } catch { print("error: \(error)"); exit(1) }
        }
        // Check: Clauds --safe-switch-check. Runs the safe switch on temporary folders, a fake clock and fakes.
        if args.count == 2, args[1] == "--safe-switch-check" {
            Task { @MainActor in
                let failures = await SafeSwitchCheck.run()
                failures.forEach { print("FAILED: \($0)") }
                print(failures.isEmpty ? "ok" : "\(failures.count) failed")
                exit(failures.isEmpty ? 0 : 1)
            }
            // The event loop of the app, so that timers and views work as there. It never returns, so that
            // this hook can never go on to start the app.
            NSApplication.shared.run()
        }
        // Check: Clauds --sessions. Prints the state of each open Code session. It only reads.
        if args.count == 2, args[1] == "--sessions" {
            Self.printSessions()
            exit(0)
        }
        // Check: Clauds --auto-switch-check. Tests the auto-switch decision and the panel logic with fake numbers.
        if args.count == 2, args[1] == "--auto-switch-check" {
            let failures = AutoSwitch.selfCheck() + PanelCheck.selfCheck()
                + MainActor.assumeIsolated { MenuBarIcon.selfCheck() + PanelCheck.viewCheck() }
            failures.forEach { print("FAILED: \($0)") }
            print(failures.isEmpty ? "ok" : "\(failures.count) failed")
            exit(failures.isEmpty ? 0 : 1)
        }
        Self.quitIfAlreadyRunning()
    }

    /// The state and the first 8 characters of the id of each open session, and the counts.
    private static func printSessions() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // No AccountStore here: it moves folders.
        let dataDirs = ["Claude", "\(Migration.folderName)/Profiles", "\(Migration.oldFolderName)/Profiles"]
            .map { appSupport.appendingPathComponent($0, isDirectory: true) }
        let reader = SessionWatch.Reader(
            claudeHome: fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true),
            dataDirs: dataDirs)
        guard let sessions = reader.read() else {
            print("unknown: the session folder or the process list cannot be read")
            return
        }
        for session in sessions {
            print("\(session.sessionId.map { String($0.prefix(8)) } ?? "--------") \(session.notReady?.word ?? "ready")")
        }
        let ready = sessions.filter { $0.notReady == nil }.count
        print("open: \(sessions.count)  ready: \(ready)  not ready: \(sessions.count - ready)")
    }

    /// Build check: Clauds --render-panel <png>. Draws the panel with the real accounts.
    @MainActor static func renderPanel(to url: URL) {
        let store = AccountStore()
        store.refreshUsage()
        store.usePreviewUsage(LiveUsage.savedAnswers(in: store.supportDir.appendingPathComponent("usage-debug.json")))
        let host = NSHostingView(rootView: MenuContent(store: store, savesColors: false))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Only one Clauds can run. Two at the same time could move the same files.
    static func quitIfAlreadyRunning() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != me }
        if !others.isEmpty { exit(0) }
    }

}

struct MenuContent: View {
    static let width: CGFloat = 380

    @ObservedObject var store: AccountStore
    /// The height that the panel can use below the menu bar. Nil: no limit (the pictures and the checks).
    var maxHeight: CGFloat? = nil
    /// False for a picture: it must not change the preferences.
    var savesColors = true
    @ObservedObject private var updates = Updates.shared
    @State private var startsAtLogin = LoginItem.isOn
    /// The time of the texts such as "Resets in 2h 10m".
    @State private var now = Date()
    @State private var savedColors: [PanelFacts.BadgeColor]?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.panelSolidLines) private var solidLines
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let usageTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    /// A card on top: the current account, or in Side by Side each account that has a Claude copy open.
    private func isPrimary(_ account: Account) -> Bool {
        store.sideBySide ? store.runningIDs.contains(account.id) : account.id == store.activeID
    }

    /// One switch at a time.
    private var switchDisabled: Bool { store.isSwitching || store.switchStatus != nil }

    var body: some View {
        let theme = PanelTheme(dark: colorScheme == .dark, solidLines: solidLines || contrast == .increased,
                               noTint: reduceTransparency)
        // The pictures neither read nor keep colors.
        let colors = PanelFacts.badgeColors(store.accounts.map(\.id),
                                            saved: savedColors ?? (store.isDemo ? [] : BadgeColorStore.read()))
        let infos = store.accounts.map { account in
            info(account, color: colors.first { $0.id == account.id }?.color ?? 0)
        }
        // The glow has the color of the current account, and only with a card of an account.
        let glow = infos.contains { isPrimary($0.account) } ? infos.first { $0.id == store.activeID }?.color : nil

        fitted(column(infos, theme))
            .frame(width: Self.width)
            .foregroundStyle(theme.text.color)
            .background(PanelBackground(color: glow))
            .environment(\.panelTheme, theme)
            .onChange(of: colors, initial: true) { _, new in
                guard !new.isEmpty else { return }
                savedColors = new
                if savesColors, !store.isDemo { BadgeColorStore.write(new) }
            }
            .onAppear {
                now = Date()
                store.refreshUsage()
                startsAtLogin = LoginItem.isOn
                updates.refresh()
                store.refreshRunning()
            }
            .onReceive(usageTimer) { time in
                now = time
                store.refreshUsage()
            }
            .onDisappear { store.clearAutoSwitchNote() }
    }

    /// With less room than the panel needs, first the list scrolls, and then the whole panel.
    @ViewBuilder private func fitted(_ column: some View) -> some View {
        if let maxHeight {
            ScrollView { column }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: maxHeight)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            column
        }
    }

    private func column(_ infos: [AccountInfo], _ theme: PanelTheme) -> some View {
        let spacing: CGFloat = 12
        return FitColumn(spacing: spacing, limit: maxHeight.map { $0 - 2 * spacing }) {
            notices
            if infos.isEmpty {
                welcome(theme)
            } else {
                accounts(infos, theme)
            }
            footer(theme)
        }
        .padding(spacing)
    }

    @ViewBuilder private var notices: some View {
        if let version = updates.pendingVersion {
            Button { updates.checkNow() } label: {
                Notice(icon: "arrow.down.circle.fill", tint: .green,
                       title: "Version \(version) is ready",
                       detail: "Click to see what is new and to install it.")
            }
            .buttonStyle(CardButtonStyle())
        }
        if let status = store.switchStatus {
            switch status.stage {
            case .asking:
                // The accounts are disabled now, and the question can be out of sight.
                Notice(icon: "questionmark.bubble", tint: .blue, title: "Clauds has a question for you",
                       actions: [("Show", { QuestionWindow.bringToFront() })])
            case .waiting:
                Notice(icon: "hourglass", tint: .blue, title: status.title, detail: status.detail,
                       actions: [("Switch Now", { store.switchWithoutWaiting() }),
                                 ("Cancel", { store.cancelSwitch() })])
            case .switching:
                EmptyView()
            }
        }
        if let note = store.autoSwitchNote {
            Notice(icon: "arrow.triangle.2.circlepath", tint: .blue, title: note.title, detail: note.detail)
        }
    }

    /// The panel before the first account.
    private func welcome(_ theme: PanelTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No accounts yet").font(.headline)
            Text("Save the login that the Claude app has now. Then add your other accounts.")
                .font(.caption).foregroundStyle(theme.dim.color)
                .fixedSize(horizontal: false, vertical: true)
            Button("Save Current Claude Login as Account…") { adoptCurrent() }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(theme)
    }

    @ViewBuilder private func accounts(_ infos: [AccountInfo], _ theme: PanelTheme) -> some View {
        if store.activeID == nil {
            Button("Save Current Claude Login as Account…") { adoptCurrent() }
                .disabled(store.isMoving)
        }
        let suggestion = PanelFacts.shown(
            AutoSwitch.suggestion(
                accounts: store.accounts, activeID: store.activeID, usage: store.usage, stop: store.stop, now: now,
                withoutData: store.accountsWithoutData, sideBySide: store.sideBySide),
            others: store.accounts.filter { $0.id != store.activeID }.map { store.usage[$0.id] }, stop: store.stop,
            now: now)
        let next = named(by: suggestion, infos)
        ForEach(infos.filter { isPrimary($0.account) }) { info in
            HeroCard(info: info, status: store.sideBySide ? "Open now" : "In use now", compact: store.sideBySide,
                     suggestion: suggestion, next: next, now: now, disabled: switchDisabled,
                     onSelect: { select(info.account) }, onSwitch: { switchTo($0) }) {
                accountMenu(info.account)
            }
        }
        let others = infos.filter { !isPrimary($0.account) }
        if !others.isEmpty {
            OtherAccountsCard(infos: others, now: now, disabled: switchDisabled, fitsScreen: maxHeight != nil,
                              showsMenus: NSApplication.shared.isFullKeyboardAccessEnabled,
                              onSelect: { select($0) }) { accountMenu($0) }
                .layoutValue(key: FitColumn.GivesWay.self, value: true)
        }
        let resets = PanelFacts.weekResets(store.accounts, usage: store.usage, now: now)
        if resets.count >= 2 {
            WeekCard(resets: resets, infos: infos, now: now)
        }
        SettingsCard(
            mode: store.autoSwitch,
            modeDisabled: store.sideBySide || store.accounts.count < 2 || store.isMoving,
            onMode: { setAutoSwitch($0) },
            stop: store.stop,
            onStop: { store.setStop($0) },
            sideBySide: Binding(get: { store.sideBySide }, set: { setSideBySide($0) }),
            shared: Binding(get: { store.sessionsAreShared }, set: { setShareSessions($0) }),
            disabled: store.isMoving)
    }

    /// The account that the suggestion names.
    private func named(by suggestion: AutoSwitch.Suggestion?, _ infos: [AccountInfo]) -> AccountInfo? {
        switch suggestion {
        case .ready(let account), .firstBack(let account, _): return infos.first { $0.id == account.id }
        case nil: return nil
        }
    }

    private func footer(_ theme: PanelTheme) -> some View {
        HStack {
            if !store.accounts.isEmpty {
                Button { addAccount() } label: {
                    Label("Add account", systemImage: "plus")
                        .font(.system(size: 12.5, weight: .medium))
                        .contentShape(Rectangle())
                }
                .buttonStyle(CardButtonStyle())
            }
            Spacer()
            if store.isMoving { ProgressView().controlSize(.small) }
            Menu {
                if store.sessionsAreShared {
                    Button("Share Code Sessions Now (Restarts Claude)") { syncSessions() }
                        .disabled(store.isMoving)
                }
                Toggle("Start at Login", isOn: Binding(
                    get: { startsAtLogin },
                    set: { on in
                        if let error = LoginItem.set(on) { Prompt.error(error) }
                        startsAtLogin = LoginItem.isOn
                    }))
                Button("Work Log Plugin…") { store.plugin.openByHand() }
                if updates.isAvailable {
                    Button("Check for Updates…") { updates.checkNow() }
                    Toggle("Check for Updates Automatically", isOn: $updates.checksAutomatically)
                    Divider()
                }
                Button("Show Saved Accounts in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.profilesDir])
                }
                Button("Open Claude") { store.openClaude() }
                    .disabled(store.isMoving)
                Divider()
                Button("About Clauds") { About.show() }
                // From the run loop: a delayed quit from the main queue would stop the switch that it waits for.
                Button("Quit Clauds") { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.dim.color)
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
        }
        .foregroundStyle(theme.dim.color)
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
    }

    func info(_ account: Account, color: Int) -> AccountInfo {
        AccountInfo(account: account, color: color, usage: store.usage[account.id], stop: store.stop,
                    needsSignIn: store.liveState[account.id] == .needsSignIn,
                    isLoading: store.loadingIDs.contains(account.id),
                    failure: store.liveState[account.id]?.failureText)
    }

    @ViewBuilder private func accountMenu(_ account: Account) -> some View {
        if let state = store.liveState[account.id], state != .ok {
            if state != .needsSignIn {
                Button("Load Usage Again") { store.refreshLiveUsage(force: true) }
            }
            Button("Sign In for Live Usage…") { signInForUsage(account) }
            Divider()
        }
        Button("Open Chats in Window") { ChatWindows.shared.open(account) }
        Button("New Chat in Window") { ChatWindows.shared.open(account, path: "/new") }
        Divider()
        Button("Rename…") { rename(account) }
        Button("Set Email…") { setEmail(account) }
        Button("Move Up") { store.move(account, by: -1) }
        Button("Move Down") { store.move(account, by: 1) }
        Divider()
        Button("Remove…") { remove(account) }
            .disabled(account.id == store.activeID || store.isMoving)
    }

    // MARK: Actions

    private func adoptCurrent() {
        guard let name = Prompt.text(
            title: "Name this account",
            message: "Clauds saves the login that the Claude app has now. Use a name you know, for example your email.",
            defaultValue: "")
        else { return }
        store.adoptCurrentLogin(name: name)
    }

    private func addAccount() {
        guard let name = Prompt.text(
            title: "Add account",
            message: "A sign-in window opens next. Sign in to this account there. The window closes by itself when the login is good. "
                + (store.sideBySide
                    ? "Then Claude opens for this account: sign in there one time too."
                    : "Then click the account in the list. Claude opens again for it: sign in there one time too."),
            defaultValue: "")
        else { return }
        let account = store.addAccount(name: name)
        // In Side by Side, the account's own Claude copy opens after the usage sign-in.
        // Without Side by Side, a switch quits Claude, so you start that yourself.
        signInForUsage(account, thenOpenClaude: store.sideBySide)
    }

    /// Sign-in window for live usage. It closes by itself when the login is good.
    private func signInForUsage(_ account: Account, thenOpenClaude: Bool = false) {
        ChatWindows.shared.openForSignIn(account) {
            store.refreshLiveUsage(force: true)
            if thenOpenClaude { show(account) }
        }
    }

    private func rename(_ account: Account) {
        guard let name = Prompt.text(title: "Rename account", message: "", defaultValue: account.name) else { return }
        store.rename(account, to: name)
    }

    private func setEmail(_ account: Account) {
        guard let email = Prompt.text(
            title: "Email for \(account.name)",
            message: "Only shown in the panel, under the account name.",
            defaultValue: account.email ?? "")
        else { return }
        store.setEmail(account, to: email)
    }

    private func remove(_ account: Account) {
        guard Prompt.confirm(
            title: "Remove \(account.name)?",
            message: "Its saved Claude app data goes to the Trash. Its chat window login is deleted. You can sign in again later.",
            button: "Remove")
        else { return }
        do {
            try store.remove(account)
            ChatWindows.shared.forget(account)
            LiveUsage.shared.forget(account)
        } catch {
            Prompt.error(error)
        }
    }

    private func show(_ account: Account) {
        Prompt.attempt { try await store.showSideBySide(account) }
    }

    /// A click on a card or a row.
    private func select(_ account: Account) {
        if store.sideBySide { show(account) } else { switchTo(account) }
    }

    private func setSideBySide(_ on: Bool) {
        if store.isClaudeRunning {
            let message = on
                ? (store.shareInSideBySide
                    ? "All Claude copies quit, and the main one opens again. Running Code sessions stop. Code sessions stay shared, because you turned on \"Share Code sessions\" in Side by Side before. That is risky: turn it off if you do not want it."
                    : "All Claude copies quit, and the main one opens again. Running Code sessions stop. For safety, each account then gets its own separate copy of the Code sessions.")
                : "All Claude copies quit, and the main one opens again. Running Code sessions stop. Code session sharing turns on again. For each session, the newer version is kept."
            guard Prompt.confirm(
                title: on ? "Turn on Side by Side?" : "Turn off Side by Side?",
                message: message,
                button: "Restart Claude")
            else { return }
        }
        Prompt.attempt { try await store.setSideBySide(on) }
    }

    private func setShareSessions(_ on: Bool) {
        if store.sideBySide && on {
            // Always shown, also when Claude is closed: this setting can damage sessions.
            guard Prompt.confirm(
                title: "Share Code sessions in Side by Side?",
                message: "This is not safe. With this on, all open Claude copies write the same session files.\n\nWhat can go wrong:\n• If the same session is open in two accounts, it can lose messages, split in two, or go back to an old state.\n• A session that you archive or rename in one copy can come back or change in a different copy.\n• A new session can stay hidden in the other copies until they restart.\n• The app cannot know which account made a new session. It gives new sessions to the main account.\n\nRule to stay safe: work on one session in one account at a time.\n\nAll Claude copies quit now, and the main one opens again. Running Code sessions stop.",
                button: "Share Anyway",
                warning: true)
            else { return }
            Prompt.attempt { try await store.setShareSessions(true) }
            return
        }
        store.selectShareSessions(on) { Prompt.confirm($0) }
    }

    private func setAutoSwitch(_ mode: AutoSwitch.Mode) {
        store.selectAutoSwitch(mode) { Prompt.confirm($0) }
    }

    private func syncSessions() {
        if store.isClaudeRunning {
            guard Prompt.confirm(
                title: "Share Code sessions now?",
                message: "All Claude copies quit, and the main one opens again. Then every account uses the same Code sessions. Running Code sessions stop.",
                button: "Restart Claude")
            else { return }
        }
        Prompt.attempt { try await store.syncSessionsNow() }
    }

    private func switchTo(_ account: Account) {
        guard account.id != store.activeID else {
            store.openClaude()
            return
        }
        store.switchByHand(to: account)
    }
}

@MainActor
enum Prompt {
    static func text(title: String, message: String, defaultValue: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultValue
        field.placeholderString = "name@example.com"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// The first button of `question` is the yes.
    static func confirm(_ question: SwitchQuestion) -> Bool {
        confirm(title: question.title, message: question.message, button: question.buttons[0].title)
    }

    /// `warning`: red warning style, and Return does not start the action (Cancel is the default button).
    static func confirm(title: String, message: String, button: String, warning: Bool = false) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        if warning {
            alert.alertStyle = .critical
            alert.messageText = title
            alert.informativeText = message
            alert.addButton(withTitle: "Cancel")
            let risky = alert.addButton(withTitle: button)
            risky.hasDestructiveAction = true
            return alert.runModal() == .alertSecondButtonReturn
        }
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Runs from the run loop, not from the main queue: a window that waits for its answer there does not
    /// stop the looks of a switch.
    static func later(_ work: @escaping @MainActor () -> Void) {
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { work() } }
    }

    /// Runs work that can fail in a Task, and shows its error.
    @discardableResult
    static func attempt(_ work: @escaping @MainActor () async throws -> Void,
                        show: @escaping @MainActor (Error) -> Void = { Prompt.error($0) }) -> Task<Void, Never> {
        Task {
            do { try await work() } catch { later { show(error) } }
        }
    }

    static func error(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Could not do that"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

/// Starts Clauds when you log in to the Mac. Uses the macOS login item list
/// (System Settings > General > Login Items). Only for the copy in /Applications.
enum LoginItem {
    static var isInstalledCopy: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns the error, if there is one.
    @discardableResult
    static func set(_ on: Bool) -> Error? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error
        }
    }

    /// Asks one time, at the first start from /Applications: "Start at login?"
    /// After that, the menu switch decides. The app never turns this on without a yes.
    @MainActor static func askOnce() {
        let key = "loginItemSetOnce"
        guard isInstalledCopy, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard !isOn else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Start Clauds at login?"
        alert.informativeText = "Clauds can start by itself when you log in to your Mac. You can change this later in the gear menu of the panel."
        alert.addButton(withTitle: "Start at Login")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let error = set(true) { Prompt.error(error) }
    }
}

/// The About window: version, license, and a link to the project.
enum About {
    static let author = "Razvan Tanase"
    static let profileURL = "https://github.com/codeFi"
    static let projectURL = "https://github.com/codeFi/clauds"

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    @MainActor static func show() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacing = 4
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ]
        func link(_ text: String, _ url: String) -> NSAttributedString {
            var attributes = base
            attributes[.link] = URL(string: url)
            return NSAttributedString(string: text, attributes: attributes)
        }
        let credits = NSMutableAttributedString(
            string: "Switch the Claude desktop app between accounts.\nMade by \(author): ", attributes: base)
        credits.append(link("github.com/codeFi", profileURL))
        credits.append(NSAttributedString(string: "\nSource code: ", attributes: base))
        credits.append(link("codeFi/clauds", projectURL))
        credits.append(NSAttributedString(
            string: "\nFree and open source. MIT License.\nNot made by Anthropic. Not an official Claude product.",
            attributes: base))

        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Clauds",
            .applicationVersion: version,
            .version: "",
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "© 2026 \(author). MIT License.",
        ])
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: PanelController?
    /// The checks give their own store: a panel loads the real accounts.
    var checkStore: AccountStore?
    var store: AccountStore? { checkStore ?? panel?.store }

    /// The app shows no menu bar of its own, but the shortcuts come from this menu:
    /// copy and paste in the sign-in and chat windows, and Close Window.
    static func mainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        add("Clauds", [("Quit Clauds", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [
            ("Undo", Selector(("undo:")), "z"),
            ("Redo", Selector(("redo:")), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("Window", [
            ("Close Window", #selector(NSWindow.performClose(_:)), "w"),
            ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return main
    }

    // A second start of the app (for example a double-click in Applications) opens no window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { false }

    /// Work on the data folders finishes first, also before an update: else Claude can stay closed, or its
    /// data folders can stay half moved.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let store else { return .terminateNow }
            return Self.terminateReply(store) { sender.reply(toApplicationShouldTerminate: true) }
        }
    }

    /// `reply` runs when the folder work is done, at the latest after `atMost` seconds.
    @MainActor static func terminateReply(_ store: AccountStore, atMost: TimeInterval = 2 * 60,
                                          reply: @escaping @MainActor () -> Void) -> NSApplication.TerminateReply {
        guard store.isMoving || store.isTidying else { return .terminateNow }
        let clock = SuspendingClock()   // time awake: a change of the clock of the Mac and sleep do not count
        let end = clock.now.advanced(by: .seconds(atMost))
        // A timer, so that the time limit holds also when the main queue waits.
        let timer = Timer(timeInterval: 0.2, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard !(store.isMoving || store.isTidying) || clock.now >= end else { return }
                timer.invalidate()
                reply()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return .terminateLater
    }

    /// No request of Clauds stays behind.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { store?.cancelSwitch() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            panel = PanelController()
            panel?.start()
            LoginItem.askOnce()
            // After that question. Only the installed copy offers the plugin by itself.
            if LoginItem.isInstalledCopy { panel?.store.plugin.offer() }
            Updates.shared.start()
        }
    }
}
