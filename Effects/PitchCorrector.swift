import Foundation

/// 基频检测（自相关法）。
///
/// 对一段单声道窗口做归一化自相关，找出基频对应的峰。
/// 峰值与首个谷值的比值作为置信度，低于阈值时视为"未检测到稳定基频"。
final class PitchDetector {
    /// 频率范围（Hz），人声常见区间
    private let minFrequency: Double
    private let maxFrequency: Double
    private let sampleRate: Double
    private let windowSize: Int

    private var window: [Float]
    private var correlation: [Double]

    init(sampleRate: Double, windowSize: Int = 2048, minFrequency: Double = 70, maxFrequency: Double = 1000) {
        self.sampleRate = sampleRate
        self.windowSize = windowSize
        self.minFrequency = minFrequency
        self.maxFrequency = maxFrequency
        window = [Float](repeating: 0, count: windowSize)
        correlation = [Double](repeating: 0, count: windowSize / 2)
    }

    /// 检测基频，返回频率与置信度（0...1）。未检测到时返回 nil。
    func detect(samples: [Float]) -> (frequency: Double, confidence: Double)? {
        guard samples.count >= windowSize else { return nil }
        let offset = samples.count - windowSize
        var mean: Float = 0
        for index in 0..<windowSize {
            mean += samples[offset + index]
        }
        mean /= Float(windowSize)

        var energy: Double = 0
        for index in 0..<windowSize {
            let value = samples[offset + index] - mean
            window[index] = value
            energy += Double(value * value)
        }
        // 太安静，判为无声
        guard energy > 1e-4 else { return nil }

        let minLag = max(2, Int(sampleRate / maxFrequency))
        let maxLag = min(windowSize / 2 - 1, Int(sampleRate / minFrequency))
        guard maxLag > minLag else { return nil }

        var bestLag = -1
        var bestValue: Double = 0

        for lag in minLag...maxLag {
            var sum: Double = 0
            for index in 0..<(windowSize - lag) {
                sum += Double(window[index] * window[index + lag])
            }
            correlation[lag] = sum
            if sum > bestValue {
                bestValue = sum
                bestLag = lag
            }
        }

        guard bestLag > 0 else { return nil }

        // 抛物线插值拿到亚采样精度
        var refinedLag = Double(bestLag)
        if bestLag > minLag, bestLag < maxLag {
            let left = correlation[bestLag - 1]
            let center = correlation[bestLag]
            let right = correlation[bestLag + 1]
            let denominator = left - 2 * center + right
            if abs(denominator) > 1e-12 {
                refinedLag += 0.5 * (left - right) / denominator
            }
        }
        guard refinedLag > 0 else { return nil }

        // 置信度用归一化自相关峰值：峰值占信号能量的比例。
        // 纯音约 0.5，白噪声只有 1/N 量级，两者区分度远好于"峰值/首个谷值"。
        let normalizedPeak = energy > 0 ? bestValue / energy : 0
        guard normalizedPeak > 0.02 else { return nil }

        return (sampleRate / refinedLag, min(1, normalizedPeak))
    }
}

/// 调式：给定调性，把检测到的音高吸附到最近的音级。
struct MusicalScale: Equatable {
    enum Mode: String, CaseIterable, Identifiable {
        case major = "大调"
        case minor = "小调"
        var id: String { rawValue }
    }

    /// 根音的半音数（0 = C）
    var root: Int = 0
    var mode: Mode = .major

    static let rootNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    var rootName: String { MusicalScale.rootNames[root % 12] }
    var displayName: String { "\(rootName) \(mode.rawValue)" }

    private var degrees: [Int] {
        switch mode {
        case .major: return [0, 2, 4, 5, 7, 9, 11]
        case .minor: return [0, 2, 3, 5, 7, 8, 10]
        }
    }

    /// 把 MIDI 音高吸附到调内最近的音级，返回目标 MIDI 音高。
    func nearestMIDI(_ midi: Double) -> Double {
        let relative = midi - Double(root)
        let octave = floor(relative / 12)
        let withinOctave = relative - octave * 12
        var best = 0.0
        var bestDistance = Double.greatestFiniteMagnitude
        for degree in degrees {
            let distance = abs(withinOctave - Double(degree))
            if distance < bestDistance {
                bestDistance = distance
                best = Double(degree)
            }
        }
        return octave * 12 + best + Double(root)
    }
}

/// 音准修正器：把检测到的音高映射成目标音高，并限制最大修正量。
struct PitchCorrector {
    var scale: MusicalScale = MusicalScale()
    /// 最大修正量（音分），0 表示不修正
    var maxCorrectionCents: Float = 0

    /// 判定为"有人在唱"的最低电平（RMS）。低于此值不修正，
    /// 否则底噪与静音段的自相关峰会让音高乱跳。
    var minimumLevel: Float = 0.02
    /// 判定基频可信的最低置信度。真实人声的归一化自相关接近 1，噪声则明显偏低。
    var minimumConfidence: Double = 0.7

    /// 由频率、置信度与电平算出应当施加的音分偏移。
    ///
    /// 电平不足或置信度不够时返回 0，避免在无声或噪声段乱跳。
    func correctionCents(frequency: Double, confidence: Double, level: Float) -> Float {
        guard maxCorrectionCents > 0,
              confidence >= minimumConfidence,
              level >= minimumLevel,
              frequency > 0 else { return 0 }
        let midi = 69 + 12 * log2(frequency / 440)
        let target = scale.nearestMIDI(midi)
        let cents = (target - midi) * 100
        return Float(max(-Double(maxCorrectionCents), min(Double(maxCorrectionCents), cents)))
    }
}
