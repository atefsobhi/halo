import CoreAudio
import Foundation

struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    let transport: UInt32

    var isWireless: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
            || name.lowercased().contains("airpods") || name.lowercased().contains("beats")
    }

    /// "MacBook Pro Speakers" → "Speakers", so it fits in a chip.
    var shortName: String {
        for prefix in ["MacBook Pro ", "MacBook Air ", "MacBook ", "iMac ", "Mac Studio ", "Mac mini "] where name.hasPrefix(prefix) {
            return String(name.dropFirst(prefix.count))
        }
        return name
    }

    func symbol(input: Bool) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return input ? "mic.fill" : "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeUSB: return input ? "mic.fill" : "hifispeaker.fill"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless: return "iphone"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "waveform"
        default: return input ? "mic" : "speaker.wave.2.fill"
        }
    }
}

/// Lists speakers and microphones and switches the system default, live.
@MainActor
final class AudioDevices: ObservableObject {
    @Published private(set) var outputs: [AudioDevice] = []
    @Published private(set) var inputs: [AudioDevice] = []
    @Published private(set) var defaultOutput: AudioDeviceID = 0
    @Published private(set) var defaultInput: AudioDeviceID = 0

    /// A new output appeared (AirPods, headphones…).
    var onOutputConnected: ((AudioDevice) -> Void)?
    var onDefaultInputChange: (() -> Void)?
    private var knownOutputs: Set<AudioDeviceID>?

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    init() {
        refresh()
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
            var addr = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(Self.system, &addr, DispatchQueue.main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    var currentOutput: AudioDevice? { outputs.first { $0.id == defaultOutput } }
    var currentInput: AudioDevice? { inputs.first { $0.id == defaultInput } }

    func refresh() {
        let all = Self.deviceIDs().map { id in
            AudioDevice(id: id, name: Self.name(of: id), transport: Self.transport(of: id))
        }.filter { !$0.name.hasPrefix("CADefaultDevice") }
        outputs = all.filter { Self.channels($0.id, scope: kAudioObjectPropertyScopeOutput) > 0 }
        inputs = all.filter { Self.channels($0.id, scope: kAudioObjectPropertyScopeInput) > 0 }
        defaultOutput = Self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        let newInput = Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        if newInput != defaultInput, defaultInput != 0 { onDefaultInputChange?() }
        defaultInput = newInput

        let ids = Set(outputs.map(\.id))
        if let known = knownOutputs {
            for device in outputs where !known.contains(device.id) && device.isWireless {
                onOutputConnected?(device)
            }
        }
        knownOutputs = ids
    }

    func select(_ device: AudioDevice, input: Bool) {
        var id = device.id
        var addr = Self.address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectSetPropertyData(Self.system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        if !input {
            // Keep alerts and sound effects on the same speaker.
            var alert = Self.address(kAudioHardwarePropertyDefaultSystemOutputDevice)
            AudioObjectSetPropertyData(Self.system, &alert, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        }
        refresh()
    }

    // MARK: CoreAudio helpers

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func deviceIDs() -> [AudioDeviceID] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func name(of id: AudioDeviceID) -> String {
        var addr = address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr, let name else { return "Unknown" }
        return name.takeRetainedValue() as String
    }

    private static func transport(of id: AudioDeviceID) -> UInt32 {
        var addr = address(kAudioDevicePropertyTransportType)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value)
        return value
    }

    private static func channels(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID {
        var addr = address(selector)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id)
        return id
    }
}
