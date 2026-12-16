import SwiftUI

/// 人声效果面板：EQ / 压缩 / 噪声门 / 混响 / 回声 / 变调 + 预设管理。
struct EffectsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var effects: VoiceEffects

    @State private var newPresetName = ""
    @State private var isCreatingPreset = false
    @State private var renamingPreset: EffectPreset?

    @State private var pitchCorrectionEnabled = false
    @State private var pitchRoot = 0
    @State private var pitchMode = MusicalScale.Mode.major
    @State private var pitchCorrectionCents: Float = 0

    var body: some View {
        SectionCard(title: "人声效果", systemImage: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 16) {
                eqBlock
                compressorBlock
                gateBlock
                reverbBlock
                delayBlock
                pitchBlock
                presetBlock
            }
        }
        .alert("保存预设", isPresented: $isCreatingPreset) {
            TextField("预设名称", text: $newPresetName)
            Button("取消", role: .cancel) { newPresetName = "" }
            Button("保存") { createPreset() }
        } message: {
            Text("把当前效果参数存成一组预设")
        }
        .alert("重命名预设", isPresented: Binding(
            get: { renamingPreset != nil },
            set: { if !$0 { renamingPreset = nil } }
        )) {
            TextField("预设名称", text: $newPresetName)
            Button("取消", role: .cancel) { renamingPreset = nil; newPresetName = "" }
            Button("重命名") { renamePreset() }
        }
    }

    // MARK: - EQ

    private var eqBlock: some View {
        effectBlock(title: "均衡器", isOn: $effects.eqEnabled) {
            sliderRow("低频", value: $effects.lowGain, range: -12...12, unit: "dB")
            sliderRow("中频", value: $effects.midGain, range: -12...12, unit: "dB")
            sliderRow("高频", value: $effects.highGain, range: -12...12, unit: "dB")
        }
    }

    // MARK: - 压缩

    private var compressorBlock: some View {
        effectBlock(title: "压缩器", isOn: $effects.compressorEnabled) {
            sliderRow("阈值", value: $effects.threshold, range: -60...0, unit: "dB")
            sliderRow("压缩余量", value: $effects.headroom, range: 0.5...40, unit: "dB")
            sliderRow("启动", value: $effects.attack, range: 0.001...0.3, unit: "s")
            sliderRow("释放", value: $effects.release, range: 0.01...1.0, unit: "s")
            sliderRow("补偿增益", value: $effects.makeupGain, range: 0...24, unit: "dB")
            Text("系统动态处理器的压缩比由阈值与余量自动推导，没有独立的压缩比输入。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 噪声门

    private var gateBlock: some View {
        effectBlock(title: "噪声门", isOn: $effects.gateEnabled) {
            sliderRow("门限", value: $effects.gateThreshold, range: -90 ... -20, unit: "dB")
            sliderRow("扩展比", value: $effects.gateRatio, range: 1...10, unit: ":1")
            Text("向下扩展器实现的噪声门，只压低低于门限的底噪，不是频谱降噪。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 混响

    private var reverbBlock: some View {
        effectBlock(title: "混响", isOn: $effects.reverbEnabled) {
            sliderRow("混响量", value: $effects.reverbMix, range: 0...1, unit: "")
            sliderRow("空间大小", value: $effects.reverbSize, range: 0...1, unit: "")
            sliderRow("预延迟", value: $effects.reverbPredelay, range: 0.001...0.03, unit: "s")
        }
    }

    // MARK: - 回声

    private var delayBlock: some View {
        effectBlock(title: "回声", isOn: $effects.delayEnabled) {
            sliderRow("延迟时间", value: $effects.delayTime, range: 0.05...1.0, unit: "s")
            sliderRow("反馈", value: $effects.delayFeedback, range: 0...0.85, unit: "")
            sliderRow("湿干比", value: $effects.delayMix, range: 0...1, unit: "")
        }
    }

    // MARK: - 音准修正

    private var pitchBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("音准修正", isOn: $pitchCorrectionEnabled)
                .toggleStyle(.switch)
                .onChange(of: pitchCorrectionEnabled) { _, value in
                    model.engine.setPitchEnabled(value)
                }

            HStack {
                Text("调性").frame(width: 80, alignment: .leading)
                Picker("调性", selection: $pitchRoot) {
                    ForEach(0..<12, id: \.self) { index in
                        Text(MusicalScale.rootNames[index]).tag(index)
                    }
                }
                .labelsHidden()
                .frame(width: 90)
                .onChange(of: pitchRoot) { _, _ in applyPitchSettings() }

                Picker("调式", selection: $pitchMode) {
                    ForEach(MusicalScale.Mode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 90)
                .onChange(of: pitchMode) { _, _ in applyPitchSettings() }
            }

            sliderRow("最大修正", value: $pitchCorrectionCents, range: 0...100, unit: "音分")
                .onChange(of: pitchCorrectionCents) { _, value in
                    model.engine.setPitchCorrectionAmount(value)
                }

            HStack {
                if let detected = model.engine.pitchProcessor?.detectedPitch, detected > 0 {
                    Text(String(format: "检测基频 %.1f Hz", detected))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("未检测到稳定基频")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                let cents = model.engine.pitchProcessor?.currentCorrectionCents ?? 0
                Text(String(format: "当前修正 %+.1f 音分", cents))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text("自研移调实现（WSOLA + 重采样）：只修正单音，不移调时值，不做共振峰保持。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func applyPitchSettings() {
        var scale = MusicalScale()
        scale.root = pitchRoot
        scale.mode = pitchMode
        model.engine.setPitchScale(scale)
    }

    // MARK: - 预设

    private var presetBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("预设").font(.subheadline.weight(.medium))
                Spacer()
                Button {
                    newPresetName = ""
                    isCreatingPreset = true
                } label: {
                    Label("保存当前", systemImage: "plus")
                }
            }

            if let store = model.presetStore {
                if store.presets.isEmpty {
                    Text("还没有保存的预设。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.presets) { preset in
                        HStack {
                            Button {
                                apply(presetParameters: preset.parameters)
                            } label: {
                                Text(preset.name).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            Button {
                                newPresetName = preset.name
                                renamingPreset = preset
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.plain)
                            Button {
                                deletePreset(preset)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                        }
                        .font(.callout)
                    }
                }
            }

            if let error = model.presetError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - 组件

    @ViewBuilder
    private func effectBlock<Content: View>(title: String,
                                            isOn: Binding<Bool>,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
            content()
        }
    }

    private func sliderRow(_ title: String, value: Binding<Float>, range: ClosedRange<Float>, unit: String) -> some View {
        HStack {
            Text(title).frame(width: 80, alignment: .leading)
            Slider(value: value, in: range)
            Text(formatted(value.wrappedValue, unit: unit))
                .monospacedDigit()
                .frame(width: 64, alignment: .trailing)
        }
        .font(.callout)
    }

    private func formatted(_ value: Float, unit: String) -> String {
        let number: String
        if abs(value) >= 100 {
            number = String(format: "%.0f", value)
        } else if abs(value) >= 10 {
            number = String(format: "%.1f", value)
        } else {
            number = String(format: "%.2f", value)
        }
        return unit.isEmpty ? number : "\(number) \(unit)"
    }

    // MARK: - 预设操作

    private func presetParameters() -> [String: Float] {
        var values = effects.presetParameters
        values["pitch.enabled"] = pitchCorrectionEnabled ? 1 : 0
        values["pitch.root"] = Float(pitchRoot)
        values["pitch.mode"] = pitchMode == .major ? 0 : 1
        values["pitch.cents"] = pitchCorrectionCents
        return values
    }

    private func apply(presetParameters values: [String: Float]) {
        effects.apply(presetParameters: values)
        if let enabled = values["pitch.enabled"] { pitchCorrectionEnabled = enabled > 0.5 }
        if let root = values["pitch.root"] { pitchRoot = Int(root) }
        if let mode = values["pitch.mode"] { pitchMode = mode > 0.5 ? .minor : .major }
        if let cents = values["pitch.cents"] { pitchCorrectionCents = cents }
        applyPitchSettings()
        model.engine.setPitchCorrectionAmount(pitchCorrectionCents)
        model.engine.setPitchEnabled(pitchCorrectionEnabled)
    }

    private func createPreset() {
        let name = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        newPresetName = ""
        guard !name.isEmpty else { return }
        do {
            try model.presetStore?.save(name: name, parameters: presetParameters())
            model.presetError = nil
        } catch {
            model.presetError = error.localizedDescription
        }
    }

    private func renamePreset() {
        guard let preset = renamingPreset else { return }
        renamingPreset = nil
        let name = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        newPresetName = ""
        guard !name.isEmpty else { return }
        do {
            try model.presetStore?.rename(id: preset.id, to: name)
            model.presetError = nil
        } catch {
            model.presetError = error.localizedDescription
        }
    }

    private func deletePreset(_ preset: EffectPreset) {
        do {
            try model.presetStore?.delete(id: preset.id)
            model.presetError = nil
        } catch {
            model.presetError = error.localizedDescription
        }
    }
}
