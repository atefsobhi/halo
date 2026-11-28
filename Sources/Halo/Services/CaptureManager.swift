import AppKit

/// Screenshots and screen recordings through the system `screencapture` tool.
@MainActor
final class CaptureManager: ObservableObject {
    enum ShotMode { case area, window, screen }

    // Screenshot options
    @Published var copyToClipboard = UserDefaults.standard.bool(forKey: "halo.cap.clipboard") {
        didSet { UserDefaults.standard.set(copyToClipboard, forKey: "halo.cap.clipboard") }
    }
    @Published var delay = UserDefaults.standard.integer(forKey: "halo.cap.delay") {
        didSet { UserDefaults.standard.set(delay, forKey: "halo.cap.delay") }
    }
    @Published var windowShadow = !UserDefaults.standard.bool(forKey: "halo.cap.noShadow") {
        didSet { UserDefaults.standard.set(!windowShadow, forKey: "halo.cap.noShadow") }
    }
    @Published var addToShelf = !UserDefaults.standard.bool(forKey: "halo.cap.noShelf") {
        didSet { UserDefaults.standard.set(!addToShelf, forKey: "halo.cap.noShelf") }
    }

    // Recording options
    @Published var recordMic = UserDefaults.standard.bool(forKey: "halo.rec.mic") {
        didSet { UserDefaults.standard.set(recordMic, forKey: "halo.rec.mic") }
    }
    @Published var showClicks = !UserDefaults.standard.bool(forKey: "halo.rec.noClicks") {
        didSet { UserDefaults.standard.set(!showClicks, forKey: "halo.rec.noClicks") }
    }
    @Published var recordCursor = !UserDefaults.standard.bool(forKey: "halo.rec.noCursor") {
        didSet { UserDefaults.standard.set(!recordCursor, forKey: "halo.rec.noCursor") }
    }
    @Published var countdownEnabled = !UserDefaults.standard.bool(forKey: "halo.rec.noCountdown") {
        didSet { UserDefaults.standard.set(!countdownEnabled, forKey: "halo.rec.noCountdown") }
    }

    @Published private(set) var isRecording = false
    @Published private(set) var recordingStart: Date?
    @Published private(set) var countdown: Int?
    @Published private(set) var lastCapture: URL?
    @Published private(set) var flash: String?

    /// Called before a capture starts (close the notch, hide it from the capture).
    var willCapture: (() -> Void)?
    /// Called after a capture ends, with the saved file if any.
    var didCapture: ((URL?) -> Void)?

    private var recorder: Process?
    private var countdownTimer: Timer?

    var isBusy: Bool { isRecording || countdown != nil }

    var saveFolder: URL {
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            let url = URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    }

    // MARK: Screenshot

    func screenshot(_ mode: ShotMode) {
        willCapture?()
        var args: [String] = []
        switch mode {
        case .area: args += ["-i", "-s"]
        case .window: args += ["-i", "-w"] + (windowShadow ? [] : ["-o"])
        case .screen: args += ["-C"]
        }
        if delay > 0 { args += ["-T", "\(delay)"] }

        if copyToClipboard {
            args.append("-c")
            run(args) { [weak self] in
                self?.didCapture?(nil)
                self?.showFlash("Copied to clipboard")
            }
            return
        }
        let url = saveFolder.appendingPathComponent("Screenshot \(Self.stamp()).png")
        run(args + [url.path]) { [weak self] in
            self?.finish(url)
        }
    }

    // MARK: Recording

    func toggleRecording() {
        if isRecording || countdown != nil { stopRecording() } else { startRecording() }
    }

    /// Full-screen recording that Halo controls (timer in the notch, stop from the notch or ⌃⌥R).
    func startRecording() {
        guard !isBusy else { return }
        willCapture?()
        if countdownEnabled {
            countdown = 3
            countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let n = self.countdown else { return }
                    if n <= 1 {
                        self.countdownTimer?.invalidate()
                        self.countdown = nil
                        self.beginRecording()
                    } else {
                        self.countdown = n - 1
                    }
                }
            }
        } else {
            beginRecording()
        }
    }

    /// Area or window recording with the system toolbar (it shows its own stop button).
    func recordWithSystemToolbar() {
        guard !isBusy else { return }
        willCapture?()
        let url = saveFolder.appendingPathComponent("Screen Recording \(Self.stamp()).mov")
        var args = ["-i", "-U", "-J", "video"]
        if recordMic { args.append("-g") }
        if showClicks { args.append("-k") }
        run(args + [url.path]) { [weak self] in
            self?.finish(url)
        }
    }

    private func beginRecording() {
        let url = saveFolder.appendingPathComponent("Screen Recording \(Self.stamp()).mov")
        var args = ["-v", "-x", "-D", "1"]
        if recordCursor { args.append("-C") }
        if showClicks { args.append("-k") }
        if recordMic { args.append("-g") }
        isRecording = true
        recordingStart = Date()
        recorder = run(args + [url.path]) { [weak self] in
            guard let self else { return }
            self.isRecording = false
            self.recordingStart = nil
            self.recorder = nil
            self.finish(url)
        }
        if recorder == nil {
            isRecording = false
            recordingStart = nil
        }
    }

    func stopRecording() {
        if countdown != nil {
            countdownTimer?.invalidate()
            countdown = nil
            didCapture?(nil)
            return
        }
        recorder?.interrupt() // SIGINT makes screencapture finish and save the file
    }

    // MARK: After capture

    func open(_ url: URL) { NSWorkspace.shared.open(url) }
    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func copy(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        if let image = NSImage(contentsOf: url) { pb.writeObjects([image]) }
        showFlash("Copied")
    }

    private func finish(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            lastCapture = url
            didCapture?(url)
        } else {
            didCapture?(nil)
        }
    }

    private func showFlash(_ text: String) {
        flash = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            MainActor.assumeIsolated {
                if self?.flash == text { self?.flash = nil }
            }
        }
    }

    @discardableResult
    private func run(_ args: [String], completion: @escaping @MainActor () -> Void) -> Process? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.terminationHandler = { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { completion() } }
        }
        // Give the notch a moment to close so it isn't in the shot.
        do {
            try p.run()
            return p
        } catch {
            NSSound.beep()
            completion()
            return nil
        }
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f.string(from: Date())
    }
}
