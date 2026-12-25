import XCTest
@testable import TaskManagerSupport

final class SemanticVersionTests: XCTestCase {
    func testParsesCommonTags() {
        XCTAssertEqual(SemanticVersion("v0.3.1")?.description, "0.3.1")
        XCTAssertEqual(SemanticVersion("0.3.1")?.description, "0.3.1")
        XCTAssertEqual(SemanticVersion("  V1.2 ")?.description, "1.2.0")
        XCTAssertEqual(SemanticVersion("2.0.0-beta.1")?.description, "2.0.0-beta.1")
        XCTAssertNil(SemanticVersion("latest"))
        XCTAssertNil(SemanticVersion("1.x.0"))
    }

    func testComparison() {
        XCTAssertLessThan(SemanticVersion("0.3.0")!, SemanticVersion("v0.3.1")!)
        XCTAssertLessThan(SemanticVersion("0.3.1")!, SemanticVersion("0.4")!)
        XCTAssertLessThan(SemanticVersion("0.9.9")!, SemanticVersion("1.0.0")!)
        XCTAssertLessThan(SemanticVersion("1.0.0-beta.1")!, SemanticVersion("1.0.0")!)
        XCTAssertLessThan(SemanticVersion("1.0.0-beta.1")!, SemanticVersion("1.0.0-beta.2")!)
        XCTAssertFalse(SemanticVersion("v0.3.1")! < SemanticVersion("0.3.1")!)
        XCTAssertFalse(SemanticVersion("0.3.0")! < SemanticVersion("0.3.0")!)
    }
}
