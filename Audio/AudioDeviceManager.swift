import Foundation
import CoreAudio
import Combine

/// 当前系统默认输入 / 输出设备的只读信息。
///
/// MVP 1.0 不提供设备选择，只做展示与变化监听；设备枚举与切换属于后续版本。
final class AudioDeviceManager: ObservableObject {
    struct DeviceInfo: Equatable {
        var name: String
        var uid: String
        var sampleRate: Double
    }

    @Published private(set) var inputDevice: DeviceInfo?
    @Published private(set) var outputDevice: DeviceInfo?

    private var listenerBlocks: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    init() {
        refresh()
        observeDefaultDeviceChanges()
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

    func refresh() {
        inputDevice = Self.info(for: Self.defaultDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice))
        outputDevice = Self.info(for: Self.defaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice))
    }

    private func observeDefaultDeviceChanges() {
        let selectors = [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice]
        for selector in selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                DispatchQueue.main.async { self?.refresh() }
            }
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
            listenerBlocks.append((address, block))
        }
    }

    private static func defaultDeviceID(selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        guard status == noErr else { return nil }
        return deviceID
    }

    private static func info(for deviceID: AudioDeviceID?) -> DeviceInfo? {
        guard let deviceID else { return nil }

        var name = "未知设备"
        var nameAddress = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var nameValue: Unmanaged<CFString>?
        if AudioObjectGetPropertyData(deviceID, &nameAddress, 0, nil, &nameSize, &nameValue) == noErr,
           let nameValue {
            name = nameValue.takeRetainedValue() as String
        }

        var uid = ""
        var uidAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var uidValue: Unmanaged<CFString>?
        if AudioObjectGetPropertyData(deviceID, &uidAddress, 0, nil, &uidSize, &uidValue) == noErr,
           let uidValue {
            uid = uidValue.takeRetainedValue() as String
        }

        var sampleRate: Double = 0
        var rateAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rateSize = UInt32(MemoryLayout<Double>.size)
        AudioObjectGetPropertyData(deviceID, &rateAddress, 0, nil, &rateSize, &sampleRate)

        return DeviceInfo(name: name, uid: uid, sampleRate: sampleRate)
    }
}
