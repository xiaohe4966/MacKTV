import SwiftUI

/// 音频设备选择与信息展示。
///
/// 说明：macOS 上无法在应用内独占某个设备（AVAudioSession 不可用，
/// AVAudioEngine 绑定系统默认设备），因此这里切换的是**系统默认设备**，
/// 应用退出时会自动还原用户原本的选择。
struct DeviceSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SectionCard(title: "音频设备", systemImage: "cable.connector") {
            VStack(alignment: .leading, spacing: 12) {
                devicePicker(
                    title: "输入设备",
                    devices: model.devices.inputDevices,
                    current: model.devices.defaultInput,
                    onSelect: { model.devices.setDefaultInput($0) }
                )

                devicePicker(
                    title: "输出设备",
                    devices: model.devices.outputDevices,
                    current: model.devices.defaultOutput,
                    onSelect: { model.devices.setDefaultOutput($0) }
                )

                if let input = model.devices.defaultInput {
                    detailRow(title: "当前输入", device: input)
                }
                if let output = model.devices.defaultOutput {
                    detailRow(title: "当前输出", device: output)
                }

                Text("切换会改变系统的默认音频设备；退出 MacKTV 时会自动还原为你原本的选择。设备插拔后列表会自动刷新。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let error = model.devices.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func devicePicker(title: String,
                              devices: [AudioDeviceManager.DeviceInfo],
                              current: AudioDeviceManager.DeviceInfo?,
                              onSelect: @escaping (AudioDeviceManager.DeviceInfo) -> Void) -> some View {
        Picker(title, selection: Binding<String>(
            get: { current?.uid ?? "" },
            set: { newValue in
                guard let device = devices.first(where: { $0.uid == newValue }) else { return }
                onSelect(device)
            }
        )) {
            Text("未检测到设备").tag("")
            ForEach(devices) { device in
                Text(device.name).tag(device.uid)
            }
        }
    }

    private func detailRow(title: String, device: AudioDeviceManager.DeviceInfo) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(title)：")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(device.name)
                .font(.caption)
            Text(device.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
