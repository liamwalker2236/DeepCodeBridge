import XCTest
@testable import DeepCodeBridge

final class SmokeTests: XCTestCase {
    func testCatalogHasUnmeteredModels() {
        XCTAssertGreaterThanOrEqual(ModelCatalog.unmetered.count, 5)
    }
}
