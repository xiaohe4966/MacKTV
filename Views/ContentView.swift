import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                MicrophoneSectionView()
                BackingSectionView()
                LyricsView()
                LibraryView()
                EffectsView(effects: model.engine.effects)
                OutputSectionView()
                DeviceSettingsView()
                ConfigurationView()
                PlannedSectionView()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 560, minHeight: 700)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            // 上次退出时监听是开的：onChange 不会触发，这里补一次状态对齐。
            model.engine.setMonitoring(settings.isMonitoring)
            if settings.isMonitoring {
                model.ensureMicrophoneAccess()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // requestAccess 在已决定过时不会重复弹窗，回调给出的是权威状态。
                model.ensureMicrophoneAccess()
            }
        }
        .onChange(of: settings.voiceGain) { _, value in model.engine.setVoiceGain(value) }
        .onChange(of: settings.backingGain) { _, value in model.engine.setBackingGain(value) }
        .onChange(of: settings.masterGain) { _, value in model.engine.setMasterGain(value) }
        .onChange(of: settings.isMonitoring) { _, value in
            model.engine.setMonitoring(value)
            // 打开监听意味着用户想立刻听到自己，先拿到麦克风权限再启动引擎。
            if value {
                model.ensureMicrophoneAccess()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("MacKTV")
                    .font(.system(size: 24, weight: .bold))
                Text("K 歌 · 实时人声混音")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                EngineStatusBadge(status: model.engine.status)
            }

            VStack(alignment: .leading, spacing: 4) {
                deviceRow(title: "输入设备", name: model.devices.defaultInput?.name)
                deviceRow(title: "输出设备", name: model.devices.defaultOutput?.name)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if model.engine.status != .stopped {
                Text("引擎格式 — 输入 \(model.engine.inputFormatText) ／ 输出 \(model.engine.outputFormatText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }

    private func deviceRow(title: String, name: String?) -> some View {
        HStack(spacing: 6) {
            Text("\(title)：")
            Text(name ?? "未检测到设备")
                .foregroundStyle(name == nil ? Color.orange : Color.secondary)
        }
    }
}

struct EngineStatusBadge: View {
    let status: AudioEngineStatus

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
            Text(status.label)
                .font(.caption)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(tint.opacity(0.15)))
        .foregroundStyle(tint)
    }

    private var tint: Color {
        switch status {
        case .stopped: return .secondary
        case .running: return .green
        case .failed: return .red
        }
    }
}

/// 统一的分区卡片。
struct SectionCard<Content: View>: View {
    let title: String
    var systemImage: String?
    let content: Content

    init(title: String, systemImage: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(Color.accentColor)
                }
                Text(title).font(.headline)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.06))
                )
        )
    }
}

struct PlannedSectionView: View {
    private let items = [
        "频谱降噪（当前只有噪声门）（规划中）",
        "伴奏循环与进度拖动（规划中）",
        "人声与伴奏分轨导出（规划中）",
        "应用内音频插件宿主（规划中）",
        "变调链的共振峰保持（规划中）"
    ]

    var body: some View {
        SectionCard(title: "后续版本", systemImage: "square.stack.3d.up") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items, id: \.self) { item in
                    HStack(spacing: 6) {
                        Image(systemName: "circle.dashed")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(item)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

func formatTime(_ interval: TimeInterval) -> String {
    guard interval.isFinite, interval >= 0 else { return "0:00" }
    let total = Int(interval.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}
