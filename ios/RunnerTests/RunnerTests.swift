import XCTest

final class RunnerTests: XCTestCase {
  func testHostBundleIdentifier() {
    XCTAssertEqual(Bundle.main.bundleIdentifier, "com.kiazzen.sayso")
  }
}
