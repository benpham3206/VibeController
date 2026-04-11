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
        static let radialLabels = "radialLabelsV1"
        static let radialOverlaySize = "radialOverlaySizeV1"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> AppConfiguration {
        var configuration = AppConfiguration.default

        if let mappingData = defaults.data(forKey: Keys.mappingsV2),
           let decodedMappings = try? JSONDecoder().decode([String: ButtonMapping].self, from: mappingData) {
            for (buttonKey, mapping) in decodedMappings {
                guard let button = RemoteButton(rawValue: buttonKey) else {
                    continue
                }
                configuration.buttonMappings[button] = mapping
            }
        } else if let rawMappings = defaults.dictionary(forKey: Keys.mappings) as? [String: String] {
            var migratedMappings: [RemoteButton: ButtonMapping] = [:]
            for (buttonKey, actionValue) in rawMappings {
                guard let button = RemoteButton(rawValue: buttonKey),
                      let action = legacyActionKind(for: actionValue) else {
                    continue
                }
                migratedMappings[button] = .preset(action)
            }
            if !migratedMappings.isEmpty {
                for (button, mapping) in migratedMappings {
                    configuration.buttonMappings[button] = mapping
                }
                save(configuration)
            }
        } else {
            save(configuration)
            return configuration
        }

        if let longMappingData = defaults.data(forKey: Keys.longMappingsV1),
           let decodedLongMappings = try? JSONDecoder().decode([String: ButtonMapping].self, from: longMappingData) {
            for (buttonKey, mapping) in decodedLongMappings {
                guard let button = RemoteButton(rawValue: buttonKey) else {
                    continue
                }
                configuration.longPressMappings[button] = mapping
            }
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

        if let radialData = defaults.data(forKey: Keys.radialLabels),
           let radialLabels = try? JSONDecoder().decode(RadialLabels.self, from: radialData) {
            configuration.radialLabels = radialLabels
        }

        if let radialSize = defaults.object(forKey: Keys.radialOverlaySize) as? Double {
            let clamped = min(
                max(radialSize, Double(AppConfiguration.minimumRadialOverlaySize)),
                Double(AppConfiguration.maximumRadialOverlaySize)
            )
            configuration.radialOverlaySize = CGFloat(clamped)
        }

        return configuration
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
        if let radialData = try? JSONEncoder().encode(configuration.radialLabels) {
            defaults.set(radialData, forKey: Keys.radialLabels)
        }
        defaults.set(Double(configuration.radialOverlaySize), forKey: Keys.radialOverlaySize)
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
