import SwiftUI

/// 整机配置：保存当前使用状态、载入、重命名、删除，以及一键重置为出厂默认值。
struct ConfigurationView: View {
    @EnvironmentObject private var model: AppModel

    @State private var newConfigurationName = ""
    @State private var isCreating = false
    @State private var renamingConfiguration: AppConfiguration?
    @State private var isConfirmingReset = false

    var body: some View {
        SectionCard(title: "配置", systemImage: "gearshape") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button {
                        newConfigurationName = ""
                        isCreating = true
                    } label: {
                        Label("保存当前配置", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        isConfirmingReset = true
                    } label: {
                        Label("重置配置", systemImage: "arrow.counterclockwise")
                    }
                    .tint(.orange)

                    Spacer()
                }

                if let store = model.configurationStore {
                    if store.configurations.isEmpty {
                        Text("还没有保存的配置。保存后可以一键切回这套音量、效果与设备组合。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.configurations) { configuration in
                            HStack(spacing: 8) {
                                Button {
                                    model.applyConfiguration(configuration)
                                } label: {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(configuration.name)
                                        Text(summary(configuration))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    newConfigurationName = configuration.name
                                    renamingConfiguration = configuration
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.plain)
                                .help("重命名")

                                Button {
                                    delete(configuration)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .help("删除")
                            }
                            .font(.callout)
                            .padding(.vertical, 2)
                        }
                    }
                }

                if let error = model.configurationError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .alert("保存配置", isPresented: $isCreating) {
            TextField("配置名称", text: $newConfigurationName)
            Button("取消", role: .cancel) { newConfigurationName = "" }
            Button("保存") { create() }
        } message: {
            Text("把当前的音量、监听、效果参数、音准与设备组合存下来")
        }
        .alert("重命名配置", isPresented: Binding(
            get: { renamingConfiguration != nil },
            set: { if !$0 { renamingConfiguration = nil } }
        )) {
            TextField("配置名称", text: $newConfigurationName)
            Button("取消", role: .cancel) { renamingConfiguration = nil; newConfigurationName = "" }
            Button("重命名") { rename() }
        }
        .alert("重置配置", isPresented: $isConfirmingReset) {
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) { model.resetConfiguration() }
        } message: {
            Text("音量、监听开关、效果参数与音准设置都会回到出厂默认值（设备选择不变）。")
        }
    }

    private func summary(_ configuration: AppConfiguration) -> String {
        var parts: [String] = [
            "人声 \(Int(configuration.voiceGain * 100))%",
            "伴奏 \(Int(configuration.backingGain * 100))%",
            "输出 \(Int(configuration.masterGain * 100))%"
        ]
        if configuration.pitchEnabled {
            parts.append("音准开 \(Int(configuration.pitchCorrectionCents))音分")
        }
        return parts.joined(separator: " · ")
    }

    private func create() {
        let name = newConfigurationName.trimmingCharacters(in: .whitespacesAndNewlines)
        newConfigurationName = ""
        guard !name.isEmpty else { return }
        do {
            let configuration = model.captureConfiguration(name: name)
            try model.configurationStore?.save(configuration)
            model.configurationError = nil
        } catch {
            model.configurationError = error.localizedDescription
        }
    }

    private func rename() {
        guard let configuration = renamingConfiguration else { return }
        renamingConfiguration = nil
        let name = newConfigurationName.trimmingCharacters(in: .whitespacesAndNewlines)
        newConfigurationName = ""
        guard !name.isEmpty else { return }
        do {
            try model.configurationStore?.rename(id: configuration.id, to: name)
            model.configurationError = nil
        } catch {
            model.configurationError = error.localizedDescription
        }
    }

    private func delete(_ configuration: AppConfiguration) {
        do {
            try model.configurationStore?.delete(id: configuration.id)
            model.configurationError = nil
        } catch {
            model.configurationError = error.localizedDescription
        }
    }
}
