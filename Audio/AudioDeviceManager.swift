import Foundation
import CoreAudio
import Combine

/// 音频设备的枚举、查询与切换。
///
/// 重要边界：`AVAudioSession` 在 macOS 上不可用（`API_UNAVAILABLE(macos)`），
/// `AVAudioEngine` 的 inputNode / outputNode 也固定绑定系统默认设备。
/// 因此这里的"切换设备"实际是切换**系统默认输入/输出设备**，
/// 应用退出时会恢复用户原本的默认设备。
final class AudioDeviceManager: ObservableObject {
    struct DeviceInfo: Identifiable, Equatable {
        let id: UInt32
        var uid: String
        var name: String
        var sampleRate: Double
        var inputChannels: Int
        var outputChannels: Int
        var transport: String
        var isDefaultInput: Bool
        var isDefaultOutput: Bool

        var supportsInput: Bool { inputChannels > 0 }
        var supportsOutput: Bool { outputChannels > 0 }

        var detail: String {
            var parts: [String] = []
            if sampleRate > 0 { parts.append(String(format: "%.0f Hz", sampleRate)) }
            if inputChannels > 0 { parts.append("输入 \(inputChannels) 声道") }
            if outputChannels > 0 { parts.append("输出 \(outputChannels) 声道") }
            parts.append(transport)
            return parts.joined(separator: " / ")
        }
    }

    enum DeviceError: LocalizedError {
        case setDefaultFailed(OSStatus)

        var errorDescription: String? {
            switch self {
            case .setDefaultFailed(let status):
                return "切换系统默认音频设备失败（错误码 \(status)）。"
            }
        }
    }

    @Published private(set) var devices: [DeviceInfo] = []
    @Published private(set) var errorMessage: String?

    /// 设备变化（增删或默认设备改变）时回调，宿主据此重启引擎。
    var onDeviceChanged: (() -> Void)?

    private var listenerBlocks: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var originalDefaultInput: AudioDeviceID?
    private var originalDefaultOutput: AudioDeviceID?
    private var weChangedInput = false
    private var weChangedOutput = false

    init() {
        originalDefaultInput = Self.defaultDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice)
        originalDefaultOutput = Self.defaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice)
        refresh()
        observeDeviceChanges()
    }

    deinit {
        for (address, block) in listenerBlocks {
            var mutableAddress = address
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &mutableAddress,
                DispatchQueue.main,
                block
            )
        }
    }

    // MARK: - 查询

    var defaultInput: DeviceInfo? {
        devices.first { $0.isDefaultInput }
    }

    var defaultOutput: DeviceInfo? {
        devices.first { $0.isDefaultOutput }
    }

    var inputDevices: [DeviceInfo] {
        devices.filter { $0.supportsInput }
    }

    var outputDevices: [DeviceInfo] {
        devices.filter { $0.supportsOutput }
    }

    func refresh() {
        let defaultInputID = Self.defaultDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice)
        let defaultOutputID = Self.defaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice)

        var deviceIDs: [AudioDeviceID] = []
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        if AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
           size > 0 {
            var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
            if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr {
                deviceIDs = ids
            }
        }

        devices = deviceIDs.map { id in
            DeviceInfo(
                id: id,
                uid: Self.stringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID),
                name: Self.stringProperty(deviceID: id, selector: kAudioObjectPropertyName),
                sampleRate: Self.doubleProperty(deviceID: id, selector: kAudioDevicePropertyNominalSampleRate),
                inputChannels: Self.channelCount(deviceID: id, scope: kAudioObjectPropertyScopeInput),
                outputChannels: Self.channelCount(deviceID: id, scope: kAudioObjectPropertyScopeOutput),
                transport: Self.transportName(deviceID: id),
                isDefaultInput: id == defaultInputID,
                isDefaultOutput: id == defaultOutputID
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - 切换系统默认设备

    func setDefaultInput(_ device: DeviceInfo) {
        setDefaultDevice(device.id, isInput: true)
    }

    func setDefaultOutput(_ device: DeviceInfo) {
        setDefaultDevice(device.id, isInput: false)
    }

    private func setDefaultDevice(_ deviceID: AudioDeviceID, isInput: Bool) {
        var address = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = deviceID
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &id
        )
        if status == noErr {
            if isInput { weChangedInput = true } else { weChangedOutput = true }
            errorMessage = nil
            refresh()
            onDeviceChanged?()
        } else {
            errorMessage = DeviceError.setDefaultFailed(status).localizedDescription
        }
    }

    /// 应用退出时把系统默认设备还原成用户原本的选择。
    func restoreOriginalDefaults() {
        if weChangedInput, let original = originalDefaultInput {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var id = original
            AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                       UInt32(MemoryLayout<AudioDeviceID>.size), &id)
            weChangedInput = false
        }
        if weChangedOutput, let original = originalDefaultOutput {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var id = original
            AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                       UInt32(MemoryLayout<AudioDeviceID>.size), &id)
            weChangedOutput = false
        }
    }

    // MARK: - 监听

    private func observeDeviceChanges() {
        let selectors = [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioHardwarePropertyDefaultOutputDevice
        ]
        for selector in selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.refresh()
                    self.onDeviceChanged?()
                }
            }
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
            listenerBlocks.append((address, block))
        }
    }

    // MARK: - Core Audio 取值

    private static func defaultDeviceID(selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr else {
            return nil
        }
        return deviceID
    }

    private static func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr,
              let value else { return "" }
        return value.takeRetainedValue() as String
    }

    private static func doubleProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Double = 0
        var size = UInt32(MemoryLayout<Double>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    private static func channelCount(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }

        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, raw) == noErr else { return 0 }

        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        var channels = 0
        for buffer in list {
            channels += Int(buffer.mNumberChannels)
        }
        return channels
    }

    private static func transportName(deviceID: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport) == noErr else { return "未知" }

        switch transport {
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeBuiltIn: return "内置"
        case kAudioDeviceTransportTypeBluetooth: return "蓝牙"
        case kAudioDeviceTransportTypeBluetoothLE: return "蓝牙 LE"
        case kAudioDeviceTransportTypeVirtual: return "虚拟"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeThunderbolt: return "雷雳"
        case kAudioDeviceTransportTypeAggregate: return "聚合设备"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypePCI: return "PCI"
        case kAudioDeviceTransportTypeAVB: return "AVB"
        default: return fourCC(transport)
        }
    }

    private static func fourCC(_ code: UInt32) -> String {
        let bytes = [
            UInt8((code >> 24) & 0xff),
            UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff),
            UInt8(code & 0xff)
        ]
        return String(bytes: bytes, encoding: .macOSRoman) ?? "未知"
    }
}
