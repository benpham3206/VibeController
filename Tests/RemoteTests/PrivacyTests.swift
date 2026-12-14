import XCTest
@testable import VibeController

final class PrivacyTests: XCTestCase {
    func testDeviceFilter() {
        for name in ["Siri Remote", "Apple TV Remote", "APPLE TV SIRI REMOTE"] {
            XCTAssertTrue(RemoteIdentity.matches(vendor: 76, product: name))
            XCTAssertFalse(RemoteIdentity.matches(vendor: nil, product: name))
            XCTAssertFalse(RemoteIdentity.matches(vendor: 1, product: name))
        }
        for name in [nil, "", "Magic Trackpad", "Apple Keyboard", "Remote", "Siri Remote Keyboard"] {
            XCTAssertFalse(RemoteIdentity.matches(vendor: 76, product: name))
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
