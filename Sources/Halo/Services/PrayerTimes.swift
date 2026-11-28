import Foundation

enum PrayerMethod: String, CaseIterable, Identifiable {
    case egypt, mwl, ummAlQura, isna, karachi, dubai

    var id: String { rawValue }

    var label: String {
        switch self {
        case .egypt: return "Egyptian Authority"
        case .mwl: return "Muslim World League"
        case .ummAlQura: return "Umm al-Qura (Makkah)"
        case .isna: return "ISNA (North America)"
        case .karachi: return "Karachi"
        case .dubai: return "Dubai"
        }
    }

    var fajrAngle: Double {
        switch self {
        case .egypt: return 19.5
        case .mwl: return 18
        case .ummAlQura: return 18.5
        case .isna: return 15
        case .karachi: return 18
        case .dubai: return 18.2
        }
    }

    /// Isha by angle, or a fixed number of minutes after Maghrib.
    var isha: (angle: Double?, minutes: Double?) {
        switch self {
        case .egypt: return (17.5, nil)
        case .mwl: return (17, nil)
        case .ummAlQura: return (nil, 90)
        case .isna: return (15, nil)
        case .karachi: return (18, nil)
        case .dubai: return (18.2, nil)
        }
    }
}

struct Prayer: Identifiable, Equatable {
    let name: String
    let arabic: String
    let time: Date
    let isPrayer: Bool
    var id: String { name + "\(time.timeIntervalSince1970)" }
}

/// Astronomical prayer times (the PrayTimes.org method), computed on the Mac, no network.
enum PrayerCalculator {
    static func times(for date: Date, lat: Double, lon: Double, method: PrayerMethod, hanafi: Bool) -> [Prayer] {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day else { return [] }
        let jd = julian(y, m, d) - lon / (15 * 24)
        let tz = Double(TimeZone.current.secondsFromGMT(for: date)) / 3600

        func sun(_ t: Double) -> (decl: Double, eqt: Double) {
            let days = jd + t - 2451545.0
            let g = fixAngle(357.529 + 0.98560028 * days)
            let q = fixAngle(280.459 + 0.98564736 * days)
            let l = fixAngle(q + 1.915 * dsin(g) + 0.020 * dsin(2 * g))
            let e = 23.439 - 0.00000036 * days
            let ra = fixHour(datan2(dcos(e) * dsin(l), dcos(l)) / 15)
            return (dasin(dsin(e) * dsin(l)), q / 15 - ra)
        }
        func midDay(_ t: Double) -> Double { fixHour(12 - sun(t).eqt) }
        func angleTime(_ angle: Double, _ t: Double, before: Bool) -> Double {
            let decl = sun(t).decl
            let x = (-dsin(angle) - dsin(decl) * dsin(lat)) / (dcos(decl) * dcos(lat))
            let h = dacos(min(max(x, -1), 1)) / 15
            return midDay(t) + (before ? -h : h)
        }
        func asrTime(_ factor: Double, _ t: Double) -> Double {
            let decl = sun(t).decl
            return angleTime(-dacot(factor + dtan(abs(lat - decl))), t, before: false)
        }

        let fajr = angleTime(method.fajrAngle, 5 / 24, before: true)
        let sunrise = angleTime(0.833, 6 / 24, before: true)
        let dhuhr = midDay(12 / 24)
        let asr = asrTime(hanafi ? 2 : 1, 13 / 24)
        let maghrib = angleTime(0.833, 18 / 24, before: false)
        let isha: Double
        if let minutes = method.isha.minutes {
            isha = maghrib + minutes / 60
        } else {
            isha = angleTime(method.isha.angle ?? 17, 18 / 24, before: false)
        }

        let start = cal.startOfDay(for: date)
        func at(_ hours: Double) -> Date {
            let local = hours + tz - lon / 15
            let minutes = (local * 60).rounded()
            return start.addingTimeInterval(minutes * 60)
        }
        return [
            Prayer(name: "Fajr", arabic: "الفجر", time: at(fajr), isPrayer: true),
            Prayer(name: "Sunrise", arabic: "الشروق", time: at(sunrise), isPrayer: false),
            Prayer(name: "Dhuhr", arabic: "الظهر", time: at(dhuhr), isPrayer: true),
            Prayer(name: "Asr", arabic: "العصر", time: at(asr), isPrayer: true),
            Prayer(name: "Maghrib", arabic: "المغرب", time: at(maghrib), isPrayer: true),
            Prayer(name: "Isha", arabic: "العشاء", time: at(isha), isPrayer: true),
        ]
    }

    private static func julian(_ year: Int, _ month: Int, _ day: Int) -> Double {
        var y = Double(year), m = Double(month)
        if m <= 2 { y -= 1; m += 12 }
        let a = floor(y / 100)
        let b = 2 - a + floor(a / 4)
        return floor(365.25 * (y + 4716)) + floor(30.6001 * (m + 1)) + Double(day) + b - 1524.5
    }

    private static func dsin(_ d: Double) -> Double { sin(d * .pi / 180) }
    private static func dcos(_ d: Double) -> Double { cos(d * .pi / 180) }
    private static func dtan(_ d: Double) -> Double { tan(d * .pi / 180) }
    private static func dasin(_ x: Double) -> Double { asin(x) * 180 / .pi }
    private static func dacos(_ x: Double) -> Double { acos(x) * 180 / .pi }
    private static func datan2(_ y: Double, _ x: Double) -> Double { atan2(y, x) * 180 / .pi }
    private static func dacot(_ x: Double) -> Double { atan(1 / x) * 180 / .pi }
    private static func fixAngle(_ a: Double) -> Double { a - 360 * floor(a / 360) }
    private static func fixHour(_ a: Double) -> Double { a - 24 * floor(a / 24) }
}

@MainActor
final class PrayerStore: ObservableObject {
    @Published private(set) var today: [Prayer] = []
    @Published private(set) var tomorrowFajr: Prayer?
    @Published private(set) var hasLocation = false
    @Published var method: PrayerMethod {
        didSet { UserDefaults.standard.set(method.rawValue, forKey: "halo.prayer.method"); recompute() }
    }
    @Published var hanafi: Bool {
        didSet { UserDefaults.standard.set(hanafi, forKey: "halo.prayer.hanafi"); recompute() }
    }
    @Published var alertsEnabled: Bool {
        didSet { UserDefaults.standard.set(alertsEnabled, forKey: "halo.prayer.alerts") }
    }

    var onPrayerTime: ((Prayer) -> Void)?

    private var location: (lat: Double, lon: Double)?
    private var lastCheck = Date()
    private var timer: Timer?

    init() {
        let d = UserDefaults.standard
        method = PrayerMethod(rawValue: d.string(forKey: "halo.prayer.method") ?? "") ?? .egypt
        hanafi = d.bool(forKey: "halo.prayer.hanafi")
        alertsEnabled = d.object(forKey: "halo.prayer.alerts") as? Bool ?? true
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func update(lat: Double, lon: Double) {
        location = (lat, lon)
        hasLocation = true
        recompute()
    }

    var next: Prayer? {
        today.first { $0.isPrayer && $0.time > Date() } ?? tomorrowFajr
    }

    private func recompute() {
        guard let location else { return }
        let now = Date()
        today = PrayerCalculator.times(for: now, lat: location.lat, lon: location.lon, method: method, hanafi: hanafi)
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) {
            tomorrowFajr = PrayerCalculator.times(for: tomorrow, lat: location.lat, lon: location.lon,
                                                  method: method, hanafi: hanafi).first
        }
    }

    private func check() {
        let now = Date()
        if let first = today.first, !Calendar.current.isDate(first.time, inSameDayAs: now) { recompute() }
        defer { lastCheck = now }
        guard alertsEnabled else { return }
        for prayer in today where prayer.isPrayer && prayer.time > lastCheck && prayer.time <= now {
            onPrayerTime?(prayer)
        }
    }
}
