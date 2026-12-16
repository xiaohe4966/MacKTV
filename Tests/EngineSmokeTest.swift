import Foundation
import AVFoundation

/// 无界面的引擎自检：验证音频图能否启动、麦克风能否采集、伴奏能否播放、电平是否真实。
///
/// 用法：MacKTV-SmokeTest <wav 路径>
@main
struct EngineSmokeTest {
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else {
            print("用法: MacKTV-SmokeTest <wav 路径>")
            exit(2)
        }
        let wavPath = arguments[1]

        MainActor.assumeIsolated {
            let engine = AudioEngineManager()
            let player = MusicPlayer(engine: engine)

            engine.setVoiceGain(0.8)
            engine.setBackingGain(0.8)
            engine.setMasterGain(0.6)
            engine.setMonitoring(true)

            engine.start()
            print("[1] 引擎状态: \(engine.status.label)")
            print("[2] 输入格式: \(engine.inputFormatText) / 输出格式: \(engine.outputFormatText)")

            guard engine.isRunning else {
                print("[3] 引擎启动失败，无法继续")
                exit(1)
            }

            player.load(url: URL(fileURLWithPath: wavPath))
            guard player.song != nil else {
                print("[3] 伴奏加载失败: \(player.errorMessage ?? "未知错误")")
                exit(1)
            }
            print("[3] 伴奏已加载: \(player.song!.displayName) 时长 \(String(format: "%.2f", player.duration))s")

            player.play()
            print("[4] 播放中: \(player.isPlaying)")

            RunLoop.main.run(until: Date().addingTimeInterval(3))

            print("[5] 播放状态: playing=\(player.isPlaying) position=\(String(format: "%.2f", player.position))s")
            print("[6] 麦克风电平: \(String(format: "%.3f", engine.micLevel)) 峰值 \(String(format: "%.1f", engine.micPeakDB)) dBFS")
            print("[7] 输出电平: \(String(format: "%.3f", engine.outputLevel)) 峰值 \(String(format: "%.1f", engine.outputPeakDB)) dBFS 削波=\(engine.isClipping)")
            print("[8] 输入格式: \(engine.inputFormatText) / 输出格式: \(engine.outputFormatText)")

            let outputActive = engine.outputLevel > 0.01
            let micActive = engine.micLevel > 0.001
            print("[9] 结论: 输出有信号=\(outputActive) 麦克风有信号=\(micActive)")

            player.stop()
            engine.stop()
            print("[10] 已停止引擎")
            exit(outputActive ? 0 : 3)
        }
    }
}
