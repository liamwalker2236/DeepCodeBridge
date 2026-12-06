import Foundation

/// A sanitized snapshot of local credential discovery. The report never stores
/// raw paths containing a username, never exposes an unmasked token, and never
/// includes the host's raw IOPlatformUUID. It is safe to render and to keep in
/// memory for onboarding.
public struct CredentialScanReport: Sendable, Equatable {
    public enum Origin: String, Sendable, Equatable {
        case desktop
        case keychain
        case environment
        case manual
        case none
    }

    public let origin: Origin
    public let sourceDescription: String
    public let maskedKey: String
    public let username: String?
    public let checkedLocationCount: Int
    public let keychainServiceCount: Int
    public let hardwareSource: String
    public let hardwareFingerprint: String
    public let warnings: [String]
    public let scannedAt: Date

    public var isAutoDetected: Bool {
        origin == .desktop || origin == .keychain || origin == .environment
    }

    public var usesManualFallback: Bool { origin == .manual }

    public var title: String {
        switch origin {
        case .desktop, .keychain, .environment:
            return "Auto-Detected Local DeepAI Code Account"
        case .manual:
            return "Manual API Key / Fallback Login"
        case .none:
            return "No DeepAI Code Account Found"
        }
    }

    public var detail: String {
        switch origin {
        case .none:
            return "Open DeepAI Code once, then rescan. You can also paste an API key below."
        case .manual:
            return "\(maskedKey) · Manual key in the macOS Keychain. Automatic discovery can be re-enabled below."
        case .desktop, .keychain, .environment:
            return "\(maskedKey) · \(sourceDescription)"
        }
    }

    public var scanSummary: String {
        "\(checkedLocationCount) local account locations · \(keychainServiceCount) Keychain services · \(hardwareSource)"
    }
}

/// Zero-config scanner for an existing DeepAI Code desktop installation.
///
/// The scanner delegates file and Keychain discovery to CredentialStore, then
/// produces a redacted report for onboarding. It deliberately does not write
/// credentials to disk: automatic tokens stay in their existing DeepAI files,
/// and fallback keys stay in the macOS Keychain.
@MainActor
public enum CredentialScanner {
    nonisolated public static let desktopAccountPath = "~/.deepai-code/userdata/secrets/deepai-account.bin"
    nonisolated public static let applicationSupportFolder = "~/Library/Application Support/deepai-code"

    nonisolated public static let checkedLocations: [String] = [
        "~/.deepai-code/userdata/secrets/deepai-account.bin",
        "~/.deepai-code/userdata/secrets/deepai-account.json",
        "~/.deepai-code/auth.json",
        "~/.deepai-code/credentials.json",
        "~/.deepai-code/config.json",
        "~/.deepai-code/userdata/deepai/pi/deepai/auth.json",
        "~/.deepai-code/userdata/deepai/dsh/auth.json",
        "~/Library/Application Support/DeepAI Code/auth.json",
        "~/Library/Application Support/DeepAI Code/credentials.json",
        "~/Library/Application Support/deepai-code-v2/auth.json",
        "~/Library/Application Support/deepai-code/auth.json",
        "~/Library/Application Support/com.deepai.code/auth.json"
    ]

    nonisolated public static let keychainServices = [
        "DeepAI Code",
        "deepai-code",
        "com.deepai.code",
        "deepai-code-desktop",
        "com.deepcodebridge.credentials"
    ]

    public static func scan(settings: AppSettings, manualKey: String, hardware: HardwareIdentity) -> CredentialScanReport {
        let credential = CredentialStore.resolve(settings: settings, manualKey: manualKey)
        return report(credential: credential, hardware: hardware)
    }

    nonisolated public static func report(credential: ResolvedCredential?, hardware: HardwareIdentity) -> CredentialScanReport {
        let origin: CredentialScanReport.Origin
        let source: String
        switch credential?.source {
        case .some(.desktopAccountFile), .some(.desktopAuthFile):
            origin = .desktop
            source = credential?.source.description ?? "DeepAI Code desktop session"
        case .some(.keychain):
            origin = .keychain
            source = credential?.source.description ?? "macOS Keychain"
        case .some(.environment):
            origin = .environment
            source = credential?.source.description ?? "Environment"
        case .some(.manual):
            origin = .manual
            source = "macOS Keychain · DeepCodeBridge manual key"
        case .some(.none), nil:
            origin = .none
            source = "No credential resolved"
        }

        var warnings: [String] = []
        if credential == nil {
            warnings.append("No DeepAI Code session or manual key was found.")
        }
        if !hardware.isHardwareBacked {
            warnings.append("IOPlatformUUID is unavailable; DeepCodeBridge is using the \(hardware.source) fallback fingerprint.")
        }

        return CredentialScanReport(
            origin: origin,
            sourceDescription: source,
            maskedKey: credential?.maskedKey ?? "Not configured",
            username: credential?.username,
            checkedLocationCount: checkedLocations.count,
            keychainServiceCount: keychainServices.count,
            hardwareSource: hardware.source,
            hardwareFingerprint: hardware.fingerprint,
            warnings: warnings,
            scannedAt: Date()
        )
    }

    /// Masks arbitrary tokens for logs and diagnostics. Short values are fully
    /// hidden so a malformed secret can never leak through a short prefix.
    nonisolated public static func mask(_ token: String) -> String {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 12 else {
            return String(repeating: "•", count: max(4, trimmed.count))
        }
        return String(trimmed.prefix(4)) + "••••••••" + String(trimmed.suffix(4))
    }
}
