import IOKit.ps
import SwiftUI

@MainActor
final class BatteryMonitor: ObservableObject {
    @Published private(set) var level = 100
    @Published private(set) var isCharging = false
    @Published private(set) var onAC = false
    @Published private(set) var hasBattery = true
    /// True for a few seconds after the charger is plugged in.
    @Published private(set) var showChargingBadge = false

    private var timer: Timer?
    private var badgeWork: DispatchWorkItem?

    init() {
        update(initial: true)
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update(initial: false) }
        }
    }

    var symbol: String {
        if isCharging || onAC { return "battery.100percent.bolt" }
        switch level {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var tint: Color {
        if isCharging || onAC { return .green }
        return level <= 20 ? .red : .white.opacity(0.85)
    }

    private func update(initial: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            hasBattery = false
            return
        }
        var found = false
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            found = true
            let current = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let newLevel = max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current
            let ac = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let charging = desc[kIOPSIsChargingKey] as? Bool ?? false

            if !initial && ac && !onAC { flashBadge() }
            if level != newLevel { level = newLevel }
            if onAC != ac { onAC = ac }
            if isCharging != charging { isCharging = charging }
        }
        if hasBattery != found { hasBattery = found }
    }

    private func flashBadge() {
        badgeWork?.cancel()
        showChargingBadge = true
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.showChargingBadge = false }
        }
        badgeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }
}
