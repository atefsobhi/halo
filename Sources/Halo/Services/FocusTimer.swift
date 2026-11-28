import AppKit

@MainActor
final class FocusTimer: ObservableObject {
    enum State { case idle, running, paused, finished }

    @Published private(set) var state: State = .idle
    @Published private(set) var duration: TimeInterval
    @Published private(set) var remaining: TimeInterval
    var onFinish: (() -> Void)?

    private var endDate: Date?
    private var ticker: Timer?

    init() {
        let saved = UserDefaults.standard.double(forKey: "halo.timer.duration")
        let initial = saved > 0 ? saved : 25 * 60
        duration = initial
        remaining = initial
    }

    var isActive: Bool { state == .running || state == .paused }
    var progress: Double { duration > 0 ? 1 - remaining / duration : 0 }

    var stateLabel: String {
        switch state {
        case .idle: return "Ready"
        case .running: return "Focusing"
        case .paused: return "Paused"
        case .finished: return "Done"
        }
    }

    func set(minutes: Int) {
        stopTicker()
        duration = TimeInterval(minutes * 60)
        remaining = duration
        state = .idle
        UserDefaults.standard.set(duration, forKey: "halo.timer.duration")
    }

    func start() {
        if state == .idle || state == .finished { remaining = duration }
        endDate = Date().addingTimeInterval(remaining)
        state = .running
        stopTicker()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func pause() {
        guard state == .running, let endDate else { return }
        remaining = max(0, endDate.timeIntervalSinceNow)
        state = .paused
        stopTicker()
    }

    func reset() {
        stopTicker()
        remaining = duration
        state = .idle
    }

    private func tick() {
        guard let endDate else { return }
        let left = max(0, endDate.timeIntervalSinceNow)
        // Publish only when the visible second changes.
        if Int(left.rounded(.up)) != Int(remaining.rounded(.up)) { remaining = left }
        if left <= 0 {
            remaining = 0
            stopTicker()
            state = .finished
            NSSound(named: "Glass")?.play()
            onFinish?()
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
