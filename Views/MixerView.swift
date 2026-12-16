import SwiftUI
import AppKit

struct MicrophoneSectionView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SectionCard(title: "麦克风", systemImage: "mic") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Toggle("实时监听", isOn: $settings.isMonitoring)
                        .toggleStyle(.switch)
                    Spacer()
                    Text(model.microphoneStatusText)
                        .font(.caption)
                        .foregroundStyle(model.microphoneStatus == .authorized ? Color.secondary : Color.orange)
                }

                if model.microphoneStatus == .notDetermined {
                    Button("请求麦克风权限") {
                        model.requestMicrophoneAccess()
                    }
                }

                if model.microphoneStatus == .denied {
                    HStack {
                        Text("系统已拒绝麦克风访问，请在「系统设置 → 隐私与安全性 → 麦克风」中允许 MacKTV。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("打开系统设置") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }

                HStack {
                    Text("人声音量").frame(width: 80, alignment: .leading)
                    Slider(value: $settings.voiceGain, in: 0...1)
                    Text("\(Int(settings.voiceGain * 100))%")
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }

                LevelMeterView(level: model.engine.micLevel, peakDB: model.engine.micPeakDB, peakHoldDB: model.engine.micPeakHoldDB, isClipping: false, tint: .cyan)

                Text("监听时请使用有线耳机，避免扬声器声音被麦克风再次拾取而产生啸叫。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

import AppKit
import UniformTypeIdentifiers

struct OutputSectionView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SectionCard(title: "输出", systemImage: "hifispeaker.2") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button {
                        model.startEngine()
                    } label: {
                        Label("启动引擎", systemImage: "play.circle")
                    }
                    .disabled(model.engine.isRunning)

                    Button {
                        model.engine.stop()
                        model.player.stop()
                    } label: {
                        Label("停止引擎", systemImage: "stop.circle")
                    }
                    .disabled(!model.engine.isRunning)

                    Spacer()

                    Text("使用系统默认输入 / 输出设备")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("主输出音量").frame(width: 80, alignment: .leading)
                    Slider(value: $settings.masterGain, in: 0...1)
                    Text("\(Int(settings.masterGain * 100))%")
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }

                LevelMeterView(level: model.engine.outputLevel, peakDB: model.engine.outputPeakDB, peakHoldDB: model.engine.outputPeakHoldDB, isClipping: model.engine.isClipping, tint: .green)

                HStack {
                    if model.recorder.isRecording {
                        Button {
                            stopRecording()
                        } label: {
                            Label("停止录音", systemImage: "stop.circle")
                        }
                        Text(String(format: "录制中 %.1f 秒", model.recorder.recordedDuration))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Button {
                            startRecording()
                        } label: {
                            Label("开始录音", systemImage: "record.circle")
                        }
                    }
                    Spacer()
                }

                Text("录音内容为混合后的总输出，格式：\(model.recorder.formatDescription)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let error = model.recorder.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if case .failed(let message) = model.engine.status {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func startRecording() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        panel.nameFieldStringValue = "MacKTV 录音 \(Self.fileNameTimestamp()).wav"
        panel.title = "保存录音文件"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.recorder.start(url: url)
            model.recorder.errorMessage = nil
        } catch {
            model.recorder.errorMessage = error.localizedDescription
        }
    }

    private func stopRecording() {
        do {
            let url = try model.recorder.stop()
            model.recorder.errorMessage = nil
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            model.recorder.errorMessage = error.localizedDescription
        }
    }

    private static func fileNameTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}

/// 真实电平表，数据来自音频渲染线程上的采样计算。
struct LevelMeterView: View {
    let level: Float
    let peakDB: Float
    let peakHoldDB: Float
    let isClipping: Bool
    var tint: Color = .green

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(0.55), tint],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geometry.size.width * clampedLevel)
                    Rectangle()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 2, height: geometry.size.height)
                        .offset(x: geometry.size.width * clampedPeakHold - 1)
                }
            }
            .frame(height: 8)

            HStack {
                Text(String(format: "峰值 %.1f dBFS", peakDB))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if isClipping {
                    Label("削波", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var clampedLevel: CGFloat {
        CGFloat(max(0, min(1, level)))
    }

    /// 峰值保持位置：-60 dBFS 映射到 0，0 dBFS 映射到 1。
    private var clampedPeakHold: CGFloat {
        CGFloat(max(0, min(1, (peakHoldDB + 60) / 60)))
    }
}
