import Foundation

public struct ConfigChange: Sendable {
    public var toolID: String
    public var path: String
    public var backupPath: String?
    public var summary: String
    public var details: [String]

    public init(toolID: String, path: String, backupPath: String? = nil, summary: String, details: [String] = []) {
        self.toolID = toolID
        self.path = path
        self.backupPath = backupPath
        self.summary = summary
        self.details = details
    }
}

public enum ConfigBackup {
    public static var rootDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("DeepCodeBridge", isDirectory: true)
            .appendingPathComponent("Backups", isDirectory: true)
    }

    @discardableResult
    public static func backup(_ fileURL: URL, label: String) throws -> URL? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        let directory = rootDirectory.appendingPathComponent(label, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        var destination = directory.appendingPathComponent("\(fileURL.lastPathComponent).\(stamp).bak")
        var suffix = 1
        while fileManager.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent("\(fileURL.lastPathComponent).\(stamp)-\(suffix).bak")
            suffix += 1
        }
        try fileManager.copyItem(at: fileURL, to: destination)
        // Backups can contain API tokens or MCP credentials; never leave them
        // group/world-readable even if the source file was.
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        prune(directory: directory, keeping: 25)
        return destination
    }

    private static func prune(directory: URL, keeping: Int) {
        let fileManager = FileManager.default
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        guard contents.count > keeping else { return }
        let sorted = contents.sorted { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return l > r
        }
        for url in sorted.dropFirst(keeping) {
            try? fileManager.removeItem(at: url)
        }
    }
}

public enum ConfigFile {
    public static func readText(_ url: URL) throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { return "" }
        return try String(contentsOf: url, encoding: .utf8)
    }

    public static func readJSONObject(_ url: URL) throws -> [String: JSONValue] {
        let text = try readText(url)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [:] }
        let stripped = JSONC.stripComments(text)
        guard let data = stripped.data(using: .utf8) else {
            throw ConfigError.invalidFile("\(url.lastPathComponent) is not valid UTF-8.")
        }
        let value = try JSONValue.decode(data)
        guard let object = value.objectValue else {
            throw ConfigError.invalidFile("\(url.lastPathComponent) must contain a JSON object.")
        }
        return object
    }

    public static func writeJSON(_ object: [String: JSONValue], to url: URL, userOnly: Bool = false) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let value = JSONValue.object(object)
        let data = try value.encodedData(pretty: true)
        try data.write(to: url, options: .atomic)
        if userOnly { restrictPermissions(url) }
    }

    public static func writeText(_ text: String, to url: URL, userOnly: Bool = false) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        if userOnly { restrictPermissions(url) }
    }

    private static func restrictPermissions(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public enum ConfigError: Error, LocalizedError {
    case invalidFile(String)
    case invalidTOML(String)
    case other(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFile(let message), .invalidTOML(let message), .other(let message): message
        }
    }
}

/// Minimal JSON-with-comments preprocessor for OpenCode config files.
public enum JSONC {
    public static func stripComments(_ source: String) -> String {
        var output = String()
        output.reserveCapacity(source.count)
        var index = source.startIndex
        var inString = false
        var escaping = false
        var lineComment = false
        var blockComment = false

        while index < source.endIndex {
            let character = source[index]
            let next = source.index(after: index)
            if lineComment {
                if character == "\n" { lineComment = false; output.append(character) }
                index = next
                continue
            }
            if blockComment {
                if character == "*", next < source.endIndex, source[next] == "/" {
                    blockComment = false
                    index = source.index(after: next)
                    continue
                }
                if character == "\n" { output.append(character) }
                index = next
                continue
            }
            if inString {
                output.append(character)
                if escaping {
                    escaping = false
                } else if character == "\\" {
                    escaping = true
                } else if character == "\"" {
                    inString = false
                }
                index = next
                continue
            }
            if character == "/", next < source.endIndex, source[next] == "/" {
                lineComment = true
                index = source.index(after: next)
                continue
            }
            if character == "/", next < source.endIndex, source[next] == "*" {
                blockComment = true
                index = source.index(after: next)
                continue
            }
            if character == "\"" {
                inString = true
            }
            output.append(character)
            index = next
        }
        return removeTrailingCommas(output)
    }

    private static func removeTrailingCommas(_ source: String) -> String {
        var characters = Array(source)
        var inString = false
        var escaping = false
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if inString {
                if escaping { escaping = false }
                else if character == "\\" { escaping = true }
                else if character == "\"" { inString = false }
                index += 1
                continue
            }
            if character == "\"" { inString = true; index += 1; continue }
            if character == "," {
                var lookahead = index + 1
                while lookahead < characters.count, characters[lookahead].isWhitespace { lookahead += 1 }
                if lookahead < characters.count, characters[lookahead] == "}" || characters[lookahead] == "]" {
                    characters[index] = " "
                }
            }
            index += 1
        }
        return String(characters)
    }
}
