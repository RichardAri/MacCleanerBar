import AppKit
import Foundation

let arguments = CommandLine.arguments

if arguments.contains("--dump-barra") {
    let prefs = BarPreferences.shared
    let metrics = BarMetric.allCases.filter { prefs.isEnabled($0) }.map { $0.rawValue }
    print("\(t("Métricas")): \(metrics.joined(separator: ", "))")
    print("\(t("Iconos")): \(prefs.showsIcons ? t("sí") : t("no"))")
    print("\(t("Nombres")): \(prefs.showsLabels ? t("sí") : t("no"))")
    print("\(t("Gráficos")): \(prefs.showsGraphs ? t("sí") : t("no"))")
    print("\(t("Números")): \(prefs.showsNumbers ? t("sí") : t("no"))")
    let colors = BarMetric.allCases.map { "\($0.title)=\(prefs.color(for: $0).title)" }
    print("\(t("Colores")): \(colors.joined(separator: ", "))")
    exit(0)
}

// Prints the options menu of the bar, or runs the action of one of its
// colour items, so the menu can be checked without a mouse.
if arguments.contains("--menu-barra") {
    print(BarOptionsMenu.describe())
    exit(0)
}

if let index = arguments.firstIndex(of: "--color-barra") {
    let first = arguments.index(after: index)
    guard arguments.count > first + 1,
          let metric = BarMetric(rawValue: arguments[first]),
          let color = BarColor(rawValue: arguments[arguments.index(after: first)]) else {
        print("Uso: --color-barra <cpu|ram|gpu|disk> <orange|purple|green|teal|blue|red|pink|yellow|gray>")
        exit(1)
    }
    let done = BarOptionsMenu.choose(metric: metric, color: color)
    print("\(metric.title): \(BarPreferences.shared.color(for: metric).title)")
    exit(done ? 0 : 1)
}

// Prints what the Espacio tab offers and how much it can free, so the plan
// can be checked without opening the panel.
if arguments.contains("--dump-espacio") {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let disk = SpacePlanner.diskSpace()
    let used = disk.total > 0 ? Double(disk.total - disk.free) / Double(disk.total) * 100 : 0
    print(String(format: t("Libre %@ de %@ · %d %% usado"),
                 StartupItem.formatBytes(disk.free),
                 StartupItem.formatBytes(disk.total),
                 Int(used.rounded())))
    for item in SpacePlanner.measured(SpacePlanner.items(home: home), home: home) {
        let check = item.defaultSelected ? "[x]" : "[ ]"
        print("\(check) \(item.line)")
        print("    \(item.detail)")
    }

    let started = Date()
    let files = LargeFileScanner.scan(home: home)
    let seconds = Date().timeIntervalSince(started)
    print(String(format: t("Archivos grandes: %d en %.2f s"), files.count, seconds))
    for file in files.prefix(5) {
        print("    \(StartupItem.formatBytes(file.size)) \(file.url.path)")
    }

    let foldersStarted = Date()
    let folders = HeavyFolderScanner.scan(home: home)
    let foldersSeconds = Date().timeIntervalSince(foldersStarted)
    print(String(format: t("Carpetas pesadas: %d en %.2f s"), folders.count, foldersSeconds))
    for folder in folders.prefix(5) {
        print("    \(StartupItem.formatBytes(folder.size)) \(folder.url.path)")
    }
    exit(0)
}

if let index = arguments.firstIndex(of: "--dump-inicio") {
    let result = StartupScanner().scan()
    var report = table(result.items)
    switch result.loginItemsState {
    case .loaded:
        break
    case .needsPermission:
        report += "\n\nLas apps de inicio necesitan Acceso Total al Disco para aparecer."
    case .failed:
        report += "\nmacOS no dejó leer las apps de inicio. Revisa el permiso Acceso Total al Disco."
    }
    print(report)
    // An app opened by LaunchServices has no terminal, so it can also write
    // the report to a file: MacCleanerBar.app/Contents/MacOS/MacCleanerBar
    // --dump-inicio /tmp/inicio.txt
    let next = arguments.index(after: index)
    if next < arguments.endIndex, !arguments[next].hasPrefix("-") {
        try? (report + "\n").write(toFile: arguments[next], atomically: true, encoding: .utf8)
    }
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()

// MARK: - Terminal dump

private func padded(_ text: String, _ width: Int) -> String {
    if text.count >= width { return String(text.prefix(width - 1)) + " " }
    return text + String(repeating: " ", count: width - text.count)
}

private func table(_ items: [StartupItem]) -> String {
    var lines = ["\(items.count) elementos de terceros", ""]
    lines.append(padded("TIPO", 9) + padded("ESTADO", 26) + padded("MEMORIA", 10) + padded("NOMBRE", 34) + "ETIQUETA")
    lines.append(String(repeating: "-", count: 130))
    for item in items {
        let state = item.isRunning ? "activo" : (item.isEnabled ? "parado" : "desactivado")
        let memory = item.memoryBytes > 0 ? StartupItem.formatBytes(item.memoryBytes) : "—"
        lines.append(
            padded(item.kind.shortTitle, 9)
                + padded(state, 26)
                + padded(memory, 10)
                + padded(item.name, 34)
                + item.label
        )
    }
    return lines.joined(separator: "\n")
}
