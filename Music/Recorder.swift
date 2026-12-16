import Foundation
import AVFAudio
import Combine

/// 把混合后的总输出录成文件。
///
/// 同一个 AVAudioNode 的同一条总线只能装一个 tap，
/// 所以接入方要么先把该总线上的电平计量 tap 摘掉，要么给 Recorder 单独一个节点。
@MainActor
final class Recorder: ObservableObject {
    enum RecordingError: LocalizedError {
        case notRecording
        case alreadyRecording
        case cannotCreateFile(String)
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .notRecording:
                return "当前没有正在进行的录音。"
            case .alreadyRecording:
                return "已经在录音了，请先停止当前录音。"
            case .cannotCreateFile(let reason):
                return "无法创建录音文件：\(reason)"
            case .writeFailed(let reason):
                return "写入录音文件失败：\(reason)"
            }
        }
    }

    @Published private(set) var isRecording = false
    @Published private(set) var recordedDuration: TimeInterval = 0
    @Published var errorMessage: String?

    /// 因缓冲池溢出而被丢弃的采样数，录音结束后依然有效。
    private(set) var droppedFrames: Int = 0

    private let outputNode: AVAudioNode
    private var session: RecordingSession?
    private var progressTimer: Timer?

    init(outputNode: AVAudioNode) {
        self.outputNode = outputNode
    }

    /// 供界面展示的格式说明，形如 "WAV / 16 bit / 48000 Hz / 立体声"。
    var formatDescription: String {
        session?.formatDescription ?? RecordingSession.describe(format: currentOutputFormat())
    }

    // MARK: - 录制

    func start(url: URL) throws {
        guard !isRecording else { throw RecordingError.alreadyRecording }

        let newSession = try RecordingSession(outputNode: outputNode, url: url)
        session = newSession

        outputNode.installTap(onBus: 0, bufferSize: RecordingSession.tapBufferSize, format: nil) { buffer, _ in
            newSession.push(buffer)
        }
        newSession.startWriter()

        isRecording = true
        recordedDuration = 0
        droppedFrames = 0
        errorMessage = nil
        startProgressTimer()
    }

    @discardableResult
    func stop() throws -> URL {
        guard isRecording, let session else { throw RecordingError.notRecording }

        stopProgressTimer()
        // 先摘掉 tap，保证写盘线程排空缓冲池之后不会再有新的采样进来
        outputNode.removeTap(onBus: 0)
        session.finish()

        isRecording = false
        recordedDuration = session.recordedDuration
        droppedFrames = session.droppedFrames

        if let failure = session.failure {
            errorMessage = "录音写入失败：\(failure)"
            throw RecordingError.writeFailed(failure)
        }
        errorMessage = nil
        return session.url
    }

    // MARK: - 进度

    private func startProgressTimer() {
        stopProgressTimer()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshProgress() }
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func refreshProgress() {
        guard let session, isRecording else { return }
        recordedDuration = session.recordedDuration
    }

    private func currentOutputFormat() -> AVAudioFormat {
        let format = outputNode.outputFormat(forBus: 0)
        if format.channelCount > 0, format.sampleRate > 0 { return format }
        // 引擎没跑起来时混音节点的输出格式是空的，退回硬件输出格式
        if let engineFormat = outputNode.engine?.outputNode.outputFormat(forBus: 0),
           engineFormat.channelCount > 0 {
            return engineFormat
        }
        return AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    }
}

/// 一次录音会话：采样缓冲池、格式转换与写盘线程都在这里。
///
/// 渲染线程只调用 `push`，把采样搬进预分配的缓冲池；
/// 写盘线程负责格式转换与文件写入，两者只通过缓冲池解耦。
final class RecordingSession: @unchecked Sendable {
    static let tapBufferSize: AVAudioFrameCount = 1024

    let url: URL
    let sampleRate: Double
    let channelCount: Int

    private let ring: SampleRing
    private let sourceFormat: AVAudioFormat
    private let fileFormat: AVAudioFormat
    private let converter: AVAudioConverter
    private var file: AVAudioFile?

    private let dataSignal = DispatchSemaphore(value: 0)
    private let doneSignal = DispatchSemaphore(value: 0)
    private let stateLock = NSLock()
    private var stopping = false
    private var writtenFrames: Int64 = 0
    private var failureMessage: String?

    init(outputNode: AVAudioNode, url: URL) throws {
        self.url = url

        let outputFormat = outputNode.outputFormat(forBus: 0)
        let format = Self.usableFormat(outputFormat)
            ?? outputNode.engine?.outputNode.outputFormat(forBus: 0)
            ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        sampleRate = format.sampleRate
        channelCount = Int(format.channelCount)

        sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                     sampleRate: format.sampleRate,
                                     channels: format.channelCount,
                                     interleaved: false)!

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]

        let newFile: AVAudioFile
        do {
            newFile = try AVAudioFile(forWriting: url,
                                      settings: settings,
                                      commonFormat: .pcmFormatInt16,
                                      interleaved: false)
        } catch {
            throw Recorder.RecordingError.cannotCreateFile(error.localizedDescription)
        }
        file = newFile
        fileFormat = newFile.processingFormat

        guard let newConverter = AVAudioConverter(from: sourceFormat, to: fileFormat) else {
            throw Recorder.RecordingError.cannotCreateFile("无法建立 \(Int(format.sampleRate)) Hz 转 16 bit 整数的格式转换器。")
        }
        converter = newConverter

        ring = SampleRing(capacityFrames: Int(format.sampleRate), channelCount: Int(format.channelCount))
    }

    static func describe(format: AVAudioFormat) -> String {
        let rate = format.sampleRate > 0 ? format.sampleRate : 48_000
        let channels = format.channelCount > 0 ? Int(format.channelCount) : 2
        let channelText = channels == 1 ? "单声道" : "立体声"
        return "WAV / 16 bit / \(Int(rate)) Hz / \(channelText)"
    }

    var formatDescription: String {
        "WAV / 16 bit / \(Int(sampleRate)) Hz / \(channelCount == 1 ? "单声道" : "立体声")"
    }

    /// 已写入文件的采样数换算出的时长。
    var recordedDuration: TimeInterval {
        stateLock.lock()
        defer { stateLock.unlock() }
        return sampleRate > 0 ? Double(writtenFrames) / sampleRate : 0
    }

    var droppedFrames: Int {
        ring.droppedFrames
    }

    var failure: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return failureMessage
    }

    // MARK: - 渲染线程入口

    /// 渲染线程调用：把一段采样搬进缓冲池。
    ///
    /// 这里只做内存拷贝与指针推进，不分配内存、不写文件、不等待锁：
    /// 实时线程上的任何等待都会变成听感上的爆音。
    func push(_ buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        guard buffer.format.sampleRate == sampleRate,
              Int(buffer.format.channelCount) == channelCount else {
            ring.recordDrop(frames)
            return
        }
        ring.push(buffer, frames: frames)
    }

    // MARK: - 写盘线程

    func startWriter() {
        let thread = Thread { [weak self] in
            self?.runWriter()
        }
        thread.name = "MacKTV.Recorder.Writer"
        thread.qualityOfService = .utility
        thread.start()
    }

    /// 请求写盘线程收尾，并等待它把缓冲池里剩下的数据全部写完。
    func finish() {
        stateLock.lock()
        stopping = true
        stateLock.unlock()
        dataSignal.signal()
        // 写盘线程写完剩余数据并关闭文件之后才会唤醒这个信号量
        doneSignal.wait()
    }

    private func runWriter() {
        let chunkFrames = 4096
        guard let floatBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat,
                                                 frameCapacity: AVAudioFrameCount(chunkFrames)),
              let intBuffer = AVAudioPCMBuffer(pcmFormat: fileFormat,
                                               frameCapacity: AVAudioFrameCount(chunkFrames)) else {
            setFailure("无法准备写盘缓冲区。")
            doneSignal.signal()
            return
        }

        while true {
            let frames = ring.read(into: floatBuffer, maxFrames: chunkFrames)
            if frames > 0 {
                floatBuffer.frameLength = AVAudioFrameCount(frames)
                do {
                    try converter.convert(to: intBuffer, from: floatBuffer)
                    let written = Int(intBuffer.frameLength)
                    guard written > 0 else { continue }
                    try file?.write(from: intBuffer)
                    stateLock.lock()
                    writtenFrames += Int64(written)
                    stateLock.unlock()
                } catch {
                    setFailure(error.localizedDescription)
                    break
                }
                continue
            }

            stateLock.lock()
            let shouldStop = stopping
            stateLock.unlock()
            if shouldStop {
                // 给可能还在飞行中的 tap 回调留出落地的机会，再做最后一次排空
                _ = dataSignal.wait(timeout: .now() + 0.03)
                if ring.read(into: floatBuffer, maxFrames: chunkFrames) > 0 { continue }
                break
            }
            _ = dataSignal.wait(timeout: .now() + 0.02)
        }

        // 释放文件对象，ExtAudioFile 在这一步回填 WAV 头里的数据长度
        file = nil
        doneSignal.signal()
    }

    private func setFailure(_ message: String) {
        stateLock.lock()
        if failureMessage == nil { failureMessage = message }
        stateLock.unlock()
    }

    private static func usableFormat(_ format: AVAudioFormat) -> AVAudioFormat? {
        guard format.channelCount > 0, format.sampleRate > 0 else { return nil }
        return format
    }
}

/// 固定容量的循环采样缓冲池。
///
/// 容量用采样数而不是时间衡量，写满时丢最旧的一段，
/// 保证最新的声音总能被录下来，同时也保证实时线程永远不会被写盘拖住。
private final class SampleRing: @unchecked Sendable {
    private let lock = NSLock()
    private let capacityFrames: Int
    private let channelCount: Int
    private let storage: UnsafeMutablePointer<Float>

    /// 只有渲染线程写这个计数，读它的时候录音已经结束、tap 已经摘掉，
    /// 所以这里不需要再加一把锁，渲染线程也就永远不会为计数付出等待代价。
    private var dropped = 0

    private var writeFrame = 0
    private var readFrame = 0

    init(capacityFrames: Int, channelCount: Int) {
        self.capacityFrames = max(capacityFrames, 1024)
        self.channelCount = max(channelCount, 1)
        let count = self.capacityFrames * self.channelCount
        storage = .allocate(capacity: count)
        storage.initialize(repeating: 0, count: count)
    }

    deinit {
        storage.deinitialize(count: capacityFrames * channelCount)
        storage.deallocate()
    }

    var droppedFrames: Int {
        dropped
    }

    func recordDrop(_ frames: Int) {
        dropped += frames
    }

    /// 渲染线程调用：把一段采样拷进池子。
    func push(_ buffer: AVAudioPCMBuffer, frames: Int) {
        // 拿不到锁说明写盘线程正在搬运数据，这一段直接丢掉而不是等待
        guard lock.try() else {
            recordDrop(frames)
            return
        }
        defer { lock.unlock() }

        let overflow = (writeFrame - readFrame) + frames - capacityFrames
        if overflow > 0 {
            readFrame += overflow
            recordDrop(overflow)
        }

        copy(buffer, frames: frames)
        writeFrame += frames
    }

    /// 写盘线程调用：取走最多 maxFrames 帧，返回实际取到的帧数。
    func read(into buffer: AVAudioPCMBuffer, maxFrames: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }

        let available = writeFrame - readFrame
        let count = min(available, maxFrames)
        guard count > 0 else { return 0 }

        let start = readFrame % capacityFrames
        let firstCount = min(count, capacityFrames - start)
        let secondCount = count - firstCount

        if let channels = buffer.floatChannelData {
            for channel in 0..<channelCount {
                let destination = channels[channel]
                let source = storage.advanced(by: channel * capacityFrames + start)
                destination.update(from: source, count: firstCount)
                if secondCount > 0 {
                    destination.advanced(by: firstCount)
                        .update(from: storage.advanced(by: channel * capacityFrames), count: secondCount)
                }
            }
        }

        readFrame += count
        return count
    }

    private func copy(_ buffer: AVAudioPCMBuffer, frames: Int) {
        let start = writeFrame % capacityFrames
        let firstCount = min(frames, capacityFrames - start)
        let secondCount = frames - firstCount

        if let planar = buffer.floatChannelData, !buffer.format.isInterleaved {
            for channel in 0..<channelCount {
                let destination = storage.advanced(by: channel * capacityFrames + start)
                destination.update(from: planar[channel], count: firstCount)
                if secondCount > 0 {
                    storage.advanced(by: channel * capacityFrames)
                        .update(from: planar[channel].advanced(by: firstCount), count: secondCount)
                }
            }
            return
        }

        if let planar = buffer.int16ChannelData, !buffer.format.isInterleaved {
            for channel in 0..<channelCount {
                let source = planar[channel]
                let destination = storage.advanced(by: channel * capacityFrames + start)
                for index in 0..<firstCount {
                    destination[index] = Float(source[index]) / 32768.0
                }
                if secondCount > 0 {
                    let wrapped = storage.advanced(by: channel * capacityFrames)
                    for index in 0..<secondCount {
                        wrapped[index] = Float(source[firstCount + index]) / 32768.0
                    }
                }
            }
            return
        }

        // 交织格式只有一条连续数据流，需要拆成声道平面
        guard let raw = buffer.audioBufferList.pointee.mBuffers.mData else { return }
        if buffer.format.commonFormat == .pcmFormatFloat32 {
            let source = raw.assumingMemoryBound(to: Float.self)
            for frame in 0..<frames {
                let destination = (writeFrame + frame) % capacityFrames
                for channel in 0..<channelCount {
                    storage[channel * capacityFrames + destination] = source[frame * channelCount + channel]
                }
            }
        } else if buffer.format.commonFormat == .pcmFormatInt16 {
            let source = raw.assumingMemoryBound(to: Int16.self)
            for frame in 0..<frames {
                let destination = (writeFrame + frame) % capacityFrames
                for channel in 0..<channelCount {
                    storage[channel * capacityFrames + destination] = Float(source[frame * channelCount + channel]) / 32768.0
                }
            }
        }
    }
}
