import CryptoKit
import Foundation
import IOKit
import Security

public struct HardwareIdentity: Sendable, Equatable {
    public let rawIdentifier: String
    public let fingerprint: String
    public let source: String

    public var isHardwareBacked: Bool { source == "IOPlatformUUID" }

    public var maskedFingerprint: String {
        guard fingerprint.count > 16 else { return fingerprint }
        return String(fingerprint.prefix(12)) + "…" + String(fingerprint.suffix(6))
    }
}

/// Reads the Mac's stable hardware identifier and hashes it exactly like the
/// DeepAI Code desktop client: `sha256(lowercased(IOPlatformUUID))`.
public enum HardwareIdentifier {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var cached: HardwareIdentity?
        var cachedOverride: String?
    }

    private static let state = State()

    public static func identity(overrideRaw: String? = nil) -> HardwareIdentity {
        let trimmedOverride = (overrideRaw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        state.lock.lock()
        defer { state.lock.unlock() }
        if let cached = state.cached, state.cachedOverride == trimmedOverride {
            return cached
        }

        let identity: HardwareIdentity
        if !trimmedOverride.isEmpty {
            identity = HardwareIdentity(
                rawIdentifier: trimmedOverride,
                fingerprint: sha256Hex(trimmedOverride.lowercased()),
                source: "Manual UUID"
            )
        } else if let raw = rawIOPlatformUUID(), !raw.isEmpty {
            identity = HardwareIdentity(
                rawIdentifier: raw,
                fingerprint: sha256Hex(raw.lowercased()),
                source: "IOPlatformUUID"
            )
        } else if let fallback = fallbackUUID() {
            identity = HardwareIdentity(
                rawIdentifier: fallback,
                fingerprint: sha256Hex(fallback.lowercased()),
                source: "Persisted fallback"
            )
        } else {
            identity = HardwareIdentity(rawIdentifier: "", fingerprint: "", source: "Unavailable")
        }

        state.cached = identity
        state.cachedOverride = trimmedOverride
        return identity
    }

    public static func fingerprint(overrideRaw: String? = nil) -> String {
        identity(overrideRaw: overrideRaw).fingerprint
    }

    public static func resetCache() {
        state.lock.lock()
        state.cached = nil
        state.cachedOverride = nil
        state.lock.unlock()
    }

    private static func rawIOPlatformUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "IOPlatformUUID" as CFString,
            kCFAllocatorDefault,
            0
        ) else { return nil }
        let value = property.takeRetainedValue()
        return value as? String
    }

    private static func fallbackUUID() -> String? {
        let defaults = UserDefaults.standard
        let key = "DeepCodeBridge.fallbackHardwareUUID"
        if let existing = defaults.string(forKey: key), !existing.isEmpty {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let uuid = [
            String(hex.prefix(8)),
            String(hex.dropFirst(8).prefix(4)),
            String(hex.dropFirst(12).prefix(4)),
            String(hex.dropFirst(16).prefix(4)),
            String(hex.dropFirst(20).prefix(12))
        ].joined(separator: "-")
        defaults.set(uuid, forKey: key)
        return uuid
    }

    public static func sha256Hex(_ string: String) -> String {
        SHA256Bridge.hash(Data(string.utf8))
    }
}

enum SHA256Bridge {
    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
