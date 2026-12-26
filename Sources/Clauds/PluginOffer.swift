import AppKit
import Darwin
import Security

/// The worklog-guard plugin that comes with the app: what is installed, which window comes, and the install.
/// The contract is docs/SAFE-SWITCH.md, "Clauds: the offer to install the plugin".
enum Plugin {
    static let name = "worklog-guard"
    static let marketplace = "clauds"
    /// Anthropic's team in the signature of its programs.
    static let team = "Q6L2SF6YDW"
    /// The oldest version that knows the rule for two copies in one session.
    static let firstThatShares = "1.6.0"
    static let claudeAI = URL(string: "https://claude.ai")!

    // MARK: Versions

    /// By number: 2.1.99 is older than 2.1.358.
    static func isOlder(_ a: String, than b: String) -> Bool {
        func numbers(_ version: String) -> [Int] {
            version.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        let first = numbers(a), second = numbers(b)
        for index in 0..<max(first.count, second.count) {
            let x = index < first.count ? first[index] : 0, y = index < second.count ? second[index] : 0
            if x != y { return x < y }
        }
        return false
    }

    // MARK: What is there

    /// The version of the plugin inside the app. Nil: a build without it, as with `swift run`.
    static func bundledVersion(_ resources: URL?) -> String? {
        let manifest = resources?.appendingPathComponent("plugin/plugin/\(name)/.claude-plugin/plugin.json")
        return manifest.flatMap { try? Data(contentsOf: $0) }.flatMap(record)?["version"] as? String
    }

    private static func record(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The copy that the user installed.
    enum Personal: Equatable {
        case unknown, missing
        case version(String)
    }

    /// From `claude plugin list --json`.
    static func personal(fromList data: Data) -> Personal {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return .unknown }
        let versions = list.compactMap { entry -> String? in
            let id = (entry["id"] as? String)?.split(separator: "@").map(String.init) ?? []
            // `synced` is the copy of an organization. A copy for one project is not one for all sessions, and
            // a copy that does not load is not installed.
            guard id.count == 2, id[0] == name, id[1] != "synced",
                  ["user", "managed"].contains(entry["scope"] as? String ?? ""),
                  (entry["errors"] as? [Any])?.isEmpty != false else { return nil }
            // A marketplace in a folder is read in place: then the version of the folder is what sessions run.
            return entry["folderVersion"] as? String ?? entry["version"] as? String
        }
        return versions.max(by: isOlder).map(Personal.version) ?? .missing
    }

    /// The newest copy from claude.ai in one Claude data folder. It only reads, and follows no link below it.
    static func organizationVersion(in dataDir: URL) -> String? {
        var versions: [String] = []
        let root = open(dataDir.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { return nil }
        defer { close(root) }
        guard let sessions = SessionWatch.openFolder("local-agent-mode-sessions", in: root) else { return nil }
        defer { close(sessions) }
        eachFolder(sessions, dataDir.path + "/local-agent-mode-sessions") { account, path in
            eachFolder(account, path) { organization, path in
                guard let rpm = SessionWatch.openFolder("rpm", in: organization) else { return }
                defer { close(rpm) }
                eachFolder(rpm, path + "/rpm") { plugin, path in
                    guard (path as NSString).lastPathComponent.hasPrefix("plugin_"),
                          let manifest = SessionWatch.openFolder(".claude-plugin", in: plugin) else { return }
                    defer { close(manifest) }
                    guard let found = SessionWatch.readFile("plugin.json", in: manifest).flatMap(record),
                          found["name"] as? String == name else { return }
                    versions.append(found["version"] as? String ?? "0")
                }
            }
        }
        return versions.max(by: isOlder)
    }

    /// Each folder in `folder`, which is at `path`, opened, but never through a link.
    private static func eachFolder(_ folder: Int32, _ path: String, _ body: (Int32, String) -> Void) {
        for item in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
            guard let child = SessionWatch.openFolder(item, in: folder) else { continue }
            body(child, path + "/" + item)
            close(child)
        }
    }

    // MARK: The claude program

    /// The Claude Code programs that the Claude app downloaded to these data folders, the newest first.
    static func programs(in dataDirs: [URL]) -> [URL] {
        let fm = FileManager.default
        func items(_ folder: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
        var found: [(version: String, program: URL)] = []
        for dataDir in dataDirs {
            let root = dataDir.appendingPathComponent("claude-code", isDirectory: true)
            for version in items(root) where version.first?.isNumber == true {
                // The program is in the folder of the version, or one folder below it.
                let below = items(root.appendingPathComponent(version))
                for place in [[]] + below.map({ [$0] }) {
                    let parts = ["claude-code", version] + place + ["claude.app", "Contents", "MacOS", "claude"]
                    if let program = plainFile(parts, below: dataDir) { found.append((version, program)) }
                }
            }
        }
        return found.sorted { isOlder($1.version, than: $0.version) }.map(\.program)
    }

    /// The file at `parts` below `root`, if there is one and no link is on the way to it.
    private static func plainFile(_ parts: [String], below root: URL) -> URL? {
        var url = root
        for (index, part) in parts.enumerated() {
            url.appendPathComponent(part)
            var info = stat()
            guard lstat(url.path, &info) == 0,
                  info.st_mode & S_IFMT == (index == parts.count - 1 ? S_IFREG : S_IFDIR) else { return nil }
        }
        return url
    }

    /// Whether Anthropic signed the program, and it is as it was signed.
    static func isSignedByAnthropic(_ program: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecStaticCodeCreateWithPath(program as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// Tells one file from another one at the same path.
    struct FileMark: Equatable {
        private var numbers: [Int64]

        /// Nil: no file, or a link.
        init?(_ file: URL) {
            var info = stat()
            guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            numbers = [Int64(info.st_dev), Int64(bitPattern: info.st_ino), Int64(info.st_size),
                       Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec)]
        }
    }

    /// The claude program, as Clauds runs it. Nothing here is for the main thread.
    struct Claude {
        var program: URL
        /// The file whose signature was checked. A switch can put another one at the same path between two
        /// commands, and that one does not run.
        var mark: FileMark
        /// The folder of Clauds: the copy of the marketplace goes there.
        var folder: URL
        var environment: [String: String]
        /// For each command.
        var timeout: TimeInterval

        struct Result {
            var ok: Bool
            var output = Data()
            /// What the program said when it failed.
            var error = ""
        }

        /// One command, with stdin closed. The environment has none of the variables of a Claude session.
        func run(_ arguments: [String]) -> Result {
            guard FileMark(program) == mark else {
                return Result(ok: false, error: "The files of Claude moved in the meantime. Try again.")
            }
            let fm = FileManager.default
            // Files and not pipes: a process that the program started can hold a pipe open for longer.
            let temporary = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory(),
                                isDirectory: true).appendingPathComponent("clauds-run-\(UUID().uuidString)")
            let out = temporary.appendingPathComponent("out"), err = temporary.appendingPathComponent("err")
            defer { try? fm.removeItem(at: temporary) }
            let process = Process()
            let ended = DispatchSemaphore(value: 0)
            do {
                try fm.createDirectory(at: temporary, withIntermediateDirectories: true)
                try Data().write(to: out)
                try Data().write(to: err)
                process.executableURL = program
                process.arguments = arguments
                // An empty folder, so that no project settings count.
                process.currentDirectoryURL = temporary
                process.environment = environment.filter {
                    !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("ANTHROPIC")
                }.merging(["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"]) { $1 }   // no usage reports for this
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = try FileHandle(forWritingTo: out)
                process.standardError = try FileHandle(forWritingTo: err)
                process.terminationHandler = { _ in ended.signal() }
                try process.run()
            } catch {
                return Result(ok: false, error: error.localizedDescription)
            }
            if ended.wait(timeout: .now() + timeout) == .timedOut {
                process.terminate()
                if ended.wait(timeout: .now() + 2) == .timedOut {
                    kill(process.processIdentifier, SIGKILL)
                    ended.wait()
                }
                return Result(ok: false, error: "The command did not finish in \(Int(timeout)) seconds.")
            }
            let output = (try? Data(contentsOf: out)) ?? Data()
            guard process.terminationStatus != 0 else { return Result(ok: true, output: output) }
            var said = (try? String(contentsOf: err, encoding: .utf8)) ?? ""
            if said.isEmpty { said = String(decoding: output, as: UTF8.self) }
            return Result(ok: false, error: said)
        }

        func personal() -> Personal {
            let result = run(["plugin", "list", "--json"])
            return result.ok ? Plugin.personal(fromList: result.output) : .unknown
        }

        /// Copies the marketplace of the app to the folder of Clauds, and installs or updates from there. Nil:
        /// done. If not, what went wrong. The same commands also move a marketplace with this name from GitHub,
        /// or from another folder, to this one.
        func install(from source: URL, version: String) -> String? {
            let copy = folder.appendingPathComponent("plugin", isDirectory: true)
            do { try Plugin.copyFolder(source, to: copy) } catch { return error.localizedDescription }
            let plugin = "\(Plugin.name)@\(Plugin.marketplace)"
            var said = ""
            for arguments in [["plugin", "marketplace", "add", copy.path],
                              ["plugin", "install", plugin, "--scope", "user"],
                              ["plugin", "update", plugin, "--scope", "user"]] {
                let result = run(arguments)
                guard result.ok else { return result.error }
                said = String(decoding: result.output, as: UTF8.self)
            }
            // The program can end well and keep an old copy: look at what is there now.
            switch personal() {
            case .missing: return said
            case .version(let now): return Plugin.isOlder(now, than: version) ? said : nil
            case .unknown: return nil
            }
        }
    }

    /// Puts a copy of `source` at `destination`. It is written next to it and swapped, so that a half copy
    /// never stands there.
    static func copyFolder(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let next = destination.appendingPathExtension("new")
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: next)   // left by a run that ended early
        try fm.copyItem(at: source, to: next)
        try SessionBackup.exchange(next, destination)
        try? fm.removeItem(at: next)   // the old copy, after a swap
    }

    /// The last lines of an error, at most 300 characters, with the home folder as ~.
    static func shortError(_ error: String, home: String = NSHomeDirectory()) -> String {
        let clean = error.replacingOccurrences(of: home, with: "~").trimmingCharacters(in: .whitespacesAndNewlines)
        var end = String(clean.suffix(300))
        if end.count < clean.count, let line = end.firstIndex(of: "\n") { end = String(end[end.index(after: line)...]) }
        return end
    }

    // MARK: Which window

    /// What is known when a window is chosen.
    struct Facts: Equatable {
        /// The version of the plugin in the app.
        var bundled: String
        var personal: Personal
        /// The claude.ai copy of each saved account, nil where it has none. Also the copy in Claude's folder
        /// when that holds no saved account.
        var organization: [String?]
        var hasProgram: Bool
        /// The version in the app at the last offer.
        var offered: String?
        /// A switch runs or waits, or another question of Clauds is open.
        var isBusy: Bool

        /// A personal copy that is as new as the one in the app.
        var upToDate: String? {
            guard case .version(let version) = personal, !Plugin.isOlder(version, than: bundled) else { return nil }
            return version
        }
    }

    enum Window: Equatable {
        case offer
        case update(old: String)
        case installed(version: String)
        /// The newest and the oldest copy among the accounts. Claude updates the copy of an account only while that
        /// account is in use, so an old copy does not say that its organization needs an upload.
        case organization(newest: String, oldest: String, canInstall: Bool)
        case noProgram
    }

    /// What the offer that comes by itself does now.
    enum Automatic: Equatable {
        case show(Window)
        /// Kept back for now: it comes when the panel closes, or at the next start.
        case later
        case never
    }

    static func automatic(_ facts: Facts) -> Automatic {
        guard facts.organization.allSatisfy({ $0 == nil }), facts.offered != facts.bundled, facts.upToDate == nil
        else { return .never }
        // Without the program it is not known what is installed.
        guard facts.hasProgram, !facts.isBusy, facts.personal != .unknown else { return .later }
        if case .version(let old) = facts.personal { return .show(.update(old: old)) }
        return .show(.offer)
    }

    /// The window of the menu item.
    static func byHand(_ facts: Facts) -> Window {
        let copies = facts.organization.compactMap { $0 }
        if let newest = copies.max(by: isOlder), let oldest = copies.min(by: isOlder) {
            // A personal copy next to an older copy than 1.6.0 would speak two times.
            let canInstall = facts.upToDate == nil && copies.count < facts.organization.count
                && !isOlder(oldest, than: firstThatShares)
            return .organization(newest: newest, oldest: oldest, canInstall: canInstall)
        }
        if let version = facts.upToDate { return .installed(version: version) }
        guard facts.hasProgram else { return .noProgram }
        if case .version(let old) = facts.personal { return .update(old: old) }
        return .offer
    }

    // MARK: Texts

    enum Action { case install, organization, close }

    struct Button: Equatable {
        var title: String
        var action: Action
    }

    struct Message: Equatable {
        var title: String
        var text: String
        /// The first one is the default one.
        var buttons: [Button]
    }

    private static let ok = Button(title: "OK", action: .close)
    private static let notNow = Button(title: "Not Now", action: .close)
    private static let installForMe = Button(title: "Install for Me", action: .install)
    private static let forOrganization = Button(title: "For My Organization…", action: .organization)

    static func message(_ window: Window, bundled: String) -> Message {
        switch window {
        case .offer:
            return Message(
                title: "Add the work log plugin to Claude Code?",
                text: "The worklog-guard plugin is free and comes with Clauds. It asks your open Code sessions to save a work log and pause near a usage limit, before an account switch, and before Claude shortens a long conversation. After a switch, the sessions continue by themselves.\n\nWithout it, Clauds cannot switch by itself while Code sessions are open.\n\nInstall for Me adds it for all Claude accounts on this Mac. If you manage an organization on claude.ai, you can add it for all members instead.",
                buttons: [installForMe, forOrganization, notNow])
        case .update(let old):
            return Message(title: "Update the work log plugin?",
                           text: "Clauds comes with version \(bundled). You have version \(old).",
                           buttons: [Button(title: "Update", action: .install), notNow])
        case .installed(let version):
            return Message(title: "The work log plugin is installed",
                           text: "Version \(version), for all Claude accounts on this Mac.",
                           buttons: [ok, forOrganization])
        case .organization(let newest, let oldest, let canInstall):
            var text = "Version \(newest) comes from claude.ai."
            if isOlder(newest, than: bundled) {
                text += " Clauds comes with version \(bundled). A person who manages the organization can upload it."
            }
            if isOlder(oldest, than: newest) {
                text += "\n\nAt least one of your accounts still has version \(oldest) on this Mac. When you open Claude with that account, Claude gets the version that its organization has."
            }
            if canInstall {
                text += "\n\nNot all of your accounts have it. Install for Me adds it for all Claude accounts on this Mac."
            }
            return Message(title: "Your organization already has the plugin", text: text,
                           buttons: [ok, forOrganization] + (canInstall ? [installForMe] : []))
        case .noProgram:
            return Message(
                title: "Open Claude Code first",
                text: "Clauds installs the plugin with a program that the Claude app downloads. Open the Code tab in the Claude app one time, then try again.",
                buttons: [ok])
        }
    }

    static let done = Message(
        title: "The plugin is installed",
        text: "New Code sessions use it from now on. Sessions that are open now use it after you quit Claude and open it again.",
        buttons: [ok])

    static func failed(_ error: String) -> Message {
        let said = shortError(error)
        return Message(
            title: "The plugin was not installed",
            text: (said.isEmpty ? "" : said + "\n\n")
                + "You can install it yourself in Claude Code:\n/plugin install worklog-guard --marketplace codeFi/clauds",
            buttons: [ok])
    }

    /// Claude Code reads the plugin in the folder of Clauds, so that folder must have its last name first.
    static let folderMoves = Message(
        title: "Close Claude one time first",
        text: "Clauds still uses the data folder of its old name, Claude Switcher. It can move this folder only while Claude is closed.\n\n1. Quit Clauds.\n2. Quit Claude.\n3. Open Clauds, and then Claude.\n\nThen install the plugin.",
        buttons: [ok])

    static func zipName(_ version: String) -> String { "\(name)-\(version).zip" }

    static func upload(_ version: String) -> Message {
        Message(
            title: "Upload the plugin to claude.ai",
            text: "The Finder shows the file \(zipName(version)).\n\n1. On claude.ai, open Organization settings, then Plugins & skills.\n2. Select Add, then Upload a plugin, and choose the file.\n3. Set Default access to Required or Installed by default.\n\nYou need the Owner role.",
            buttons: [ok])
    }
}

/// Shows the windows of the plugin, and does what their buttons say. Nothing installs without a click.
@MainActor
final class PluginOffer {
    /// What it works with. The checks give their own.
    struct World {
        /// `Contents/Resources` of the app.
        var resources: URL?
        /// The folder of Clauds in Application Support.
        var supportDir: URL
        /// False while `supportDir` still has the name of the old app: it moves at a later start (see
        /// `Migration`), and an installed plugin would then be gone.
        var folderStays = true
        /// Claude's data folder, and the data folder of each saved account.
        var folders: @MainActor () -> (claude: URL, accounts: [URL])
        var isTrusted: @Sendable (URL) -> Bool = { Plugin.isSignedByAnthropic($0) }
        var environment = ProcessInfo.processInfo.environment
        var timeout: TimeInterval = 60
        /// The version in the app at the last offer.
        var offered: @MainActor () -> String? = { UserDefaults.standard.string(forKey: PluginOffer.offeredKey) }
        var markOffered: @MainActor (String) -> Void = {
            UserDefaults.standard.set($0, forKey: PluginOffer.offeredKey)
        }
        /// A switch runs or waits, or another question of Clauds is open.
        var isBusy: @MainActor () -> Bool
        var show: @MainActor (Plugin.Message, _ byClick: Bool) -> Plugin.Action = PluginOffer.show
        var reveal: @MainActor (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
        var open: @MainActor (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
        var report: @MainActor (Error) -> Void = { Prompt.error($0) }
    }

    static let offeredKey = "pluginOfferedVersion"

    private let world: World
    /// A window of the plugin is open, or an install runs.
    private var isOpen = false
    /// The look before the offer runs.
    private var isLooking = false
    /// The offer was kept back: it comes when the panel closes.
    private(set) var isWaiting = false

    init(world: World) {
        self.world = world
    }

    /// The offer that comes by itself, one time for each version in the app.
    @discardableResult
    func offer() -> Task<Void, Never>? {
        guard !isLooking, !isOpen, let bundled = Plugin.bundledVersion(world.resources) else { return nil }
        guard world.offered() != bundled else {
            isWaiting = false
            return nil
        }
        // Nothing to look for before the folder has its last name.
        guard world.folderStays else {
            isWaiting = true
            return nil
        }
        isLooking = true
        return Task {
            defer { isLooking = false }
            var facts = await look(bundled)
            // Decided and shown in one step, so that no other question can open in between.
            let action: Plugin.Action? = await onRunLoop { [self] in
                guard !isOpen else { return nil }
                facts.isBusy = isBusy
                facts.offered = world.offered()   // the menu item can have shown it during the look
                let decision = Plugin.automatic(facts)
                isWaiting = decision == .later
                guard case .show(let window) = decision else { return nil }
                // Marked first, so that a crash cannot show it again.
                world.markOffered(bundled)
                isOpen = true
                return world.show(Plugin.message(window, bundled: bundled), false)
            }
            guard let action else { return }
            await perform(action, bundled)
            isOpen = false
        }
    }

    /// Not the time for an offer that comes by itself.
    var isBusy: Bool { !world.folderStays || world.isBusy() }

    func panelClosed() {
        if isWaiting { offer() }
    }

    /// The menu item "Work Log Plugin…".
    @discardableResult
    func openByHand() -> Task<Void, Never>? {
        guard !isOpen else { return nil }
        isOpen = true
        return Task {
            defer { isOpen = false }
            guard let bundled = Plugin.bundledVersion(world.resources) else {
                _ = await show(Plugin.failed(""))
                return
            }
            let window = Plugin.byHand(await look(bundled))
            // The user saw the offer: it does not come by itself after that.
            switch window {
            case .offer, .update:
                guard world.folderStays else {
                    _ = await show(Plugin.folderMoves)
                    return
                }
                world.markOffered(bundled)
                isWaiting = false
            default: break
            }
            await perform(await show(Plugin.message(window, bundled: bundled)), bundled)
        }
    }

    /// Reads what is there. It changes nothing.
    private func look(_ bundled: String) async -> Plugin.Facts {
        let folders = world.folders()
        let claude = findClaude(folders)
        let offered = world.offered()
        return await Task.detached {
            var organization = folders.accounts.map { Plugin.organizationVersion(in: $0) }
            if !folders.accounts.contains(folders.claude),
               let version = Plugin.organizationVersion(in: folders.claude) {
                organization.append(version)
            }
            let program = claude()
            return Plugin.Facts(bundled: bundled, personal: program?.personal() ?? .unknown,
                                organization: organization, hasProgram: program != nil, offered: offered,
                                isBusy: false)
        }.value
    }

    /// The newest claude program that Anthropic signed. Looked up again before each use: a switch moves the
    /// data folders.
    private func findClaude(_ folders: (claude: URL, accounts: [URL])) -> @Sendable () -> Plugin.Claude? {
        let dataDirs = [folders.claude] + folders.accounts.filter { $0 != folders.claude }
        let (folder, isTrusted, environment, timeout) =
            (world.supportDir, world.isTrusted, world.environment, world.timeout)
        return {
            for program in Plugin.programs(in: dataDirs) {
                // The mark first: a file that comes after it is not the one that is marked.
                guard let mark = Plugin.FileMark(program), isTrusted(program) else { continue }
                return Plugin.Claude(program: program, mark: mark, folder: folder, environment: environment,
                                     timeout: timeout)
            }
            return nil
        }
    }

    private func perform(_ action: Plugin.Action, _ bundled: String) async {
        switch action {
        case .close:
            return
        case .install:
            guard world.folderStays else {
                _ = await show(Plugin.folderMoves)
                return
            }
            let claude = findClaude(world.folders())
            guard let source = world.resources?.appendingPathComponent("plugin", isDirectory: true),
                  let program = await Task.detached(operation: { claude() }).value else {
                _ = await show(Plugin.message(.noProgram, bundled: bundled))
                return
            }
            let error = await Task.detached { program.install(from: source, version: bundled) }.value
            _ = await show(error.map(Plugin.failed) ?? Plugin.done)
        case .organization:
            let fm = FileManager.default
            let zip = world.supportDir.appendingPathComponent(Plugin.zipName(bundled))
            do {
                guard let source = world.resources?.appendingPathComponent(Plugin.zipName(bundled)) else { return }
                try fm.createDirectory(at: world.supportDir, withIntermediateDirectories: true)
                try? fm.removeItem(at: zip)
                try fm.copyItem(at: source, to: zip)
            } catch {
                await onRunLoop { [self] in world.report(error) }
                return
            }
            world.reveal(zip)
            world.open(Plugin.claudeAI)
            _ = await show(Plugin.upload(bundled))
        }
    }

    /// A window that the user asked for.
    private func show(_ message: Plugin.Message) async -> Plugin.Action {
        await onRunLoop { [self] in world.show(message, true) }
    }

    /// From the run loop: a window that waits for its answer in a Task would stop the main queue.
    private func onRunLoop<Value>(_ work: @escaping @MainActor () -> Value) async -> Value {
        await withCheckedContinuation { done in Prompt.later { done.resume(returning: work()) } }
    }

    // MARK: The window

    /// The window, not yet on the screen. One that comes without a click: Return presses nothing, so that
    /// only a click installs.
    static func alert(_ message: Plugin.Message, byClick: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = message.title
        alert.informativeText = message.text
        for (index, item) in message.buttons.enumerated() {
            let button = alert.addButton(withTitle: item.title)
            if index == 0, !byClick { button.keyEquivalent = "" }
            // Escape. NSAlert gives it only to a button named "Cancel".
            if index > 0, item.title == "Not Now" { button.keyEquivalent = "\u{1b}" }
        }
        return alert
    }

    static func show(_ message: Plugin.Message, byClick: Bool) -> Plugin.Action {
        NSApp.activate(ignoringOtherApps: true)
        let response = alert(message, byClick: byClick).runModal()
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return message.buttons.indices.contains(index) ? message.buttons[index].action : .close
    }
}
