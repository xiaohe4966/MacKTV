import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct BackingSectionView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SectionCard(title: "伴奏", systemImage: "music.note") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button {
                        chooseFile()
                    } label: {
                        Label("选择音频文件", systemImage: "folder")
                    }
                    Spacer()
                    Text(model.player.song?.displayName ?? "尚未导入文件")
                        .font(.callout)
                        .foregroundStyle(model.player.song == nil ? Color.secondary : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 10) {
                    Button {
                        model.player.play()
                    } label: {
                        Label("播放", systemImage: "play.fill")
                    }
                    .disabled(model.player.song == nil)

                    Button {
                        model.player.pause()
                    } label: {
                        Label("暂停", systemImage: "pause.fill")
                    }
                    .disabled(model.player.song == nil || !model.player.isPlaying)

                    Button {
                        model.player.stop()
                    } label: {
                        Label("停止", systemImage: "stop.fill")
                    }
                    .disabled(model.player.song == nil)

                    Spacer()

                    Text("\(formatTime(model.player.position)) / \(formatTime(model.player.duration))")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                if model.player.duration > 0 {
                    ProgressView(value: model.player.position, total: model.player.duration)
                        .progressViewStyle(.linear)
                }

                if let error = model.player.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack {
                    Text("伴奏音量").frame(width: 80, alignment: .leading)
                    Slider(value: $settings.backingGain, in: 0...1)
                    Text("\(Int(settings.backingGain * 100))%")
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "选择伴奏文件"
        panel.allowedContentTypes = [.audio, .wav, .mp3, .mpeg4Audio, .aiff]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.player.load(url: url)
    }
}
