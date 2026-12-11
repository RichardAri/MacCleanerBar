import Foundation

/// Reads `launchctl print-disabled` and `launchctl list` output.
enum LaunchctlParser {
    /// Label -> enabled. A missing label means enabled.
    static func disabledServices(_ output: String) -> [String: Bool] {
        var result: [String: Bool] = [:]
        for line in output.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("\""), let arrow = text.range(of: "=>") else { continue }
            let label = text[text.index(after: text.startIndex)..<arrow.lowerBound]
                .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            let value = text[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
            switch value {
            case "enabled", "true": result[label] = true
            case "disabled", "false": result[label] = false
            default: continue
            }
        }
        return result
    }

    /// Label -> PID from `launchctl list`.
    static func list(_ output: String) -> [String: pid_t] {
        var result: [String: pid_t] = [:]
        for line in output.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3 else { continue }
            let label = parts[2].trimmingCharacters(in: .whitespaces)
            guard let pid = pid_t(parts[0].trimmingCharacters(in: .whitespaces)), pid > 0 else { continue }
            result[label] = pid
        }
        return result
    }
}

/// Reads `sfltool dumpbtm` output. Only the fields the app shows are kept.
enum BackgroundItemsParser {
    struct Record: Equatable {
        var name = ""
        var developer = ""
        var type = ""
        var disposition = ""
        var identifier = ""
        var path: String?

        /// "disabled" contains "enabled", so compare whole words.
        var enabled: Bool {
            let words = disposition.lowercased().split(whereSeparator: { !$0.isLetter })
            return words.contains("enabled") && !words.contains("disabled")
        }

        /// Identifier without the leading numeric UID, for example "com.docker".
        var cleanIdentifier: String {
            var parts = identifier.split(separator: ".").map(String.init)
            if let first = parts.first, first.allSatisfy({ $0.isNumber }) {
                parts.removeFirst()
            }
            return parts.isEmpty ? name : parts.joined(separator: ".")
        }

        var isApp: Bool {
            guard let path else { return false }
            return path.hasSuffix(".app") || path.hasSuffix(".app/")
        }

        var appPath: String? {
            guard let path, isApp else { return nil }
            return path.hasSuffix("/") ? String(path.dropLast()) : path
        }
    }

    static func records(_ output: String) -> [Record] {
        var records: [Record] = []
        for block in output.components(separatedBy: "\n\n") {
            var record = Record()
            for line in block.split(separator: "\n") {
                let text = line.trimmingCharacters(in: .whitespaces)
                guard let colon = text.firstIndex(of: ":") else { continue }
                let key = String(text[text.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
                let value = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                switch key {
                case "Name": record.name = value
                case "Developer Name": record.developer = value
                case "Type": record.type = value
                case "Disposition": record.disposition = value
                case "Identifier": record.identifier = value
                case "URL":
                    if let url = URL(string: value), url.isFileURL {
                        record.path = url.path
                    }
                default: break
                }
            }
            if record.identifier.isEmpty || record.name.isEmpty { continue }
            if record.type.contains("developer") { continue }
            records.append(record)
        }
        return records
    }
}
