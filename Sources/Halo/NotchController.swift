import AppKit
import Carbon
import SwiftUI

enum NotchGeometry {
    /// The built-in screen with a camera housing, or the main screen as a fallback.
    static func notchScreen() -> NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Size of the hardware notch. Screens without one get a virtual notch of menu-bar height.
    static func notchSize(for screen: NSScreen) -> CGSize {
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            return CGSize(width: screen.frame.width - left.width - right.width,
                          height: screen.safeAreaInsets.top)
        }
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return CGSize(width: 200, height: max(24, menuBar))
    }
}

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Allow the window to sit over the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Clicks work on the first try, even though the panel never activates the app.
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class NotchController {
    let vm: NotchViewModel
    private var screen: NSScreen
    private var panel: NotchPanel!
    private var ticker: Timer?
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var pinned = false
    private var enteredSincePin = false
    private var menuTracking = false
    private var peekID = 0
    private var hotKey: HotKey?
    private var recordKey: HotKey?
    private var monitors: [Any] = []
    private let windowSize = CGSize(width: 940, height: 380)

    init() {
        screen = NotchGeometry.notchScreen()
        vm = NotchViewModel(notchSize: NotchGeometry.notchSize(for: screen))
    }

    func start() {
        buildPanel()

        let ticker = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.relayout() }
        }
        nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTracking = true }
        }
        nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTracking = false }
        }

        vm.timer.onFinish = { [weak self] in self?.peek(tab: .timer, seconds: 6) }

        // Dev hook: post "app.halo.debug" with a tab name (or "close") to drive the notch from scripts.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("app.halo.debug"), object: nil, queue: .main) { [weak self] note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let self else { return }
                if let tab = NotchTab(rawValue: command) { self.peek(tab: tab, seconds: 30) } else { self.close() }
            }
        }

        hotKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)) { [weak self] in
            self?.toggleFromHotKey()
        }
        recordKey = HotKey(keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | optionKey)) { [weak self] in
            self?.vm.capture.toggleRecording()
        }

        // Keep the notch out of screenshots and recordings.
        vm.capture.willCapture = { [weak self] in
            guard let self else { return }
            self.close()
            self.panel.sharingType = .none
        }
        vm.capture.didCapture = { [weak self] url in
            guard let self else { return }
            self.panel.sharingType = .readOnly
            guard let url else { return }
            if self.vm.capture.addToShelf { self.vm.shelf.add(url) }
            self.peek(tab: .capture, seconds: 4)
        }

        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.keyCode == UInt16(kVK_Escape), self.vm.isOpen else { return event }
            self.close()
            return nil
        }) { monitors.append(m) }

        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.vm.isOpen, !self.openRect().contains(NSEvent.mouseLocation) else { return }
                self.close()
            }
        }) { monitors.append(m) }
    }

    // MARK: Window

    private func buildPanel() {
        let p = NotchPanel(contentRect: panelFrame(),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered,
                           defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovable = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.ignoresMouseEvents = true

        let host = NotchHostingView(rootView: NotchView(vm: vm))
        host.sizingOptions = []
        p.contentView = host
        p.setFrame(panelFrame(), display: true)
        p.orderFrontRegardless()
        panel = p
    }

    private func panelFrame() -> NSRect {
        let f = screen.frame
        return NSRect(x: f.midX - windowSize.width / 2, y: f.maxY - windowSize.height,
                      width: windowSize.width, height: windowSize.height)
    }

    private func relayout() {
        screen = NotchGeometry.notchScreen()
        vm.notchSize = NotchGeometry.notchSize(for: screen)
        panel.setFrame(panelFrame(), display: true)
    }

    /// A rect hanging from the top-center of the screen, extended slightly above the edge.
    private func topRect(width: CGFloat, height: CGFloat) -> NSRect {
        let f = screen.frame
        return NSRect(x: f.midX - width / 2, y: f.maxY - height, width: width, height: height + 4)
    }

    private func closedRect() -> NSRect {
        topRect(width: vm.collapsedSize.width + 2 * NotchViewModel.closedTopRadius + 10,
                height: vm.notchSize.height + 4)
    }

    private func openRect() -> NSRect {
        topRect(width: vm.openSize.width + 2 * NotchViewModel.openTopRadius + 16,
                height: vm.openSize.height + 12)
    }

    // MARK: Hover

    private func tick() {
        let mouse = NSEvent.mouseLocation
        if vm.isOpen {
            let inside = openRect().contains(mouse)
            if inside { enteredSincePin = true }
            let typing = panel.isKeyWindow && vm.tab == .notes
            if inside || menuTracking || vm.isDropTargeted || typing || (pinned && !enteredSincePin) {
                cancelClose()
            } else {
                scheduleClose()
            }
        } else if closedRect().contains(mouse) {
            scheduleOpen()
        } else {
            cancelOpen()
        }
    }

    private func scheduleOpen() {
        guard openWork == nil else { return }
        let dragging = NSEvent.pressedMouseButtons & 1 != 0
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.openWork = nil
                guard self.closedRect().contains(NSEvent.mouseLocation) else { return }
                if NSEvent.pressedMouseButtons & 1 != 0 { self.vm.tab = .shelf }
                self.open()
            }
        }
        openWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (dragging ? 0.05 : 0.12), execute: work)
    }

    private func cancelOpen() {
        openWork?.cancel()
        openWork = nil
    }

    private func scheduleClose() {
        guard closeWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.closeWork = nil
                self?.close()
            }
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func cancelClose() {
        closeWork?.cancel()
        closeWork = nil
    }

    func open() {
        cancelClose()
        guard !vm.isOpen else { return }
        if vm.capture.isBusy { vm.tab = .capture }
        vm.isOpen = true
        panel.ignoresMouseEvents = false
    }

    func close() {
        cancelClose()
        cancelOpen()
        pinned = false
        guard vm.isOpen else { return }
        vm.isOpen = false
        panel.ignoresMouseEvents = true
        if panel.isKeyWindow { panel.resignKey() }
    }

    /// Opens for a few seconds without the mouse (timer done, hotkey).
    private func peek(tab: NotchTab, seconds: Double) {
        vm.tab = tab
        open()
        pinned = true
        enteredSincePin = false
        peekID += 1
        let id = peekID
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.peekID == id, self.pinned, !self.enteredSincePin else { return }
                self.close()
            }
        }
    }

    private func toggleFromHotKey() {
        if vm.isOpen {
            close()
        } else {
            open()
            pinned = true
            enteredSincePin = false
            panel.makeKey()
        }
    }
}
