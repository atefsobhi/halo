import AppKit
import ApplicationServices
import AppKit
import ApplicationServices
import AudioToolbox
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
/// When Accessibility is granted and interception is enabled, it also captures volume/brightness media keys
/// via a CGEventTap so macOS never shows its native HUD.
@MainActor
final class HUDMonitor {
    enum Kind { case volume, brightness }

    private enum MediaKey {
        static let soundUp = 0
        static let soundDown = 1
        static let brightnessUp = 2
        static let brightnessDown = 3
        static let mute = 7
        static let auxControlSubtype: Int16 = 8
        static let keyDownState = 0x0A
        static let keyUpState = 0x0B
    }

    var onChange: ((Kind, Double, Bool) -> Void)?
    var onInterceptionChange: ((Bool) -> Void)?
    private(set) var isIntercepting = false {
        didSet {
            guard isIntercepting != oldValue else { return }
            onInterceptionChange?(isIntercepting)
        }
    }

    private var device: AudioDeviceID = 0
    private var listener: AudioObjectPropertyListenerBlock?
    private var lastVolume: Float?
    private var lastMuted = false
    private var lastBrightness: Float?
    private var timer: Timer?
    private var trustTimer: Timer?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var interceptionWanted = false
    private lazy var volumeFeedbackSound: NSSound? = NSSound(
        contentsOfFile: "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff",
        byReference: true
    )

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

    // MARK: Media Key Interception (Native OSD Suppression)

    /// Enables or disables intercepting hardware volume & brightness keys so macOS does not show its native HUD.
    func setInterceptionEnabled(_ enabled: Bool, promptIfNeeded: Bool = false) {
        interceptionWanted = enabled
        guard enabled else {
            stopTrustPolling()
            stopEventTap()
            return
        }
        if AXIsProcessTrusted() {
            stopTrustPolling()
            startEventTap()
        } else {
            if promptIfNeeded {
                BadgeWatcher.requestTrust()
            }
            startTrustPolling()
        }
    }

    private func startTrustPolling() {
        guard trustTimer == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.interceptionWanted else { return }
                if AXIsProcessTrusted() {
                    self.stopTrustPolling()
                    self.startEventTap()
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        trustTimer = t
    }

    private func stopTrustPolling() {
        trustTimer?.invalidate()
        trustTimer = nil
    }

    private func startEventTap() {
        guard eventTap == nil else { return }
        // NX_SYSDEFINED == 14
        let mask = CGEventMask(1 << 14)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<HUDMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    monitor.handleEvent(proxy: proxy, type: type, event: event)
                }
            },
            userInfo: userInfo
        ) else {
            isIntercepting = false
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        isIntercepting = true
    }

    private func stopEventTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isIntercepting = false
    }

    private func handleEvent(proxy _: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == 14,
              let nsEvent = NSEvent(cgEvent: event),
              nsEvent.type == .systemDefined,
              nsEvent.subtype.rawValue == MediaKey.auxControlSubtype else {
            return Unmanaged.passUnretained(event)
        }

        let data1 = nsEvent.data1
        let keyCode = (data1 & 0xFFFF0000) >> 16
        let keyFlags = data1 & 0x0000FFFF
        let keyState = (keyFlags & 0xFF00) >> 8

        guard keyState == MediaKey.keyDownState || keyState == MediaKey.keyUpState else {
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) {
            return Unmanaged.passUnretained(event)
        }
        // Option alone opens Sound/Displays Settings on macOS; Option+Shift performs fine steps.
        let hasOption = flags.contains(.maskAlternate)
        let hasShift = flags.contains(.maskShift)
        if hasOption && !hasShift {
            return Unmanaged.passUnretained(event)
        }
        let step: Float = (hasOption && hasShift) ? (1.0 / 64.0) : (1.0 / 16.0)

        switch keyCode {
        case MediaKey.soundUp:
            guard canControlVolume else { return Unmanaged.passUnretained(event) }
            if keyState == MediaKey.keyDownState { adjustVolume(delta: step, shiftHeld: hasShift) }
            return nil
        case MediaKey.soundDown:
            guard canControlVolume else { return Unmanaged.passUnretained(event) }
            if keyState == MediaKey.keyDownState { adjustVolume(delta: -step, shiftHeld: hasShift) }
            return nil
        case MediaKey.mute:
            guard canControlMute || canControlVolume else { return Unmanaged.passUnretained(event) }
            if keyState == MediaKey.keyDownState { toggleMute() }
            return nil
        case MediaKey.brightnessUp:
            guard Brightness.builtinDisplay != nil else { return Unmanaged.passUnretained(event) }
            if keyState == MediaKey.keyDownState { adjustBrightness(delta: step) }
            return nil
        case MediaKey.brightnessDown:
            guard Brightness.builtinDisplay != nil else { return Unmanaged.passUnretained(event) }
            if keyState == MediaKey.keyDownState { adjustBrightness(delta: -step) }
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    // MARK: Direct Audio & Brightness Control

    private var canControlVolume: Bool {
        guard device != 0 else { return false }
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = Self.address(kAudioDevicePropertyVolumeScalar, element: element)
            if AudioObjectHasProperty(device, &addr) {
                var settable: DarwinBoolean = false
                if AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue {
                    return true
                }
            }
        }
        return false
    }

    private var canControlMute: Bool {
        guard device != 0 else { return false }
        var addr = Self.address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &addr) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &addr, &settable) == noErr && settable.boolValue
    }

    private func setVolume(_ value: Float) {
        var clamped = min(max(value, 0), 1)
        let size = UInt32(MemoryLayout<Float32>.size)
        var mainAddr = Self.address(kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(device, &mainAddr) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(device, &mainAddr, &settable) == noErr, settable.boolValue {
                AudioObjectSetPropertyData(device, &mainAddr, 0, nil, size, &clamped)
                return
            }
        }
        for channel: UInt32 in [1, 2] {
            var addr = Self.address(kAudioDevicePropertyVolumeScalar, element: channel)
            guard AudioObjectHasProperty(device, &addr) else { continue }
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue {
                AudioObjectSetPropertyData(device, &addr, 0, nil, size, &clamped)
            }
        }
    }

    private func setMuted(_ muted: Bool) {
        var addr = Self.address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &addr) else { return }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue else { return }
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    private func adjustVolume(delta: Float, shiftHeld: Bool) {
        let current = readVolume() ?? lastVolume ?? 0
        let wasMuted = readMuted()
        let next = min(max(current + delta, 0), 1)
        var nextMuted = wasMuted
        if delta > 0 && wasMuted {
            setMuted(false)
            nextMuted = false
        } else if next <= 0.001 {
            setMuted(true)
            nextMuted = true
        }
        setVolume(next)
        lastVolume = next
        lastMuted = nextMuted
        onChange?(.volume, Double(next), nextMuted)
        if !nextMuted, shouldPlayVolumeFeedback(shiftHeld: shiftHeld) {
            playVolumeFeedback()
        }
    }

    private func shouldPlayVolumeFeedback(shiftHeld: Bool) -> Bool {
        let pref = CFPreferencesCopyAppValue("com.apple.sound.beep.feedback" as CFString, kCFPreferencesAnyApplication) as? Int ?? 1
        return shiftHeld ? (pref == 0) : (pref != 0)
    }

    private func playVolumeFeedback() {
        guard let sound = volumeFeedbackSound else { return }
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    private func toggleMute() {
        let nextMuted = !readMuted()
        if canControlMute {
            setMuted(nextMuted)
        } else {
            setVolume(nextMuted ? 0 : (lastVolume ?? 0.5))
        }
        let vol = readVolume() ?? lastVolume ?? 0
        lastVolume = vol
        lastMuted = nextMuted
        onChange?(.volume, Double(vol), nextMuted)
    }

    private func adjustBrightness(delta: Float) {
        guard let current = Brightness.read() else { return }
        let next = min(max(current + delta, 0), 1)
        Brightness.set(next)
        lastBrightness = next
        onChange?(.brightness, Double(next), false)
    }
}
