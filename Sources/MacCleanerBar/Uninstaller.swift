import AppKit
import Darwin
import Foundation

/// An app installed in /Applications or ~/Applications.
struct InstalledApp {
    let name: String
    let bundleID: String?
    let bundlePath: String
    let version: String?
    /// Everything the app occupies, once it has been measured.
    var size: UInt64? = nil

    var bundleIDLowercased: String? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return bundleID.lowercased()
    }

    /// Name without spaces or dots, used for exact folder names.
    var nameCompact: String {
        name.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ".", with: "")
    }

    /// Vendor part of the bundle identifier, for example "com.docker".
    var vendorPrefix: String? {
        guard let id = bundleIDLowercased else { return nil }
        let parts = id.split(separator: ".")
        guard parts.count >= 3 else { return nil }
        return parts.prefix(2).joined(separator: ".")
    }

    var isApple: Bool {
        bundleIDLowercased?.hasPrefix("com.apple.") ?? false
    }

    /// Words that identify the whole vendor family, for example
    /// "fortinet" and "forticlient" for FortiClient.
    var familyTokens: [String] {
        Self.familyIdentities(name: name, bundleID: bundleIDLowercased)
    }

    /// Words shared by the app, its folders and its receipts. Only whole
    /// words count: a substring inside another word never matches.
    static func familyIdentities(name: String, bundleID: String?) -> [String] {
        let blocked: Set<String> = [
            "com", "org", "net", "app", "client", "agent", "helper", "service",
            "update", "updater", "desktop", "macos", "apple", "uninstaller",
            "launcher", "framework", "daemon", "tools", "utility", "support",
            "preferences", "system", "shared", "library", "local"
        ]
        var tokens = Set<String>()
        if let id = bundleID {
            for part in id.split(separator: ".") {
                let word = String(part)
                if word.count >= 5, !blocked.contains(word) { tokens.insert(word) }
            }
        }
        let nameWords = words(in: name)
        for word in nameWords where word.count >= 5 && !blocked.contains(word) {
            tokens.insert(word)
        }
        // "FortiClient" as one word, without the space or the capitals.
        let compact = nameWords.joined()
        if compact.count >= 5, !blocked.contains(compact) { tokens.insert(compact) }

        // Some vendors use a short stem in the app name and another word in
        // their folders and receipts: FortiClient lives in "Fortinet".
        for (stem, aliases) in vendorStems where tokens.contains(stem) {
            tokens.formUnion(aliases)
        }
        // A stem that another word already contains adds nothing and would
        // only widen the match, so it is dropped. "forti" leaves.
        return tokens.filter { token in
            !tokens.contains { other in other != token && other.hasPrefix(token) }
        }.sorted()
    }

    /// Short names that point at a vendor whose folders and receipts use a
    /// different word. This is a short explicit list on purpose: guessing a
    /// stem would also match unrelated apps such as "Fortissimo".
    static let vendorStems: [String: [String]] = [
        "forti": ["fortinet"]
    ]

    /// Every word of a name, a folder name or a bundle identifier. Words
    /// split at dots, spaces, hyphens and capitals, and come out lowercased.
    static func words(in text: String) -> [String] {
        var result: [String] = []
        let separators = CharacterSet.alphanumerics.inverted
        for part in text.components(separatedBy: separators) where !part.isEmpty {
            result.append(contentsOf: camelWords(part).filter { !$0.isEmpty })
        }
        return result
    }

    /// Splits "FortiClient" into ["forti", "client"].
    static func camelWords(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        for character in text {
            if character.isUppercase, !current.isEmpty {
                words.append(current)
                current = String(character).lowercased()
            } else {
                current.append(Character(character.lowercased()))
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// True when a file or folder belongs to the same vendor, even if the
    /// bundle identifier differs. Only used when the user turns on the
    /// whole-vendor mode.
    ///
    /// Two shapes are accepted, and both need a real word boundary:
    /// - a bundle identifier, where one component starts with a known word
    ///   (`com.fortinet.credential_store`);
    /// - a plain name, where the name starts with a known word
    ///   (`Fortinet`, `FortiClientUninstaller`, `FortiClient Preferences`).
    /// A word hidden inside another word never matches, so "MyDockerTool"
    /// and "myfortinetbackup" stay out of the Docker and Fortinet families.
    func belongsToFamily(entry: String) -> Bool {
        let identities = familyTokens
        guard !identities.isEmpty else { return false }

        let components = entry.split(separator: ".").map(String.init)
        if components.count >= 2 {
            // Bundle-identifier shape. The vendor must be a whole component
            // or the start of one, so "com.dockerx.tool" stays out.
            return components.contains { component in
                identities.contains { Self.startsWithWord(component, $0) }
            }
        }

        // Plain name. The name must start with a known word, and the word
        // must end at a boundary: the end of the name, a space, a dot or a
        // capital letter. A hyphen or underscore is not a boundary, so
        // "docker-compose" stays out of the Docker family.
        return identities.contains { Self.startsWithWord(entry, $0) }
    }

    /// True when `text` starts with `word`, and the word ends at a real word
    /// boundary in the original text.
    static func startsWithWord(_ text: String, _ word: String) -> Bool {
        let lower = Array(text.lowercased())
        let target = Array(word)
        guard lower.count >= target.count, target.count >= 4 else { return false }
        guard Array(lower[0..<target.count]) == target else { return false }
        guard lower.count > target.count else { return true }
        let nextLower = lower[target.count]
        if nextLower == " " || nextLower == "." || nextLower.isNumber { return true }
        // Lowercasing rarely changes the length; guard before indexing.
        let original = Array(text)
        guard original.count == lower.count else { return false }
        return original[target.count].isUppercase
    }

    /// True only for names that really belong to this app. The old version
    /// used plain substrings, so "Docker" also matched "MyDockerTool".
    func matches(entry: String) -> Bool {
        let lower = entry.lowercased()
        if let id = bundleIDLowercased {
            if lower == id || lower.hasPrefix(id + ".") { return true }
        }
        if nameCompact.count >= 3 {
            if lower == nameCompact { return true }
            // A hyphen is not enough: "docker-compose" is a different tool.
            for separator in [".", "_", " ", "+"] where lower.hasPrefix(nameCompact + separator) {
                return true
            }
        }
        if let vendor = vendorPrefix, lower.hasPrefix(vendor + ".") {
            return true
        }
        return false
    }
}

/// One file or folder that belongs to an app.
struct LeftoverItem {
    enum Removal: Equatable {
        case trash
        case removeFile
        case forgetReceipt(String)
        case systemExtension(team: String, bundle: String)
    }

    let url: URL
    let kind: String
    let needsAdmin: Bool
    /// Some items are listed but not selected, for example system extensions.
    let defaultSelected: Bool
    let removal: Removal
    var size: UInt64
}

/// Finds every file an app leaves on the Mac and removes it.
/// Reading is safe. Removing only happens when the user asks for it.
final class Uninstaller {
    static let shared = Uninstaller()

    struct Root {
        let path: String
        let kind: String
    }

    /// Folders the scan reads. The app uses `.system`; tests pass a folder
    /// of their own so no real file is touched.
    struct Locations {
        var roots: [Root]
        var applications: [String]
        var extensions: String
        var systemExtensions: String
        var receipts: String

        static var system: Locations {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return Locations(
                roots: [
                    Root(path: "\(home)/Library/Application Support", kind: t("Soporte de apps")),
                    Root(path: "\(home)/Library/Caches", kind: t("Caché")),
                    Root(path: "\(home)/Library/Preferences", kind: t("Preferencias")),
                    Root(path: "\(home)/Library/Preferences/ByHost", kind: t("Preferencias")),
                    Root(path: "\(home)/Library/Logs", kind: t("Registros")),
                    Root(path: "\(home)/Library/Saved Application State", kind: t("Estado guardado")),
                    Root(path: "\(home)/Library/Containers", kind: t("Contenedor")),
                    Root(path: "\(home)/Library/Group Containers", kind: t("Contenedor compartido")),
                    Root(path: "\(home)/Library/HTTPStorages", kind: t("Datos web")),
                    Root(path: "\(home)/Library/WebKit", kind: t("Datos web")),
                    Root(path: "\(home)/Library/Cookies", kind: t("Cookies")),
                    Root(path: "\(home)/Library/LaunchAgents", kind: t("Agente de inicio")),
                    Root(path: "/Library/Application Support", kind: t("Soporte de apps")),
                    Root(path: "/Library/Preferences", kind: t("Preferencias")),
                    Root(path: "/Library/Logs", kind: t("Registros")),
                    Root(path: "/Library/LaunchAgents", kind: t("Agente de inicio")),
                    Root(path: "/Library/LaunchDaemons", kind: t("Demonio del sistema")),
                    Root(path: "/Library/PrivilegedHelperTools", kind: t("Ayudante con permisos")),
                    Root(path: "/Library/StartupItems", kind: t("Elemento de arranque")),
                    Root(path: "/Library/Frameworks", kind: t("Biblioteca")),
                    Root(path: "/Library/Internet Plug-Ins", kind: t("Complemento")),
                    Root(path: "/Library/ScriptingAdditions", kind: t("Complemento")),
                    Root(path: "/Library/Receipts", kind: t("Recibo de instalación")),
                    Root(path: "/usr/local/bin", kind: t("Herramienta")),
                    Root(path: "/usr/local/lib", kind: t("Biblioteca")),
                    Root(path: "/usr/local/share", kind: t("Datos")),
                    Root(path: "/opt", kind: t("Datos")),
                    Root(path: "/private/etc", kind: t("Configuración"))
                ],
                applications: ["/Applications", "\(home)/Applications"],
                extensions: "/Library/Extensions",
                systemExtensions: "/Library/SystemExtensions",
                receipts: "/private/var/db/receipts"
            )
        }
    }

    // MARK: - Installed apps

    /// Reads both Applications folders. Safe to call off the main thread.
    func installedApps() -> [InstalledApp] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var found: [InstalledApp] = []

        for directory in ["/Applications", "\(home)/Applications"] {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
            for entry in entries.sorted() where entry.hasSuffix(".app") {
                let path = "\(directory)/\(entry)"
                let bundle = Bundle(path: path)
                let app = InstalledApp(
                    name: entry.replacingOccurrences(of: ".app", with: ""),
                    bundleID: bundle?.bundleIdentifier,
                    bundlePath: path,
                    version: bundle?.infoDictionary?["CFBundleShortVersionString"] as? String
                )
                // Apple apps are never offered for removal.
                guard !app.isApple else { continue }
                found.append(app)
            }
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Leftovers

    func leftovers(for app: InstalledApp, includingFamily: Bool = false,
                   locations: Locations = .system) -> [LeftoverItem] {
        let fm = FileManager.default
        var items: [LeftoverItem] = []
        var seen = Set<String>()

        func belongs(_ entry: String) -> Bool {
            app.matches(entry: entry) || (includingFamily && app.belongsToFamily(entry: entry))
        }

        func requiresAdmin(for path: String) -> Bool {
            let parent = (path as NSString).deletingLastPathComponent
            if !fm.isWritableFile(atPath: parent) { return true }
            // An app of another user, root in /Applications for example, cannot
            // go to the Trash: macOS refuses to move it. Administrator rights
            // delete it instead.
            let owner = (try? fm.attributesOfItem(atPath: path)[.ownerAccountID]) as? NSNumber
            return owner.map { $0.uint32Value != getuid() } ?? false
        }

        func add(_ path: String, kind: String, needsAdmin: Bool? = nil,
                 defaultSelected: Bool = true, removal: LeftoverItem.Removal = .trash) {
            guard seen.insert(path).inserted else { return }
            items.append(LeftoverItem(
                url: URL(fileURLWithPath: path),
                kind: kind,
                needsAdmin: needsAdmin ?? requiresAdmin(for: path),
                defaultSelected: defaultSelected,
                removal: removal,
                size: 0
            ))
        }

        // An app that is already gone must not stay in the list.
        if fm.fileExists(atPath: app.bundlePath) {
            add(app.bundlePath, kind: t("Aplicación"),
                needsAdmin: requiresAdmin(for: app.bundlePath), removal: .trash)
        }

        let roots = locations.roots

        for root in roots {
            let entries = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
            for entry in entries where belongs(entry) {
                let path = "\(root.path)/\(entry)"
                let removal: LeftoverItem.Removal = path.hasSuffix(".plist") ? .removeFile : .trash
                add(path, kind: root.kind, removal: removal)
            }
        }

        // Apps of the same family, for example FortiClientUninstaller.
        if includingFamily {
            for directory in locations.applications {
                let entries = (try? fm.contentsOfDirectory(atPath: directory)) ?? []
                // Other apps of the vendor are listed but not checked: the
                // user must pick each one, so a single click never removes an
                // app that was not chosen explicitly.
                for entry in entries where entry.hasSuffix(".app") && belongs(entry) {
                    add("\(directory)/\(entry)", kind: t("Aplicación"),
                        needsAdmin: false, defaultSelected: false, removal: .trash)
                }
            }
        }

        // Old-style kernel extensions. Listed, but not selected unless the
        // whole vendor family is being removed.
        let extensions = (try? fm.contentsOfDirectory(atPath: locations.extensions)) ?? []
        for entry in extensions where belongs(entry) {
            add("\(locations.extensions)/\(entry)", kind: t("Extensión antigua"),
                needsAdmin: true, defaultSelected: false, removal: .removeFile)
        }

        // System extensions are removed with systemextensionsctl, never rm.
        if let enumerator = fm.enumerator(atPath: locations.systemExtensions) {
            while let relative = enumerator.nextObject() as? String {
                guard relative.hasSuffix(".systemextension") else { continue }
                let path = locations.systemExtensions + "/" + relative
                guard belongs((relative as NSString).lastPathComponent) else { continue }
                let infoPath = path + "/Contents/Info.plist"
                guard let data = fm.contents(atPath: infoPath),
                      let info = (try? PropertyListSerialization.propertyList(
                          from: data, options: [], format: nil)) as? [String: Any],
                      let bundle = info["CFBundleIdentifier"] as? String,
                      let team = (info["TeamIdentifier"] as? String) ?? teamIdentifier(for: bundle)
                else {
                    // No team or bundle: systemextensionsctl cannot remove it.
                    // It is listed so the user sees it, never selected, and
                    // isAllowedDeletion refuses to rm it.
                    add(path, kind: t("Extensión del sistema (sin datos)"), needsAdmin: true,
                        defaultSelected: false, removal: .removeFile)
                    continue
                }
                add(path, kind: t("Extensión del sistema"), needsAdmin: true,
                    defaultSelected: false,
                    removal: .systemExtension(team: team, bundle: bundle))
            }
        }

        // Install receipts are forgotten with pkgutil, not deleted as files.
        // Whole-vendor mode also finds receipts with another bundle ID.
        let receipts = (try? fm.contentsOfDirectory(atPath: locations.receipts)) ?? []
        for entry in receipts where entry.hasSuffix(".plist") {
            let matchesReceipt: Bool
            if includingFamily {
                matchesReceipt = belongs(entry)
            } else if let bundleID = app.bundleID {
                matchesReceipt = entry.hasPrefix(bundleID + ".")
            } else {
                matchesReceipt = false
            }
            guard matchesReceipt else { continue }
            let receipt = String(entry.dropLast(".plist".count))
            add("\(locations.receipts)/\(entry)", kind: t("Recibo de instalación"),
                needsAdmin: true, defaultSelected: true, removal: .forgetReceipt(receipt))
        }

        // Measure every item, so the total is the real one. A root-owned
        // folder that cannot be read simply reports zero.
        let allPaths = items.map { $0.url.path }
        let sizes = sizesFor(paths: allPaths)
        for index in items.indices {
            items[index].size = sizes[items[index].url.path] ?? 0
        }
        return items.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind < rhs.kind }
            return lhs.url.lastPathComponent.localizedCaseInsensitiveCompare(rhs.url.lastPathComponent) == .orderedAscending
        }
    }

    /// Everything the app occupies: its bundle and the files it leaves.
    /// Runs `du`, so call it off the main thread.
    func totalSize(for app: InstalledApp, locations: Locations = .system) -> UInt64 {
        leftovers(for: app, locations: locations).reduce(UInt64(0)) { $0 + $1.size }
    }

    /// Team identifier from the system extension database. Some extension
    /// bundles do not repeat it in their Info.plist.
    private func teamIdentifier(for bundle: String) -> String? {
        guard let data = FileManager.default.contents(atPath: "/Library/SystemExtensions/db.plist"),
              let plist = (try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil)) as? [String: Any],
              let extensions = plist["extensions"] as? [[String: Any]]
        else { return nil }
        for entry in extensions where (entry["identifier"] as? String) == bundle {
            if let team = entry["teamID"] as? String { return team }
        }
        return nil
    }

    private func sizesFor(paths: [String]) -> [String: UInt64] {
        guard !paths.isEmpty else { return [:] }
        let result = Shell.run("/usr/bin/du", ["-sk"] + paths, timeout: 15)
        var sizes: [String: UInt64] = [:]
        for line in result.output.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let kilobytes = UInt64(parts[0].trimmingCharacters(in: .whitespaces))
            else { continue }
            sizes[String(parts[1])] = kilobytes * 1024
        }
        return sizes
    }

    // MARK: - Preview

    /// Short list of the exact paths that will be removed.
    func removalPreview(_ items: [LeftoverItem], limit: Int = 8) -> String {
        let paths = items.map { $0.url.path }
        let shown = paths.prefix(limit)
        var lines = shown.map { "• " + $0 }
        if paths.count > shown.count {
            lines.append(String(format: t("… y %d más."), paths.count - shown.count))
        }
        return lines.joined(separator: "\n")
    }

    /// Command line shown before the password prompt.
    func adminCommandPreview(_ items: [LeftoverItem]) -> String {
        Self.adminCommandLine(adminPlan(for: items))
    }

    /// One shell line for the whole plan. Each step is an executable and a
    /// list of arguments, never an interpolated command string.
    static func adminCommandLine(_ plan: [AdminStep]) -> String {
        plan.map { Shell.shellLine(executable: $0.executable, arguments: $0.arguments) }
            .joined(separator: "; ")
    }

    /// One step of an administrator removal: the program to run and its
    /// arguments. Paths are quoted when the line is built.
    struct AdminStep {
        let item: LeftoverItem
        let executable: String
        let arguments: [String]
    }

    /// One step per removable item. Items without a safe command are left
    /// out, so they are reported as failures instead of as successes.
    func adminPlan(for items: [LeftoverItem]) -> [AdminStep] {
        var plan: [AdminStep] = []
        for item in items where item.needsAdmin {
            switch item.removal {
            case .removeFile:
                guard Self.isAllowedDeletion(path: item.url.path) else { continue }
                if let label = startupLabel(at: item.url) {
                    let domain = item.url.path.hasPrefix("/Library/LaunchDaemons") ? "system" : "gui/\(getuid())"
                    plan.append(AdminStep(item: item, executable: "/bin/launchctl",
                                          arguments: ["bootout", "\(domain)/\(label)"]))
                }
                plan.append(AdminStep(item: item, executable: "/bin/rm",
                                      arguments: ["-rf", item.url.path]))
            case .forgetReceipt(let bundle):
                plan.append(AdminStep(item: item, executable: "/usr/sbin/pkgutil",
                                      arguments: ["--forget", bundle]))
            case .systemExtension(let team, let bundle):
                plan.append(AdminStep(item: item, executable: "/usr/bin/systemextensionsctl",
                                      arguments: ["uninstall", team, bundle]))
            case .trash:
                // A root-owned folder cannot go to the user's Trash.
                // Delete it with administrator rights instead.
                guard Self.isAllowedDeletion(path: item.url.path) else { continue }
                plan.append(AdminStep(item: item, executable: "/bin/rm",
                                      arguments: ["-rf", item.url.path]))
            }
        }
        return plan
    }

    // MARK: - Protection

    /// Never let a removal touch system folders. Receipts and system
    /// extensions use their own tools and never reach this check.
    static func isAllowedDeletion(path: String) -> Bool {
        let standardized = (path as NSString).standardizingPath
        guard standardized.hasPrefix("/") else { return false }
        let resolved = (standardized as NSString).resolvingSymlinksInPath
        guard resolved.hasPrefix("/"), resolved != "/" else { return false }
        guard resolved != FileManager.default.homeDirectoryForCurrentUser.path else { return false }

        let denied = ["/System", "/usr", "/bin", "/sbin", "/etc", "/private/etc",
                      "/var", "/private/var", "/dev", "/Library/Apple",
                      "/Library/SystemExtensions"]
        if denied.contains(where: { resolved == $0 || resolved.hasPrefix($0 + "/") }) {
            return false
        }
        // A safe path has at least /folder/name.
        return resolved.split(separator: "/").count >= 2
    }

    // MARK: - Removal

    struct RemovalResult {
        var removed = 0
        var failed: [String] = []
        /// True when the administrator step failed and something it had to
        /// delete is still there. The cause is unknown, so the panel offers
        /// the setting that usually fixes it.
        var adminFailed = false
        /// Why the administrator step failed, when macOS gave a reason.
        var adminError = ""

        var message: String {
            var text: String
            if failed.isEmpty {
                text = String(format: t("Se eliminaron %d elementos."), removed)
            } else {
                text = String(format: t("Se eliminaron %d elementos. Fallaron %d: %@"),
                              removed, failed.count, failed.prefix(3).joined(separator: ", "))
            }
            if adminFailed {
                text += " " + t("Falló el paso de administrador y algunos archivos siguen ahí. Revisá Ajustes del Sistema > Privacidad y Seguridad > Gestión de apps.")
            }
            if !adminError.isEmpty {
                text += " " + String(format: t("Motivo: %@"), adminError)
            }
            return text
        }
    }

    /// The useful line of an osascript error, without the noise.
    private static func errorLine(_ output: String) -> String {
        let line = output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        return line.count > 160 ? String(line.prefix(160)) + "…" : line
    }

    /// Stops the app. Must run on the main thread.
    func stop(app: InstalledApp) {
        guard let bundleID = app.bundleID else { return }
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            running.terminate()
        }
    }

    /// Sends SIGTERM to processes that run from the files being removed,
    /// so no binary stays open while it is deleted.
    func stopProcesses(inside items: [LeftoverItem]) {
        let paths = items.map { $0.url.path }
        guard !paths.isEmpty else { return }
        let selfPID = getpid()
        for (path, pid) in ProcessLookup.processesByPath() where pid != selfPID {
            let inside = paths.contains { path == $0 || path.hasPrefix($0 + "/") }
            if inside { kill(pid, SIGTERM) }
        }
    }

    /// Moves a file to the Trash, or deletes it in place when `trash` is
    /// false. The app always uses the Trash.
    static func delete(_ url: URL, trash: Bool) throws {
        if trash {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } else {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func priority(_ removal: LeftoverItem.Removal) -> Int {
        switch removal {
        case .systemExtension: return 0
        case .forgetReceipt: return 1
        case .removeFile, .trash: return 2
        }
    }

    /// Stops the app's startup jobs and removes the given files.
    /// User files go to the Trash. System files need a password.
    /// `trash: false` deletes files in place. Tests use it so nothing goes to
    /// the real Trash; the app always keeps the Trash.
    func remove(_ items: [LeftoverItem], app: InstalledApp, trash: Bool = true) -> RemovalResult {
        var result = RemovalResult()
        let selected = items
        stopProcesses(inside: selected)

        // User-owned items go to the Trash.
        for item in selected where !item.needsAdmin {
            switch item.removal {
            case .trash:
                if let label = startupLabel(at: item.url) {
                    unloadStartupItem(label: label, url: item.url)
                }
                do {
                    try Self.delete(item.url, trash: trash)
                    result.removed += 1
                } catch {
                    result.failed.append(item.url.lastPathComponent)
                }
            case .forgetReceipt(let bundle):
                if Shell.run("/usr/sbin/pkgutil", ["--forget", bundle]).ok {
                    result.removed += 1
                } else {
                    result.failed.append(item.url.lastPathComponent)
                }
            case .removeFile:
                if let label = startupLabel(at: item.url) {
                    unloadStartupItem(label: label, url: item.url)
                }
                guard Self.isAllowedDeletion(path: item.url.path) else {
                    result.failed.append(item.url.lastPathComponent)
                    continue
                }
                do {
                    try Self.delete(item.url, trash: trash)
                    result.removed += 1
                } catch {
                    result.failed.append(item.url.lastPathComponent)
                }
            case .systemExtension:
                // Needs administrator rights, handled below.
                break
            }
        }

        let adminItems = selected.filter { $0.needsAdmin }
        let plan = adminPlan(for: adminItems)
        let plannedPaths = Set(plan.map { $0.item.url.path })
        result.failed.append(contentsOf: adminItems
            .filter { !plannedPaths.contains($0.url.path) }
            .map { $0.url.lastPathComponent })
        if !plan.isEmpty {
            // System extensions go first: the files they use must be free.
            let ordered = plan.sorted { priority($0.item.removal) < priority($1.item.removal) }
            let outcome = Shell.runAsAdmin(Self.adminCommandLine(ordered))
            if outcome.ok {
                result.removed += plan.count
            } else {
                // Some steps may have worked: count only what is still there.
                for step in plan {
                    if FileManager.default.fileExists(atPath: step.item.url.path) {
                        result.failed.append(step.item.url.lastPathComponent)
                        result.adminFailed = true
                    } else {
                        result.removed += 1
                    }
                }
                result.adminError = Self.errorLine(outcome.output)
            }
        }

        StartupStore.shared.add(
            label: "uninstall:\(app.bundleID ?? app.name)",
            name: app.name,
            domain: "app",
            action: t("desinstalada"),
            plistPath: nil
        )
        return result
    }

    private func unloadStartupItem(label: String, url: URL) {
        let domain = url.path.hasPrefix("/Library/LaunchDaemons") ? "system" : "gui/\(getuid())"
        Shell.run("/bin/launchctl", ["bootout", "\(domain)/\(label)"])
    }

    private func startupLabel(at url: URL) -> String? {
        guard url.pathExtension == "plist",
              let data = FileManager.default.contents(atPath: url.path),
              let plist = (try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil)) as? [String: Any]
        else { return nil }
        return plist["Label"] as? String
    }
}
