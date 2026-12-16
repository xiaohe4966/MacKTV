import Foundation
import AVFAudio
import os

/// 在音频渲染线程上计算 RMS / 峰值，并保存最近一次快照。
///
/// 渲染线程内不做 UI 更新、不做文件 I/O、只做定点算术；
/// 界面通过 `snapshot` 以 20Hz 频率读取。
final class AudioLevelMonitor: @unchecked Sendable {
    struct Snapshot: Sendable {
        var micRMS: Float = 0
        var micPeak: Float = 0
        var outputRMS: Float = 0
        var outputPeak: Float = 0
        var isClipping = false
        /// 是否已经收到过引擎渲染出来的音频。
        /// 引擎"启动成功"不代表真的在出声音（设备异常时不会），这个标志用来区分。
        var receivedData = false
    }

    private let lock = OSAllocatedUnfairLock(initialState: Snapshot())

    func processMic(buffer: AVAudioPCMBuffer) {
        let levels = Self.levels(of: buffer)
        lock.withLock {
            $0.micRMS = levels.rms
            $0.micPeak = levels.peak
        }
    }

    func processOutput(buffer: AVAudioPCMBuffer) {
        let levels = Self.levels(of: buffer)
        lock.withLock {
            $0.outputRMS = levels.rms
            $0.outputPeak = levels.peak
            $0.receivedData = true
            if levels.peak >= 0.999 {
                $0.isClipping = true
            } else if levels.peak < 0.97 {
                $0.isClipping = false
            }
        }
    }

    var snapshot: Snapshot {
        lock.withLock { $0 }
    }

    var hasReceivedData: Bool {
        lock.withLock { $0.receivedData }
    }

    /// 逐帧累加求 RMS 与峰值，全程无堆内存分配。
    static func levels(of buffer: AVAudioPCMBuffer) -> (rms: Float, peak: Float) {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return (0, 0) }
        let channelCount = max(Int(buffer.format.channelCount), 1)

        if let channels = buffer.floatChannelData {
            return measure(channels: channels, frames: frames, channelCount: channelCount)
        }
        if let channels = buffer.int16ChannelData {
            return measure(channels: channels, frames: frames, channelCount: channelCount)
        }
        return (0, 0)
    }

    private static func measure(channels: UnsafePointer<UnsafeMutablePointer<Float>>,
                                frames: Int,
                                channelCount: Int) -> (rms: Float, peak: Float) {
        var sum: Float = 0
        var peak: Float = 0
        for channel in 0..<channelCount {
            let data = channels[channel]
            for index in 0..<frames {
                let sample = data[index]
                sum += sample * sample
                let magnitude = abs(sample)
                if magnitude > peak { peak = magnitude }
            }
        }
        let total = Float(frames * channelCount)
        let rms = total > 0 ? (sum / total).squareRoot() : 0
        return (rms, peak)
    }

    private static func measure(channels: UnsafePointer<UnsafeMutablePointer<Int16>>,
                                frames: Int,
                                channelCount: Int) -> (rms: Float, peak: Float) {
        var sum: Float = 0
        var peak: Float = 0
        for channel in 0..<channelCount {
            let data = channels[channel]
            for index in 0..<frames {
                let sample = Float(data[index]) / 32768.0
                sum += sample * sample
                let magnitude = abs(sample)
                if magnitude > peak { peak = magnitude }
            }
        }
        let total = Float(frames * channelCount)
        let rms = total > 0 ? (sum / total).squareRoot() : 0
        return (rms, peak)
    }
}
