import XCTest
@testable import DeepCodeBridge

final class CredentialScannerTests: XCTestCase {
    private let hardware = HardwareIdentity(
        rawIdentifier: "TEST-UUID",
        fingerprint: String(repeating: "a", count: 64),
        source: "IOPlatformUUID"
    )

    func testManualFallbackIsMaskedAndClearlyLabelled() {
        let value = "TEST-live-1234567890abcdef"
        let credential = ResolvedCredential(apiKey: value, source: .manual)
        let report = CredentialScanner.report(credential: credential, hardware: hardware)

        XCTAssertEqual(report.origin, CredentialScanReport.Origin.manual)
        XCTAssertEqual(report.title, "Manual API Key / Fallback Login")
        XCTAssertFalse(report.detail.contains(value))
        XCTAssertTrue(report.detail.contains("••••"))
        XCTAssertTrue(report.detail.contains(String(value.suffix(4))))
    }

    func testDesktopSessionIsAutoDetected() {
        let credential = ResolvedCredential(
            apiKey: "TEST-local-abc",
            source: .desktopAccountFile("~/.deepai-code/userdata/secrets/deepai-account.bin"),
            username: "local-dev"
        )
        let report = CredentialScanner.report(credential: credential, hardware: hardware)

        XCTAssertTrue(report.isAutoDetected)
        XCTAssertEqual(report.origin, CredentialScanReport.Origin.desktop)
        XCTAssertEqual(report.title, "Auto-Detected Local DeepAI Code Account")
        XCTAssertEqual(report.username, "local-dev")
        XCTAssertFalse(report.detail.contains("TEST-local-abc"))
        XCTAssertTrue(report.detail.contains(report.maskedKey))
        XCTAssertTrue(report.scanSummary.contains("Keychain services"))
    }

    func testMissingCredentialReportDoesNotClaimAutoDetection() {
        let report = CredentialScanner.report(credential: nil, hardware: hardware)
        XCTAssertEqual(report.origin, CredentialScanReport.Origin.none)
        XCTAssertFalse(report.isAutoDetected)
        XCTAssertEqual(report.maskedKey, "Not configured")
        XCTAssertFalse(report.warnings.isEmpty)
    }

    func testMaskNeverRevealsShortSecrets() {
        XCTAssertEqual(CredentialScanner.mask("short"), "•••••")
        XCTAssertFalse(CredentialScanner.mask("short").contains("short"))
        XCTAssertEqual(CredentialScanner.mask("TEST-1234567890abcdef"), "TEST••••••••cdef")
    }
}
