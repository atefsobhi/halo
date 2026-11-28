import CoreAudio
import CoreGraphics
import Foundation

/// Built-in display brightness through the private DisplayServices framework, loaded at runtime.
enum Brightness {
    private typealias GetFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (UInt32, Float) -> Int32
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getFn: GetFn? = lib.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetFn.self) }
    private static let setFn: SetFn? = lib.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetFn.self) }

    static var builtinDisplay: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &count)
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func read() -> Float? {
        guard let getFn, let display = builtinDisplay else { return nil }
        var value: Float = 0
        return getFn(display, &value) == 0 ? value : nil
    }

    static func set(_ value: Float) {
        guard let setFn, let display = builtinDisplay else { return }
        _ = setFn(display, value)
    }
}

/// Watches the system volume (CoreAudio) and the screen brightness, to draw our own HUD in the notch.
@MainActor
final class HUDMonitor {
    enum Kind { case volume, brightness }

    var onChange: ((Kind, Double, Bool) -> Void)?

    private var device: AudioDeviceID = 0
    private var listener: AudioObjectPropertyListenerBlock?
    private var lastVolume: Float?
    private var lastMuted = false
    private var lastBrightness: Float?
    private var timer: Timer?

    init() {
        bindDefaultOutput()
        var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.bindDefaultOutput() }
        }
        lastBrightness = Brightness.read()
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollBrightness() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput,
                                element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static let watched: [AudioObjectPropertyAddress] = [
        address(kAudioDevicePropertyVolumeScalar),
        address(kAudioDevicePropertyVolumeScalar, element: 1),
        address(kAudioDevicePropertyVolumeScalar, element: 2),
        address(kAudioDevicePropertyMute),
    ]

    private func bindDefaultOutput() {
        if device != 0, let listener {
            for var addr in Self.watched where AudioObjectHasProperty(device, &addr) {
                AudioObjectRemovePropertyListenerBlock(device, &addr, .main, listener)
            }
        }
        var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        device = id
        lastVolume = readVolume()
        lastMuted = readMuted()

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.volumeChanged() }
        }
        listener = block
        for var addr in Self.watched where AudioObjectHasProperty(device, &addr) {
            AudioObjectAddPropertyListenerBlock(device, &addr, .main, block)
        }
    }

    private func readVolume() -> Float? {
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = Self.address(kAudioDevicePropertyVolumeScalar, element: element)
            guard AudioObjectHasProperty(device, &addr) else { continue }
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr { return value }
        }
        return nil
    }

    private func readMuted() -> Bool {
        var addr = Self.address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &addr) else { return false }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value)
        return value != 0
    }

    private func volumeChanged() {
        guard let volume = readVolume() else { return }
        let muted = readMuted()
        defer {
            lastVolume = volume
            lastMuted = muted
        }
        if let last = lastVolume, abs(last - volume) < 0.002, lastMuted == muted { return }
        onChange?(.volume, Double(volume), muted)
    }

    private func pollBrightness() {
        guard let value = Brightness.read() else { return }
        defer { lastBrightness = value }
        // Key presses move it in big steps; ignore the slow drift of auto-brightness.
        guard let last = lastBrightness, abs(last - value) > 0.012 else { return }
        onChange?(.brightness, Double(value), false)
    }
}
