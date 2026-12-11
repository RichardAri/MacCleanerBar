import Darwin
import Foundation

/// One group of folders, or one maintenance task, that frees disk space.
struct SpaceItem {
    enum Action: Equatable {
        /// Deletes every child of the folders and keeps the folders.
        case emptyFolders([String])
        /// Removes unused Podman images and volumes, then compacts the VM.
        case podmanPrune
        /// Moves the chosen files to the Trash.
        case trashFiles([String])
    }

    let id: String
    let title: String
    var detail: String
    /// False for items the user must choose on purpose, like the Trash.
    let defaultSelected: Bool
    let action: Action
    var size: UInt64 = 0

    var line: String {
        let size = self.size > 0 ? " · " + StartupItem.formatBytes(self.size) : ""
        return "\(title)\(size)"
    }
}

/// Reads sizes and builds the list of space items. Reading is safe.
enum SpacePlanner {
    // MARK: - The list

    /// The folders are user folders inside the home directory. The Podman
    /// item runs commands instead of deleting folders.
    static func items(home: String) -> [SpaceItem] {
        [
            SpaceItem(
                id: "dev-caches",
                title: t("Cachés de desarrollo"),
                detail: t("Descargas de Homebrew, pnpm, npm, bun y herramientas. Se vuelven a bajar solas."),
                defaultSelected: true,
                action: .emptyFolders([
                    "\(home)/Library/Caches/Homebrew/downloads",
                    "\(home)/Library/Caches/pnpm",
                    "\(home)/Library/Caches/npm",
                    "\(home)/.npm/_cacache",
                    "\(home)/.bun/install/cache",
                    "\(home)/.cache"
                ])
            ),
            SpaceItem(
                id: "updates",
                title: t("Actualizaciones descargadas"),
                detail: t("Instaladores viejos de apps ya actualizadas."),
                defaultSelected: true,
                action: .emptyFolders([
                    "\(home)/Library/Caches/@opencodedesktop-updater",
                    "\(home)/Library/Application Support/Google/GoogleUpdater/crx_cache",
                    "\(home)/Library/Caches/com.google.antigravity",
                    "\(home)/Library/Caches/com.brave.Browser/org.sparkle-project.Sparkle/PersistentDownloads"
                ])
            ),
            SpaceItem(
                id: "chrome-model",
                title: t("Modelo de IA de Chrome"),
                detail: t("Chrome lo vuelve a descargar si lo necesita."),
                defaultSelected: true,
                action: .emptyFolders([
                    "\(home)/Library/Application Support/Google/Chrome/OptGuideOnDeviceModel"
                ])
            ),
            SpaceItem(
                id: "xcode-data",
                title: t("Datos de compilación de Xcode"),
                detail: t("Se generan otra vez al compilar."),
                defaultSelected: true,
                action: .emptyFolders([
                    "\(home)/Library/Developer/Xcode/DerivedData",
                    "\(home)/Library/Developer/CoreSimulator/Caches",
                    "\(home)/Library/Caches/com.apple.dt.Xcode"
                ])
            ),
            SpaceItem(
                id: "podman",
                title: t("Contenedores sin usar (Podman)"),
                detail: t("Se borran las imágenes y los volúmenes que ningún contenedor usa. Los que usas se quedan."),
                defaultSelected: true,
                action: .podmanPrune
            ),
            SpaceItem(
                id: "trash",
                title: t("Papelera"),
                detail: t("Se borra para siempre lo que ya está en la Papelera."),
                defaultSelected: false,
                action: .emptyFolders(["\(home)/.Trash"])
            )
        ]
    }

    /// Fills the size of every item. Runs `du` and `podman`, so call it off
    /// the main thread.
    static func measured(_ items: [SpaceItem], home: String) -> [SpaceItem] {
        items.map { measure($0, home: home) }
    }

    /// Fills the size of one item. Each item can be measured on its own, so
    /// the list appears at once and the sizes arrive one by one.
    static func measure(_ item: SpaceItem, home: String) -> SpaceItem {
        var copy = item
        switch item.action {
        case .emptyFolders(let folders):
            copy.size = folders.reduce(UInt64(0)) { $0 + folderSize($1) }
                    case .podmanPrune:
                let machine = folderSize("\(home)/.local/share/containers")
                copy.size = PodmanProbe.reclaimable()
                if machine > 0 {
                    copy.detail = String(
                        format: t("Máquina virtual de %@. Solo se borran imágenes y volúmenes sin usar."),
                        StartupItem.formatBytes(machine)
                    )
                } else {
                    copy.detail = t("Podman no está instalado.")
                }
            case .trashFiles(let paths):
                copy.size = paths.reduce(UInt64(0)) { $0 + fileSize($1) }
            }
        return copy
    }

    // MARK: - Disk

    static func diskSpace() -> (free: UInt64, total: UInt64) {
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
              let total = (attributes[.systemSize] as? NSNumber)?.uint64Value,
              let free = (attributes[.systemFreeSize] as? NSNumber)?.uint64Value
        else { return (0, 0) }
        return (free, total)
    }

    /// Size of one file in bytes. Zero when it does not exist.
    static func fileSize(_ path: String) -> UInt64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value
        else { return 0 }
        return size
    }

    /// Size of one folder in bytes. Zero when it does not exist.
    static func folderSize(_ path: String) -> UInt64 {
        guard FileManager.default.fileExists(atPath: path) else { return 0 }
        let result = Shell.run("/usr/bin/du", ["-sk", path], timeout: 20)
        guard result.ok,
              let kilobytes = result.output.split(separator: "\t").first
                  .flatMap({ UInt64($0.trimmingCharacters(in: .whitespaces)) })
        else { return 0 }
        return kilobytes * 1024
    }

    /// Reads a size printed by a tool, such as "7.805GB" or "941MB".
    static func parseSize(_ text: String) -> UInt64 {
        let value = text.trimmingCharacters(in: .whitespaces).uppercased()
        let units: [(String, Double)] = [
            ("TB", 1_000_000_000_000), ("GB", 1_000_000_000),
            ("MB", 1_000_000), ("KB", 1_000), ("B", 1)
        ]
        for (suffix, factor) in units where value.hasSuffix(suffix) {
            let number = value.dropLast(suffix.count)
            guard let amount = Double(number) else { return 0 }
            return UInt64(amount * factor)
        }
        return UInt64(value) ?? 0
    }

    // MARK: - Protection

    /// True only for a folder inside the home directory. The home folder
    /// itself and every system folder are refused.
    static func isSafeToEmpty(_ path: String, home: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let standard = (path as NSString).standardizingPath
        let resolved = (standard as NSString).resolvingSymlinksInPath
        guard resolved.hasPrefix("/"), resolved != "/" else { return false }
        let root = (home as NSString).standardizingPath
        guard resolved != root, resolved.hasPrefix(root + "/") else { return false }
        // At least <home>/<folder>.
        return resolved.split(separator: "/").count > root.split(separator: "/").count
    }
}

/// Reads the state of Podman and removes what no container uses.
enum PodmanProbe {
    static let candidates = [
        "/opt/homebrew/bin/podman",
        "/usr/local/bin/podman",
        "/opt/podman/bin/podman"
    ]

    static func executable() -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Text of `podman system df`. Empty when Podman is missing.
    static func table() -> String {
        guard let podman = executable() else { return "" }
        let result = Shell.run(podman, ["system", "df"], timeout: 20)
        return result.ok ? result.output : ""
    }

    /// Bytes that Podman reports as reclaimable, for images and volumes.
    /// Each data line ends with the reclaimable size, just before a share
    /// in brackets, such as "1.938GB (28%)".
    static func reclaimable(from table: String) -> UInt64 {
        var total: UInt64 = 0
        for line in table.split(separator: "\n") {
            let fields = line.split(separator: " ").map(String.init)
            let types: Set<String> = ["Images", "Containers", "Local", "Volumes"]
            guard let first = fields.first, types.contains(first) else { continue }
            let sizes = fields.filter { field in
                let upper = field.uppercased()
                let units = ["TB", "GB", "MB", "KB", "B"]
                guard let unit = units.first(where: { upper.hasSuffix($0) }) else { return false }
                let number = upper.dropLast(unit.count)
                return !number.isEmpty && Double(number) != nil
            }
            guard let last = sizes.last else { continue }
            total += SpacePlanner.parseSize(last)
        }
        return total
    }

    /// Convenience for the current size.
    static func reclaimable() -> UInt64 {
        reclaimable(from: table())
    }

    /// True when the output says the Podman machine is not running.
    static func isStopped(_ output: String) -> Bool {
        output.contains("Cannot connect to Podman") || output.contains("connection refused")
    }

    /// Removes unused volumes and images, then gives the freed blocks back
    /// to macOS. Returns the tool output only when it reports an error.
    static func prune() -> [String] {
        guard let podman = executable() else { return [] }
        var errors: [String] = []
        for arguments in [["volume", "prune", "--force"],
                          ["image", "prune", "--all", "--force"]] {
            let result = Shell.run(podman, arguments, timeout: 180)
            if !result.ok {
                // A stopped machine has nothing to prune: not a failure.
                if Self.isStopped(result.output) { return [] }
                errors.append(Self.firstLine(result.output))
            }
        }
        let trim = Shell.run(podman, ["machine", "ssh", "--", "sudo", "fstrim", "-av"], timeout: 180)
        if !trim.ok && !Self.isStopped(trim.output) {
            errors.append(Self.firstLine(trim.output))
        }
        return errors
    }

    private static func firstLine(_ text: String) -> String {
        text.split(separator: "\n").first.map(String.init) ?? ""
    }
}

/// Deletes the contents of the chosen items. Only runs when the user asks.
final class SpaceCleaner {
    static let shared = SpaceCleaner()

    struct Result {
        var freed: UInt64 = 0
        /// Files moved to the Trash. They free space only when the Trash is
        /// emptied, so they are reported apart from the freed bytes.
        var trashed: Int = 0
        var failures: [String] = []

        var message: String {
            var parts: [String] = []
            if freed > 0 {
                parts.append(String(format: t("Se liberaron %@."), StartupItem.formatBytes(freed)))
            }
            if trashed == 1 {
                parts.append(t("Se movió 1 archivo a la Papelera."))
            } else if trashed > 1 {
                parts.append(String(format: t("Se movieron %d archivos a la Papelera."), trashed))
            }
            if parts.isEmpty {
                parts.append(t("No se liberó espacio."))
            }
            if !failures.isEmpty {
                parts.append(String(format: t("Fallaron %d elementos."), failures.count))
            }
            return parts.joined(separator: " ")
        }
    }

    /// Empties every folder of every item, then reads the disk again so the
    /// report shows the real gain. Call it off the main thread.
    func clean(_ items: [SpaceItem], home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> Result {
        let before = SpacePlanner.diskSpace().free
        var result = Result()
        var batchStarted = false

        for item in items {
            switch item.action {
            case .emptyFolders(let folders):
                for folder in folders {
                    result.failures.append(contentsOf: empty(folder, home: home))
                }
            case .podmanPrune:
                result.failures.append(contentsOf: PodmanProbe.prune())
            case .trashFiles(let paths):
                for path in paths {
                    guard SpacePlanner.isSafeToEmpty(path, home: home) else {
                        result.failures.append(path)
                        continue
                    }
                    var resulting: NSURL?
                    let url = URL(fileURLWithPath: path)
                    let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                    do {
                        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
                        result.trashed += 1
                        // Remember the new place, so the panel can put it back.
                        if !batchStarted {
                            TrashJournal.shared.beginBatch()
                            batchStarted = true
                        }
                        TrashJournal.shared.record(original: path,
                                                   trashed: resulting?.path ?? "",
                                                   folder: isFolder)
                    } catch {
                        result.failures.append(path)
                    }
                }
            }
        }

        let after = SpacePlanner.diskSpace().free
        result.freed = after > before ? after - before : 0
        return result
    }

    /// Deletes the children of one folder and keeps the folder itself.
    private func empty(_ folder: String, home: String) -> [String] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder) else { return [] }
        guard SpacePlanner.isSafeToEmpty(folder, home: home) else { return [folder] }

        var failures: [String] = []
        let children = (try? fm.contentsOfDirectory(atPath: folder)) ?? []
        for child in children {
            let path = folder + "/" + child
            do {
                try fm.removeItem(atPath: path)
            } catch {
                failures.append(path)
            }
        }
        return failures
    }
}

/// One file of the user that takes a lot of space.
struct LargeFile {
    let url: URL
    let size: UInt64
}

/// Finds the user's own big files. The Library folder is left out: the groups
/// above already cover caches, models and containers.
///
/// Spotlight answers in a fraction of a second, when walking the whole home
/// folder takes seconds. The walk is the backup for a Mac where Spotlight is
/// off or has nothing.
enum LargeFileScanner {
    static let defaultMinimum: UInt64 = 100_000_000

    static func scan(home: String, minimum: UInt64 = defaultMinimum, limit: Int = 40) -> [LargeFile] {
        // An empty answer from Spotlight is still an answer: no big files.
        if let quick = SpotlightFiles.scan(home: home, minimum: minimum, limit: limit) {
            return quick
        }
        return walk(home: home, minimum: minimum, limit: limit)
    }

    /// Reads every folder of the home one by one. Slower, but always works.
    static func walk(home: String, minimum: UInt64 = defaultMinimum, limit: Int = 40) -> [LargeFile] {
        // The enumerator returns resolved paths, so the root is resolved too:
        // otherwise a symlinked home, such as /var, never matches and Library
        // stops being skipped.
        let root = realPath(home)
        let library = root + "/Library"
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root),
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var found: [LargeFile] = []
        for case let url as URL in enumerator {
            let path = url.path
            if path == library || path.hasPrefix(library + "/") {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  let size = values.fileSize.map(UInt64.init),
                  size >= minimum
            else { continue }
            found.append(LargeFile(url: url, size: size))
        }
        return found.sorted { $0.size > $1.size }.prefix(limit).map { $0 }
    }

    /// The real path of a folder, with every link resolved. The enumerator
    /// prints real paths, so the folder must be compared the same way.
    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else {
            return (path as NSString).standardizingPath
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// One folder of the user's home that takes a lot of space.
struct HeavyFolder {
    let url: URL
    let size: UInt64
    /// True for a folder. A file cannot be opened to look inside.
    var isFolder: Bool = false
}

/// Finds the heavy folders directly inside the home folder. Library and
/// Applications are left out: the groups above cover the first one, and the
/// second one belongs to the Uninstall tab.
enum HeavyFolderScanner {
    static let defaultMinimum: UInt64 = 100_000_000
    static let excluded: Set<String> = ["Library", "Applications"]

    static func scan(home: String, minimum: UInt64 = defaultMinimum, limit: Int = 10) -> [HeavyFolder] {
        let fm = FileManager.default
        let root = (home as NSString).standardizingPath
        guard let names = try? fm.contentsOfDirectory(atPath: root) else { return [] }

        var found: [HeavyFolder] = []
        for name in names {
            if name.hasPrefix(".") || excluded.contains(name) { continue }
            let path = root + "/" + name
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            let url = URL(fileURLWithPath: path)
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { continue }
            let size = SpacePlanner.folderSize(path)
            guard size >= minimum else { continue }
            found.append(HeavyFolder(url: url, size: size, isFolder: true))
        }
        return found.sorted { $0.size > $1.size }.prefix(limit).map { $0 }
    }

    /// The heaviest items directly inside one folder. Files count too, so the
    /// user can pick one big file without leaving the folder.
    static func children(of folder: URL, minimum: UInt64 = 1_000_000,
                         limit: Int = 30) -> [HeavyFolder] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return [] }

        var found: [HeavyFolder] = []
        for name in names {
            if name.hasPrefix(".") { continue }
            let url = folder.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            // A link is not followed: its target is counted where it lives.
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { continue }
            let size = isDirectory.boolValue ? SpacePlanner.folderSize(url.path) : SpacePlanner.fileSize(url.path)
            guard size >= minimum else { continue }
            found.append(HeavyFolder(url: url, size: size, isFolder: isDirectory.boolValue))
        }
        return found.sorted { $0.size > $1.size }.prefix(limit).map { $0 }
    }
}

/// Results of the two home scans. Walking the whole home folder on every
/// tab change is slow, so the answer is kept for a while and only the
/// refresh button throws it away.
enum SpaceScanCache {
    static let lifetime: TimeInterval = 600
    private static var files: (values: [LargeFile], date: Date)?
    private static var folders: (values: [HeavyFolder], date: Date)?

    static func largeFiles() -> [LargeFile]? {
        guard let entry = files, Date().timeIntervalSince(entry.date) < lifetime else { return nil }
        return entry.values
    }

    static func heavyFolders() -> [HeavyFolder]? {
        guard let entry = folders, Date().timeIntervalSince(entry.date) < lifetime else { return nil }
        return entry.values
    }

    static func store(largeFiles values: [LargeFile]) {
        files = (values, Date())
    }

    static func store(heavyFolders values: [HeavyFolder]) {
        folders = (values, Date())
    }

    static func clear() {
        files = nil
        folders = nil
    }
}

/// Asks Spotlight for the user's big files instead of walking every folder.
/// Spotlight has already read the disk, so the answer is almost immediate.
enum SpotlightFiles {
    /// Suffixes of folders whose contents belong to one item.
    static let packages = [
        ".app", ".framework", ".bundle", ".plugin", ".kext", ".xcodeproj",
        ".xcworkspace", ".photoslibrary", ".logicx", ".rtfd", ".pkg"
    ]

    /// Nil when Spotlight cannot answer, so the caller walks the folders.
    static func scan(home: String, minimum: UInt64 = LargeFileScanner.defaultMinimum,
                     limit: Int = 40) -> [LargeFile]? {
        let result = Shell.run("/usr/bin/mdfind",
                               ["-onlyin", home, "kMDItemFSSize >= \(minimum)"],
                               timeout: 20)
        guard result.ok,
              !result.output.lowercased().contains("indexing disabled")
        else { return nil }

        var found: [LargeFile] = []
        for line in result.output.split(separator: "\n") {
            guard let file = accept(path: String(line), home: home, minimum: minimum) else { continue }
            found.append(file)
        }
        return found.sorted { $0.size > $1.size }.prefix(limit).map { $0 }
    }

    /// True for a file the app shows: a real file inside the home, not hidden,
    /// not in Library, not inside a package, and big enough.
    static func accept(path: String, home: String, minimum: UInt64) -> LargeFile? {
        let root = (home as NSString).standardizingPath
        let standard = (path as NSString).standardizingPath
        guard standard != root, standard.hasPrefix(root + "/") else { return nil }

        let library = root + "/Library"
        guard standard != library, !standard.hasPrefix(library + "/") else { return nil }

        let parts = standard.dropFirst(root.count + 1).split(separator: "/")
        guard parts.count > 0 else { return nil }
        guard !parts.contains(where: { $0.hasPrefix(".") }) else { return nil }
        let insidePackage = parts.dropLast().contains { name in
            let lower = name.lowercased()
            return packages.contains { lower.hasSuffix($0) }
        }
        guard !insidePackage else { return nil }

        var info = stat()
        guard lstat(standard, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        let size = UInt64(info.st_size)
        guard size >= minimum else { return nil }
        return LargeFile(url: URL(fileURLWithPath: standard), size: size)
    }
}
