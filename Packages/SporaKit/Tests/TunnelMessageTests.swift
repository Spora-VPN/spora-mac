import XCTest
@testable import SporaKit

/// The app's questions to the tunnel provider.
final class TunnelMessageTests: XCTestCase {
    func testAnActivityRequestCarriesItsBars() {
        XCTAssertEqual(TunnelMessage.activityBars(TunnelMessage.activityRequest(bars: 132)), 132)
    }

    func testOtherMessagesAreNotActivityRequests() {
        XCTAssertNil(TunnelMessage.activityBars(Data()))
        XCTAssertNil(TunnelMessage.activityBars(Data("activity".utf8)))
        XCTAssertNil(TunnelMessage.activityBars(Data("activity -1".utf8)))
        XCTAssertNil(TunnelMessage.activityBars(Data([0xff, 0xfe])))
    }
}
