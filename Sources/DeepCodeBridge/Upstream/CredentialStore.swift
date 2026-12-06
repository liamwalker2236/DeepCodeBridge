import Foundation
import Security

public enum CredentialSource: Sendable, Equatable, CustomStringConvertible {
    case desktopAccountFile(String)
    case desktopAuthFile(String)
    case keychain(String)
    case environment(String)
    case manual
    case none

    public var description: String {
        switch self {
        case .desktopAccountFile(let path): "DeepAI Code account file · \(abbreviate(path))"
        case .desktopAuthFile(let path): "DeepAI Code auth file · \(abbreviate(path))"
        case .keychain(let service): "Keychain · \(service)"
        case .environment(let name): "Environment · \(name)"
        case .manual: "Manual key"
        case .none: "Not configured"
        }
    }

    public var isAutomatic: Bool {
        switch self {
        case .manual, .none: false
        default: true
        }
    }

    private func abbreviate(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

public struct ResolvedCredential: Sendable, Equatable {
    public let apiKey: String
    public let source: CredentialSource
    public let username: String?

    public init(apiKey: String, source: CredentialSource, username: String? = nil) {
        self.apiKey = apiKey
        self.source = source
        self.username = username
    }

    public var maskedKey: String {
        guard apiKey.count > 9 else { return String(repeating: "•", count: max(4, apiKey.count)) }
        return String(apiKey.prefix(4)) + "••••••••" + String(apiKey.suffix(4))
    }
}

public enum CredentialStore {
    public static let service = "com.deepcodebridge.credentials"
    public static let account = "DeepAI-Code-API-Key"

    public static let desktopHome = ("~/.deepai-code" as NSString).expandingTildeInPath

    private static let accountFiles: [String] = [
        desktopHome + "/userdata/secrets/deepai-account.bin",
        desktopHome + "/userdata/secrets/deepai-account.json",
        desktopHome + "/auth.json",
        desktopHome + "/credentials.json",
        desktopHome + "/config.json",
        desktopHome + "/userdata/deepai/pi/deepai/auth.json",
        desktopHome + "/userdata/deepai/dsh/auth.json"
    ]

    private static let appSupportFiles: [String] = [
        NSHomeDirectory() + "/Library/Application Support/DeepAI Code/auth.json",
        NSHomeDirectory() + "/Library/Application Support/DeepAI Code/credentials.json",
        NSHomeDirectory() + "/Library/Application Support/deepai-code-v2/auth.json",
        NSHomeDirectory() + "/Library/Application Support/deepai-code/auth.json",
        NSHomeDirectory() + "/Library/Application Support/com.deepai.code/auth.json"
    ]

    @MainActor
    public static func resolve(settings: AppSettings, manualKey: String) -> ResolvedCredential? {
        let trimmed = manualKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.useManualAPIKey, !trimmed.isEmpty {
            return ResolvedCredential(apiKey: trimmed, source: .manual)
        }
        guard settings.autoDetectCredentials else { return nil }
        return discoverAutomatically()
    }

    public static func discoverAutomatically() -> ResolvedCredential? {
        let environment = ProcessInfo.processInfo.environment
        for name in ["DEEPAI_CODE_API_KEY", "DEEPAI_API_KEY", "T3_DEEPAI_API_KEY"] {
            if let value = environment[name], isValidKey(value) {
                return ResolvedCredential(apiKey: value.trimmingCharacters(in: .whitespacesAndNewlines), source: .environment(name))
            }
        }

        for path in accountFiles {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            if let credential = parseCredentialFile(at: path) {
                let source: CredentialSource = path.contains("/secrets/deepai-account") || path.hasSuffix("/auth.json")
                    ? .desktopAccountFile(path)
                    : .desktopAuthFile(path)
                return ResolvedCredential(apiKey: credential.key, source: source, username: credential.username)
            }
        }

        for path in appSupportFiles {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            if let credential = parseCredentialFile(at: path) {
                return ResolvedCredential(apiKey: credential.key, source: .desktopAuthFile(path), username: credential.username)
            }
        }

        for serviceName in ["DeepAI Code", "deepai-code", "com.deepai.code", "deepai-code-desktop"] {
            if let value = KeychainStore.load(service: serviceName, account: "apiKey") ?? KeychainStore.load(service: serviceName, account: "api-key") ?? KeychainStore.load(service: serviceName, account: ""),
               isValidKey(value) {
                return ResolvedCredential(apiKey: value.trimmingCharacters(in: .whitespacesAndNewlines), source: .keychain(serviceName))
            }
        }

        if let manual = KeychainStore.load(service: service, account: account), isValidKey(manual) {
            return ResolvedCredential(apiKey: manual, source: .manual)
        }
        return nil
    }

    @discardableResult
    public static func saveManualKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return KeychainStore.delete(service: service, account: account)
        }
        return KeychainStore.save(trimmed, service: service, account: account)
    }

    public static func loadManualKey() -> String {
        KeychainStore.load(service: service, account: account) ?? ""
    }

    public static func isValidKey(_ raw: String) -> Bool {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count >= 16, key.count <= 256 else { return false }
        guard !key.contains(" ") && !key.contains("\n") else { return false }
        return true
    }

    // MARK: - File parsing

    private struct ParsedCredential {
        let key: String
        let username: String?
    }

    private static func parseCredentialFile(at path: String) -> ParsedCredential? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        if let value = try? JSONValue.decode(data), let parsed = credential(in: value, username: nil) {
            return parsed
        }
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("sk-") || looksLikeUUID(raw), raw.count <= 256 {
            return ParsedCredential(key: raw, username: nil)
        }
        if let match = firstRegexMatch(in: raw, pattern: "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}") {
            return ParsedCredential(key: match, username: nil)
        }
        return nil
    }

    private static func credential(in value: JSONValue, username: String?) -> ParsedCredential? {
        if case .object(let dictionary) = value {
            let username = dictionary["username"]?.stringValue ?? dictionary["name"]?.stringValue ?? username
            for key in ["apiKey", "api_key", "deepaiApiKey", "token", "access_token", "accessToken"] {
                if let candidate = dictionary[key]?.stringValue, isValidKey(candidate) {
                    return ParsedCredential(key: candidate, username: username)
                }
            }
            for nestedKey in ["auth", "account", "tokens", "credentials", "data", "user"] {
                if let nested = dictionary[nestedKey], let parsed = credential(in: nested, username: username) {
                    return parsed
                }
            }
        } else if case .array(let array) = value {
            for element in array {
                if let parsed = credential(in: element, username: username) { return parsed }
            }
        }
        return nil
    }

    private static func looksLikeUUID(_ raw: String) -> Bool {
        raw.range(of: "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", options: .regularExpression) != nil
    }

    private static func firstRegexMatch(in string: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)),
              let range = Range(match.range, in: string) else { return nil }
        return String(string[range])
    }
}

public enum KeychainStore {
    public static func load(service: String, account: String) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if !account.isEmpty {
            query[kSecAttrAccount as String] = account
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Checks for a saved item without reading its protected payload. UI status
    /// badges can call this freely; the Keychain only prompts when the secret
    /// itself is deliberately used for a connection.
    public static func exists(service: String, account: String) -> Bool {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if !account.isEmpty {
            query[kSecAttrAccount as String] = account
        }
        var result: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
    }

    @discardableResult
    public static func save(_ value: String, service: String, account: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    public static func delete(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
