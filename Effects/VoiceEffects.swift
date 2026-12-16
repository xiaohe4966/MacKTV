import Foundation
import AVFAudio
import AudioToolbox
import Combine

/// Apple Dynamics Processor 的组件描述，供压缩器 / 噪声门 / 限幅三个实例复用。
private let dynamicsProcessorDescription = AudioComponentDescription(
    componentType: kAudioUnitType_Effect,
    componentSubType: kAudioUnitSubType_DynamicsProcessor,
    componentManufacturer: kAudioUnitManufacturer_Apple,
    componentFlags: 0,
    componentFlagsMask: 0
)

/// 人声效果链：EQ → 压缩 → 噪声门 → 混响 → 回声 → 变调 → 限幅保护。
///
/// 全部使用系统原生 Audio Unit（macOS 10.10+），不引入任何第三方插件：
/// - EQ：AVAudioUnitEQ（三段：低架、中频、高架）
/// - 压缩 + 噪声门 + 限幅：Apple Dynamics Processor（kAudioUnitSubType_DynamicsProcessor）
///   该单元没有独立的"压缩比"输入，压缩强度由「阈值 + 余量」决定，比值由系统自动推导
/// - 混响：AVAudioUnitReverb
/// - 回声：AVAudioUnitDelay
/// - 变调：AVAudioUnitTimePitch
@MainActor
final class VoiceEffects: ObservableObject {
    // MARK: - 单元

    let eq = AVAudioUnitEQ(numberOfBands: 3)
    let compressor = AVAudioUnitEffect(audioComponentDescription: dynamicsProcessorDescription)
    let gate = AVAudioUnitEffect(audioComponentDescription: dynamicsProcessorDescription)
    let reverb = AVAudioUnitReverb()
    let delay = AVAudioUnitDelay()
    let limiter = AVAudioUnitEffect(audioComponentDescription: dynamicsProcessorDescription)

    /// 按信号流顺序排列，供引擎连接。
    ///
    /// 这里刻意不使用 `AVAudioUnitTimePitch`：实测在 macOS 26.5 上，只要麦克风在同一条
    /// 音频链里，引擎初始化输入链时必定触发断言崩溃
    /// （`required condition is false: false == isInputConnToConverter`），
    /// 该单元只在文件/播放器作为信号源时正常。变调改由自研的原生移调器实现。
    var chain: [AVAudioNode] { [eq, compressor, gate, reverb, delay, limiter] }

    private lazy var compressorBinder = ParameterBinder(compressor)
    private lazy var gateBinder = ParameterBinder(gate)
    private lazy var limiterBinder = ParameterBinder(limiter)
    private lazy var reverbBinder = ParameterBinder(reverb)

    // MARK: - EQ

    @Published var eqEnabled = false { didSet { applyEQ() } }
    @Published var lowGain: Float = 0 { didSet { applyEQ() } }
    @Published var midGain: Float = 0 { didSet { applyEQ() } }
    @Published var highGain: Float = 0 { didSet { applyEQ() } }

    // MARK: - 压缩器

    @Published var compressorEnabled = false { didSet { applyCompressor() } }
    @Published var threshold: Float = -20 { didSet { applyCompressor() } }
    /// 压缩余量（dB）。越小压缩越强，0.1 接近硬压缩。
    @Published var headroom: Float = 12 { didSet { applyCompressor() } }
    @Published var attack: Float = 0.01 { didSet { applyCompressor() } }
    @Published var release: Float = 0.12 { didSet { applyCompressor() } }
    /// 补偿增益（dB）
    @Published var makeupGain: Float = 0 { didSet { applyCompressor() } }

    // MARK: - 噪声门（向下扩展器）

    @Published var gateEnabled = false { didSet { applyGate() } }
    @Published var gateThreshold: Float = -55 { didSet { applyGate() } }
    @Published var gateRatio: Float = 2 { didSet { applyGate() } }

    // MARK: - 混响

    @Published var reverbEnabled = false { didSet { applyReverb() } }
    /// 湿干比 0...1
    @Published var reverbMix: Float = 0.2 { didSet { applyReverb() } }
    /// 空间大小 0...1（0 = 小房间，1 = 大厅）
    @Published var reverbSize: Float = 0.5 { didSet { applyReverb() } }
    /// 预延迟（秒），上限 30 ms
    @Published var reverbPredelay: Float = 0.02 { didSet { applyReverb() } }

    // MARK: - 回声

    @Published var delayEnabled = false { didSet { applyDelay() } }
    @Published var delayTime: Float = 0.25 { didSet { applyDelay() } }
    @Published var delayFeedback: Float = 0.3 { didSet { applyDelay() } }
    @Published var delayMix: Float = 0.2 { didSet { applyDelay() } }

    // MARK: - 变调

    @Published var pitchEnabled = false { didSet { applyPitch() } }
    /// 音高偏移（音分，-1200...1200）
    @Published var pitchCents: Float = 0 { didSet { applyPitch() } }
    /// 播放速率倍率
    @Published var pitchRate: Float = 1 { didSet { applyPitch() } }

    /// 实际生效的移调量（音分）。原生移调器接入前先按设置值透传。
    private(set) var appliedPitchCents: Float = 0

    // MARK: - 初始化

    init() {
        eq.bands[0].filterType = .lowShelf
        eq.bands[0].frequency = 200
        eq.bands[1].filterType = .parametric
        eq.bands[1].frequency = 1000
        eq.bands[1].bandwidth = 1
        eq.bands[2].filterType = .highShelf
        eq.bands[2].frequency = 4000

        applyAll()
    }

    /// 把全部参数推给各个单元（初始化与预设载入后调用）。
    func applyAll() {
        applyEQ()
        applyCompressor()
        applyGate()
        applyReverb()
        applyDelay()
        applyPitch()
        applyLimiter()
    }

    // MARK: - 应用到单元

    private func applyEQ() {
        eq.bands[0].gain = lowGain
        eq.bands[1].gain = midGain
        eq.bands[2].gain = highGain
        for band in eq.bands {
            band.bypass = !eqEnabled
        }
    }

    private func applyCompressor() {
        compressor.auAudioUnit.shouldBypassEffect = !compressorEnabled
        compressorBinder.set("0", threshold)
        compressorBinder.set("1", headroom)
        compressorBinder.set("4", attack)
        compressorBinder.set("5", release)
        compressorBinder.set("6", makeupGain)
        // 扩展器交给独立的噪声门单元处理
        compressorBinder.set("2", 1)
        compressorBinder.set("3", -120)
    }

    private func applyGate() {
        gate.auAudioUnit.shouldBypassEffect = !gateEnabled
        gateBinder.set("2", gateRatio)
        gateBinder.set("3", gateThreshold)
        // 噪声门单元只做向下扩展，不做压缩
        gateBinder.set("0", 20)
        gateBinder.set("1", 40)
        gateBinder.set("4", 0.001)
        gateBinder.set("5", 0.05)
        gateBinder.set("6", 0)
    }

    private func applyReverb() {
        reverb.wetDryMix = reverbEnabled ? reverbMix : 0
        reverbBinder.set("1", reverbSize * 100)
        reverbBinder.set("4", min(0.03, max(0.001, reverbPredelay)))
    }

    private func applyDelay() {
        delay.delayTime = Double(delayTime)
        delay.feedback = delayFeedback * 100
        delay.wetDryMix = delayEnabled ? delayMix : 0
    }

    private func applyPitch() {
        appliedPitchCents = pitchEnabled ? pitchCents : 0
    }

    /// 限幅保护始终开启：阈值 -3 dB、余量压到最小、极快攻击，防止效果叠加后削波。
    private func applyLimiter() {
        limiter.auAudioUnit.shouldBypassEffect = false
        limiterBinder.set("0", -3)
        limiterBinder.set("1", 0.1)
        limiterBinder.set("2", 1)
        limiterBinder.set("3", -120)
        limiterBinder.set("4", 0.001)
        limiterBinder.set("5", 0.05)
        limiterBinder.set("6", 0)
    }

    // MARK: - 预设互转

    enum ParameterKey: String, CaseIterable {
        case eqEnabled, lowGain, midGain, highGain
        case compressorEnabled, threshold, headroom, attack, release, makeupGain
        case gateEnabled, gateThreshold, gateRatio
        case reverbEnabled, reverbMix, reverbSize, reverbPredelay
        case delayEnabled, delayTime, delayFeedback, delayMix
        case pitchEnabled, pitchCents, pitchRate
    }

    var presetParameters: [String: Float] {
        var values: [String: Float] = [:]
        values[ParameterKey.eqEnabled.rawValue] = eqEnabled ? 1 : 0
        values[ParameterKey.lowGain.rawValue] = lowGain
        values[ParameterKey.midGain.rawValue] = midGain
        values[ParameterKey.highGain.rawValue] = highGain
        values[ParameterKey.compressorEnabled.rawValue] = compressorEnabled ? 1 : 0
        values[ParameterKey.threshold.rawValue] = threshold
        values[ParameterKey.headroom.rawValue] = headroom
        values[ParameterKey.attack.rawValue] = attack
        values[ParameterKey.release.rawValue] = release
        values[ParameterKey.makeupGain.rawValue] = makeupGain
        values[ParameterKey.gateEnabled.rawValue] = gateEnabled ? 1 : 0
        values[ParameterKey.gateThreshold.rawValue] = gateThreshold
        values[ParameterKey.gateRatio.rawValue] = gateRatio
        values[ParameterKey.reverbEnabled.rawValue] = reverbEnabled ? 1 : 0
        values[ParameterKey.reverbMix.rawValue] = reverbMix
        values[ParameterKey.reverbSize.rawValue] = reverbSize
        values[ParameterKey.reverbPredelay.rawValue] = reverbPredelay
        values[ParameterKey.delayEnabled.rawValue] = delayEnabled ? 1 : 0
        values[ParameterKey.delayTime.rawValue] = delayTime
        values[ParameterKey.delayFeedback.rawValue] = delayFeedback
        values[ParameterKey.delayMix.rawValue] = delayMix
        values[ParameterKey.pitchEnabled.rawValue] = pitchEnabled ? 1 : 0
        values[ParameterKey.pitchCents.rawValue] = pitchCents
        values[ParameterKey.pitchRate.rawValue] = pitchRate
        return values
    }

    func apply(presetParameters values: [String: Float]) {
        func flag(_ key: ParameterKey) -> Bool { (values[key.rawValue] ?? 0) > 0.5 }
        func number(_ key: ParameterKey, _ fallback: Float) -> Float { values[key.rawValue] ?? fallback }

        eqEnabled = flag(.eqEnabled)
        lowGain = number(.lowGain, lowGain)
        midGain = number(.midGain, midGain)
        highGain = number(.highGain, highGain)

        compressorEnabled = flag(.compressorEnabled)
        threshold = number(.threshold, threshold)
        headroom = number(.headroom, headroom)
        attack = number(.attack, attack)
        release = number(.release, release)
        makeupGain = number(.makeupGain, makeupGain)

        gateEnabled = flag(.gateEnabled)
        gateThreshold = number(.gateThreshold, gateThreshold)
        gateRatio = number(.gateRatio, gateRatio)

        reverbEnabled = flag(.reverbEnabled)
        reverbMix = number(.reverbMix, reverbMix)
        reverbSize = number(.reverbSize, reverbSize)
        reverbPredelay = number(.reverbPredelay, reverbPredelay)

        delayEnabled = flag(.delayEnabled)
        delayTime = number(.delayTime, delayTime)
        delayFeedback = number(.delayFeedback, delayFeedback)
        delayMix = number(.delayMix, delayMix)

        pitchEnabled = flag(.pitchEnabled)
        pitchCents = number(.pitchCents, pitchCents)
        pitchRate = number(.pitchRate, pitchRate)
    }
}

/// 按标识定位并缓存 AUParameter，避免每次调参都遍历参数树。
private final class ParameterBinder {
    private let unit: AVAudioUnit
    private var cache: [String: AUParameter] = [:]

    init(_ unit: AVAudioUnit) {
        self.unit = unit
    }

    func set(_ identifier: String, _ value: Float) {
        if let cached = cache[identifier] {
            cached.value = value
            return
        }
        guard let tree = unit.auAudioUnit.parameterTree,
              let parameter = tree.allParameters.first(where: { $0.identifier == identifier }) else { return }
        cache[identifier] = parameter
        parameter.value = value
    }
}
