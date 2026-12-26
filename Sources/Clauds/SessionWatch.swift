import Darwin
import Foundation

/// Which Code sessions of the desktop app are open, and whether a switch can stop each one without loss.
/// The contract is docs/SAFE-SWITCH.md, "Clauds: which sessions are open".
///
/// What is not known counts as not ready. This file only reads: it opens nothing for writing.
enum SessionWatch {
    /// Why a session is not ready. The order is the order of the reasons in a question.
    enum Reason: CaseIterable {
        case working, background, unsaved, failed, waiting, unknown

        var word: String {
            switch self {
            case .working: return "working"
            case .background: return "background"
            case .unsaved: return "unsaved"
            case .failed: return "failed"
            case .waiting: return "waiting"
            case .unknown: return "unknown"
            }
        }
    }

    struct Session: Equatable {
        /// Nil: a process without a readable session file, or an id that is not usable.
        var sessionId: String?
        /// The id in the `claude://` link of the session.
        var hostSessionId: String?
        var isPaused = false
        /// `limit` or `switch`. Nil when not paused, or when the `paused` file is damaged.
        var pauseCause: String?
        /// The plugin reports the state of this session.
        var hasStatus = false
        /// Nil: ready.
        var notReady: Reason?
    }

    /// The fields of one `~/.claude/sessions/<pid>.json` that count. Every field except the pid is nil
    /// when the file could not be read.
    struct SessionFile: Equatable {
        var pid: pid_t
        var sessionId: String?
        var hostSessionId: String?
        var entrypoint: String?
        var status: String?
    }

    struct Pause: Equatable {
        var cause: String?
    }

    // MARK: The decision

    /// One value for each open session.
    /// - `states`: session id to the `state` of the plugin.
    /// - `programs`: pid to program path for every running process. The path is empty when it cannot be read.
    /// - `dataDirs`: the Claude data folders of all accounts.
    /// - `parent`: the process that started a process. Nil: not known.
    /// - `own`: Clauds. It runs Claude Code's program to install the plugin, and that is no session.
    static func sessions(files: [SessionFile], states: [String: String], paused: [String: Pause],
                         programs: [pid_t: String], dataDirs: [String],
                         parent: (pid_t) -> pid_t? = { _ in nil }, own: pid_t = getpid()) -> [Session] {
        var result: [Session] = []
        var indexByID: [String: Int] = [:]
        var covered = Set<pid_t>()
        for file in files {
            // A file of a dead process, or of a process id that a different program has now: closed.
            guard let path = programs[file.pid] else { continue }
            guard path.isEmpty || isClaude(path, dataDirs: dataDirs) else { continue }
            covered.insert(file.pid)
            // A switch does not stop a session in a terminal. Without an entrypoint it can be either.
            if let entrypoint = file.entrypoint, entrypoint != "claude-desktop" { continue }

            let state = file.sessionId.flatMap { states[$0] }
            let pause = file.sessionId.flatMap { paused[$0] }
            let session = Session(sessionId: file.sessionId, hostSessionId: file.hostSessionId,
                                  isPaused: pause != nil, pauseCause: pause?.cause, hasStatus: state != nil,
                                  notReady: path.isEmpty ? .unknown : reason(status: file.status, state: state))
            // One session in two processes is one session, and it is ready only if both are.
            if let id = session.sessionId, let index = indexByID[id] {
                result[index].notReady = result[index].notReady ?? session.notReady
                result[index].hostSessionId = result[index].hostSessionId ?? session.hostSessionId
            } else {
                if let id = session.sessionId { indexByID[id] = result.count }
                result.append(session)
            }
        }
        // A Claude Code process of the desktop app that no session file names: an unknown session.
        // Not one that a session started: Claude Code runs its own program also for a search in a shell
        // command. The state of that session covers it.
        for (pid, path) in programs.sorted(by: { $0.key < $1.key })
        where !covered.contains(pid) && isSessionProgram(path, dataDirs: dataDirs)
            && !isStarted(pid, by: covered.union([own]), parent: parent) {
            result.append(Session(notReady: .unknown))
        }
        return result
    }

    /// Whether one of `sessions` is above `pid` in the process tree.
    private static func isStarted(_ pid: pid_t, by sessions: Set<pid_t>, parent: (pid_t) -> pid_t?) -> Bool {
        var pid = pid
        // A limit, because the tree can change during the walk.
        for _ in 0..<64 {
            guard let next = parent(pid), next > 1 else { return false }
            if sessions.contains(next) { return true }
            pid = next
        }
        return false
    }

    /// The plugin and Claude Code must agree on ready.
    private static func reason(status: String?, state: String?) -> Reason? {
        if status == "waiting" { return .waiting }
        switch state {
        case "working": return .working
        case "background": return .background
        case "unsaved": return .unsaved
        case "failed": return .failed
        case "ready": return status == "idle" ? nil : .unknown
        default: return .unknown
        }
    }

    /// The Claude Code program that the desktop app runs for a session.
    static func isSessionProgram(_ path: String, dataDirs: [String]) -> Bool {
        path.hasSuffix("/claude.app/Contents/MacOS/claude") && dataDirs.contains { path.hasPrefix($0 + "/") }
    }

    /// Wider than `isSessionProgram`, so that a change in Claude does not make open sessions look closed.
    private static func isClaude(_ path: String, dataDirs: [String]) -> Bool {
        (path as NSString).lastPathComponent == "claude" || dataDirs.contains { path.hasPrefix($0 + "/") }
    }

    // MARK: Ids

    /// The id becomes part of a file name, so only a UUID passes.
    static func isSessionID(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 36 else { return false }
        return bytes.enumerated().allSatisfy { index, byte in
            [8, 13, 18, 23].contains(index) ? byte == UInt8(ascii: "-") : Character(UnicodeScalar(byte)).isHexDigit
        }
    }

    /// The id becomes part of a link.
    static func isHostID(_ text: String) -> Bool {
        text.hasPrefix("local_") && text.utf8.count > 6 && text.utf8.count <= 200
            && text.utf8.allSatisfy { byte in
                let character = Character(UnicodeScalar(byte))
                return byte < 128 && (character.isLetter || character.isNumber || character == "-" || character == "_")
            }
    }

    // MARK: Reading

    /// Larger than any of these files can be.
    static let maxFileSize = 64 * 1024

    struct Reader {
        /// `~/.claude`
        var claudeHome: URL
        /// The Claude data folders of all accounts, or a folder that holds them.
        var dataDirs: [URL]
        /// Nil when the process list cannot be read. The checks give their own.
        var programs: () -> [pid_t: String]? = SessionWatch.runningPrograms
        var parent: (pid_t) -> pid_t? = SessionWatch.parentProcess

        /// Nil: not known, because the session folder or the process list cannot be read.
        func read() -> [Session]? {
            // The files first, then the processes. A session that starts in between is then a
            // process without a file (not ready), and not a file without a process (closed).
            guard let files = sessionFiles(), let programs = programs() else { return nil }
            var states: [String: String] = [:]
            var paused: [String: Pause] = [:]
            let ids = files.compactMap(\.sessionId)
            if let dir = openPluginFolder("status") {
                for id in ids { states[id] = SessionWatch.state(of: id, in: dir) }
                close(dir)
            }
            if let dir = openPluginFolder("paused") {
                for id in ids { paused[id] = SessionWatch.pause(of: id, in: dir) }
                close(dir)
            }
            // The system gives program paths with links resolved.
            let dirs = dataDirs.map { url -> String in
                guard let resolved = realpath(url.path, nil) else { return url.path }
                defer { free(resolved) }
                return String(cString: resolved)
            }
            return SessionWatch.sessions(files: files, states: states, paused: paused,
                                         programs: programs, dataDirs: dirs, parent: parent)
        }

        /// Whether the `paused` file of a session is there, also when the session is not open. Read in the
        /// same way as in `read`: no links, and a file that is there but cannot be read means paused.
        func isPaused(_ id: String) -> Bool {
            guard SessionWatch.isSessionID(id), let dir = openPluginFolder("paused") else { return false }
            defer { close(dir) }
            return SessionWatch.pause(of: id, in: dir) != nil
        }

        /// A folder of the plugin. The caller closes it. `~/.claude` can be a link. The plugin folder and
        /// everything in it must not be.
        private func openPluginFolder(_ name: String) -> Int32? {
            let home = open(claudeHome.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard home >= 0 else { return nil }
            defer { close(home) }
            guard let guardDir = SessionWatch.openFolder("worklog-guard", in: home) else { return nil }
            defer { close(guardDir) }
            return SessionWatch.openFolder(name, in: guardDir)
        }

        /// Empty when there is no folder, for example for a user who only chats: the processes still count.
        /// Nil when it is there but cannot be read.
        private func sessionFiles() -> [SessionFile]? {
            let folder = claudeHome.appendingPathComponent("sessions", isDirectory: true)
            let dir = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard dir >= 0 else { return errno == ENOENT ? [] : nil }
            defer { close(dir) }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
            return names.sorted().filter { $0.hasSuffix(".json") }.compactMap { name in
                if let data = SessionWatch.readFile(name, in: dir),
                   let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let number = record["pid"] as? Int, let pid = pid_t(exactly: number), pid > 0 {
                    let sessionId = record["sessionId"] as? String
                    let hostSessionId = record["hostSessionId"] as? String
                    return SessionFile(
                        pid: pid,
                        sessionId: sessionId.flatMap { SessionWatch.isSessionID($0) ? $0 : nil },
                        hostSessionId: hostSessionId.flatMap { SessionWatch.isHostID($0) ? $0 : nil },
                        entrypoint: record["entrypoint"] as? String,
                        status: record["status"] as? String)
                }
                // The file name is the process id. If that process is a Claude one, its session is unknown.
                guard let pid = pid_t(name.dropLast(5)), pid > 0 else { return nil }
                return SessionFile(pid: pid)
            }
        }
    }

    /// Opens a folder, but never through a link.
    static func openFolder(_ name: String, in parent: Int32) -> Int32? {
        let folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        return folder >= 0 ? folder : nil
    }

    /// Nil for a link, a pipe, a file that is too large, or a file that cannot be read.
    static func readFile(_ name: String, in folder: Int32) -> Data? {
        // O_NONBLOCK: a pipe with this name must not stop the app.
        let descriptor = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= off_t(maxFileSize),
              let data = try? handle.read(upToCount: maxFileSize + 1), data.count <= maxFileSize else { return nil }
        return data
    }

    /// A file of the plugin as a dictionary: version 1, with the id of its name inside.
    private static func record(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func matches(_ record: [String: Any], id: String) -> Bool {
        record["v"] as? Int == 1 && record["session_id"] as? String == id
    }

    private static func state(of id: String, in folder: Int32) -> String? {
        guard let data = readFile(id + ".json", in: folder), let record = record(data),
              matches(record, id: id) else { return nil }
        return record["state"] as? String
    }

    /// A `paused` file that is there but incomplete means paused: the plugin writes it without a rename.
    private static func pause(of id: String, in folder: Int32) -> Pause? {
        var info = stat()
        guard fstatat(folder, id + ".json", &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        guard let data = readFile(id + ".json", in: folder), let record = record(data) else { return Pause() }
        guard matches(record, id: id) else { return nil }
        return Pause(cause: record["cause"] as? String)
    }

    static func parentProcess(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(exactly: info.pbi_ppid)
    }

    /// Every running process and the path of its program. No subprocess. Nil when there is no list.
    static func runningPrograms() -> [pid_t: String]? {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(estimate) * 2 + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        // A full buffer can mean that processes are missing.
        guard count > 0, count < pids.count else { return nil }
        var programs: [pid_t: String] = [:]
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(count)) where pid > 0 {
            if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
                programs[pid] = String(cString: buffer)
            } else if errno != ESRCH {   // ESRCH: it ended in the meantime
                programs[pid] = ""
            }
        }
        return programs
    }
}
