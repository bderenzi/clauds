import Foundation

/// Copies of all session folders, made before Clauds changes them from shared to separate or back.
/// If the change fails, the copies take the place of the folders, so that everything is exactly as before.
/// Only for the time in which no Claude runs and nothing else uses the folders.
///
/// Each copy is on the same disk as its original (on APFS it needs almost no space), so going back is only a
/// rename: that also works when the disk is full.
struct SessionBackup {
    private let sharedDir: URL
    /// The copies of the items of the shared folder. Not inside it: SessionLinker would use them as sessions.
    private let sharedCopies: URL
    private var dataItems: [(original: URL, copy: URL)] = []
    private var sharedItems: [(original: URL, copy: URL)] = []

    private var conflicts: URL { sharedDir.appendingPathComponent("_conflicts", isDirectory: true) }

    /// After an error nothing was changed.
    init(dataDirs: [URL], sharedDir: URL) throws {
        self.sharedDir = sharedDir
        sharedCopies = Self.copyPlace(of: sharedDir)
        try Self.checkCanChange(sharedDir)
        try keepAway(sharedCopies)
        do {
            var seen = Set<String>()
            for dir in dataDirs {
                let sessions = dir.appendingPathComponent("claude-code-sessions", isDirectory: true).resolvingSymlinksInPath()
                guard Self.exists(sessions), seen.insert(sessions.path).inserted else { continue }
                let place = Self.copyPlace(of: sessions)
                try keepAway(place)
                dataItems.append((sessions, place))
                try FileManager.default.copyItem(at: sessions, to: place)
            }
            for item in try Self.children(of: sharedDir) {
                try FileManager.default.createDirectory(at: sharedCopies, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let place = sharedCopies.appendingPathComponent(item.lastPathComponent)
                sharedItems.append((item, place))
                try FileManager.default.copyItem(at: item, to: place)
            }
        } catch {
            discard()
            throw error
        }
    }

    /// The change worked: only the copies are deleted.
    func discard() {
        for copy in dataItems.map(\.copy) + [sharedCopies] where Self.exists(copy) {
            guard (try? FileManager.default.removeItem(at: copy)) == nil else { continue }
            // The copy of a locked item is locked too.
            Self.unlock(copy)
            try? FileManager.default.removeItem(at: copy)
        }
    }

    /// Puts every folder back, or none: false. The folders of the failed change go to `_conflicts`, not away.
    /// `sharedFirst`: the change took sessions out of the shared folder. The place that had them comes back
    /// first, so that each session can be found also when Clauds ends in the middle.
    func restore(sharedFirst: Bool, exchange: (URL, URL) throws -> Void = SessionBackup.exchange) -> Bool {
        let items = sharedFirst ? sharedItems + dataItems : dataItems + sharedItems
        var done: [(original: URL, copy: URL)] = []
        for item in items {
            do {
                try exchange(item.copy, item.original)
                done.append(item)
            } catch {
                for item in done.reversed() { try? exchange(item.copy, item.original) }
                return false
            }
        }
        // Now each copy is a folder of the failed change.
        for item in items { try? keepAway(item.copy) }
        let known = Set(items.map(\.original.path))
        for item in (try? Self.children(of: sharedDir)) ?? [] where !known.contains(item.path) { try? keepAway(item) }
        rmdir(sharedCopies.path)   // only if it is empty
        return true
    }

    /// Makes the login and workspace folders that the failed change removed. SessionLinker puts sessions only in
    /// folders that exist, so this comes before `restore`: Clauds can end before a folder is back.
    func makeFolders() {
        let fm = FileManager.default
        func make(_ dir: URL) {
            guard !Self.exists(dir) else { return }
            try? fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        for (original, copy) in dataItems {
            for login in Self.names(copy) {
                let old = copy.appendingPathComponent(login), new = original.appendingPathComponent(login)
                let wasFolder = Self.isFolder(old)
                if wasFolder || (try? fm.destinationOfSymbolicLink(atPath: old.path)) != nil { make(new) }
                guard wasFolder, Self.isFolder(new) else { continue }
                for space in Self.names(old) where Self.isFolder(old.appendingPathComponent(space)) {
                    make(new.appendingPathComponent(space))
                }
            }
        }
    }

    /// When `restore` was not possible and the sessions were separate: each folder gets its own files again, one by
    /// one. Only the copies know which folder had which session: the owner record can be too old for that, and
    /// two accounts can have the same Claude login.
    func returnFiles() {
        let fm = FileManager.default
        let pool = sharedDir.appendingPathComponent("orgs", isDirectory: true)
        let oldPool = sharedCopies.appendingPathComponent("orgs", isDirectory: true)
        /// Puts back what is missing in `new`.
        func fill(_ new: URL, from old: URL, pool: URL, oldPool: URL) {
            for name in Self.names(old) {
                let copy = old.appendingPathComponent(name), place = new.appendingPathComponent(name)
                guard !Self.exists(place) else { continue }
                let shared = pool.appendingPathComponent(name)
                // What the change put in the shared folder moves out again: one live file for each session, and
                // SessionLinker gives nothing of it to the other accounts.
                if !Self.exists(oldPool.appendingPathComponent(name)),
                   fm.contentsEqual(atPath: shared.path, andPath: copy.path),
                   (try? fm.moveItem(at: shared, to: place)) != nil { continue }
                try? fm.copyItem(at: copy, to: place)
            }
        }
        let logins = dataItems.flatMap { item in
            Self.names(item.copy).map { (old: item.copy.appendingPathComponent($0), new: item.original.appendingPathComponent($0)) }
        }.filter { Self.isFolder($0.old) }
        for (_, new) in logins {
            // The failed change made this link.
            if let target = try? fm.destinationOfSymbolicLink(atPath: new.path),
               URL(fileURLWithPath: target).standardizedFileURL.path == pool.standardizedFileURL.path {
                try? fm.removeItem(at: new)
            }
        }
        makeFolders()
        for (old, new) in logins where Self.isFolder(new) {
            for space in Self.names(old) where Self.isFolder(old.appendingPathComponent(space)) {
                let place = new.appendingPathComponent(space)
                guard Self.isFolder(place) else { continue }
                fill(place, from: old.appendingPathComponent(space), pool: pool.appendingPathComponent(space),
                     oldPool: oldPool.appendingPathComponent(space))
            }
            fill(new, from: old, pool: pool, oldPool: oldPool)
        }
        // Where the file of an account replaced an older shared one, the older one comes back: SessionLinker gives
        // the shared one to each account that has none.
        func settle(_ now: URL, from old: URL) {
            guard SessionLinker.sessionID(of: old) == nil, !fm.contentsEqual(atPath: now.path, andPath: old.path) else { return }
            try? keepAway(now)
            try? fm.copyItem(at: old, to: now)
        }
        for name in Self.names(oldPool) {
            let old = oldPool.appendingPathComponent(name), now = pool.appendingPathComponent(name)
            guard Self.isFolder(old) else { settle(now, from: old); continue }
            for item in Self.names(old) { settle(now.appendingPathComponent(item), from: old.appendingPathComponent(item)) }
        }
    }

    /// Each takes the place of the other, in one step. One of them can be missing.
    static func exchange(_ copy: URL, _ original: URL) throws {
        if !exists(original) { return try FileManager.default.moveItem(at: copy, to: original) }
        if !exists(copy) { return try FileManager.default.moveItem(at: original, to: copy) }
        guard renamex_np(copy.path, original.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    // MARK: Helpers

    static func copyPlace(of folder: URL) -> URL {
        folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + ".before-change", isDirectory: true)
    }

    /// Moves an item, if there is one, to `_conflicts`. A copy that is there before a change is from a Clauds
    /// that ended in the middle of one.
    private func keepAway(_ item: URL) throws {
        let fm = FileManager.default
        guard let facts = try? fm.attributesOfItem(atPath: item.path) else { return }
        // Only a folder that is not locked and that can be changed can go to a different folder.
        if facts[.type] as? FileAttributeType == .typeDirectory {
            try? fm.setAttributes([.immutable: false], ofItemAtPath: item.path)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: item.path)
        }
        let folder = conflicts.appendingPathComponent("failed change/\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.moveItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent))
    }

    /// In a locked shared folder SessionLinker cannot save the owners, and gives no error for that. Then a session
    /// could go to the wrong account later.
    private static func checkCanChange(_ sharedDir: URL) throws {
        let fm = FileManager.default
        guard exists(sharedDir) else { return }
        func refusal(_ item: URL) -> Error {
            SwitchError.message("Clauds cannot change \(item.path). Nothing was changed. If it is locked in the Finder, unlock it and try again.")
        }
        let test = sharedDir.appendingPathComponent("_conflicts-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: test, withIntermediateDirectories: false)
            try fm.removeItem(at: test)
        } catch { throw refusal(sharedDir) }
        let owners = SessionLinker.ownersFile(sharedDir)
        if (try? fm.attributesOfItem(atPath: owners.path))?[.immutable] as? Bool == true { throw refusal(owners) }
    }

    /// The items of the shared folder that a change can touch.
    private static func children(of sharedDir: URL) throws -> [URL] {
        guard exists(sharedDir) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: sharedDir.path)
            .filter { $0 != "_conflicts" && $0 != ".DS_Store" }.sorted().map { sharedDir.appendingPathComponent($0) }
    }

    private static func names(_ dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0 != ".DS_Store" }.sorted()
    }

    /// False for a link to a folder.
    private static func isFolder(_ item: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: item.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    /// Makes it possible to delete a copy. Never follows a link: it can lead to the real sessions.
    static func unlock(_ copy: URL) {
        lchflags(copy.path, 0)
        guard isFolder(copy) else { return }
        chmod(copy.path, 0o700)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: copy.path)) ?? [] {
            unlock(copy.appendingPathComponent(name))
        }
    }

    /// Also true for a link to nothing.
    private static func exists(_ item: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: item.path)) != nil
    }
}
