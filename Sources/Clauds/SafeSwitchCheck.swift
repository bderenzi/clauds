import AppKit
import Darwin
import SwiftUI

/// Check hook: Clauds --safe-switch-check. Runs the safe switch as the app runs it: the real session
/// reader and file writer on temporary folders, a fake clock, and fakes for the question, the quit,
/// Claude and the links. It never looks at the real folders of the user.
@MainActor
enum SafeSwitchCheck {
    static func run() async -> [String] {
        var failures: [String] = []
        func expect(_ name: String, _ ok: Bool) { if !ok { failures.append(name) } }
        checkSavedState(expect)
        checkStopFile(expect)
        await checkStopSetting(expect)
        await checkStopSwitch(expect)
        checkDecision(expect)
        checkIds(expect)
        checkReader(expect)
        checkFiles(expect)
        await checkAutomatic(expect)
        await checkQuestions(expect)
        await checkChanges(expect)
        await checkAskMode(expect)
        await checkByHand(expect)
        checkReset(expect)
        checkStops(expect)
        checkSwap(expect)
        await checkFailedSwitch(expect)
        await checkPausedStay(expect)
        checkClock(expect)
        checkOpenQuestion(expect)
        await checkNoNumbers(expect)
        checkTexts(expect)
        await checkLaterSwitch(expect)
        await checkNeverOpened(expect)
        await checkResetByHand(expect)
        await checkClickMeansText(expect)
        await checkStopTime(expect)
        await checkClockJump(expect)
        await checkTaskErrors(expect)
        checkWindow(expect)
        await checkStore(expect)
        await checkQuit(expect)
        await checkPanelSwitchNow(expect)
        await checkNoNumbersClick(expect)
        await checkSwapElsewhere(expect)
        checkAwakeTime(expect)
        await checkEarlierDue(expect)
        checkByHandUnseen(expect)
        checkNeedsSharing(expect)
        await checkShareOff(expect)
        await checkDialogs(expect)
        await checkUnmovedByEvents(expect)
        await checkQuitQuestions(expect)
        await checkModeWhileMoving(expect)
        await checkFailedLayout(expect)
        await checkTidy(expect)
        await checkAppWiring(expect)
        await PluginOfferCheck.run(expect)
        Bench.discardAll()
        return failures
    }

    fileprivate typealias Expect = (String, Bool) -> Void

    // MARK: The saved state

    private static func checkSavedState(_ expect: Expect) {
        let bench = Bench()
        let file = bench.root.appendingPathComponent("accounts.json")
        func read() -> SavedState { AccountStore.readState(file) }

        expect("a new installation asks first", read().autoSwitch == .ask && read().accounts.isEmpty
               && read().shareSessions == nil && read().sideBySide == nil)
        let id = UUID().uuidString
        let account = "\"accounts\":[{\"id\":\"\(id)\",\"name\":\"A\"}],\"activeID\":\"\(id)\""
        for mode in ["off", "ask", "auto"] {
            bench.text(file, "{\(account),\"autoSwitch\":\"\(mode)\"}")
            expect("the saved mode \(mode) stays", read().autoSwitch?.rawValue == mode && read().accounts.count == 1)
        }
        bench.text(file, "{\(account)}")
        expect("a saved state without the mode stays Off", read().autoSwitch == .off && read().accounts.count == 1)
        for damaged in ["", "{", "[]", "{\(account),\"autoSwitch\":\"always\"}"] {
            bench.text(file, damaged)
            expect("a damaged file turns nothing on: \(damaged.prefix(12))", read().autoSwitch == .off)
        }
        bench.remove(file)
        try? FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        expect("a state that cannot be read turns nothing on", read().autoSwitch == .off)
        bench.remove(file)
        try? FileManager.default.createSymbolicLink(at: file, withDestinationURL: bench.root.appendingPathComponent("gone"))
        expect("a link that leads nowhere turns nothing on", read().autoSwitch == .off)
    }

    // MARK: The limit that the user chose

    /// accounts.json and settings.json: what is read, and what a write keeps.
    private static func checkStopFile(_ expect: Expect) {
        let fm = FileManager.default
        let bench = Bench()
        let saved = bench.root.appendingPathComponent("accounts.json")
        let id = UUID().uuidString
        /// What Clauds 1.0.1 writes, with `extra` added.
        func state(_ extra: String) -> SavedState {
            bench.text(saved, "{\"accounts\":[{\"id\":\"\(id)\",\"name\":\"A\"}],\"activeID\":\"\(id)\",\"autoSwitch\":\"auto\"\(extra)}")
            return AccountStore.readState(saved)
        }
        expect("a file of 1.0.1 has no limit", state("").fiveHourStop?.value == nil && state("").accounts.count == 1)
        for value in [50, 80, 99] {
            expect("the saved limit \(value)", state(",\"fiveHourStop\":\(value)").fiveHourStop?.value == value)
        }
        for bad in ["49", "100", "0", "-80", "80.5", "\"80\"", "true", "null", "[80]", "1e99"] {
            let read = state(",\"fiveHourStop\":\(bad)")
            expect("the saved limit \(bad) counts as not set, and the rest stays",
                   read.fiveHourStop?.value == nil && read.accounts.count == 1 && read.autoSwitch == .auto)
        }

        let files = SwitchFiles(claudeHome: bench.home)
        let folder = bench.home.appendingPathComponent("worklog-guard", isDirectory: true)
        let settings = folder.appendingPathComponent("settings.json")
        expect("no file: no limit", files.readStop() == nil)
        let good = [("{\"v\": 1, \"five_hour_stop\": 50}", 50), ("{\"v\":1,\"five_hour_stop\":99}", 99),
                    ("{\"v\":1.0,\"five_hour_stop\":90.0}", 90), ("\u{FEFF}{\"v\":1,\"five_hour_stop\":70}", 70)]
        for (text, value) in good {
            bench.text(settings, text)
            expect("the file \(text) gives \(value)", files.readStop() == value)
        }
        for text in ["{\"v\":1,\"five_hour_stop\":49}", "{\"v\":1,\"five_hour_stop\":100}",
                     "{\"v\":1,\"five_hour_stop\":90.5}", "{\"v\":1,\"five_hour_stop\":\"90\"}",
                     "{\"v\":1,\"five_hour_stop\":true}", "{\"v\":2,\"five_hour_stop\":90}",
                     "{\"v\":\"1\",\"five_hour_stop\":90}", "{\"v\":true,\"five_hour_stop\":90}",
                     "{\"five_hour_stop\":90}", "{\"v\":1,\"five_hour_stop\":90", "[1]", "",
                     "\u{FEFF}\u{FEFF}{\"v\":1,\"five_hour_stop\":90}"] {
            bench.text(settings, text)
            expect("the file \(text) gives no limit", files.readStop() == nil)
        }
        let valid = "{\"v\":1,\"five_hour_stop\":90}"
        // The plugin reads UTF-8 only, and one wrong byte in it counts as a sign that is not known.
        try? valid.data(using: .utf16)?.write(to: settings)
        expect("a UTF-16 file gives no limit", files.readStop() == nil)
        try? (Data("{\"a\":\"".utf8) + [0xE9] + Data("\",\"v\":1,\"five_hour_stop\":90}".utf8)).write(to: settings)
        expect("one wrong byte does not hide the limit", files.readStop() == 90)
        bench.text(settings, valid)
        bench.relink("worklog-guard/settings.json")
        expect("a linked file is not read", files.readStop() == nil)
        bench.remove(settings)
        bench.text(settings, valid)
        bench.relink("worklog-guard")
        expect("a linked folder is not followed", files.readStop() == nil && !files.writeStop(80))
        bench.remove(folder)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        mkfifo(settings.path, 0o600)
        expect("a pipe does not stop the app", files.readStop() == nil)
        bench.remove(settings)

        func record() -> [String: Any] {
            (try? Data(contentsOf: settings)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        expect("a limit is written", files.writeStop(80) && files.readStop() == 80 && record().count == 2
               && record()["v"] as? Int == 1 && record()["five_hour_stop"] as? Int == 80)
        expect("only the user can read it",
               (try? fm.attributesOfItem(atPath: settings.path))?[.posixPermissions] as? Int == 0o600)
        bench.text(settings, "{\"v\":1,\"five_hour_stop\":70,\"x\":-1e999}")
        expect("a number that cannot be written does not stop the app", files.writeStop(80) && files.readStop() == 80)
        bench.text(settings, "{\"v\":1,\"five_hour_stop\":80,\"mine\":{\"a\":[1,\"b\"]},\"other\":false}")
        expect("other keys stay", files.writeStop(75) && record()["five_hour_stop"] as? Int == 75
               && (record()["mine"] as? [String: Any])?["a"] as? [AnyHashable] == [1, "b"]
               && record()["other"] as? Bool == false)
        let away = bench.root.appendingPathComponent("mine.json")
        bench.text(away, valid)
        bench.remove(settings)
        try? fm.createSymbolicLink(at: settings, withDestinationURL: away)
        expect("a link at the name is replaced, not written through", files.writeStop(85) && files.readStop() == 85
               && (try? String(contentsOf: away, encoding: .utf8)) == valid)
        bench.remove(settings)
        try? fm.createDirectory(at: settings, withIntermediateDirectories: true)
        expect("a folder at the name: not written", !files.writeStop(85) && files.readStop() == nil)
    }

    /// The store: the menu, the start of the app, and a write that fails.
    private static func checkStopSetting(_ expect: Expect) async {
        struct Old: Codable {
            var accounts: [Account]
            var activeID: UUID?
            var sideBySide: Bool?
            var shareSessions: Bool?
            var autoSwitch: AutoSwitch.Mode?
            var shareInSideBySide: Bool?
        }
        func app() -> (FakeApp, SwitchFiles, URL) {
            let bench = Bench()
            let app = FakeApp(bench)
            let home = bench.root.appendingPathComponent("app/.claude", isDirectory: true)
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            return (app, SwitchFiles(claudeHome: home), home.appendingPathComponent("worklog-guard/settings.json"))
        }
        func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }
        func block(_ file: URL) {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        }
        let failure = "Clauds could not save the limit for the plugin. Nothing was changed."
        func set(_ app: FakeApp, _ value: Int) async -> [String] {
            var errors: [String] = []
            app.store.setStop(value) { errors.append($0.localizedDescription) }
            // An error is shown from the run loop.
            try? await Task.sleep(for: .milliseconds(50))
            return errors
        }

        let (unset, unsetFiles, unsetFile) = app()
        unset.store.startSafeSwitch()
        expect("nothing set: the start writes nothing", unset.store.stop == 95 && unset.store.savedStop == nil
               && !exists(unsetFile) && unset.writes.isEmpty)
        let errors = await set(unset, 80)
        expect("a choice goes to the plugin and is saved", errors.isEmpty && unset.store.stop == 80
               && unsetFiles.readStop() == 80 && unset.writes.last?.fiveHourStop?.value == 80)
        var written = Data()
        unset.store.writeState = { written = $0 }
        _ = await set(unset, 75)
        let old = try? JSONDecoder().decode(Old.self, from: written)
        expect("Clauds 1.0.1 reads the file with the limit", old?.accounts.count == 3 && old?.autoSwitch == .off
               && String(decoding: written, as: UTF8.self).contains("\"fiveHourStop\" : 75"))
        let same = await set(unset, 75)
        try? FileManager.default.removeItem(at: unsetFile)
        _ = await set(unset, 75)
        expect("the shown number, chosen again, brings back a file that is gone", unsetFiles.readStop() == 75)
        try? Data("{\"v\":1,\"five_hour_stop\":70,\"x\":1e999}".utf8).write(to: unsetFile)
        _ = await set(unset, 75)
        expect("and it replaces a file that only the plugin can read", unsetFiles.readStop() == 75)
        let outside = await set(unset, 100)
        expect("the same value and a value outside 50 to 99 change nothing",
               same.isEmpty && outside.isEmpty && unset.store.stop == 75 && unsetFiles.readStop() == 75)

        block(unsetFile)
        var writes = 0
        unset.store.writeState = { _ in writes += 1 }
        let failed = await set(unset, 90)
        expect("a write that fails keeps the old value and says so", failed == [failure] && unset.store.stop == 75
               && unset.store.savedStop == 75 && writes == 0)

        let (byHand, byHandFiles, _) = app()
        _ = byHandFiles.writeStop(70)
        byHand.store.startSafeSwitch()
        expect("without a saved limit, the one of the file is taken over", byHand.store.stop == 70
               && byHand.store.savedStop == 70 && byHand.writes.count == 1
               && byHand.writes.last?.fiveHourStop?.value == 70)

        // Clauds accepts these files, and the plugin does not or reads another number. So they are written again.
        for (name, text) in [("a comma too many", "{\"v\":1,\"five_hour_stop\":70,}"),
                             ("the same key twice", "{\"v\":1,\"five_hour_stop\":70,\"five_hour_stop\":60}")] {
            let (odd, _, file) = app()
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: file)
            odd.store.startSafeSwitch()
            let now = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            expect("a file with \(name) gets the number that Clauds uses", odd.store.savedStop == odd.store.stop
                   && (now == "{\"five_hour_stop\":\(odd.store.stop),\"v\":1}" || now == text && odd.store.stop == 95))
            let (again, _, sameFile) = app()
            again.store.applyDemo(accounts: [], activeID: nil, sideBySide: false, running: [], usage: [:], stop: 70)
            try? FileManager.default.createDirectory(at: sameFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: sameFile)
            again.store.startSafeSwitch()
            expect("also with a saved limit: \(name)", again.store.stop == 70
                   && (try? String(contentsOf: sameFile, encoding: .utf8)) == "{\"five_hour_stop\":70,\"v\":1}")
        }

        let (chat, chatFiles, chatFile) = app()
        try? FileManager.default.removeItem(at: chatFile.deletingLastPathComponent().deletingLastPathComponent())
        chat.store.startSafeSwitch()
        let quiet = !exists(chatFile.deletingLastPathComponent().deletingLastPathComponent())
        let chatErrors = await set(chat, 80)
        expect("a Mac without ~/.claude: the start makes nothing, and a choice works", quiet && chatErrors.isEmpty
               && chat.store.stop == 80 && chatFiles.readStop() == 80)

        let (bad, _, badFile) = app()
        try? FileManager.default.createDirectory(at: badFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("{\"v\":1,\"five_hour_stop\":20}".utf8).write(to: badFile)
        bad.store.startSafeSwitch()
        expect("a value of the file that does not count is left alone", bad.store.stop == 95 && bad.writes.isEmpty
               && (try? String(contentsOf: badFile, encoding: .utf8)) == "{\"v\":1,\"five_hour_stop\":20}")

        for inFile in [nil, 70] {
            let (differs, files, _) = app()
            differs.store.applyDemo(accounts: [], activeID: nil, sideBySide: false, running: [], usage: [:], stop: 85)
            if let inFile { _ = files.writeStop(inFile) }
            differs.store.startSafeSwitch()
            expect("the file gets the saved limit at the start (it held \(inFile ?? 0))",
                   files.readStop() == 85 && differs.store.stop == 85 && differs.writes.isEmpty)
        }

        let (stuck, stuckFiles, stuckFile) = app()
        stuck.store.applyDemo(accounts: [], activeID: nil, sideBySide: false, running: [], usage: [:], stop: 80)
        block(stuckFile)
        stuck.store.startSafeSwitch()
        expect("a start that cannot write: Clauds works with the number of the plugin, and keeps the saved one",
               stuck.store.stop == 95 && stuck.store.savedStop == 80 && stuck.writes.isEmpty)
        let still = await set(stuck, 95)
        expect("the shown number can be chosen, and says when it cannot be saved", still == [failure]
               && stuck.store.savedStop == 80)
        try? FileManager.default.removeItem(at: stuckFile)
        let later = await set(stuck, 80)
        expect("a later choice that works ends that", later.isEmpty && stuck.store.stop == 80
               && stuckFiles.readStop() == 80)

        // The menu's question names the number.
        let (ask, _, _) = app()
        _ = await set(ask, 70)
        var asked: [SwitchQuestion] = []
        ask.store.selectAutoSwitch(.auto, confirm: { asked.append($0); return false })
        expect("the question before Always names the chosen limit", asked == [SwitchText.automatic(stop: 70)]
               && asked.first?.message.hasPrefix("When the current account reaches 70% of its 5-hour limit or 98%") == true)
    }

    /// The safe switch with a chosen limit, and a change while it waits.
    private static func checkStopSwitch(_ expect: Expect) async {
        let below = Bench()
        below.state.stop = 70
        below.numbers(69, 0, 0)
        below.safe.usageRead()
        expect("stop 70: 69% starts nothing", !below.safe.isBusy)
        let target = Bench()
        target.state.stop = 70
        target.numbers(72, 56, 55)
        target.safe.usageRead()
        expect("stop 70: 72% starts, to the account with 15 points of room", target.status?.title == "Switching to C")

        let asks = Bench()
        asks.state.mode = .ask
        asks.state.stop = 70
        asks.numbers(72, 0, 50)
        asks.safe.usageRead()
        asks.answer(.always)
        expect("Always Switch names the chosen limit", asks.question == SwitchText.automatic(stop: 70))

        for how in ["at a usage read", "at the last check"] {
            let bench = Bench()
            if how == "at a usage read" { bench.session(1, state: "working", status: "busy") }
            bench.numbers()
            bench.safe.usageRead()
            bench.state.stop = 98
            if how == "at a usage read" { bench.safe.usageRead() } else { bench.look() }
            await bench.settle()
            expect("a higher limit during the wait ends it \(how)", !bench.safe.isBusy && bench.request() == nil
                   && bench.events.isEmpty && bench.status == nil)
        }

        // The app's own way: the menu changes the limit, and the wait ends at once.
        let bench = Bench()
        let app = FakeApp(bench)
        bench.now = Date()   // the store reads the real clock
        app.store.applyDemo(accounts: [bench.a, bench.b], activeID: bench.a.id, sideBySide: false, running: [],
                            usage: [bench.a.id: bench.usage(96), bench.b.id: bench.usage(0)])
        try? FileManager.default.createDirectory(at: app.store.profileDir(for: bench.b.id), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: bench.root.appendingPathComponent("app/.claude"),
                                                 withIntermediateDirectories: true)
        app.store.setAutoSwitch(.auto)
        app.store.startSafeSwitch()
        app.store.checkAutoSwitch()
        expect("the app waits at 96%", app.store.switchStatus?.stage == .waiting)
        app.store.setStop(98)
        expect("a higher limit in the menu ends the wait at once", app.store.switchStatus == nil && app.quits == 0)
    }

    // MARK: One value for each session

    private static func checkDecision(_ expect: Expect) {
        let dirs = ["/d/Claude", "/d/Clauds/Profiles"]
        let program = "/d/Claude/claude-code/1/claude.app/Contents/MacOS/claude"
        let id = Bench.id(1)
        func file(_ pid: pid_t = 10, id: String? = Bench.id(1), entrypoint: String? = "claude-desktop",
                  status: String? = "idle") -> SessionWatch.SessionFile {
            .init(pid: pid, sessionId: id, hostSessionId: "local_h", entrypoint: entrypoint, status: status)
        }
        func watch(_ files: [SessionWatch.SessionFile], state: String? = "ready",
                   programs: [pid_t: String], pause: SessionWatch.Pause? = nil) -> [SessionWatch.Session] {
            SessionWatch.sessions(files: files, states: state.map { [id: $0] } ?? [:],
                                  paused: pause.map { [id: $0] } ?? [:], programs: programs, dataDirs: dirs)
        }
        let table: [(String?, String?, SessionWatch.Reason?)] = [
            ("idle", "ready", nil), ("busy", "ready", .unknown), (nil, "ready", .unknown),
            ("shell", "ready", .unknown), ("idle", "working", .working), ("busy", "working", .working),
            ("idle", "background", .background), ("idle", "unsaved", .unsaved), ("idle", "failed", .failed),
            ("waiting", "ready", .waiting), ("waiting", "working", .waiting), ("waiting", nil, .waiting),
            ("idle", nil, .unknown), ("idle", "a new state", .unknown), ("busy", nil, .unknown),
        ]
        for (status, state, reason) in table {
            let found = watch([file(status: status)], state: state, programs: [10: program])
            expect("status \(status ?? "-") and state \(state ?? "-")",
                   found.count == 1 && found[0].notReady == reason && found[0].hasStatus == (state != nil))
        }
        let paused = watch([file()], programs: [10: program], pause: .init(cause: "limit"))
        expect("a paused session is named with its cause", paused.first?.isPaused == true
               && paused.first?.pauseCause == "limit" && paused.first?.sessionId == id
               && paused.first?.hostSessionId == "local_h")
        expect("not paused", watch([file()], programs: [10: program]).first?.isPaused == false)

        expect("a file of a dead process is closed", watch([file()], programs: [:]).isEmpty)
        expect("a process id that a different program has now is closed",
               watch([file()], programs: [10: "/usr/bin/vim"]).isEmpty)
        expect("a program that cannot be read is unknown",
               watch([file()], programs: [10: ""]).map(\.notReady) == [.unknown])
        expect("a claude program at an other place counts",
               watch([file(status: "busy")], programs: [10: "/opt/bin/claude"]).count == 1)
        expect("a program of a data folder counts",
               watch([file()], programs: [10: "/d/Claude/claude-code/2/claude-next"]).count == 1)
        expect("a session in a terminal does not count",
               watch([file(entrypoint: "cli")], programs: [10: program]).isEmpty)
        expect("without an entrypoint the session counts",
               watch([file(entrypoint: nil, status: "busy")], programs: [10: program]).count == 1)

        expect("a process without a file is unknown",
               watch([], programs: [11: program]) == [.init(notReady: .unknown)])
        expect("also in the profile of an other account",
               watch([], programs: [11: "/d/Clauds/Profiles/x/claude-code/1/claude.app/Contents/MacOS/claude"]).count == 1)
        expect("an other program without a file does not count",
               watch([], programs: [11: "/usr/local/bin/claude", 12: "/d/Claude/helper",
                                    13: "/d/Claude2/claude.app/Contents/MacOS/claude"]).isEmpty)

        func tree(_ parents: [pid_t: pid_t], files: [SessionWatch.SessionFile]) -> Int {
            SessionWatch.sessions(files: files, states: [id: "ready"], paused: [:],
                                  programs: [10: program, 11: program, 12: "/bin/zsh"], dataDirs: dirs,
                                  parent: { parents[$0] }).count
        }
        expect("a process that a session started is a part of it", tree([11: 10], files: [file()]) == 1)
        expect("also with a shell in between", tree([11: 12, 12: 10], files: [file()]) == 1)
        expect("also for a session in a terminal", tree([11: 12, 12: 10], files: [file(entrypoint: "cli")]) == 0)
        expect("the app as the parent: an unknown session", tree([11: 12, 12: 1, 10: 12], files: [file()]) == 2)
        expect("a program that Clauds itself started, for the plugin, is no session",
               tree([11: getpid()], files: [file()]) == 1 && tree([11: 12, 12: getpid()], files: [file()]) == 1)
        expect("a parent without a session file does not count", tree([11: 10], files: []) == 2)
        expect("a parent that is not known: an unknown session", tree([:], files: [file()]) == 2)
        expect("a circle in the tree ends", tree([11: 12, 12: 11], files: [file()]) == 2)

        let twice = [file(10), file(11, status: "busy")]
        for files in [twice, Array(twice.reversed())] {
            expect("one session in two processes is ready only if both are",
                   watch(files, programs: [10: program, 11: program]).map(\.notReady) == [.unknown])
        }
    }

    private static func checkIds(_ expect: Expect) {
        expect("a session id is a UUID", SessionWatch.isSessionID("0AbCdEf0-1234-4abc-8def-0123456789ab"))
        for bad in ["", "../../0000-0000-4000-8000-000000000000", "0AbCdEf0-1234-4abc-8def-0123456789ab.",
                    "0AbCdEf0-1234-4abc-8def-0123456789ag", "0AbCdEf0x1234-4abc-8def-0123456789ab",
                    "0AbCdEf0-1234-4abc-8def-0123456789a/", "0AbCdEf0-1234-4abc-8def-0123456789é"] {
            expect("not a session id: \(bad)", !SessionWatch.isSessionID(bad))
        }
        expect("a host id", SessionWatch.isHostID("local_ab-12_CD")
               && SafeSwitch.link("local_ab-1")?.absoluteString == "claude://claude.ai/epitaxy/local_ab-1")
        for bad in ["local_", "remote_a", "local_a/b", "local_..", "local_a?x=1", "local_a#b", "local_a b",
                    "local_%2F", "local_é", "local_\n", "local_" + String(repeating: "a", count: 200)] {
            expect("not a host id: \(bad)", !SessionWatch.isHostID(bad) && SafeSwitch.link(bad) == nil)
        }
    }

    // MARK: The reader on real files

    private static func checkReader(_ expect: Expect) {
        let fm = FileManager.default
        func one(_ name: String, _ reason: SessionWatch.Reason?, _ change: (Bench) -> Void) {
            let bench = Bench()
            bench.session(1)
            change(bench)
            expect(name, bench.read()?.map(\.notReady) == [reason])
        }
        one("a ready session from real files", nil) { _ in }
        one("no status file", .unknown) { $0.remove($0.statusFile(1)) }
        one("a status of an other version", .unknown) {
            $0.put($0.statusFile(1), ["v": 2, "session_id": Bench.id(1), "state": "ready"])
        }
        one("a status with an other id inside", .unknown) {
            $0.put($0.statusFile(1), ["v": 1, "session_id": Bench.id(2), "state": "ready"])
        }
        one("a damaged status", .unknown) { $0.text($0.statusFile(1), "{\"v\": 1,") }
        one("a status that is not a dictionary", .unknown) { $0.text($0.statusFile(1), "[1]") }
        one("a status that is too large", .unknown) {
            $0.put($0.statusFile(1), ["v": 1, "session_id": Bench.id(1), "state": "ready",
                                      "x": String(repeating: "a", count: SessionWatch.maxFileSize)])
        }
        one("a status that is a pipe does not stop the app", .unknown) {
            $0.remove($0.statusFile(1))
            mkfifo($0.statusFile(1).path, 0o600)
        }
        for (name, item) in [("status file", "worklog-guard/status/\(Bench.id(1)).json"),
                             ("status folder", "worklog-guard/status"), ("plugin folder", "worklog-guard")] {
            one("a linked \(name) is not followed", .unknown) { $0.relink(item) }
        }
        one("a session file of an other version of Claude Code", .unknown) {
            $0.put($0.sessionFile(1), ["pid": 101, "entrypoint": "claude-desktop"])
        }
        one("a damaged session file", .unknown) { $0.text($0.sessionFile(1), "{") }
        one("a damaged session file of a claude program at an other place", .unknown) {
            $0.text($0.sessionFile(1), "{")
            $0.programs?[101] = "/opt/bin/claude"
        }
        one("a session file that is too large", .unknown) {
            $0.put($0.sessionFile(1), ["pid": 101, "sessionId": Bench.id(1), "status": "idle",
                                       "x": String(repeating: "a", count: SessionWatch.maxFileSize)])
        }
        one("a linked session file is not followed", .unknown) { $0.relink("sessions/101.json") }
        one("an id that is not a session id is not used, also when a status file has it", .unknown) {
            $0.put($0.sessionFile(1), ["pid": 101, "sessionId": "other", "entrypoint": "claude-desktop", "status": "idle"])
            $0.put($0.home.appendingPathComponent("worklog-guard/status/other.json"),
                   ["v": 1, "session_id": "other", "state": "ready"])
        }
        one("foreign files are left alone", nil) {
            $0.text($0.home.appendingPathComponent("sessions/notes.txt"), "101")
            $0.text($0.home.appendingPathComponent("sessions/.DS_Store"), "x")
            $0.text($0.home.appendingPathComponent("sessions/other.json"), "x")
            $0.text($0.home.appendingPathComponent("sessions/999.json"), "x")
        }

        let hostile = Bench()
        hostile.session(1)
        hostile.put(hostile.sessionFile(1), ["pid": 101, "sessionId": Bench.id(1), "hostSessionId": "local_a/../b",
                                             "entrypoint": "claude-desktop", "status": "idle"])
        expect("a hostile host id is not used",
               hostile.read()?.first.map { $0.hostSessionId == nil && $0.notReady == nil } == true)

        func paused(_ name: String, _ isPaused: Bool, cause: String?, _ change: (Bench) -> Void) {
            let bench = Bench()
            bench.session(1, paused: "switch")
            change(bench)
            let found = bench.read()?.first
            expect(name, found?.isPaused == isPaused && found?.pauseCause == cause)
            expect("\(name), also for a closed session", bench.reader.isPaused(Bench.id(1)) == isPaused)
        }
        paused("a paused file", true, cause: "switch") { _ in }
        paused("an incomplete paused file means paused", true, cause: nil) { $0.text($0.pausedFile(1), "{\"v\"") }
        paused("an empty paused file means paused", true, cause: nil) { $0.text($0.pausedFile(1), "") }
        paused("a paused file of an other version does not count", false, cause: nil) {
            $0.put($0.pausedFile(1), ["v": 2, "session_id": Bench.id(1), "cause": "limit"])
        }
        paused("a paused file with an other id does not count", false, cause: nil) {
            $0.put($0.pausedFile(1), ["v": 1, "session_id": Bench.id(2), "cause": "limit"])
        }
        paused("a linked paused file is not read", true, cause: nil) {
            $0.relink("worklog-guard/paused/\(Bench.id(1)).json")
        }
        paused("a linked paused folder is not followed", false, cause: nil) { $0.relink("worklog-guard/paused") }
        paused("a paused file that cannot be read means paused", true, cause: nil) { chmod($0.pausedFile(1).path, 0o000) }
        paused("no paused file", false, cause: nil) { $0.remove($0.pausedFile(1)) }
        let asked = Bench()
        asked.put(asked.home.appendingPathComponent("worklog-guard/status/x.json"), ["v": 1])
        expect("no read outside the folder of paused files", !asked.reader.isPaused("../status/x"))

        let bare = Bench()
        expect("an empty session folder: no sessions", bare.read() == [])
        bare.programs?[7] = bare.program
        expect("a process without a session file", bare.read() == [.init(notReady: .unknown)])
        bare.programs = nil
        expect("no process list: not known", bare.read() == nil)
        bare.programs = [:]
        let folder = bare.home.appendingPathComponent("sessions")
        bare.remove(folder)
        expect("a missing session folder: no session files", bare.read() == [])
        bare.programs = [7: bare.program]
        expect("a missing session folder and a session process: unknown", bare.read() == [.init(notReady: .unknown)])
        bare.remove(bare.home)
        expect("no ~/.claude: the processes still count", bare.read() == [.init(notReady: .unknown)])
        bare.programs = [:]
        expect("no ~/.claude and no process: no sessions", bare.read() == [])
        bare.text(bare.home, "")
        expect("a ~/.claude that is a file: not known", bare.read() == nil)
        bare.remove(bare.home)
        bare.text(folder, "")
        expect("a session folder that is a file: not known", bare.read() == nil)
        bare.remove(folder)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        chmod(folder.path, 0o000)
        expect("a session folder that cannot be read: not known", bare.read() == nil)
        chmod(folder.path, 0o700)

        // A home folder that is a link (dotfiles) is followed, and so is the real data folder path.
        let linked = Bench()
        linked.session(1)
        let real = linked.root.appendingPathComponent("real", isDirectory: true)
        try? fm.moveItem(at: linked.home, to: real)
        try? fm.createSymbolicLink(at: linked.home, withDestinationURL: real)
        expect("a linked home folder is followed", linked.read()?.map(\.notReady) == [nil])

        let own = SessionWatch.runningPrograms()?[getpid()]
        expect("the process list has this process with its path",
               own.map { ($0 as NSString).lastPathComponent } == Bundle.main.executableURL?.lastPathComponent)
        expect("the parent of this process", SessionWatch.parentProcess(of: getpid()) == getppid())
    }

    // MARK: The files that Clauds writes

    private static func checkFiles(_ expect: Expect) {
        let fm = FileManager.default
        let bench = Bench()
        let files = SwitchFiles(claudeHome: bench.home)
        let folder = bench.home.appendingPathComponent("worklog-guard", isDirectory: true)
        func mode(_ url: URL) -> Int? { (try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int }
        func names(_ url: URL) -> [String] { (try? fm.contentsOfDirectory(atPath: url.path))?.sorted() ?? [] }

        expect("a request is written", files.writeRequest(id: "r", created: bench.now, expires: bench.now + 300))
        let request = bench.request()
        expect("the fields of a request", request?["v"] as? Int == 1 && request?["id"] as? String == "r"
               && request?["created_at"] as? Int == 1_000_000_000_000 && request?["expires_at"] as? Int == 1_000_000_300_000)
        expect("only the user can read it", mode(folder.appendingPathComponent("request.json")) == 0o600
               && mode(folder) == 0o700)
        expect("no temporary file stays", names(folder) == ["request.json"])
        expect("a ticket is written", files.writeTicket(session: Bench.id(1), cause: "switched", now: bench.now))
        let ticket = bench.ticket(1)
        expect("the fields of a ticket", ticket?["v"] as? Int == 1 && ticket?["session_id"] as? String == Bench.id(1)
               && ticket?["cause"] as? String == "switched" && (ticket?["id"] as? String)?.isEmpty == false
               && ticket?["expires_at"] as? Int == 1_000_001_800_000)
        expect("a ticket is private", mode(folder.appendingPathComponent("continue/\(Bench.id(1)).json")) == 0o600)
        for bad in ["../request", "..", "a/b", ""] {
            expect("no ticket for the id \(bad)", !files.writeTicket(session: bad, cause: "switched", now: bench.now))
        }
        expect("no ticket goes to an other place", names(folder) == ["continue", "request.json"])
        files.removeRequest()
        expect("the request is removed", bench.request() == nil)

        let other = bench.root.appendingPathComponent("other.json")
        bench.text(other, "mine")
        try? fm.createSymbolicLink(at: folder.appendingPathComponent("request.json"), withDestinationURL: other)
        expect("a link at the name is replaced, not written through",
               files.writeRequest(id: "r", created: bench.now, expires: bench.now)
                   && (try? String(contentsOf: other, encoding: .utf8)) == "mine")

        let away = bench.root.appendingPathComponent("away", isDirectory: true)
        try? fm.createDirectory(at: away, withIntermediateDirectories: true)
        bench.text(away.appendingPathComponent("request.json"), "keep")
        try? fm.removeItem(at: folder)
        try? fm.createSymbolicLink(at: folder, withDestinationURL: away)
        files.removeRequest()
        expect("nothing is written or removed through a linked plugin folder",
               !files.writeRequest(id: "r", created: bench.now, expires: bench.now)
                   && !files.writeTicket(session: Bench.id(1), cause: "reset", now: bench.now)
                   && names(away) == ["request.json"]
                   && (try? String(contentsOf: away.appendingPathComponent("request.json"), encoding: .utf8)) == "keep")
        try? fm.removeItem(at: folder)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: folder.appendingPathComponent("continue"), withDestinationURL: away)
        expect("nothing is written through a linked ticket folder",
               !files.writeTicket(session: Bench.id(1), cause: "reset", now: bench.now) && names(away) == ["request.json"])
    }

    // MARK: Always

    private static func checkAutomatic(_ expect: Expect) async {
        let bench = Bench()
        bench.session(1, state: "working", status: "busy")
        bench.session(2, paused: "limit")
        bench.session(3)
        bench.numbers()
        bench.safe.usageRead()
        expect("Watching to Asking: the request is written", bench.request() != nil && bench.safe.isBusy)
        expect("the request expires after 5 minutes", bench.expiry == bench.milliseconds + 300_000)
        expect("the notice while waiting", bench.status?.stage == .waiting && bench.status?.title == "Switching to B"
               && bench.status?.detail == "Waiting for 1 Code session to save and pause.")
        expect("no question at the start", bench.question == nil)
        bench.look()
        expect("a working session: no switch", bench.events.isEmpty)

        bench.session(1, paused: "switch")
        bench.look()
        bench.safe.tick()
        bench.safe.conditionsChanged()
        expect("ready one time: no switch yet, also not with an other tick right after it",
               bench.events.isEmpty && bench.safe.isBusy
                   && bench.status?.detail == "All Code sessions are ready.")
        var atSwap = (request: true, tickets: -1)
        bench.atSwap = { atSwap = (bench.request() != nil, bench.tickets.count) }
        bench.look()
        await bench.settle()
        expect("ready two times: Claude quits and switches", bench.events.first == "swap B")
        expect("at the quit the request is gone, and there is no ticket yet", !atSwap.request && atSwap.tickets == 0)
        expect("tickets only for the paused sessions", bench.tickets == [Bench.id(1), Bench.id(2)].map { $0 + ".json" })
        expect("their cause", bench.ticket(1)?["cause"] as? String == "switched")
        expect("Claude opens, then the links, one after the other",
               bench.events == ["swap B", "openClaude", "claude://claude.ai/epitaxy/local_h1",
                                "claude://claude.ai/epitaxy/local_h2"])
        expect("the note after the switch", bench.note.map { $0.0 == "Switched to B"
               && $0.1 == "A was near a limit. 5h: 96% used. 2 paused sessions will continue." } == true)
        expect("the flow is over", !bench.safe.isBusy && bench.status == nil && bench.request() == nil)

        // The pause starts when the flow ends.
        bench.numbers(96, 96, 0)
        bench.pass(20 * 60 - 1)
        bench.numbers(0, 96, 0)
        bench.safe.usageRead()
        expect("no new switch for 20 minutes", !bench.safe.isBusy)
        bench.pass(1)
        bench.numbers(0, 96, 0)
        bench.safe.usageRead()
        expect("after 20 minutes a new switch can start", bench.safe.isBusy)

        let notInARow = Bench()
        notInARow.session(1)
        notInARow.numbers()
        notInARow.safe.usageRead()
        notInARow.session(1, state: "working", status: "busy")
        notInARow.look()
        notInARow.session(1)
        notInARow.look()
        await notInARow.settle()
        expect("ready, not ready, ready: no switch", notInARow.events.isEmpty)
        notInARow.look()
        await notInARow.settle()
        expect("then ready again: switch", notInARow.events.first == "swap B")

        let starts = Bench()
        starts.numbers()
        starts.safe.usageRead()
        starts.programs?[55] = starts.program
        starts.look()
        await starts.settle()
        expect("a session that starts between the looks: no switch", starts.events.isEmpty)

        // The third read of the sessions is the check directly before the quit.
        let late = Bench()
        late.session(1, paused: "switch")
        late.numbers()
        var reads = 0
        late.beforeRead = {
            reads += 1
            if reads == 3 { late.session(1, state: "working", status: "busy") }
        }
        late.safe.usageRead()
        late.look()
        await late.settle()
        expect("busy at the last check: no quit, and Clauds goes on waiting",
               reads == 3 && late.events.isEmpty && late.safe.isBusy && late.request() != nil)
        late.session(1, paused: "switch")
        late.look()
        await late.settle()
        expect("after that check, ready one time is not enough", late.events.isEmpty)
        late.look()
        await late.settle()
        expect("ready two times again: switch", late.events.first == "swap B")

        let stale = Bench()
        stale.numbers()
        stale.safe.usageRead()
        stale.pass(20 * 60)
        stale.look()
        await stale.settle()
        expect("old numbers at the last check: no quit", stale.events.isEmpty && stale.safe.isBusy)
        let why = "All Code sessions are ready. Clauds waits for new usage numbers."
        expect("the panel says why nothing happens", stale.status?.detail == why)
        stale.shown = []
        for _ in 0..<4 { stale.look() }
        expect("and it stays at every look", !stale.shown.isEmpty && stale.shown.allSatisfy { $0 == why })
        stale.session(1, state: "working", status: "busy")
        stale.look()
        expect("a busy session is named again",
               stale.status?.detail == "Waiting for 1 Code session to save and pause.")
        stale.session(1)
        stale.look()
        expect("ready again, still without numbers", stale.status?.detail == why)
        stale.session(1, state: "working", status: "busy")
        stale.look()
        stale.numbers()
        stale.safe.usageRead()
        stale.session(1)
        stale.look()
        expect("new numbers: the usual text again", stale.status?.detail == "All Code sessions are ready.")
        stale.look()
        await stale.settle()
        expect("new numbers: switch", stale.events.first == "swap B")

        // A look that is less than 4 seconds after a ready one still breaks the row.
        let broken = Bench()
        broken.session(1)
        broken.numbers()
        broken.safe.usageRead()
        broken.session(1, state: "working", status: "busy")
        broken.pass(1)
        broken.safe.tick()
        broken.session(1)
        broken.look()
        await broken.settle()
        expect("ready, busy a second later, ready: no switch", broken.events.isEmpty)

        let gone = Bench()
        gone.session(1)
        gone.numbers()
        var looks = 0
        gone.beforeRead = {
            looks += 1
            if looks == 3 { gone.programs = nil }
        }
        gone.safe.usageRead()
        gone.look()
        await gone.settle()
        expect("no process list at the last check: no quit", looks == 3 && gone.events.isEmpty && gone.safe.isBusy)

        let unlisted = Bench()
        unlisted.programs = nil
        unlisted.numbers()
        unlisted.safe.usageRead()
        for _ in 0..<3 { unlisted.look() }
        await unlisted.settle()
        expect("no process list: never ready", unlisted.events.isEmpty
               && unlisted.status?.detail == "Clauds cannot tell which Code sessions are open.")

        let renew = Bench()
        renew.session(1, state: "working", status: "busy")
        renew.numbers()
        renew.safe.usageRead()
        let first = renew.request()
        renew.pass(4 * 60)
        renew.safe.tick()
        let second = renew.request()
        expect("the request is renewed with the same id and a later time",
               first?["id"] as? String == second?["id"] as? String
                   && first?["created_at"] as? Int == second?["created_at"] as? Int
                   && renew.expiry == renew.milliseconds + 300_000)

        let failed = Bench()
        failed.session(1, paused: "switch")
        failed.numbers()
        failed.swapError = SwitchError.claudeWouldNotQuit
        failed.quitWorks = false
        failed.safe.usageRead()
        failed.look()
        await failed.settle()
        expect("a failed quit: no ticket, no Claude start, an error, no note",
               failed.tickets.isEmpty && failed.events == ["swap B"] && failed.errors == 1 && failed.note == nil
                   && failed.request() == nil && !failed.safe.isBusy)
        failed.safe.usageRead()
        expect("after a failed switch, no ticket while the limit is reached", failed.tickets.isEmpty)
        failed.numbers(10, 10, 90)
        failed.safe.usageRead()
        expect("after a failed switch, the paused sessions continue when the limit is reset",
               failed.tickets.count == 1 && failed.ticket(1)?["cause"] as? String == "reset")

        // The user opened Claude again before the folders moved: it is a new Claude without the paused session.
        let again = Bench()
        again.session(1, paused: "switch")
        again.numbers()
        again.swapError = SwitchError.claudeOpened
        again.opensAgain = true
        again.safe.usageRead()
        again.look()
        await again.settle()
        expect("Claude opened again: the paused session opens in it, then the error",
               again.events == ["swap B", "openClaude"] + linkList([1]) && again.eventsAtReport == again.events
                   && again.tickets.isEmpty)
        again.numbers(10, 10, 90)
        again.safe.usageRead()
        expect("Claude opened again: the paused session continues when the limit is reset",
               again.ticket(1)?["cause"] as? String == "reset")

        let moved = Bench()
        moved.session(1, paused: "switch")
        moved.numbers()
        moved.swapError = SwitchError.notUndone(targetIsActive: true, cause: "x")
        moved.quitWorks = false
        moved.safe.usageRead()
        moved.look()
        await moved.settle()
        moved.numbers(10, 10, 90)   // B is the current account now, and it has room
        moved.safe.usageRead()
        expect("after a failed switch that changed the active account, the paused session continues there",
               moved.state.activeID == moved.b.id && moved.tickets == [Bench.id(1) + ".json"])

        let noOpen = Bench()
        noOpen.session(1, paused: "switch")
        noOpen.numbers()
        noOpen.opens = false
        noOpen.safe.usageRead()
        noOpen.look()
        await noOpen.settle()
        expect("Claude did not start: no link, and the ticket stays",
               noOpen.events == ["swap B", "openClaude"] && noOpen.tickets.count == 1)

        let quiet = Bench()
        quiet.numbers()
        quiet.state.shared = false
        quiet.safe.usageRead()
        quiet.state.shared = true
        quiet.state.sideBySide = true
        quiet.safe.usageRead()
        quiet.state.sideBySide = false
        quiet.state.claudeIsOpen = false
        quiet.safe.usageRead()
        quiet.state.claudeIsOpen = true
        quiet.state.mode = .off
        quiet.safe.usageRead()
        quiet.state.mode = .auto
        quiet.state.isSwitching = true
        quiet.safe.usageRead()
        expect("no start without sharing, in Side by Side, with Claude closed, when Off, or during a change",
               !quiet.safe.isBusy && quiet.request() == nil && quiet.asked.isEmpty)

        let left = Bench()
        SwitchFiles(claudeHome: left.home).writeRequest(id: "old", created: left.now, expires: left.now + 300)
        left.safe.removeLeftOver()
        expect("a request that was left over is removed at the start", left.request() == nil)
    }

    // MARK: The question while Clauds waits

    private static func checkQuestions(_ expect: Expect) async {
        let bench = Bench()
        bench.session(1, state: "working", status: "busy")
        bench.session(2, paused: "limit")
        bench.numbers()
        bench.safe.usageRead()
        bench.pass(10 * 60 - 1)
        bench.safe.tick()
        expect("no question before 10 minutes", bench.question == nil)
        bench.pass(1)
        bench.safe.tick()
        expect("the question after 10 minutes", bench.question?.title == "1 Code session is not ready"
               && bench.question?.message == "Clauds wants to switch to B. 1 still working.\n\nIf you switch now, Claude quits, and work that is not saved in these sessions stops. If you keep waiting, Clauds switches when all sessions are ready.")
        expect("its buttons", bench.question?.buttons.map(\.title) == ["Keep Waiting", "Switch Now", "Cancel"]
               && bench.question?.buttons.map(\.isDestructive) == [false, true, false])
        bench.look()
        expect("one question at a time, and the looks go on", bench.asked.count == 1 && bench.expiry == bench.milliseconds + 300_000)
        bench.answer(.keepWaiting)
        bench.pass(10 * 60 - 1)
        bench.safe.tick()
        expect("Keep Waiting: no question for 10 minutes", bench.question == nil && bench.asked.count == 1
               && bench.safe.isBusy)
        bench.pass(1)
        bench.safe.tick()
        expect("then the question again", bench.asked.count == 2)
        bench.answer(.switchNow)
        await bench.settle()
        expect("Switch Now quits although a session works", bench.events.first == "swap B")
        expect("and only the paused session gets a ticket", bench.tickets == [Bench.id(2) + ".json"])

        let closes = Bench()
        closes.session(1, state: "working", status: "busy")
        closes.numbers()
        closes.safe.usageRead()
        closes.pass(10 * 60)
        closes.safe.tick()
        let old = closes.answerIt
        closes.session(1)
        closes.numbers()
        closes.look()
        expect("ready one time: the question stays", closes.question != nil && closes.events.isEmpty)
        closes.look()
        await closes.settle()
        expect("all ready: the question closes by itself and Clauds switches",
               closes.question == nil && closes.closed == 1 && closes.events.first == "swap B")
        old?(.switchNow)
        old?(.cancel)
        await closes.settle()
        expect("an answer of a closed question does nothing", closes.events.filter { $0 == "swap B" }.count == 1)

        let cancel = Bench()
        cancel.session(1, state: "working", status: "busy")
        cancel.numbers()
        cancel.safe.usageRead()
        cancel.pass(10 * 60)
        cancel.safe.tick()
        cancel.answer(.cancel)
        await cancel.settle()
        expect("Cancel in the question ends the wait", !cancel.safe.isBusy && cancel.request() == nil
               && cancel.events.isEmpty)

        let button = Bench()
        button.session(1, state: "working", status: "busy")
        button.numbers()
        button.safe.usageRead()
        button.safe.cancel()
        expect("Cancel in the panel ends the wait", !button.safe.isBusy && button.request() == nil
               && button.status == nil && button.events.isEmpty)

        let panel = Bench()
        panel.session(1, paused: "limit")
        panel.numbers()
        panel.safe.usageRead()
        panel.safe.switchWithoutWaiting()
        panel.safe.cancel()
        panel.safe.switchWithoutWaiting()
        expect("Cancel does not end a quit and switch that started",
               panel.safe.isBusy && panel.status?.stage == .switching)
        await panel.settle()
        expect("Switch Now in the panel, and a Cancel during the switch does nothing",
               panel.events == ["swap B", "openClaude", "claude://claude.ai/epitaxy/local_h1"]
                   && panel.tickets.count == 1)

        let once = Bench()
        once.session(1, state: nil)
        once.numbers()
        once.safe.usageRead()
        expect("only sessions without a status: the question at once",
               once.question?.message.contains("to B. 1 with an unknown state.\n") == true)
        once.answer(.keepWaiting)
        once.look()
        expect("and not again after Keep Waiting", once.question == nil && once.asked.count == 1)

        let mixed = Bench()
        mixed.session(1, state: nil)
        mixed.session(2, state: "working", status: "busy")
        mixed.numbers()
        mixed.safe.usageRead()
        expect("a session with a status is not ready too: no question at once", mixed.question == nil)

        let kinds = Bench()
        kinds.session(1, state: "working", status: "busy")
        kinds.session(2, state: "background")
        kinds.session(3, state: "unsaved")
        kinds.session(4, state: "failed")
        kinds.session(5, status: "waiting")
        kinds.session(6, state: nil)
        kinds.session(7, state: "background")
        kinds.numbers()
        kinds.safe.usageRead()
        kinds.pass(10 * 60)
        kinds.safe.tick()
        expect("one sentence for each reason", kinds.question?.title == "7 Code sessions are not ready"
               && kinds.question?.message.contains("to B. 1 still working. 2 with background work or a scheduled wake-up. 1 paused without a saved work log. 1 stopped by an error. 1 waiting for your answer. 1 with an unknown state.\n") == true)

        let unlisted = Bench()
        unlisted.programs = nil
        unlisted.numbers()
        unlisted.safe.usageRead()
        expect("no process list: not at once", unlisted.question == nil)
        unlisted.pass(10 * 60)
        unlisted.safe.tick()
        expect("the question without a list", unlisted.question?.title == "Code sessions are not ready"
               && unlisted.question?.message.contains("to B. Clauds cannot tell which Code sessions are open.\n") == true)
    }

    // MARK: Changes during the wait

    private static func checkChanges(_ expect: Expect) async {
        let changes: [(String, (Bench) -> Void)] = [
            ("mode Off", { $0.state.mode = .off }),
            ("mode Ask", { $0.state.mode = .ask }),
            ("Side by Side", { $0.state.sideBySide = true }),
            ("sharing off", { $0.state.shared = false }),
            ("Claude quit by the user", { $0.state.claudeIsOpen = false }),
            ("the target removed", { $0.state.accounts.removeAll { $0.name == "B" } }),
            ("an other active account", { $0.state.activeID = $0.c.id }),
            ("an other change of the folders", { $0.state.isSwitching = true }),
        ]
        for (name, change) in changes {
            // Once while it waits, once with all sessions ready one time, once with a question open.
            for situation in ["waiting", "almost ready", "asking"] {
                let bench = Bench()
                if situation != "almost ready" { bench.session(1, state: "working", status: "busy") }
                bench.numbers()
                bench.safe.usageRead()
                if situation == "asking" {
                    bench.pass(10 * 60)
                    bench.safe.tick()
                }
                change(bench)
                bench.look()
                await bench.settle()
                expect("\(name) ends the wait (\(situation))", !bench.safe.isBusy && bench.request() == nil
                       && bench.events.isEmpty && bench.question == nil && bench.status == nil)
            }
            // The same change directly before the quit, and at "Switch Now".
            let late = Bench()
            late.numbers()
            late.safe.usageRead()
            change(late)
            late.safe.switchWithoutWaiting()
            await late.settle()
            expect("\(name) stops Switch Now", late.events.isEmpty && !late.safe.isBusy)

            // Not after the mode Off, and not for a different account.
            let due = name != "mode Off" && name != "an other active account"
            for how in ["a look", "Switch Now"] {
                let waited = Bench()
                waited.session(1, state: "working", status: "busy", paused: "switch")
                waited.numbers()
                waited.safe.usageRead()
                change(waited)
                if how == "a look" { waited.look() } else { waited.safe.switchWithoutWaiting() }
                waited.state.claudeIsOpen = true
                waited.state.isSwitching = false
                waited.numbers(10, 10, 10)
                waited.safe.usageRead()
                expect("\(name) at \(how): the paused session continues \(due)", waited.tickets.isEmpty != due)
            }
        }

        let better = Bench()
        better.session(1, state: "working", status: "busy")
        better.numbers()
        better.safe.usageRead()
        better.numbers(96, 70, 0)
        better.safe.usageRead()
        expect("an other account is the best one now", better.status?.title == "Switching to C")
        better.pass(10 * 60)
        better.safe.tick()
        better.numbers(96, 0, 70)
        better.safe.usageRead()
        expect("an open question gets the new name in the same window", better.closed == 0 && better.asked.count == 1
               && better.changes == 1 && better.question?.message.hasPrefix("Clauds wants to switch to B.") == true)
        better.numbers(96, 70, 0)
        better.safe.usageRead()
        better.session(1)
        better.look()
        let count = better.asked.count
        better.numbers(96, 0, 70)
        better.safe.usageRead()
        expect("a new target with all ready: no question", better.asked.count == count && better.question == nil)
        better.numbers(96, 70, 0)
        better.safe.usageRead()
        better.look()
        await better.settle()
        expect("the switch goes to the new target", better.events.first == "swap C")

        // The target changes between the second look and the quit: the last check sees it.
        let moved = Bench()
        moved.numbers()
        moved.safe.usageRead()
        moved.numbers(96, 70, 0)
        moved.look()
        await moved.settle()
        expect("the last check makes the decision again", moved.events.first == "swap C")

        for (name, values) in [("no room on any account", [96, 90, 90]), ("the limit is not reached", [10, 0, 0])] {
            let bench = Bench()
            bench.session(1, state: "working", status: "busy")
            bench.numbers()
            bench.safe.usageRead()
            bench.numbers(values[0], values[1], values[2])
            bench.safe.usageRead()
            expect("\(name): Clauds stops waiting", !bench.safe.isBusy && bench.request() == nil)

            let atQuit = Bench()
            atQuit.numbers()
            atQuit.safe.usageRead()
            atQuit.numbers(values[0], values[1], values[2])
            atQuit.look()
            await atQuit.settle()
            expect("\(name) at the last check: no quit", atQuit.events.isEmpty && !atQuit.safe.isBusy)
        }

        let unknown = Bench()
        unknown.session(1, state: "working", status: "busy")
        unknown.numbers()
        unknown.safe.usageRead()
        unknown.state.usage = [:]
        unknown.safe.usageRead()
        expect("numbers that are not known: Clauds goes on waiting", unknown.safe.isBusy)
    }

    // MARK: Ask

    private static func checkAskMode(_ expect: Expect) async {
        func asking() -> Bench {
            let bench = Bench()
            bench.state.mode = .ask
            bench.session(1, paused: "limit")
            bench.numbers()
            bench.safe.usageRead()
            return bench
        }
        let bench = asking()
        expect("Ask asks before the request", bench.request() == nil && bench.status?.stage == .asking
               && bench.question?.title == "A is near a limit"
               && bench.question?.message == "5h: 96% used. The best account to use next is B. Its fullest limit is at 10%.\n\nIf you switch, Clauds asks the open Code sessions to save their work and pause. This can take 5 minutes or more. Then Claude quits and opens again with B, and the paused sessions continue."
               && bench.question?.buttons.map(\.title) == ["Switch Once", "Always Switch", "Not Now"]
               && bench.question?.buttons.allSatisfy { !$0.isDestructive } == true)
        bench.look()
        expect("nothing happens without an answer", bench.request() == nil && bench.events.isEmpty)
        bench.press("Switch Once")
        expect("Switch Once: the request, then the wait", bench.request() != nil && bench.status?.stage == .waiting)
        bench.look()
        await bench.settle()
        expect("and the switch", bench.events.first == "swap B" && bench.tickets.count == 1 && bench.note != nil)
        expect("the mode stays Ask", bench.state.mode == .ask && bench.turnedOn == 0)

        let always = asking()
        let first = always.answerIt
        always.answer(.always)
        expect("Always Switch asks one more question", always.asked.count == 2 && always.state.mode == .ask
               && always.turnedOn == 0 && always.request() == nil && always.events.isEmpty
               && always.question?.title == "Switch automatically?"
               && always.question?.buttons.map(\.title) == ["Always Switch", "Cancel"])
        expect("with the text of the panel", always.question?.message == "When the current account reaches 95% of its 5-hour limit or 98% of a weekly limit, Clauds goes to an account that has room. To pick one, it looks at how much of each weekly limit is left and how soon that limit resets, so that less of it is lost. It does not ask. First, it asks the open Code sessions to save their work and pause, and it waits until they are ready. Then Claude quits and opens again, and the paused sessions continue. This needs the worklog-guard plugin and Share Code sessions.\n\nAnthropic's terms do not say if automatic switching is allowed. Anthropic could restrict an account. You can turn this off in the panel at any time.\n\nChoose Ask in the panel if you want to decide each time.")
        first?(.confirm)
        first?(.always)
        expect("the first question is closed: its answers do nothing", always.asked.count == 2
               && always.turnedOn == 0 && always.request() == nil)
        always.numbers(96, 70, 0)
        always.safe.usageRead()
        expect("a new best account leaves the second question open", always.asked.count == 2
               && always.question?.title == "Switch automatically?")
        always.answer(.confirm)
        expect("yes: the mode is Always, and the switch starts", always.state.mode == .auto
               && always.turnedOn == 1 && always.request() != nil && always.status?.stage == .waiting)
        always.look()
        await always.settle()
        expect("to the best account of now", always.events.first == "swap C" && always.tickets.count == 1)

        let after = asking()
        after.answer(.always)
        after.answer(.confirm)
        after.state.mode = .ask
        after.safe.conditionsChanged()
        expect("after yes it is an automatic switch: an other mode ends it", !after.safe.isBusy
               && after.request() == nil)

        let declined = asking()
        declined.answer(.always)
        let second = declined.answerIt
        declined.answer(.cancel)
        second?(.confirm)
        await declined.settle()
        expect("no: the mode stays, nothing is switched", declined.state.mode == .ask && declined.turnedOn == 0
               && !declined.safe.isBusy && declined.request() == nil && declined.events.isEmpty)
        declined.safe.usageRead()
        expect("and no new question for 20 minutes", declined.asked.count == 2)

        let gone = asking()
        gone.answer(.always)
        let open = gone.answerIt
        gone.state.shared = false
        gone.safe.conditionsChanged()
        open?(.confirm)
        expect("sharing off closes the second question", gone.question == nil && gone.turnedOn == 0
               && gone.state.mode == .ask && gone.events.isEmpty)

        let no = asking()
        let notNow = no.answerIt
        no.answer(.cancel)
        notNow?(.confirm)
        notNow?(.always)
        await no.settle()
        expect("Not Now: no request, no quit, the mode stays", !no.safe.isBusy && no.request() == nil
               && no.events.isEmpty && no.turnedOn == 0 && no.state.mode == .ask && no.asked.count == 1)
        no.safe.usageRead()
        expect("and no new question for 20 minutes", no.asked.count == 1)
        no.safe.resetPause()
        no.safe.usageRead()
        expect("a new mode ends the pause", no.asked.count == 2)

        let busy = asking()
        busy.session(1, state: "working", status: "busy")
        busy.press("Switch Once")
        await busy.settle()
        expect("Switch does not quit a session that works", busy.events.isEmpty && busy.safe.isBusy)

        // The question said that unfinished work stops: no second question, and no request that nobody reads.
        for known in [true, false] {
            let silent = asking()
            if known { silent.session(1, state: nil) } else { silent.programs = nil }
            silent.look()
            expect("the question names what stops (\(known))",
                   silent.question?.message.hasSuffix("Unfinished work in them stops.") == true)
            let count = silent.asked.count
            silent.press("Switch Once")
            expect("no request is written (\(known))", silent.request() == nil)
            await silent.settle()
            expect("without the plugin, Switch Once switches at once (\(known))",
                   silent.events.first == "swap B" && silent.asked.count == count && silent.tickets.isEmpty)
        }
        let nobody = asking()
        nobody.programs = [:]
        nobody.remove(nobody.sessionFile(1))
        nobody.press("Switch Once")
        await nobody.settle()
        expect("with no open session the two looks stay", nobody.events.isEmpty && nobody.status?.stage == .waiting)
        nobody.look()
        await nobody.settle()
        expect("and then it switches", nobody.events.first == "swap B")

        let off = asking()
        off.state.mode = .off
        off.safe.conditionsChanged()
        expect("mode Off closes the question", off.question == nil && !off.safe.isBusy)

        let better = asking()
        better.numbers(96, 70, 0)
        better.safe.usageRead()
        expect("an other best account: the same window names it", better.asked.count == 1 && better.closed == 0
               && better.changes == 1 && better.question?.message.contains("next is C.") == true)

        let reset = asking()
        reset.numbers(0, 0, 0)
        reset.safe.usageRead()
        expect("no switch is necessary: the question closes", reset.question == nil && !reset.safe.isBusy)
    }

    // MARK: A switch by hand

    private static func checkByHand(_ expect: Expect) async {
        func byHand(_ prepare: (Bench) -> Void) -> Bench {
            let bench = Bench()
            bench.state.mode = .off
            prepare(bench)
            bench.safe.switchByHand(to: bench.b)
            return bench
        }
        let ready = byHand { $0.session(1, paused: "limit") }
        expect("by hand, all ready", ready.question?.title == "Switch to B?" && ready.request() == nil
               && ready.question?.message == "Claude quits and opens again with this account. All open Code sessions are ready."
               && ready.question?.buttons.map(\.title) == ["Switch", "Cancel"])
        ready.answer(.confirm)
        await ready.settle()
        expect("Switch: at once, with the ticket, without a note", ready.events.first == "swap B"
               && ready.tickets.count == 1 && ready.note == nil)

        let none = byHand { _ in }
        expect("by hand, no open session", none.question?.message == "Claude quits and opens again with this account.")
        none.answer(.cancel)
        await none.settle()
        expect("Cancel: no quit", none.events.isEmpty && !none.safe.isBusy)

        let changed = byHand { $0.session(1) }
        changed.session(1, state: "working", status: "busy")
        changed.answer(.confirm)
        await changed.settle()
        expect("busy at the click: a new question and no quit", changed.events.isEmpty && changed.asked.count == 2
               && changed.question?.title == "Switch to B?"
               && changed.question?.message == "1 Code session is not ready. 1 still working.\n\nSave and Switch asks them to save their work and pause. This can take 5 minutes or more. Then Claude quits and opens again with this account, and the paused sessions continue. Switch Now stops them.")

        let busy = byHand {
            $0.session(1, state: "working", status: "busy")
            $0.session(2, paused: "limit")
            $0.session(3, state: "background")
        }
        expect("by hand, not all ready", busy.question?.message == "2 Code sessions are not ready. 1 still working. 1 with background work or a scheduled wake-up.\n\nSave and Switch asks them to save their work and pause. This can take 5 minutes or more. Then Claude quits and opens again with this account, and the paused sessions continue. Switch Now stops them."
               && busy.question?.buttons.map(\.title) == ["Save and Switch", "Switch Now", "Cancel"]
               && busy.question?.buttons.map(\.isDestructive) == [false, true, false])
        busy.answer(.saveAndSwitch)
        expect("Save and Switch: the request and the wait", busy.request() != nil && busy.status?.stage == .waiting)
        // The user chose the account: the numbers and the mode do not change it.
        busy.state.usage = [:]
        busy.safe.usageRead()
        busy.session(1, paused: "switch")
        busy.session(3, paused: "switch")
        busy.look()
        busy.look()
        await busy.settle()
        expect("then the switch to the chosen account", busy.events.first == "swap B" && busy.tickets.count == 3
               && busy.note == nil)

        let now = byHand {
            $0.session(1, state: "working", status: "busy")
            $0.session(2, paused: "limit")
        }
        now.answer(.switchNow)
        await now.settle()
        expect("Switch Now by hand", now.events.first == "swap B" && now.tickets == [Bench.id(2) + ".json"])

        let stays = byHand { $0.session(1, state: "working", status: "busy") }
        stays.answer(.cancel)
        await stays.settle()
        expect("Cancel by hand", stays.events.isEmpty && !stays.safe.isBusy)

        let without = byHand { $0.session(1, state: nil) }
        expect("without the plugin", without.question?.message == "1 Code session can still be working. Claude quits and opens again with this account, and unfinished work in open sessions stops."
               && without.question?.buttons.map(\.title) == ["Cancel", "Switch Now"]
               && without.question?.buttons.map(\.isDestructive) == [false, true])
        without.answer(.switchNow)
        await without.settle()
        expect("Switch Now without the plugin", without.events.first == "swap B")

        let single = byHand {
            $0.state.shared = false
            $0.session(1, state: "working", status: "busy", paused: "limit")
        }
        expect("without shared sessions no Save and Switch",
               single.question?.buttons.map(\.title) == ["Cancel", "Switch Now"])
        single.answer(.switchNow)
        await single.settle()
        expect("and no ticket", single.events.first == "swap B" && single.tickets.isEmpty)

        let unlisted = byHand { $0.programs = nil }
        expect("by hand without a process list", unlisted.question?.message == "Clauds cannot tell which Code sessions are open. Claude quits and opens again with this account, and unfinished work in open sessions stops."
               && unlisted.question?.buttons.map(\.title) == ["Cancel", "Switch Now"])

        let chatOnly = byHand { $0.remove($0.home.appendingPathComponent("sessions")) }
        expect("a user who only chats gets no question about sessions",
               chatOnly.question?.message == "Claude quits and opens again with this account.")

        let closed = byHand { $0.state.claudeIsOpen = false }
        await closed.settle()
        expect("with Claude closed: no question", closed.asked.isEmpty && closed.events.first == "swap B")

        let one = byHand { $0.session(1, state: "working", status: "busy") }
        one.safe.switchByHand(to: one.c)
        one.state.mode = .auto
        one.numbers()
        one.safe.usageRead()
        expect("one flow at a time", one.asked.count == 1 && one.request() == nil)
        one.answer(.saveAndSwitch)
        one.safe.switchByHand(to: one.c)
        one.state.mode = .off
        one.safe.tick()
        expect("mode Off does not end a wait by hand", one.safe.isBusy && one.status?.title == "Switching to B")
        one.state.claudeIsOpen = false
        one.safe.tick()
        expect("Claude quit by the user does", !one.safe.isBusy && one.request() == nil && one.events.isEmpty)

        let active = byHand { _ in }
        active.safe.cancel()
        active.safe.switchByHand(to: active.a)
        expect("a click on the current account starts nothing", !active.safe.isBusy)

        let removed = byHand { $0.session(1) }
        removed.state.accounts.removeAll { $0.name == "B" }
        removed.safe.tick()
        expect("the target removed closes the question", removed.question == nil && !removed.safe.isBusy)

        let sharing = byHand { $0.session(1, state: "working", status: "busy") }
        sharing.answer(.saveAndSwitch)
        sharing.state.shared = false
        sharing.safe.tick()
        expect("sharing off ends a wait by hand", !sharing.safe.isBusy && sharing.events.isEmpty)
    }

    // MARK: Reset tickets

    private static func checkReset(_ expect: Expect) {
        func waiting(_ values: [Int] = [96, 90, 90]) -> Bench {
            let bench = Bench()
            bench.session(1, paused: "limit")
            bench.session(2, paused: "switch")
            bench.session(3)
            bench.numbers(values[0], values[1], values[2])
            bench.safe.usageRead()
            return bench
        }
        let bench = waiting()
        expect("a wait starts no flow", !bench.safe.isBusy && bench.tickets.isEmpty)
        bench.pass(20 * 60)
        bench.safe.usageRead()
        bench.state.usage = [:]
        bench.safe.usageRead()
        bench.numbers(0, 90, 90, live: false)
        bench.safe.usageRead()
        bench.numbers(96, 90, 90)
        bench.safe.usageRead()
        expect("no reset ticket with old, missing or not live numbers, or while the limit is reached",
               bench.tickets.isEmpty)
        bench.numbers(10, 90, 90)
        bench.safe.usageRead()
        expect("a reset ticket for the sessions that paused at a limit", bench.tickets == [Bench.id(1) + ".json"]
               && bench.ticket(1)?["cause"] as? String == "reset")
        bench.remove(bench.home.appendingPathComponent("worklog-guard/continue/\(Bench.id(1)).json"))
        bench.safe.usageRead()
        expect("only one time", bench.tickets.isEmpty)

        let noRoom = waiting()
        noRoom.state.usage[noRoom.a.id] = noRoom.usage(96, resets: false)
        noRoom.state.usage[noRoom.b.id] = noRoom.usage(90, resets: false)
        noRoom.state.usage[noRoom.c.id] = noRoom.usage(90, resets: false)
        noRoom.safe.usageRead()
        noRoom.numbers(0, 90, 90)
        noRoom.safe.usageRead()
        expect("also after no room", noRoom.tickets.count == 1)

        for (name, change) in [("mode Ask", { (bench: Bench) in bench.state.mode = .ask }),
                               ("sharing off", { $0.state.shared = false }),
                               ("Side by Side", { $0.state.sideBySide = true }),
                               ("an other account", { $0.state.activeID = $0.b.id })] {
            let other = waiting()
            change(other)
            other.numbers(10, 10, 90)
            other.safe.usageRead()
            expect("no reset ticket after \(name)", other.tickets.isEmpty)
        }

        let stopped = Bench()
        stopped.session(1, state: "working", status: "busy", paused: "limit")
        stopped.numbers()
        stopped.safe.usageRead()
        stopped.numbers(96, 90, 90)
        stopped.safe.usageRead()
        stopped.numbers(10, 90, 90)
        stopped.safe.usageRead()
        expect("a wait that ends a flow counts too", stopped.tickets.count == 1)

        let never = Bench()
        never.session(1, paused: "limit")
        never.numbers(10, 10, 10)
        never.safe.usageRead()
        expect("no reset ticket without a wait before", never.tickets.isEmpty)

        let unlisted = waiting()
        let programs = unlisted.programs
        unlisted.programs = nil
        unlisted.numbers(10, 90, 90)
        unlisted.safe.usageRead()
        unlisted.programs = programs
        unlisted.safe.usageRead()
        expect("sessions that cannot be read are tried again", unlisted.tickets.count == 1)
    }
    // MARK: Clauds ends its own wait

    private static func checkStops(_ expect: Expect) {
        let late = Bench()
        late.session(1)
        late.numbers()
        late.safe.usageRead()
        late.pass(20 * 60)
        late.look()   // the last check: the numbers are old
        late.answer(.keepWaiting)   // the question about them
        late.numbers()
        var reads = 0
        late.beforeRead = {
            reads += 1
            if reads == 3 { late.session(1, state: "working", status: "busy") }
        }
        late.look()
        late.look()   // ready two times, and busy at the last check
        late.beforeRead = nil
        late.session(1)
        late.look()
        expect("a last check with new numbers ends the note about them",
               late.events.isEmpty && late.status?.detail == "All Code sessions are ready.")

        let askWait = Bench()
        askWait.state.mode = .ask
        askWait.session(1, paused: "limit")
        askWait.numbers(96, 90, 90)
        askWait.safe.usageRead()
        askWait.state.mode = .auto
        askWait.safe.conditionsChanged()
        askWait.numbers(10, 90, 90)
        askWait.safe.usageRead()
        expect("a wait in the mode Ask makes no reset due", askWait.tickets.isEmpty)

        /// A switch that Clauds started and that waits. Session 1 was paused at a limit, and session 2 pauses
        /// because of the request.
        func waits(_ mode: AutoSwitch.Mode) -> Bench {
            let bench = Bench()
            bench.state.mode = mode
            bench.session(1, paused: "limit")
            bench.session(2, state: "working", status: "busy")
            bench.numbers()
            bench.safe.usageRead()
            if mode == .ask { bench.answer(.confirm) }
            bench.session(2, paused: "switch")
            return bench
        }
        /// The same, ended because there is no room on an other account: a reset is due.
        func stopped(_ mode: AutoSwitch.Mode) -> Bench {
            let bench = waits(mode)
            bench.numbers(96, 90, 90)
            bench.safe.usageRead()
            return bench
        }
        func reset(_ bench: Bench) {
            bench.numbers(10, 90, 90)
            bench.safe.usageRead()
        }
        let both = [Bench.id(1), Bench.id(2)].map { $0 + ".json" }

        for mode in [AutoSwitch.Mode.auto, .ask] {
            let read = waits(mode)
            read.numbers(10, 90, 90)
            read.safe.usageRead()
            expect("\(mode): the limit is reset while Clauds waits: tickets at once", !read.safe.isBusy
                   && read.request() == nil && read.tickets == both && read.ticket(2)?["cause"] as? String == "reset"
                   && read.events.isEmpty)
            for name in read.tickets { read.remove(read.home.appendingPathComponent("worklog-guard/continue/\(name)")) }
            read.safe.usageRead()
            expect("\(mode): only one time", read.tickets.isEmpty)

            let check = waits(mode)
            check.numbers(10, 90, 90)
            check.look()
            check.look()
            expect("\(mode): the last check sees the reset: tickets at once", !check.safe.isBusy
                   && check.request() == nil && check.tickets == both && check.events.isEmpty)

            let later = stopped(mode)
            expect("\(mode): no room: the wait ends, and no ticket yet", !later.safe.isBusy && later.tickets.isEmpty)
            later.safe.usageRead()
            reset(later)
            expect("\(mode): tickets for all paused sessions when the limit is reset", later.tickets == both)

            let atQuit = waits(mode)
            atQuit.numbers(96, 90, 90)
            atQuit.look()
            atQuit.look()
            reset(atQuit)
            expect("\(mode): also when the last check ended the wait", atQuit.tickets == both)

            let other = stopped(mode)
            other.state.mode = mode == .auto ? .ask : .auto
            other.safe.conditionsChanged()
            other.safe.usageRead()
            reset(other)
            expect("\(mode): a change to the other mode keeps the reset due", other.tickets == both)

            let unreadable = waits(mode)
            let programs = unreadable.programs
            unreadable.programs = nil
            unreadable.numbers(10, 90, 90)
            unreadable.safe.usageRead()
            unreadable.programs = programs
            unreadable.safe.usageRead()
            expect("\(mode): sessions that cannot be read are tried again", unreadable.tickets == both)
        }

        for (name, change) in [("sharing off", { (bench: Bench) in bench.state.shared = false }),
                               ("sharing on again", { $0.state.shared = false; $0.safe.conditionsChanged(); $0.state.shared = true }),
                               ("Side by Side", { $0.state.sideBySide = true })] {
            for mode in [AutoSwitch.Mode.auto, .ask] {
                let layout = stopped(mode)
                change(layout)
                layout.safe.conditionsChanged()
                reset(layout)
                expect("\(mode): \(name) keeps the reset that is due", layout.tickets == both)
            }
        }
        let ends: [(String, (Bench) -> Void, (Bench) -> Void)] = [
            ("mode Off", { $0.state.mode = .off }, { $0.state.mode = .auto }),
            ("an other account", { $0.state.activeID = $0.b.id }, { $0.state.activeID = $0.a.id }),
        ]
        for (name, change, back) in ends {
            let atOnce = stopped(.auto)
            change(atOnce)
            atOnce.safe.conditionsChanged()
            back(atOnce)
            reset(atOnce)
            expect("\(name) ends the reset that is due", atOnce.tickets.isEmpty)

            let atRead = stopped(.auto)
            change(atRead)
            atRead.numbers(10, 10, 90)
            atRead.safe.usageRead()
            expect("no ticket with \(name)", atRead.tickets.isEmpty)
            back(atRead)
            reset(atRead)
            expect("\(name) at a usage read ends the reset too", atRead.tickets.isEmpty)
        }

        for mode in [AutoSwitch.Mode.auto, .ask] {
            let panel = waits(mode)
            panel.safe.cancel()
            reset(panel)
            expect("\(mode): Cancel in the panel: no ticket", panel.tickets.isEmpty)

            let question = waits(mode)
            question.session(2, state: "working", status: "busy")
            question.pass(10 * 60)
            question.numbers()
            question.safe.tick()
            question.answer(.cancel)
            question.session(2, paused: "switch")
            reset(question)
            expect("\(mode): Cancel in the question: no ticket", !question.safe.isBusy && question.asked.count > 0
                   && question.tickets.isEmpty)
        }

        /// A new question or wait 20 minutes after the stop, with room on an other account.
        func again(_ mode: AutoSwitch.Mode) -> Bench {
            let bench = stopped(mode)
            bench.pass(20 * 60)
            bench.session(2, state: "working", status: "busy", paused: "switch")
            bench.numbers(96, 0, 50)
            bench.safe.usageRead()
            return bench
        }
        let cancels: [(String, AutoSwitch.Mode, Bool, (Bench) -> Void)] = [
            ("Not Now", .ask, true, { $0.answer(.cancel) }),
            ("no to Always Switch", .ask, true, { $0.answer(.always); $0.answer(.cancel) }),
            ("Cancel in the panel", .auto, false, { $0.safe.cancel() }),
            ("Cancel in the question", .auto, false, {
                $0.pass(10 * 60)
                $0.numbers(96, 0, 50)
                $0.safe.tick()
                $0.answer(.cancel)
            }),
        ]
        for (name, mode, staysDue, cancel) in cancels {
            let bench = again(mode)
            expect("\(name): a new flow started", bench.safe.isBusy)
            cancel(bench)
            expect("\(name): the flow is over", !bench.safe.isBusy)
            bench.session(2, paused: "switch")
            reset(bench)
            expect("\(name): an earlier reset that was due stays \(staysDue)", bench.tickets == (staysDue ? both : []))
        }
        let byHand = stopped(.auto)
        byHand.safe.switchByHand(to: byHand.b)
        byHand.answer(.cancel)
        reset(byHand)
        expect("Cancel of a switch by hand before any request keeps it", byHand.tickets == both)

        let afterWait = again(.auto)
        afterWait.numbers(10, 0, 50)
        afterWait.safe.usageRead()
        expect("a new wait that Clauds ends: the tickets are written", !afterWait.safe.isBusy
               && afterWait.tickets == both)

        let asked = Bench()
        asked.state.mode = .ask
        asked.session(1, paused: "limit")
        asked.numbers()
        asked.safe.usageRead()
        reset(asked)
        expect("no ticket when Clauds only asked", asked.question == nil && asked.tickets.isEmpty)

        let changed = waits(.auto)
        changed.state.mode = .ask
        changed.safe.conditionsChanged()
        reset(changed)
        expect("a wait that a change in the app ends: the paused sessions continue",
               !changed.safe.isBusy && changed.tickets == both)

        let removed = waits(.auto)
        removed.state.accounts.removeAll { $0.name == "B" }
        removed.look()
        removed.numbers(10, 90, 90)
        removed.safe.usageRead()
        expect("the target removed: the paused sessions continue", !removed.safe.isBusy && removed.tickets == both)
    }

    // MARK: The data folders

    private static func checkSwap(_ expect: Expect) {
        struct Failure: LocalizedError { var errorDescription: String? { "link failed." } }
        let fm = FileManager.default

        /// `claude`, `park` and `target`: whose data is in the folder afterwards. `failing`: the moves that fail,
        /// counted from 1.
        func run(_ name: String, hasData: Bool = true, newAccount: Bool = false, linkFails: Bool = false,
                 failing: Set<Int> = [], error: String?, claude: String?, park: String?, target: String?) {
            let bench = Bench()
            let claudeDir = bench.root.appendingPathComponent("swap/Claude")
            let parkDir = bench.root.appendingPathComponent("swap/Profiles/a")
            let targetDir = bench.root.appendingPathComponent("swap/Profiles/b")
            try? fm.createDirectory(at: parkDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            if hasData { bench.text(claudeDir.appendingPathComponent("who"), "A") }
            if !newAccount { bench.text(targetDir.appendingPathComponent("who"), "B") }
            func who(_ dir: URL) -> String? { try? String(contentsOf: dir.appendingPathComponent("who"), encoding: .utf8) }

            var moves = 0
            var linked: [String?] = []
            var found: String?
            do {
                try AccountStore.moveData(claudeDir: claudeDir, targetDir: targetDir, parkDir: parkDir, link: {
                    linked.append(who(claudeDir))
                    if linkFails { throw Failure() }
                }, move: { from, to in
                    moves += 1
                    if failing.contains(moves) { throw Failure() }
                    try fm.moveItem(at: from, to: to)
                })
            } catch SwitchError.notUndone(let targetIsActive, let cause) {
                found = "not undone, target \(targetIsActive), \(cause)"
            } catch let other {
                found = other.localizedDescription
            }
            expect("\(name): the error", found == error)
            expect("\(name): the folders", who(claudeDir) == claude && who(parkDir) == park && who(targetDir) == target)
            expect("\(name): the link step", linked == (newAccount || failing.contains(2) ? [] : ["B"]))
        }
        run("a switch", error: nil, claude: "B", park: "A", target: nil)
        run("an account without data", newAccount: true, error: nil, claude: nil, park: "A", target: nil)
        run("the target cannot move", failing: [2], error: "link failed.", claude: "A", park: nil, target: "B")
        run("the target cannot move and the old data cannot go back", failing: [2, 3],
            error: "not undone, target false, link failed.", claude: nil, park: "A", target: "B")
        run("the link step fails", linkFails: true, error: "link failed.", claude: "A", park: nil, target: "B")
        run("the link step fails without old data", hasData: false, linkFails: true, error: "link failed.",
            claude: nil, park: nil, target: "B")
        run("the new data cannot go back", linkFails: true, failing: [3],
            error: "not undone, target true, link failed.", claude: "B", park: "A", target: nil)
        run("the old data cannot go back", linkFails: true, failing: [4],
            error: "not undone, target true, link failed.", claude: "B", park: "A", target: nil)
        run("no data can go back", linkFails: true, failing: [4, 5],
            error: "not undone, target false, link failed.", claude: nil, park: "A", target: "B")

        let real = Bench()
        let claudeDir = real.root.appendingPathComponent("Claude")
        let parkDir = real.root.appendingPathComponent("a"), targetDir = real.root.appendingPathComponent("b")
        real.text(targetDir.appendingPathComponent("who"), "B")
        func moveData(park: URL) throws {
            try AccountStore.moveData(claudeDir: claudeDir, targetDir: targetDir, parkDir: park, link: {})
        }
        real.text(claudeDir.appendingPathComponent("who"), "?")
        let profiles = real.root.appendingPathComponent("Profiles", isDirectory: true)
        let id = UUID()
        func park(_ active: UUID?) -> URL { AccountStore.parkDir(activeID: active, profilesDir: profiles, now: real.now) }
        expect("the folder of the active account", park(id).path == profiles.appendingPathComponent(id.uuidString).path)
        let t = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: real.now)
        let unsaved = String(format: "Unsaved Claude login %04d-%02d-%02d %02d.%02d.%02d",
                             t.year!, t.month!, t.day!, t.hour!, t.minute!, t.second!)
        for name in [unsaved, unsaved + " 2", unsaved + " 3"] {
            let folder = park(nil)
            expect("data of no account: \(name)", folder.lastPathComponent == name
                   && folder.deletingLastPathComponent().path == profiles.path)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let spare = park(nil)
        try? fm.createDirectory(at: profiles, withIntermediateDirectories: true)
        expect("data of no account moves to its own folder", (try? moveData(park: spare)) != nil
               && (try? String(contentsOf: spare.appendingPathComponent("who"), encoding: .utf8)) == "?"
               && (try? String(contentsOf: claudeDir.appendingPathComponent("who"), encoding: .utf8)) == "B")
        try? fm.moveItem(at: claudeDir, to: targetDir)
        real.text(claudeDir.appendingPathComponent("who"), "A")
        try? fm.createDirectory(at: parkDir, withIntermediateDirectories: true)
        var inTheWay = false
        do { try moveData(park: parkDir) } catch SwitchError.profileFolderInTheWay { inTheWay = true } catch {}
        expect("a folder in the way: nothing moves", inTheWay && fm.fileExists(atPath: claudeDir.path)
               && fm.fileExists(atPath: targetDir.path))
        real.remove(parkDir)
        expect("the real move", (try? moveData(park: parkDir)) != nil && fm.fileExists(atPath: parkDir.path)
               && !fm.fileExists(atPath: targetDir.path))

        let a = UUID(), b = UUID()
        func active(_ error: Error) -> UUID? { AccountStore.activeID(after: error, from: a, to: b) }
        expect("a failed switch keeps the active account", active(SwitchError.claudeWouldNotQuit) == a)
        expect("the new data stayed: the new account is active",
               active(SwitchError.notUndone(targetIsActive: true, cause: "x")) == b)
        expect("no data stayed: no active account",
               active(SwitchError.notUndone(targetIsActive: false, cause: "x")) == nil)
        for targetIsActive in [true, false] {
            expect("the message names the cause", SwitchError.notUndone(targetIsActive: targetIsActive, cause: "the cause.")
                .localizedDescription.contains("the cause."))
        }
    }

    // MARK: A switch that fails

    private static func checkFailedSwitch(_ expect: Expect) async {
        func failing(_ error: Error, claudeWasOpen: Bool = true) async -> Bench {
            let bench = Bench()
            bench.session(1, paused: "switch")
            bench.swapError = error
            if claudeWasOpen {
                bench.numbers()
                bench.safe.usageRead()
                bench.look()
            } else {
                bench.state.claudeIsOpen = false
                bench.safe.switchByHand(to: bench.b)
            }
            await bench.settle()
            return bench
        }
        let moved = await failing(SwitchError.message("x"))
        let link = "claude://claude.ai/epitaxy/local_h1"
        expect("a failed switch opens Claude again and the paused session, then reports: no ticket",
               moved.events == ["swap B", "openClaude", link] && moved.eventsAtReport == moved.events && moved.errors == 1
                   && moved.tickets.isEmpty && moved.note == nil && !moved.safe.isBusy && moved.status == nil)
        let closed = await failing(SwitchError.message("x"), claudeWasOpen: false)
        expect("Claude was closed before: it stays closed", closed.events == ["swap B"] && closed.errors == 1)
        let half = await failing(SwitchError.notUndone(targetIsActive: true, cause: "x"))
        expect("with data in Claude's folder, Claude opens", half.events == ["swap B", "openClaude", link])
        let empty = await failing(SwitchError.notUndone(targetIsActive: false, cause: "x"))
        expect("without data in Claude's folder, Claude stays closed", empty.events == ["swap B"] && empty.errors == 1)

        let done = Bench()
        done.session(1, state: "working", status: "busy", paused: "limit")
        done.numbers()
        done.safe.usageRead()
        done.numbers(96, 90, 90)
        done.safe.usageRead()
        done.pass(20 * 60)
        done.numbers()
        done.safe.usageRead()
        done.session(1, paused: "limit")
        done.look()
        done.look()
        await done.settle()
        done.session(1, paused: "limit")   // it is open again
        for name in done.tickets { done.remove(done.home.appendingPathComponent("worklog-guard/continue/\(name)")) }
        done.state.activeID = done.a.id
        done.numbers(10, 90, 90)
        done.safe.usageRead()
        expect("a switch that worked ends the reset that was due", done.events.first == "swap B" && done.tickets.isEmpty)

        let kept = Bench()
        kept.session(1, state: "working", status: "busy")
        kept.numbers()
        kept.safe.usageRead()
        kept.numbers(96, 90, 90)
        kept.safe.usageRead()
        kept.pass(20 * 60)
        kept.swapError = SwitchError.claudeWouldNotQuit
        kept.quitWorks = false
        kept.numbers()
        kept.safe.usageRead()
        kept.session(1, paused: "switch")
        kept.look()
        kept.look()
        await kept.settle()
        kept.numbers(10, 90, 90)
        kept.safe.usageRead()
        expect("a switch that failed keeps it", kept.errors == 1 && kept.tickets.count == 1)
    }
}

extension SafeSwitchCheck {
    // MARK: Paused sessions do not stay paused

    private static func checkPausedStay(_ expect: Expect) async {
        let first = [Bench.id(1) + ".json"], both = [Bench.id(1), Bench.id(2)].map { $0 + ".json" }
        let link = "claude://claude.ai/epitaxy/local_h1"

        // Also when no session is open at the time of the reset.
        let wait = Bench()
        wait.session(1, paused: "limit")
        wait.session(2, paused: "switch")
        wait.numbers(96, 90, 90)
        wait.safe.usageRead()
        wait.programs = [:]
        wait.numbers(10, 90, 90)
        wait.safe.usageRead()
        expect("after a wait: the session that paused at the limit, also when it is closed", wait.tickets == first)

        let quit = Bench()
        quit.session(1, state: "working", status: "busy", paused: "limit")
        quit.session(2, paused: "switch")
        quit.numbers()
        quit.safe.usageRead()
        quit.programs = [:]
        quit.state.claudeIsOpen = false
        quit.look()
        quit.state.claudeIsOpen = true
        quit.numbers(10, 90, 90)
        quit.safe.usageRead()
        expect("the user quits Claude during a wait: the paused sessions continue", quit.tickets == both)

        let twice = Bench()
        twice.session(1, state: "working", status: "busy", paused: "limit")
        twice.numbers()
        twice.safe.usageRead()
        twice.numbers(96, 90, 90)
        twice.safe.usageRead()
        twice.programs = [:]
        twice.pass(20 * 60)
        twice.numbers()
        twice.safe.usageRead()
        twice.numbers(96, 90, 90)
        twice.safe.usageRead()
        twice.numbers(10, 90, 90)
        twice.safe.usageRead()
        expect("the sessions of an earlier stop stay due", twice.tickets == first)

        // A switch by hand that fails: without shared sessions, and with the mode Off.
        func failedByHand() async -> Bench {
            let bench = Bench()
            bench.state.mode = .off
            bench.state.shared = false
            bench.session(1, state: "working", status: "busy", paused: "limit")
            bench.swapError = SwitchError.message("x")
            bench.safe.switchByHand(to: bench.b)
            bench.answer(.switchNow)
            await bench.settle()
            return bench
        }
        let hand = await failedByHand()
        expect("by hand, a failed switch opens the paused session", hand.events == ["swap B", "openClaude", link]
               && hand.tickets.isEmpty)
        hand.numbers(10, 0, 50)
        hand.safe.usageRead()
        expect("and it continues, also without sharing and when Off", hand.tickets == first)
        let elsewhere = await failedByHand()
        elsewhere.state.activeID = elsewhere.b.id
        elsewhere.safe.conditionsChanged()
        elsewhere.state.activeID = elsewhere.a.id
        elsewhere.numbers(10, 0, 50)
        elsewhere.safe.usageRead()
        expect("by hand: a different account ends it", elsewhere.tickets.isEmpty)

        let off = Bench()
        off.session(1, paused: "switch")
        off.numbers()
        off.swapError = SwitchError.message("x")
        off.safe.usageRead()
        off.look()
        await off.settle()
        off.state.mode = .off
        off.safe.conditionsChanged()
        off.state.mode = .auto
        off.numbers(10, 90, 90)
        off.safe.usageRead()
        expect("a failed switch that Clauds started: the mode Off ends it", off.tickets.isEmpty)

        let saved = Bench()
        saved.state.mode = .off
        saved.session(1, state: "working", status: "busy", paused: "limit")
        saved.safe.switchByHand(to: saved.b)
        saved.answer(.saveAndSwitch)
        saved.state.accounts.removeAll { $0.name == "B" }
        saved.safe.conditionsChanged()
        saved.numbers(10, 0, 50)
        saved.safe.usageRead()
        expect("by hand, the target removed during the wait: it continues", !saved.safe.isBusy && saved.tickets == first)

        // The user selects Off during a wait, and then the automatic mode again.
        let again = Bench()
        again.session(1, state: "working", status: "busy", paused: "switch")
        again.numbers()
        again.safe.usageRead()
        again.state.mode = .off
        again.safe.conditionsChanged()
        again.state.mode = .auto
        again.safe.conditionsChanged()
        again.numbers(10, 90, 90)
        again.safe.usageRead()
        expect("Off during a wait ends it for good", !again.safe.isBusy && again.tickets.isEmpty)

        // A change of the folders that is about to quit Claude.
        let layout = Bench()
        layout.session(1, state: "working", status: "busy", paused: "switch")
        layout.numbers()
        layout.safe.usageRead()
        layout.safe.layoutWillChange()
        expect("a layout change ends the wait", !layout.safe.isBusy && layout.request() == nil && layout.tickets.isEmpty)
        layout.numbers(10, 90, 90)
        layout.safe.usageRead()
        expect("and its paused sessions continue", layout.tickets == first)

        let asking = Bench()
        asking.state.mode = .ask
        asking.session(1, paused: "limit")
        asking.numbers()
        asking.safe.usageRead()
        asking.safe.layoutWillChange()
        asking.numbers(10, 90, 90)
        asking.safe.usageRead()
        expect("a layout change closes a question, and no session was asked",
               !asking.safe.isBusy && asking.question == nil && asking.tickets.isEmpty)

        // Claude data of no saved account.
        let unsaved = Bench()
        unsaved.state.mode = .off
        unsaved.state.activeID = nil
        unsaved.kept = "Unsaved Claude login 2001-09-09 01.46.40"
        unsaved.safe.switchByHand(to: unsaved.b)
        unsaved.answer(.confirm)
        await unsaved.settle()
        expect("a switch without an active account works, and says where the data is",
               unsaved.events == ["swap B", "openClaude"] && unsaved.state.activeID == unsaved.b.id
                   && unsaved.note?.0 == "The earlier Claude login is kept"
                   && unsaved.note?.1 == "It belonged to no saved account. Its data is in Profiles/Unsaved Claude login 2001-09-09 01.46.40, in ~/Library/Application Support/Clauds.")

        // An account that Claude never opened.
        let fresh = Bench()
        fresh.state.withoutData = [fresh.b.id]
        fresh.numbers()
        fresh.safe.usageRead()
        expect("Clauds does not choose an account without data", fresh.status?.title == "Switching to C")
        let chosen = Bench()
        chosen.state.withoutData = [chosen.b.id]
        chosen.safe.switchByHand(to: chosen.b)
        chosen.answer(.confirm)
        await chosen.settle()
        expect("the user can choose it", chosen.events.first == "swap B")
    }

    // MARK: The clock goes back

    private static func checkClock(_ expect: Expect) {
        for back in [3600.0, 86400] {
            let ready = Bench()
            ready.session(1)
            ready.numbers()
            ready.safe.usageRead()
            ready.now -= back
            ready.numbers()
            ready.safe.tick()   // no time passed
            expect("\(back): after the clock went back, one look is not enough", ready.safe.task == nil)
            ready.look()
            expect("\(back): two looks are", ready.safe.task != nil)

            let question = Bench()
            question.session(1, state: "working", status: "busy")
            question.numbers()
            question.safe.usageRead()
            question.now -= back
            question.safe.tick()
            question.pass(10 * 60 - 1)
            question.safe.tick()
            expect("\(back): no question before 10 minutes", question.question == nil)
            question.pass(1)
            question.safe.tick()
            expect("\(back): the question 10 minutes after the clock went back", question.question != nil)

            let pause = Bench()
            pause.session(1, state: "working", status: "busy")
            pause.numbers()
            pause.safe.usageRead()
            pause.safe.cancel()
            pause.now -= back
            pause.numbers()
            pause.safe.usageRead()
            pause.pass(20 * 60 - 1)
            pause.numbers()
            pause.safe.usageRead()
            expect("\(back): the pause is still 20 minutes", !pause.safe.isBusy)
            pause.pass(1)
            pause.numbers()
            pause.safe.usageRead()
            expect("\(back): and not longer", pause.safe.isBusy)
        }
    }

    // MARK: An open question follows the facts

    private static func checkOpenQuestion(_ expect: Expect) {
        let waiting = Bench()
        waiting.session(1, state: "working", status: "busy")
        waiting.numbers()
        waiting.safe.usageRead()
        waiting.pass(10 * 60)
        waiting.numbers()
        waiting.safe.tick()
        waiting.session(2, state: "background")
        waiting.look()
        expect("the open question counts the sessions of now", waiting.asked.count == 1 && waiting.closed == 0
               && waiting.changes == 1 && waiting.question?.title == "2 Code sessions are not ready"
               && waiting.question?.message.contains("1 with background work") == true)
        waiting.look()
        expect("nothing new: no change", waiting.changes == 1)
        expect("a question that Clauds shows by itself", waiting.afterClicks == [false])

        let hand = Bench()
        hand.state.mode = .off
        hand.session(1, state: "working", status: "busy")
        hand.safe.switchByHand(to: hand.b)
        hand.session(1, state: "background")
        hand.safe.tick()
        expect("by hand, a new reason: the same window", hand.changes == 1 && hand.asked.count == 1
               && hand.question?.message.contains("1 with background work") == true)
        let old = hand.answerIt
        hand.session(1)
        hand.safe.tick()
        expect("by hand, all ready: the ready question in place of it", hand.asked.count == 2 && hand.closed == 1
               && hand.question?.message == "Claude quits and opens again with this account. All open Code sessions are ready."
               && hand.question?.buttons.map(\.title) == ["Switch", "Cancel"])
        expect("a click asked the first one, and not the second", hand.afterClicks == [true, false])
        old?(.switchNow)
        old?(.cancel)
        expect("the closed question does nothing", hand.safe.isBusy && hand.safe.task == nil)
        hand.session(1, state: "working", status: "busy")
        hand.safe.tick()
        expect("by hand, busy again: the first question again", hand.asked.count == 3
               && hand.question?.buttons.map(\.title) == ["Save and Switch", "Switch Now", "Cancel"])

        let ask = Bench()
        ask.state.mode = .ask
        ask.session(1)
        ask.numbers()
        ask.safe.usageRead()
        ask.session(2, state: nil)
        ask.safe.tick()
        expect("Ask: a session without the plugin is added to the text", ask.changes == 1
               && ask.asked.count == 1
               && ask.question?.message.hasSuffix(" Sessions without the worklog-guard plugin are not asked.") == true)
        ask.numbers(97, 0, 50)
        ask.safe.usageRead()
        expect("and new numbers change it too", ask.changes == 2 && ask.question?.message.hasPrefix("5h: 97% used.") == true)
        ask.answer(.always)
        expect("Always Switch is a click", ask.afterClicks == [false, true])
    }

    // MARK: All ready, but no usage numbers

    private static func checkNoNumbers(_ expect: Expect) async {
        let title = "Clauds cannot read the usage limits"
        let message = "All Code sessions are ready, and Clauds wants to switch to B. But it has no new usage numbers, so it does not know if the switch is still necessary.\n\nIf you switch now, Claude quits and opens again with B, and the paused sessions continue. If you keep waiting, Clauds switches when it has new numbers."
        func blind() -> Bench {
            let bench = Bench()
            bench.session(1, paused: "switch")
            bench.numbers()
            bench.safe.usageRead()
            bench.state.usage = [:]
            bench.look()
            return bench
        }
        let bench = blind()
        expect("no question before 10 minutes", bench.question == nil)
        bench.pass(10 * 60)
        bench.look()
        expect("after 10 minutes the question about the numbers", bench.question?.title == title
               && bench.question?.message == message
               && bench.question?.buttons.map(\.title) == ["Keep Waiting", "Switch Now", "Cancel"]
               && bench.question?.buttons.map(\.isDestructive) == [false, true, false])
        bench.look()
        bench.look()
        expect("it stays", bench.asked.count == 1 && bench.changes == 0 && bench.events.isEmpty)
        bench.session(1, state: "working", status: "busy")
        bench.look()
        expect("a busy session: a new question says that, because its button now stops work", bench.asked.count == 2
               && bench.closed == 1 && bench.question?.title == "1 Code session is not ready"
               && bench.question?.buttons.map(\.choice) == [.keepWaiting, .switchNow, .cancel])
        bench.session(1, paused: "switch")
        bench.look()
        bench.look()
        expect("ready again: the numbers again", bench.asked.count == 3 && bench.closed == 2
               && bench.question?.title == title)
        bench.numbers()
        bench.safe.usageRead()
        bench.look()
        bench.look()
        await bench.settle()
        expect("new numbers: it closes and Clauds switches", bench.question == nil && bench.events.first == "swap B")

        let keeps = blind()
        keeps.pass(10 * 60)
        keeps.look()
        keeps.answer(.keepWaiting)
        for _ in 0..<3 { keeps.look() }
        expect("Keep Waiting: no question for 10 minutes", keeps.question == nil && keeps.asked.count == 1)
        keeps.pass(10 * 60)
        keeps.look()
        expect("then again", keeps.asked.count == 2)
        keeps.answer(.switchNow)
        await keeps.settle()
        expect("Switch Now without numbers", keeps.events.first == "swap B" && keeps.tickets.count == 1)
    }

    // MARK: Texts

    private static func checkTexts(_ expect: Expect) {
        func asked(_ prepare: (Bench) -> Void) -> [String] {
            let bench = Bench()
            bench.state.mode = .ask
            prepare(bench)
            bench.numbers()
            bench.safe.usageRead()
            let effect = bench.question?.message.components(separatedBy: "\n\n").last ?? ""
            return [effect] + (bench.question?.buttons.map(\.title) ?? [])
        }
        let offered = ["Switch Once", "Always Switch", "Not Now"]
        let pause = "If you switch, Clauds asks the open Code sessions to save their work and pause. This can take 5 minutes or more. Then Claude quits and opens again with B, and the paused sessions continue."
        let cannot = "If you switch, Claude quits and opens again with B. Clauds cannot ask the open Code sessions to save their work, because the worklog-guard plugin is not active in them. Unfinished work in them stops."
        expect("some sessions without the plugin", asked { $0.session(1); $0.session(2, state: nil) }
               == [pause + " Sessions without the worklog-guard plugin are not asked."] + offered)
        expect("no session with the plugin", asked { $0.session(1, state: nil) } == [cannot] + offered)
        expect("sessions not known", asked { $0.programs = nil }
               == ["If you switch, Claude quits and opens again with B. Clauds cannot tell which Code sessions are open. Unfinished work in them stops."] + offered)
        expect("no open session", asked { _ in } == ["If you switch, Claude quits and opens again with B."] + offered)

        func byHand(_ prepare: (Bench) -> Void) -> String {
            let bench = Bench()
            prepare(bench)
            bench.safe.switchByHand(to: bench.b)
            return bench.question?.message ?? ""
        }
        let some = byHand { $0.session(1, state: "working", status: "busy"); $0.session(2, state: nil) }
        expect("by hand, some without the plugin", some.hasSuffix("Save and Switch asks them to save their work and pause. This can take 5 minutes or more. Sessions without the worklog-guard plugin are not asked. Then Claude quits and opens again with this account, and the paused sessions continue. Switch Now stops them."))
        let ready = byHand { $0.session(1, state: "working", status: "busy"); $0.session(2) }
        expect("by hand, all with the plugin", ready.contains("and pause. This can take 5 minutes or more. Then Claude quits"))

        func detail(_ prepare: (Bench) -> Void) -> String {
            let bench = Bench()
            prepare(bench)
            bench.numbers()
            bench.safe.usageRead()
            return bench.status?.detail ?? ""
        }
        expect("one session without the plugin", detail { $0.session(1, state: nil) }
               == "1 Code session can still be working.")
        expect("the plugin only in a ready session", detail {
            $0.session(1); $0.session(2, state: nil); $0.session(3, state: nil)
        } == "2 Code sessions can still be working.")
        expect("one of them has the plugin", detail {
            $0.session(1, state: "working", status: "busy"); $0.session(2, state: nil)
        } == "Waiting for 2 Code sessions to save and pause.")
        let slow = " Background work can need 5 minutes or more to stop."
        expect("background work is named", detail { $0.session(1, state: "background") }
               == "Waiting for 1 Code session to save and pause." + slow)
        expect("also next to other reasons", detail {
            $0.session(1, state: "background"); $0.session(2, state: "working", status: "busy")
        } == "Waiting for 2 Code sessions to save and pause." + slow)
    }

    // MARK: The window of a question, never on the screen

    private static func checkWindow(_ expect: Expect) {
        let plan = AutoSwitch.Proposal(target: Account(id: UUID(), name: "B"),
                                       limit: .init(label: "5h", fullName: "5h", percent: 96), targetPercent: 10)
        let questions: [(SwitchQuestion, [SwitchQuestion.Choice])] = [
            (SwitchText.ask(current: "A", plan: plan, sessions: [], now: Date()), [.confirm, .always, .cancel]),
            (SwitchText.automatic(stop: 95), [.confirm, .cancel]),
            (SwitchText.notReady(target: "B", sessions: nil), [.keepWaiting, .switchNow, .cancel]),
            (SwitchText.noNumbers(target: "B"), [.keepWaiting, .switchIfReady, .cancel]),
            (SwitchText.byHandReady(target: "B", anyOpen: true, neverOpened: false, shared: true), [.confirm, .cancel]),
            (SwitchText.byHandNotReady(target: "B", sessions: [], canSave: true, someSilent: false, neverOpened: false,
                                       shared: true), [.saveAndSwitch, .switchNow, .cancel]),
            (SwitchText.byHandNotReady(target: "B", sessions: nil, canSave: false, someSilent: false, neverOpened: false,
                                       shared: true), [.cancel, .switchNow]),
        ]
        for (question, choices) in questions {
            var got: [SwitchQuestion.Choice] = []
            let window = QuestionWindow(question) { got.append($0) }
            window.layOut()
            var changed = question
            changed.message = String(repeating: "A longer text. ", count: 40)
            window.change(changed)
            let buttons = window.alert.buttons
            expect("\(question.title): the new text", window.alert.informativeText == changed.message
                   && window.alert.messageText == question.title)
            buttons.forEach { $0.performClick(nil) }
            expect("\(question.title): each button gives its choice",
                   buttons.map(\.title) == question.buttons.map(\.title) && got == choices)
            expect("\(question.title): the first click in an inactive window counts",
                   buttons.allSatisfy { $0.acceptsFirstMouse(for: nil) })
            let red = buttons.map { button in
                button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemRed
            }
            expect("\(question.title): a destructive button is red", red == question.buttons.map(\.isDestructive))
            expect("the window is not on the screen", !window.alert.window.isVisible)
        }
        let cancelFirst = QuestionWindow(questions[questions.count - 1].0) { _ in }
        cancelFirst.layOut()
        expect("with Cancel first, Escape cancels and Return does nothing",
               cancelFirst.alert.buttons.map(\.keyEquivalent) == ["\u{1b}", ""])
    }

    // MARK: The store

    /// A store on fake data below `bench.root`. It never quits or starts Claude.
    private static func store(_ bench: Bench) -> AccountStore {
        let store = AccountStore(demo: true, root: bench.root.appendingPathComponent("app", isDirectory: true))
        store.applyDemo(accounts: [bench.a, bench.b, bench.c], activeID: bench.a.id, sideBySide: false,
                        running: [], usage: [:])
        return store
    }

    private static func checkStore(_ expect: Expect) async {
        let bench = Bench()
        let store = store(bench)
        let (a, b, c) = (bench.a, bench.b, bench.c)
        func apply(active: UUID?, sideBySide: Bool = false, isSwitching: Bool = false) {
            store.applyDemo(accounts: [a, b, c], activeID: active, sideBySide: sideBySide, running: [], usage: [:],
                            isSwitching: isSwitching)
        }

        expect("sharing is on", store.switchState.shared)
        apply(active: a.id, sideBySide: true)
        expect("shared in the state is sessionsAreShared", !store.switchState.shared)
        apply(active: a.id)
        try? FileManager.default.createDirectory(at: store.profileDir(for: b.id), withIntermediateDirectories: true)
        expect("an account without a data folder is named, but not the active one", store.switchState.withoutData == [c.id])

        // The saved account names the data that is in Claude's folder.
        var written: SavedState?
        store.writeState = { written = try? JSONDecoder().decode(SavedState.self, from: $0) }
        let failures: [(String, Error, UUID?)] = [
            ("nothing moved", SwitchError.claudeWouldNotQuit, a.id),
            ("the new data stayed", SwitchError.notUndone(targetIsActive: true, cause: "x"), b.id),
            ("no data stayed", SwitchError.notUndone(targetIsActive: false, cause: "x"), nil),
        ]
        for (name, failure, active) in failures {
            apply(active: a.id)
            written = nil
            var thrown = false
            do { try await store.switchFolders(to: b.id) { throw failure } } catch { thrown = true }
            expect("a failed switch, \(name)", thrown && store.activeID == active && written != nil
                   && written?.activeID == active)
        }
        apply(active: a.id)
        try? await store.switchFolders(to: b.id) {}
        expect("a switch saves the new account", store.activeID == b.id && written?.activeID == b.id)

        // No other change of the folders while a switch moves them.
        let refusal = "Clauds is switching accounts now. Try again when the switch is done."
        func refused(_ work: () async throws -> Void) async -> Bool {
            do { try await work() } catch { return error.localizedDescription == refusal }
            return false
        }
        for how in ["the safe switch", "a move of the folders"] {
            apply(active: a.id, isSwitching: how == "a move of the folders")
            store.applyDemoSwitch(how == "the safe switch" ? .init(stage: .switching, title: "", detail: "") : nil)
            let changes: [(String, () async throws -> Void)] = [
                ("remove", { try store.remove(c) }),
                ("Share Code sessions", { try await store.setShareSessions(false) }),
                ("Side by Side", { try await store.setSideBySide(true) }),
                ("Sync now", { try await store.syncSessionsNow() }),
                ("a Claude copy", { try await store.showSideBySide(b) }),
            ]
            for (name, change) in changes {
                let no = await refused(change)
                expect("\(how): no \(name)", no && store.accounts.count == 3)
            }
            expect("\(how): no tidy", store.tidyIdleFolders() == nil)
        }
        apply(active: a.id)
        for stage in [SafeSwitch.Status.Stage.asking, .waiting] {
            store.applyDemoSwitch(.init(stage: stage, title: "", detail: ""))
            expect("while Clauds only asks or waits, folders can change", !store.isMoving)
        }
        let tidy = store.tidyIdleFolders()
        await tidy?.value
        let removed = (try? store.remove(c)) != nil
        expect("then remove and tidy work", tidy != nil && removed && store.accounts.count == 2)

        // Only the first account becomes active by itself.
        store.applyDemoSwitch(nil)
        store.applyDemo(accounts: [], activeID: nil, sideBySide: false, running: [], usage: [:])
        let first = store.addAccount(name: "First")
        expect("the first account is the active one", store.activeID == first.id)
        apply(active: nil)
        store.addAccount(name: "New")
        expect("with accounts and none active, a new one does not claim the login",
               store.activeID == nil && store.accounts.count == 4)

        // A name dialog that was open during a switch can answer late.
        apply(active: a.id)
        store.adoptCurrentLogin(name: "Late")
        expect("no save of the login while an account is active", store.accounts.count == 3 && store.activeID == a.id)
        for how in ["the safe switch", "a move of the folders"] {
            apply(active: nil, isSwitching: how == "a move of the folders")
            store.applyDemoSwitch(how == "the safe switch" ? .init(stage: .switching, title: "", detail: "") : nil)
            store.adoptCurrentLogin(name: "Late")
            expect("no save of the login during \(how)", store.accounts.count == 3 && store.activeID == nil)
        }
        store.applyDemoSwitch(nil)
        apply(active: nil)
        store.adoptCurrentLogin(name: "Mine")
        expect("without an active account the login is saved and active",
               store.accounts.count == 4 && store.activeID == store.accounts.last?.id)

        // No account is active: the panel offers to save the current login.
        store.applyDemoSwitch(nil)
        func height(_ active: UUID?) -> CGFloat {
            apply(active: active)
            return NSHostingView(rootView: MenuContent(store: store)).fittingSize.height
        }
        // An id of no account has the same rows, without the offer.
        expect("no active account: the panel offers to save the login", height(nil) > height(UUID()) + 10)
    }

    // MARK: Quit of Clauds during a switch

    private static func checkQuit(_ expect: Expect) async {
        let store = store(Bench())
        var replies = 0
        func quit(atMost: TimeInterval) -> NSApplication.TerminateReply {
            AppDelegate.terminateReply(store, atMost: atMost) { replies += 1 }
        }
        func stage(_ stage: SafeSwitch.Status.Stage?) {
            store.applyDemoSwitch(stage.map { .init(stage: $0, title: "", detail: "") })
        }
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        /// As AppKit waits for the reply: a run loop in the mode of dialogs, while the main queue stands still.
        func waitAsAppKit(_ seconds: TimeInterval) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end, RunLoop.main.run(mode: .modalPanel, before: end) {}
        }

        for other in [SafeSwitch.Status.Stage.asking, .waiting, nil] {
            stage(other)
            expect("no switch moves: Clauds quits at once", quit(atMost: 60) == .terminateNow)
        }
        stage(.switching)
        expect("during a switch Clauds quits later", quit(atMost: 60) == .terminateLater)
        await wait(0.5)
        expect("not before the switch is over", replies == 0)
        stage(nil)
        await wait(0.6)
        expect("then it quits, one time", replies == 1)
        stage(.switching)
        _ = quit(atMost: 0.3)
        waitAsAppKit(1)
        expect("a switch that does not end: it quits after the time limit", replies == 2)

        // Share Code sessions, Share Now and Side by Side move folders without a safe switch.
        func folders(moving: Bool) {
            store.applyDemo(accounts: [], activeID: nil, sideBySide: false, running: [], usage: [:], isSwitching: moving)
        }
        stage(nil)
        folders(moving: true)
        expect("while the folders move, Clauds quits later", quit(atMost: 60) == .terminateLater)
        await wait(0.5)
        expect("not before they are moved", replies == 2)
        folders(moving: false)
        await wait(0.6)
        expect("then it quits", replies == 3)
        folders(moving: true)
        _ = quit(atMost: 0.3)
        waitAsAppKit(1)
        expect("folders that do not stop moving: it quits after the time limit", replies == 4)
    }
}

extension SafeSwitchCheck {
    private static func ticketNames(_ numbers: [Int]) -> [String] { numbers.map { Bench.id($0) + ".json" } }
    private static func linkList(_ numbers: [Int]) -> [String] { numbers.map { "claude://claude.ai/epitaxy/local_h\($0)" } }

    // MARK: A later switch continues what an earlier one left paused

    private static func checkLaterSwitch(_ expect: Expect) async {
        /// Sessions 1 to 3 are paused. Session 1 closes during the wait. The quit fails.
        func failedQuit() async -> Bench {
            let bench = Bench()
            bench.session(1, paused: "switch")
            bench.session(2, paused: "switch")
            bench.session(3, paused: "limit")
            bench.session(4, state: "working", status: "busy")
            bench.numbers()
            bench.safe.usageRead()
            bench.close(1)
            bench.session(4)
            bench.swapError = SwitchError.claudeWouldNotQuit
            bench.quitWorks = false
            bench.look()
            bench.look()
            await bench.settle()
            bench.swapError = nil
            bench.quitWorks = true
            bench.events = []
            return bench
        }
        func closeClaude(_ bench: Bench) {
            bench.state.claudeIsOpen = false
            bench.programs = [:]
        }

        let bench = await failedQuit()
        closeClaude(bench)
        bench.remove(bench.pausedFile(3))   // the user answered in it
        bench.safe.switchByHand(to: bench.b)
        await bench.settle()
        expect("a later switch: one ticket for each session that is still paused",
               bench.tickets == ticketNames([1, 2]) && bench.ticket(1)?["cause"] as? String == "switched")
        expect("and one link for each", bench.events == ["swap B", "openClaude"] + linkList([1, 2]))

        let stillOpen = await failedQuit()
        stillOpen.safe.switchByHand(to: stillOpen.b)
        stillOpen.press("Switch")
        await stillOpen.settle()
        expect("with Claude still open too, each session one time",
               stillOpen.tickets == ticketNames([1, 2, 3])
                   && stillOpen.events == ["swap B", "openClaude"] + linkList([1, 2, 3]))

        let cancelled = await failedQuit()
        cancelled.safe.switchByHand(to: cancelled.b)
        cancelled.press("Cancel")
        closeClaude(cancelled)
        cancelled.safe.switchByHand(to: cancelled.b)
        await cancelled.settle()
        expect("after a Cancel before any request, the next switch continues them",
               cancelled.tickets == ticketNames([1, 2, 3])
                   && cancelled.events == ["swap B", "openClaude"] + linkList([1, 2, 3]))

        // The session closed during the wait of the switch that then works.
        let during = Bench()
        during.session(1, paused: "switch")
        during.session(2, state: "working", status: "busy")
        during.numbers()
        during.safe.usageRead()
        during.close(1)
        during.session(2)
        during.look()
        during.look()
        await during.settle()
        expect("a paused session that closed during the wait continues too",
               during.tickets == ticketNames([1]) && during.links == linkList([1]))

        // Clauds ended the wait itself, and the session closed after that.
        let ended = Bench()
        ended.session(1, state: "working", status: "busy", paused: "switch")
        ended.numbers()
        ended.safe.usageRead()
        ended.numbers(96, 90, 90)
        ended.safe.usageRead()
        closeClaude(ended)
        ended.safe.switchByHand(to: ended.b)
        await ended.settle()
        expect("an ended switch: its sessions continue at the next one",
               ended.tickets == ticketNames([1]) && ended.links == linkList([1]))

        // The folders could not all go back: the new account is the active one.
        let half = await failedQuit()
        half.swapError = SwitchError.notUndone(targetIsActive: true, cause: "x")
        half.whileOpening = { half.safe.tick() }   // a tick comes while Claude opens again
        half.safe.switchByHand(to: half.b)
        half.press("Switch")
        await half.settle()
        expect("a failed switch opens each recorded session that is still paused",
               half.events == ["swap B", "openClaude"] + linkList([1, 2, 3]) && half.tickets.isEmpty)
        half.numbers(96, 10, 90)
        half.safe.usageRead()
        expect("after notUndone the reset is due for the account of now, with all sessions",
               half.tickets == ticketNames([1, 2, 3]))

        let empty = await failedQuit()
        empty.swapError = SwitchError.notUndone(targetIsActive: false, cause: "x")
        empty.safe.switchByHand(to: empty.b)
        empty.press("Switch")
        await empty.settle()
        empty.safe.tick()
        empty.state.claudeIsOpen = true   // opened by hand, with no account's data
        empty.safe.usageRead()
        expect("no reset ticket while no account is active", empty.tickets.isEmpty)
        empty.state.claudeIsOpen = false
        empty.swapError = nil
        empty.events = []
        empty.safe.switchByHand(to: empty.b)
        await empty.settle()
        expect("without an active account the sessions are kept for the next switch",
               empty.tickets == ticketNames([1, 2, 3])
                   && empty.events == ["swap B", "openClaude"] + linkList([1, 2, 3]))

        // A reset ticket too only while the session is paused.
        let answered = Bench()
        answered.session(1, paused: "limit")
        answered.session(2, paused: "limit")
        answered.numbers(96, 90, 90)
        answered.safe.usageRead()
        answered.remove(answered.pausedFile(1))
        answered.close(1)
        answered.close(2)
        answered.numbers(10, 90, 90)
        answered.safe.usageRead()
        expect("no reset ticket for a session that is not paused any more", answered.tickets == ticketNames([2]))
    }

    // MARK: A target that Claude never opened

    private static func checkNeverOpened(_ expect: Expect) async {
        let signIn = "Claude quits and opens again at the sign-in screen, because B was never opened in Claude"
        func byHand(_ prepare: (Bench) -> Void) -> Bench {
            let bench = Bench()
            bench.state.mode = .off
            bench.state.withoutData = [bench.b.id]
            prepare(bench)
            bench.safe.switchByHand(to: bench.b)
            return bench
        }
        func nothingContinues(_ name: String, _ bench: Bench) {
            expect("never opened, \(name): no ticket and no link",
                   bench.events == ["swap B", "openClaude"] && bench.tickets.isEmpty)
        }

        let ready = byHand { $0.session(1, paused: "limit") }
        expect("never opened, all ready",
               ready.question?.message == signIn + ". All open Code sessions are ready.")
        ready.press("Switch")
        await ready.settle()
        nothingContinues("all ready", ready)

        let none = byHand { _ in }
        expect("never opened, no open session", none.question?.message == signIn + ".")

        let busy = byHand {
            $0.session(1, state: "working", status: "busy")
            $0.session(2, state: nil)
        }
        expect("never opened, Save and Switch", busy.question?.message == "2 Code sessions are not ready. 1 still working. 1 with an unknown state.\n\nSave and Switch asks them to save their work and pause. This can take 5 minutes or more. Sessions without the worklog-guard plugin are not asked. Then Claude quits and opens again at the sign-in screen, because B was never opened in Claude. The paused sessions do not continue by themselves: answer in them later. Switch Now stops them.")
        busy.press("Save and Switch")
        busy.session(1, paused: "switch")
        busy.session(2)
        busy.look()
        busy.look()
        await busy.settle()
        nothingContinues("Save and Switch", busy)

        let silent = byHand { $0.session(1, state: nil, paused: "limit") }
        expect("never opened, without the plugin",
               silent.question?.message == "1 Code session can still be working. " + signIn + ", and unfinished work in open sessions stops.")
        silent.press("Switch Now")
        await silent.settle()
        nothingContinues("Switch Now", silent)

        let unlisted = byHand { $0.programs = nil }
        expect("never opened, sessions not known",
               unlisted.question?.message == "Clauds cannot tell which Code sessions are open. " + signIn + ", and unfinished work in open sessions stops.")

        // Sessions that an earlier switch left paused do not continue there either.
        let later = Bench()
        later.session(1, paused: "switch")
        later.numbers()
        later.swapError = SwitchError.claudeWouldNotQuit
        later.quitWorks = false
        later.safe.usageRead()
        later.look()
        await later.settle()
        later.swapError = nil
        later.events = []
        later.state.claudeIsOpen = false
        later.programs = [:]
        later.state.withoutData = [later.b.id]
        later.safe.switchByHand(to: later.b)
        await later.settle()
        nothingContinues("an earlier switch", later)
    }

    // MARK: The reset after a switch by hand

    private static func checkResetByHand(_ expect: Expect) async {
        func failed() async -> Bench {
            let bench = Bench()
            bench.state.mode = .off
            bench.session(1, paused: "limit")
            bench.swapError = SwitchError.message("x")
            bench.safe.switchByHand(to: bench.b)
            bench.press("Switch")
            await bench.settle()
            return bench
        }
        let blind = await failed()
        blind.safe.usageRead()
        expect("by hand, no usage numbers: the paused session continues",
               blind.tickets == ticketNames([1]) && blind.ticket(1)?["cause"] as? String == "reset")

        let full = await failed()
        full.numbers()
        full.safe.usageRead()
        expect("by hand, a limit that is known to be reached holds the ticket back", full.tickets.isEmpty)
        full.numbers(10)
        full.safe.usageRead()
        expect("until it is reset", full.tickets == ticketNames([1]))

        let started = Bench()
        started.session(1, paused: "switch")
        started.numbers()
        started.swapError = SwitchError.message("x")
        started.safe.usageRead()
        started.look()
        await started.settle()
        started.state.usage = [:]
        started.safe.usageRead()
        expect("a switch that Clauds started needs known numbers", started.tickets.isEmpty)
    }

    // MARK: A click does what the text on the screen says

    private static func checkClickMeansText(_ expect: Expect) async {
        func asking(_ prepare: (Bench) -> Void) -> Bench {
            let bench = Bench()
            bench.state.mode = .ask
            prepare(bench)
            bench.numbers()
            bench.safe.usageRead()
            return bench
        }
        // The text says that the sessions are asked. They change, and no look comes before the click.
        let changes: [(String, (Bench) -> Void)] = [
            ("the session with the plugin closes", { $0.close(1) }),
            ("the session list becomes unknown", { $0.programs = nil }),
        ]
        for (name, change) in changes {
            let bench = asking {
                $0.session(1, state: "working", status: "busy")
                $0.session(2, state: nil)
            }
            change(bench)
            bench.press("Switch Once")
            await bench.settle()
            expect("\(name) before the click: no quit, and Clauds waits", bench.events.isEmpty
                   && bench.safe.isBusy && bench.status?.stage == .waiting && bench.request() != nil)
        }
        // The text says that unfinished work stops. Then the click switches.
        let found: [(String, (Bench) -> Void, (Bench) -> Void)] = [
            ("the plugin appears", { $0.session(1, state: nil) }, { $0.session(1, state: "working", status: "busy") }),
            ("the list is known again", { $0.programs = nil }, {
                $0.programs = [:]
                $0.session(1, state: "working", status: "busy")
            }),
        ]
        for (name, prepare, change) in found {
            let bench = asking(prepare)
            change(bench)
            bench.press("Switch Once")
            await bench.settle()
            expect("\(name) before the click: the switch that the text announced",
                   bench.events.first == "swap B" && bench.request() == nil)
        }
        // No open session: nothing stops, so the two looks stay.
        let empty = asking { _ in }
        empty.press("Switch Once")
        await empty.settle()
        expect("with no open session, Switch Once waits for the two looks",
               empty.events.isEmpty && empty.status?.stage == .waiting)

        // After a look the text is new, and the click follows the new one.
        let renewed = asking { $0.session(1, state: "working", status: "busy"); $0.session(2, state: nil) }
        renewed.close(1)
        renewed.safe.tick()
        expect("a new meaning is a new question", renewed.asked.count == 2 && renewed.closed == 1
               && renewed.question?.message.hasSuffix("Unfinished work in them stops.") == true)
        renewed.press("Switch Once")
        await renewed.settle()
        expect("and its button switches at once", renewed.events.first == "swap B")
    }

    // MARK: Background work needs time to stop

    private static func checkStopTime(_ expect: Expect) async {
        let bench = Bench()
        bench.session(1, state: "working", status: "busy")
        bench.numbers()
        bench.safe.usageRead()
        bench.session(1, state: "background", paused: "switch")
        for _ in 0..<60 { bench.look() }   // 5 minutes
        await bench.settle()
        expect("background work for 5 minutes: no question and no quit",
               bench.asked.isEmpty && bench.events.isEmpty && bench.safe.isBusy)
        bench.session(1, paused: "switch")
        bench.look()
        await bench.settle()
        expect("then ready one time: no quit yet", bench.asked.isEmpty && bench.events.isEmpty)
        bench.look()
        await bench.settle()
        expect("ready two times: the switch, without a question",
               bench.asked.isEmpty && bench.events.first == "swap B" && bench.tickets == ticketNames([1]))

        let ever = Bench()
        ever.session(1, state: "background")
        ever.numbers()
        ever.safe.usageRead()
        for _ in 0..<119 { ever.look() }
        expect("background for ever: no question before 10 minutes", ever.asked.isEmpty)
        ever.look()
        expect("the first question after exactly 10 minutes", ever.asked.count == 1
               && ever.question?.message.contains("to B. 1 with background work or a scheduled wake-up.\n") == true)
        for _ in 0..<720 { ever.look() }
        await ever.settle()
        expect("and never a quit without the user", ever.events.isEmpty && ever.safe.isBusy)
    }

    // MARK: The clock jumps forward

    private static func checkClockJump(_ expect: Expect) async {
        let bench = Bench()
        bench.session(1)
        bench.numbers()
        bench.safe.usageRead()
        bench.now += 60
        bench.safe.tick()
        await bench.settle()
        expect("a jump of the clock between two looks gives no switch", bench.events.isEmpty && bench.safe.isBusy)
        bench.uptime += SafeSwitch.readyGap - 1
        bench.safe.tick()
        await bench.settle()
        expect("nor do 3 seconds", bench.events.isEmpty)
        bench.uptime += 1
        bench.safe.tick()
        await bench.settle()
        expect("4 seconds that passed do", bench.events.first == "swap B")
    }

    // MARK: An error that a Task found

    private static func checkTaskErrors(_ expect: Expect) async {
        struct Failure: Error {}
        var shown = 0
        var goesOn = false
        Prompt.attempt({ throw Failure() }) { _ in
            // As the error window waits: a run loop in the mode of dialogs.
            var ran = false
            DispatchQueue.main.async { ran = true }
            let end = Date().addingTimeInterval(1)
            while !ran, Date() < end, RunLoop.main.run(mode: .modalPanel, before: end) {}
            goesOn = ran
            shown += 1
        }
        var quiet = 0
        Prompt.attempt({}) { _ in quiet += 1 }
        for _ in 0..<30 where shown == 0 { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(100))
        expect("an error of a Task is shown one time, and the main queue goes on", shown == 1 && goesOn)
        expect("without an error nothing is shown", quiet == 0)
    }
}

/// One small world: temporary folders, a clock that the checks move, and fakes that write down what happened.
@MainActor
private final class Bench {
    /// TMPDIR first: a sandbox gives its own temporary folder there.
    let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("clauds-check-\(UUID().uuidString)", isDirectory: true)
    let home: URL
    let data: URL
    let program: String
    let a = Account(id: UUID(), name: "A"), b = Account(id: UUID(), name: "B"), c = Account(id: UUID(), name: "C")

    var now = Date(timeIntervalSince1970: 1_000_000_000)
    /// The clock that only goes forward.
    var uptime: TimeInterval = 1000
    var programs: [pid_t: String]? = [:]
    var state: SafeSwitch.State
    var question: SwitchQuestion?
    var answerIt: ((SwitchQuestion.Choice) -> Void)?
    var asked: [SwitchQuestion] = []
    var closed = 0
    var events: [String] = []
    var errors = 0
    var status: SafeSwitch.Status?
    var note: (String, String)?
    /// How often an open question got a new text.
    var changes = 0
    /// One value for each question: it answers a click.
    var afterClicks: [Bool] = []
    /// The folder that the fake swap says it kept.
    var kept: String?
    var swapError: Error?
    /// The fake swap quits Claude before it fails or moves folders.
    var quitWorks = true
    /// The user opens Claude again before the folders move.
    var opensAgain = false
    var opens = true
    var eventsAtReport: [String]?
    /// Every detail text that the panel showed.
    var shown: [String] = []
    var turnedOn = 0
    var atSwap: (() -> Void)?
    var whileOpening: (() -> Void)?
    var beforeRead: (() -> Void)?
    private(set) var safe: SafeSwitch!

    init() {
        let fm = FileManager.default
        home = root.appendingPathComponent(".claude", isDirectory: true)
        data = root.appendingPathComponent("Claude", isDirectory: true)
        try? fm.createDirectory(at: home.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: data, withIntermediateDirectories: true)
        // The system gives program paths with links resolved (/var is a link to /private/var).
        let resolved = realpath(data.path, nil).map { pointer -> String in
            defer { free(pointer) }
            return String(cString: pointer)
        } ?? data.path
        program = resolved + "/claude-code/1/claude.app/Contents/MacOS/claude"
        state = .init(accounts: [a, b, c], activeID: a.id, usage: [:], mode: .auto, stop: AutoSwitch.fiveHourStop,
                      sideBySide: false,
                      shared: true, claudeIsOpen: true, isSwitching: false)
        safe = SafeSwitch(world: .init(
            now: { [unowned self] in now },
            uptime: { [unowned self] in uptime },
            state: { [unowned self] in state },
            sessions: { [unowned self] in
                beforeRead?()
                return read()
            },
            isPaused: { [unowned self] in reader.isPaused($0) },
            files: SwitchFiles(claudeHome: home),
            ask: { [unowned self] question, afterClick, answer in
                self.question = question
                answerIt = answer
                asked.append(question)
                afterClicks.append(afterClick)
                return SafeSwitch.Shown(
                    change: { [unowned self] question in
                        self.question = question
                        changes += 1
                    },
                    close: { [unowned self] in
                        self.question = nil
                        closed += 1
                    })
            },
            swap: { [unowned self] target in
                events.append("swap \(target.name)")
                atSwap?()
                if quitWorks {
                    state.claudeIsOpen = false
                    programs = programs.map { _ in [:] }   // the sessions end with Claude
                }
                if opensAgain { state.claudeIsOpen = true }
                if let swapError {
                    // As the store does it.
                    state.activeID = AccountStore.activeID(after: swapError, from: state.activeID ?? target.id, to: target.id)
                    throw swapError
                }
                state.activeID = target.id
                state.withoutData.remove(target.id)   // its data is in Claude's folder now
                return kept
            },
            openClaude: { [unowned self] in
                events.append("openClaude")
                whileOpening?()
                if opens { state.claudeIsOpen = true }
                return opens
            },
            open: { [unowned self] link in events.append(link.absoluteString) },
            report: { [unowned self] _ in
                errors += 1
                eventsAtReport = events
            },
            turnOnAutomatic: { [unowned self] in
                turnedOn += 1
                state.mode = .auto
            },
            show: { [unowned self] status in
                self.status = status
                if let status { shown.append(status.detail) }
            },
            note: { [unowned self] title, detail in note = (title, detail) }))
        Self.made.append(self)
    }

    /// Every bench stays until the end, so that a switch that a check did not wait for still finds it.
    private static var made: [Bench] = []

    static func discardAll() {
        for bench in made {
            SessionBackup.unlock(bench.root)
            try? FileManager.default.removeItem(at: bench.root)
        }
        made = []
    }

    nonisolated static func id(_ number: Int) -> String { "00000000-0000-4000-8000-\(String(format: "%012d", number))" }

    func sessionFile(_ number: Int) -> URL { home.appendingPathComponent("sessions/\(100 + number).json") }
    func statusFile(_ number: Int) -> URL { home.appendingPathComponent("worklog-guard/status/\(Self.id(number)).json") }
    func pausedFile(_ number: Int) -> URL { home.appendingPathComponent("worklog-guard/paused/\(Self.id(number)).json") }

    /// One open session with its files. `state` nil: without the plugin. A call again replaces it.
    func session(_ number: Int, state: String? = "ready", status: String = "idle", paused: String? = nil) {
        programs?[pid_t(100 + number)] = program
        put(sessionFile(number), ["pid": 100 + number, "sessionId": Self.id(number), "hostSessionId": "local_h\(number)",
                                  "entrypoint": "claude-desktop", "status": status])
        if let state {
            put(statusFile(number), ["v": 1, "session_id": Self.id(number), "state": state, "updated_at": 1])
        } else {
            remove(statusFile(number))
        }
        if let paused {
            put(pausedFile(number), ["v": 1, "session_id": Self.id(number), "at": 1, "cause": paused])
        } else {
            remove(pausedFile(number))
        }
    }

    var reader: SessionWatch.Reader {
        .init(claudeHome: home, dataDirs: [data], programs: { [unowned self] in programs }, parent: { _ in nil })
    }

    func read() -> [SessionWatch.Session]? { reader.read() }

    /// The window of the session is closed. Its status and `paused` files stay.
    func close(_ number: Int) {
        programs?[pid_t(100 + number)] = nil
        remove(sessionFile(number))
    }

    var links: [String] { events.filter { $0.hasPrefix("claude://") } }

    /// As the window does it: the choice of the button with this title in the question on the screen.
    func press(_ title: String) {
        guard let button = question?.buttons.first(where: { $0.title == title }) else { return }
        answer(button.choice)
    }

    func text(_ url: URL, _ text: String) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    func put(_ url: URL, _ record: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: record) else { return }
        text(url, String(decoding: data, as: UTF8.self))
    }

    func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    /// Moves a file or folder of `home` away and puts a link to it at its place.
    func relink(_ item: String) {
        let url = home.appendingPathComponent(item)
        let away = root.appendingPathComponent("away-\(UUID().uuidString)")
        try? FileManager.default.moveItem(at: url, to: away)
        try? FileManager.default.createSymbolicLink(at: url, withDestinationURL: away)
    }

    private func json(_ path: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent(path)) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    func request() -> [String: Any]? { json("worklog-guard/request.json") }
    func ticket(_ number: Int) -> [String: Any]? { json("worklog-guard/continue/\(Self.id(number)).json") }
    var tickets: [String] {
        let folder = home.appendingPathComponent("worklog-guard/continue").path
        return (try? FileManager.default.contentsOfDirectory(atPath: folder))?.sorted() ?? []
    }
    var expiry: Int? { request()?["expires_at"] as? Int }
    var milliseconds: Int { Int(now.timeIntervalSince1970 * 1000) }

    /// Live numbers of now. A is the current account.
    func usage(_ fiveHour: Int, live: Bool = true, resets: Bool = true) -> Usage {
        Usage(limits: [.init(label: "5h", fullName: "5h", percent: fiveHour, resetsAt: resets ? now + 3 * 3600 : nil),
                       .init(label: "Week", fullName: "Week", percent: 10, resetsAt: resets ? now + 72 * 3600 : nil)],
              sampledAt: now, isLive: live)
    }

    func numbers(_ first: Int = 96, _ second: Int = 0, _ third: Int = 50, live: Bool = true) {
        state.usage = [a.id: usage(first, live: live), b.id: usage(second), c.id: usage(third)]
    }

    /// Time in which the Mac is awake: it moves both clocks.
    func pass(_ seconds: TimeInterval) {
        now += seconds
        uptime += seconds
    }

    /// 5 seconds later.
    func look() {
        now += 5
        uptime += 5
        safe.tick()
    }

    func answer(_ choice: SwitchQuestion.Choice) { answerIt?(choice) }

    /// Waits for a quit and switch that started.
    func settle() async { await safe.task?.value }
}

extension SafeSwitchCheck {
    private static let firstLink = "claude://claude.ai/epitaxy/local_h1"
    private static let questionButtons = ["Keep Waiting", "Switch Now", "Cancel"]

    // MARK: "Switch Now" in the panel never stops work without a question

    private static func checkPanelSwitchNow(_ expect: Expect) async {
        /// A switch that Clauds started and that waits.
        func waiting(_ prepare: (Bench) -> Void) -> Bench {
            let bench = Bench()
            prepare(bench)
            bench.numbers()
            bench.safe.usageRead()
            return bench
        }
        let notReady: [(String, (Bench) -> Void, String)] = [
            ("a session works", { $0.session(1, state: "working", status: "busy", paused: "switch") },
             "1 Code session is not ready"),
            ("background work", { $0.session(1, state: "background", paused: "switch") }, "1 Code session is not ready"),
            ("sessions not known", { $0.programs = nil }, "Code sessions are not ready"),
        ]
        for (name, prepare, title) in notReady {
            let bench = waiting(prepare)
            bench.safe.switchWithoutWaiting()
            await bench.settle()
            expect("panel Switch Now, \(name): no quit, but the question", bench.events.isEmpty && bench.safe.isBusy
                   && bench.question?.title == title && bench.question?.buttons.map(\.title) == questionButtons
                   && bench.question?.buttons.map(\.choice) == [.keepWaiting, .switchNow, .cancel]
                   && bench.afterClicks == [true])
            bench.press("Switch Now")
            await bench.settle()
            expect("panel Switch Now, \(name): the button of the question switches", bench.events.first == "swap B")

            let keeps = waiting(prepare)
            keeps.safe.switchWithoutWaiting()
            keeps.press("Keep Waiting")
            keeps.pass(10 * 60 - 1)
            keeps.safe.tick()
            expect("panel Switch Now, \(name), Keep Waiting: no question for 10 minutes",
                   keeps.question == nil && keeps.asked.count == 1 && keeps.safe.isBusy)
            keeps.pass(1)
            keeps.safe.tick()
            expect("panel Switch Now, \(name): then the question again", keeps.asked.count == 2)
            keeps.press("Cancel")
            await keeps.settle()
            expect("panel Switch Now, \(name), Cancel: no quit", keeps.events.isEmpty && !keeps.safe.isBusy)
        }

        let already = waiting { $0.session(1, state: nil) }
        already.safe.switchWithoutWaiting()
        await already.settle()
        expect("panel Switch Now with the question open: one window, in front as after a click",
               already.events.isEmpty && already.question != nil && already.asked.count - already.closed == 1
                   && already.afterClicks.first == false && already.afterClicks.last == true)

        let ready = waiting { $0.session(1, paused: "switch") }
        ready.safe.switchWithoutWaiting()
        await ready.settle()
        expect("panel Switch Now, all ready: at once", ready.events.first == "swap B" && ready.asked.isEmpty
               && ready.tickets == ticketNames([1]))

        let blind = waiting { $0.session(1, paused: "switch") }
        blind.state.usage = [:]
        blind.safe.switchWithoutWaiting()
        await blind.settle()
        expect("panel Switch Now, no usage numbers: the question about them", blind.events.isEmpty
               && blind.question?.title == "Clauds cannot read the usage limits"
               && blind.question?.buttons.map(\.title) == questionButtons && blind.afterClicks == [true])
        blind.press("Switch Now")
        await blind.settle()
        expect("panel Switch Now, no usage numbers: its button switches", blind.events.first == "swap B")

        // The second read of the sessions is the check directly before the quit.
        let late = waiting { $0.session(1) }
        var reads = 0
        late.beforeRead = {
            reads += 1
            if reads == 2 { late.session(1, state: "working", status: "busy") }
        }
        late.safe.switchWithoutWaiting()
        await late.settle()
        expect("panel Switch Now, busy at the last check: the question", late.events.isEmpty
               && late.question?.title == "1 Code session is not ready" && late.afterClicks == [true])

        let reset = waiting { $0.session(1, paused: "switch") }
        reset.numbers(10, 10, 10)
        reset.safe.switchWithoutWaiting()
        await reset.settle()
        expect("panel Switch Now after the limit was reset: the wait ends, no question",
               reset.events.isEmpty && !reset.safe.isBusy && reset.asked.isEmpty)

        // The switch is not possible any more, and no look came yet.
        let off = waiting { $0.session(1, state: "working", status: "busy") }
        off.state.mode = .off
        off.safe.switchWithoutWaiting()
        expect("panel Switch Now for a switch that is not possible any more: the wait ends, no question",
               !off.safe.isBusy && off.asked.isEmpty && off.events.isEmpty)

        let hand = Bench()
        hand.state.mode = .off
        hand.session(1, state: "working", status: "busy")
        hand.safe.switchByHand(to: hand.b)
        hand.press("Save and Switch")
        hand.safe.switchWithoutWaiting()
        await hand.settle()
        expect("panel Switch Now after Save and Switch: the question too", hand.events.isEmpty
               && hand.question?.title == "1 Code session is not ready" && hand.afterClicks == [true, true])
    }

    // MARK: "Switch Now" under "All Code sessions are ready"

    private static func checkNoNumbersClick(_ expect: Expect) async {
        /// The question about the numbers, with all sessions ready.
        func asked() -> Bench {
            let bench = Bench()
            bench.session(1, paused: "switch")
            bench.numbers()
            bench.safe.usageRead()
            bench.state.usage = [:]
            bench.look()
            bench.pass(10 * 60)
            bench.look()
            return bench
        }
        let same = asked()
        expect("its Switch Now has its own choice",
               same.question?.buttons.map(\.choice) == [.keepWaiting, .switchIfReady, .cancel])
        same.press("Switch Now")
        await same.settle()
        expect("all still ready: the switch", same.events.first == "swap B" && same.tickets == ticketNames([1]))

        // The sessions change between the last look and the click.
        let changes: [(String, (Bench) -> Void, String)] = [
            ("a session works", { $0.session(1, state: "working", status: "busy", paused: "switch") },
             "1 Code session is not ready"),
            ("sessions not known", { $0.programs = nil }, "Code sessions are not ready"),
        ]
        for (name, change, title) in changes {
            let bench = asked()
            change(bench)
            bench.press("Switch Now")
            await bench.settle()
            expect("\(name) at that click: no quit, and the not-ready question", bench.events.isEmpty && bench.safe.isBusy
                   && bench.question?.title == title && bench.question?.buttons.map(\.choice)[1] == .switchNow
                   && bench.afterClicks.last == true)
            bench.press("Switch Now")
            await bench.settle()
            expect("\(name): its Switch Now switches", bench.events.first == "swap B")
        }

        // The click does not make the usage decision: it does what the text said.
        for (name, values) in [("the limit is reset", [10, 90, 90]), ("an other account is better", [96, 70, 0])] {
            let bench = asked()
            bench.numbers(values[0], values[1], values[2])
            bench.press("Switch Now")
            await bench.settle()
            expect("\(name), not yet read by Clauds: the switch that the text named", bench.events.first == "swap B")
        }
    }

    // MARK: A failed switch that leaves a different account active

    private static func checkSwapElsewhere(_ expect: Expect) async {
        func failed(shared: Bool, newAccountActive: Bool) async -> Bench {
            let bench = Bench()
            bench.state.mode = .off
            bench.state.shared = shared
            bench.session(1, state: "working", status: "busy", paused: "limit")
            bench.swapError = SwitchError.notUndone(targetIsActive: newAccountActive, cause: "x")
            bench.safe.switchByHand(to: bench.b)
            bench.press("Switch Now")
            await bench.settle()
            return bench
        }
        for shared in [true, false] {
            let bench = await failed(shared: shared, newAccountActive: true)
            expect("the new account stays active, sharing \(shared): Claude opens, links only with sharing",
                   bench.events == ["swap B", "openClaude"] + (shared ? [firstLink] : []) && bench.errors == 1
                       && bench.state.activeID == bench.b.id)
            bench.numbers(10, 10, 90)
            bench.safe.usageRead()
            expect("the new account stays active, sharing \(shared): a reset ticket only with sharing",
                   bench.tickets == ticketNames(shared ? [1] : []))
        }

        // No account is active: as before, the sessions are kept for the next switch.
        let empty = await failed(shared: false, newAccountActive: false)
        empty.swapError = nil
        empty.state.shared = true
        empty.state.claudeIsOpen = false
        empty.programs = [:]
        empty.safe.switchByHand(to: empty.b)
        await empty.settle()
        expect("no account active without sharing: the next switch still continues them", empty.tickets == ticketNames([1]))
    }

    // MARK: The waits count only the time in which the Mac is awake

    private static func checkAwakeTime(_ expect: Expect) {
        // The clock jumps, or the Mac sleeps: the time that only goes forward stands still.
        for jump: TimeInterval in [20 * 60, -20 * 60, 8 * 3600] {
            let bench = Bench()
            bench.session(1, state: "working", status: "busy")
            bench.numbers()
            bench.safe.usageRead()
            bench.now += jump
            bench.safe.tick()
            expect("\(jump): a jump brings no question", bench.question == nil)
            bench.uptime += 10 * 60 - 1
            bench.safe.tick()
            expect("\(jump): no question before 10 minutes awake", bench.question == nil)
            bench.uptime += 1
            bench.safe.tick()
            expect("\(jump): the question after 10 minutes awake", bench.asked.count == 1)
            bench.answer(.keepWaiting)
            bench.now += jump
            bench.safe.tick()
            expect("\(jump): after Keep Waiting a jump brings no question", bench.asked.count == 1)
            bench.uptime += 10 * 60 - 1
            bench.safe.tick()
            expect("\(jump): Keep Waiting holds for 10 minutes awake", bench.asked.count == 1)
            bench.uptime += 1
            bench.safe.tick()
            expect("\(jump): and not longer", bench.asked.count == 2)

            let pause = Bench()
            pause.session(1, state: "working", status: "busy")
            pause.numbers()
            pause.safe.usageRead()
            pause.safe.cancel()
            pause.now += jump
            pause.numbers()
            pause.safe.usageRead()
            expect("\(jump): a jump does not end the pause", !pause.safe.isBusy)
            pause.uptime += 20 * 60 - 1
            pause.safe.usageRead()
            expect("\(jump): the pause holds for 20 minutes awake", !pause.safe.isBusy)
            pause.uptime += 1
            pause.safe.usageRead()
            expect("\(jump): the pause is not longer", pause.safe.isBusy)
        }
    }

    // MARK: A Cancel before any request

    private static func checkEarlierDue(_ expect: Expect) async {
        /// A switch that Clauds started failed: session 1 is paused and due.
        func failed() async -> Bench {
            let bench = Bench()
            bench.session(1, paused: "switch")
            bench.numbers()
            bench.swapError = SwitchError.message("x")
            bench.safe.usageRead()
            bench.look()
            bench.look()
            await bench.settle()
            bench.swapError = nil
            bench.pass(20 * 60)
            return bench
        }
        func reset(_ bench: Bench) {
            bench.numbers(10, 90, 90)
            bench.safe.usageRead()
        }
        let clicked = await failed()
        clicked.safe.switchByHand(to: clicked.b)
        clicked.press("Cancel")
        expect("Cancel of a click on an account: no ticket yet", !clicked.safe.isBusy && clicked.tickets.isEmpty)
        reset(clicked)
        expect("a failed switch, then a click, Cancel, then the reset: the ticket comes", clicked.tickets == ticketNames([1]))

        for how in ["the panel", "the question"] {
            let waited = await failed()
            waited.session(2, state: "working", status: "busy")
            waited.safe.switchByHand(to: waited.b)
            waited.press("Save and Switch")
            if how == "the panel" {
                waited.safe.cancel()
            } else {
                waited.pass(10 * 60)
                waited.safe.tick()
                waited.press("Cancel")
            }
            reset(waited)
            expect("Cancel in \(how) while Clauds waits: nothing is due", !waited.safe.isBusy && waited.tickets.isEmpty)
        }
    }

    // MARK: By hand without shared sessions

    private static func checkByHandUnseen(_ expect: Expect) {
        func message(neverOpened: Bool = false, _ prepare: (Bench) -> Void) -> String? {
            let bench = Bench()
            bench.state.mode = .off
            bench.state.shared = false
            if neverOpened { bench.state.withoutData = [bench.b.id] }
            prepare(bench)
            bench.safe.switchByHand(to: bench.b)
            return bench.question?.message
        }
        let unseen = " Without Share Code sessions, B does not see the Code sessions that you have now."
        let account = "Claude quits and opens again with this account"
        let signIn = "Claude quits and opens again at the sign-in screen, because B was never opened in Claude"
        let stops = ", and unfinished work in open sessions stops."
        expect("by hand without sharing, all ready",
               message { $0.session(1) } == account + ". All open Code sessions are ready." + unseen)
        expect("by hand without sharing, no open session", message { _ in } == account + "." + unseen)
        expect("by hand with sharing, no open session: nothing to add", message {
            $0.state.shared = true
        } == account + ".")
        expect("by hand without sharing, not ready", message { $0.session(1, state: "working", status: "busy") }
               == "1 Code session can still be working. " + account + stops + unseen)
        expect("by hand without sharing, sessions not known", message { $0.programs = nil }
               == "Clauds cannot tell which Code sessions are open. " + account + stops + unseen)
        expect("by hand without sharing, never opened", message(neverOpened: true) { $0.session(1) }
               == signIn + ". All open Code sessions are ready." + unseen)
        expect("by hand without sharing, never opened, not ready", message(neverOpened: true) { $0.session(1, state: nil) }
               == "1 Code session can still be working. " + signIn + stops + unseen)
    }

    // MARK: Auto-switch needs shared sessions

    private static func checkNeedsSharing(_ expect: Expect) {
        for mode in [AutoSwitch.Mode.ask, .auto] {
            let bench = Bench()
            bench.state.mode = mode
            bench.state.shared = false
            bench.session(1, state: "working", status: "busy", paused: "limit")
            bench.numbers()
            bench.safe.usageRead()
            expect("\(mode) without sharing does nothing", !bench.safe.isBusy && bench.request() == nil
                   && bench.asked.isEmpty && bench.status == nil && bench.events.isEmpty)
            bench.state.shared = true
            bench.safe.usageRead()
            expect("\(mode) with sharing starts", bench.safe.isBusy)
            bench.state.shared = false
            bench.safe.tick()
            expect("\(mode): sharing off ends the flow", !bench.safe.isBusy && bench.request() == nil
                   && bench.question == nil && bench.status == nil)
        }
        let waits = Bench()
        waits.state.mode = .ask
        waits.session(1, state: "working", status: "busy")
        waits.numbers()
        waits.safe.usageRead()
        waits.press("Switch Once")
        waits.state.shared = false
        waits.look()
        expect("Ask: sharing off ends the wait", !waits.safe.isBusy && waits.request() == nil
               && waits.events.isEmpty)
    }

    // MARK: Turning sharing off, and a saved mode without sharing

    private static func checkShareOff(_ expect: Expect) async {
        for mode in [AutoSwitch.Mode.ask, .auto] {
            let app = FakeApp(Bench())
            app.store.setAutoSwitch(mode)
            app.writes = []
            try? await app.store.setShareSessions(false)
            expect("\(mode): sharing off turns auto-switch off, in one save", app.store.autoSwitch == .off
                   && !app.store.shareSessions && app.writes.count == 1 && app.writes.first?.autoSwitch == .off
                   && app.writes.first?.shareSessions == false)
        }

        let on = FakeApp(Bench())
        on.store.setAutoSwitch(.auto)
        try? await on.store.setShareSessions(true)
        expect("sharing on keeps the mode", on.store.autoSwitch == .auto && on.quits == 1)

        let stuck = FakeApp(Bench())
        stuck.store.setAutoSwitch(.auto)
        stuck.writes = []
        stuck.quitError = SwitchError.claudeWouldNotQuit
        var thrown = false
        do { try await stuck.store.setShareSessions(false) } catch { thrown = true }
        expect("a quit that fails changes neither sharing nor the mode", thrown && stuck.store.autoSwitch == .auto
               && stuck.store.shareSessions && stuck.writes.isEmpty)

        let beside = FakeApp(Bench())
        beside.sideBySide(true)
        beside.store.setAutoSwitch(.ask)
        try? await beside.store.setShareSessions(false)
        expect("in Side by Side the mode stays", beside.store.autoSwitch == .ask && beside.quits == 1)

        func started(_ mode: AutoSwitch.Mode, shared: Bool, sideBySide: Bool = false) async -> FakeApp {
            let app = FakeApp(Bench())
            if !shared { try? await app.store.setShareSessions(false) }
            if sideBySide { app.sideBySide(true) }
            app.store.setAutoSwitch(mode)
            app.writes = []
            app.store.startSafeSwitch()
            return app
        }
        for mode in [AutoSwitch.Mode.ask, .auto] {
            let app = await started(mode, shared: false)
            expect("at the start, \(mode) without sharing becomes Off and is saved", app.store.autoSwitch == .off
                   && app.writes.count == 1 && app.writes.first?.autoSwitch == .off
                   && app.writes.first?.shareSessions == false)
            expect("at the start, \(mode) without sharing: the note in the panel",
                   app.store.autoSwitchNote?.title == "Auto-switch is off"
                       && app.store.autoSwitchNote?.detail
                       == "It needs Share Code sessions. Turn on both in the panel to use it.")
        }
        let shared = await started(.ask, shared: true)
        expect("at the start with sharing the mode stays", shared.store.autoSwitch == .ask
               && shared.store.autoSwitchNote == nil && shared.writes.isEmpty)
        let off = await started(.off, shared: false)
        expect("at the start Off without sharing gives no note", off.store.autoSwitchNote == nil && off.writes.isEmpty)
        let inSideBySide = await started(.auto, shared: false, sideBySide: true)
        expect("at the start in Side by Side the mode stays", inSideBySide.store.autoSwitch == .auto
               && inSideBySide.store.autoSwitchNote == nil && inSideBySide.writes.isEmpty)
    }

    // MARK: The dialogs, without a window

    private static func checkDialogs(_ expect: Expect) async {
        func question(_ title: String, _ message: String, _ button: String) -> SwitchQuestion {
            .init(title: title, message: message,
                  buttons: [.init(title: button, choice: .confirm), .init(title: "Cancel", choice: .cancel)])
        }
        let quits = "Claude quits and opens again, and running Code sessions stop. "
        let every = "Then every account uses the same Code sessions. For each session, the newer version is kept."
        let separate = "Then each account has its own separate copy of the Code sessions."
        let ends = " Auto-switch turns off, because it needs shared sessions."
        let stop = "Stop sharing Code sessions?"
        func toggle(_ on: Bool, open: Bool, sideBySide: Bool = false, _ mode: AutoSwitch.Mode) -> SwitchQuestion? {
            SwitchText.sharing(on: on, claudeIsOpen: open, sideBySide: sideBySide, mode: mode)
        }
        for mode in AutoSwitch.Mode.allCases {
            expect("the toggle on, Claude open, \(mode)",
                   toggle(true, open: true, mode) == question("Share Code sessions?", quits + every, "Restart Claude"))
            expect("the toggle on, Claude closed, \(mode): no dialog", toggle(true, open: false, mode) == nil)
        }
        expect("the toggle off, Claude open", toggle(false, open: true, .off)
               == question(stop, quits + separate, "Restart Claude"))
        expect("the toggle off, Claude closed: no dialog", toggle(false, open: false, .off) == nil)
        for mode in [AutoSwitch.Mode.ask, .auto] {
            expect("the toggle off with \(mode), Claude open", toggle(false, open: true, mode)
                   == question(stop, quits + separate + ends, "Restart Claude"))
            expect("the toggle off with \(mode), Claude closed", toggle(false, open: false, mode) == question(
                stop, "Each account then has its own separate copy of the Code sessions." + ends, "Stop Sharing"))
        }
        expect("in Side by Side the toggle off keeps auto-switch", toggle(false, open: true, sideBySide: true, .auto)
               == question(stop, quits + separate, "Restart Claude")
               && toggle(false, open: false, sideBySide: true, .auto) == nil)

        // The Auto-Switch picker.
        let title = "Turn on Share Code sessions?"
        let why = "Auto-switch needs it, because the next account must see the same Code sessions.\n\n"
        let whileOpen = question(title, why + quits + every, "Restart Claude")
        let whileClosed = question(title, why + every, "Turn On")
        struct Picked {
            var app: FakeApp
            var asked: [SwitchQuestion]
            var errors: Int
        }
        func pick(_ mode: AutoSwitch.Mode, shared: Bool, open: Bool = true, sideBySide: Bool = false,
                  quitError: Error? = nil, _ answers: [Bool]) async -> Picked {
            let app = FakeApp(Bench())
            if !shared { try? await app.store.setShareSessions(false) }
            if sideBySide { app.sideBySide(true) }
            app.isOpen = open
            app.quitError = quitError
            (app.quits, app.opens, app.writes) = (0, 0, [])
            var asked: [SwitchQuestion] = []
            var left = answers
            var errors = 0
            let task = app.store.selectAutoSwitch(mode, confirm: {
                asked.append($0)
                return left.isEmpty ? false : left.removeFirst()
            }, show: { _ in errors += 1 })
            await task?.value
            // An error is shown from the run loop.
            for _ in 0..<30 where quitError != nil && errors == 0 { try? await Task.sleep(for: .milliseconds(100)) }
            return Picked(app: app, asked: asked, errors: errors)
        }
        func unchanged(_ picked: Picked) -> Bool {
            picked.app.store.autoSwitch == .off && !picked.app.store.shareSessions && picked.app.quits == 0
                && picked.app.writes.isEmpty
        }
        let asks = await pick(.ask, shared: true, [])
        expect("with sharing, Ask asks nothing", asks.asked.isEmpty && asks.app.store.autoSwitch == .ask
               && asks.app.quits == 0)
        let automatic = await pick(.auto, shared: true, [true])
        expect("with sharing, the automatic mode asks its question only",
               automatic.asked == [SwitchText.automatic(stop: 95)] && automatic.app.store.autoSwitch == .auto)
        let no = await pick(.auto, shared: true, [false])
        expect("a no to it changes nothing", no.app.store.autoSwitch == .off && no.app.writes.isEmpty)

        let turned = await pick(.ask, shared: false, [true])
        expect("without sharing, Ask asks to turn it on", turned.asked == [whileOpen])
        expect("a yes turns sharing on and selects the mode", turned.app.store.shareSessions
               && turned.app.store.autoSwitch == .ask && turned.app.quits == 1 && turned.app.opens == 1)
        let both = await pick(.auto, shared: false, [true, true])
        expect("the automatic mode asks its question, then this one", both.asked == [SwitchText.automatic(stop: 95), whileOpen]
               && both.app.store.shareSessions && both.app.store.autoSwitch == .auto)
        let first = await pick(.auto, shared: false, [false, true])
        expect("a no to the first question: no second one, nothing changes",
               first.asked == [SwitchText.automatic(stop: 95)] && unchanged(first))
        let second = await pick(.auto, shared: false, [true, false])
        expect("a no to the second question changes nothing", second.asked.count == 2 && unchanged(second))
        let closed = await pick(.ask, shared: false, open: false, [true])
        expect("with Claude closed its own text", closed.asked == [whileClosed] && closed.app.store.shareSessions
               && closed.app.store.autoSwitch == .ask && closed.app.opens == 0)
        let failed = await pick(.ask, shared: false, quitError: SwitchError.claudeWouldNotQuit, [true])
        expect("an error changes nothing, and it is shown", failed.app.store.autoSwitch == .off
               && !failed.app.store.shareSessions && failed.app.writes.isEmpty && failed.errors == 1)
        let off = await pick(.off, shared: false, [])
        expect("Off asks nothing", off.asked.isEmpty && off.app.store.autoSwitch == .off && off.app.quits == 0
               && !off.app.store.shareSessions)
        let beside = await pick(.ask, shared: false, sideBySide: true, [])
        expect("in Side by Side nothing is asked about sharing", beside.asked.isEmpty && beside.app.quits == 0)
    }

    // MARK: Events that must not end or start anything

    private static func checkUnmovedByEvents(_ expect: Expect) async {
        // A switch by hand keeps the account that the user clicked, also when the decision names another.
        for stage in ["asking", "waiting"] {
            let bench = Bench()
            bench.session(1, state: "working", status: "busy")
            bench.safe.switchByHand(to: bench.c)
            if stage == "waiting" { bench.press("Save and Switch") }
            bench.numbers(96, 0, 50)   // B is the best one
            bench.safe.usageRead()
            expect("by hand, \(stage): a usage read keeps the clicked account", bench.status?.title == "Switching to C")
            bench.numbers(10, 90, 90)
            bench.safe.usageRead()
            expect("by hand, \(stage): nor does a reset limit end it", bench.safe.isBusy)
            if stage == "asking" { bench.press("Save and Switch") }
            bench.session(1)
            bench.look()
            bench.look()
            await bench.settle()
            expect("by hand, \(stage): the switch goes to the clicked account", bench.events.first == "swap C")
        }

        // "Switch Now" of the panel does nothing outside the wait.
        let asking = Bench()
        asking.state.mode = .ask
        asking.session(1)
        asking.numbers()
        asking.safe.usageRead()
        let byHand = Bench()
        byHand.session(1, state: "working", status: "busy")
        byHand.safe.switchByHand(to: byHand.b)
        let cancelled = Bench()
        cancelled.session(1)
        cancelled.numbers()
        cancelled.safe.usageRead()
        cancelled.safe.cancel()
        for (name, bench) in [("Ask asks", asking), ("a click asks", byHand), ("after Cancel", cancelled)] {
            let before = (bench.asked.count, bench.closed, bench.status?.stage)
            bench.safe.switchWithoutWaiting()
            await bench.settle()
            expect("\(name): Switch Now of the panel does nothing", bench.events.isEmpty
                   && before == (bench.asked.count, bench.closed, bench.status?.stage))
        }

        // During the quit and switch nothing ends the flow: the tickets and links still come.
        let events: [(String, (Bench) -> Void)] = [
            ("a usage read with the limit reset", { $0.numbers(10, 90, 90); $0.safe.usageRead() }),
            ("a usage read with an other best account", { $0.numbers(96, 70, 0); $0.safe.usageRead() }),
            ("a change in the app", { $0.state.mode = .off; $0.safe.conditionsChanged() }),
            ("a change of the folders", { $0.safe.layoutWillChange() }),
            ("Switch Now of the panel", { $0.safe.switchWithoutWaiting() }),
        ]
        for (name, event) in events {
            let bench = Bench()
            bench.session(1, paused: "switch")
            bench.numbers()
            bench.safe.usageRead()
            var during = (busy: false, title: "")
            bench.atSwap = {
                event(bench)
                during = (bench.safe.isBusy, bench.status?.title ?? "")
            }
            bench.look()
            bench.look()
            await bench.settle()
            expect("\(name) during the switch: it goes on", during.busy && during.title == "Switching to B"
                   && bench.tickets == ticketNames([1]) && bench.links == [firstLink]
                   && bench.events.filter { $0 == "swap B" }.count == 1)
        }

        // An unknown session, or a list that is not known, never starts the row of ready looks.
        let unknown: [(String, (Bench) -> Void, (Bench) -> Void)] = [
            ("an unknown session", { $0.programs?[55] = $0.program }, { $0.programs?[55] = nil }),
            ("a list that is not known", { $0.programs = nil }, { $0.programs = [:] }),
        ]
        for (name, make, undo) in unknown {
            // A failed last check starts the row again, so each count of looks is tried.
            for looks in 0...3 {
                let bench = Bench()
                make(bench)
                bench.numbers()
                bench.safe.usageRead()
                for _ in 0..<looks { bench.look() }
                undo(bench)
                bench.look()
                await bench.settle()
                expect("\(looks) looks with \(name), then the first ready look is not enough", bench.events.isEmpty)
                bench.look()
                await bench.settle()
                expect("\(looks) looks with \(name), then the second one is", bench.events.first == "swap B")
            }
        }
    }

    // MARK: The wiring of the app, on temporary folders

    private static func checkAppWiring(_ expect: Expect) async {
        func who(_ dir: URL) -> String? { try? String(contentsOf: dir.appendingPathComponent("who"), encoding: .utf8) }

        let bench = Bench()
        let app = FakeApp(bench)
        let claudeDir = app.store.claudeDir
        let targetDir = app.store.profileDir(for: bench.b.id), parkDir = app.store.profileDir(for: bench.a.id)
        bench.text(claudeDir.appendingPathComponent("who"), "A")
        bench.text(targetDir.appendingPathComponent("who"), "B")
        var atQuit: [String?] = []
        app.atQuit = { atQuit = [who(claudeDir), who(targetDir)] }
        app.quitError = SwitchError.claudeWouldNotQuit
        var thrown = false
        do { _ = try await app.store.quitAndSwap(to: bench.b) } catch { thrown = true }
        expect("a quit that fails moves no folder", thrown && who(claudeDir) == "A" && who(targetDir) == "B"
               && app.store.activeID == bench.a.id)
        app.quitError = nil
        atQuit = []
        _ = try? await app.store.quitAndSwap(to: bench.b)
        expect("Claude quits before the folders move", atQuit == ["A", "B"] && who(claudeDir) == "B"
               && who(parkDir) == "A" && app.store.activeID == bench.b.id)

        let layoutBench = Bench()
        let layout = FakeApp(layoutBench)
        layout.store.switchByHand(to: layoutBench.b)
        expect("the store asks through the question that it was given", layout.asked.count == 1
               && layout.store.switchStatus?.stage == .asking)
        var closedAtQuit = -1
        layout.atQuit = { closedAtQuit = layout.closed }
        try? await layout.store.setShareSessions(true)
        expect("a change of the folders ends the question before Claude quits", closedAtQuit == 1
               && layout.store.switchStatus == nil)

        let quitBench = Bench()
        let quit = FakeApp(quitBench)
        quit.store.switchByHand(to: quitBench.b)
        let request = quitBench.root.appendingPathComponent("app/.claude/worklog-guard/request.json")
        quitBench.text(request, "{}")
        let delegate = AppDelegate()
        delegate.checkStore = quit.store
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        expect("a quit of Clauds cancels the switch", quit.closed == 1 && quit.store.switchStatus == nil
               && !FileManager.default.fileExists(atPath: request.path))

        let moving = FakeApp(Bench())
        moving.store.applyDemoSwitch(.init(stage: .switching, title: "", detail: ""))
        delegate.checkStore = moving.store
        // It stays in the switch until the checks are over, so that no reply reaches the app.
        expect("a quit of Clauds during a switch waits", delegate.applicationShouldTerminate(NSApp) == .terminateLater)
    }
}

extension SafeSwitchCheck {
    private static let refusal = "Clauds is switching accounts now. Try again when the switch is done."

    /// Until `done`, at most 3 seconds. An error is shown from the run loop.
    private static func wait(_ done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: Claude opens or closes while a question about sharing is on the screen

    private static func checkQuitQuestions(_ expect: Expect) async {
        /// The answer to one question, and what Claude does while it is on the screen.
        typealias Step = (yes: Bool, claude: Bool?)
        /// The picker (`pick`) or the toggle (`toggle`). `asked`: the questions that were on the screen.
        func run(pick: AutoSwitch.Mode? = nil, toggle: Bool = false, shared: Bool, mode: AutoSwitch.Mode = .off,
                 open: Bool, _ steps: [Step]) async -> (app: FakeApp, asked: [SwitchQuestion]) {
            let app = FakeApp(Bench())
            if !shared { try? await app.store.setShareSessions(false) }
            app.store.setAutoSwitch(mode)
            app.isOpen = open
            (app.quits, app.opens, app.writes) = (0, 0, [])
            var asked: [SwitchQuestion] = []
            var left = steps
            let confirm = { (question: SwitchQuestion) -> Bool in
                asked.append(question)
                guard !left.isEmpty else { return false }
                let step = left.removeFirst()
                if let claude = step.claude { app.isOpen = claude }
                return step.yes
            }
            let task: Task<Void, Never>?
            if let pick {
                task = app.store.selectAutoSwitch(pick, confirm: confirm, show: { _ in })
            } else {
                task = app.store.selectShareSessions(toggle, confirm: confirm, show: { _ in })
            }
            await task?.value
            return (app, asked)
        }
        // The texts of each question are in `checkDialogs`: here it counts which one was on the screen.
        let auto = SwitchText.automatic(stop: 95)
        let on = SwitchText.turnOnSharing(claudeIsOpen: false), restart = SwitchText.turnOnSharing(claudeIsOpen: true)
        func stopping(_ open: Bool, _ mode: AutoSwitch.Mode) -> SwitchQuestion? {
            SwitchText.sharing(on: false, claudeIsOpen: open, sideBySide: false, mode: mode)
        }
        func applied(_ app: FakeApp, shared: Bool, mode: AutoSwitch.Mode, quits: Int, opens: Int) -> Bool {
            app.store.shareSessions == shared && app.store.autoSwitch == mode && app.quits == quits && app.opens == opens
        }
        func unchanged(_ app: FakeApp, shared: Bool, mode: AutoSwitch.Mode) -> Bool {
            applied(app, shared: shared, mode: mode, quits: 0, opens: 0) && app.writes.isEmpty
        }

        let first = await run(pick: .auto, shared: false, open: false, [(true, true), (true, nil)])
        expect("Claude opens during question 1: question 2 names the quit", first.asked == [auto, restart]
               && applied(first.app, shared: true, mode: .auto, quits: 1, opens: 1))
        // What question 2 needs is read after question 1.
        let late = FakeApp(Bench())
        try? await late.store.setShareSessions(false)
        var lateAsked: [SwitchQuestion] = []
        late.store.selectAutoSwitch(.auto, confirm: {
            lateAsked.append($0)
            late.sideBySide(true)
            return true
        }, show: { _ in })
        expect("sharing is looked at after question 1", lateAsked == [auto] && late.store.autoSwitch == .auto)

        let second = await run(pick: .ask, shared: false, open: false, [(true, true), (true, nil)])
        expect("Claude opens during question 2: it is asked again", second.asked == [on, restart]
               && applied(second.app, shared: true, mode: .ask, quits: 1, opens: 1))
        let third = await run(pick: .auto, shared: false, open: false, [(true, nil), (true, true), (true, nil)])
        expect("the automatic mode, Claude opens during question 2", third.asked == [auto, on, restart]
               && applied(third.app, shared: true, mode: .auto, quits: 1, opens: 1))
        let refused = await run(pick: .ask, shared: false, open: false, [(true, true), (false, nil)])
        expect("a no to the repeated question of the picker changes nothing",
               refused.asked == [on, restart] && unchanged(refused.app, shared: false, mode: .off))
        let stays = await run(pick: .ask, shared: false, open: false, [(true, nil)])
        expect("Claude stays closed: one question", stays.asked == [on]
               && applied(stays.app, shared: true, mode: .ask, quits: 1, opens: 0))
        let gone = await run(pick: .ask, shared: false, open: true, [(true, false)])
        expect("Claude closes during a question that names the quit: it goes on", gone.asked == [restart]
               && applied(gone.app, shared: true, mode: .ask, quits: 1, opens: 0))

        for mode in [AutoSwitch.Mode.ask, .auto] {
            let yes = await run(toggle: false, shared: true, mode: mode, open: false, [(true, true), (true, nil)])
            let both = [stopping(false, mode), stopping(true, mode)]
            expect("\(mode): Claude opens during Stop Sharing, it is asked again", yes.asked == both
                   && applied(yes.app, shared: false, mode: .off, quits: 1, opens: 1))
            let no = await run(toggle: false, shared: true, mode: mode, open: false, [(true, true), (false, nil)])
            expect("\(mode): a no to the repeated question of the toggle changes nothing",
                   no.asked == both && unchanged(no.app, shared: true, mode: mode))
        }
        let closed = await run(toggle: false, shared: true, mode: .auto, open: false, [(true, nil)])
        expect("the toggle with Claude closed: one question", closed.asked == [stopping(false, .auto)]
               && applied(closed.app, shared: false, mode: .off, quits: 1, opens: 0))
        let closes = await run(toggle: false, shared: true, open: true, [(true, false)])
        expect("the toggle, Claude closes during the question: it goes on", closes.asked == [stopping(true, .off)]
               && applied(closes.app, shared: false, mode: .off, quits: 1, opens: 0))
        let no = await run(toggle: false, shared: true, mode: .auto, open: true, [(false, nil)])
        expect("a no to the toggle changes nothing", no.asked == [stopping(true, .auto)] && unchanged(no.app, shared: true, mode: .auto))
        let quiet = await run(toggle: true, shared: false, open: false, [])
        expect("the toggle on with Claude closed asks nothing", quiet.asked.isEmpty
               && applied(quiet.app, shared: true, mode: .off, quits: 1, opens: 0))

        let failing = FakeApp(Bench())
        failing.quitError = SwitchError.claudeWouldNotQuit
        var errors: [String] = []
        let task = failing.store.selectShareSessions(false, confirm: { _ in true },
                                                     show: { errors.append($0.localizedDescription) })
        await task?.value
        await wait { !errors.isEmpty }
        expect("the toggle shows its error", errors == [SwitchError.claudeWouldNotQuit.localizedDescription]
               && failing.store.shareSessions)
    }

    // MARK: The mode cannot change while Clauds switches

    private static func checkModeWhileMoving(_ expect: Expect) async {
        for how in ["the safe switch", "a move of the folders"] {
            for mode in AutoSwitch.Mode.allCases {
                let app = FakeApp(Bench())
                try? await app.store.setShareSessions(false)
                app.store.setAutoSwitch(mode == .off ? .auto : .off)
                let before = app.store.autoSwitch
                app.writes = []
                app.moving(how)
                var asked = 0
                var errors: [String] = []
                let task = app.store.selectAutoSwitch(mode, confirm: { _ in
                    asked += 1
                    return true
                }, show: { errors.append($0.localizedDescription) })
                await task?.value
                await wait { !errors.isEmpty }
                expect("\(how): \(mode) asks nothing, changes nothing, and says why", asked == 0
                       && errors == [refusal] && app.store.autoSwitch == before && app.writes.isEmpty)
            }
        }

        // A switch can start while the question is open.
        let during = FakeApp(Bench())
        var errors: [String] = []
        during.store.selectAutoSwitch(.auto, confirm: { _ in
            during.moving("the safe switch")
            return true
        }, show: { errors.append($0.localizedDescription) })
        await wait { !errors.isEmpty }
        expect("a switch that starts during the question: the mode stays",
               during.store.autoSwitch == .off && errors == [refusal])

        // A mode that was selected after the yes stays.
        for (name, later, atQuit) in [("before sharing starts", AutoSwitch.Mode.off, false),
                                      ("while Claude quits", .off, true), ("an other mode", .ask, true)] {
            let app = FakeApp(Bench())
            try? await app.store.setShareSessions(false)
            if atQuit { app.atQuit = { app.store.setAutoSwitch(later) } }
            let task = app.store.selectAutoSwitch(.auto, confirm: { _ in true }, show: { _ in })
            if !atQuit { app.store.setAutoSwitch(later) }
            await task?.value
            expect("a later pick stays, \(name)", task != nil && app.store.shareSessions && app.store.autoSwitch == later)
        }
    }

    // MARK: A change of the folders that fails

    /// A store with one session file in the folder of each account: A in Claude's folder, B and C in their own.
    /// The owner record is written here: a sandbox can refuse the atomic write of the app.
    private static func seeded(shared: Bool) async -> FakeApp {
        let app = FakeApp(Bench())
        let owners = ["a1": "a", "b1": "b", "b2": "b", "c1": "c", "new": "new"]
            .map { "\"local_\($0.key)\":\"acc-\($0.value)\"" }.joined(separator: ",")
        write(SessionLinker.ownersFile(app.store.sharedSessionsDir), "{\(owners)}")
        for (account, name) in zip(app.store.accounts, ["a", "b", "c"]) {
            sessionFile(app, account, "acc-\(name)/org1", "local_\(name)1")
        }
        if shared {
            try? await app.store.syncSessionsNow()
        } else {
            try? await app.store.setShareSessions(false)
        }
        (app.quits, app.opens, app.writes, app.isOpen) = (0, 0, [], true)
        return app
    }

    private static func dataDir(_ app: FakeApp, _ account: Account) -> URL {
        account.id == app.store.activeID ? app.store.claudeDir : app.store.profileDir(for: account.id)
    }

    private static func sessionsDir(_ app: FakeApp, _ number: Int) -> URL {
        dataDir(app, app.store.accounts[number]).appendingPathComponent("claude-code-sessions", isDirectory: true)
    }

    private static func sessionFile(_ app: FakeApp, _ account: Account, _ folder: String, _ name: String) {
        let file = dataDir(app, account).appendingPathComponent("claude-code-sessions/\(folder)/\(name).json")
        write(file, "{\"name\":\"\(name)\"}")
    }

    private static func write(_ file: URL, _ text: String) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: file)
    }

    /// The session files that exist, wherever they are.
    private static func allFiles(_ app: FakeApp) -> [String] {
        let root = app.store.supportDir.deletingLastPathComponent()
        let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return items.filter { $0.lastPathComponent.hasPrefix("local_") && !$0.path.contains("/_conflicts/failed change/") }
            .map { $0.lastPathComponent + " " + ((try? String(contentsOf: $0, encoding: .utf8)) ?? "?") }.sorted()
    }

    /// What Claude finds in each data folder: a link, or the session files of each folder.
    private static func layout(_ app: FakeApp) -> [String] {
        let fm = FileManager.default
        return app.store.accounts.indices.flatMap { number -> [String] in
            let root = sessionsDir(app, number)
            return ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted().flatMap { account -> [String] in
                let folder = root.appendingPathComponent(account)
                if (try? fm.destinationOfSymbolicLink(atPath: folder.path)) != nil { return ["\(number) \(account) link"] }
                return ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted().filter { org in
                    var isFolder: ObjCBool = false
                    let path = folder.appendingPathComponent(org).path
                    return fm.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
                }.map { org in
                    let files = (try? fm.contentsOfDirectory(atPath: folder.appendingPathComponent(org).path)) ?? []
                    return "\(number) \(account)/\(org) \(files.filter { $0.hasPrefix("local_") }.sorted())"
                }
            }
        }
    }

    /// Everything in the session folders, exactly: kind, link, contents, rights and date of each item. Not `_conflicts`.
    private static func tree(_ app: FakeApp) -> [String] {
        let fm = FileManager.default
        func items(_ dir: URL) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted().flatMap { name -> [String] in
                let item = dir.appendingPathComponent(name)
                guard name != "_conflicts", let facts = try? fm.attributesOfItem(atPath: item.path) else { return [] }
                let kind = facts[.type] as? FileAttributeType
                let link = (try? fm.destinationOfSymbolicLink(atPath: item.path)) ?? ""
                let text = kind == .typeRegular ? (try? String(contentsOf: item, encoding: .utf8)) ?? "?" : ""
                let date = kind == .typeRegular ? "\((facts[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)" : ""
                let line = "\(item.path) \(kind?.rawValue ?? "") \(facts[.posixPermissions] ?? 0) \(date) \(link) \(text)"
                return [line] + (kind == .typeDirectory ? items(item) : [])
            }
        }
        return app.store.accounts.indices.flatMap { items(dataDir(app, app.store.accounts[$0])) }
            + items(app.store.sharedSessionsDir) + items(SessionBackup.copyPlace(of: app.store.sharedSessionsDir))
    }

    private static func damageOwners(_ app: FakeApp) {
        write(SessionLinker.ownersFile(app.store.sharedSessionsDir), "{")
    }

    private static func failure(_ work: () async throws -> Void) async -> String {
        do { try await work() } catch { return error.localizedDescription }
        return ""
    }

    private static func permissions(_ url: URL, _ mode: Int) {
        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    private static func checkFailedLayout(_ expect: Expect) async {
        // A damaged owner record: both directions, Claude open and closed before.
        for shared in [true, false] {
            for open in [true, false] {
                let name = "a failed change from \(shared ? "shared" : "separate"), Claude \(open ? "open" : "closed")"
                let app = await seeded(shared: shared)
                let mode: AutoSwitch.Mode = shared ? .auto : .off
                app.store.setAutoSwitch(mode)
                app.writes = []
                app.isOpen = open
                damageOwners(app)
                let (before, files) = (tree(app), allFiles(app))
                var whileOpening: [Bool] = []
                app.atOpen = { whileOpening.append(app.store.isSwitching) }
                let message = await failure { try await app.store.setShareSessions(!shared) }
                expect("\(name): the error comes", message.hasPrefix("The session owner record cannot be read"))
                expect("\(name): the settings are as before, and saved", app.store.shareSessions == shared
                       && app.store.autoSwitch == mode && app.writes.last?.shareSessions == shared
                       && app.writes.last?.autoSwitch == mode)
                expect("\(name): the folders are as before", tree(app) == before && allFiles(app) == files
                       && files.count == 3)
                expect("\(name): Claude is as before", app.quits == 1 && app.opens == (open ? 1 : 0)
                       && app.isOpen == open && whileOpening == (open ? [true] : []) && !app.store.isSwitching)
            }
        }

        // Side by Side and its sharing setting go back too.
        let beside = await seeded(shared: true)
        damageOwners(beside)
        let noSide = await failure { try await beside.store.setSideBySide(true) }
        expect("a failed start of Side by Side leaves it off", !noSide.isEmpty && !beside.store.sideBySide
               && beside.writes.last?.sideBySide == false)
        let inSide = await seeded(shared: true)
        try? await inSide.store.setSideBySide(true)
        let separate = layout(inSide)
        damageOwners(inSide)
        let noShare = await failure { try await inSide.store.setShareSessions(true) }
        expect("a failed share in Side by Side leaves it off", !noShare.isEmpty && !inSide.store.shareInSideBySide
               && inSide.writes.last?.shareInSideBySide == false && inSide.store.sideBySide && layout(inSide) == separate)

        // Separate to shared, the second folder fails after a part of it moved.
        let half = await seeded(shared: false)
        sessionFile(half, half.store.accounts[1], "acc-b/org2", "local_b2")
        // A file next to the folders: nothing may put a folder in its place.
        write(sessionsDir(half, 1).appendingPathComponent("acc-b/note"), "x")
        write(half.store.sharedSessionsDir.appendingPathComponent("orgs/org2"), "")
        let (halfBefore, halfFiles) = (tree(half), allFiles(half))
        let halfError = await failure { try await half.store.setShareSessions(true) }
        expect("a link error at the second folder: every folder is as before",
               !halfError.isEmpty && !half.store.shareSessions && tree(half) == halfBefore)
        expect("a link error at the second folder: the session files are complete",
               allFiles(half) == halfFiles && halfFiles.count == 4)

        // The data folders of accounts can have the same Claude login, and then the same session too. Only the last
        // folder fails: it has a link that Clauds did not make.
        for shared in [false, true] {
            for sideBySide in [false, true] {
                let twice = await seeded(shared: false)
                let a = twice.store.accounts[0], b = twice.store.accounts[1], c = twice.store.accounts[2]
                sessionFile(twice, a, "acc-b/org1", "local_b0")
                sessionFile(twice, c, "acc-b/org3", "local_own")
                for (account, text) in [(a, "old"), (b, "new")] {
                    let folder = dataDir(twice, account).appendingPathComponent("claude-code-sessions/acc-b/org2")
                    write(folder.appendingPathComponent("local_b2.json"), text)
                    write(folder.appendingPathComponent("scheduled-tasks.json"), text)
                }
                if shared { try? await twice.store.setShareSessions(true) }
                if sideBySide { twice.sideBySide(!shared) }
                let last = sessionsDir(twice, 2)
                if shared {
                    // A folder that cannot change.
                    permissions(last, 0o500)
                } else {
                    let foreign = last.appendingPathComponent("zz", isDirectory: true)
                    try? FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
                    try? FileManager.default.createSymbolicLink(at: foreign.appendingPathComponent("x"),
                                                                withDestinationURL: twice.store.supportDir)
                }
                let before = tree(twice)
                twice.opens = 0
                twice.isOpen = true
                let error = await failure {
                    if sideBySide { try await twice.store.setSideBySide(shared) } else { try await twice.store.setShareSessions(!shared) }
                }
                let name = "accounts with the same login, from \(shared ? "shared" : "separate"), \(sideBySide ? "Side by Side" : "sharing")"
                expect("\(name): everything is exactly as before", !error.isEmpty && tree(twice) == before
                       && before.contains { $0.contains("local_own") } && twice.opens == 1)
                permissions(last, 0o700)
                twice.isOpen = false
                let (settled, files) = (layout(twice), allFiles(twice))
                await twice.store.tidyIdleFolders()?.value
                expect("\(name): it stays so", layout(twice) == settled && allFiles(twice) == files)
            }
        }

        // The copies: gone after a change that worked. A copy of a Clauds that ended in the middle is kept.
        let copied = await seeded(shared: false)
        let place = SessionBackup.copyPlace(of: sessionsDir(copied, 1))
        write(place.appendingPathComponent("acc-b/org1/local_left.json"), "left")
        try? await copied.store.setShareSessions(true)
        let kept = (FileManager.default.enumerator(atPath: copied.store.sharedSessionsDir.appendingPathComponent("_conflicts").path)?
            .allObjects as? [String] ?? []).filter { $0.hasSuffix("local_left.json") }
        expect("no copy stays after a change that worked, and an old copy is kept", copied.store.shareSessions
               && !tree(copied).contains { $0.contains("before-change") } && kept.count == 1)

        let leftShared = SessionBackup.copyPlace(of: copied.store.sharedSessionsDir)
        write(leftShared.appendingPathComponent("orgs/org1/local_left2.json"), "left")
        try? await copied.store.setShareSessions(false)
        expect("an old copy of the shared folder is kept too", !copied.store.shareSessions
               && (FileManager.default.enumerator(atPath: copied.store.sharedSessionsDir.appendingPathComponent("_conflicts").path)?
                    .allObjects as? [String] ?? []).filter { $0.hasSuffix("local_left2.json") }.count == 1
               && !FileManager.default.fileExists(atPath: leftShared.path))

        // Clauds can end between two steps of the way back: each session is always in a place that Clauds uses.
        for shared in [true, false] {
            let app = await seeded(shared: shared)
            let dirs = app.store.accounts.map { dataDir(app, $0) }
            let before = tree(app)
            func inUse() -> Set<String> {
                let places = dirs.indices.map { sessionsDir(app, $0) } + [app.store.sharedSessionsDir.appendingPathComponent("orgs")]
                return Set(places.flatMap { FileManager.default.enumerator(atPath: $0.path)?.allObjects as? [String] ?? [] }
                    .map { ($0 as NSString).lastPathComponent }.filter { $0.hasPrefix("local_") })
            }
            let backup = try? SessionBackup(dataDirs: dirs, sharedDir: app.store.sharedSessionsDir)
            for (dir, account) in zip(dirs, app.store.accounts) {
                try? SessionLinker.apply(claudeDir: dir, sharedDir: app.store.sharedSessionsDir, share: !shared,
                                         accountTag: "switcher:" + account.id.uuidString)
            }
            let changed = tree(app) != before
            var seen: [Int] = []
            let back = backup?.restore(sharedFirst: shared) { copy, original in
                try SessionBackup.exchange(copy, original)
                seen.append(inUse().count)
            }
            expect("each step back from a failed change of \(shared ? "shared" : "separate") keeps all sessions",
                   changed && back == true && seen.count >= 5 && seen.allSatisfy { $0 == 3 } && tree(app) == before)
        }

        // A folder that is locked in the Finder: it cannot go back, and still no session is hidden.
        let lockedApp = await seeded(shared: false)
        let lockedDir = sessionsDir(lockedApp, 2)
        lock(true, lockedDir)
        let lockedBefore = layout(lockedApp)
        let lockedError = await failure { try await lockedApp.store.setShareSessions(true) }
        expect("a locked folder: an error, and each account sees its sessions", !lockedError.isEmpty
               && layout(lockedApp) == lockedBefore && !lockedApp.store.shareSessions)
        lock(false, lockedDir)
        try? await lockedApp.store.setShareSessions(true)
        expect("after the unlock the change works, and no copy stays", lockedApp.store.shareSessions
               && !tree(lockedApp).contains { $0.contains("before-change") })

        await checkEndOnTheWayBack(expect)
        await checkRefusedWayBack(expect)

        // A locked item has a locked copy, and that goes too. The real items stay locked.
        let lockedItems = await seeded(shared: true)
        let own = sessionsDir(lockedItems, 1).appendingPathComponent("zz/local_x.json")
        let pooled = lockedItems.store.sharedSessionsDir.appendingPathComponent("orgs")   // the links lead to it
        write(own, "x")
        let inPool = pooled.appendingPathComponent("org1/local_a1.json")
        [own, inPool, pooled].forEach { lock(true, $0) }
        let keptBefore = tree(lockedItems)
        lockedItems.afterQuit = { lockedItems.isOpen = true }
        let opened = await failure { try await lockedItems.store.setShareSessions(false) }
        expect("no copy of a locked item stays, and the real one stays locked", !opened.isEmpty && tree(lockedItems) == keptBefore
               && [own, pooled].allSatisfy { isLocked($0) })
        SessionBackup.unlock(sessionsDir(lockedItems, 1))
        expect("an unlock does not follow a link", !isLocked(own) && isLocked(pooled) && isLocked(inPool))
        [own, pooled, inPool].forEach { lock(false, $0) }

        // One folder cannot go back: then none does, and the copies stay.
        for bad in 0..<5 {
            let app = await seeded(shared: false)
            let original = tree(app)
            let dirs = app.store.accounts.map { dataDir(app, $0) }
            let backup = try? SessionBackup(dataDirs: dirs, sharedDir: app.store.sharedSessionsDir)
            for dir in dirs { _ = try? SessionLinker.link(claudeDir: dir, sharedDir: app.store.sharedSessionsDir) }
            let changed = tree(app)
            var count = 0
            let back = backup?.restore(sharedFirst: bad % 2 == 0) { copy, original in
                count += 1
                if count == bad + 1 { throw CocoaError(.fileWriteUnknown) }
                try SessionBackup.exchange(copy, original)
            }
            expect("no way back at item \(bad): nothing moves", back == false && tree(app) == changed && count == 2 * bad + 1)
            expect("and then it works", backup?.restore(sharedFirst: false) == true && tree(app) == original)
        }

        // An item that cannot be copied: the change does not start.
        let noCopy = await seeded(shared: false)
        let locked = sessionsDir(noCopy, 1).appendingPathComponent("acc-b/org1/zz")
        write(locked, "x")
        permissions(locked, 0)
        let noCopyBefore = tree(noCopy)
        noCopy.writes = []
        let noCopyError = await failure { try await noCopy.store.setShareSessions(true) }
        expect("without a copy nothing changes", !noCopyError.isEmpty && tree(noCopy) == noCopyBefore
               && noCopy.writes.isEmpty && noCopy.opens == 1 && !noCopy.store.shareSessions)

        // Shared to separate, the first folder fails after a part of it moved.
        let part = await seeded(shared: true)
        let unreadable = part.store.sharedSessionsDir.appendingPathComponent("orgs/org1/zz")
        write(unreadable, "x")
        permissions(unreadable, 0)
        let (partBefore, partFiles) = (tree(part), allFiles(part))
        let partError = await failure { try await part.store.setShareSessions(false) }
        expect("an unlink error in the first folder: every folder is as before",
               !partError.isEmpty && part.store.shareSessions && tree(part) == partBefore)
        expect("an unlink error in the first folder: the session files are complete",
               allFiles(part) == partFiles && partFiles.count == 3)

        // A pick after the failure asks about sharing again.
        let again = await seeded(shared: false)
        damageOwners(again)
        var errors = 0
        let task = again.store.selectAutoSwitch(.ask, confirm: { _ in true }, show: { _ in errors += 1 })
        await task?.value
        await wait { errors > 0 }
        var asked = 0
        again.store.selectAutoSwitch(.ask, confirm: { _ in
            asked += 1
            return false
        }, show: { _ in })
        expect("a pick after the failure asks about sharing again", errors == 1 && asked == 1
               && again.store.autoSwitch == .off)
    }

    private static func lock(_ on: Bool, _ item: URL) {
        try? FileManager.default.setAttributes([.immutable: on], ofItemAtPath: item.path)
    }

    private static func isLocked(_ item: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: item.path))?[.immutable] as? Bool == true
    }

    /// The session files that each account sees, also through a link.
    private static func view(_ app: FakeApp) -> Set<String> {
        func names(_ dir: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] }
        return Set(app.store.accounts.indices.flatMap { number -> [String] in
            let root = sessionsDir(app, number)
            return names(root).flatMap { login in
                names(root.appendingPathComponent(login)).flatMap { org in
                    names(root.appendingPathComponent("\(login)/\(org)")).filter { $0.hasPrefix("local_") }
                        .map { "\(number) \(login)/\(org)/\($0)" }
                }
            }
        })
    }

    /// Clauds ends before each step of the way back: after the next start and its tidy, each account sees every
    /// session that it saw before the change.
    private static func checkEndOnTheWayBack(_ expect: Expect) async {
        let fm = FileManager.default
        for name in ["separate to shared", "shared to separate", "shared to shared"] {
            var end = 0
            while true {
                let app = await seeded(shared: name != "separate to shared")
                let root = app.store.supportDir.deletingLastPathComponent()
                let picture = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent + ".picture")
                // The change fails at a locked session, after others moved.
                let locked: URL
                switch name {
                case "separate to shared":
                    sessionFile(app, app.store.accounts[2], "acc-c/org3", "local_c3")
                    locked = sessionsDir(app, 2).appendingPathComponent("acc-c/org3/local_c3.json")
                case "shared to separate":
                    locked = app.store.sharedSessionsDir.appendingPathComponent("orgs/org1/local_c1.json")
                default:
                    sessionFile(app, app.store.accounts[1], "acc-new/org1", "local_n1")
                    sessionFile(app, app.store.accounts[1], "acc-new/org4", "local_n4")
                    locked = sessionsDir(app, 1).appendingPathComponent("acc-new/org4/local_n4.json")
                }
                lock(true, locked)
                let (seen, original) = (view(app), tree(app))
                var steps = 0
                app.store.exchangeFolders = { copy, original in
                    if steps == end { try fm.copyItem(at: root, to: picture) }
                    steps += 1
                    try SessionBackup.exchange(copy, original)
                }
                let error = await failure {
                    if name == "shared to shared" { try await app.store.syncSessionsNow() } else {
                        try await app.store.setShareSessions(name == "separate to shared")
                    }
                }
                let isBack = tree(app) == original
                let ended = steps > end
                if ended {
                    // The disk as it was at that step.
                    SessionBackup.unlock(root)
                    try? fm.removeItem(at: root)
                    try? fm.moveItem(at: picture, to: root)
                }
                app.isOpen = false
                await app.store.tidyIdleFolders()?.value
                lock(false, locked)
                await app.store.tidyIdleFolders()?.value
                expect("\(name), the end of Clauds at step \(end) of the way back: no session is hidden",
                       !error.isEmpty && isBack && seen.count >= 4 - (name == "shared to separate" ? 1 : 0)
                           && view(app).isSuperset(of: seen))
                guard ended else { break }
                end += 1
            }
            expect("\(name): the way back has steps", end >= 4)
        }
    }

    /// The copies cannot take the place of the folders: each account gets its own files again.
    private static func checkRefusedWayBack(_ expect: Expect) async {
        // The shared folder is locked, and the owner of a new session is not known yet.
        let app = await seeded(shared: false)
        sessionFile(app, app.store.accounts[0], "acc-a/org1", "local_a9")
        for (number, login) in ["acc-a", "acc-b"].enumerated() {
            write(sessionsDir(app, number).appendingPathComponent("\(login)/org1/archived-sessions.idx"), "{\"number\":\(number)}")
        }
        // The same Claude login in two accounts, and the folder of the second one is locked.
        let twice = await seeded(shared: false)
        sessionFile(twice, twice.store.accounts[0], "acc-b/org1", "local_b0")
        for (name, app, locked) in [("the shared folder", app, app.store.sharedSessionsDir), ("a folder", twice, sessionsDir(twice, 1))] {
            let seen = view(app)
            lock(true, locked)
            let error = await failure { try await app.store.setShareSessions(true) }
            expect("\(name) is locked: each account sees its own sessions", !error.isEmpty && view(app) == seen && seen.count == 4)
            app.isOpen = false
            await app.store.tidyIdleFolders()?.value
            lock(false, locked)
            await app.store.tidyIdleFolders()?.value
            expect("\(name) is locked: it stays so after the unlock", view(app) == seen)
            expect("\(name): then the change works", await failure { try await app.store.setShareSessions(true) }.isEmpty
                   && app.store.shareSessions && !tree(app).contains { $0.contains("before-change") })
        }

        // No step back works: every file of each account is exactly as before.
        let none = await seeded(shared: false)
        for (number, text) in [(0, "old"), (1, "new")] {
            let folder = sessionsDir(none, number).appendingPathComponent("acc-b")
            write(folder.appendingPathComponent("org2/local_b2.json"), text)
            write(folder.appendingPathComponent("org2/scheduled-tasks.json"), text)
            write(folder.appendingPathComponent("note"), text)
        }
        write(sessionsDir(none, 0).appendingPathComponent("acc-a/org1/scheduled-tasks.json"), "only A")
        // The shared folder had this one before the change, so it stays there.
        let pooledTasks = none.store.sharedSessionsDir.appendingPathComponent("orgs/org9/scheduled-tasks.json")
        for file in [pooledTasks, sessionsDir(none, 0).appendingPathComponent("acc-a/org9/scheduled-tasks.json")] {
            write(file, "both")
        }
        // Here A has a newer one of its own, and B has none: B gets the shared one, as from each tidy.
        let oldTasks = none.store.sharedSessionsDir.appendingPathComponent("orgs/org8/scheduled-tasks.json")
        write(oldTasks, "shared")
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: oldTasks.path)
        write(sessionsDir(none, 0).appendingPathComponent("acc-a/org8/scheduled-tasks.json"), "only A")
        sessionFile(none, none.store.accounts[1], "acc-b/org8", "local_b8")
        let given = sessionsDir(none, 1).appendingPathComponent("acc-b/org8/scheduled-tasks.json")
        let foreign = sessionsDir(none, 2).appendingPathComponent("zz", isDirectory: true)
        try? FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: foreign.appendingPathComponent("x"), withDestinationURL: none.store.supportDir)
        func ofAccounts() -> [String] {
            tree(none).filter { !$0.contains("before-change") && !$0.hasPrefix(none.store.sharedSessionsDir.path) }
        }
        let before = ofAccounts()
        none.store.exchangeFolders = { _, _ in throw CocoaError(.fileWriteUnknown) }
        let error = await failure { try await none.store.setShareSessions(true) }
        let after = ofAccounts()
        expect("no way back: each account has exactly its own files", !error.isEmpty && before.count > 12
               && before == after.filter { !$0.hasPrefix(given.path) } && FileManager.default.fileExists(atPath: pooledTasks.path))
        expect("no way back: a shared file is as before, and no account gets the one of a different account",
               [oldTasks, given].allSatisfy { (try? String(contentsOf: $0, encoding: .utf8)) == "shared" })

        // The shared folder or the owner record is locked: nothing starts, in both directions.
        for shared in [true, false] {
            for item in ["", "owners.json"] {
                let app = await seeded(shared: shared)
                let place = item.isEmpty ? app.store.sharedSessionsDir : app.store.sharedSessionsDir.appendingPathComponent(item)
                lock(true, place)
                let before = tree(app)
                app.writes = []
                let error = await failure { try await app.store.setShareSessions(!shared) }
                expect("a locked \(item.isEmpty ? "shared folder" : item), \(shared ? "shared" : "separate"): nothing changes",
                       error == "Clauds cannot change \(place.path). Nothing was changed. If it is locked in the Finder, unlock it and try again."
                           && tree(app) == before && app.writes.isEmpty && app.store.shareSessions == shared
                           && app.opens == 1)
                lock(false, place)
                expect("and then it works", await failure { try await app.store.setShareSessions(!shared) }.isEmpty
                       && app.store.shareSessions == !shared)
            }
        }
    }

    // MARK: Folder work outside a switch

    /// Holds each tidy of a store before it touches a folder.
    @MainActor private final class Gate {
        var held = true
        var started = 0

        init(_ store: AccountStore) {
            store.atTidy = {
                self.started += 1
                while self.held { try? await Task.sleep(for: .milliseconds(10)) }
            }
        }
    }

    private static func checkTidy(_ expect: Expect) async {
        let pause = { try? await Task.sleep(for: .milliseconds(200)) }
        /// B's folder is separate although sharing is on: a tidy, or a change, links it.
        func app() async -> (FakeApp, Gate) {
            let app = await seeded(shared: false)
            app.sideBySide(false)
            try? await app.store.setShareSessions(true)
            sessionFile(app, app.store.accounts[1], "acc-new/org1", "local_new")
            // C has no data folder: `remove` puts a folder in the Trash, and no check may do that.
            try? FileManager.default.removeItem(at: app.store.profileDir(for: app.store.accounts[2].id))
            (app.quits, app.opens, app.isOpen) = (0, 0, true)
            return (app, Gate(app.store))
        }
        func isLinked(_ app: FakeApp) -> Bool { !layout(app).contains { $0.hasPrefix("1 acc-new/") } }

        let (two, gate) = await app()
        let first = two.store.tidyIdleFolders(), second = two.store.tidyIdleFolders()
        await pause()
        expect("a second tidy waits for the first", gate.started == 1 && !isLinked(two))
        expect("tidying is no switch", !two.store.isMoving)
        // Kept: a `remove` that wrongly works must fail a check, not end the run.
        let third = two.store.accounts[2]
        let message = await failure { try two.store.remove(third) }
        expect("no remove during a tidy", message == "Clauds is checking the session folders. Try again in a moment."
               && two.store.accounts.count == 3)
        gate.held = false
        await first?.value
        await second?.value
        expect("then both run", gate.started == 2 && isLinked(two))
        expect("after the tidy, remove works", await failure { try two.store.remove(third) }.isEmpty
               && two.store.accounts.count == 2)

        // The second tidy runs when the first is done, and remove waits for it too.
        let (queued, queuedGate) = await app()
        queuedGate.held = false
        var whileSecond = ""
        var runs = 0
        let last = queued.store.accounts[2]
        queued.store.atTidy = {
            runs += 1
            guard runs == 2 else { return }
            whileSecond = await failure { try queued.store.remove(last) }
        }
        let one = queued.store.tidyIdleFolders(), other = queued.store.tidyIdleFolders()
        await one?.value
        await other?.value
        expect("no remove during the second tidy either", !whileSecond.isEmpty && queued.store.accounts.count == 3)

        for name in ["a switch", "a change of the folders", "a Claude copy"] {
            let (held, gate) = await app()
            _ = held.store.tidyIdleFolders()
            var done = false
            var whileOpening: [Bool] = []
            held.atOpen = { whileOpening.append(held.store.isSwitching) }
            let task = Task { @MainActor in
                switch name {
                case "a switch": _ = try? await held.store.quitAndSwap(to: held.store.accounts[2])
                case "a change of the folders": try? await held.store.setShareSessions(false)
                default: try? await held.store.showSideBySide(held.store.accounts[1])
                }
                done = true
            }
            await pause()
            let quits = name == "a switch" ? 1 : 0
            expect("\(name) during a tidy: it waits before it touches a folder", !done && held.quits == quits
                   && !isLinked(held) && held.store.activeID == held.store.accounts[0].id && held.store.shareSessions
                   && whileOpening.isEmpty && held.store.isSwitching)
            gate.held = false
            await task.value
            expect("\(name) after the tidy: it is done", done && !held.store.isSwitching
                   && (name != "a switch" || held.store.activeID == held.store.accounts[2].id))
            if name == "a Claude copy" {
                expect("a Claude copy opens while Clauds changes folders", whileOpening == [true] && isLinked(held))
            }
        }

        // Claude opens again before the quit is over, without a tidy.
        for name in ["a switch", "sharing off", "Side by Side"] {
            let (again, gate) = await app()
            gate.held = false
            again.afterQuit = { again.isOpen = true }
            again.writes = []
            let before = tree(again)
            let message = await failure {
                switch name {
                case "a switch": _ = try await again.store.quitAndSwap(to: again.store.accounts[1])
                case "sharing off": try await again.store.setShareSessions(false)
                default: try await again.store.setSideBySide(true)
                }
            }
            expect("\(name): Claude that opened again during the quit stays open, and nothing changes",
                   message == "Claude opened while Clauds prepared the change. Nothing was changed. Try again."
                       && again.isOpen && again.quits == 1 && again.opens == 0 && tree(again) == before
                       && again.store.shareSessions && !again.store.sideBySide && !again.store.isSwitching
                       && again.store.activeID == again.store.accounts[0].id)
        }

        // Claude opens while Clauds waits for the tidy.
        for name in ["a switch", "a change of the folders"] {
            let (opened, gate) = await app()
            opened.isOpen = name == "a switch"
            _ = opened.store.tidyIdleFolders()
            var message = ""
            let task = Task { @MainActor in
                message = await failure {
                    if name == "a switch" {
                        _ = try await opened.store.quitAndSwap(to: opened.store.accounts[2])
                    } else {
                        try await opened.store.setShareSessions(false)
                    }
                }
            }
            await pause()
            opened.isOpen = true
            gate.held = false
            await task.value
            expect("\(name): Claude that opened during the wait stays open, and nothing changes",
                   message == "Claude opened while Clauds prepared the change. Nothing was changed. Try again."
                       && opened.isOpen && opened.quits == (name == "a switch" ? 1 : 0) && opened.opens == 0
                       && opened.store.shareSessions && opened.store.activeID == opened.store.accounts[0].id
                       && !opened.store.isSwitching)
        }

        let (broken, brokenGate) = await app()
        brokenGate.held = false
        damageOwners(broken)
        let error = await failure { try await broken.store.showSideBySide(broken.store.accounts[1]) }
        expect("a Claude copy that fails resets the switching state", !error.isEmpty && !broken.store.isSwitching
               && broken.opens == 0)

        // Quit of Clauds during a tidy.
        let (quitting, quitGate) = await app()
        let tidy = quitting.store.tidyIdleFolders()
        var replies = 0
        func quit(atMost: TimeInterval) -> NSApplication.TerminateReply {
            AppDelegate.terminateReply(quitting.store, atMost: atMost) { replies += 1 }
        }
        expect("during a tidy Clauds quits later", quit(atMost: 60) == .terminateLater)
        try? await Task.sleep(for: .milliseconds(500))
        expect("not before the tidy is done", replies == 0)
        quitGate.held = false
        await tidy?.value
        try? await Task.sleep(for: .milliseconds(500))
        expect("then it quits, one time", replies == 1 && quit(atMost: 60) == .terminateNow)
        quitGate.held = true
        let long = quitting.store.tidyIdleFolders()
        _ = quit(atMost: 0.3)
        func waitAsAppKit() {
            let end = Date().addingTimeInterval(1)
            while Date() < end, RunLoop.main.run(mode: .modalPanel, before: end) {}
        }
        waitAsAppKit()
        expect("a tidy that does not end: it quits after the time limit", replies == 2)
        quitGate.held = false
        await long?.value
    }
}

/// A store on fake data below `bench.root` that can change its folders. Its Claude is a fake, and no question
/// reaches the screen.
@MainActor
private final class FakeApp {
    let store: AccountStore
    private let accounts: [Account]
    var isOpen = true
    var quits = 0
    var opens = 0
    var quitError: Error?
    var atQuit: (() -> Void)?
    var atOpen: (() -> Void)?
    var afterQuit: (() -> Void)?
    var writes: [SavedState] = []
    var asked: [SwitchQuestion] = []
    var closed = 0

    init(_ bench: Bench) {
        accounts = [bench.a, bench.b, bench.c]
        store = AccountStore(demo: true, root: bench.root.appendingPathComponent("app", isDirectory: true))
        sideBySide(false)
        store.claudeApp = .init(
            isRunning: { self.isOpen },
            quit: {
                self.atQuit?()
                self.quits += 1
                if let error = self.quitError { throw error }
                self.isOpen = false
                self.afterQuit?()
            },
            open: {
                self.atOpen?()
                self.opens += 1
                self.isOpen = true
            })
        store.writeState = { data in
            if let state = try? JSONDecoder().decode(SavedState.self, from: data) { self.writes.append(state) }
        }
        store.askQuestion = { question, _, _ in
            self.asked.append(question)
            return SafeSwitch.Shown(change: { _ in }, close: { self.closed += 1 })
        }
    }

    func sideBySide(_ on: Bool) {
        store.applyDemo(accounts: accounts, activeID: accounts[0].id, sideBySide: on, running: [], usage: [:])
    }

    /// `how`: "the safe switch" switches, or a move of the folders runs.
    func moving(_ how: String) {
        if how == "the safe switch" {
            store.applyDemoSwitch(.init(stage: .switching, title: "", detail: ""))
        } else {
            store.applyDemo(accounts: accounts, activeID: accounts[0].id, sideBySide: false, running: [], usage: [:],
                            isSwitching: true)
        }
    }
}
