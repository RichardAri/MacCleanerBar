import Darwin
import Foundation

/// Why an action failed. The UI uses this instead of reading the message text.
enum ActionError: Equatable {
    case needsAdmin(String)
    case cancelled
    case failed(String)
}

struct ActionOutcome {
    let ok: Bool
    let error: ActionError?
    let message: String

    var needsAdmin: Bool {
        if case .needsAdmin = error { return true }
        return false
    }

    var cancelled: Bool { error == .cancelled }

    static func success(_ message: String) -> ActionOutcome {
        ActionOutcome(ok: true, error: nil, message: message)
    }

    static func failure(_ error: ActionError, _ message: String) -> ActionOutcome {
        ActionOutcome(ok: false, error: error, message: message)
    }
}

/// Runs the few system calls the app allows. Nothing here deletes files.
enum StartupActions {
    // MARK: - Processes

    static func terminate(_ item: StartupItem, force: Bool) -> ActionOutcome {
        guard let pid = item.pid else {
            return .failure(.failed(t("El proceso ya no está activo.")), t("El proceso ya no está activo."))
        }
        // A PID can be reused. Only signal it when it is still the same process.
        if let expected = item.pidStartTime, let current = ProcessLookup.startTime(pid), current != expected {
            let message = t("Ese número de proceso ahora pertenece a otro programa. Vuelve a leer la lista.")
            return .failure(.failed(message), message)
        }
        let signal = force ? SIGKILL : SIGTERM
        if kill(pid, signal) == 0 {
            Store.log(item: item, action: force ? t("proceso forzado") : t("proceso cerrado"))
            return .success(force ? t("Proceso forzado a cerrarse.") : t("Se pidió al proceso que se cierre."))
        }
        if errno == EPERM {
            let message = String(format: t("macOS no permite cerrar el proceso (error %d)."), errno)
            return .failure(.needsAdmin(message), message)
        }
        let message = String(format: t("No se pudo cerrar el proceso (error %d)."), errno)
        return .failure(.failed(message), message)
    }

    // MARK: - Enable / disable

    static func disable(_ item: StartupItem) -> ActionOutcome {
        guard item.plistPath != nil else {
            return .failure(.failed(t("Este elemento no tiene archivo de configuración.")),
                            t("Este elemento no tiene archivo de configuración."))
        }
        let result = Shell.run("/bin/launchctl", ["disable", target(for: item)])
        guard result.ok else {
            return failure(from: result, domain: item.domain)
        }
        stop(item)
        Store.log(item: item, action: t("desactivado"))
        return .success(t("Elemento desactivado. No arrancará la próxima vez."))
    }

    static func enable(_ item: StartupItem) -> ActionOutcome {
        guard let path = item.plistPath else {
            return .failure(.failed(t("Este elemento no tiene archivo de configuración.")),
                            t("Este elemento no tiene archivo de configuración."))
        }
        let result = Shell.run("/bin/launchctl", ["enable", target(for: item)])
        guard result.ok else {
            return failure(from: result, domain: item.domain)
        }
        Shell.run("/bin/launchctl", ["bootstrap", domain(for: item), path])
        Store.log(item: item, action: t("reactivado"))
        return .success(t("Elemento reactivado."))
    }

    /// Disable with an administrator prompt. The exact command is shown first.
    static func disableWithAdmin(_ item: StartupItem) -> ActionOutcome {
        guard item.plistPath != nil else {
            return .failure(.failed(t("Este elemento no tiene archivo de configuración.")),
                            t("Este elemento no tiene archivo de configuración."))
        }
        let result = Shell.runAsAdmin(executable: "/bin/launchctl", arguments: ["disable", target(for: item)])
        guard result.ok else { return adminFailure(result) }
        if item.domain == .system {
            Shell.runAsAdmin(executable: "/bin/launchctl",
                             arguments: ["bootout", "system/\(item.label)"])
        }
        Store.log(item: item, action: t("desactivado (admin)"))
        return .success(t("Elemento desactivado."))
    }

    static func enableWithAdmin(_ item: StartupItem) -> ActionOutcome {
        guard let path = item.plistPath else {
            return .failure(.failed(t("Este elemento no tiene archivo de configuración.")),
                            t("Este elemento no tiene archivo de configuración."))
        }
        let commands = [
            Shell.shellLine(executable: "/bin/launchctl", arguments: ["enable", target(for: item)]),
            Shell.shellLine(executable: "/bin/launchctl",
                            arguments: ["bootstrap", domain(for: item), path])
        ]
        let result = Shell.runAsAdmin(commands.joined(separator: "; "))
        guard result.ok else { return adminFailure(result) }
        Store.log(item: item, action: t("reactivado (admin)"))
        return .success(t("Elemento reactivado."))
    }

    /// The exact command line the user is about to approve.
    static func commandPreview(_ item: StartupItem, enabling: Bool) -> String {
        let line = Shell.shellLine(
            executable: "/bin/launchctl",
            arguments: [enabling ? "enable" : "disable", target(for: item)]
        )
        guard enabling, let path = item.plistPath else { return line }
        return line + "; " + Shell.shellLine(
            executable: "/bin/launchctl",
            arguments: ["bootstrap", domain(for: item), path]
        )
    }

    // MARK: - Helpers

    static func target(for item: StartupItem) -> String {
        item.domain == .gui ? "gui/\(getuid())/\(item.label)" : "system/\(item.label)"
    }

    static func domain(for item: StartupItem) -> String {
        item.domain == .gui ? "gui/\(getuid())" : "system"
    }

    /// A permission problem asks for a password. Any other failure is an error.
    static func needsAdmin(_ result: Shell.Result, domain: ItemDomain) -> Bool {
        if domain == .system { return true }
        let text = result.output.lowercased()
        return ["operation not permitted", "not permitted", "not privileged",
                "permission denied", "could not find domain"].contains { text.contains($0) }
    }

    private static func failure(from result: Shell.Result, domain: ItemDomain) -> ActionOutcome {
        let detail = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = detail.isEmpty
            ? String(format: t("launchctl falló (código %d)."), result.status)
            : detail
        if needsAdmin(result, domain: domain) {
            return .failure(.needsAdmin(message), message)
        }
        return .failure(.failed(message), message)
    }

    private static func adminFailure(_ result: Shell.Result) -> ActionOutcome {
        if Shell.wasCancelled(result) {
            return .failure(.cancelled, t("Cancelaste el permiso de administrador."))
        }
        let detail = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = detail.isEmpty ? t("No se pudo ejecutar el comando.") : detail
        return .failure(.failed(message), message)
    }

    private static func stop(_ item: StartupItem) {
        guard item.domain == .gui else { return }
        Shell.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(item.label)"])
    }

    private enum Store {
        static func log(item: StartupItem, action: String) {
            StartupStore.shared.add(
                label: item.label,
                name: item.name,
                domain: item.domain.rawValue,
                action: action,
                plistPath: item.plistPath
            )
        }
    }
}
