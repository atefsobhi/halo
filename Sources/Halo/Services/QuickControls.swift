import AppKit
import CoreWLAN
import IOKit.pwr_mgt

/// Quick switches that would otherwise need a trip to System Settings.
@MainActor
final class QuickControls: ObservableObject {
    @Published private(set) var wifiOn: Bool?
    @Published private(set) var bluetoothOn: Bool?
    @Published private(set) var darkMode = false
    @Published private(set) var keepAwake = false
    @Published private(set) var desktopIconsShown = true
    @Published private(set) var hiddenFilesShown = false
    @Published private(set) var dockHidden = false
    @Published private(set) var menuBarHidden = false
    @Published private(set) var micMuted = false
    private var micLevelBeforeMute = 75
    @Published private(set) var volume: Double = 0.5
    @Published private(set) var muted = false
    @Published private(set) var brightness: Double?
    @Published private(set) var pickedColor: NSColor?

    private var awakeAssertion: IOPMAssertionID = 0
    private var lastVolumeSend = Date.distantPast
    private var lastBrightnessSend = Date.distantPast

    func refresh() {
        wifiOn = CWWiFiClient.shared().interface()?.powerOn()
        // The Bluetooth call can wait on a permission prompt, so keep it off the main thread.
        if let get = Self.btGet {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let on = get() != 0
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.bluetoothOn = on }
                }
            }
        }
        darkMode = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let finder = UserDefaults(suiteName: "com.apple.finder")
        desktopIconsShown = finder?.object(forKey: "CreateDesktop") as? Bool ?? true
        hiddenFilesShown = finder?.bool(forKey: "AppleShowAllFiles") ?? false
        dockHidden = UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") ?? false
        menuBarHidden = UserDefaults.standard.bool(forKey: "_HIHideMenuBar")
        if let input = Self.script("input volume of (get volume settings)") {
            micMuted = input.int32Value == 0
        }
        if let v = Self.script("output volume of (get volume settings)") {
            volume = Double(v.int32Value) / 100
        }
        muted = Self.script("output muted of (get volume settings)")?.booleanValue ?? false
        brightness = Self.readBrightness()
    }

    // MARK: Toggles

    func toggleWiFi() {
        guard let iface = CWWiFiClient.shared().interface() else { return }
        let target = !iface.powerOn()
        do {
            try iface.setPower(target)
            wifiOn = target
        } catch {
            NSSound.beep()
        }
    }

    func toggleBluetooth() {
        guard let get = Self.btGet, let set = Self.btSet, let current = bluetoothOn else { return }
        let target: Int32 = current ? 0 : 1
        bluetoothOn = target == 1
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            set(target)
            Thread.sleep(forTimeInterval: 1.5)
            let on = get() != 0
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.bluetoothOn = on }
            }
        }
    }

    func toggleDarkMode() {
        darkMode.toggle()
        let ok = Self.script("tell application \"System Events\" to tell appearance preferences to set dark mode to \(darkMode)") != nil
        if !ok { darkMode.toggle() }
    }

    func toggleKeepAwake() {
        if keepAwake {
            IOPMAssertionRelease(awakeAssertion)
            keepAwake = false
        } else {
            let result = IOPMAssertionCreateWithName("PreventUserIdleDisplaySleep" as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Halo: keep awake" as CFString, &awakeAssertion)
            keepAwake = result == kIOReturnSuccess
        }
    }

    func toggleDesktopIcons() {
        desktopIconsShown.toggle()
        Self.shell("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", desktopIconsShown ? "true" : "false"])
        Self.shell("/usr/bin/killall", ["Finder"])
    }

    func toggleHiddenFiles() {
        hiddenFilesShown.toggle()
        Self.shell("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", hiddenFilesShown ? "true" : "false"])
        Self.shell("/usr/bin/killall", ["Finder"])
    }

    func toggleDock() {
        dockHidden.toggle()
        if Self.script("tell application \"System Events\" to tell dock preferences to set autohide to \(dockHidden)") == nil {
            dockHidden.toggle()
        }
    }

    func toggleMenuBar() {
        menuBarHidden.toggle()
        if Self.script("tell application \"System Events\" to tell dock preferences to set autohide menu bar to \(menuBarHidden)") == nil {
            menuBarHidden.toggle()
        }
    }

    func toggleMic() {
        if micMuted {
            Self.script("set volume input volume \(micLevelBeforeMute)")
            micMuted = false
        } else {
            if let level = Self.script("input volume of (get volume settings)")?.int32Value, level > 0 {
                micLevelBeforeMute = Int(level)
            }
            Self.script("set volume input volume 0")
            micMuted = true
        }
    }

    // MARK: Sliders

    func setVolume(_ value: Double, commit: Bool) {
        volume = value
        guard commit || Date().timeIntervalSince(lastVolumeSend) > 0.06 else { return }
        lastVolumeSend = Date()
        Self.script("set volume output volume \(Int((value * 100).rounded()))")
        if muted && value > 0 { muted = false }
    }

    func toggleMute() {
        muted.toggle()
        Self.script("set volume output muted \(muted)")
    }

    func setBrightness(_ value: Double, commit: Bool) {
        brightness = value
        guard commit || Date().timeIntervalSince(lastBrightnessSend) > 0.03,
              let set = Self.dsSet, let display = Self.builtinDisplay else { return }
        lastBrightnessSend = Date()
        _ = set(display, Float(value))
    }

    // MARK: Actions

    func screenshot() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app"))
    }

    func pickColor() {
        NSColorSampler().show { [weak self] color in
            guard let color else { return }
            MainActor.assumeIsolated {
                self?.pickedColor = color
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(color.hexString, forType: .string)
            }
        }
    }

    func lockScreen() {
        if let lock = Self.lockFn { lock() } else { Self.shell("/usr/bin/pmset", ["displaysleepnow"]) }
    }

    func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }

    // MARK: Helpers

    @discardableResult
    private static func script(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }

    private static func shell(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
    }

    // Private system functions, loaded at runtime so the app still runs if they disappear.
    private typealias BTGet = @convention(c) () -> Int32
    private typealias BTSet = @convention(c) (Int32) -> Void
    private typealias DSGet = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias DSSet = @convention(c) (UInt32, Float) -> Int32
    private typealias LockFn = @convention(c) () -> Void

    private static func symbol<T>(_ lib: String, _ name: String, as type: T.Type) -> T? {
        guard let handle = dlopen(lib, RTLD_LAZY), let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: type)
    }

    private static let bluetoothLib = "/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth"
    private static let displayLib = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    private static let loginLib = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"

    private static let btGet = symbol(bluetoothLib, "IOBluetoothPreferenceGetControllerPowerState", as: BTGet.self)
    private static let btSet = symbol(bluetoothLib, "IOBluetoothPreferenceSetControllerPowerState", as: BTSet.self)
    private static let dsGet = symbol(displayLib, "DisplayServicesGetBrightness", as: DSGet.self)
    private static let dsSet = symbol(displayLib, "DisplayServicesSetBrightness", as: DSSet.self)
    private static let lockFn = symbol(loginLib, "SACLockScreenImmediate", as: LockFn.self)

    private static var builtinDisplay: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &count)
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    private static func readBrightness() -> Double? {
        guard let get = dsGet, let display = builtinDisplay else { return nil }
        var value: Float = 0
        return get(display, &value) == 0 ? Double(value) : nil
    }
}

extension NSColor {
    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}
