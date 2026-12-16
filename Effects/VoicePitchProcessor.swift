import Foundation
import AVFAudio

/// 渲染线程专用的核心：环形缓冲 + 移调器。
///
/// 单独成类是为了避开 actor 隔离——这些状态由音频渲染线程读写，
/// 不能带 `@MainActor`。类内不做堆分配，环形缓冲与块缓冲都在初始化时预分配。
final class VoicePitchCore {
    /// 环形缓冲：tap 写入，源节点读取
    private let ringCapacity: Int
    private var ring: [Float]
    private var ringWriteIndex = 0
    private var ringWritten = 0
    private var readPosition = 0

    /// 目标滞后量（样本），用来吸收 tap 与源节点之间的块大小差异
    private let targetLag: Int

    private let shifter: PitchShifter
    private var blockInput: [Float]
    private var blockOutput: [Float]

    private let lock = NSLock()
    private var latestLevel: Float = 0

    var level: Float {
        lock.lock()
        defer { lock.unlock() }
        return latestLevel
    }

    init(sampleRate: Double, blockSize: Int = 512) {
        ringCapacity = 1 << 15
        ring = [Float](repeating: 0, count: ringCapacity)
        targetLag = 1 << 12
        shifter = PitchShifter(sampleRate: sampleRate)
        blockInput = [Float](repeating: 0, count: blockSize)
        blockOutput = [Float](repeating: 0, count: blockSize)
    }

    /// 移调倍率（音分换算后的倍率）
    var pitchRatio: Float {
        get { shifter.pitchRatio }
        set { shifter.pitchRatio = newValue }
    }

    /// 写入 tap 送来的采样（渲染线程，只做拷贝）。
    func consume(buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frames > 0, channelCount > 0 else { return }

        var sum: Float = 0
        for frame in 0..<frames {
            var mono: Float = 0
            for channel in 0..<channelCount {
                mono += channels[channel][frame]
            }
            mono /= Float(channelCount)
            sum += mono * mono
            ring[ringWriteIndex % ringCapacity] = mono
            ringWriteIndex += 1
            ringWritten += 1
        }
        let rms = (sum / Float(frames)).squareRoot()
        lock.lock()
        latestLevel = rms
        lock.unlock()
    }

    /// 从环形缓冲取一段最近的单声道样本（主线程检测用）。
    func recentSamples(count: Int) -> [Float] {
        var samples = [Float](repeating: 0, count: count)
        guard ringWritten > count else { return samples }
        for index in 0..<count {
            let position = ringWritten - count + index
            samples[index] = ring[position % ringCapacity]
        }
        return samples
    }

    /// 渲染变调后的声音（渲染线程）。
    func render(frames: Int, into buffers: UnsafeMutableAudioBufferListPointer, gain: Float) {
        guard frames > 0 else { return }
        let blockSize = blockInput.count
        var position = 0
        while position < frames {
            let chunk = min(blockSize, frames - position)
            fillInput(count: chunk)
            blockInput.withUnsafeBufferPointer { source in
                blockOutput.withUnsafeMutableBufferPointer { destination in
                    shifter.process(input: source, output: destination)
                }
            }
            for frame in 0..<chunk {
                let value = blockOutput[frame] * gain
                for buffer in buffers {
                    guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let capacity = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                    if position + frame < capacity {
                        data[position + frame] = value
                    }
                }
            }
            position += chunk
        }
    }

    /// 从环形缓冲取一段单声道样本；数据不足时补零。
    private func fillInput(count: Int) {
        for index in 0..<count {
            if readPosition < ringWritten {
                blockInput[index] = ring[readPosition % ringCapacity]
                readPosition += 1
            } else {
                blockInput[index] = 0
            }
        }
        // 落后太多（tap 与源节点的块大小不一致）时重新对齐，避免延迟不断累积
        if ringWritten - readPosition > targetLag * 2 {
            readPosition = max(0, ringWritten - targetLag)
        }
    }

    func reset() {
        for index in 0..<ring.count { ring[index] = 0 }
        for index in 0..<blockInput.count { blockInput[index] = 0 }
        for index in 0..<blockOutput.count { blockOutput[index] = 0 }
        ringWriteIndex = 0
        ringWritten = 0
        readPosition = 0
        lock.lock()
        latestLevel = 0
        lock.unlock()
    }
}

/// 人声变调处理：把上游节点的信号收进环形缓冲，经自研移调器处理后由 AVAudioSourceNode 输出。
///
/// 音频图里的位置：
/// ```
/// ... → limiter ──→ voiceMixer ──→ mainMixer            直连路径（启用变调时静音）
///           └──tap──→ 环形缓冲 ──→ 源节点 ──→ mainMixer   变调后的声音
/// ```
///
/// 直连路径保留连接是为了让上游持续被引擎拉取（否则 tap 拿不到数据），
/// 变调开启时把 voiceMixer 的输出增益压到 0，避免两路声音叠加。
@MainActor
final class VoicePitchProcessor {
    private let core: VoicePitchCore
    private let detector: PitchDetector
    private var corrector = PitchCorrector()

    private let lock = NSLock()
    private var detectedFrequency: Double = 0
    private var appliedCents: Float = 0

    private var detectionTimer: Timer?

    var detectedPitch: Double {
        lock.lock()
        defer { lock.unlock() }
        return detectedFrequency
    }

    var currentCorrectionCents: Float {
        lock.lock()
        defer { lock.unlock() }
        return appliedCents
    }

    var scale: MusicalScale {
        get { corrector.scale }
        set { corrector.scale = newValue }
    }

    var maxCorrectionCents: Float {
        get { corrector.maxCorrectionCents }
        set {
            corrector.maxCorrectionCents = newValue
            updateRatio()
        }
    }

    var isEnabled = false {
        didSet { updateRatio() }
    }

    /// 变调后声音的增益（对应界面上的"人声音量"）。
    /// 变调开启时直连路径被静音，增益要作用在源节点这一路上。
    var gain: Float = 1

    init(sampleRate: Double) {
        core = VoicePitchCore(sampleRate: sampleRate)
        detector = PitchDetector(sampleRate: sampleRate)
    }

    // MARK: - 图接入

    /// 在上游节点上装 tap，把信号写进环形缓冲。
    func attachTo(node: AVAudioNode) {
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { [core] buffer, _ in
            core.consume(buffer: buffer)
        }
    }

    /// 移除 tap，便于引擎重启后重新安装。
    func detachFrom(node: AVAudioNode) {
        node.removeTap(onBus: 0)
        core.reset()
    }

    /// 创建输出源节点：渲染时从环形缓冲取数据、做移调后输出。
    func makeSourceNode() -> AVAudioNode {
        let core = self.core
        let gainProvider = { [weak self] in self?.gain ?? 1 }
        return AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            core.render(frames: Int(frameCount), into: buffers, gain: gainProvider())
            return noErr
        }
    }

    // MARK: - 基频检测

    /// 启动基频检测循环（主线程定时器）。
    func startDetection() {
        guard detectionTimer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.detectPitch()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        detectionTimer = timer
    }

    func stopDetection() {
        detectionTimer?.invalidate()
        detectionTimer = nil
    }

    private func detectPitch() {
        guard isEnabled else { return }
        let samples = core.recentSamples(count: 2048)
        guard let detected = detector.detect(samples: samples) else { return }

        let cents = corrector.correctionCents(
            frequency: detected.frequency,
            confidence: detected.confidence,
            level: core.level
        )
        lock.lock()
        detectedFrequency = detected.frequency
        appliedCents = cents
        lock.unlock()
        updateRatio()
    }

    /// 把修正量换算成移调倍率交给移调器。
    private func updateRatio() {
        let cents = isEnabled ? currentCorrectionCents : 0
        core.pitchRatio = Float(Foundation.pow(2.0, Double(cents) / 1200.0))
    }
}
