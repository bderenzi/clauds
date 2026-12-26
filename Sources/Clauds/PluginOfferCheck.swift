import AppKit

/// Part of --safe-switch-check: the worklog-guard plugin that comes with the app. Made-up folders, a fake
/// claude program and fakes for the windows. It never runs the real program and never looks at the real
/// folders of the user.
@MainActor
enum PluginOfferCheck {
    typealias Expect = (String, Bool) -> Void

    static func run(_ expect: Expect) async {
        // TMPDIR first: a sandbox gives its own temporary folder there.
        let temporary = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        let folder = URL(fileURLWithPath: temporary, isDirectory: true)
            .appendingPathComponent("clauds-plugin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        checkVersions(expect)
        checkList(expect)
        checkChoice(expect)
        checkTexts(expect)
        checkFinder(expect, folder.appendingPathComponent("find"))
        checkSignature(expect, folder.appendingPathComponent("sign"))
        checkInstall(expect, folder.appendingPathComponent("install"))
        await checkOffer(expect, folder.appendingPathComponent("offer"))
    }

    private static func write(_ text: String, to file: URL, mode: Int = 0o600) {
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: file.path, contents: Data(text.utf8), attributes: [.posixPermissions: mode])
    }

    private static func read(_ file: URL) -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    // MARK: Pure parts

    private static func checkVersions(_ expect: Expect) {
        for (old, new) in [("2.1.99", "2.1.358"), ("1.6.0", "1.7.0"), ("1.9.0", "1.10.0"), ("1.7", "1.7.1"),
                           ("0", "1.0.0")] {
            expect("\(old) is older than \(new)", Plugin.isOlder(old, than: new) && !Plugin.isOlder(new, than: old))
        }
        expect("equal versions", !Plugin.isOlder("1.7.0", than: "1.7.0") && !Plugin.isOlder("1.7", than: "1.7.0"))
    }

    private static func checkList(_ expect: Expect) {
        func entry(_ id: String, _ version: String, scope: String = "user", extra: String = "") -> String {
            "{\"id\":\"\(id)\",\"version\":\"\(version)\",\"scope\":\"\(scope)\",\"enabled\":true\(extra)}"
        }
        func personal(_ entries: String...) -> Plugin.Personal {
            Plugin.personal(fromList: Data("[\(entries.joined(separator: ","))]".utf8))
        }
        expect("an empty list: missing", personal() == .missing)
        expect("the copy of this marketplace", personal(entry("worklog-guard@clauds", "1.6.0")) == .version("1.6.0"))
        expect("a copy of another marketplace counts",
               personal(entry("worklog-guard@mine", "1.5.0")) == .version("1.5.0"))
        expect("a managed copy counts",
               personal(entry("worklog-guard@clauds", "1.6.0", scope: "managed")) == .version("1.6.0"))
        expect("a folder marketplace: the folder's version runs",
               personal(entry("worklog-guard@clauds", "1.6.0", extra: ",\"folderVersion\":\"1.7.0\"")) == .version("1.7.0"))
        expect("the newest of two", personal(entry("worklog-guard@a", "1.6.0"), entry("worklog-guard@b", "1.10.0"))
               == .version("1.10.0"))
        for (name, other) in [("a synced copy", entry("worklog-guard@synced", "1.7.0")),
                              ("a copy for one project", entry("worklog-guard@clauds", "1.7.0", scope: "project")),
                              ("a local copy", entry("worklog-guard@clauds", "1.7.0", scope: "local")),
                              ("a copy that does not load",
                               entry("worklog-guard@clauds", "1.7.0", extra: ",\"errors\":[\"cache-miss\"]")),
                              ("another plugin", entry("other@clauds", "1.7.0")),
                              ("a built-in one", entry("worklog-guard@builtin", "1.7.0", scope: "builtin"))] {
            expect("\(name) is not the user's copy", personal(other) == .missing)
        }
        for broken in ["", "not json", "{\"a\":1}", "[1]"] {
            expect("\(broken): not known", Plugin.personal(fromList: Data(broken.utf8)) == .unknown)
        }
    }

    private static func facts(personal: Plugin.Personal = .missing, organization: [String?] = [nil, nil],
                              program: Bool = true, offered: String? = nil, busy: Bool = false) -> Plugin.Facts {
        .init(bundled: "1.7.0", personal: personal, organization: organization, hasProgram: program,
              offered: offered, isBusy: busy)
    }

    private static func checkChoice(_ expect: Expect) {
        let automatic: [(String, Plugin.Facts, Plugin.Automatic)] = [
            ("nothing there", facts(), .show(.offer)),
            ("no saved account", facts(organization: []), .show(.offer)),
            ("an old personal copy", facts(personal: .version("1.6.0")), .show(.update(old: "1.6.0"))),
            ("the same version", facts(personal: .version("1.7.0")), .never),
            ("a newer version", facts(personal: .version("1.8.0")), .never),
            ("a claude.ai copy", facts(organization: [nil, "1.5.0"]), .never),
            ("a claude.ai copy and no program", facts(organization: ["1.7.0"], program: false), .never),
            ("offered for this version", facts(offered: "1.7.0"), .never),
            ("offered for an older version", facts(offered: "1.6.0"), .show(.offer)),
            ("no program", facts(program: false), .later),
            ("busy", facts(busy: true), .later),
            ("the list could not be read", facts(personal: .unknown), .later),
            ("busy and up to date", facts(personal: .version("1.7.0"), busy: true), .never),
        ]
        for (name, value, result) in automatic {
            expect("automatic, \(name)", Plugin.automatic(value) == result)
        }
        let byHand: [(String, Plugin.Facts, Plugin.Window)] = [
            ("nothing there", facts(), .offer),
            ("offered and busy do not count", facts(offered: "1.7.0", busy: true), .offer),
            ("the list could not be read", facts(personal: .unknown), .offer),
            ("an old personal copy", facts(personal: .version("1.6.0")), .update(old: "1.6.0")),
            ("up to date", facts(personal: .version("1.7.0")), .installed(version: "1.7.0")),
            ("no program", facts(program: false), .noProgram),
            ("an old copy and no program", facts(personal: .version("1.6.0"), program: false), .noProgram),
            ("claude.ai for all accounts", facts(organization: ["1.7.0", "1.7.0"]),
             .organization(newest: "1.7.0", oldest: "1.7.0", canInstall: false)),
            ("claude.ai for some accounts", facts(organization: ["1.7.0", nil]),
             .organization(newest: "1.7.0", oldest: "1.7.0", canInstall: true)),
            ("the newest and the oldest claude.ai copy", facts(organization: ["1.6.0", "1.7.0", "1.6.5", nil]),
             .organization(newest: "1.7.0", oldest: "1.6.0", canInstall: true)),
            ("one claude.ai copy before 1.6.0, and an account without one", facts(organization: ["1.7.0", "1.5.0", nil]),
             .organization(newest: "1.7.0", oldest: "1.5.0", canInstall: false)),
            ("a claude.ai copy before 1.6.0", facts(organization: ["1.5.0", nil]),
             .organization(newest: "1.5.0", oldest: "1.5.0", canInstall: false)),
            ("some accounts, and a personal copy that is up to date",
             facts(personal: .version("1.7.0"), organization: ["1.7.0", nil]),
             .organization(newest: "1.7.0", oldest: "1.7.0", canInstall: false)),
            ("some accounts, and an old personal copy",
             facts(personal: .version("1.6.0"), organization: ["1.6.0", nil]),
             .organization(newest: "1.6.0", oldest: "1.6.0", canInstall: true)),
        ]
        for (name, value, window) in byHand {
            expect("by hand, \(name)", Plugin.byHand(value) == window)
        }
    }

    private static func checkTexts(_ expect: Expect) {
        func message(_ window: Plugin.Window) -> Plugin.Message { Plugin.message(window, bundled: "1.7.0") }
        func titles(_ message: Plugin.Message) -> [String] { message.buttons.map(\.title) }
        expect("the offer's buttons", titles(message(.offer)) == ["Install for Me", "For My Organization…", "Not Now"])
        expect("the update names both versions", message(.update(old: "1.6.0")).text
               == "Clauds comes with version 1.7.0. You have version 1.6.0.")
        expect("claude.ai, up to date", message(.organization(newest: "1.7.0", oldest: "1.7.0", canInstall: false)).text
               == "Version 1.7.0 comes from claude.ai.")
        let older = message(.organization(newest: "1.6.0", oldest: "1.6.0", canInstall: true))
        expect("claude.ai, older, and not all accounts", older.text == "Version 1.6.0 comes from claude.ai. Clauds comes with version 1.7.0. A person who manages the organization can upload it.\n\nNot all of your accounts have it. Install for Me adds it for all Claude accounts on this Mac."
               && titles(older) == ["OK", "For My Organization…", "Install for Me"])
        expect("claude.ai, up to date, and an account with an old copy",
               message(.organization(newest: "1.7.0", oldest: "1.5.0", canInstall: false)).text == "Version 1.7.0 comes from claude.ai.\n\nAt least one of your accounts still has version 1.5.0 on this Mac. When you open Claude with that account, Claude gets the version that its organization has.")
        expect("claude.ai, older, an older copy, and not all accounts",
               message(.organization(newest: "1.6.1", oldest: "1.6.0", canInstall: true)).text == "Version 1.6.1 comes from claude.ai. Clauds comes with version 1.7.0. A person who manages the organization can upload it.\n\nAt least one of your accounts still has version 1.6.0 on this Mac. When you open Claude with that account, Claude gets the version that its organization has.\n\nNot all of your accounts have it. Install for Me adds it for all Claude accounts on this Mac.")

        let home = "/Users/someone"
        expect("the home folder is ~", Plugin.shortError("\(home)/.claude is not there\n", home: home)
               == "~/.claude is not there")
        let long = (1...40).map { "line \($0) of the error" }.joined(separator: "\n")
        let short = Plugin.shortError(long, home: home)
        expect("only the last lines, whole ones", short.count <= 300 && short.count > 250 && short.hasPrefix("line ")
               && short.hasSuffix("line 40 of the error"))
        expect("one very long line is cut at 300", Plugin.shortError(String(repeating: "x", count: 900), home: home).count == 300)
        expect("the failed window", Plugin.failed("boom").text
               == "boom\n\nYou can install it yourself in Claude Code:\n/plugin install worklog-guard --marketplace codeFi/clauds"
               && Plugin.failed("").text.hasPrefix("You can install it yourself"))
        expect("the upload window names the file", Plugin.upload("1.7.0").text
               .hasPrefix("The Finder shows the file worklog-guard-1.7.0.zip.\n\n1. On claude.ai"))

        // Only a click installs: Return presses nothing in a window that comes by itself.
        let byItself = PluginOffer.alert(message(.offer), byClick: false)
        byItself.layout()   // the window lays it out again before it shows
        let alone = byItself.buttons.map(\.keyEquivalent)
        let clicked = PluginOffer.alert(message(.offer), byClick: true).buttons.map(\.keyEquivalent)
        expect("by itself, Return does not install", alone.first == "" && alone.last == "\u{1b}"
               && byItself.window.defaultButtonCell == nil)
        expect("after a click, Return takes the first button", clicked.first == "\r" && clicked.last == "\u{1b}")
    }

    // MARK: Folders

    private static func checkFinder(_ expect: Expect, _ root: URL) {
        let fm = FileManager.default
        let claude = root.appendingPathComponent("Claude"), other = root.appendingPathComponent("profile")
        let tail = "claude.app/Contents/MacOS/claude"
        write("", to: claude.appendingPathComponent("claude-code/2.1.99/\(tail)"))
        write("", to: claude.appendingPathComponent("claude-code/2.1.358/2e91923ba1d1/\(tail)"))
        write("", to: other.appendingPathComponent("claude-code/2.1.400/\(tail)"))
        write("", to: claude.appendingPathComponent("claude-code/.verified/\(tail)"))
        write("", to: claude.appendingPathComponent("claude-code/2.1.500/claude.app/Contents/MacOS/other"))
        let away = root.appendingPathComponent("away")
        write("", to: away.appendingPathComponent(tail))
        try? fm.createSymbolicLink(at: claude.appendingPathComponent("claude-code/9.0.0"), withDestinationURL: away)
        try? fm.createDirectory(at: claude.appendingPathComponent("claude-code/9.0.1/claude.app/Contents/MacOS"),
                                withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: claude.appendingPathComponent("claude-code/9.0.1/\(tail)"),
                                   withDestinationURL: away.appendingPathComponent(tail))
        let found = Plugin.programs(in: [claude, other, root.appendingPathComponent("nothing")])
            .map { String($0.path.dropFirst(root.path.count + 1)) }
        expect("the programs, newest first, and none through a link", found == [
            "profile/claude-code/2.1.400/\(tail)",
            "Claude/claude-code/2.1.358/2e91923ba1d1/\(tail)",
            "Claude/claude-code/2.1.99/\(tail)",
        ])

        let data = root.appendingPathComponent("data")
        let sessions = data.appendingPathComponent("local-agent-mode-sessions")
        func plugin(_ place: String, _ name: String, _ version: String) {
            write("{\"name\":\"\(name)\",\"version\":\"\(version)\"}",
                  to: sessions.appendingPathComponent("\(place)/.claude-plugin/plugin.json"))
        }
        expect("no data folder: no copy", Plugin.organizationVersion(in: data) == nil)
        plugin("u1/o1/rpm/plugin_a", "other", "9.0.0")
        write("{broken", to: sessions.appendingPathComponent("u1/o1/rpm/plugin_b/.claude-plugin/plugin.json"))
        plugin("u1/o1/rpm/notaplugin", "worklog-guard", "9.0.0")
        plugin("u1/o1/elsewhere/plugin_c", "worklog-guard", "9.0.0")
        expect("other plugins, broken files and other places: no copy", Plugin.organizationVersion(in: data) == nil)
        plugin("u1/o1/rpm/plugin_d", "worklog-guard", "1.6.0")
        expect("the claude.ai copy", Plugin.organizationVersion(in: data) == "1.6.0")
        plugin("u2/o2/rpm/plugin_e", "worklog-guard", "1.7.0")
        expect("the newest of two organizations", Plugin.organizationVersion(in: data) == "1.7.0")
        let outside = root.appendingPathComponent("outside")
        write("{\"name\":\"worklog-guard\",\"version\":\"5.0.0\"}",
              to: outside.appendingPathComponent("o/rpm/plugin_f/.claude-plugin/plugin.json"))
        try? fm.createSymbolicLink(at: sessions.appendingPathComponent("linked"), withDestinationURL: outside)
        try? fm.createSymbolicLink(at: sessions.appendingPathComponent("u1/o1/rpm/plugin_g"),
                                   withDestinationURL: outside.appendingPathComponent("o/rpm/plugin_f"))
        expect("no link is followed", Plugin.organizationVersion(in: data) == "1.7.0")

        let resources = root.appendingPathComponent("Resources")
        expect("a build without the plugin has no version", Plugin.bundledVersion(resources) == nil
               && Plugin.bundledVersion(nil) == nil)
        write("{\"name\":\"worklog-guard\",\"version\":\"1.7.0\"}",
              to: resources.appendingPathComponent("plugin/plugin/worklog-guard/.claude-plugin/plugin.json"))
        expect("the version of the app's plugin", Plugin.bundledVersion(resources) == "1.7.0")
    }

    /// The real check of the signature. A program that Anthropic signed is not here to try it with.
    private static func checkSignature(_ expect: Expect, _ root: URL) {
        let script = root.appendingPathComponent("claude")
        write("#!/bin/sh\n", to: script, mode: 0o700)
        expect("an unsigned script is refused", !Plugin.isSignedByAnthropic(script))
        expect("a program of another signer is refused", !Plugin.isSignedByAnthropic(URL(fileURLWithPath: "/bin/ls")))
        expect("no file is refused", !Plugin.isSignedByAnthropic(root.appendingPathComponent("nothing")))
    }

    // MARK: A fake claude program

    /// A script that does what the four commands do, as far as Clauds looks. What it does is set by files in
    /// `box`: `list` (the JSON), `new` (the JSON after an update), `fail`, `hang` and `stubborn`. `log` gets the
    /// commands, `env` the environment, `input` what came on stdin.
    private static func fake(_ box: URL) -> URL {
        let program = box.appendingPathComponent("claude")
        write("""
        #!/bin/sh
        box='\(box.path)'
        echo "$@" >> "$box/log"
        /usr/bin/env > "$box/env"
        /bin/cat > "$box/input"
        if [ -f "$box/stubborn" ]; then trap '' TERM; exec /bin/sleep 20; fi
        if [ -f "$box/hang" ]; then exec /bin/sleep 20; fi
        if [ -f "$box/fail" ] && [ "$2" = "$(/bin/cat "$box/fail")" ]; then
          echo "Failed to $2 in $HOME/x" >&2; exit 1
        fi
        if [ "$2" = "update" ] && [ -f "$box/new" ]; then /bin/cp "$box/new" "$box/list"; fi
        if [ "$2" = "list" ]; then /bin/cat "$box/list" 2>/dev/null || echo '[]'; fi
        exit 0
        """, to: program, mode: 0o700)
        return program
    }

    private static func list(_ version: String) -> String {
        "[{\"id\":\"worklog-guard@clauds\",\"version\":\"\(version)\",\"scope\":\"user\"}]"
    }

    private static func checkInstall(_ expect: Expect, _ root: URL) {
        let fm = FileManager.default
        let box = root.appendingPathComponent("box"), support = root.appendingPathComponent("support")
        let source = root.appendingPathComponent("source")
        write("new", to: source.appendingPathComponent("plugin/worklog-guard/hooks/run.sh"), mode: 0o755)
        let copy = support.appendingPathComponent("plugin")
        write("old", to: copy.appendingPathComponent("old-file"))
        write("half", to: support.appendingPathComponent("plugin.new/half-file"))
        write("", to: box.appendingPathComponent("list"))
        write(list("1.6.0"), to: box.appendingPathComponent("list"))
        write(list("1.7.0"), to: box.appendingPathComponent("new"))
        let program = fake(box)
        let claude = Plugin.Claude(program: program, mark: Plugin.FileMark(program)!, folder: support, environment: [
            "HOME": root.path, "PATH": "/usr/bin:/bin", "CLAUDECODE": "1", "CLAUDE_CONFIG_DIR": "/nowhere",
            "ANTHROPIC_API_KEY": "secret", "KEPT": "yes",
        ], timeout: 10)

        expect("an install that works", claude.install(from: source, version: "1.7.0") == nil)
        expect("the commands", read(box.appendingPathComponent("log")) == """
        plugin marketplace add \(copy.path)
        plugin install worklog-guard@clauds --scope user
        plugin update worklog-guard@clauds --scope user
        plugin list --json

        """)
        let environment = read(box.appendingPathComponent("env"))
        let ofClaude = environment.split(separator: "\n").filter { $0.contains("CLAUDE") || $0.contains("ANTHROPIC") }
        expect("no variable of a Claude session, and no usage reports", environment.contains("KEPT=yes")
               && ofClaude == ["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1"])
        expect("stdin is closed", fm.fileExists(atPath: box.appendingPathComponent("input").path)
               && read(box.appendingPathComponent("input")).isEmpty)
        let run = copy.appendingPathComponent("plugin/worklog-guard/hooks/run.sh")
        expect("the copy is in place, with its execute bit", read(run) == "new" && fm.isExecutableFile(atPath: run.path)
               && !fm.fileExists(atPath: copy.appendingPathComponent("old-file").path)
               && (try? fm.contentsOfDirectory(atPath: support.path)) == ["plugin"])

        write("install", to: box.appendingPathComponent("fail"))
        write("", to: box.appendingPathComponent("log"))
        let error = claude.install(from: source, version: "1.7.0")
        expect("a command that fails gives its error", error == "Failed to install in \(root.path)/x\n")
        expect("and no command comes after it",
               read(box.appendingPathComponent("log")).split(separator: "\n").count == 2)
        try? fm.removeItem(at: box.appendingPathComponent("fail"))

        try? fm.removeItem(at: box.appendingPathComponent("new"))
        write(list("1.6.0"), to: box.appendingPathComponent("list"))
        expect("commands that end well and keep the old copy are not done",
               claude.install(from: source, version: "1.7.0") != nil)
        write("[]", to: box.appendingPathComponent("list"))
        expect("commands that end well and install nothing are not done",
               claude.install(from: source, version: "1.7.0") != nil)

        expect("without the source, nothing changes", claude.install(from: root.appendingPathComponent("none"),
                                                                     version: "1.7.0") != nil
               && read(run) == "new")

        for file in ["hang", "stubborn"] {
            write("", to: box.appendingPathComponent(file))
            var slow = claude
            slow.timeout = 1
            let start = Date()
            let result = slow.install(from: source, version: "1.7.0")
            expect("a program that \(file == "hang" ? "hangs" : "ignores the request to end") is stopped",
                   result == "The command did not finish in 1 seconds." && Date().timeIntervalSince(start) < 6)
            try? fm.removeItem(at: box.appendingPathComponent(file))
        }

        // Another file at the path during the install: the commands after it do not run.
        write(list("1.7.0"), to: box.appendingPathComponent("list"))
        write("", to: box.appendingPathComponent("log"))
        write(read(program).replacingOccurrences(of: "exit 0", with: """
        if [ "$2" = "marketplace" ]; then /bin/cp "$box/claude" "$box/other"; /bin/mv "$box/other" "$box/claude"; fi
        exit 0
        """), to: program, mode: 0o700)
        var swapped = claude
        swapped.mark = Plugin.FileMark(program)!
        expect("a program that another one replaced does not run",
               swapped.install(from: source, version: "1.7.0") == "The files of Claude moved in the meantime. Try again."
               && read(box.appendingPathComponent("log")).split(separator: "\n").count == 1)
        let link = box.appendingPathComponent("link")
        try? fm.createSymbolicLink(at: link, withDestinationURL: program)
        expect("a link has no mark", Plugin.FileMark(link) == nil)

        var gone = claude
        gone.program = root.appendingPathComponent("no-program")
        expect("no program: an error, not a stop", gone.install(from: source, version: "1.7.0") != nil)
    }

    // MARK: The windows, one after the other

    private final class Screen {
        var shown: [(message: Plugin.Message, byClick: Bool, marked: String?)] = []
        var answers: [Plugin.Action] = []
        var revealed: [URL] = []
        var opened: [URL] = []
        var offered: String?
        var isBusy = false
        var errors = 0
        var titles: [String] { shown.map(\.message.title) }
    }

    private static func checkOffer(_ expect: Expect, _ root: URL) async {
        let fm = FileManager.default
        func world(_ name: String, trusted: Bool = true, list: String = "[]")
            -> (PluginOffer.World, Screen, URL) {
            let base = root.appendingPathComponent(name)
            let resources = base.appendingPathComponent("Resources"), claude = base.appendingPathComponent("Claude")
            let box = base.appendingPathComponent("box")
            write("{\"name\":\"worklog-guard\",\"version\":\"1.7.0\"}",
                  to: resources.appendingPathComponent("plugin/plugin/worklog-guard/.claude-plugin/plugin.json"))
            write("zip", to: resources.appendingPathComponent("worklog-guard-1.7.0.zip"))
            write(list, to: box.appendingPathComponent("list"))
            write(Self.list("1.7.0"), to: box.appendingPathComponent("new"))
            let program = claude.appendingPathComponent("claude-code/2.1.358/claude.app/Contents/MacOS/claude")
            try? fm.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: fake(box), to: program)
            let screen = Screen()
            var world = PluginOffer.World(
                resources: resources, supportDir: base.appendingPathComponent("support"),
                folders: { (claude, [claude, base.appendingPathComponent("profile")]) },
                isBusy: { screen.isBusy })
            world.isTrusted = { _ in trusted }
            world.environment = ["HOME": base.path]
            world.offered = { screen.offered }
            world.markOffered = { screen.offered = $0 }
            world.show = { message, byClick in
                screen.shown.append((message, byClick, screen.offered))
                return screen.answers.isEmpty ? .close : screen.answers.removeFirst()
            }
            world.reveal = { screen.revealed.append($0) }
            world.open = { screen.opened.append($0) }
            world.report = { _ in screen.errors += 1 }
            return (world, screen, box)
        }
        func commands(_ box: URL) -> [String] {
            read(box.appendingPathComponent("log")).split(separator: "\n").map {
                $0.split(separator: " ").prefix(3).joined(separator: " ")
            }
        }
        let installing = ["plugin list --json", "plugin marketplace add", "plugin install worklog-guard@clauds",
                          "plugin update worklog-guard@clauds", "plugin list --json"]

        let (no, noScreen, noBox) = world("no")
        let refused = PluginOffer(world: no)
        await refused.offer()?.value
        expect("the offer comes by itself, marked before it is shown", noScreen.titles
               == ["Add the work log plugin to Claude Code?"] && noScreen.shown.first?.marked == "1.7.0"
               && noScreen.shown.first?.byClick == false)
        await refused.offer()?.value
        await PluginOffer(world: no).offer()?.value
        expect("after No it does not come again, also after a new start", noScreen.shown.count == 1)
        expect("and nothing is installed", commands(noBox) == ["plugin list --json"])

        let (yes, yesScreen, yesBox) = world("yes")
        yesScreen.answers = [.install]
        await PluginOffer(world: yes).offer()?.value
        expect("Install for Me installs, then says so", commands(yesBox) == installing
               && yesScreen.titles == ["Add the work log plugin to Claude Code?", "The plugin is installed"])

        let (old, oldScreen, oldBox) = world("old", list: list("1.6.0"))
        oldScreen.answers = [.install]
        await PluginOffer(world: old).offer()?.value
        expect("an old copy: the update", commands(oldBox) == installing
               && oldScreen.titles == ["Update the work log plugin?", "The plugin is installed"])

        let (broken, brokenScreen, brokenBox) = world("broken")
        write("install", to: brokenBox.appendingPathComponent("fail"))
        brokenScreen.answers = [.install]
        await PluginOffer(world: broken).offer()?.value
        expect("a failed install says what went wrong", brokenScreen.titles.last == "The plugin was not installed"
               && brokenScreen.shown.last?.message.text.hasPrefix("Failed to install in ") == true)

        let (busy, busyScreen, _) = world("busy")
        busyScreen.isBusy = true
        let later = PluginOffer(world: busy)
        await later.offer()?.value
        expect("busy: not shown, not marked, waiting", busyScreen.shown.isEmpty && busyScreen.offered == nil
               && later.isWaiting)
        busyScreen.isBusy = false
        later.panelClosed()
        for _ in 0..<200 where busyScreen.shown.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        expect("it comes when the panel closes", busyScreen.shown.count == 1 && !later.isWaiting)

        // The folder of the old app name moves later: nothing is installed from it.
        let (moves, movesScreen, movesBox) = world("moves")
        var oldName = moves
        oldName.folderStays = false
        let early = PluginOffer(world: oldName)
        await early.offer()?.value
        early.panelClosed()
        expect("in the old folder: no offer yet, and no look for the plugin", movesScreen.shown.isEmpty
               && movesScreen.offered == nil && early.isWaiting && commands(movesBox).isEmpty)
        await early.openByHand()?.value
        expect("by hand it says what to do, and the offer still comes", movesScreen.titles == ["Close Claude one time first"]
               && movesScreen.offered == nil)
        write("{\"name\":\"worklog-guard\",\"version\":\"1.7.0\"}", to: root.appendingPathComponent(
            "moves/profile/local-agent-mode-sessions/u/o/rpm/plugin_1/.claude-plugin/plugin.json"))
        var some = oldName
        let folders = root.appendingPathComponent("moves")
        some.folders = { (folders.appendingPathComponent("Claude"),
                          [folders.appendingPathComponent("Claude"), folders.appendingPathComponent("profile")]) }
        movesScreen.shown = []
        movesScreen.answers = [.install]
        await PluginOffer(world: some).openByHand()?.value
        expect("also for Install for Me next to a claude.ai copy", movesScreen.titles
               == ["Your organization already has the plugin", "Close Claude one time first"]
               && !commands(movesBox).contains { $0.hasPrefix("plugin install") })

        let (quiet, quietScreen, quietBox) = world("quiet")
        let idle = PluginOffer(world: quiet)
        idle.panelClosed()
        try? await Task.sleep(for: .milliseconds(100))
        expect("a closed panel alone brings no offer", quietScreen.shown.isEmpty && commands(quietBox).isEmpty)

        let (org, orgScreen, _) = world("org")
        write("{\"name\":\"worklog-guard\",\"version\":\"1.7.0\"}", to: root.appendingPathComponent(
            "org/profile/local-agent-mode-sessions/u/o/rpm/plugin_1/.claude-plugin/plugin.json"))
        let organization = PluginOffer(world: org)
        await organization.offer()?.value
        expect("a claude.ai copy of one account: no offer", orgScreen.shown.isEmpty && !organization.isWaiting)
        await organization.openByHand()?.value
        expect("by hand, it says where the copy comes from", orgScreen.titles == ["Your organization already has the plugin"]
               && orgScreen.shown.first?.byClick == true && orgScreen.shown.first?.message.buttons.count == 3)

        let (untrusted, untrustedScreen, untrustedBox) = world("untrusted", trusted: false)
        let refusing = PluginOffer(world: untrusted)
        await refusing.offer()?.value
        expect("a program that is not Anthropic's: no offer, and it comes later",
               untrustedScreen.shown.isEmpty && refusing.isWaiting)
        await refusing.openByHand()?.value
        expect("and by hand it is as if there were none", untrustedScreen.titles == ["Open Claude Code first"])
        expect("and it is never run", commands(untrustedBox).isEmpty)

        let (hand, handScreen, handBox) = world("hand", list: list("1.7.0"))
        handScreen.answers = [.organization]
        await PluginOffer(world: hand).openByHand()?.value
        let zip = root.appendingPathComponent("hand/support/worklog-guard-1.7.0.zip")
        expect("For My Organization: the zip, the Finder, claude.ai, the steps", read(zip) == "zip"
               && handScreen.revealed == [zip] && handScreen.opened == [URL(string: "https://claude.ai")!]
               && handScreen.titles == ["The work log plugin is installed", "Upload the plugin to claude.ai"]
               && commands(handBox) == ["plugin list --json"])

        let (seen, seenScreen, _) = world("seen")
        let once = PluginOffer(world: seen)
        await once.openByHand()?.value
        await once.offer()?.value
        expect("after the offer by hand, it does not come by itself", seenScreen.shown.count == 1)

        let (bare, bareScreen, _) = world("bare")
        var without = bare
        without.resources = root.appendingPathComponent("nothing")
        let development = PluginOffer(world: without)
        await development.offer()?.value
        expect("a build without the plugin offers nothing", bareScreen.shown.isEmpty)
        await development.openByHand()?.value
        expect("and by hand it says so", bareScreen.titles == ["The plugin was not installed"])
    }
}
