import Foundation

final class ConfigurationStore {
    private enum Keys {
        static let mappings = "buttonMappings"
        static let mappingsV2 = "buttonMappingsV2"
        static let longMappingsV1 = "longPressMappingsV1"
        static let longPressDuration = "longPressDuration"
        static let ringBehavior = "ringBehavior"
        static let cursorScale = "cursorScale"
        static let scrollScale = "scrollScale"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> AppConfiguration {
        var configuration = AppConfiguration.default

        // The defaults are saved at the end and never before, because a save writes every setting.
        let isNew = defaults.data(forKey: Keys.mappingsV2) == nil
        if let data = defaults.data(forKey: Keys.mappingsV2) {
            configuration.buttonMappings.merge(readable(data, from: Keys.mappingsV2)) { $1 }
        } else if let rawMappings = defaults.dictionary(forKey: Keys.mappings) as? [String: String] {
            for (buttonKey, actionValue) in rawMappings {
                guard let button = RemoteButton(rawValue: buttonKey),
                      let action = legacyActionKind(for: actionValue) else {
                    continue
                }
                configuration.buttonMappings[button] = action == .radialOverlay ? ButtonMapping.none : .preset(action)
            }
        }

        if let data = defaults.data(forKey: Keys.longMappingsV1) {
            configuration.longPressMappings.merge(readable(data, from: Keys.longMappingsV1)) { $1 }
        }

        if let cursorScale = defaults.object(forKey: Keys.cursorScale) as? Double {
            configuration.cursorScale = CGFloat(cursorScale)
        }

        if let scrollScale = defaults.object(forKey: Keys.scrollScale) as? Double {
            configuration.scrollScale = CGFloat(scrollScale)
        }

        if let longPressDuration = defaults.object(forKey: Keys.longPressDuration) as? Double {
            configuration.longPressDuration = longPressDuration
        }

        if let rawRingBehavior = defaults.string(forKey: Keys.ringBehavior),
           let ringBehavior = RingBehavior(rawValue: rawRingBehavior) {
            configuration.ringBehavior = ringBehavior
        }

        if isNew { save(configuration) }
        return configuration
    }

    /// Reads each button by itself, so that one with an action from another version costs no other button.
    /// What cannot be read is kept as it was under a second name, because the next save writes over it.
    private func readable(_ data: Data, from key: String) -> [RemoteButton: ButtonMapping] {
        let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        var mappings: [RemoteButton: ButtonMapping] = [:]
        for (buttonKey, value) in saved ?? [:] {
            guard let button = RemoteButton(rawValue: buttonKey),
                  JSONSerialization.isValidJSONObject(value),
                  let one = try? JSONSerialization.data(withJSONObject: value),
                  let mapping = try? JSONDecoder().decode(ButtonMapping.self, from: one) else {
                continue
            }
            mappings[button] = mapping.kind == .radialOverlay ? ButtonMapping.none : mapping
        }
        if mappings.count != saved?.count {
            defaults.set(data, forKey: key + ".unread")
        }
        return mappings
    }

    func save(_ configuration: AppConfiguration) {
        let serializedMappings = configuration.buttonMappings.reduce(into: [String: ButtonMapping]()) { partialResult, entry in
            partialResult[entry.key.rawValue] = entry.value
        }
        if let data = try? JSONEncoder().encode(serializedMappings) {
            defaults.set(data, forKey: Keys.mappingsV2)
        }
        let serializedLongMappings = configuration.longPressMappings.reduce(into: [String: ButtonMapping]()) { partialResult, entry in
            partialResult[entry.key.rawValue] = entry.value
        }
        if let data = try? JSONEncoder().encode(serializedLongMappings) {
            defaults.set(data, forKey: Keys.longMappingsV1)
        }
        defaults.set(configuration.longPressDuration, forKey: Keys.longPressDuration)
        defaults.set(configuration.ringBehavior.rawValue, forKey: Keys.ringBehavior)
        defaults.set(Double(configuration.cursorScale), forKey: Keys.cursorScale)
        defaults.set(Double(configuration.scrollScale), forKey: Keys.scrollScale)
    }

    private func legacyActionKind(for rawValue: String) -> ButtonActionKind? {
        switch rawValue {
        case "None":
            return ButtonActionKind.none
        case "Left Click":
            return .leftClick
        case "Right Click":
            return .rightClick
        case "Mission Control":
            return .missionControl
        case "Space":
            return .space
        case "Escape":
            return .escape
        case "Command+Shift+D":
            return .commandShiftD
        case "Play/Pause":
            return .playPause
        case "Volume Up":
            return .volumeUp
        case "Volume Down":
            return .volumeDown
        default:
            return nil
        }
    }
}
