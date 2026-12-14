import XCTest
@testable import VibeController

final class PrivacyTests: XCTestCase {
    func testDeviceFilter() {
        for name in ["Siri Remote", "Apple TV Remote", "APPLE TV SIRI REMOTE"] {
            XCTAssertTrue(RemoteIdentity.matches(vendor: 76, productID: nil, product: name))
            XCTAssertFalse(RemoteIdentity.matches(vendor: nil, productID: nil, product: name))
            XCTAssertFalse(RemoteIdentity.matches(vendor: 1, productID: nil, product: name))
        }
        XCTAssertTrue(RemoteIdentity.matches(vendor: 76, productID: 0x0315, product: "DJ7JFR082330"))
        XCTAssertFalse(RemoteIdentity.matches(vendor: 0x05AC, productID: 0x0315, product: "DJ7JFR082330"))
        XCTAssertFalse(RemoteIdentity.matches(vendor: 76, productID: 0x0265, product: "DJ7JFR082330"))
        for name in [nil, "", "Magic Trackpad", "Apple Keyboard", "Remote", "Siri Remote Keyboard"] {
            XCTAssertFalse(RemoteIdentity.matches(vendor: 76, productID: nil, product: name))
        }
    }

    func testOldMacrosStayInactive() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(try JSONEncoder().encode(["select": ButtonMapping.preset(.radialOverlay)]),
                     forKey: "longPressMappingsV1")
        XCTAssertEqual(ConfigurationStore(defaults: defaults).load().longPressMappings[.select]?.kind, ButtonActionKind.none)
        XCTAssertThrowsError(try JSONDecoder().decode(ButtonMapping.self, from: Data(#"{"kind":"runScript","scriptPath":"ignored"}"#.utf8)))
    }
}
