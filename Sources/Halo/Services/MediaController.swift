import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import Darwin
import SwiftUI

/// Now Playing for Apple Music, Spotify, and any other app playing system audio.
/// Music & Spotify use distributed notifications + AppleScript for rich metadata;
/// all other apps (browsers, VLC, etc.) are detected via CoreAudio's process list.
@MainActor
final class MediaController: ObservableObject {
    struct ExternalSource: Equatable {
        let pid: pid_t
        let bundleID: String?
        let name: String
        let url: URL?
        /// The process actually producing audio when it differs from the app (Quick Look, WebKit, …).
        var audioPID: pid_t? = nil
    }

    /// Everything the player knows about the current track. Fields are optional
    /// because Music, Spotify and external apps expose different amounts of data.
    struct TrackMetadata: Equatable {
        var album: String?
        var albumArtist: String?
        var genre: String?
        var year: Int?
        var trackNumber: Int?
        var trackCount: Int?
        var discNumber: Int?
        var discCount: Int?
        var composer: String?
        var format: String?
        var bitRate: Int?       // kbps
        var sampleRate: Int?    // Hz
        var channels: Int?
        var fileURL: URL?
        var webURL: URL?
        var lyrics: String?
        var upNextTitle: String?
        var upNextArtist: String?

        var summary: String? {
            var parts: [String] = []
            if let album, !album.isEmpty { parts.append(album) }
            else if let albumArtist, !albumArtist.isEmpty { parts.append(albumArtist) }
            if let year { parts.append(String(year)) }
            if let genre, !genre.isEmpty { parts.append(genre) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }

        var trackText: String? {
            guard let trackNumber else { return nil }
            guard let trackCount, trackCount > 0 else { return "\(trackNumber)" }
            return "\(trackNumber) of \(trackCount)"
        }

        var discText: String? {
            guard let discNumber else { return nil }
            guard let discCount, discCount > 1 else { return "\(discNumber)" }
            return "\(discNumber) of \(discCount)"
        }

        var bitRateText: String? { bitRate.map { "\($0) kbps" } }

        var sampleRateText: String? {
            guard let sampleRate else { return nil }
            return String(format: "%.1f kHz", Double(sampleRate) / 1000)
        }

        var channelsText: String? {
            guard let channels else { return nil }
            switch channels {
            case 1: return "Mono"
            case 2: return "Stereo"
            default: return "\(channels) channels"
            }
        }

        var hasDetails: Bool {
            album != nil || albumArtist != nil || genre != nil || year != nil
                || trackNumber != nil || discNumber != nil || composer != nil
                || format != nil || bitRate != nil || sampleRate != nil || channels != nil
                || fileURL != nil || webURL != nil || lyrics != nil || upNextTitle != nil
        }
    }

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

    /// Pauses playback after a delay or when the current track ends.
    enum SleepTimer: Equatable {
        case minutes(endsAt: Date)
        case endOfTrack
    }

    @Published private(set) var player: Player?
    @Published private(set) var externalSource: ExternalSource?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var metadata = TrackMetadata()
    @Published private(set) var isMuted = false
    @Published private(set) var playbackSpeed: Double = 1
    @Published private(set) var accent: Color = .white
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var volume: Double = 50
    /// nil when the player can't favorite from outside (Spotify).
    @Published private(set) var isFavorite: Bool?
    /// 9 saturated colors from the cover, for the Aurora background.
    @Published private(set) var palette: [Color] = []
    @Published private(set) var sleepTimer: SleepTimer?
    @Published private var position: Double = 0
    private var positionDate = Date()
    private var artworkKey = ""
    private var metadataKey = ""
    private var volumeBeforeMute: Double = 50
    private var lastVolumeSend = Date.distantPast
    private var demoMode = false
    private var audioPollTimer: Timer?
    private var externalSilentSince: Date?
    private var externalPausedByUser = false
    private var externalPauseGraceUntil = Date.distantPast
    private var deniedBrowserScripts = Set<String>()
    private var lastBrowserTitleCheck = Date.distantPast
    private var cachedBrowserTitle: (bundleID: String, title: String)?
    private var sleepTrackKey: String?
    private var sleepSkipGraceUntil = Date.distantPast

    var sourceName: String? { player?.rawValue ?? externalSource?.name }
    var sourceIcon: NSImage? {
        if let player { return player.icon }
        if let externalSource { return Self.icon(for: externalSource) }
        return nil
    }

    /// Music is always installed; Spotify only when the app exists.
    var installedPlayers: [Player] { [.music, .spotify].filter { $0.appURL != nil } }
    var runningPlayers: [Player] { [.spotify, .music].filter(\.isRunning) }
    func open(_ player: Player) { player.activate() }

    var sleepTimerEnd: Date? {
        if case .minutes(let end) = sleepTimer { return end }
        return nil
    }

    var isSleepTimerActive: Bool { sleepTimer != nil }

    var sleepsAfterTrack: Bool {
        if case .endOfTrack = sleepTimer { return true }
        return false
    }

    /// Only full apps have a real icon. XPC helpers (Quick Look, WebKit, …) hand back
    /// macOS's generic white app icon, which looked like a white cube in the notch.
    private static func icon(for source: ExternalSource) -> NSImage? {
        if let url = source.url, url.pathExtension == "app", appHasIcon(at: url) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        if let app = NSRunningApplication(processIdentifier: source.pid),
           app.activationPolicy == .regular,
           let url = app.bundleURL, appHasIcon(at: url) {
            return app.icon
        }
        return nil
    }

    /// An app bundle without an icon resource gets macOS's generic app icon.
    /// Anything that would draw that is better off showing the music note.
    private static func appHasIcon(at url: URL) -> Bool {
        guard let info = Bundle(url: url)?.infoDictionary else { return false }
        return info["CFBundleIconFile"] != nil
            || info["CFBundleIconName"] != nil
            || info["CFBundleIcons"] != nil
    }

    func activateSource() {
        if let player {
            player.activate()
            return
        }
        guard let ext = externalSource else { return }
        if let app = NSRunningApplication(processIdentifier: ext.pid) {
            app.activate()
        } else if let url = ext.url {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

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
        startAudioSourcePolling()
    }

    @objc private func musicChanged(_ n: Notification) { apply(n.userInfo, from: .music) }
    @objc private func spotifyChanged(_ n: Notification) { apply(n.userInfo, from: .spotify) }

    @objc private func appTerminated(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if app.bundleIdentifier == player?.bundleID {
            clear()
            pollExternalAudioSources()
        } else if app.processIdentifier == externalSource?.pid {
            clear()
        }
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

        externalSource = nil
        externalSilentSince = nil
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
        checkSleepTimer()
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
            if running.isEmpty && externalSource == nil { clear() }
            pollExternalAudioSources()
            return
        }
        let (p, d) = best
        let playing = d.atIndex(1)?.stringValue == "playing"
        if !playing, let active = findActiveExternalAudioSource() {
            applyExternalSource(active)
            return
        }
        externalSource = nil
        externalSilentSince = nil
        player = p
        title = d.atIndex(2)?.stringValue ?? title
        artist = d.atIndex(3)?.stringValue ?? artist
        let dur = d.atIndex(4)?.doubleValue ?? 0
        duration = p == .spotify ? dur / 1000 : dur
        position = d.atIndex(5)?.doubleValue ?? 0
        positionDate = Date()
        isPlaying = playing
        loadArtwork(for: p)
        loadExtras(for: p)
        loadMetadata(for: p)
        checkSleepTimer()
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
                isMuted = volume == 0
            }
            isFavorite = run("tell application \"Music\" to get favorited of current track")?.booleanValue
                ?? run("tell application \"Music\" to get loved of current track")?.booleanValue
        case .spotify:
            if let d = run("tell application \"Spotify\" to get {shuffling, repeating, sound volume}") {
                shuffle = d.atIndex(1)?.booleanValue ?? false
                repeatMode = (d.atIndex(2)?.booleanValue ?? false) ? .all : .off
                volume = Double(d.atIndex(3)?.int32Value ?? 50)
                isMuted = volume == 0
            }
            isFavorite = nil
        }
    }

    // MARK: Metadata

    private func loadMetadata(for p: Player) {
        let key = "\(p.rawValue)|\(title)|\(artist)"
        guard key != metadataKey else { return }
        metadataKey = key
        switch p {
        case .music: loadMusicMetadata()
        case .spotify: loadSpotifyMetadata()
        }
    }

    private func loadMusicMetadata() {
        let script = """
        tell application "Music"
            if player state is stopped then return {}
            set t to current track
            set loc to ""
            try
                set loc to POSIX path of (location of t as alias)
            end try
            set lyr to ""
            try
                set lyr to lyrics of t
            end try
            set nxt to ""
            set nxtArtist to ""
            try
                set pl to current playlist
                set i to index of t
                if i < (count of tracks of pl) then
                    set n to track (i + 1) of pl
                    set nxt to name of n
                    set nxtArtist to artist of n
                end if
            end try
            return {album of t, album artist of t, genre of t, year of t, track number of t, track count of t, disc number of t, disc count of t, composer of t, kind of t, bit rate of t, sample rate of t, loc, lyr, nxt, nxtArtist}
        end tell
        """
        guard let d = run(script) else { return }
        var m = TrackMetadata()
        m.album = nonEmpty(d.atIndex(1)?.stringValue)
        m.albumArtist = nonEmpty(d.atIndex(2)?.stringValue)
        m.genre = nonEmpty(d.atIndex(3)?.stringValue)
        m.year = positive(d.atIndex(4)?.int32Value)
        m.trackNumber = positive(d.atIndex(5)?.int32Value)
        m.trackCount = positive(d.atIndex(6)?.int32Value)
        m.discNumber = positive(d.atIndex(7)?.int32Value)
        m.discCount = positive(d.atIndex(8)?.int32Value)
        m.composer = nonEmpty(d.atIndex(9)?.stringValue)
        m.format = nonEmpty(d.atIndex(10)?.stringValue)
        m.bitRate = positive(d.atIndex(11)?.int32Value)
        m.sampleRate = positive(d.atIndex(12)?.int32Value)
        if let path = nonEmpty(d.atIndex(13)?.stringValue) {
            m.fileURL = URL(fileURLWithPath: path)
        }
        m.lyrics = nonEmpty(d.atIndex(14)?.stringValue)
        m.upNextTitle = nonEmpty(d.atIndex(15)?.stringValue)
        m.upNextArtist = nonEmpty(d.atIndex(16)?.stringValue)
        fillTechnicalInfo(&m)
        metadata = m
    }

    /// Music exposes bit rate and sample rate, but not channel count. Read the file's
    /// stream format for the missing pieces instead of leaving blank rows.
    private func fillTechnicalInfo(_ m: inout TrackMetadata) {
        guard let url = m.fileURL else { return }
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr,
              let file else { return }
        defer { AudioFileClose(file) }

        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &asbd) == noErr {
            if m.channels == nil, asbd.mChannelsPerFrame > 0 {
                m.channels = Int(asbd.mChannelsPerFrame)
            }
            if m.sampleRate == nil, asbd.mSampleRate > 0 {
                m.sampleRate = Int(asbd.mSampleRate.rounded())
            }
        }
        if m.bitRate == nil {
            var bitRate: UInt32 = 0
            var bitRateSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioFileGetProperty(file, kAudioFilePropertyBitRate, &bitRateSize, &bitRate) == noErr,
               bitRate > 0 {
                m.bitRate = Int((Double(bitRate) / 1000).rounded())
            }
        }
    }

    private func loadSpotifyMetadata() {
        let script = """
        tell application "Spotify"
            if player state is stopped then return {}
            set t to current track
            set aa to ""
            try
                set aa to album artist of t
            end try
            return {album of t, aa, disc number of t, track number of t, id of t}
        end tell
        """
        guard let d = run(script) else { return }
        var m = TrackMetadata()
        m.album = nonEmpty(d.atIndex(1)?.stringValue)
        m.albumArtist = nonEmpty(d.atIndex(2)?.stringValue)
        m.discNumber = positive(d.atIndex(3)?.int32Value)
        m.trackNumber = positive(d.atIndex(4)?.int32Value)
        if let raw = nonEmpty(d.atIndex(5)?.stringValue) {
            if raw.hasPrefix("spotify:track:") {
                m.webURL = URL(string: "https://open.spotify.com/track/" + String(raw.dropFirst("spotify:track:".count)))
            } else if raw.hasPrefix("https://") || raw.hasPrefix("http://") {
                m.webURL = URL(string: raw)
            }
        }
        metadata = m
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private func positive(_ value: Int32?) -> Int? {
        guard let value, value > 0 else { return nil }
        return Int(value)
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
        isMuted = value <= 0
        guard let p = player, commit || Date().timeIntervalSince(lastVolumeSend) > 0.08 else { return }
        lastVolumeSend = Date()
        run("tell application \"\(p.rawValue)\" to set sound volume to \(Int(value.rounded()))")
    }

    func toggleMute() {
        guard player != nil else { return }
        if isMuted {
            let restored = volumeBeforeMute > 0 ? volumeBeforeMute : 50
            setVolume(restored, commit: true)
        } else {
            volumeBeforeMute = max(volume, 1)
            setVolume(0, commit: true)
        }
    }

    /// MediaRemote's speed API is the only one Music/Spotify expose; some clients ignore it.
    func setPlaybackSpeed(_ speed: Double) {
        playbackSpeed = speed
        Self.mrSetSpeed?(Float(speed))
    }

    func revealFile() {
        guard let url = metadata.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyFilePath() {
        guard let path = metadata.fileURL?.path else { return }
        copyToPasteboard(path)
    }

    func toggleFavorite() {
        guard player == .music, let fav = isFavorite else { return }
        isFavorite = !fav
        if run("tell application \"Music\" to set favorited of current track to \(!fav)") == nil {
            run("tell application \"Music\" to set loved of current track to \(!fav)")
        }
    }

    // MARK: Copy actions

    func copyTrackInfo() {
        guard hasTrack else { return }
        copyToPasteboard(artist.isEmpty ? title : "\(artist) — \(title)")
    }

    func copyAlbum() {
        guard let album = metadata.album, !album.isEmpty else { return }
        copyToPasteboard(album)
    }

    func copyTrackLink() {
        if let webURL = metadata.webURL {
            copyToPasteboard(webURL.absoluteString)
        } else {
            copyFilePath()
        }
    }

    private func copyToPasteboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    // MARK: Sleep timer

    func setSleepTimer(minutes: Int) {
        let seconds = TimeInterval(max(1, minutes)) * 60
        sleepTimer = .minutes(endsAt: Date().addingTimeInterval(seconds))
        sleepTrackKey = nil
        sleepSkipGraceUntil = .distantPast
    }

    /// Pause when the current song finishes. Tapping it again cancels.
    func toggleSleepAfterTrack() {
        guard hasTrack else { return }
        if sleepsAfterTrack {
            cancelSleepTimer()
            return
        }
        sleepTimer = .endOfTrack
        sleepTrackKey = currentTrackKey
        sleepSkipGraceUntil = .distantPast
    }

    func cancelSleepTimer() {
        sleepTimer = nil
        sleepTrackKey = nil
        sleepSkipGraceUntil = .distantPast
    }

    private var currentTrackKey: String {
        "\(player?.rawValue ?? externalSource?.bundleID ?? "")|\(title)|\(artist)"
    }

    private func checkSleepTimer() {
        guard let timer = sleepTimer else { return }
        switch timer {
        case .minutes(let end):
            guard Date() >= end else { return }
            sleepTimer = nil
            sleepTrackKey = nil
            if isPlaying { playPause() }
        case .endOfTrack:
            // Manual skips shouldn't immediately pause the song the user skipped to.
            if Date() < sleepSkipGraceUntil {
                sleepTrackKey = currentTrackKey
                return
            }
            guard let armed = sleepTrackKey else {
                sleepTrackKey = currentTrackKey
                return
            }
            guard currentTrackKey != armed else { return }
            sleepTimer = nil
            sleepTrackKey = nil
            if isPlaying { playPause() }
        }
    }

    /// User-initiated skips should keep "end of track" armed for the newly chosen song.
    private func rearmSleepTimerAfterSkip() {
        guard sleepsAfterTrack else { return }
        sleepSkipGraceUntil = Date().addingTimeInterval(2.5)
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
        isMuted = false
        playbackSpeed = 1
        sleepTimer = nil
        sleepTrackKey = nil
        sleepSkipGraceUntil = .distantPast
        metadataKey = "demo"
        metadata = TrackMetadata(
            album: "Night Drive",
            albumArtist: "The Night Signals",
            genre: "Synthwave",
            year: 2024,
            trackNumber: 3,
            trackCount: 10,
            discNumber: 1,
            discCount: 1,
            composer: "A. Rivera",
            format: "Apple Lossless audio file",
            bitRate: 921,
            sampleRate: 44100,
            channels: 2,
            fileURL: URL(fileURLWithPath: "/Users/demo/Music/Night Drive/03 Golden Hour Drive.m4a"),
            lyrics: "Headlights on the coast road\nChasing every color of the night\nWe don't need a place to go\nJust the hum of the stereo",
            upNextTitle: "Neon Coast",
            upNextArtist: "The Night Signals"
        )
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
        if let p = player {
            position = elapsed
            positionDate = Date()
            isPlaying.toggle()
            run("tell application \"\(p.rawValue)\" to playpause")
            refreshSoon()
            return
        }
        if externalSource != nil {
            let willPlay = !isPlaying
            isPlaying = willPlay
            externalPausedByUser = !willPlay
            externalPauseGraceUntil = willPlay ? .distantPast : Date().addingTimeInterval(1.5)
            externalSilentSince = nil
            // Quick Look audio previews ignore MediaRemote; they use the space bar.
            if let ext = externalSource,
               let qlPID = quickLookPID(for: ext),
               toggleQuickLookPlayback(pid: qlPID) {
                return
            }
            // MRMediaRemoteSendCommand: 0 = play, 1 = pause, 2 = togglePlayPause
            if !sendMediaRemoteCommand(willPlay ? 0 : 1) {
                if !sendMediaRemoteCommand(2) {
                    sendMediaKey(16) // NX_KEYTYPE_PLAY
                }
            }
            return
        }
        guard let p = [Player.spotify, .music].first(where: \.isRunning) else {
            run("tell application \"Music\" to play")
            return
        }
        position = elapsed
        positionDate = Date()
        isPlaying.toggle()
        run("tell application \"\(p.rawValue)\" to playpause")
        refreshSoon()
    }

    func next() {
        if player != nil { send("next track") }
        else if externalSource != nil {
            if !sendMediaRemoteCommand(4) { sendMediaKey(17) } // 4 = nextTrack
        }
        rearmSleepTimerAfterSkip()
    }

    func previous() {
        if player != nil { send("previous track") }
        else if externalSource != nil {
            if !sendMediaRemoteCommand(5) { sendMediaKey(18) } // 5 = previousTrack
        }
        rearmSleepTimerAfterSkip()
    }

    private static let mediaRemoteLib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)
    private typealias MRSendCommandFn = @convention(c) (UInt32, CFDictionary?) -> Bool
    private static let mrSendCommand: MRSendCommandFn? = mediaRemoteLib
        .flatMap { dlsym($0, "MRMediaRemoteSendCommand") }
        .map { unsafeBitCast($0, to: MRSendCommandFn.self) }

    private typealias MRSetSpeedFn = @convention(c) (Float) -> Void
    private static let mrSetSpeed: MRSetSpeedFn? = mediaRemoteLib
        .flatMap { dlsym($0, "MRMediaRemoteSetPlaybackSpeed") }
        .map { unsafeBitCast($0, to: MRSetSpeedFn.self) }

    @discardableResult
    private func sendMediaRemoteCommand(_ command: UInt32) -> Bool {
        Self.mrSendCommand?(command, nil) ?? false
    }

    /// Quick Look audio plays in a helper XPC process, so send the space key it listens to.
    private func quickLookPID(for source: ExternalSource) -> pid_t? {
        if source.bundleID?.hasPrefix("com.apple.quicklook") == true {
            return source.audioPID ?? source.pid
        }
        if source.bundleID == "com.apple.finder", let helper = source.audioPID {
            return helper
        }
        return nil
    }

    private func toggleQuickLookPlayback(pid: pid_t) -> Bool {
        // Accessibility can press the actual transport button without stealing focus.
        if let button = quickLookTransportButton(in: AXUIElementCreateApplication(pid)),
           AXUIElementPerformAction(button, kAXPressAction as CFString) == .success {
            return true
        }
        // Fallback: Quick Look also toggles playback with the space bar.
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0x31, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0x31, keyDown: false) else {
            return false
        }
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    /// Walks the Quick Look accessibility tree looking for its play/pause transport button.
    private func quickLookTransportButton(in element: AXUIElement, depth: Int = 0) -> AXUIElement? {
        guard depth < 12 else { return nil }
        if let role = axString(element, kAXRoleAttribute), role == kAXButtonRole as String {
            let haystack = [
                axString(element, kAXTitleAttribute),
                axString(element, kAXDescriptionAttribute),
                axString(element, kAXHelpAttribute),
                axString(element, kAXIdentifierAttribute),
            ]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
            if haystack.contains("play") || haystack.contains("pause") {
                return element
            }
        }
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return nil }
        for child in children {
            if let found = quickLookTransportButton(in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    private func axString(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func sendMediaKey(_ keyCode: Int) {
        for state in [0x0A, 0x0B] {
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: 0x0A00),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: (keyCode << 16) | (state << 8),
                data2: -1
            )
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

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
        externalSource = nil
        externalSilentSince = nil
        externalPausedByUser = false
        title = ""
        artist = ""
        isPlaying = false
        duration = 0
        position = 0
        artworkKey = ""
        metadataKey = ""
        metadata = TrackMetadata()
        playbackSpeed = 1
        sleepTimer = nil
        sleepTrackKey = nil
        sleepSkipGraceUntil = .distantPast
        setArtwork(nil)
    }

    // MARK: Universal Audio Source Detection

    private static let ignoredBundlePrefixes = [
        "com.apple.audio",
        "com.apple.coreaudio",
        "com.apple.Siri",
        "com.apple.SpeechRecognition",
        "com.apple.accessibility",
        "com.apple.controlcenter",
        "com.apple.SystemUIServer",
        "com.apple.notificationcenter",
        "com.apple.loginwindow",
        "com.apple.WindowServer",
        "com.apple.mediaremoted",
        "com.apple.airplay",
        "com.apple.bluetooth",
        "com.apple.Music",
        "com.spotify.client",
    ]

    private static let ignoredProcessNames: Set<String> = [
        "coreaudiod", "audiomxd", "mediaremoted", "bluetoothaudiod",
        "airplayd", "siriactionsd", "assistantd", "ControlCenter",
        "SystemUIServer", "WindowServer", "loginwindow", "Halo",
    ]

    private func startAudioSourcePolling() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.pollExternalAudioSources() }
        }
        let t = Timer(timeInterval: 1.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollExternalAudioSources()
                self?.checkSleepTimer()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        audioPollTimer = t
    }

    private func pollExternalAudioSources() {
        guard !demoMode else { return }
        if player != nil && isPlaying { return }
        if externalPausedByUser && Date() < externalPauseGraceUntil { return }

        if let active = findActiveExternalAudioSource() {
            externalSilentSince = nil
            externalPausedByUser = false
            applyExternalSource(active)
            return
        }

        guard externalSource != nil else { return }
        // Keep paused source around longer if user explicitly paused it, so Play can resume it.
        let grace: TimeInterval = externalPausedByUser ? 30.0 : 1.5
        let now = Date()
        if let silentSince = externalSilentSince {
            if now.timeIntervalSince(silentSince) >= grace {
                clear()
                if [Player.spotify, .music].contains(where: \.isRunning) {
                    refresh()
                }
            }
        } else {
            externalSilentSince = now
            isPlaying = false
        }
    }

    private func applyExternalSource(_ source: ExternalSource) {
        player = nil
        externalSource = source
        isPlaying = true
        duration = 0
        position = 0
        shuffle = false
        repeatMode = .off
        isFavorite = nil
        playbackSpeed = 1
        metadataKey = ""
        metadata = TrackMetadata()

        let windowTitle = frontWindowTitle(for: source.pid) ?? browserTabTitle(for: source.bundleID)
        if let windowTitle, !windowTitle.isEmpty {
            let cleaned = windowTitle
                .replacingOccurrences(of: " - YouTube", with: "")
                .replacingOccurrences(of: " — YouTube", with: "")
            let isYouTube = windowTitle.contains("YouTube")
            title = cleaned
            artist = isYouTube ? "YouTube · \(source.name)" : source.name
        } else {
            title = source.name
            artist = "Playing Audio"
        }

        let key = "ext|\(source.bundleID ?? "\(source.pid)")"
        if artworkKey != key {
            artworkKey = key
            setArtwork(Self.icon(for: source))
        }
        checkSleepTimer()
    }

    private func findActiveExternalAudioSource() -> ExternalSource? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return nil }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return nil
        }

        let selfBundle = Bundle.main.bundleIdentifier
        var runningAddr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var candidates: [ExternalSource] = []
        for id in ids {
            var running: UInt32 = 0
            var rSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &runningAddr, 0, nil, &rSize, &running) == noErr,
                  running != 0 else { continue }

            var pid: pid_t = 0
            var pSize = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(id, &pidAddr, 0, nil, &pSize, &pid) == noErr,
                  pid > 0 else { continue }

            guard let source = resolveExternalSource(from: pid, audioObjectID: id) else { continue }
            if let selfBundle, source.bundleID == selfBundle { continue }
            if let bundle = source.bundleID, Self.ignoredBundlePrefixes.contains(where: { bundle.hasPrefix($0) }) { continue }
            if Self.ignoredProcessNames.contains(source.name) { continue }

            candidates.append(source)
        }

        if let current = externalSource, let same = candidates.first(where: { $0.pid == current.pid }) {
            return same
        }
        return candidates.first
    }

    /// Resolves any audio-producing PID (regular app, Helper/XPC, Electron, or CLI tool) to a clean ExternalSource.
    private func resolveExternalSource(from pid: pid_t, audioObjectID: AudioObjectID) -> ExternalSource? {
        if let app = resolveUserApp(from: pid, audioObjectID: audioObjectID) {
            return ExternalSource(
                pid: app.processIdentifier,
                bundleID: app.bundleIdentifier,
                name: app.localizedName ?? "Audio",
                url: app.bundleURL,
                audioPID: app.processIdentifier == pid ? nil : pid
            )
        }

        // Fallback: extract enclosing .app bundle from executable path (catches Electron/Qt/custom helpers).
        if let exePath = processPath(for: pid), let appRange = exePath.range(of: ".app/") {
            let appPath = String(exePath[..<appRange.upperBound].dropLast())
            let appURL = URL(fileURLWithPath: appPath)
            let bundle = Bundle(url: appURL)
            let bundleID = bundle?.bundleIdentifier
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appURL.deletingPathExtension().lastPathComponent
            if let running = bundleID.flatMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }) {
                return ExternalSource(pid: running.processIdentifier, bundleID: running.bundleIdentifier, name: running.localizedName ?? name,
                                      url: running.bundleURL ?? appURL,
                                      audioPID: running.processIdentifier == pid ? nil : pid)
            }
            return ExternalSource(pid: pid, bundleID: bundleID, name: name, url: appURL)
        }

        // Last resort: standalone binary / CLI player (mpv, ffplay, afplay, etc.)
        if let name = processName(for: pid), !name.isEmpty {
            return ExternalSource(pid: pid, bundleID: audioProcessBundleID(audioObjectID), name: name, url: nil)
        }
        return nil
    }

    private func resolveUserApp(from pid: pid_t, audioObjectID: AudioObjectID) -> NSRunningApplication? {
        var current = pid
        for _ in 0..<8 {
            if let app = NSRunningApplication(processIdentifier: current), app.activationPolicy == .regular {
                return app
            }
            var info = proc_bsdinfo()
            let got = proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
            guard got > 0 else { break }
            let parent = pid_t(info.pbi_ppid)
            if parent <= 1 || parent == current { break }
            current = parent
        }

        let helper = NSRunningApplication(processIdentifier: pid)
        if let helper, helper.activationPolicy == .regular { return helper }

        let helperBundle = helper?.bundleIdentifier ?? audioProcessBundleID(audioObjectID) ?? ""
        let helperName = helper?.localizedName ?? processName(for: pid) ?? ""

        // XPC services are often named "Service (Host App)", e.g. "QuickLookUIService (Finder)".
        // Prefer that explicit host over the prefix table below.
        if let hostName = Self.hostAppName(from: helperName),
           let host = NSWorkspace.shared.runningApplications.first(where: {
               $0.activationPolicy == .regular && $0.localizedName == hostName
           }) {
            return host
        }

        let hostMappings: [(prefix: String, hosts: [String])] = [
            ("com.apple.WebKit", ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]),
            ("com.google.Chrome", ["com.google.Chrome"]),
            ("com.brave.Browser", ["com.brave.Browser"]),
            ("com.microsoft.edgemac", ["com.microsoft.edgemac"]),
            ("company.thebrowser.Browser", ["company.thebrowser.Browser"]),
            ("com.operasoftware.Opera", ["com.operasoftware.Opera"]),
            ("com.vivaldi.Vivaldi", ["com.vivaldi.Vivaldi"]),
            ("org.mozilla.", ["org.mozilla.firefox"]),
            ("com.apple.quicktime", ["com.apple.QuickTimePlayerX"]),
            // Audio previews from Finder play inside Quick Look's XPC service.
            ("com.apple.quicklook", ["com.apple.finder"]),
        ]
        for (prefix, hosts) in hostMappings where helperBundle.hasPrefix(prefix) {
            for hostID in hosts {
                if let running = NSRunningApplication.runningApplications(withBundleIdentifier: hostID).first {
                    return running
                }
            }
        }

        let regularApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let match = regularApps.first(where: {
            if let b = $0.bundleIdentifier, !b.isEmpty, helperBundle.hasPrefix(b + ".") { return true }
            if let n = $0.localizedName, !n.isEmpty, helperName.hasPrefix(n + " ") { return true }
            return false
        }) {
            return match
        }

        return nil
    }

    /// "QuickLookUIService (Finder)" -> "Finder"
    private static func hostAppName(from helperName: String) -> String? {
        guard let open = helperName.firstIndex(of: "("),
              let close = helperName.lastIndex(of: ")"),
              open < close else { return nil }
        let name = helperName[helperName.index(after: open)..<close]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private func audioProcessBundleID(_ id: AudioObjectID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(id, &addr) else { return nil }
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &cfStr) == noErr,
              let str = cfStr?.takeRetainedValue() else { return nil }
        return str as String
    }

    private func processPath(for pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        return String(cString: buf)
    }

    private func processName(for pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 256)
        let len = proc_name(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        return String(cString: buf)
    }

    private func browserTabTitle(for bundleID: String?) -> String? {
        guard let bundleID, !deniedBrowserScripts.contains(bundleID) else { return nil }
        let now = Date()
        if let cached = cachedBrowserTitle, cached.bundleID == bundleID,
           now.timeIntervalSince(lastBrowserTitleCheck) < 2.5 {
            return cached.title
        }
        lastBrowserTitleCheck = now

        let script: String?
        switch bundleID {
        case "com.apple.Safari", "com.apple.SafariTechnologyPreview":
            let appName = bundleID == "com.apple.Safari" ? "Safari" : "Safari Technology Preview"
            script = "tell application \"\(appName)\" to get name of current tab of front window"
        case "com.google.Chrome":
            script = "tell application \"Google Chrome\" to get title of active tab of front window"
        case "com.brave.Browser":
            script = "tell application \"Brave Browser\" to get title of active tab of front window"
        case "com.microsoft.edgemac":
            script = "tell application \"Microsoft Edge\" to get title of active tab of front window"
        case "company.thebrowser.Browser":
            script = "tell application \"Arc\" to get title of active tab of front window"
        default:
            script = nil
        }
        guard let script else { return nil }
        var error: NSDictionary?
        let res = NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? Int) ?? 0
            if code == -1743 { deniedBrowserScripts.insert(bundleID) }
            return nil
        }
        guard let title = res?.stringValue, !title.isEmpty else { return nil }
        cachedBrowserTitle = (bundleID, title)
        return title
    }

    private func frontWindowTitle(for pid: pid_t) -> String? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let name = info[kCGWindowName as String] as? String, !name.isEmpty else { continue }
            return name
        }
        return nil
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
