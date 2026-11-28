import Combine
import SwiftUI

enum NotchTab: String, CaseIterable, Identifiable {
    case home, system, controls, capture, calendar, shelf, clipboard, timer, notes

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "play.circle.fill"
        case .system: return "cpu.fill"
        case .controls: return "switch.2"
        case .capture: return "camera.viewfinder"
        case .calendar: return "calendar"
        case .shelf: return "tray.full.fill"
        case .clipboard: return "list.clipboard.fill"
        case .timer: return "timer"
        case .notes: return "note.text"
        }
    }

    var title: String {
        switch self {
        case .home: return "Now Playing"
        case .system: return "System"
        case .controls: return "Controls"
        case .capture: return "Capture"
        case .calendar: return "Calendar"
        case .shelf: return "Shelf"
        case .clipboard: return "Clipboard"
        case .timer: return "Focus"
        case .notes: return "Notes"
        }
    }

    /// Three saturated colors per tab; the first is the accent.
    var colors: [Color] {
        func c(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
        switch self {
        case .home: return [c(1, 0.25, 0.5), c(0.55, 0.25, 1), c(1, 0.55, 0.2)]
        case .system: return [c(0.1, 0.8, 1), c(0.2, 0.35, 1), c(0.2, 1, 0.7)]
        case .controls: return [c(0.45, 0.35, 1), c(0.1, 0.6, 1), c(0.9, 0.3, 0.9)]
        case .capture: return [c(1, 0.25, 0.35), c(0.85, 0.25, 0.8), c(1, 0.5, 0.2)]
        case .calendar: return [c(1, 0.3, 0.32), c(1, 0.6, 0.2), c(1, 0.3, 0.65)]
        case .shelf: return [c(0.2, 0.5, 1), c(0.1, 0.85, 0.85), c(0.5, 0.3, 1)]
        case .clipboard: return [c(0.1, 0.85, 0.7), c(0.3, 0.9, 0.4), c(0.2, 0.5, 1)]
        case .timer: return [c(1, 0.5, 0.15), c(1, 0.3, 0.5), c(1, 0.8, 0.2)]
        case .notes: return [c(1, 0.8, 0.2), c(1, 0.55, 0.2), c(0.6, 0.9, 0.3)]
        }
    }

    var accent: Color { colors[0] }

    /// 9 colors for a 3×3 mesh.
    var palette: [Color] {
        let a = colors[0], b = colors[1], c = colors[2]
        return [a, b, c, b, c, a, c, a, b]
    }
}

enum NotchStyle: String, CaseIterable {
    case aurora, glass, midnight
    var label: String {
        switch self {
        case .aurora: return "Aurora"
        case .glass: return "Liquid Glass"
        case .midnight: return "Midnight"
        }
    }
}

/// What the closed notch shows on its "ears".
enum LiveActivity: Equatable {
    case none, charging, timer, music, recording
}

@MainActor
final class NotchViewModel: ObservableObject {
    static let closedTopRadius: CGFloat = 6
    static let openTopRadius: CGFloat = 14

    @Published var isOpen = false
    @Published var tab: NotchTab = .home
    @Published var isDropTargeted = false
    @Published var notchSize: CGSize
    @Published var style: NotchStyle {
        didSet { UserDefaults.standard.set(style.rawValue, forKey: "halo.style") }
    }

    let openSize = CGSize(width: 800, height: 272)

    let media = MediaController()
    let calendar = CalendarStore()
    let battery = BatteryMonitor()
    let clipboard = ClipboardStore()
    let shelf = ShelfStore()
    let timer = FocusTimer()
    let system = SystemMonitor()
    let controls = QuickControls()
    let capture = CaptureManager()
    let audio = AudioDevices()

    private var bag = Set<AnyCancellable>()

    init(notchSize: CGSize) {
        self.notchSize = notchSize
        style = NotchStyle(rawValue: UserDefaults.standard.string(forKey: "halo.style") ?? "") ?? .aurora

        // The closed notch and the background depend on these, so re-render when they change.
        let forward: (()) -> Void = { [weak self] _ in self?.objectWillChange.send() }
        media.objectWillChange.sink(receiveValue: forward).store(in: &bag)
        battery.objectWillChange.sink(receiveValue: forward).store(in: &bag)
        timer.objectWillChange.sink(receiveValue: forward).store(in: &bag)
        capture.objectWillChange.sink(receiveValue: forward).store(in: &bag)
    }

    var activity: LiveActivity {
        if capture.isBusy { return .recording }
        if battery.showChargingBadge { return .charging }
        if timer.isActive { return .timer }
        if media.isPlaying && media.hasTrack { return .music }
        return .none
    }

    /// Aurora colors: the album cover on Now Playing, the tab's own colors elsewhere.
    var auroraPalette: [Color] {
        if tab == .home, media.palette.count == 9 { return media.palette }
        return tab.palette
    }

    var earWidth: CGFloat { activity == .none ? 0 : max(notchSize.height + 18, 52) }
    var collapsedSize: CGSize { CGSize(width: notchSize.width + earWidth * 2, height: notchSize.height) }
    var currentSize: CGSize { isOpen ? openSize : collapsedSize }
    var topRadius: CGFloat { isOpen ? Self.openTopRadius : Self.closedTopRadius }
    var bottomRadius: CGFloat { isOpen ? 34 : 11 }
}
