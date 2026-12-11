import XCTest

final class ThroneTests: XCTestCase {
    func testAppEnvironmentDerivation() {
        XCTAssertFalse(AppEnvironment.mainBundleIdentifier.isEmpty)
        XCTAssertTrue(AppEnvironment.tunnelBundleIdentifier.hasSuffix(".tunnel"))
        XCTAssertTrue(AppEnvironment.appGroupIdentifier.hasPrefix("group."))
    }
}
