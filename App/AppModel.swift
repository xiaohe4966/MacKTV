import Foundation
import AVFoundation
import Combine

/// 界面与音频模块之间的中枢对象。
@MainActor
final class AppModel: ObservableObject {
    let settings: AppSettings
    let engine: AudioEngineManager
    let player: MusicPlayer
    let devices: AudioDeviceManager

    @Published private(set) var microphoneStatus: AVAuthorizationStatus = .notDetermined

    init() {
        let settings = AppSettings()
        self.settings = settings

        let engine = AudioEngineManager()
        self.engine = engine

        let player = MusicPlayer(engine: engine)
        self.player = player

        self.devices = AudioDeviceManager()

        engine.setVoiceGain(settings.voiceGain)
        engine.setBackingGain(settings.backingGain)
        engine.setMasterGain(settings.masterGain)
        engine.setMonitoring(settings.isMonitoring)

        refreshMicrophoneStatus()
    }

    // MARK: - 麦克风权限

    func refreshMicrophoneStatus() {
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    }

    func requestMicrophoneAccess() {
        guard microphoneStatus == .notDetermined else {
            refreshMicrophoneStatus()
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
            Task { @MainActor in self?.refreshMicrophoneStatus() }
        }
    }

    var microphoneStatusText: String {
        switch microphoneStatus {
        case .authorized: return "已授权"
        case .denied: return "已拒绝，请在系统设置中开启"
        case .restricted: return "受系统限制，无法使用"
        case .notDetermined: return "尚未授权"
        @unknown default: return "未知状态"
        }
    }
}
