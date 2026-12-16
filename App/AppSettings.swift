import Foundation
import Combine

/// 用户可调参数，用 UserDefaults 持久化。
@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let voiceGain = "settings.voiceGain"
        static let backingGain = "settings.backingGain"
        static let masterGain = "settings.masterGain"
        static let monitoring = "settings.monitoring"
    }

    private let defaults: UserDefaults

    @Published var voiceGain: Float {
        didSet { defaults.set(Double(voiceGain), forKey: Key.voiceGain) }
    }

    @Published var backingGain: Float {
        didSet { defaults.set(Double(backingGain), forKey: Key.backingGain) }
    }

    @Published var masterGain: Float {
        didSet { defaults.set(Double(masterGain), forKey: Key.masterGain) }
    }

    @Published var isMonitoring: Bool {
        didSet { defaults.set(isMonitoring, forKey: Key.monitoring) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        voiceGain = (defaults.object(forKey: Key.voiceGain) as? Double).map { Float($0) } ?? 0.8
        backingGain = (defaults.object(forKey: Key.backingGain) as? Double).map { Float($0) } ?? 0.8
        masterGain = (defaults.object(forKey: Key.masterGain) as? Double).map { Float($0) } ?? 0.7
        isMonitoring = defaults.bool(forKey: Key.monitoring)
    }
}
