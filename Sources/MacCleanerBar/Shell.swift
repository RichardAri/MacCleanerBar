import Darwin
import Foundation

/// Runs a system command and reads its output. No shell is involved for
/// normal calls. Administrator calls still go through `osascript`, but every
/// argument is quoted first, so a file name cannot inject a command.
enum Shell {
    struct Result {
        let status: Int32
        let output: String
        var ok: Bool { status == 0 }
    }

    @discardableResult
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 10) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // Never inherit the app's stdin: a tool that asks for input must fail,
        // not hang the sampling queue.
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return Result(status: -1, output: error.localizedDescription)
        }

        let killer = DispatchWorkItem { [process] in
            guard process.isRunning else { return }
            process.terminate()
            Thread.sleep(forTimeInterval: 0.3)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        return Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    // MARK: - Quoting

    /// Quotes one argument for a POSIX shell. Single quotes keep every
    /// character literal; an embedded quote is closed, escaped and reopened.
    static func quote(_ argument: String) -> String {
        guard !argument.isEmpty else { return "''" }
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_+-./:=@,"))
        if argument.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return argument
        }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// One shell line from an executable and its arguments, all quoted.
    static func shellLine(executable: String, arguments: [String]) -> String {
        ([executable] + arguments).map(quote).joined(separator: " ")
    }

    /// A literal that can sit inside an AppleScript string.
    static func appleScriptLiteral(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func adminScript(for command: String) -> String {
        "do shell script \(appleScriptLiteral(command)) with administrator privileges"
    }

    // MARK: - Administrator

    @discardableResult
    static func runAsAdmin(executable: String, arguments: [String], timeout: TimeInterval = 120) -> Result {
        runAsAdmin(shellLine(executable: executable, arguments: arguments), timeout: timeout)
    }

    @discardableResult
    static func runAsAdmin(_ command: String, timeout: TimeInterval = 120) -> Result {
        run("/usr/bin/osascript", ["-e", adminScript(for: command)], timeout: timeout)
    }

    /// True when the user closed the password dialog.
    static func wasCancelled(_ result: Result) -> Bool {
        result.output.contains("-128") || result.output.lowercased().contains("user canceled")
    }
}
