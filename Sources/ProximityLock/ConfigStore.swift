import Foundation
import ProximityCore

final class ConfigStore {
    private let defaults: UserDefaults
    private let storageKey = "com.proximitylock.mac.config.v1"
    private let onboardingKey = "com.proximitylock.mac.onboardingCompleted.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasCompletedOnboarding: Bool {
        get { defaults.bool(forKey: onboardingKey) }
        set { defaults.set(newValue, forKey: onboardingKey) }
    }

    func load() -> ProximityConfig {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(ProximityConfig.self, from: data) else {
            return ProximityConfig()
        }
        return decoded.sanitized()
    }

    func save(_ config: ProximityConfig) {
        let sanitized = config.sanitized()
        if let data = try? JSONEncoder().encode(sanitized) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
