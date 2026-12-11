import AppKit
import Darwin
import Foundation

/// Small test runner. The app has no third-party dependencies, and the
/// Command Line Tools on this Mac cannot link a SwiftPM manifest, so tests
/// are compiled together with the sources by scripts/test.sh.
@main
struct TestRunner {
    static var passed = 0
    static var failures: [String] = []

    static func check(_ condition: Bool, _ name: String) {
        if condition {
            passed += 1
        } else {
            failures.append(name)
        }
    }

    static func equal<T: Equatable>(_ lhs: T, _ rhs: T, _ name: String) {
        check(lhs == rhs, "\(name): esperaba \(rhs), obtuve \(lhs)")
    }

    static func main() {
        quoting()
        parsers()
        matching()
        protectedPaths()
        actions()
        formatting()
        barPreferences()
        barOptionsMenu()
        removalFlow()
        space()

        if failures.isEmpty {
            print("OK: \(passed) pruebas")
            exit(0)
        }
        print("FALLAN \(failures.count) de \(passed + failures.count) pruebas:")
        for failure in failures {
            print("  - \(failure)")
        }
        exit(1)
    }

    // MARK: - Quoting

    static func quoting() {
        equal(Shell.quote("com.docker.docker"), "com.docker.docker", "argumento simple")
        equal(Shell.quote("a b"), "'a b'", "espacio")
        equal(Shell.quote("a'b"), "'a'\\''b'", "apóstrofo")
        equal(Shell.quote(""), "''", "vacío")
        equal(
            Shell.shellLine(executable: "/bin/launchctl",
                            arguments: ["bootstrap", "system", "/Library/LaunchDaemons/A b.plist"]),
            "/bin/launchctl bootstrap system '/Library/LaunchDaemons/A b.plist'",
            "línea de shell"
        )
        equal(Shell.appleScriptLiteral("a\"b"), "\"a\\\"b\"", "literal de AppleScript")
        check(Shell.adminScript(for: "rm -rf '/tmp/x'")
            .hasPrefix("do shell script "), "prefijo de admin")
        check(Shell.adminScript(for: "rm -rf '/tmp/x'")
            .hasSuffix(" with administrator privileges"), "sufijo de admin")
    }

    // MARK: - Parsers

    static func parsers() {
        let disabled = """
        disabled services = {
            "com.microsoft.update.agent" => disabled
            "com.docker.helper" => enabled
        }
        """
        let values = LaunchctlParser.disabledServices(disabled)
        equal(values["com.microsoft.update.agent"], false, "servicio desactivado")
        equal(values["com.docker.helper"], true, "servicio activo")

        let list = "PID\tStatus\tLabel\n123\t0\tcom.docker.helper\n-\t0\tcom.foo.bar\n"
        let pids = LaunchctlParser.list(list)
        equal(pids["com.docker.helper"], 123, "PID de launchctl")
        equal(pids["com.foo.bar"], nil, "PID ausente")

        let dump = """
        Records for UID 501:
        ==================

        Item 1:
            Name: Docker
            Developer Name: Docker Inc.
            Type: app (0x1)
            Disposition: [enabled, allowed]
            Identifier: 1.com.docker.docker
            URL: file:///Applications/Docker.app/
        """
        let records = BackgroundItemsParser.records(dump)
        equal(records.count, 1, "un registro")
        equal(records.first?.cleanIdentifier, "com.docker.docker", "identificador limpio")
        equal(records.first?.enabled, true, "registro activo")
        equal(records.first?.appPath, "/Applications/Docker.app", "ruta de app")

        let off = """
        Records for UID 501:

        Item:
            Name: Foo
            Type: app
            Disposition: disabled
            Identifier: 1.com.example.foo
            URL: file:///Applications/Foo.app/
        """
        equal(BackgroundItemsParser.records(off).first?.enabled, false, "disabled no es enabled")

        let developer = """
        Records for UID 501:

        Item:
            Name: Hidden
            Type: developer
            Disposition: enabled
            Identifier: 1.com.example.hidden
            URL: file:///Applications/Hidden.app/
        """
        equal(BackgroundItemsParser.records(developer).count, 0, "entradas de developer")
    }

    // MARK: - Matching

    static func matching() {
        let docker = InstalledApp(
            name: "Docker",
            bundleID: "com.docker.docker",
            bundlePath: "/Applications/Docker.app",
            version: nil
        )
        check(docker.matches(entry: "com.docker.docker"), "bundle ID exacto")
        check(docker.matches(entry: "com.docker.docker.helper.plist"), "prefijo de bundle ID")
        check(docker.matches(entry: "com.docker.vmnetd.plist"), "prefijo de fabricante")
        check(docker.matches(entry: "Docker Desktop"), "nombre con espacio")
        check(!docker.matches(entry: "MyDockerTool"), "sin subcadenas")
        check(!docker.matches(entry: "docker-compose"), "sin guion suelto")
        check(!docker.matches(entry: "com.google.Chrome"), "otro fabricante")

        let safari = InstalledApp(name: "Safari", bundleID: "com.apple.Safari",
                                  bundlePath: "/Applications/Safari.app", version: nil)
        check(safari.isApple, "app de Apple")

        family()
    }

    // MARK: - Whole vendor

    static func family() {
        let forti = InstalledApp(
            name: "FortiClient",
            bundleID: "com.fortinet.forticlient.FortiClient",
            bundlePath: "/Applications/FortiClient.app",
            version: nil
        )
        let tokens = forti.familyTokens
        check(tokens.contains("fortinet"), "token fortinet")
        check(tokens.contains("forticlient"), "token forticlient")
        check(!tokens.contains("client"), "token genérico fuera")
        check(forti.belongsToFamily(entry: "Fortinet"), "carpeta Fortinet")
        check(forti.belongsToFamily(entry: "FortiClientUninstaller.app"), "app hermana")
        check(forti.belongsToFamily(entry: "com.fortinet.credential_store"), "daemon del fabricante")
        check(!forti.belongsToFamily(entry: "ForkLift.app"), "otra app no coincide")
        check(!forti.belongsToFamily(entry: "com.google.Chrome"), "otro fabricante no coincide")
        check(!forti.matches(entry: "Fortinet"), "modo normal no toca la carpeta del fabricante")

        // The real FortiClient.app can be an empty stub without Info.plist.
        let stub = InstalledApp(name: "FortiClient", bundleID: nil,
                                bundlePath: "/Applications/FortiClient.app", version: nil)
        check(stub.familyTokens.contains("forticlient"), "token del nombre sin bundle ID")
        check(!stub.familyTokens.contains("forti"), "el prefijo corto no es token")
        check(stub.belongsToFamily(entry: "Fortinet"), "carpeta sin bundle ID")
        check(stub.belongsToFamily(entry: "com.fortinet.forticlient.vpnservice"), "recibo sin bundle ID")
        check(!stub.belongsToFamily(entry: "ForkLift"), "prefijo corto no basta")

        // Names of other vendors that start like FortiClient. These must not
        // be offered for removal when the whole family is selected.
        for name in ["Fortissimo", "Fortissimo.app", "Fortitude", "Fortress",
                     "Fortitudine.app", "FortiFake", "FortiClientFake"] {
            let expected = name == "FortiClientFake"
            check(forti.belongsToFamily(entry: name) == expected,
                  "familia Fortinet y \"\(name)\"")
        }
        check(!forti.belongsToFamily(entry: "myfortinetbackup"), "palabra escondida")
        check(!forti.belongsToFamily(entry: "com.mycustom.fortinetclone"),
              "componente que solo contiene la palabra")
        // A capital letter is a real word boundary, a lowercase run is not.
        check(forti.belongsToFamily(entry: "FortinetClone"), "nombre pegado con mayúscula")
        check(!forti.belongsToFamily(entry: "fortinetclone"),
              "nombre pegado sin límite de palabra")

        // Real names that must keep matching.
        check(forti.belongsToFamily(entry: "Fortinet Preferences.plist"), "plist del fabricante")
        check(forti.belongsToFamily(entry: "FortiClient.app"), "app principal")
        check(forti.belongsToFamily(entry: "com.fortinet.credential_store.plist"), "preferencias")
        check(forti.belongsToFamily(entry: "com.fortinet.forticlient.bom"), "recibo bom")
        check(forti.belongsToFamily(entry: "1.com.fortinet.forticlient"), "recibo con prefijo")
        check(forti.belongsToFamily(entry: "Fortinet"), "carpeta con mayúscula")

        // Real files on this Mac, read only. These checks are skipped when
        // Fortinet is not installed.
        let fm = FileManager.default
        let receipts = (try? fm.contentsOfDirectory(atPath: "/private/var/db/receipts")) ?? []
        let fortiReceipts = receipts.filter { $0.lowercased().hasPrefix("com.fortinet.") }
        if !fortiReceipts.isEmpty {
            check(fortiReceipts.allSatisfy { forti.belongsToFamily(entry: $0) },
                  "todos los recibos reales de Fortinet")
            check(receipts.filter { !$0.lowercased().hasPrefix("com.fortinet.") }
                    .allSatisfy { !forti.belongsToFamily(entry: $0) },
                  "ningún recibo de otro fabricante")
        }
        let support = (try? fm.contentsOfDirectory(atPath: "/Library/Application Support")) ?? []
        if support.contains("Fortinet") {
            check(forti.belongsToFamily(entry: "Fortinet"), "carpeta real Fortinet")
            check(stub.belongsToFamily(entry: "Fortinet"), "carpeta real sin bundle ID")
        }

        // Docker must not pull in tools with a similar name.
        let docker = InstalledApp(name: "Docker", bundleID: "com.docker.docker",
                                  bundlePath: "/Applications/Docker.app", version: nil)
        check(docker.belongsToFamily(entry: "Docker Desktop"), "app hermana de Docker")
        check(!docker.belongsToFamily(entry: "MyDockerTool"), "Docker dentro de otra palabra")
        check(!docker.belongsToFamily(entry: "docker-compose"), "guion no es límite")
        check(!docker.belongsToFamily(entry: "com.dockerx.tool"), "componente distinto")
    }

    // MARK: - Protected paths

    static func protectedPaths() {
        check(!Uninstaller.isAllowedDeletion(path: "/System/Library/Foo"), "deniega /System")
        check(!Uninstaller.isAllowedDeletion(path: "/"), "deniega la raíz")
        check(!Uninstaller.isAllowedDeletion(path: "/usr/local/bin/foo"), "deniega /usr")
        check(!Uninstaller.isAllowedDeletion(path: "/private/var/db/receipts/a.plist"), "deniega recibos")
        check(!Uninstaller.isAllowedDeletion(path: "/Library/Apple/Foo"), "deniega /Library/Apple")
        check(Uninstaller.isAllowedDeletion(path: "/Users/someone/Library/Caches/com.docker.docker"),
              "permite caché del usuario")
        check(Uninstaller.isAllowedDeletion(path: "/Applications/Docker.app"), "permite la app")
        check(Uninstaller.isAllowedDeletion(path: "/Library/LaunchDaemons/com.docker.vmnetd.plist"),
              "permite el daemon")
        check(!Uninstaller.isAllowedDeletion(path: "/Library/SystemExtensions/Foo.systemextension"),
              "deniega extensiones del sistema")
        check(Uninstaller.isAllowedDeletion(path: "/Library/Extensions/Old.kext"),
              "permite extensiones antiguas")

        // A system extension without team data is listed but never planned
        // for rm -rf.
        let systemExtension = LeftoverItem(
            url: URL(fileURLWithPath: "/Library/SystemExtensions/Foo.systemextension"),
            kind: "Extensión del sistema", needsAdmin: true, defaultSelected: false,
            removal: .removeFile, size: 0
        )
        let plan = Uninstaller.shared.adminPlan(for: [systemExtension])
        check(plan.isEmpty, "extensión sin datos no se borra con rm")
        equal(Uninstaller.shared.adminCommandPreview([systemExtension]), "",
              "vista previa vacía para extensión sin datos")

        // Administrator lines are built from arguments and quoted paths.
        let daemon = LeftoverItem(
            url: URL(fileURLWithPath: "/Library/LaunchDaemons/O'Brien.plist"),
            kind: "Daemon", needsAdmin: true, defaultSelected: true,
            removal: .removeFile, size: 0
        )
        let command = Uninstaller.shared.adminCommandPreview([daemon])
        check(command.contains("'\\''"), "la vista previa escapa el apóstrofo")
        check(command.contains("/bin/rm -rf "), "la vista previa usa rm con argumentos")
        check(!command.contains("O'Brien"), "la ruta va entre comillas")
    }

    // MARK: - Actions

    static func actions() {
        func item(plistPath: String?) -> StartupItem {
            StartupItem(
                id: "gui:com.example.app",
                label: "com.example.app",
                name: "Example",
                developer: "Example",
                kind: .userAgent,
                domain: .gui,
                plistPath: plistPath,
                programPath: nil,
                runAtLoad: false,
                keepAlive: false,
                isEnabled: true,
                pid: nil,
                pidStartTime: nil,
                memoryBytes: 0,
                cpuPercent: 0,
                explanation: ""
            )
        }

        equal(
            StartupActions.commandPreview(item(plistPath: nil), enabling: false),
            "/bin/launchctl disable gui/\(getuid())/com.example.app",
            "vista previa de desactivar"
        )
        let enable = StartupActions.commandPreview(
            item(plistPath: "/Library/LaunchAgents/O'Brien.plist"),
            enabling: true
        )
        check(enable.contains("'\\''"), "vista previa escapa apóstrofo")
        check(enable.contains("bootstrap"), "vista previa incluye bootstrap")

        let noPID = StartupActions.terminate(item(plistPath: nil), force: false)
        check(!noPID.ok, "no cierra sin PID")
        check(!noPID.needsAdmin, "no pide admin sin PID")

        // A process that fills four cores shows 400 %, not 100 %.
        equal(StartupScanner.cpuPercent(cpuDelta: 4, wallDelta: 1, cores: 4), 400,
              "cuatro núcleos al máximo")
        equal(StartupScanner.cpuPercent(cpuDelta: 0.5, wallDelta: 1, cores: 4), 50,
              "medio núcleo")
        equal(StartupScanner.cpuPercent(cpuDelta: 10, wallDelta: 1, cores: 4), 400,
              "el tope es cuatro veces un núcleo")
        equal(StartupScanner.cpuPercent(cpuDelta: 1, wallDelta: 0.1, cores: 4), 0,
              "ventana demasiado corta")

        let noPlist = StartupActions.disable(item(plistPath: nil))
        check(!noPlist.ok, "no desactiva sin plist")
        check(noPlist.message.contains("configuración"), "mensaje claro sin plist")
    }

    // MARK: - Formatting

    // MARK: - Menu bar preferences

    static func barPreferences() {
        let suiteName = "MacCleanerBarTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            check(false, "suite de UserDefaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = BarPreferences(defaults: defaults)
        check(prefs.showsIcons, "iconos por defecto")
        check(!prefs.showsLabels, "nombres apagados por defecto")
        check(prefs.showsGraphs && prefs.showsNumbers, "gráficos y números por defecto")
        equal(prefs.enabledMetrics.count, 4, "cuatro métricas")

        prefs.setLabels(true)
        check(BarPreferences(defaults: defaults).showsLabels, "la opción se guarda")

        prefs.toggle(.ram)
        prefs.toggle(.gpu)
        prefs.toggle(.disk)
        equal(prefs.enabledMetrics.count, 1, "queda una métrica")
        prefs.toggle(.cpu)
        equal(prefs.enabledMetrics.count, 1, "no se apaga la última")
        check(prefs.isEnabled(.cpu), "CPU sigue visible")

        prefs.setIcons(false)
        prefs.setLabels(false)
        prefs.setGraphs(false)
        prefs.setNumbers(false)
        check(prefs.showsNumbers, "al menos los números quedan")

        equal(prefs.color(for: .cpu), BarColor.orange, "CPU naranja por defecto")
        equal(prefs.color(for: .disk), BarColor.teal, "disco turquesa por defecto")
        prefs.setColor(.pink, for: .cpu)
        let reloaded = BarPreferences(defaults: defaults)
        equal(reloaded.color(for: .cpu), BarColor.pink, "el color elegido se guarda")
        equal(reloaded.color(for: .ram), BarColor.purple, "las demás siguen por defecto")
    }

    // MARK: - Menu of the bar

    /// The menu the options button shows: one submenu per metric with every
    /// colour, and the current colour marked. Building it writes nothing.
    static func barOptionsMenu() {
        let menu = BarOptionsMenu.make()
        let titles = menu.items.map { $0.title }
        check(titles.contains("Color de cada métrica"), "cabecera de colores en el menú")

        for metric in BarMetric.allCases {
            guard let entry = menu.items.first(where: { $0.title == metric.title && $0.submenu != nil }),
                  let submenu = entry.submenu else {
                check(false, "submenú de color de \(metric.title)")
                continue
            }
            equal(submenu.items.count, BarColor.allCases.count, "colores de \(metric.title)")
            let marked = submenu.items.filter { $0.state == .on }.map { $0.title }
            equal(marked, [BarPreferences.shared.color(for: metric).title], "marca en \(metric.title)")
        }

        let text = BarOptionsMenu.describe()
        check(text.contains("Color de cada métrica"), "el menú se puede describir")
    }

    // MARK: - Removal flow

    /// Full flow on fake files inside a temporary folder: find, then remove.
    /// No real file and no real Trash is touched. The folder lives inside the
    /// project because the system temp folder is under /private/var, which the
    /// uninstaller refuses to delete on purpose.
    static func removalFlow() {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent(".tmp-tests-\(UUID().uuidString)")
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        func path(_ relative: String) -> String {
            base.appendingPathComponent(relative).path
        }

        func makeFile(_ relative: String) -> String {
            let full = path(relative)
            try? fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent,
                                    withIntermediateDirectories: true)
            guard fm.createFile(atPath: full, contents: Data("x".utf8)) else {
                check(false, "no se pudo crear \(relative)")
                return full
            }
            return full
        }

        func makeApp(_ relative: String) -> String {
            let full = path(relative)
            try? fm.createDirectory(atPath: full, withIntermediateDirectories: true)
            return full
        }

        let library = path("Library")
        let locations = Uninstaller.Locations(
            roots: [
                Uninstaller.Root(path: "\(library)/Application Support", kind: "Soporte"),
                Uninstaller.Root(path: "\(library)/Caches", kind: "Caché"),
                Uninstaller.Root(path: "\(library)/Preferences", kind: "Preferencias"),
                Uninstaller.Root(path: "\(library)/LaunchAgents", kind: "Agente"),
                Uninstaller.Root(path: "\(library)/Logs", kind: "Registros")
            ],
            applications: [path("Applications")],
            extensions: "\(library)/Extensions",
            systemExtensions: "\(library)/SystemExtensions",
            receipts: path("var/db/receipts")
        )

        let appPath = makeApp("Applications/FakeVendor.app")
        let ownFiles = [
            makeFile("Library/Application Support/FakeVendor/settings.txt"),
            makeFile("Library/Caches/com.fakevendor.app/cache.db"),
            makeFile("Library/Preferences/com.fakevendor.app.plist"),
            makeFile("Library/LaunchAgents/com.fakevendor.app.helper.plist")
        ]
        // Items that belong to the same folders but to other vendors.
        let otherFiles = [
            makeFile("Library/Application Support/fakevendorino/notes.txt"),
            makeFile("Library/Caches/com.othervendor.cache/item.db"),
            makeFile("Library/Preferences/com.other.app.plist"),
            makeFile("Library/Logs/OtherVendor.log")
        ]
        let otherApp = makeApp("Applications/OtherTool.app")

        let app = InstalledApp(name: "FakeVendor", bundleID: "com.fakevendor.app",
                               bundlePath: appPath, version: nil)

        let found = Uninstaller.shared.leftovers(for: app, locations: locations)
        let foundPaths = Set(found.map { $0.url.path })
        check(foundPaths.contains(appPath), "encuentra la app falsa")
        let ownFolders = [
            path("Library/Application Support/FakeVendor"),
            path("Library/Caches/com.fakevendor.app")
        ]
        for folder in ownFolders {
            check(foundPaths.contains(folder), "encuentra \(folder)")
        }
        for plist in ownFiles.filter({ $0.hasSuffix(".plist") }) {
            check(foundPaths.contains(plist), "encuentra \(plist)")
        }
        for file in otherFiles {
            check(!foundPaths.contains(file), "no incluye \(file)")
        }
        check(!foundPaths.contains(otherApp), "no incluye otra app")
        check(found.allSatisfy { !$0.needsAdmin }, "ningún elemento pide admin")
        check(found.allSatisfy { Uninstaller.isAllowedDeletion(path: $0.url.path) },
              "todo lo encontrado se puede borrar")

        // A protected path must never enter the removal plan.
        let systemFile = "/System/Library/CoreServices/SystemVersion.plist"
        let userTool = "/usr/bin/true"
        let protected = [
            LeftoverItem(url: URL(fileURLWithPath: systemFile), kind: "Sistema",
                         needsAdmin: true, defaultSelected: true, removal: .removeFile, size: 0),
            LeftoverItem(url: URL(fileURLWithPath: userTool), kind: "Sistema",
                         needsAdmin: false, defaultSelected: true, removal: .removeFile, size: 0)
        ]
        let refused = Uninstaller.shared.remove(protected, app: app, trash: false)
        check(fm.fileExists(atPath: systemFile), "el archivo del sistema sigue")
        check(fm.fileExists(atPath: userTool), "la herramienta del sistema sigue")
        equal(refused.removed, 0, "no borra rutas protegidas")
        equal(refused.failed.count, 2, "informa las dos rutas protegidas")

        // A failed administrator step points at the App Management setting.
        var blocked = Uninstaller.RemovalResult()
        blocked.failed = ["BlueStacks.app"]
        blocked.adminFailed = true
        blocked.adminError = "rm: /Applications/BlueStacks.app: Operation not permitted"
        check(blocked.message.contains("Gestión de apps"), "el aviso nombra Gestión de apps: \(blocked.message)")
        check(blocked.message.contains("Motivo:"), "el aviso muestra el motivo")
        // A user file that failed does not point at the setting.
        var plain = Uninstaller.RemovalResult()
        plain.failed = ["x"]
        check(!plain.message.contains("Gestión de apps"), "un fallo del usuario no nombra Gestión de apps")

        // Remove the fake app and its files in place.
        let result = Uninstaller.shared.remove(found, app: app, trash: false)
        equal(result.failed.count, 0, "borrado sin fallos: \(result.failed)")
        equal(result.removed, found.count, "cuenta de elementos borrados")
        for file in ownFiles {
            check(!fm.fileExists(atPath: file), "borrado \(file)")
        }
        check(!fm.fileExists(atPath: appPath), "app falsa borrada")
        for file in otherFiles {
            check(fm.fileExists(atPath: file), "conserva \(file)")
        }
        check(fm.fileExists(atPath: otherApp), "conserva la otra app")
        check(fm.fileExists(atPath: library), "conserva la carpeta base")
        check(fm.fileExists(atPath: path("Applications")), "conserva la carpeta de apps")

        // A deleted app must not come back as a leftover of itself.
        let afterRemoval = Uninstaller.shared.leftovers(for: app, locations: locations)
        check(!afterRemoval.contains { $0.url.path == appPath },
              "la app borrada no queda en la lista")
        check(afterRemoval.isEmpty, "no quedan archivos de la app: \(afterRemoval.map { $0.url.path })")

        // Whole vendor: the sibling app goes, the unrelated app stays.
        // The app was deleted above, so put the folder back for this scan.
        _ = makeApp("Applications/FakeVendor.app")
        let secondPath = makeApp("Applications/FakeVendorUninstaller.app")
        let secondFile = makeFile("Library/Application Support/FakeVendor Extra/state.db")
        let secondFolder = path("Library/Application Support/FakeVendor Extra")
        let family = Uninstaller.shared.leftovers(for: app, includingFamily: true, locations: locations)
        let familyPaths = Set(family.map { $0.url.path })
        check(familyPaths.contains(secondPath), "familia: app hermana")
        check(familyPaths.contains(secondFolder), "familia: carpeta hermana")
        check(!familyPaths.contains(otherApp), "familia: otra app fuera")
        let familyResult = Uninstaller.shared.remove(family, app: app, trash: false)
        equal(familyResult.failed.count, 0, "familia sin fallos: \(familyResult.failed)")
        check(!fm.fileExists(atPath: secondPath), "familia: app hermana borrada")
        check(!fm.fileExists(atPath: secondFolder), "familia: carpeta hermana borrada")
        check(!fm.fileExists(atPath: secondFile), "familia: archivo hermano borrado")
        check(fm.fileExists(atPath: otherApp), "familia: otra app conservada")
        for file in otherFiles {
            check(fm.fileExists(atPath: file), "familia: conserva \(file)")
        }
    }

    // MARK: - Free space

    static func space() {
        // Sizes printed by `podman system df`.
        equal(SpacePlanner.parseSize("7.805GB"), 7_805_000_000, "GB de podman")
        equal(SpacePlanner.parseSize("941MB"), 941_000_000, "MB de podman")
        equal(SpacePlanner.parseSize("0B"), 0, "cero bytes")
        equal(SpacePlanner.parseSize("1.5TB"), 1_500_000_000_000, "TB de podman")
        equal(SpacePlanner.parseSize(""), 0, "texto vacío")

        let table = """
        TYPE           TOTAL       ACTIVE      SIZE        RECLAIMABLE
        Images         19          19          7.009GB     1.938GB (28%)
        Containers     0           0           121.3kB     121.3kB (100%)
        Local Volumes  17          0           3.987GB     3.987GB (100%)
        """
        let reclaimable = PodmanProbe.reclaimable(from: table)
        equal(reclaimable, 1_938_000_000 + 121_300 + 3_987_000_000, "recuperable de podman")
        equal(PodmanProbe.reclaimable(from: ""), 0, "podman vacío")
        equal(PodmanProbe.reclaimable(from: "Error: podman not found"), 0, "podman con error")

        // Only folders inside the home directory can be emptied.
        let home = "/Users/tester"
        check(SpacePlanner.isSafeToEmpty("\(home)/Library/Caches/pnpm", home: home), "caché propia")
        check(SpacePlanner.isSafeToEmpty("\(home)/.Trash", home: home), "papelera propia")
        check(!SpacePlanner.isSafeToEmpty(home, home: home), "la carpeta personal no se vacía")
        check(!SpacePlanner.isSafeToEmpty("/Users/other/Library/Caches", home: home), "otro usuario")
        check(!SpacePlanner.isSafeToEmpty("/Users/tester2/Library", home: home), "prefijo parecido")
        check(!SpacePlanner.isSafeToEmpty("/System/Library/Extensions", home: home), "ruta del sistema")
        check(!SpacePlanner.isSafeToEmpty("/", home: home), "raíz")
        check(!SpacePlanner.isSafeToEmpty("\(home)/../..", home: home), "salida con puntos")

        // The list is stable and every folder lives inside the home.
        let items = SpacePlanner.items(home: home)
        equal(items.count, 6, "seis grupos")
        equal(Set(items.map { $0.id }).count, items.count, "identificadores únicos")
        for item in items {
            if case .emptyFolders(let folders) = item.action {
                check(!folders.isEmpty, "\(item.id) tiene carpetas")
                for folder in folders {
                    check(folder.hasPrefix(home + "/"), "\(item.id) dentro del usuario: \(folder)")
                }
            }
        }
        check(items.filter { $0.defaultSelected }.count == items.count - 1, "la papelera no viene marcada")

        // Emptying keeps the folder and removes only its children.
        let fm = FileManager.default
        let realHome = fm.homeDirectoryForCurrentUser.path
        let base = URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent(".tmp-space-\(UUID().uuidString)")
        let cache = base.appendingPathComponent("Caches/fake")
        try? fm.createDirectory(at: cache, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        equal(fm.createFile(atPath: cache.appendingPathComponent("heavy.bin").path,
                            contents: Data(repeating: 0, count: 4096)), true, "archivo de prueba")
        let folderItem = SpaceItem(id: "test", title: "Prueba", detail: "",
                                   defaultSelected: true,
                                   action: .emptyFolders([cache.path]), size: 4096)
        let cleared = SpaceCleaner.shared.clean([folderItem], home: realHome)
        equal(cleared.failures.count, 0, "vaciado sin fallos: \(cleared.failures)")
        check(fm.fileExists(atPath: cache.path), "la carpeta sigue")
        equal((try? fm.contentsOfDirectory(atPath: cache.path))?.count, 0, "carpeta vacía")

        // A folder outside the home is refused and reported.
        let refused = SpaceItem(id: "system", title: "Sistema", detail: "",
                                defaultSelected: true,
                                action: .emptyFolders(["/System/Library/Extensions"]), size: 0)
        let result = SpaceCleaner.shared.clean([refused], home: realHome)
        equal(result.failures, ["/System/Library/Extensions"], "ruta del sistema rechazada")
        check(fm.fileExists(atPath: "/System/Library/Extensions"), "la carpeta del sistema sigue")

        // Big files: only the ones above the limit, biggest first.
        let bigFolder = base.appendingPathComponent("big")
        try? fm.createDirectory(at: bigFolder, withIntermediateDirectories: true)
        let big = bigFolder.appendingPathComponent("video.bin")
        let small = bigFolder.appendingPathComponent("note.txt")
        fm.createFile(atPath: big.path, contents: Data(repeating: 0, count: 2_000_000))
        fm.createFile(atPath: small.path, contents: Data(repeating: 0, count: 1_000))
        let bigFiles = LargeFileScanner.walk(home: bigFolder.path, minimum: 1_000_000)
        equal(bigFiles.count, 1, "un solo archivo grande")
        equal(bigFiles.first?.url.lastPathComponent, "video.bin", "el archivo grande")
        equal(bigFiles.first?.size, 2_000_000, "tamaño del archivo grande")

        // A file outside the home is never sent to the Trash.
        let outsideFile = "/System/Library/CoreServices/SystemVersion.plist"
        let fileItem = SpaceItem(id: "files", title: "Archivos", detail: "",
                                 defaultSelected: false,
                                 action: .trashFiles([outsideFile]), size: 0)
        let fileResult = SpaceCleaner.shared.clean([fileItem], home: realHome)
        equal(fileResult.failures, [outsideFile], "archivo del sistema rechazado")
        check(fm.fileExists(atPath: outsideFile), "el archivo del sistema sigue")

        // Heavy folders: only the big ones, and never Library or hidden ones.
        let homeBase = base.appendingPathComponent("home")
        let heavy = homeBase.appendingPathComponent("grande")
        let light = homeBase.appendingPathComponent("chica")
        let library = homeBase.appendingPathComponent("Library")
        let hidden = homeBase.appendingPathComponent(".oculta")
        for folder in [heavy, light, library, hidden] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        fm.createFile(atPath: heavy.appendingPathComponent("a.bin").path,
                      contents: Data(repeating: 0, count: 2_000_000))
        fm.createFile(atPath: library.appendingPathComponent("b.bin").path,
                      contents: Data(repeating: 0, count: 2_000_000))
        fm.createFile(atPath: hidden.appendingPathComponent("c.bin").path,
                      contents: Data(repeating: 0, count: 2_000_000))
        fm.createFile(atPath: light.appendingPathComponent("d.txt").path,
                      contents: Data(repeating: 0, count: 1_000))
        let heavyFolders = HeavyFolderScanner.scan(home: homeBase.path, minimum: 1_000_000)
        equal(heavyFolders.count, 1, "una sola carpeta pesada")
        equal(heavyFolders.first?.url.lastPathComponent, "grande", "la carpeta pesada")
        check((heavyFolders.first?.size ?? 0) >= 2_000_000, "tamaño de la carpeta pesada")

        // A heavy folder opens, and its heavy items can be picked one by one.
        let sub = heavy.appendingPathComponent("sub")
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        fm.createFile(atPath: sub.appendingPathComponent("b.bin").path,
                      contents: Data(repeating: 0, count: 1_500_000))
        let inside = HeavyFolderScanner.children(of: heavy, minimum: 1_000_000)
        equal(inside.count, 2, "dos elementos dentro de la carpeta pesada")
        equal(inside.first?.url.lastPathComponent, "a.bin", "el archivo más pesado primero")
        check(inside.first?.isFolder == false, "un archivo no se abre")
        check(inside.last?.isFolder == true, "una subcarpeta se abre")
        check(HeavyFolderScanner.children(of: heavy, minimum: 10_000_000).isEmpty,
              "lo liviano no se muestra")

        // The home folder itself is never moved to the Trash.
        let homeItem = SpaceItem(id: "home", title: "Home", detail: "",
                                 defaultSelected: false,
                                 action: .trashFiles([realHome]), size: 0)
        let homeResult = SpaceCleaner.shared.clean([homeItem], home: realHome)
        equal(homeResult.failures, [realHome], "la carpeta personal no se mueve")
        check(fm.fileExists(atPath: realHome), "la carpeta personal sigue")

        // The home scans are saved, so opening the tab again is cheap.
        SpaceScanCache.store(largeFiles: [LargeFile(url: URL(fileURLWithPath: "/tmp/a"), size: 5)])
        SpaceScanCache.store(heavyFolders: [HeavyFolder(url: URL(fileURLWithPath: "/tmp/b"), size: 9)])
        equal(SpaceScanCache.largeFiles()?.count, 1, "caché de archivos grandes")
        equal(SpaceScanCache.heavyFolders()?.first?.size, 9, "caché de carpetas pesadas")
        SpaceScanCache.clear()
        check(SpaceScanCache.largeFiles() == nil, "caché de archivos limpia")
        check(SpaceScanCache.heavyFolders() == nil, "caché de carpetas limpia")

        // The panel stays open while a long task runs.
        check(!PanelBusy.isBusy, "panel libre al empezar")
        var busyEvents: [Bool] = []
        PanelBusy.onChange = { busyEvents.append($0) }
        PanelBusy.begin()
        PanelBusy.begin()
        check(PanelBusy.isBusy, "panel ocupado con dos tareas")
        PanelBusy.end()
        PanelBusy.end()
        PanelBusy.end()
        check(!PanelBusy.isBusy, "panel libre al terminar")
        equal(busyEvents.map { $0 ? 1 : 0 }, [1, 0], "avisa una vez al empezar y al terminar")
        PanelBusy.onChange = nil

        // A file that went to the Trash can come back.
        let journalBase = FileManager.default.temporaryDirectory.appendingPathComponent("trash-journal-test")
        try? FileManager.default.removeItem(at: journalBase)
        let journalHome = journalBase.appendingPathComponent("home/Downloads")
        let journalTrash = journalBase.appendingPathComponent("Trash")
        try? FileManager.default.createDirectory(at: journalHome, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: journalTrash, withIntermediateDirectories: true)
        let original = journalHome.appendingPathComponent("grande.bin")
        let trashedFile = journalTrash.appendingPathComponent("grande.bin")
        try? Data(repeating: 1, count: 2048).write(to: original)
        try? FileManager.default.moveItem(at: original, to: trashedFile)
        let journal = TrashJournal(storeURL: nil)
        journal.beginBatch()
        journal.record(original: original.path, trashed: trashedFile.path, folder: false)
        equal(journal.lastBatch.count, 1, "una entrada en el diario")
        let back = journal.restoreLast()
        equal(back.restored, 1, "un archivo restaurado")
        check(FileManager.default.fileExists(atPath: original.path), "el archivo volvió a su sitio")
        check(journal.lastBatch.isEmpty, "el diario queda vacío")
        equal(journal.restoreLast().restored, 0, "sin entradas no hay nada que restaurar")
        // A file whose old path is taken is not overwritten.
        try? Data(repeating: 2, count: 10).write(to: trashedFile)
        try? Data(repeating: 3, count: 10).write(to: original)
        journal.beginBatch()
        journal.record(original: original.path, trashed: trashedFile.path, folder: false)
        equal(journal.restoreLast().restored, 0, "no se pisa un archivo existente")
        try? FileManager.default.removeItem(at: journalBase)

        // Spotlight returns paths; only the user's own files are kept.
        let spot = FileManager.default.temporaryDirectory.appendingPathComponent("spotlight-test")
        try? FileManager.default.removeItem(at: spot)
        let downloads = spot.appendingPathComponent("Downloads")
        try? FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let plain = downloads.appendingPathComponent("video.mov")
        try? Data(repeating: 1, count: 1024).write(to: plain)
        let hiddenFile = spot.appendingPathComponent(".cache/tmp.bin")
        try? FileManager.default.createDirectory(at: hidden.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(repeating: 1, count: 1024).write(to: hiddenFile)
        let inPackage = downloads.appendingPathComponent("Foo.app/Contents/data.bin")
        try? FileManager.default.createDirectory(at: inPackage.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(repeating: 1, count: 1024).write(to: inPackage)
        let inLibrary = spot.appendingPathComponent("Library/Caches/big.bin")
        try? FileManager.default.createDirectory(at: inLibrary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(repeating: 1, count: 1024).write(to: inLibrary)
        check(SpotlightFiles.accept(path: plain.path, home: spot.path, minimum: 512) != nil, "archivo propio aceptado")
        check(SpotlightFiles.accept(path: plain.path, home: spot.path, minimum: 4096) == nil, "archivo chico descartado")
        check(SpotlightFiles.accept(path: hiddenFile.path, home: spot.path, minimum: 512) == nil, "oculto descartado")
        check(SpotlightFiles.accept(path: inPackage.path, home: spot.path, minimum: 512) == nil, "dentro de un paquete descartado")
        check(SpotlightFiles.accept(path: inLibrary.path, home: spot.path, minimum: 512) == nil, "Library descartado")
        check(SpotlightFiles.accept(path: downloads.path, home: spot.path, minimum: 1) == nil, "carpeta descartada")
        let resolvedSpot = LargeFileScanner.realPath(spot.path)
        equal(SpotlightFiles.scan(home: spot.path, minimum: 512)?.count, 0, "Spotlight contesta aunque no encuentre nada")
        let walkFound = LargeFileScanner.walk(home: spot.path, minimum: 512).map { $0.url.path }
        equal(walkFound.count, 1, "el recorrido de respaldo encuentra el archivo")
        check(walkFound.contains(where: { $0.hasSuffix("/Downloads/video.mov") }), "el recorrido acepta el archivo propio")
        check(!walkFound.contains(where: { $0.hasPrefix((resolvedSpot as NSString).appendingPathComponent("Library")) }), "el recorrido no muestra Library")
        try? FileManager.default.removeItem(at: spot)

        // The report tells apart freed bytes, files in the Trash and failures.
        var trashed = SpaceCleaner.Result()
        trashed.trashed = 1
        check(trashed.message.contains("Papelera"), "mensaje de papelera: \(trashed.message)")
        var freed = SpaceCleaner.Result()
        freed.freed = 2_000_000
        check(freed.message.contains("Se liberaron"), "mensaje de liberado: \(freed.message)")
        var failed = SpaceCleaner.Result()
        failed.failures = ["x"]
        check(failed.message.contains("Fallaron"), "mensaje de fallos: \(failed.message)")
    }

    static func formatting() {
        equal(StartupItem.formatBytes(512 * 1_048_576), "512 MB", "megabytes")
        equal(StartupItem.formatBytes(2 * 1_073_741_824), "2.0 GB", "gigabytes")
        equal(StartupItem.formatBytes(5 * 1_048_576), "5.0 MB", "valor pequeño")
    }
}
