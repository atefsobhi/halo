import AppKit
import ApplicationServices

/// Reads app badges from the Dock (needs Accessibility) and reports when one goes up,
/// so the notch can glow when a new message or notification arrives.
@MainActor
final class BadgeWatcher {
    var onBadge: ((String, URL?, Int) -> Void)?

    private var timer: Timer?
    private var last: [String: Int]?

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { start() } else { stop() }
        }
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private func start() {
        if !Self.isTrusted { Self.requestTrust() }
        last = nil
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        last = nil
    }

    private func poll() {
        guard Self.isTrusted,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let snapshot = Self.badges(pid: dock.processIdentifier)
        defer { last = snapshot.counts }
        guard let last else { return }
        for (name, count) in snapshot.counts where count > (last[name] ?? 0) {
            onBadge?(name, snapshot.urls[name], count)
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func badges(pid: pid_t) -> (counts: [String: Int], urls: [String: URL]) {
        let app = AXUIElementCreateApplication(pid)
        guard let children = attribute(app, "AXChildren") as? [AXUIElement],
              let list = children.first(where: { (attribute($0, "AXRole") as? String) == "AXList" }),
              let items = attribute(list, "AXChildren") as? [AXUIElement] else { return ([:], [:]) }
        var counts: [String: Int] = [:]
        var urls: [String: URL] = [:]
        for item in items {
            guard let title = attribute(item, "AXTitle") as? String else { continue }
            if let url = attribute(item, "AXURL") as? URL { urls[title] = url }
            guard let label = attribute(item, "AXStatusLabel") as? String, !label.isEmpty else { continue }
            let digits = label.filter(\.isNumber)
            counts[title] = Int(digits) ?? 1
        }
        return (counts, urls)
    }
}
