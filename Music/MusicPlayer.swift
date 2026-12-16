import Foundation
import AVFAudio
import Combine

/// 伴奏播放：加载文件、播放 / 暂停 / 停止、进度跟踪。
///
/// 播放器节点由本对象持有，但接入引擎图的动作交给 AudioEngineManager，
/// 以保证同一时间只有一个播放器节点连到混音总线。
@MainActor
final class MusicPlayer: ObservableObject {
    @Published private(set) var song: Song?
    @Published private(set) var isPlaying = false
    @Published private(set) var position: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var errorMessage: String?

    let node = AVAudioPlayerNode()

    private var file: AVAudioFile?
    private weak var engineManager: AudioEngineManager?
    private var isScheduled = false
    /// 每次调度自增。node.stop()/reset() 也会触发完成回调，
    /// 用代号把这类"被取消"的回调与真正的播完区分开。
    private var scheduleID = 0
    private var ticker: Timer?

    init(engine: AudioEngineManager) {
        self.engineManager = engine
    }

    // MARK: - 文件

    func load(url: URL) {
        do {
            let file = try AVAudioFile(forReading: url)
            node.stop()
            node.reset()
            self.file = file
            isScheduled = false
            scheduleID += 1
            isPlaying = false
            position = 0

            let sampleRate = file.processingFormat.sampleRate
            duration = sampleRate > 0 ? Double(file.length) / sampleRate : 0
            song = Song(url: url, duration: duration)

            engineManager?.connectBacking(node: node, format: file.processingFormat)
            errorMessage = nil
        } catch {
            errorMessage = "无法读取「\(url.lastPathComponent)」：\(error.localizedDescription)"
        }
    }

    // MARK: - 传输控制

    func play() {
        guard let file else {
            errorMessage = "请先导入伴奏文件。"
            return
        }
        guard let engine = engineManager else { return }

        engine.start()
        guard engine.isRunning else {
            errorMessage = "音频引擎未能启动，伴奏无法播放。\(engine.status.label)"
            return
        }

        if !isScheduled {
            scheduleID += 1
            let id = scheduleID
            node.scheduleFile(file, at: nil) { [weak self] in
                Task { @MainActor in self?.handlePlaybackFinished(id: id) }
            }
            isScheduled = true
        }
        if !node.isPlaying {
            node.play()
        }
        isPlaying = true
        errorMessage = nil
        startTicker()
    }

    func pause() {
        updatePosition()
        if node.isPlaying {
            node.pause()
        }
        isPlaying = false
        stopTicker()
    }

    func stop() {
        node.stop()
        node.reset()
        isScheduled = false
        scheduleID += 1
        isPlaying = false
        position = 0
        stopTicker()
    }

    // MARK: - 进度

    private func handlePlaybackFinished(id: Int) {
        guard id == scheduleID, isScheduled else { return }
        isScheduled = false
        isPlaying = false
        position = duration
        stopTicker()
    }

    private func updatePosition() {
        guard let nodeTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0 else { return }
        position = Double(playerTime.sampleTime) / playerTime.sampleRate
    }

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePosition() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }
}
