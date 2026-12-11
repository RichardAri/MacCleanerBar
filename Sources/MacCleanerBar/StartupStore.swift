import Foundation

/// Records each action so the user can see what changed and undo it.
final class StartupStore {
    struct Change: Codable {
        let date: Date
        let label: String
        let name: String
        let domain: String
        let action: String
        let plistPath: String?
    }

    static let shared = StartupStore()

    private(set) var changes: [Change] = []
    private let fileURL: URL

    private init() {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacCleanerBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        fileURL = support.appendingPathComponent("cambios-inicio.json")
        load()
    }

    func add(label: String, name: String, domain: String, action: String, plistPath: String?) {
        changes.append(Change(
            date: Date(), label: label, name: name, domain: domain, action: action, plistPath: plistPath
        ))
        if changes.count > 200 {
            changes.removeFirst(changes.count - 200)
        }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        // Dates are written as ISO 8601 strings. Without this strategy the
        // file could be saved but never read back.
        decoder.dateDecodingStrategy = .iso8601
        guard let stored = try? decoder.decode([Change].self, from: data) else { return }
        changes = stored
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(changes) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
