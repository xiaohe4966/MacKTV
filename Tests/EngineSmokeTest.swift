import Foundation
import AVFoundation

/// 无界面的引擎自检与压力测试。
///
/// 用法：MacKTV-SmokeTest <wav 路径> [smoke|cycle|soak] [分钟数]
///
/// - smoke：启动引擎 → 采集麦克风 → 播放伴奏 → 输出电平与削波判定。
/// - cycle：反复启动/停止引擎、播放/暂停/停止伴奏，检查是否崩溃。
/// - soak：长时间连续运行，按间隔记录内存与 CPU 占用，检查是否持续增长。
@main
struct EngineSmokeTest {
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else {
            print("用法: MacKTV-SmokeTest <wav 路径> [smoke|cycle|replay|soak] [分钟数]")
            exit(2)
        }
        let wavPath = arguments[1]
        let mode = arguments.count > 2 ? arguments[2] : "smoke"
        let minutes = arguments.count > 3 ? (Double(arguments[3]) ?? 15) : 15

        MainActor.assumeIsolated {
            switch mode {
            case "cycle":
                runCycle(wavPath: wavPath)
            case "soak":
                runSoak(wavPath: wavPath, minutes: minutes)
            case "replay":
                runReplay(wavPath: wavPath)
            case "effects":
                runEffects(wavPath: wavPath)
            case "config":
                runConfig()
            default:
                runSmoke(wavPath: wavPath)
            }
        }
    }

    // MARK: - 公共

    @MainActor
    private static func makeEngine(quiet: Bool = false) -> (AudioEngineManager, MusicPlayer) {
        let engine = AudioEngineManager()
        let player = MusicPlayer(engine: engine)
        // soak 模式会连续播放十几分钟，把输出压低，避免长时间喇叭噪音干扰使用者。
        engine.setVoiceGain(quiet ? 0.4 : 0.8)
        engine.setBackingGain(quiet ? 0.5 : 0.8)
        engine.setMasterGain(quiet ? 0.15 : 0.6)
        engine.setMonitoring(true)
        return (engine, player)
    }

    private static func runLoop(seconds: Double) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// 在等待期间记录麦克风与输出的峰值（瞬时值容易采到静音瞬间）。
    private static func peakHold(while engine: AudioEngineManager, seconds: Double) -> (mic: Float, output: Float) {
        var micPeak: Float = -60
        var outputPeak: Float = -60
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                micPeak = max(micPeak, engine.micPeakDB)
                outputPeak = max(outputPeak, engine.outputPeakDB)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        timer.invalidate()
        return (micPeak, outputPeak)
    }

    private static func memoryFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576
    }

    private static func cpuSeconds() -> Double {
        var info = task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_BASIC_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds) + Double(info.user_time.microseconds) / 1_000_000
    }

    // MARK: - smoke

    @MainActor
    private static func runSmoke(wavPath: String) {
        let (engine, player) = makeEngine()

        player.load(url: URL(fileURLWithPath: wavPath))
        guard player.song != nil else {
            print("[3] 伴奏加载失败: \(player.errorMessage ?? "未知错误")")
            exit(1)
        }

        engine.start()
        print("[1] 引擎状态: \(engine.status.label)")
        print("[2] 输入格式: \(engine.inputFormatText) / 输出格式: \(engine.outputFormatText)")

        guard engine.isRunning else {
            print("[3] 引擎启动失败，无法继续")
            exit(1)
        }

        print("[3] 伴奏已加载: \(player.song!.displayName) 时长 \(String(format: "%.2f", player.duration))s")

        player.play()

        let peaks = peakHold(while: engine, seconds: 3)
        print("[4] 播放中: \(player.isPlaying)")

        print("[5] 播放状态: playing=\(player.isPlaying) position=\(String(format: "%.2f", player.position))s")
        print("[6] 麦克风电平: \(String(format: "%.3f", engine.micLevel)) 峰值 \(String(format: "%.1f", engine.micPeakDB)) dBFS（区间最高 \(String(format: "%.1f", peaks.mic))）")
        print("[7] 输出电平: \(String(format: "%.3f", engine.outputLevel)) 峰值 \(String(format: "%.1f", engine.outputPeakDB)) dBFS（区间最高 \(String(format: "%.1f", peaks.output))） 削波=\(engine.isClipping)")

        let outputActive = peaks.output > -60
        let micActive = peaks.mic > -60
        print("[8] 结论: 输出有信号=\(outputActive) 麦克风有信号=\(micActive)")

        player.stop()
        engine.stop()
        print("[9] 已停止引擎")
        exit(outputActive ? 0 : 3)
    }

    // MARK: - replay

    /// 回归测试：文件播完后再次播放，进度必须从 0 开始，不能是累计播放时长。
    @MainActor
    private static func runReplay(wavPath: String) {
        let (engine, player) = makeEngine()
        engine.start()
        guard engine.isRunning else {
            print("[1] 引擎启动失败: \(engine.status.label)")
            exit(1)
        }
        player.load(url: URL(fileURLWithPath: wavPath))
        let duration = player.duration

        player.play()
        runLoop(seconds: duration + 1.5)
        let endedPosition = player.position
        let endedPlaying = player.isPlaying
        print("[1] 首次播放到结尾: 位置=\(String(format: "%.2f", endedPosition))s 仍在播放=\(endedPlaying)")

        player.play()
        runLoop(seconds: 2.0)
        let replayPosition = player.position
        let replayPlaying = player.isPlaying
        print("[2] 再次播放 2 秒后: 位置=\(String(format: "%.2f", replayPosition))s 仍在播放=\(replayPlaying)")

        let endedOK = !endedPlaying && abs(endedPosition - duration) < 0.2
        let replayOK = replayPlaying && replayPosition > 1.0 && replayPosition < 3.0
        print("[3] 结论: 播完状态=\(endedOK ? "OK" : "失败") 重播进度归零=\(replayOK ? "OK" : "失败")")

        player.stop()
        engine.stop()
        exit(endedOK && replayOK ? 0 : 1)
    }

    // MARK: - config

    /// 验证配置的保存 / 载入 / 重置与配置存储的读写。
    @MainActor
    private static func runConfig() {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("macktv-config-check", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)

        var failures = 0
        @MainActor func expect(_ condition: Bool, _ message: String) {
            print("\(condition ? "PASS" : "FAIL")  \(message)")
            if !condition { failures += 1 }
        }

        do {
            let store = try ConfigurationStore(directory: directory)
            let config = AppConfiguration(
                id: UUID(), name: "测试配置", voiceGain: 0.3, backingGain: 0.4, masterGain: 0.5,
                isMonitoring: true, effectParameters: ["lowGain": 6], pitchEnabled: true,
                pitchRoot: 9, pitchIsMinor: false, pitchCorrectionCents: 40,
                inputDeviceUID: nil, outputDeviceUID: nil, createdAt: Date()
            )
            try store.save(config)
            expect(store.configurations.count == 1, "保存后数量为 1")

            try store.rename(id: config.id, to: "改名后")
            expect(store.configurations.first?.name == "改名后", "重命名生效")

            do {
                var other = config
                other.id = UUID()
                other.name = store.configurations.first?.name ?? "测试配置"
                try store.save(other)
                expect(false, "不同 id 同名应被拒绝")
            } catch {
                expect(true, "不同 id 同名被拒绝")
            }

            do {
                var blank = config
                blank.id = UUID()
                blank.name = "   "
                try store.save(blank)
                expect(false, "空名应被拒绝")
            } catch {
                expect(true, "空名被拒绝")
            }

            let exported = try store.exportAll()
            let imported = try ConfigurationStore(directory: directory.appendingPathComponent("imported", isDirectory: true))
            try imported.importAll(exported)
            expect(imported.configurations.count == 1, "导出后导入数量为 1")

            try store.delete(id: config.id)
            expect(store.configurations.count == 0, "删除后数量为 0")

            try Data("{ broken".utf8).write(to: directory.appendingPathComponent("Configurations.json"))
            do {
                _ = try ConfigurationStore(directory: directory)
                expect(false, "损坏的配置文件应被拒绝")
            } catch {
                expect(true, "损坏的配置文件被拒绝")
            }
        } catch {
            print("FAIL  存储层异常: \(error)")
            failures += 1
        }

        let model = AppModel()
        model.settings.voiceGain = 0.3
        model.settings.backingGain = 0.4
        model.settings.masterGain = 0.5
        model.settings.isMonitoring = true
        model.engine.setVoiceGain(0.3)
        model.engine.effects.eqEnabled = true
        model.engine.effects.lowGain = 6
        model.engine.pitchCorrectionCents = 40
        var scale = MusicalScale()
        scale.root = 9
        model.engine.pitchScale = scale

        let captured = model.captureConfiguration(name: "现场")
        expect(captured.voiceGain == 0.3 && captured.effectParameters["lowGain"] == 6 && captured.pitchRoot == 9,
               "配置抓取包含音量、效果与音准")

        model.settings.voiceGain = 0.95
        model.engine.effects.eqEnabled = false
        model.engine.pitchCorrectionCents = 0
        model.applyConfiguration(captured)
        expect(model.settings.voiceGain == 0.3 && model.engine.effects.eqEnabled
               && model.engine.effects.lowGain == 6 && model.engine.pitchCorrectionCents == 40,
               "配置载入恢复全部参数")

        model.resetConfiguration()
        expect(model.settings.voiceGain == 0.8 && model.settings.backingGain == 0.8
               && model.settings.masterGain == 0.7 && !model.settings.isMonitoring
               && !model.engine.effects.eqEnabled && model.engine.effects.lowGain == 0
               && model.engine.pitchCorrectionCents == 0 && model.engine.pitchScale.root == 0,
               "重置配置回到出厂默认值")

        print(failures == 0 ? "配置测试全部通过" : "配置测试失败 \(failures) 项")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - effects

    /// 用播放器做信号源（不碰麦克风），验证效果链的 DSP 行为是否真的生效。
    @MainActor
    private static func runEffects(wavPath: String) {
        let engine = AVAudioEngine()
        let effects = VoiceEffects()
        let file = try! AVAudioFile(forReading: URL(fileURLWithPath: wavPath))
        let player = AVAudioPlayerNode()

        engine.attach(player)
        for unit in effects.chain { engine.attach(unit) }

        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        engine.connect(player, to: effects.eq, format: outputFormat)
        var previous: AVAudioNode = effects.eq
        for unit in effects.chain.dropFirst() {
            engine.connect(previous, to: unit, format: outputFormat)
            previous = unit
        }
        engine.connect(previous, to: engine.mainMixerNode, format: outputFormat)

        let monitor = AudioLevelMonitor()
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [monitor] buffer, _ in
            monitor.processOutput(buffer: buffer)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            print("[1] 引擎启动失败: \(error)")
            exit(1)
        }
        print("[1] 效果链引擎已启动，输出格式 \(outputFormat.channelCount)ch @ \(outputFormat.sampleRate)Hz")

        func measure(_ label: String, _ configure: () -> Void) {
            configure()
            effects.applyAll()
            player.stop()
            player.scheduleFile(file, at: nil)
            player.play()
            var peak: Float = -60
            var rmsSum: Float = 0
            var samples = 0
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                let snapshot = monitor.snapshot
                let peakDB = snapshot.outputPeak > 0 ? max(-60, 20 * log10(snapshot.outputPeak)) : -60
                peak = max(peak, peakDB)
                rmsSum += snapshot.outputRMS
                samples += 1
            }
            let averageRMS = samples > 0 ? rmsSum / Float(samples) : 0
            print(String(format: "[%@] 输出峰值 %.1f dBFS，平均 RMS %.3f", label, peak, averageRMS))
            player.stop()
        }

        measure("全部关闭", { effects.eqEnabled = false; effects.compressorEnabled = false; effects.gateEnabled = false; effects.reverbEnabled = false; effects.delayEnabled = false })
        measure("低频 +12dB", { effects.eqEnabled = true; effects.lowGain = 12; effects.compressorEnabled = false; effects.gateEnabled = false; effects.reverbEnabled = false; effects.delayEnabled = false })
        measure("压缩器（阈值 -20 余量 2）", { effects.eqEnabled = false; effects.lowGain = 0; effects.compressorEnabled = true; effects.threshold = -20; effects.headroom = 2; effects.gateEnabled = false; effects.reverbEnabled = false; effects.delayEnabled = false })
        measure("混响 50%", { effects.eqEnabled = false; effects.compressorEnabled = false; effects.gateEnabled = false; effects.reverbEnabled = true; effects.reverbMix = 0.5; effects.delayEnabled = false })
        measure("回声 50% / 250ms", { effects.eqEnabled = false; effects.compressorEnabled = false; effects.gateEnabled = false; effects.reverbEnabled = false; effects.delayEnabled = true; effects.delayMix = 0.5; effects.delayTime = 0.25 })
        measure("噪声门（门限 -20）", { effects.eqEnabled = false; effects.compressorEnabled = false; effects.gateEnabled = true; effects.gateThreshold = -20; effects.reverbEnabled = false; effects.delayEnabled = false })

        engine.mainMixerNode.removeTap(onBus: 0)
        engine.stop()
        print("[2] 效果链测试结束")
    }

    // MARK: - cycle

    @MainActor
    private static func runCycle(wavPath: String) {
        let (engine, player) = makeEngine()
        var failures = 0

        for round in 1...10 {
            engine.start()
            guard engine.isRunning else {
                print("[轮次 \(round)] 引擎启动失败: \(engine.status.label)")
                failures += 1
                continue
            }

            player.load(url: URL(fileURLWithPath: wavPath))
            player.play()
            runLoop(seconds: 1)
            let playingOK = player.isPlaying && player.position > 0
            print("      ↳ 引擎=\(engine.status.label) 节点播放=\(player.node.isPlaying) 位置=\(String(format: "%.3f", player.position)) 末次渲染=\(player.node.lastRenderTime != nil) 错误=\(player.errorMessage ?? "无")")

            player.pause()
            let pausedOK = !player.isPlaying
            runLoop(seconds: 0.5)

            player.play()
            runLoop(seconds: 0.5)
            let resumedOK = player.isPlaying

            player.stop()
            let stoppedOK = !player.isPlaying && player.position == 0

            engine.stop()
            let stoppedEngine = !engine.isRunning

            let roundOK = playingOK && pausedOK && resumedOK && stoppedOK && stoppedEngine
            if !roundOK { failures += 1 }
            print("[轮次 \(round)] 播放=\(playingOK) 暂停=\(pausedOK) 恢复=\(resumedOK) 停止=\(stoppedOK) 引擎停=\(stoppedEngine) → \(roundOK ? "OK" : "失败")")
        }

        engine.start()
        let restartOK = engine.isRunning
        print("[总结] 10 轮启停循环完成，失败轮次=\(failures)，重新启动=\(restartOK)")
        engine.stop()
        exit(failures == 0 && restartOK ? 0 : 1)
    }

    // MARK: - soak

    @MainActor
    private static func runSoak(wavPath: String, minutes: Double) {
        let (engine, player) = makeEngine(quiet: true)
        engine.start()
        guard engine.isRunning else {
            print("[1] 引擎启动失败: \(engine.status.label)")
            exit(1)
        }
        player.load(url: URL(fileURLWithPath: wavPath))
        player.play()

        let totalSeconds = minutes * 60
        let sampleInterval = 30.0
        var samples: [(time: Double, memoryMB: Double, cpuSeconds: Double)] = []
        var elapsed = 0.0
        var replayCount = 0
        var peakHoldDB: Float = -60

        print("[1] 连续运行 \(String(format: "%.0f", minutes)) 分钟，每 \(Int(sampleInterval)) 秒采样一次内存与 CPU")
        print("[2] 起始内存 \(String(format: "%.1f", memoryFootprintMB())) MB，CPU \(String(format: "%.2f", cpuSeconds()))s")

        // 每秒检查一次，播完立刻重播，保证音频基本不间断。
        let restarter = Timer(timeInterval: 1.0, repeats: true) { _ in
            MainActor.assumeIsolated {
                if !player.isPlaying {
                    player.play()
                    replayCount += 1
                }
            }
        }
        RunLoop.main.add(restarter, forMode: .common)

        while elapsed < totalSeconds {
            runLoop(seconds: min(sampleInterval, totalSeconds - elapsed))
            elapsed += sampleInterval

            let memory = memoryFootprintMB()
            let cpu = cpuSeconds()
            samples.append((elapsed, memory, cpu))
            peakHoldDB = max(peakHoldDB, engine.outputPeakDB)
            print(String(format: "[%5.0fs] 内存 %.1f MB | CPU 累计 %.2fs | 输出峰值 %.1f dBFS（区间最高 %.1f） | 播放位置 %.1fs | 重播 %d 次",
                         elapsed, memory, cpu, engine.outputPeakDB, peakHoldDB, player.position, replayCount))
        }

        restarter.invalidate()

        player.stop()
        engine.stop()

        guard let first = samples.first, let last = samples.last else {
            print("[3] 没有采样数据")
            exit(1)
        }
        let memoryGrowth = last.memoryMB - first.memoryMB
        let cpuSecondsUsed = last.cpuSeconds - first.cpuSeconds
        let cpuPercent = cpuSecondsUsed / (last.time - first.time) * 100

        print("[3] 运行结束，伴奏自动重播 \(replayCount) 次")
        print(String(format: "[4] 内存: 起始 %.1f MB → 结束 %.1f MB，增长 %.1f MB", first.memoryMB, last.memoryMB, memoryGrowth))
        print(String(format: "[5] CPU 平均占用 %.1f%%（用户态 %.2fs / %0.f 秒）", cpuPercent, cpuSecondsUsed, last.time - first.time))
        print("[6] 结论: \(memoryGrowth < 20 ? "内存无持续增长" : "内存疑似持续增长")，\(cpuPercent < 50 ? "CPU 正常" : "CPU 偏高")")

        exit(memoryGrowth < 20 ? 0 : 4)
    }
}
