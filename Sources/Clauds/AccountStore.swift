import AppKit
import Foundation

struct Account: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    /// Optional. Only shown in the panel.
    var email: String? = nil
}

/// What `accounts.json` holds.
struct SavedState: Codable {
    var accounts: [Account] = []
    var activeID: UUID?
    var sideBySide: Bool?
    var shareSessions: Bool?
    var autoSwitch: AutoSwitch.Mode?
    var shareInSideBySide: Bool?
    /// The user's limit for the 5-hour window. No key: not set. Clauds 1.0.1 reads a file with this key.
    var fiveHourStop: SavedStop?
}

/// A saved limit. A value that is not a whole number from 50 to 99 reads as not set, and does not make the
/// whole file unreadable.
struct SavedStop: Codable {
    var value: Int?

    init(_ value: Int) { self.value = value }

    init(from decoder: Decoder) throws {
        let saved = try? decoder.singleValueContainer().decode(Int.self)
        value = saved.flatMap { AutoSwitch.stopRange.contains($0) ? $0 : nil }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

enum SwitchError: LocalizedError {
    case claudeWouldNotQuit
    case claudeOpened
    case profileFolderInTheWay(String)
    /// A switch failed and the data folders could not all go back. `targetIsActive`: Claude's folder holds the
    /// data of the new account. Else it holds no account's data.
    case notUndone(targetIsActive: Bool, cause: String)
    case message(String)

    var leavesNoData: Bool {
        if case .notUndone(false, _) = self { return true }
        return false
    }

    var errorDescription: String? {
        switch self {
        case .claudeWouldNotQuit:
            return "Claude did not quit in 60 seconds. Close Claude yourself, then try again."
        case .claudeOpened:
            return "Claude opened while Clauds prepared the change. Nothing was changed. Try again."
        case .profileFolderInTheWay(let path):
            return "A folder is already at \(path). Nothing was changed."
        case .notUndone(true, let cause):
            return "The switch failed. \(cause)\n\nThe data folders could not go back, so the new account is now the active one. Nothing was deleted."
        case .notUndone(false, let cause):
            return "The switch failed. \(cause)\n\nThe data folders could not go back. Nothing was deleted: the data of each account is in its folder in ~/Library/Application Support/Clauds/Profiles. Click an account in Clauds before you open Claude."
        case .message(let text):
            return text
        }
    }
}

/// Keeps one Claude desktop data folder per account.
///
/// The active account's data lives where Claude expects it:
///   ~/Library/Application Support/Claude
/// Every other account's data waits in:
///   ~/Library/Application Support/Clauds/Profiles/<account id>
///
/// A switch quits Claude, renames the folders (instant, same disk), and opens Claude again.
/// Renaming keeps every account signed in.
@MainActor
final class AccountStore: ObservableObject {
    static let claudeBundleID = "com.anthropic.claudefordesktop"

    @Published private(set) var accounts: [Account] = []
    @Published private(set) var activeID: UUID?
    @Published private(set) var isSwitching = false
    /// Side-by-side mode: one Claude copy per account, all open at the same time. No restart on switch.
    @Published private(set) var sideBySide = false
    /// The user's setting: all accounts use the same Code session files.
    @Published private(set) var shareSessions = true
    /// The user's risky setting: share session files also in Side by Side. Off by default.
    /// Two open Claude copies that write the same files can make a session lose messages, split,
    /// or go back to an old state. The panel shows this warning before it turns the setting on.
    @Published private(set) var shareInSideBySide = false
    /// Side by Side shares session files only when the user turned that on.
    var sessionsAreShared: Bool { shareSessions && (!sideBySide || shareInSideBySide) }
    /// Accounts that have a Claude copy open now.
    @Published private(set) var runningIDs: Set<UUID> = []
    /// Plan usage per account, read from the files that the Claude app saves on this Mac.
    @Published private(set) var usage: [UUID: Usage] = [:]
    /// Result of the last live usage read per account (ok, sign-in needed, or failed).
    @Published private(set) var liveState: [UUID: LiveUsage.State] = [:]
    /// Accounts with a live usage read in progress now. The panel shows an activity indicator for them.
    @Published private(set) var loadingIDs: Set<UUID> = []
    /// Auto-switch near a limit: Off, Ask, or Always. A new installation asks first (see `readState`).
    /// Always only after the user says yes.
    @Published private(set) var autoSwitch: AutoSwitch.Mode = .off
    /// The limit for the 5-hour window that the user chose. Nil: not set.
    @Published private(set) var savedStop: Int?
    /// Set when the saved limit could not go to the plugin at the start: Clauds then works with the number
    /// that the plugin reads, so that the two never differ.
    @Published private var pluginStop: Int?
    /// The percent of the 5-hour limit at which sessions pause and Clauds switches.
    var stop: Int { pluginStop ?? savedStop ?? AutoSwitch.fiveHourStop }
    /// Shown in the panel after an automatic switch, until the panel closes.
    @Published private(set) var autoSwitchNote: (title: String, detail: String)?
    /// A safe switch that is under way: it asks, waits for the Code sessions, or switches.
    @Published private(set) var switchStatus: SafeSwitch.Status?
    private lazy var safeSwitch = makeSafeSwitch()
    /// The windows that install the worklog-guard plugin.
    private(set) lazy var plugin = PluginOffer(world: .init(
        resources: Bundle.main.resourceURL, supportDir: supportDir,
        folderStays: supportDir.lastPathComponent != Migration.oldFolderName,
        folders: { [unowned self] in
            (claudeDir, accounts.map { $0.id == activeID ? claudeDir : profileDir(for: $0.id) })
        },
        isBusy: { [unowned self] in
            switchStatus != nil || isSwitching || QuestionWindow.isOpen || NSApp.modalWindow != nil
        }))
    private var safeSwitchTimer: Timer?
    /// Counts the modes that were selected, so that a later pick stays.
    private var modePicks = 0
    /// The newest tidy of the folders. It starts after the one before it.
    private var tidyTask: Task<Void, Never>?
    private var tidies = 0
    /// A tidy runs or waits. It does not make `isMoving` true.
    var isTidying: Bool { tidies > 0 }
    /// One step of the way back of a failed change. The checks give their own.
    var exchangeFolders: (URL, URL) throws -> Void = SessionBackup.exchange
    /// Runs at the start of each tidy. The checks give their own, to hold it.
    var atTidy: @MainActor () async -> Void = {}
    private var liveUsage: [UUID: Usage] = [:]
    private var lastLiveFetch = Date.distantPast
    private var liveTimer: Timer?

    let fm = FileManager.default
    let supportDir: URL
    let profilesDir: URL
    let stateFile: URL
    let claudeDir: URL
    let sharedSessionsDir: URL

    /// True: fake accounts for the screenshots and the checks. It loads nothing, saves nothing, and never quits
    /// or starts Claude.
    let isDemo: Bool
    /// False for a demo store without its own folders: it must never write to the real `~/.claude`.
    private let writesSettings: Bool
    /// Takes the new content of `accounts.json`. Nothing in demo mode. The checks give their own.
    var writeState: (Data) -> Void = { _ in }

    /// The Claude app, as a change of the folders quits and opens it.
    struct ClaudeApp {
        var isRunning: @MainActor () -> Bool
        var quit: @MainActor () async throws -> Void
        var open: @MainActor () -> Void
    }
    /// Nil: the real app, which demo mode never quits or opens. The checks give their own.
    var claudeApp: ClaudeApp?
    /// Shows a question of the safe switch. The checks give their own, so that no window appears.
    var askQuestion: @MainActor (SwitchQuestion, _ afterClick: Bool,
                                 @escaping (SwitchQuestion.Choice) -> Void) -> SafeSwitch.Shown = {
        QuestionWindow.show($0, afterClick: $1, answer: $2)
    }
    /// `~/.claude`
    private let claudeHome: URL

    /// `root`: for the checks, takes the place of ~/Library/Application Support, and of the home folder
    /// that holds `.claude`.
    init(demo: Bool = false, root: URL? = nil) {
        isDemo = demo
        writesSettings = !demo || root != nil
        let appSupport = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        claudeDir = appSupport.appendingPathComponent("Claude", isDirectory: true)
        // Data of the old app name moves to the new folder, only while Claude is closed (see Migration).
        supportDir = demo
            ? appSupport.appendingPathComponent(Migration.folderName, isDirectory: true)
            : Migration.supportFolder(
                in: appSupport, claudeDir: claudeDir,
                claudeIsOpen: !NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeBundleID).isEmpty)
        profilesDir = supportDir.appendingPathComponent("Profiles", isDirectory: true)
        stateFile = supportDir.appendingPathComponent("accounts.json")
        sharedSessionsDir = supportDir.appendingPathComponent("SharedSessions", isDirectory: true)
        claudeHome = (root ?? FileManager.default.homeDirectoryForCurrentUser)
            .appendingPathComponent(".claude", isDirectory: true)
        if demo { return }
        writeState = { [stateFile] in try? $0.write(to: stateFile, options: .atomic) }
        try? fm.createDirectory(at: profilesDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: sharedSessionsDir, withIntermediateDirectories: true)
        // Only your macOS user can open these folders.
        for dir in [supportDir, profilesDir, sharedSessionsDir] {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        load()

        // Keep the "open now" marks current.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshRunning()
                    // A Claude copy quit or started. Wait for its helpers, then fix idle folders.
                    try? await Task.sleep(for: .seconds(4))
                    self?.tidyIdleFolders()
                }
            }
        }
        refreshRunning()
        tidyIdleFolders()

        // Usage numbers every 2 minutes, also while the panel is closed.
        liveTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshUsage() }
        }
        refreshUsage()
    }

    var activeAccount: Account? { accounts.first { $0.id == activeID } }

    /// Owner mark for sessions that an account makes while sessions are shared.
    nonisolated static func tag(_ id: UUID) -> String { "switcher:\(id.uuidString)" }

    func profileDir(for id: UUID) -> URL {
        profilesDir.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    // MARK: Persistence

    /// The saved state, with the mode to use. No file is a new installation: it asks before a switch.
    /// A file that is there but cannot be read, or has no mode, turns nothing on.
    nonisolated static func readState(_ file: URL) -> SavedState {
        var info = stat()
        // lstat: a link that leads nowhere is still a saved state.
        if lstat(file.path, &info) != 0, errno == ENOENT { return SavedState(autoSwitch: .ask) }
        var state = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SavedState.self, from: $0) }
            ?? SavedState()
        state.autoSwitch = state.autoSwitch ?? .off
        return state
    }

    private func load() {
        let state = Self.readState(stateFile)
        accounts = state.accounts
        activeID = state.activeID
        sideBySide = state.sideBySide ?? false
        shareSessions = state.shareSessions ?? true
        autoSwitch = state.autoSwitch ?? .off
        shareInSideBySide = state.shareInSideBySide ?? false
        savedStop = state.fiveHourStop?.value
    }

    private func save() {
        let state = SavedState(accounts: accounts, activeID: activeID, sideBySide: sideBySide,
                               shareSessions: shareSessions, autoSwitch: autoSwitch,
                               shareInSideBySide: shareInSideBySide, fiveHourStop: savedStop.map(SavedStop.init))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(state) { writeState(data) }
    }

    // MARK: Account list

    /// First run: the login that Claude has now becomes an account. No files move. Nothing when an account is
    /// active or a switch moves the folders: the name dialog can answer late.
    func adoptCurrentLogin(name: String) {
        guard activeID == nil, !isMoving else { return }
        let account = Account(id: UUID(), name: name)
        accounts.append(account)
        activeID = account.id
        save()
    }

    /// A new, empty account. Claude shows its sign-in screen the first time you switch to it.
    @discardableResult
    func addAccount(name: String) -> Account {
        let account = Account(id: UUID(), name: name)
        // Only the first account takes the login that Claude has. With accounts and none active, that data
        // is of no saved account.
        if accounts.isEmpty { activeID = account.id }
        accounts.append(account)
        save()
        return account
    }

    func rename(_ account: Account, to name: String) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[index].name = name
        save()
    }

    func setEmail(_ account: Account, to email: String?) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[index].email = email
        save()
    }

    /// Puts the newest usage numbers in `usage`: the local file of the Claude app, or the live
    /// numbers from claude.ai when those are newer. Also starts a live read (not more than one in 45 s).
    func refreshUsage() {
        guard !isDemo else { return }
        var result: [UUID: Usage] = [:]
        for account in accounts {
            let dir = account.id == activeID ? claudeDir : profileDir(for: account.id)
            let local = Usage.read(dataDir: dir)
            // Live numbers have the reset times. Keep them while they are not older than 10 minutes.
            if let live = liveUsage[account.id],
               live.sampledAt >= (local?.sampledAt ?? .distantPast) || Date().timeIntervalSince(live.sampledAt) < 600 {
                result[account.id] = live
            } else {
                result[account.id] = local
            }
        }
        if result != usage { usage = result }
        refreshLiveUsage()
    }

    /// Screenshots and checks: puts fake accounts in the panel.
    func applyDemo(accounts: [Account], activeID: UUID?, sideBySide: Bool, running: Set<UUID>, usage: [UUID: Usage],
                   loading: Set<UUID> = [], states: [UUID: LiveUsage.State] = [:], isSwitching: Bool = false,
                   stop: Int? = nil) {
        guard isDemo else { return }
        self.savedStop = stop
        self.accounts = accounts
        self.activeID = activeID
        self.sideBySide = sideBySide
        self.runningIDs = running
        self.usage = usage
        self.loadingIDs = loading
        self.isSwitching = isSwitching
        self.liveState = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, states[$0.id] ?? .ok) })
    }

    /// Screenshots and checks: the panel while a switch waits.
    func applyDemoSwitch(_ status: SafeSwitch.Status?) {
        guard isDemo else { return }
        switchStatus = status
    }

    /// Build check only (preview picture).
    func usePreviewUsage(_ preview: [UUID: Usage]) {
        for (id, value) in preview { liveUsage[id] = value; usage[id] = value }
    }

    /// Asks claude.ai for the live usage of each account (through the account's own signed-in web view).
    func refreshLiveUsage(force: Bool = false) {
        guard !isDemo else { return }
        // `abs`: after the clock is set back, the last read has a time in the future.
        guard force || abs(Date().timeIntervalSince(lastLiveFetch)) > 45 else { return }
        lastLiveFetch = Date()
        LiveUsage.shared.debugFile = supportDir.appendingPathComponent("usage-debug.json")
        let list = accounts
        Task {
            loadingIDs.formUnion(list.map(\.id))
            for account in list {
                let (live, state) = await LiveUsage.shared.fetch(for: account)
                loadingIDs.remove(account.id)
                liveState[account.id] = state
                if let live { liveUsage[account.id] = live }
            }
            lastLiveFetch = Date()
            // Merge without a new live read.
            var result = usage
            for (id, live) in liveUsage where live.sampledAt >= (result[id]?.sampledAt ?? .distantPast) {
                result[id] = live
            }
            if result != usage { usage = result }
            checkAutoSwitch()
        }
    }

    // MARK: Auto-switch

    func setAutoSwitch(_ mode: AutoSwitch.Mode) {
        modePicks += 1
        autoSwitch = mode
        save()
        // A wait that the new mode does not allow ends here. Then the pause starts new.
        safeSwitch.conditionsChanged()
        safeSwitch.resetPause()
    }

    func clearAutoSwitchNote() { autoSwitchNote = nil }

    // MARK: The limit

    /// A choice in the "Pause at" menu. The plugin reads its own file: both change, or neither.
    func setStop(_ value: Int, show: @escaping @MainActor (Error) -> Void = { Prompt.error($0) }) {
        // Also for the number that is shown: the file can hold another one, or none.
        guard AutoSwitch.stopRange.contains(value) else { return }
        guard writesSettings, SwitchFiles(claudeHome: claudeHome).writeStop(value) else {
            let error = SwitchError.message("Clauds could not save the limit for the plugin. Nothing was changed.")
            return Prompt.later { show(error) }
        }
        pluginStop = nil
        savedStop = value
        save()
        // A switch that waits follows the new number at once.
        if safeSwitch.isBusy { checkAutoSwitch() }
    }

    /// At the start: the plugin's file gets the saved limit. Without a saved one, a limit that a person wrote in
    /// the file counts. With none, nothing is written. A limit that counts is always written again: the plugin
    /// is stricter with JSON than Clauds, and after a comma too many it would use its own number.
    private func syncStop() {
        guard writesSettings else { return }
        let files = SwitchFiles(claudeHome: claudeHome)
        let inFile = files.readStop()
        guard let limit = savedStop ?? inFile else { return }
        if !files.writeStop(limit) { pluginStop = inFile ?? AutoSwitch.fiveHourStop }
        guard savedStop == nil else { return }
        savedStop = limit
        save()
    }

    /// The Auto-Switch picker. `confirm` is true for a yes, and a no changes nothing. Auto-switch needs shared
    /// sessions: without them they are turned on first, and the mode is selected only when that worked.
    @discardableResult
    func selectAutoSwitch(_ mode: AutoSwitch.Mode, confirm: (SwitchQuestion) -> Bool,
                          show: @escaping @MainActor (Error) -> Void = { Prompt.error($0) }) -> Task<Void, Never>? {
        guard mayPickMode(show) else { return nil }
        if mode == .auto, !confirm(SwitchText.automatic(stop: stop)) { return nil }
        let needsSharing = mode != .off && !sideBySide && !shareSessions
        if needsSharing, !confirmQuit({ SwitchText.turnOnSharing(claudeIsOpen: $0) }, confirm) { return nil }
        // A switch can start while a question is open.
        guard mayPickMode(show) else { return nil }
        guard needsSharing else {
            setAutoSwitch(mode)
            return nil
        }
        let picks = modePicks
        return Prompt.attempt({
            try await self.setShareSessions(true)
            if self.modePicks == picks { self.setAutoSwitch(mode) }
        }, show: show)
    }

    /// The "Share Code sessions" toggle. Not for turning it on in Side by Side: that has its own warning.
    @discardableResult
    func selectShareSessions(_ on: Bool, confirm: (SwitchQuestion) -> Bool,
                             show: @escaping @MainActor (Error) -> Void = { Prompt.error($0) }) -> Task<Void, Never>? {
        guard confirmQuit({ SwitchText.sharing(on: on, claudeIsOpen: $0, sideBySide: sideBySide, mode: autoSwitch) },
                          confirm) else { return nil }
        return Prompt.attempt({ try await self.setShareSessions(on) }, show: show)
    }

    /// False while Clauds switches: the mode cannot change then, and `show` gets the reason.
    private func mayPickMode(_ show: @escaping @MainActor (Error) -> Void) -> Bool {
        do {
            try refuseWhileMoving()
            return true
        } catch {
            Prompt.later { show(error) }
            return false
        }
    }

    /// Asks the question for Claude as it is now; nil: nothing to ask. When Claude opened under a text that
    /// named no quit, it asks again.
    private func confirmQuit(_ question: (_ claudeIsOpen: Bool) -> SwitchQuestion?,
                             _ confirm: (SwitchQuestion) -> Bool) -> Bool {
        let wasOpen = isClaudeRunning
        guard let first = question(wasOpen) else { return true }
        guard confirm(first) else { return false }
        guard !wasOpen, isClaudeRunning, let again = question(true) else { return true }
        return confirm(again)
    }

    /// Runs after each live usage read. The safe switch decides, asks, waits and switches (see SafeSwitch).
    /// It does nothing before `startSafeSwitch`, so no command line hook can switch.
    func checkAutoSwitch() {
        guard !isDemo || claudeApp != nil, safeSwitchTimer != nil else { return }
        safeSwitch.usageRead()
    }

    // MARK: Safe switch

    /// Only the app calls this, one time.
    func startSafeSwitch() {
        guard !isDemo || claudeApp != nil, safeSwitchTimer == nil else { return }
        safeSwitch.removeLeftOver()
        syncStop()
        // A saved mode of auto-switch without shared sessions ends here.
        if !sideBySide, !shareSessions, autoSwitch != .off {
            autoSwitch = .off
            save()
            autoSwitchNote = ("Auto-switch is off",
                              "It needs Share Code sessions. Turn on both in the panel to use it.")
        }
        let timer = Timer(timeInterval: SafeSwitch.lookEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.safeSwitch.tick() }
        }
        // The common modes: the looks go on while a dialog is open.
        RunLoop.main.add(timer, forMode: .common)
        safeSwitchTimer = timer
    }

    /// Claude quits, moves folders, or opens again. While Clauds only asks or waits, this is false.
    var isMoving: Bool { isSwitching || switchStatus?.stage == .switching }

    private func refuseWhileMoving() throws {
        if isMoving { throw SwitchError.message("Clauds is switching accounts now. Try again when the switch is done.") }
    }

    /// What the safe switch sees.
    var switchState: SafeSwitch.State {
        .init(accounts: accounts, activeID: activeID, usage: usage, mode: autoSwitch, stop: stop,
              sideBySide: sideBySide, shared: sessionsAreShared, claudeIsOpen: isClaudeRunning,
              isSwitching: isSwitching,
              withoutData: accountsWithoutData)
    }

    /// Accounts that Claude never opened: they have no data folder, so no switch goes there by itself.
    var accountsWithoutData: Set<UUID> {
        Set(accounts.map(\.id).filter { $0 != activeID && !fm.fileExists(atPath: profileDir(for: $0).path) })
    }

    /// A click on an account. Claude quits only when the sessions are ready or the user says so.
    func switchByHand(to target: Account) { safeSwitch.switchByHand(to: target) }
    func switchWithoutWaiting() { safeSwitch.switchWithoutWaiting() }
    func cancelSwitch() { safeSwitch.cancel() }

    private func makeSafeSwitch() -> SafeSwitch {
        let reader = SessionWatch.Reader(claudeHome: claudeHome, dataDirs: [claudeDir, profilesDir])
        return SafeSwitch(world: .init(
            now: { Date() },
            uptime: { ProcessInfo.processInfo.systemUptime },
            state: { [unowned self] in switchState },
            sessions: { reader.read() },
            isPaused: { reader.isPaused($0) },
            files: SwitchFiles(claudeHome: claudeHome),
            ask: { [unowned self] question, afterClick, answer in askQuestion(question, afterClick, answer) },
            swap: { [unowned self] target in try await quitAndSwap(to: target) },
            openClaude: { [unowned self] in await openClaudeAndWait() },
            open: { [unowned self] link in await openInClaude(link) },
            // From the run loop, so that the error window does not stop the checks.
            report: { error in Prompt.later { Prompt.error(error) } },
            turnOnAutomatic: { [unowned self] in setAutoSwitch(.auto) },
            show: { [unowned self] status in if status != switchStatus { switchStatus = status } },
            note: { [unowned self] title, detail in autoSwitchNote = (title, detail) }))
    }

    func move(_ account: Account, by offset: Int) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        let target = index + offset
        guard accounts.indices.contains(target) else { return }
        accounts.swapAt(index, target)
        save()
    }

    /// Removes an account that is not active. Its saved Claude data goes to the Trash.
    func remove(_ account: Account) throws {
        try refuseWhileMoving()
        if isTidying { throw SwitchError.message("Clauds is checking the session folders. Try again in a moment.") }
        guard account.id != activeID else {
            throw SwitchError.message("You cannot remove the active account. Switch to a different account first.")
        }
        guard !hasOpenCopy(account) else {
            throw SwitchError.message("This account has a Claude window open. Quit that Claude first.")
        }
        let dir = profileDir(for: account.id)
        if fm.fileExists(atPath: dir.path) {
            // Safety: first move this account's Code sessions to the shared pool, so they are not lost.
            try SessionLinker.link(claudeDir: dir, sharedDir: sharedSessionsDir, accountTag: Self.tag(account.id))
            try fm.trashItem(at: dir, resultingItemURL: nil)
        }
        accounts.removeAll { $0.id == account.id }
        save()
        safeSwitch.conditionsChanged()   // a wait for this account ends
    }

    // MARK: Switching

    /// Quits Claude and swaps the data folders. Claude stays closed. Only SafeSwitch calls this, after
    /// its checks, and the checks of the app. It throws when nothing was switched, so that no paused session
    /// is told to continue. Returns the folder that keeps Claude data of no saved account, if there was such data.
    func quitAndSwap(to target: Account) async throws -> String? {
        guard target.id != activeID, !isSwitching, !isDemo || claudeApp != nil else {
            throw SwitchError.message("Clauds is busy with a different change. Nothing was changed.")
        }
        isSwitching = true
        defer { isSwitching = false }

        try await quitClaude()
        if isTidying { await tidyTask?.value }
        // The user can open Claude again while the quit still waits. The folders of an open Claude must not move.
        if isClaudeRunning { throw SwitchError.claudeOpened }

        let current = activeID
        let claudeDir = self.claudeDir
        let targetDir = profileDir(for: target.id)
        let parkDir = Self.parkDir(activeID: current, profilesDir: profilesDir, now: Date())
        let sharedDir = sharedSessionsDir
        let share = sessionsAreShared
        let currentTag = current.map { Self.tag($0) }
        let targetTag = Self.tag(target.id)

        try await switchFolders(to: target.id) {
            try await Task.detached(priority: .userInitiated) {
                // 0. Record the owner of new shared sessions: the outgoing account made them.
                //    Then put its Code sessions in the wanted state (shared or separate).
                if share, let currentTag { try SessionLinker.claimUnknown(sharedDir: sharedDir, tag: currentTag) }
                try SessionLinker.apply(claudeDir: claudeDir, sharedDir: sharedDir, share: share, accountTag: currentTag)

                try Self.moveData(claudeDir: claudeDir, targetDir: targetDir, parkDir: parkDir) {
                    try SessionLinker.apply(claudeDir: claudeDir, sharedDir: sharedDir, share: share, accountTag: targetTag)
                }
            }.value
        }
        return current == nil && fm.fileExists(atPath: parkDir.path) ? parkDir.lastPathComponent : nil
    }

    /// Runs `move` and saves whose data is in Claude's folder after it, also when it fails.
    func switchFolders(to target: UUID, move: () async throws -> Void) async throws {
        let current = activeID
        do {
            try await move()
        } catch {
            activeID = Self.activeID(after: error, from: current, to: target)
            save()
            throw error
        }
        activeID = target
        save()
    }

    /// Where the data that is in Claude's folder waits: the folder of the active account. Data of no saved
    /// account gets a new folder.
    nonisolated static func parkDir(activeID: UUID?, profilesDir: URL, now: Date) -> URL {
        func folder(_ name: String) -> URL { profilesDir.appendingPathComponent(name, isDirectory: true) }
        if let activeID { return folder(activeID.uuidString) }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Unsaved Claude login \(format.string(from: now))"
        var dir = folder(name)
        var number = 2
        while FileManager.default.fileExists(atPath: dir.path) {
            dir = folder("\(name) \(number)")
            number += 1
        }
        return dir
    }

    /// Steps 1 to 3 of a switch, while Claude is closed: parks the data in Claude's folder, brings in the
    /// data of the target, and runs `link` on it. After an error the folders are where they were, except
    /// after `SwitchError.notUndone`. The checks give their own `move`.
    nonisolated static func moveData(
        claudeDir: URL, targetDir: URL, parkDir: URL, link: () throws -> Void,
        move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    ) throws {
        let fm = FileManager.default

        // 1. Park the data that is in Claude's folder.
        var parked = false
        if fm.fileExists(atPath: claudeDir.path) {
            if fm.fileExists(atPath: parkDir.path) {
                throw SwitchError.profileFolderInTheWay(parkDir.path)
            }
            try move(claudeDir, parkDir)
            parked = true
        }

        // 2. Bring the target account's data in. A new account has no data: Claude starts at sign-in.
        guard fm.fileExists(atPath: targetDir.path) else { return }
        do {
            try move(targetDir, claudeDir)
        } catch {
            // Undo step 1 so Claude still opens with the old account.
            if parked, (try? move(parkDir, claudeDir)) == nil {
                throw SwitchError.notUndone(targetIsActive: false, cause: error.localizedDescription)
            }
            throw error
        }

        // 3. The same for the incoming account. When that fails, both moves are undone.
        do {
            try link()
        } catch let failure {
            let cause = failure.localizedDescription
            do { try move(claudeDir, targetDir) } catch {
                throw SwitchError.notUndone(targetIsActive: true, cause: cause)
            }
            if parked {
                do { try move(parkDir, claudeDir) } catch {
                    // The old data cannot come back. With the new data in place, Claude has an account again.
                    let back = (try? move(targetDir, claudeDir)) != nil
                    throw SwitchError.notUndone(targetIsActive: back, cause: cause)
                }
            }
            throw failure
        }
    }

    /// Whose data is in Claude's folder after a switch that failed. Nil: no account's.
    nonisolated static func activeID(after error: Error, from current: UUID?, to target: UUID) -> UUID? {
        guard case SwitchError.notUndone(let targetIsActive, _) = error else { return current }
        return targetIsActive ? target : nil
    }

    /// Quits all Claude copies, puts every account's session folder in the wanted state
    /// (shared or separate), and opens the main Claude again if it was open.
    /// `change` runs after Claude quit, so a failed quit changes nothing. When a folder fails after that, the
    /// settings and the folders go back.
    func applySessionLayout(change: () -> Void = {}) async throws {
        try refuseWhileMoving()
        guard !isDemo || claudeApp != nil else { return }
        safeSwitch.layoutWillChange()
        isSwitching = true
        defer { isSwitching = false }
        let wasRunning = isClaudeRunning
        await tidyTask?.value
        // The user knows of a quit only if Claude was open.
        if !wasRunning, isClaudeRunning { throw SwitchError.claudeOpened }
        try await quitClaude()
        let wasShared = sessionsAreShared
        let before = (sideBySide, shareSessions, shareInSideBySide, autoSwitch)
        let activeTag = activeID.map { Self.tag($0) }
        // No Claude copy runs now, so it is safe to change every folder.
        let dirs: [(URL, String?)] = [(claudeDir, activeTag)] + accounts.map { (profileDir(for: $0.id), Self.tag($0.id)) }
        let sharedDir = sharedSessionsDir
        var failure: Error?
        do {
            let backup = try await Task.detached { try SessionBackup(dataDirs: dirs.map(\.0), sharedDir: sharedDir) }.value
            // It can have opened again during the end of the quit or during the copy.
            if isClaudeRunning {
                backup.discard()
                throw SwitchError.claudeOpened
            }
            change()
            save()
            let share = sessionsAreShared
            do {
                try await Task.detached {
                    // Sessions made while shared belong to the account that ran then (the main account).
                    if wasShared, let activeTag { try SessionLinker.claimUnknown(sharedDir: sharedDir, tag: activeTag) }
                    for (dir, tag) in dirs {
                        try SessionLinker.apply(claudeDir: dir, sharedDir: sharedDir, share: share, accountTag: tag)
                    }
                    backup.discard()
                }.value
            } catch {
                (sideBySide, shareSessions, shareInSideBySide, autoSwitch) = before
                save()
                let exchange = exchangeFolders
                await Task.detached {
                    backup.makeFolders()
                    // From shared to shared, a new login can have sessions that only its own folder had.
                    if backup.restore(sharedFirst: wasShared && !share, exchange: exchange) { return }
                    // The copies stay on the disk. The next best: each account gets its files again, one by one.
                    if !wasShared { backup.returnFiles() }
                    for (dir, tag) in dirs {
                        try? SessionLinker.apply(claudeDir: dir, sharedDir: sharedDir, share: wasShared, accountTag: tag)
                    }
                }.value
                throw error
            }
        } catch { failure = error }
        if wasRunning, !isClaudeRunning { openClaude() }
        refreshRunning()
        if let failure { throw failure }
    }

    /// Automatic safety step. Puts the session folder of every account that has NO open Claude copy
    /// in the wanted state (shared or separate). Folders of open copies are not touched.
    /// Returns the work that it started, or nil while Clauds switches.
    @discardableResult
    func tidyIdleFolders() -> Task<Void, Never>? {
        guard !isMoving else { return nil }
        tidies += 1
        let task = Task { [previous = tidyTask] in
            await previous?.value
            await atTidy()
            // Read after the wait: a Claude copy can have opened since the call.
            let idleDirs: [(URL, String)] = accounts
                .filter { !hasOpenCopy($0) }
                .map { ($0.id == activeID ? claudeDir : profileDir(for: $0.id), Self.tag($0.id)) }
            let sharedDir = sharedSessionsDir
            let share = sessionsAreShared
            await Task.detached {
                for (dir, tag) in idleDirs {
                    try? SessionLinker.apply(claudeDir: dir, sharedDir: sharedDir, share: share, accountTag: tag)
                }
            }.value
            tidies -= 1
        }
        tidyTask = task
        return task
    }

    /// Use this one time after the first sign-in of a new account.
    func syncSessionsNow() async throws {
        try await applySessionLayout()
    }

    /// The "Share Code sessions" switch. In Side by Side it changes the risky setting `shareInSideBySide`.
    func setShareSessions(_ on: Bool) async throws {
        try await applySessionLayout {
            if self.sideBySide {
                self.shareInSideBySide = on
                if on { self.shareSessions = true }
            } else {
                self.shareSessions = on
                // Auto-switch needs shared sessions.
                if !on { self.autoSwitch = .off }
            }
        }
    }

    // MARK: Side-by-side mode

    /// The data folder of an account in side-by-side mode.
    /// The main account (activeID) uses Claude's normal folder. Each other account uses its saved folder.
    private func sideBySideDir(for account: Account) -> URL {
        account.id == activeID ? claudeDir : profileDir(for: account.id)
    }

    /// The Claude copy that runs for this account, if one is open.
    func runningApp(for account: Account) -> NSRunningApplication? {
        let isMain = account.id == activeID
        let marker = "--user-data-dir=" + profileDir(for: account.id).path
        return NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeBundleID).first { app in
            let command = Self.commandLine(of: app.processIdentifier)
            return isMain ? !command.contains("--user-data-dir=") : command.contains(marker)
        }
    }

    /// The Claude of the checks is the one of the main account.
    private func hasOpenCopy(_ account: Account) -> Bool {
        claudeApp.map { account.id == activeID && $0.isRunning() } ?? (runningApp(for: account) != nil)
    }

    func refreshRunning() {
        guard !isDemo else { return }
        runningIDs = Set(accounts.filter { runningApp(for: $0) != nil }.map(\.id))
    }

    /// Brings the account's Claude copy to the front. Starts a copy if none is open. Nothing else quits.
    /// While it changes the folder and opens the copy, `isSwitching` is true.
    func showSideBySide(_ account: Account) async throws {
        try refuseWhileMoving()
        guard !isDemo || claudeApp != nil else { return }
        if claudeApp == nil, let app = runningApp(for: account) {
            app.activate()
            return
        }
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.claudeBundleID)
        guard claudeApp != nil || appURL != nil else {
            throw SwitchError.message("The Claude app was not found.")
        }
        isSwitching = true
        defer { isSwitching = false }
        await tidyTask?.value
        // It can have opened during the wait. The folder of an open copy must not change.
        if claudeApp == nil, let app = runningApp(for: account) {
            app.activate()
            return
        }
        let dir = sideBySideDir(for: account)
        let isMain = account.id == activeID
        let sharedDir = sharedSessionsDir
        let tag = Self.tag(account.id)
        let share = sessionsAreShared
        try await Task.detached {
            let fm = FileManager.default
            if !isMain {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            }
            // Separate files, unless the user turned on sharing in Side by Side.
            // This account's copy is not open, so the change of its folder is safe.
            try SessionLinker.apply(claudeDir: dir, sharedDir: sharedDir, share: share, accountTag: tag)
        }.value

        if let claudeApp {
            claudeApp.open()
        } else if let appURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = true
            if !isMain { config.arguments = ["--user-data-dir=\(dir.path)"] }
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        }
        refreshRunning()
    }

    /// Claude copies of accounts other than the main account.
    var extraCopies: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeBundleID).filter {
            Self.commandLine(of: $0.processIdentifier).contains("--user-data-dir=")
        }
    }

    /// Turns side-by-side mode on or off. All Claude copies quit, because the session folders change.
    /// On: every account gets its own separate session files, unless `shareInSideBySide` is on.
    /// Off: session sharing is turned on again, and the separate files merge back (newer file wins).
    func setSideBySide(_ on: Bool) async throws {
        try await applySessionLayout {
            self.sideBySide = on
            if !on { self.shareSessions = true }
        }
    }

    nonisolated static func commandLine(of pid: pid_t) -> String {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-ww", "-o", "command=", "-p", String(pid)]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Claude app control

    var isClaudeRunning: Bool {
        claudeApp?.isRunning()
            ?? !NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeBundleID).isEmpty
    }

    func openClaude() {
        if let claudeApp { return claudeApp.open() }
        guard !isDemo,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.claudeBundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    /// Opens Claude and waits until it can take links. False when it did not start.
    private func openClaudeAndWait() async -> Bool {
        guard !isDemo, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.claudeBundleID)
        else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: config) else { return false }
        for _ in 0..<120 {
            if app.isFinishedLaunching { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        // Its window loads after the launch is finished. A link before that can get lost.
        try? await Task.sleep(for: .seconds(5))
        return !app.isTerminated
    }

    /// Gives a `claude://` link to the Claude app, not to the app that claims the scheme.
    private func openInClaude(_ link: URL) async {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.claudeBundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try? await NSWorkspace.shared.open([link], withApplicationAt: url, configuration: config)
        // One session after the other: the app loads each one before the next.
        try? await Task.sleep(for: .seconds(3))
    }

    /// Quits every Claude copy and waits until its process is gone.
    ///
    /// The check uses the process id, not `NSRunningApplication.isTerminated`: a Claude copy with
    /// open sessions can take much longer than a second to end, and the data folders must not move
    /// while its process is alive.
    private func quitClaude() async throws {
        if let claudeApp { return try await claudeApp.quit() }
        guard !isDemo else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeBundleID)
        guard !running.isEmpty else { return }
        let pids = running.map(\.processIdentifier)
        running.forEach { $0.terminate() }

        let start = Date()
        var flagSeconds: Double?
        var processSeconds: Double?
        // Wait up to 60 seconds for a clean quit.
        for _ in 0..<240 {
            let now = Date().timeIntervalSince(start)
            if flagSeconds == nil, running.allSatisfy(\.isTerminated) { flagSeconds = now }
            if pids.allSatisfy({ !Self.processIsAlive($0) }) { processSeconds = now; break }
            try await Task.sleep(for: .milliseconds(250))
        }
        recordQuit(copies: pids.count, flagSeconds: flagSeconds, processSeconds: processSeconds)
        guard processSeconds != nil else { throw SwitchError.claudeWouldNotQuit }

        // Wait up to 10 more seconds for helper processes (renderers, VM) to exit and release files.
        for _ in 0..<40 {
            if !Self.claudeHelpersRunning() { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        try await Task.sleep(for: .seconds(1))
    }

    /// True while the process exists. `kill` with signal 0 sends nothing: it only asks.
    nonisolated static func processIsAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Writes how long the last quit took to `quit-debug.json`. It holds numbers only.
    private func recordQuit(copies: Int, flagSeconds: Double?, processSeconds: Double?) {
        var record: [String: Any] = ["date": ISO8601DateFormatter().string(from: Date()), "copies": copies]
        if let flagSeconds { record["secondsUntilAppKitSaidQuit"] = (flagSeconds * 100).rounded() / 100 }
        if let processSeconds { record["secondsUntilProcessGone"] = (processSeconds * 100).rounded() / 100 }
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys]) else { return }
        let file = supportDir.appendingPathComponent("quit-debug.json")
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// True while any process runs from inside Claude.app.
    nonisolated static func claudeHelpersRunning() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-f", "Claude.app/Contents/"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }
}
