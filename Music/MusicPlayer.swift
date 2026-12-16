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
    /// 播放器的时间基准在文件播完后不会归零（只有 reset() 才会），
    /// 重播时用它换算出"当前文件内"的进度。
    private var positionBase: Double = 0
    private var playAttempts = 0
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
            positionBase = 0
            isPlaying = false
            position = 0

            let sampleRate = file.processingFormat.sampleRate
            duration = sampleRate > 0 ? Double(file.length) / sampleRate : 0
            song = Song(url: url, duration: duration)

            engineManager?.connectBacking(node: node, format: file.processingFormat)
            errorMessage = nil
        } catch {
            let nsError = error as NSError
            print("[MacKTV] 读取音频文件失败 \(url.lastPathComponent): \(nsError.localizedDescription) \(nsError.userInfo)")
            errorMessage = "无法读取「\(url.lastPathComponent)」：文件格式不受支持、已损坏，或没有读取权限。"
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
            positionBase = cumulativePosition()
            scheduleID += 1
            let id = scheduleID
            node.scheduleFile(file, at: nil) { [weak self] in
                Task { @MainActor in self?.handlePlaybackFinished(id: id) }
            }
            isScheduled = true
        }
        startNodePlayback()
    }

    /// 启动播放器节点。
    ///
    /// 引擎刚启动（或图刚重建）时，播放器节点还没经历过音频 IO 周期，
    /// 直接 `play()` 会抛 "player did not see an IO cycle" 的 NSException，
    /// 而这个异常在 Swift 里捕获不到，只能避开。
    ///
    /// 判据用「引擎是否已经渲染出音频」而不是节点的 lastRenderTime：
    /// 设备异常时引擎可能启动成功却不出声，此时 lastRenderTime 依然非空，
    /// 但播放照样会崩。这里等引擎真正出声再启动，最多等约 1 秒。
    private func startNodePlayback() {
        if engineManager?.isRendering == true {
            if !node.isPlaying {
                node.play()
            }
            isPlaying = true
            errorMessage = nil
            playAttempts = 0
            startTicker()
        } else if playAttempts < 50 {
            playAttempts += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                MainActor.assumeIsolated {
                    self?.startNodePlayback()
                }
            }
        } else {
            errorMessage = "音频引擎没有开始输出，请检查输入输出设备后重试。"
        }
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
        positionBase = 0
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
        position = max(0, cumulativePosition() - positionBase)
    }

    /// 播放器自首次启动以来的累计播放秒数。
    private func cumulativePosition() -> Double {
        // lastRenderTime 在播放器刚启动、还没渲染出第一帧时可能返回无效时间，
        // 把它传给 playerTime(forNodeTime:) 会直接抛 NSException，必须先校验。
        guard let nodeTime = node.lastRenderTime, nodeTime.isSampleTimeValid else { return positionBase }
        guard let playerTime = node.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0 else { return positionBase }
        return Double(playerTime.sampleTime) / playerTime.sampleRate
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
