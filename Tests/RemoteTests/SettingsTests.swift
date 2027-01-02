import XCTest
@testable import VibeController

final class SettingsTests: XCTestCase {
    /// Loads what an older or newer version left behind. Nothing that can be read may be lost, in the app or on the disk.
    func testOneUnreadableSettingCostsNoOther() throws {
        let clicks = "buttonMappingsV2", holds = "longPressMappingsV1"
        let script = Data(#"{"tv":{"kind":"runScript","scriptPath":"/tmp/x.sh"},"menu":{"kind":"escape"}}"#.utf8)
        let cases: [(name: String, key: String, left: Any, menu: ButtonActionKind)] = [
            ("a click that ran a script", clicks, script, .escape),
            ("a hold that ran a script", holds, script, .escape),
            ("a list that is no list", clicks, Data("broken".utf8), AppConfiguration.default.buttonMappings[.menu]!.kind),
            ("the oldest format", "buttonMappings", ["menu": "Escape", "tv": "Gone"], .escape),
        ]
        for (name, key, left, menu) in cases {
            // A path keeps these settings in the temporary folder and out of ~/Library/Preferences.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let defaults = try XCTUnwrap(UserDefaults(suiteName: folder.appendingPathComponent("settings").path))
            defaults.set(left, forKey: key)
            defaults.set(1500.0, forKey: "cursorScale")
            defaults.set(0.8, forKey: "longPressDuration")

            let store = ConfigurationStore(defaults: defaults)
            let kept = store.load()
            let mappings = key == holds ? kept.longPressMappings : kept.buttonMappings
            XCTAssertEqual(mappings[.menu]?.kind, menu, name)
            XCTAssertEqual(kept.cursorScale, 1500, name)
            XCTAssertEqual(defaults.double(forKey: "cursorScale"), 1500, "\(name), on the disk")
            XCTAssertEqual(kept.longPressDuration, 0.8, name)

            // What could not be read is still there after the next save, for whoever goes back.
            store.save(kept)
            if let unread = left as? Data { XCTAssertEqual(defaults.data(forKey: key + ".unread"), unread, name) }
            XCTAssertEqual(store.load().cursorScale, 1500, "\(name), after a save")
        }
    }
}
