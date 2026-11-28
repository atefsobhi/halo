import Foundation

/// What the Today tab shows for daily prayer. Nothing is assumed: the user picks.
enum Faith: String, CaseIterable, Identifiable {
    case none, islam, christianity

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "None"
        case .islam: return "Islam · Prayer times"
        case .christianity: return "Christianity · Agpeya"
        }
    }
}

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
    enum Tradition { case islam, christianity, sun }

    let name: String
    let arabic: String
    let time: Date
    let isPrayer: Bool
    var tradition: Tradition = .islam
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

    /// Coptic Agpeya hours. Prime follows sunrise and Vespers follows sunset when the location is known;
    /// otherwise the traditional 6 AM / 6 PM.
    static func agpeya(for date: Date, lat: Double?, lon: Double?) -> [Prayer] {
        let start = Calendar.current.startOfDay(for: date)
        func at(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }
        var sunrise = at(6), sunset = at(18)
        if let lat, let lon {
            let sun = times(for: date, lat: lat, lon: lon, method: .egypt, hanafi: false)
            if sun.count == 6 {
                sunrise = sun[1].time
                sunset = sun[4].time
            }
        }
        let hours: [(String, String, Date)] = [
            ("Prime", "باكر", sunrise),
            ("Terce", "الساعة الثالثة", at(9)),
            ("Sext", "الساعة السادسة", at(12)),
            ("None", "الساعة التاسعة", at(15)),
            ("Vespers", "الغروب", sunset),
            ("Compline", "النوم", at(21)),
            ("Midnight", "نصف الليل", at(24)),
        ]
        return hours.map { Prayer(name: $0.0, arabic: $0.1, time: $0.2, isPrayer: true, tradition: .christianity) }
    }

    /// Sunrise and sunset only, for people who chose no prayer times.
    static func sun(for date: Date, lat: Double, lon: Double) -> [Prayer] {
        let all = times(for: date, lat: lat, lon: lon, method: .egypt, hanafi: false)
        guard all.count == 6 else { return [] }
        return [
            Prayer(name: "Sunrise", arabic: "الشروق", time: all[1].time, isPrayer: false, tradition: .sun),
            Prayer(name: "Sunset", arabic: "الغروب", time: all[4].time, isPrayer: false, tradition: .sun),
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
    @Published var faith: Faith {
        didSet { UserDefaults.standard.set(faith.rawValue, forKey: "halo.faith"); recompute() }
    }
    /// False until the user picks a faith (or None) on the Today tab.
    @Published private(set) var faithChosen: Bool
    /// Christian verse of the day in Arabic (Van Dyke) or English (KJV).
    @Published var verseInArabic: Bool {
        didSet { UserDefaults.standard.set(verseInArabic, forKey: "halo.verse.arabic") }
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
        faith = Faith(rawValue: d.string(forKey: "halo.faith") ?? "") ?? .none
        faithChosen = d.bool(forKey: "halo.faith.chosen")
        verseInArabic = d.object(forKey: "halo.verse.arabic") as? Bool
            ?? (Locale.preferredLanguages.first?.hasPrefix("ar") ?? false)
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        recompute()
    }

    /// Dev only: show the first-run chooser again.
    func resetChoice() {
        faithChosen = false
        UserDefaults.standard.set(false, forKey: "halo.faith.chosen")
    }

    func choose(_ faith: Faith) {
        faithChosen = true
        UserDefaults.standard.set(true, forKey: "halo.faith.chosen")
        self.faith = faith
    }

    func update(lat: Double, lon: Double) {
        location = (lat, lon)
        hasLocation = true
        recompute()
    }

    var next: Prayer? {
        today.first { $0.isPrayer && $0.time > Date() } ?? tomorrowFajr
    }

    /// Islamic times for today, used for Ramadan (imsak / iftar) whatever list is shown.
    var islamicToday: [Prayer] {
        guard let location else { return [] }
        return PrayerCalculator.times(for: Date(), lat: location.lat, lon: location.lon, method: method, hanafi: hanafi)
    }

    private func recompute() {
        let now = Date()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        switch faith {
        case .islam:
            guard let location else {
                today = []
                tomorrowFajr = nil
                return
            }
            today = PrayerCalculator.times(for: now, lat: location.lat, lon: location.lon, method: method, hanafi: hanafi)
            tomorrowFajr = PrayerCalculator.times(for: tomorrow, lat: location.lat, lon: location.lon,
                                                  method: method, hanafi: hanafi).first
        case .christianity:
            today = PrayerCalculator.agpeya(for: now, lat: location?.lat, lon: location?.lon)
            tomorrowFajr = PrayerCalculator.agpeya(for: tomorrow, lat: location?.lat, lon: location?.lon).first
        case .none:
            today = location.map { PrayerCalculator.sun(for: now, lat: $0.lat, lon: $0.lon) } ?? []
            tomorrowFajr = nil
        }
    }

    private func check() {
        let now = Date()
        if let first = today.first, !Calendar.current.isDate(first.time, inSameDayAs: now) { recompute() }
        defer { lastCheck = now }
        guard alertsEnabled, faith != .none else { return }
        // No alert at midnight: nobody wants the notch to light up while asleep.
        for prayer in today where prayer.isPrayer && prayer.name != "Midnight" && prayer.time > lastCheck && prayer.time <= now {
            onPrayerTime?(prayer)
        }
    }
}
