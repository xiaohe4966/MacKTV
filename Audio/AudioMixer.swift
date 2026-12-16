import Foundation
import AVFAudio

/// 语音与伴奏两路的混音节点及音量控制。
///
/// 图结构：
/// ```
/// inputNode  ──▶ voiceMixer  ──┐
///                            ├──▶ mainMixerNode ──▶ outputNode
/// playerNode ──▶ backingMixer ┘
/// ```
/// 关闭监听时把 voiceMixer 输出增益降到 0，而不是断开连接，
/// 避免断连瞬间的爆音，也避免重新连接带来的额外延迟。
@MainActor
final class AudioMixer {
    let voiceMixer = AVAudioMixerNode()
    let backingMixer = AVAudioMixerNode()

    /// mainMixerNode 由引擎持有，这里弱引用以便设置主输出增益。
    weak var masterMixer: AVAudioMixerNode?

    private(set) var isMonitoring = false

    /// 变调链接管人声时为 true：直连路径要静音，声音由源节点那一路提供。
    var isPitchPathActive = false {
        didSet { applyVoiceGain() }
    }

    var voiceGain: Float = 0.8 {
        didSet { applyVoiceGain() }
    }

    var backingGain: Float = 0.8 {
        didSet { backingMixer.outputVolume = backingGain }
    }

    var masterGain: Float = 0.7 {
        didSet { masterMixer?.outputVolume = masterGain }
    }

    func setMonitoring(_ enabled: Bool) {
        isMonitoring = enabled
        applyVoiceGain()
    }

    private func applyVoiceGain() {
        // 变调链启用时，直连路径不再输出，避免两路人声叠加
        voiceMixer.outputVolume = (isMonitoring && !isPitchPathActive) ? voiceGain : 0
    }
}
