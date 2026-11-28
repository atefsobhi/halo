import AppKit
import SwiftUI

/// Now Playing for Apple Music and Spotify.
/// Track changes arrive through their distributed notifications (no permission needed);
/// artwork, position and controls go through AppleScript (asks for Automation once).
@MainActor
final class MediaController: ObservableObject {
    enum Player: String {
        case music = "Music"
        case spotify = "Spotify"

        var bundleID: String { self == .music ? "com.apple.Music" : "com.spotify.client" }
        var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
        var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
        var icon: NSImage? { appURL.map { NSWorkspace.shared.icon(forFile: $0.path) } }

        func activate() {
            guard let url = appURL else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @Published private(set) var player: Player?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var accent: Color = .white
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var volume: Double = 50
    /// nil when the player can't favorite from outside (Spotify).
    @Published private(set) var isFavorite: Bool?
    /// 9 saturated colors from the cover, for the Aurora background.
    @Published private(set) var palette: [Color] = []
    @Published private var position: Double = 0
    private var positionDate = Date()
    private var artworkKey = ""
    private var lastVolumeSend = Date.distantPast
    private var demoMode = false

    enum RepeatMode {
        case off, all, one
        var musicValue: String {
            switch self {
            case .off: return "off"
            case .all: return "all"
            case .one: return "one"
            }
        }
    }

    var hasTrack: Bool { !title.isEmpty }

    /// Two or three colors from the cover for gradients; a vivid default otherwise.
    var accentColors: [Color] {
        palette.count >= 9 ? [palette[0], palette[4], palette[8]]
            : [Color(red: 1, green: 0.3, blue: 0.55), Color(red: 0.55, green: 0.3, blue: 1)]
    }

    var elapsed: Double {
        let e = position + (isPlaying ? Date().timeIntervalSince(positionDate) : 0)
        return duration > 0 ? min(max(e, 0), duration) : max(e, 0)
    }

    init() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(musicChanged(_:)),
                        name: Notification.Name("com.apple.Music.playerInfo"), object: nil)
        dnc.addObserver(self, selector: #selector(spotifyChanged(_:)),
                        name: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appTerminated(_:)),
                                                          name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    @objc private func musicChanged(_ n: Notification) { apply(n.userInfo, from: .music) }
    @objc private func spotifyChanged(_ n: Notification) { apply(n.userInfo, from: .spotify) }

    @objc private func appTerminated(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == player?.bundleID else { return }
        clear()
    }

    private func apply(_ info: [AnyHashable: Any]?, from source: Player) {
        guard !demoMode, let info else { return }
        let state = (info["Player State"] as? String) ?? ""
        if state == "Stopped" {
            if player == source { clear() }
            return
        }
        // Don't let a paused player steal the notch from one that is playing.
        if source != player, isPlaying, state != "Playing" { return }

        player = source
        if let name = info["Name"] as? String { title = name }
        artist = (info["Artist"] as? String) ?? ""
        isPlaying = state == "Playing"
        if let total = (info["Total Time"] as? NSNumber) ?? (info["Duration"] as? NSNumber) {
            duration = total.doubleValue / 1000
        }
        if let pos = info["Playback Position"] as? NSNumber {
            position = pos.doubleValue
            positionDate = Date()
        }
        refresh()
    }

    /// Reads exact state, position and artwork from whichever player is running.
    func refresh() {
        guard !demoMode else { return }
        let running: [Player] = [.spotify, .music].filter(\.isRunning)
        var best: (Player, NSAppleEventDescriptor)?
        for p in running {
            let script = "tell application \"\(p.rawValue)\" to get {player state as string, name of current track, artist of current track, duration of current track, player position}"
            guard let d = run(script) else { continue }
            let playing = d.atIndex(1)?.stringValue == "playing"
            if best == nil || playing { best = (p, d) }
            if playing { break }
        }
        guard let best else {
            if running.isEmpty { clear() }
            return
        }
        let (p, d) = best
        player = p
        title = d.atIndex(2)?.stringValue ?? title
        artist = d.atIndex(3)?.stringValue ?? artist
        let dur = d.atIndex(4)?.doubleValue ?? 0
        duration = p == .spotify ? dur / 1000 : dur
        position = d.atIndex(5)?.doubleValue ?? 0
        positionDate = Date()
        isPlaying = d.atIndex(1)?.stringValue == "playing"
        loadArtwork(for: p)
        loadExtras(for: p)
    }

    private func loadExtras(for p: Player) {
        switch p {
        case .music:
            if let d = run("tell application \"Music\" to get {shuffle enabled, song repeat as string, sound volume}") {
                shuffle = d.atIndex(1)?.booleanValue ?? false
                switch d.atIndex(2)?.stringValue {
                case "all": repeatMode = .all
                case "one": repeatMode = .one
                default: repeatMode = .off
                }
                volume = Double(d.atIndex(3)?.int32Value ?? 50)
            }
            isFavorite = run("tell application \"Music\" to get favorited of current track")?.booleanValue
                ?? run("tell application \"Music\" to get loved of current track")?.booleanValue
        case .spotify:
            if let d = run("tell application \"Spotify\" to get {shuffling, repeating, sound volume}") {
                shuffle = d.atIndex(1)?.booleanValue ?? false
                repeatMode = (d.atIndex(2)?.booleanValue ?? false) ? .all : .off
                volume = Double(d.atIndex(3)?.int32Value ?? 50)
            }
            isFavorite = nil
        }
    }

    // MARK: Seek, shuffle, repeat, volume, favorite

    func seek(to seconds: Double) {
        guard let p = player else { return }
        let target = min(max(0, seconds), max(duration - 1, 0))
        position = target
        positionDate = Date()
        run("tell application \"\(p.rawValue)\" to set player position to \(target)")
    }

    func skip(by delta: Double) { seek(to: elapsed + delta) }

    func toggleShuffle() {
        guard let p = player else { return }
        shuffle.toggle()
        run(p == .music
            ? "tell application \"Music\" to set shuffle enabled to \(shuffle)"
            : "tell application \"Spotify\" to set shuffling to \(shuffle)")
    }

    func cycleRepeat() {
        guard let p = player else { return }
        switch p {
        case .music:
            repeatMode = repeatMode == .off ? .all : (repeatMode == .all ? .one : .off)
            run("tell application \"Music\" to set song repeat to \(repeatMode.musicValue)")
        case .spotify:
            repeatMode = repeatMode == .off ? .all : .off
            run("tell application \"Spotify\" to set repeating to \(repeatMode != .off)")
        }
    }

    func setVolume(_ value: Double, commit: Bool) {
        volume = value
        guard let p = player, commit || Date().timeIntervalSince(lastVolumeSend) > 0.08 else { return }
        lastVolumeSend = Date()
        run("tell application \"\(p.rawValue)\" to set sound volume to \(Int(value.rounded()))")
    }

    func toggleFavorite() {
        guard player == .music, let fav = isFavorite else { return }
        isFavorite = !fav
        if run("tell application \"Music\" to set favorited of current track to \(!fav)") == nil {
            run("tell application \"Music\" to set loved of current track to \(!fav)")
        }
    }

    /// Sample track for screenshots (nothing from the real player is shown).
    func loadDemo() {
        demoMode = true
        player = .music
        title = "Golden Hour Drive"
        artist = "The Night Signals"
        duration = 224
        position = 81
        positionDate = Date()
        isPlaying = true
        shuffle = true
        repeatMode = .all
        volume = 72
        isFavorite = true
        let art = NSImage(size: NSSize(width: 600, height: 600), flipped: false) { rect in
            let colors = [NSColor(srgbRed: 1, green: 0.42, blue: 0.3, alpha: 1), NSColor(srgbRed: 0.85, green: 0.2, blue: 0.6, alpha: 1),
                          NSColor(srgbRed: 0.3, green: 0.15, blue: 0.7, alpha: 1)]
            NSGradient(colors: colors)?.draw(in: rect, angle: -60)
            NSColor(srgbRed: 1, green: 0.85, blue: 0.4, alpha: 0.95).setFill()
            NSBezierPath(ovalIn: NSRect(x: 190, y: 250, width: 220, height: 220)).fill()
            NSColor(srgbRed: 0.12, green: 0.05, blue: 0.25, alpha: 0.9).setFill()
            let hills = NSBezierPath()
            hills.move(to: NSPoint(x: 0, y: 0))
            hills.line(to: NSPoint(x: 0, y: 220))
            hills.curve(to: NSPoint(x: 600, y: 200), controlPoint1: NSPoint(x: 200, y: 330), controlPoint2: NSPoint(x: 380, y: 90))
            hills.line(to: NSPoint(x: 600, y: 0))
            hills.close()
            hills.fill()
            return true
        }
        setArtwork(art)
    }

    // MARK: Controls

    func playPause() {
        guard let p = player ?? [.spotify, .music].first(where: \.isRunning) else {
            run("tell application \"Music\" to play")
            return
        }
        position = elapsed
        positionDate = Date()
        isPlaying.toggle()
        run("tell application \"\(p.rawValue)\" to playpause")
        refreshSoon()
    }

    func next() { send("next track") }
    func previous() { send("previous track") }

    private func send(_ command: String) {
        guard let p = player else { return }
        run("tell application \"\(p.rawValue)\" to \(command)")
        refreshSoon()
    }

    private func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    // MARK: Artwork

    private func loadArtwork(for p: Player) {
        let key = "\(p.rawValue)|\(title)|\(artist)"
        guard key != artworkKey else { return }
        artworkKey = key
        switch p {
        case .music:
            let data = run("tell application \"Music\" to get raw data of artwork 1 of current track")?.data
            setArtwork(data.flatMap { NSImage(data: $0) })
        case .spotify:
            guard let s = run("tell application \"Spotify\" to get artwork url of current track")?.stringValue,
                  let url = URL(string: s) else {
                setArtwork(nil)
                return
            }
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.artworkKey == key else { return }
                        self.setArtwork(data.flatMap { NSImage(data: $0) })
                    }
                }
            }.resume()
        }
    }

    private func setArtwork(_ image: NSImage?) {
        artwork = image
        accent = image?.averageColor.map { Color(nsColor: $0.vivid) } ?? .white
        palette = image?.colorGrid(3).map { Color(nsColor: $0.saturated) } ?? []
    }

    private func clear() {
        player = nil
        title = ""
        artist = ""
        isPlaying = false
        duration = 0
        position = 0
        artworkKey = ""
        setArtwork(nil)
    }

    @discardableResult
    private func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }
}

extension NSImage {
    /// Average color, used to tint the glow and the audio bars.
    var averageColor: NSColor? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard ok else { return nil }
        return NSColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
    }
}

extension NSImage {
    /// The image shrunk to n×n pixels: a cheap palette.
    func colorGrid(_ n: Int) -> [NSColor] {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return [] }
        return (0..<(n * n)).map { i in
            NSColor(red: CGFloat(px[i * 4]) / 255, green: CGFloat(px[i * 4 + 1]) / 255,
                    blue: CGFloat(px[i * 4 + 2]) / 255, alpha: 1)
        }
    }
}

extension NSColor {
    /// Pushed toward full saturation for the Aurora background; greys stay grey.
    var saturated: NSColor {
        guard let c = usingColorSpace(.deviceRGB) else { return self }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let sat = s < 0.08 ? s : min(1, max(s * 1.5, 0.65))
        return NSColor(hue: h, saturation: sat, brightness: max(b, 0.7), alpha: 1)
    }

    /// Same hue, but bright enough to read on a dark notch.
    var vivid: NSColor {
        guard let c = usingColorSpace(.deviceRGB) else { return self }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: min(1, s * 1.25), brightness: max(b, 0.8), alpha: 1)
    }
}
