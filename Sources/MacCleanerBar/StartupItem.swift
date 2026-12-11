import Foundation
import Darwin

/// Where a startup job lives and which launchd domain controls it.
enum ItemDomain: String, Codable {
    case gui
    case system
}

/// The kind of startup entry, used to group the list.
enum StartupKind: String, Codable, CaseIterable {
    case userAgent
    case systemAgent
    case daemon
    case loginItem

    var title: String {
        switch self {
        case .userAgent: return t("Agentes de usuario")
        case .systemAgent: return t("Agentes del sistema")
        case .daemon: return t("Daemons")
        case .loginItem: return t("Elementos de inicio")
        }
    }

    var shortTitle: String {
        switch self {
        case .userAgent: return t("usuario")
        case .systemAgent: return t("sistema")
        case .daemon: return t("daemon")
        case .loginItem: return t("inicio")
        }
    }

    var sortIndex: Int {
        switch self {
        case .userAgent: return 0
        case .systemAgent: return 1
        case .daemon: return 2
        case .loginItem: return 3
        }
    }
}

/// One third-party item that starts with the system.
struct StartupItem: Identifiable {
    let id: String
    var label: String
    var name: String
    var developer: String
    var kind: StartupKind
    var domain: ItemDomain
    var plistPath: String?
    var programPath: String?
    var runAtLoad: Bool
    var keepAlive: Bool
    var isEnabled: Bool
    var pid: pid_t?
    /// Start time of the process, used to check the PID before a signal.
    var pidStartTime: UInt64?
    var memoryBytes: UInt64
    var cpuPercent: Double
    var explanation: String

    var isRunning: Bool { pid != nil }

    var hasActions: Bool { plistPath != nil || pid != nil }

    /// Human text for the state column.
    var stateText: String {
        var parts: [String] = []
        if isRunning {
            parts.append(t("Activo"))
        } else if !isEnabled {
            parts.append(t("Desactivado"))
        } else {
            parts.append(t("Parado"))
        }
        if memoryBytes > 0 {
            parts.append("RAM " + Self.formatBytes(memoryBytes))
        }
        if isRunning {
            parts.append(String(format: "%@ %.1f %%", t("CPU"), cpuPercent))
        }
        return parts.joined(separator: " · ")
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1024 {
            return String(format: "%.1f GB", mb / 1024.0)
        }
        if mb >= 10 {
            return String(format: "%.0f MB", mb)
        }
        return String(format: "%.1f MB", mb)
    }

    /// Short sentence that says what the item does and what happens if it is disabled.
    static func explain(label: String, developer: String, kind: StartupKind) -> String {
        let text = (label + " " + developer).lowercased()
        if text.contains("fortinet") {
            return t("VPN y seguridad de Fortinet. No lo desactives si lo usas para trabajar o estudiar.")
        }
        if text.contains("anydesk") {
            return t("Acceso remoto a tu Mac. Desactívalo si no lo usas.")
        }
        if text.contains("bluestacks") {
            return t("Resto del emulador de Android BlueStacks.")
        }
        if text.contains("google") && text.contains("updater") {
            return t("Busca actualizaciones de Chrome cada hora.")
        }
        if text.contains("microsoft") && text.contains("update") {
            return t("Busca actualizaciones de Office cada hora.")
        }
        if text.contains("microsoft") {
            return t("Componente de Microsoft Office.")
        }
        if text.contains("docker") {
            return t("Componente de Docker.")
        }
        if text.contains("podman") {
            return t("Componente de Podman.")
        }
        if kind == .loginItem {
            return t("Se abre al iniciar sesión. Puedes quitarlo desde Ajustes del Sistema.")
        }
        return String(format: t("Elemento de inicio de %@."), developer.isEmpty ? t("un tercero") : developer)
    }

    /// Known vendor from the bundle identifier prefix.
    static func developer(for label: String) -> String {
        let text = label.lowercased()
        if text.hasPrefix("com.fortinet") { return "Fortinet, Inc." }
        if text.hasPrefix("com.philandro.anydesk") { return "AnyDesk Software GmbH" }
        if text.hasPrefix("com.microsoft") { return "Microsoft" }
        if text.hasPrefix("com.google") { return "Google" }
        if text.hasPrefix("com.now.gg") { return "now.gg, Inc." }
        if text.hasPrefix("com.docker") { return "Docker" }
        if text.hasPrefix("com.apple") { return "Apple" }
        return t("Tercero")
    }
}
