import Foundation

/// One move to the Trash: where the item was and where it is now.
struct TrashEntry: Codable, Equatable {
    let original: String
    let trashed: String
    let folder: Bool
    let date: Date
    var batch: Int
}

/// Remembers where the cleanup put its files, so the panel can put them back.
///
/// The list is kept on disk: the panel closes often, and restoring after a
/// restart is better than not restoring at all.
final class TrashJournal {
    static let shared = TrashJournal()

    private struct Store: Codable {
        var batch: Int
        var entries: [TrashEntry]
    }

    /// Entries of the most recent cleanup, oldest first.
    private(set) var lastBatch: [TrashEntry] = []
    private var entries: [TrashEntry] = []
    private var batch = 0
    private let storeURL: URL?
    private let lock = NSLock()

    /// - Parameter storeURL: the JSON file. `nil` keeps the journal in memory,
    ///   which the tests use.
    init(storeURL: URL? = TrashJournal.defaultStoreURL) {
        self.storeURL = storeURL
        load()
    }

    static var defaultStoreURL: URL? {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("MacCleanerBar", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("trash.json")
    }

    /// Starts a new batch. Only call it when files really go to the Trash, so
    /// an older batch stays available.
    func beginBatch() {
        lock.lock()
        batch += 1
        lastBatch = []
        save()
        lock.unlock()
    }

    /// Notes one file that moved to the Trash.
    func record(original: String, trashed: String, folder: Bool) {
        guard !trashed.isEmpty, !original.isEmpty else { return }
        lock.lock()
        let entry = TrashEntry(original: original, trashed: trashed,
                               folder: folder, date: Date(), batch: batch)
        entries.append(entry)
        lastBatch.append(entry)
        if entries.count > 500 {
            entries.removeFirst(entries.count - 500)
        }
        save()
        lock.unlock()
    }

    /// Puts back the files of the last cleanup.
    @discardableResult
    func restoreLast() -> (restored: Int, failed: [String]) {
        restore(lastBatch)
    }

    /// Puts back the given files. A file whose old path is taken stays in the
    /// Trash: it is never overwritten.
    @discardableResult
    func restore(_ items: [TrashEntry]) -> (restored: Int, failed: [String]) {
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        var restored = 0
        var failed: [String] = []
        var done = Set<String>()

        for entry in items {
            guard fm.fileExists(atPath: entry.trashed) else {
                failed.append(entry.original)
                continue
            }
            guard !fm.fileExists(atPath: entry.original) else {
                failed.append(entry.original)
                continue
            }
            let target = URL(fileURLWithPath: entry.original)
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(),
                                       withIntermediateDirectories: true)
                try fm.moveItem(at: URL(fileURLWithPath: entry.trashed), to: target)
                restored += 1
                done.insert(entry.trashed)
            } catch {
                failed.append(entry.original)
            }
        }

        if !done.isEmpty {
            entries.removeAll { done.contains($0.trashed) }
            lastBatch.removeAll { done.contains($0.trashed) }
            save()
        }
        return (restored, failed)
    }

    // MARK: - Disk

    private func load() {
        guard let storeURL,
              let data = try? Data(contentsOf: storeURL),
              let store = try? JSONDecoder().decode(Store.self, from: data)
        else { return }
        entries = store.entries
        batch = store.batch
        lastBatch = entries.filter { $0.batch == batch }
    }

    private func save() {
        guard let storeURL,
              let data = try? JSONEncoder().encode(Store(batch: batch, entries: entries))
        else { return }
        try? data.write(to: storeURL, options: .atomic)
    }
}
