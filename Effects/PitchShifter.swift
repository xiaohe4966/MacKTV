import Foundation

/// 原生实时移调器：WSOLA 时间伸缩 + 线性重采样。
///
/// 为什么不用 `AVAudioUnitTimePitch`：实测在 macOS 26.5 上，只要麦克风与它处在同一条
/// 音频链里，AVAudioEngine 初始化输入链时必定触发断言崩溃，该单元只在文件源时可用。
///
/// 速率关系（α = 音高倍率，1.0 表示不移调）：
/// - WSOLA 的分析跳距取 `hop / α`：每输入一个样本，WSOLA 产出 **α** 个样本（时长 ×α，音高不变）
/// - 重采样按步长 **α** 读取 WSOLA 输出：每个最终输出消耗 α 个 WSOLA 样本（时长 ÷α，音高 ×α）
/// - 两者相抵：**输出与输入等长，音高变为 α 倍**
///
/// 全部缓冲在初始化时预分配，`process` 内不做任何堆分配，可直接在音频渲染线程调用。
final class PitchShifter {
    /// 音高倍率，1.0 表示不移调。有效范围 0.5 ~ 2.0
    var pitchRatio: Float = 1.0 {
        didSet { pitchRatio = min(2.0, max(0.5, pitchRatio)) }
    }

    private let frameSize: Int
    private let hop: Int
    private let searchRange: Int
    private let historySize: Int
    private let fifoSize: Int
    private let window: [Float]

    private var history: [Float]
    private var historyWritten = 0

    private var fifo: [Float]
    private var fifoWritten = 0
    private var readPosition: Double = 0

    private var accumulator: [Float]
    private var accumulatorPosition = 0
    private var samplesSinceFrame = 0
    private var nextAnalysisPosition: Double = 0
    private var template: [Float]
    private var hasTemplate = false

    /// 输入样本折算出的 WSOLA 产出额度（分数累积）
    private var wsolaCredit: Double = 0

    init(sampleRate: Double, frameSize: Int = 1024, searchRange: Int = 256) {
        self.frameSize = frameSize
        self.hop = frameSize / 2
        self.searchRange = searchRange
        self.historySize = 1 << 14
        self.fifoSize = 1 << 13

        history = [Float](repeating: 0, count: historySize)
        fifo = [Float](repeating: 0, count: fifoSize)
        accumulator = [Float](repeating: 0, count: frameSize)
        template = [Float](repeating: 0, count: frameSize / 2)

        var window = [Float](repeating: 0, count: frameSize)
        for index in 0..<frameSize {
            window[index] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(frameSize)))
        }
        self.window = window
    }

    /// 处理一段输入采样，输出等长的变调后采样。
    ///
    /// 输出相对输入有固定延迟（帧长 + 搜索范围），这是有意的设计。
    func process(input: UnsafeBufferPointer<Float>, output: UnsafeMutableBufferPointer<Float>) {
        let count = min(input.count, output.count)
        for index in 0..<count {
            pushInput(input[index])

            // 按比例产出 WSOLA 样本
            wsolaCredit += Double(pitchRatio)
            while wsolaCredit >= 1 {
                wsolaCredit -= 1
                if samplesSinceFrame >= hop {
                    samplesSinceFrame = 0
                    startFrame()
                }
                samplesSinceFrame += 1
                fifo[fifoWritten % fifoSize] = consumeAccumulator()
                fifoWritten += 1
            }

            output[index] = pullResampled() ?? 0
        }
    }

    // MARK: - 输入历史

    private func pushInput(_ sample: Float) {
        history[historyWritten % historySize] = sample
        historyWritten += 1
    }

    /// 读取输入历史的绝对位置；越界返回 0。
    private func historySample(at position: Double) -> Float {
        guard position >= 0, position < Double(historyWritten) else { return 0 }
        return history[Int(position) % historySize]
    }

    // MARK: - WSOLA

    private func startFrame() {
        let center = nextAnalysisPosition
        let frameEnd = Int(center) + frameSize
        guard frameEnd <= historyWritten else { return }

        var bestPosition = center
        if hasTemplate {
            var bestScore = -Double.greatestFiniteMagnitude
            let lower = max(0, Int(center) - searchRange)
            let upper = min(Int(center) + searchRange, historyWritten - 1)
            if upper >= lower {
                for candidate in lower...upper {
                    let score = similarity(at: candidate)
                    if score > bestScore {
                        bestScore = score
                        bestPosition = Double(candidate)
                    }
                }
            }
        }

        for index in 0..<frameSize {
            accumulator[index] += historySample(at: bestPosition + Double(index)) * window[index]
        }

        // 这一帧的后半段作为下一帧的续接模板
        let length = template.count
        for index in 0..<length {
            template[index] = historySample(at: bestPosition + Double(frameSize / 2) + Double(index))
        }
        hasTemplate = true

        // 分析位置前进 hop/α 个输入样本
        nextAnalysisPosition = center + Double(hop) / Double(pitchRatio)
    }

    /// 候选位置与模板的归一化互相关（越大越像）。
    private func similarity(at candidate: Int) -> Double {
        var score: Double = 0
        var norm: Double = 0
        var templateNorm: Double = 0
        for index in 0..<template.count {
            let sample = historySample(at: Double(candidate) + Double(index))
            let reference = template[index]
            score += Double(sample * reference)
            norm += Double(sample * sample)
            templateNorm += Double(reference * reference)
        }
        let denominator = (norm * templateNorm).squareRoot()
        return denominator > 0 ? score / denominator : 0
    }

    /// 取出一个累加器样本并清零；一帧发完后把尾部前移。
    private func consumeAccumulator() -> Float {
        guard accumulatorPosition < frameSize else { return 0 }
        let value = accumulator[accumulatorPosition]
        accumulator[accumulatorPosition] = 0
        accumulatorPosition += 1
        if accumulatorPosition == hop {
            for index in 0..<(frameSize - hop) {
                accumulator[index] = accumulator[index + hop]
            }
            for index in (frameSize - hop)..<frameSize {
                accumulator[index] = 0
            }
            accumulatorPosition = 0
        }
        return value
    }

    // MARK: - 重采样

    /// 从 WSOLA 输出流按 pitchRatio 步长取样，线性插值。
    private func pullResampled() -> Float? {
        let base = Int(readPosition)
        guard fifoWritten >= base + 2 else { return nil }
        let fraction = Float(readPosition - Double(base))
        let first = fifo[base % fifoSize]
        let second = fifo[(base + 1) % fifoSize]
        readPosition += Double(pitchRatio)
        return first + (second - first) * fraction
    }

    /// 重置内部状态。
    func reset() {
        for index in 0..<history.count { history[index] = 0 }
        for index in 0..<fifo.count { fifo[index] = 0 }
        for index in 0..<accumulator.count { accumulator[index] = 0 }
        for index in 0..<template.count { template[index] = 0 }
        historyWritten = 0
        fifoWritten = 0
        readPosition = 0
        accumulatorPosition = 0
        samplesSinceFrame = 0
        nextAnalysisPosition = 0
        hasTemplate = false
        wsolaCredit = 0
    }
}
