import Foundation
import AVFAudio
import Combine

enum AudioEngineStatus: Equatable {
    case stopped
    case running
    case failed(String)

    var label: String {
        switch self {
        case .stopped: return "未启动"
        case .running: return "正在运行"
        case .failed(let message): return message
        }
    }
}

enum AudioEngineError: LocalizedError {
    case noOutputChannel
    case noInputChannel

    var errorDescription: String? {
        switch self {
        case .noOutputChannel:
            return "系统当前没有可用的音频输出设备，请检查系统声音设置。"
        case .noInputChannel:
            return "系统当前没有可用的音频输入设备（可能是设备未连接，或麦克风权限未授予），请检查设备与权限设置。"
        }
    }
}

/// AVAudioEngine 的封装：负责图的搭建、启动停止、音量与电平统计。
@MainActor
final class AudioEngineManager: ObservableObject {
    private let engine = AVAudioEngine()
    private let mixer = AudioMixer()
    private let levels = AudioLevelMonitor()

    /// 人声效果链，由本对象负责挂到引擎图上。
    let effects = VoiceEffects()

    /// 自研变调器：把限幅后的声音收进环形缓冲，移调后由源节点输出。
    private(set) var pitchProcessor: VoicePitchProcessor?
    private var pitchSourceNode: AVAudioNode?

    /// 录音用的中间节点：主混音器的输出经过它再送到硬件，
    /// 这样录音的 tap 与电平计量的 tap 可以分别装在两个节点上
    /// （同一节点的同一总线只能装一个 tap）。
    private let recordMixer = AVAudioMixerNode()


    private var isGraphConfigured = false
    private var isMicTapInstalled = false
    private var isOutputTapInstalled = false
    private var isBackingConnected = false
    private var isBackingAttached = false
    private var meterTimer: Timer?

    @Published private(set) var status: AudioEngineStatus = .stopped
    @Published private(set) var micLevel: Float = 0
    @Published private(set) var outputLevel: Float = 0
    @Published private(set) var micPeakDB: Float = -60
    @Published private(set) var outputPeakDB: Float = -60
    @Published private(set) var micPeakHoldDB: Float = -60
    @Published private(set) var outputPeakHoldDB: Float = -60
    @Published private(set) var isClipping = false
    @Published private(set) var inputFormatText = ""
    @Published private(set) var outputFormatText = ""

    /// 由上层注入：麦克风是否已授权。未授权时引擎不启动，
    /// 避免 CoreAudio 抢先弹权限框把权限状态搅乱。
    var micAuthorizedProvider: (() -> Bool)?

    init() {
        engine.attach(mixer.voiceMixer)
        engine.attach(mixer.backingMixer)
        engine.attach(recordMixer)
        for unit in effects.chain {
            engine.attach(unit)
        }
        mixer.masterMixer = engine.mainMixerNode
    }

    var isRunning: Bool { engine.isRunning }

    /// 引擎是否真的在渲染音频。设备异常时引擎可能"启动成功"却不出声，
    /// 此时播放器的 play() 会抛不可捕获的异常，调用方要靠这个标志避开发起播放。
    var isRendering: Bool { levels.hasReceivedData }

    // MARK: - 音量控制

    func setVoiceGain(_ value: Float) {
        mixer.voiceGain = value
        pitchProcessor?.gain = value
    }
    func setBackingGain(_ value: Float) { mixer.backingGain = value }
    func setMasterGain(_ value: Float) { mixer.masterGain = value }
    func setMonitoring(_ enabled: Bool) { mixer.setMonitoring(enabled) }

    // MARK: - 录音

    /// 录音用的节点（混合后的总输出，经录音节点送往硬件）。
    var recordingNode: AVAudioNode { recordMixer }

    // MARK: - 音准修正

    /// 音准修正的开关、调性与修正量。
    /// 放在引擎上而不是视图里，配置存取与界面才能保持同一份真相。
    @Published var isPitchCorrectionEnabled = false {
        didSet { applyPitchEnabled() }
    }

    @Published var pitchScale = MusicalScale() {
        didSet { pitchProcessor?.scale = pitchScale }
    }

    @Published var pitchCorrectionCents: Float = 0 {
        didSet { pitchProcessor?.maxCorrectionCents = pitchCorrectionCents }
    }

    private func applyPitchEnabled() {
        pitchProcessor?.isEnabled = isPitchCorrectionEnabled
        mixer.isPitchPathActive = isPitchCorrectionEnabled
        if isPitchCorrectionEnabled {
            pitchProcessor?.startDetection()
        } else {
            pitchProcessor?.stopDetection()
        }
    }

    // MARK: - 图与生命周期

    func start() {
        guard !engine.isRunning else { return }

        if let provider = micAuthorizedProvider, !provider() {
            status = .failed("需要麦克风权限，请先在「麦克风」区点击「请求麦克风权限」")
            return
        }

        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        let inputFormat = engine.inputNode.inputFormat(forBus: 0)

        guard outputFormat.channelCount > 0 else {
            fail(AudioEngineError.noOutputChannel)
            return
        }
        guard inputFormat.channelCount > 0 else {
            fail(AudioEngineError.noInputChannel)
            return
        }

        outputFormatText = Self.describe(outputFormat)
        inputFormatText = Self.describe(inputFormat)

        if !isGraphConfigured {
            // 效果链的每一段都必须显式指定格式：
            // 这些 AU 的默认输出是 44.1 kHz，而硬件是 48 kHz，
            // 让引擎自己推导会因采样率不一致导致 -10868 起不来。
            // 首段用立体声格式，引擎会在麦克风（单声道）后自动插入声道转换。
            engine.connect(engine.inputNode, to: effects.eq, format: outputFormat)
            var previous: AVAudioNode = effects.eq
            for unit in effects.chain.dropFirst() {
                engine.connect(previous, to: unit, format: outputFormat)
                previous = unit
            }
            engine.connect(previous, to: mixer.voiceMixer, format: outputFormat)
            engine.connect(mixer.voiceMixer, to: engine.mainMixerNode, format: outputFormat)
            engine.connect(mixer.backingMixer, to: engine.mainMixerNode, format: outputFormat)

            // 主混音器的输出改经录音节点再进硬件，给录音腾出独立的 tap 位置
            engine.disconnectNodeOutput(engine.mainMixerNode)
            engine.connect(engine.mainMixerNode, to: recordMixer, format: outputFormat)
            engine.connect(recordMixer, to: engine.outputNode, format: outputFormat)

            // 变调链：限幅器 tap → 环形缓冲 → 源节点 → 主混音器
            let processor = VoicePitchProcessor(sampleRate: outputFormat.sampleRate)
            let source = processor.makeSourceNode()
            engine.attach(source)
            processor.attachTo(node: effects.limiter)
            engine.connect(source, to: engine.mainMixerNode, format: outputFormat)
            pitchProcessor = processor
            pitchSourceNode = source
            processor.gain = mixer.voiceGain
            processor.scale = pitchScale
            processor.maxCorrectionCents = pitchCorrectionCents
            processor.isEnabled = isPitchCorrectionEnabled
            if isPitchCorrectionEnabled { processor.startDetection() }

            isGraphConfigured = true
        }

        installTaps()
        engine.mainMixerNode.outputVolume = mixer.masterGain

        engine.prepare()
        do {
            try engine.start()
            status = .running
            startMeterTimer()
        } catch {
            removeTaps()
            fail(error)
        }
    }

    func stop() {
        if engine.isRunning {
            engine.stop()
        }
        removeTaps()
        pitchProcessor?.detachFrom(node: effects.limiter)
        pitchProcessor?.stopDetection()
        stopMeterTimer()
        micLevel = 0
        outputLevel = 0
        micPeakDB = -60
        outputPeakDB = -60
        micPeakHoldDB = -60
        outputPeakHoldDB = -60
        isClipping = false
        status = .stopped
    }

    /// 设备变化后重建音频图：采样率与声道数都可能改变，旧连接必须拆掉重来。
    func restart() {
        let wasRunning = engine.isRunning
        if wasRunning {
            engine.stop()
            removeTaps()
            isGraphConfigured = false
            pitchProcessor?.detachFrom(node: effects.limiter)
            pitchProcessor?.stopDetection()
            engine.disconnectNodeOutput(engine.inputNode)
            for unit in effects.chain {
                engine.disconnectNodeOutput(unit)
            }
            engine.disconnectNodeOutput(mixer.voiceMixer)
            engine.disconnectNodeOutput(mixer.backingMixer)
            engine.disconnectNodeOutput(engine.mainMixerNode)
            engine.disconnectNodeOutput(recordMixer)
        } else {
            inputFormatText = ""
            outputFormatText = ""
        }
        guard wasRunning else { return }
        start()
    }

    /// 把伴奏播放器接入混音图。加载新文件时会被再次调用。
    func connectBacking(node: AVAudioPlayerNode, format: AVAudioFormat) {
        if !isBackingAttached {
            engine.attach(node)
            isBackingAttached = true
        }
        if isBackingConnected {
            engine.disconnectNodeOutput(node)
        }
        engine.connect(node, to: mixer.backingMixer, format: format)
        isBackingConnected = true
    }

    // MARK: - 电平统计

    private func installTaps() {
        if !isMicTapInstalled {
            engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [levels] buffer, _ in
                levels.processMic(buffer: buffer)
            }
            isMicTapInstalled = true
        }
        if !isOutputTapInstalled {
            engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [levels] buffer, _ in
                levels.processOutput(buffer: buffer)
            }
            isOutputTapInstalled = true
        }
    }

    private func removeTaps() {
        if isMicTapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            isMicTapInstalled = false
        }
        if isOutputTapInstalled {
            engine.mainMixerNode.removeTap(onBus: 0)
            isOutputTapInstalled = false
        }
    }

    private func startMeterTimer() {
        guard meterTimer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLevels() }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func refreshLevels() {
        let snapshot = levels.snapshot
        micLevel = Self.displayLevel(rms: snapshot.micRMS, previous: micLevel)
        outputLevel = Self.displayLevel(rms: snapshot.outputRMS, previous: outputLevel)
        micPeakDB = Self.decibels(peak: snapshot.micPeak)
        outputPeakDB = Self.decibels(peak: snapshot.outputPeak)
        // 峰值保持：留住最高点后缓慢回落，便于看清瞬时峰值
        micPeakHoldDB = max(micPeakDB, micPeakHoldDB - 0.4)
        outputPeakHoldDB = max(outputPeakDB, outputPeakHoldDB - 0.4)
        isClipping = snapshot.isClipping
    }

    /// 把 RMS 映射到 -60...0 dB 再归一化到 0...1，并做缓慢回落。
    private static func displayLevel(rms: Float, previous: Float) -> Float {
        guard rms > 0 else { return max(0, previous - 0.04) }
        let normalized = (decibels(rms: rms) + 60) / 60
        return max(min(1, normalized), previous - 0.06)
    }

    private static func decibels(rms: Float) -> Float {
        guard rms > 0 else { return -60 }
        return max(-60, 20 * log10(rms))
    }

    private static func decibels(peak: Float) -> Float {
        guard peak > 0 else { return -60 }
        return max(-60, 20 * log10(peak))
    }

    private func fail(_ error: Error) {
        status = .failed(error.localizedDescription)
    }

    private static func describe(_ format: AVAudioFormat) -> String {
        let rate = format.sampleRate > 0 ? String(format: "%.0f Hz", format.sampleRate) : "未知采样率"
        return "\(rate) / \(format.channelCount) 声道"
    }
}
