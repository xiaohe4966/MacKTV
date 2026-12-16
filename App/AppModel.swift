import Foundation
import AVFoundation
import AppKit
import Combine

/// 界面与音频模块之间的中枢对象。
@MainActor
final class AppModel: ObservableObject {
    let settings: AppSettings
    let engine: AudioEngineManager
    let player: MusicPlayer
    let devices: AudioDeviceManager
    let library = SongLibrary()

    /// 当前歌曲的歌词时间轴，没有配套 .lrc 时为 nil。
    @Published private(set) var lyrics: LyricsTimeline?

    @Published private(set) var microphoneStatus: AVAuthorizationStatus = .notDetermined

    /// 效果预设存储。初始化失败（磁盘不可写等）时降级为不可用并提示。
    private(set) var presetStore: EffectPresetStore?
    @Published var presetError: String?

    /// 录音：录下混合后的总输出
    let recorder: Recorder

    /// 以 requestAccess 的回调结果为准。
    /// AVCaptureDevice.authorizationStatus() 在进程内会缓存首次查询的结果，
    /// 授权前查过一次之后就一直返回旧值，不能用它判断当前是否已授权。
    private(set) var isMicAuthorized = false

    private var terminateObserver: NSObjectProtocol?

    init() {
        let settings = AppSettings()
        self.settings = settings

        let engine = AudioEngineManager()
        self.engine = engine

        let player = MusicPlayer(engine: engine)
        self.player = player

        self.devices = AudioDeviceManager()
        self.recorder = Recorder(outputNode: engine.recordingNode)

        engine.setVoiceGain(settings.voiceGain)
        engine.setBackingGain(settings.backingGain)
        engine.setMasterGain(settings.masterGain)
        engine.setMonitoring(settings.isMonitoring)
        engine.micAuthorizedProvider = { [weak self] in self?.isMicAuthorized ?? false }

        devices.onDeviceChanged = { [weak self] in
            guard let self else { return }
            self.engine.restart()
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.devices.restoreOriginalDefaults()
            }
        }

        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)

        do {
            presetStore = try EffectPresetStore()
        } catch {
            presetStore = nil
            presetError = "效果预设不可用：\(error.localizedDescription)"
        }
    }

    deinit {
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
    }

    // MARK: - 麦克风权限

    /// 申请麦克风权限。已决定过时不会重复弹窗，回调直接给出权威结果。
    func ensureMicrophoneAccess(startEngineWhenGranted: Bool = false) {
        let cached = AVCaptureDevice.authorizationStatus(for: .audio)
        microphoneStatus = cached

        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                self.isMicAuthorized = granted
                if granted {
                    self.microphoneStatus = .authorized
                } else {
                    self.microphoneStatus = cached == .notDetermined ? .denied : cached
                }
                if granted, startEngineWhenGranted || self.settings.isMonitoring {
                    self.engine.start()
                }
            }
        }
    }

    func startEngine() {
        ensureMicrophoneAccess(startEngineWhenGranted: true)
    }

    /// 载入一首歌曲，并尝试读取同目录同名的 .lrc 歌词。
    func loadSong(url: URL) {
        player.load(url: url)
        loadLyrics(for: url)
    }

    private func loadLyrics(for url: URL) {
        lyrics = nil
        let lrcURL = url.deletingPathExtension().appendingPathExtension("lrc")
        guard FileManager.default.fileExists(atPath: lrcURL.path) else { return }
        guard let lines = try? LyricsParser.parse(contentsOf: lrcURL), !lines.isEmpty else { return }
        lyrics = LyricsTimeline(lines: lines)
    }

    func requestMicrophoneAccess() {
        ensureMicrophoneAccess()
    }

    /// 仅在系统设置里改过权限后用来刷新显示。
    func refreshMicrophoneStatus() {
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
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
