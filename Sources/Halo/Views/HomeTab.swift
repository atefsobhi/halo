import SwiftUI

// MARK: Now Playing

struct HomeTab: View {
    @ObservedObject var media: MediaController
    @ObservedObject var controls: QuickControls
    @ObservedObject var audio: AudioDevices
    @State private var scrub: Double?
    @State private var scrubPreview: Double?
    @State private var showDetails = false

    var body: some View {
        ZStack {
            HStack(spacing: 24) {
                cover
                VStack(alignment: .leading, spacing: 9) {
                    titleRow
                    if let summary = media.metadata.summary {
                        metadataLine(summary)
                    }
                    if media.hasTrack && media.duration > 0 { scrubber }
                    controlsRow
                    volumeRow
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)

            if showDetails {
                detailsPanel
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showDetails)
        .onAppear {
            audio.refresh()
            if media.player == nil { controls.refresh() }
        }
        .onChange(of: media.player == nil) { _, isSystem in
            if isSystem { controls.refresh() }
        }
    }

    private var cover: some View {
        ZStack(alignment: .bottomTrailing) {
            Button { media.activateSource() } label: {
                coverArt
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(
                                LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: media.accentColors[0].opacity(0.65), radius: 26, y: 10)
                    .scaleEffect(media.isPlaying ? 1 : 0.92)
                    .animation(.spring(response: 0.5, dampingFraction: 0.6), value: media.isPlaying)
            }
            .buttonStyle(PressableStyle())
            .help("Open \(media.sourceName ?? "Audio Source")")

            if media.player != nil, let name = media.sourceName, let icon = media.sourceIcon {
                Button { media.activateSource() } label: {
                    Image(nsImage: icon).resizable().frame(width: 34, height: 34)
                        .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
                }
                .buttonStyle(PressableStyle())
                .offset(x: 10, y: 10)
                .help("Open \(name)")
            }

            if media.artist.contains("YouTube") {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.red))
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
                    .offset(x: 8, y: 8)
            }
        }
    }

    @ViewBuilder private var coverArt: some View {
        if media.player == nil, media.externalSource != nil, let icon = media.artwork {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [media.accentColors[0].opacity(0.32), .white.opacity(0.06)],
                            center: .center,
                            startRadius: 8,
                            endRadius: 95
                        )
                    )
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 116, height: 116)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            }
            .frame(width: 158, height: 158)
        } else {
            ArtworkView(image: media.artwork, size: 158, radius: 24)
        }
    }

    private func metadataLine(_ text: String) -> some View {
        Button { media.activateSource() } label: {
            HStack(spacing: 5) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 9, weight: .semibold))
                Text(text)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.55))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(media.sourceName ?? "source")")
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(media.hasTrack ? media.title : "Nothing playing")
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                Text(media.hasTrack ? media.artist : "Hit play to start Music, or open Spotify")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if media.isPlaying {
                AudioBars(isPlaying: true, color: media.accentColors[0]).frame(width: 22, height: 16)
            }
            if let fav = media.isFavorite {
                IconToggle(symbol: fav ? "heart.fill" : "heart", isOn: fav, tint: .pink, size: 15) {
                    media.toggleFavorite()
                }
                .help(fav ? "Remove from favorites" : "Favorite")
            }
            if media.hasTrack { sleepTimerMenu }
            Button { showDetails.toggle() } label: {
                Image(systemName: showDetails ? "info.circle.fill" : "info.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(showDetails ? 0.95 : 0.55))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(.white.opacity(showDetails ? 0.14 : 0)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Track details, lyrics and audio info")
        }
    }

    private var scrubber: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let fraction = scrub ?? (media.duration > 0 ? media.elapsed / media.duration : 0)
            let preview = scrub ?? scrubPreview ?? fraction
            let shown = preview * media.duration
            let isPreviewing = scrub != nil || scrubPreview != nil
            VStack(spacing: 3) {
                GlassSlider(value: fraction, colors: media.accentColors,
                            onChange: { scrub = $0 },
                            onCommit: { value in
                                media.seek(to: value * media.duration)
                                scrub = nil
                            },
                            onHover: { scrubPreview = $0 })
                HStack {
                    Text(Self.time(shown))
                    Spacer()
                    Text("-" + Self.time(max(0, media.duration - shown)))
                }
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(isPreviewing ? 0.9 : 0.55))
            }
            .help("Drag to seek · ←/→ 15s · ⇧←/→ 30s")
        }
    }

    private var controlsRow: some View {
        Group {
            if media.player != nil {
                HStack(spacing: 0) {
                    IconToggle(symbol: "shuffle", isOn: media.shuffle, tint: media.accentColors[0]) { media.toggleShuffle() }
                        .help("Shuffle")
                    Spacer(minLength: 4)
                    ControlButton(symbol: "gobackward.15", size: 15) { media.skip(by: -15) }
                        .help("Back 15 seconds (←, ⇧← for 30s)")
                    ControlButton(symbol: "backward.fill", size: 17) { media.previous() }
                        .help("Previous")
                    PlayButton(isPlaying: media.isPlaying, colors: media.accentColors) { media.playPause() }
                        .padding(.horizontal, 6)
                        .help(media.isPlaying ? "Pause (Space)" : "Play (Space)")
                    ControlButton(symbol: "forward.fill", size: 17) { media.next() }
                        .help("Next")
                    ControlButton(symbol: "goforward.15", size: 15) { media.skip(by: 15) }
                        .help("Forward 15 seconds (→, ⇧→ for 30s)")
                    Spacer(minLength: 4)
                    IconToggle(symbol: media.repeatMode == .one ? "repeat.1" : "repeat",
                               isOn: media.repeatMode != .off, tint: media.accentColors[0]) { media.cycleRepeat() }
                        .help("Repeat")
                }
            } else if media.externalSource == nil, media.runningPlayers.isEmpty, !media.installedPlayers.isEmpty {
                launchPlayers
            } else {
                HStack(spacing: 18) {
                    ControlButton(symbol: "backward.fill", size: 17) { media.previous() }
                        .help("Previous")
                    PlayButton(isPlaying: media.isPlaying, colors: media.accentColors) { media.playPause() }
                        .help(media.isPlaying ? "Pause (Space)" : "Play (Space)")
                    ControlButton(symbol: "forward.fill", size: 17) { media.next() }
                        .help("Next")
                    Spacer()
                    if let name = media.sourceName {
                        Button { media.activateSource() } label: {
                            HStack(spacing: 6) {
                                if let icon = media.sourceIcon {
                                    Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                                }
                                Text(name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Image(systemName: "arrow.up.forward")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .opacity(0.65)
                            }
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(.white.opacity(0.12)))
                        }
                        .buttonStyle(PressableStyle())
                        .help("Open \(name)")
                    }
                }
            }
        }
    }

    /// Nothing is playing and no player is running: offer the apps instead of dead transport buttons.
    private var launchPlayers: some View {
        HStack(spacing: 10) {
            ForEach(media.installedPlayers, id: \.self) { player in
                Button { media.open(player) } label: {
                    HStack(spacing: 7) {
                        if let icon = player.icon {
                            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                        }
                        Text("Open \(player.rawValue)")
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: "arrow.up.forward")
                            .font(.system(size: 9, weight: .bold))
                            .opacity(0.6)
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(.white.opacity(0.12)))
                    .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
                .help("Open \(player.rawValue)")
            }
            Spacer(minLength: 0)
        }
    }

    private var volumeRow: some View {
        let isSystem = media.player == nil
        let muted = isSystem ? controls.muted : media.isMuted
        let level = isSystem ? (controls.muted ? 0 : controls.volume) : (media.isMuted ? 0 : media.volume / 100)
        return HStack(spacing: 10) {
            Button {
                if isSystem { controls.toggleMute() } else { media.toggleMute() }
            } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(muted ? 0.9 : 0.65))
            }
            .buttonStyle(.plain)
            .help(muted ? "Unmute" : "Mute")
            GlassSlider(value: level, colors: isSystem ? media.accentColors : [.white, .white.opacity(0.75)],
                        onChange: { v in
                            if isSystem { controls.setVolume(v, commit: false) }
                            else { media.setVolume(v * 100, commit: false) }
                        },
                        onCommit: { v in
                            if isSystem { controls.setVolume(v, commit: true) }
                            else { media.setVolume(v * 100, commit: true) }
                        })
            outputMenu
        }
    }

    /// Current speaker plus a one-click list of every output, right from Now Playing.
    private var outputMenu: some View {
        Menu {
            Section("Sound output") {
                if audio.outputs.isEmpty {
                    Text("No output devices")
                }
                ForEach(audio.outputs) { device in
                    Button {
                        audio.select(device, input: false)
                    } label: {
                        if device.id == audio.currentOutput?.id {
                            Label(device.name, systemImage: "checkmark")
                        } else {
                            Label(device.name, systemImage: device.symbol(input: false))
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: audio.currentOutput?.symbol(input: false) ?? "speaker.wave.3.fill")
                    .font(.system(size: 10, weight: .bold))
                if let name = audio.currentOutput?.shortName {
                    Text(name)
                        .font(.system(size: 9.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 76, alignment: .trailing)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 6, weight: .bold))
                    .opacity(0.5)
            }
            .foregroundStyle(.white.opacity(0.6))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sound output: \(audio.currentOutput?.name ?? "None")")
    }

    // MARK: Details

    private var detailsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label("Track details", systemImage: "info.circle.fill")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                if media.hasTrack { trackMenu }
                if media.hasTrack { speedMenu }
                Button { showDetails = false } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .help("Close")
            }

            if media.hasTrack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(media.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                    Text(media.artist)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            if media.metadata.hasDetails || media.hasTrack {
                HStack(alignment: .top, spacing: 20) {
                    detailColumn("Song", rows: [
                        ("Album", media.metadata.album),
                        ("Album artist", media.metadata.albumArtist),
                        ("Genre", media.metadata.genre),
                        ("Year", media.metadata.year.map(String.init)),
                        ("Track", media.metadata.trackText),
                        ("Disc", media.metadata.discText),
                        ("Composer", media.metadata.composer),
                    ])
                    detailColumn("Audio", rows: [
                        ("Format", media.metadata.format),
                        ("Bitrate", media.metadata.bitRateText),
                        ("Sample rate", media.metadata.sampleRateText),
                        ("Channels", media.metadata.channelsText),
                    ])
                    VStack(alignment: .leading, spacing: 8) {
                        if let next = media.metadata.upNextTitle {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("UP NEXT")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.4))
                                Text(next)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .lineLimit(1)
                                if let artist = media.metadata.upNextArtist {
                                    Text(artist)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.55))
                                        .lineLimit(1)
                                }
                            }
                        }
                        lyricsView
                        Spacer(minLength: 0)
                        sourceInfo
                    }
                    .frame(width: 210, alignment: .leading)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                Text("No extra metadata for this source.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.black.opacity(0.9))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                )
        )
    }

    private func detailColumn(_ title: String, rows: [(String, String?)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.4))
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                if let value = row.1, !value.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(row.0)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.48))
                            .frame(width: 66, alignment: .leading)
                        Text(value)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                    }
                }
            }
            if title == "Audio", let url = media.metadata.fileURL {
                HStack(spacing: 6) {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.45))
                    Text(url.lastPathComponent)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button { media.revealFile() } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.plain)
                    .help("Reveal in Finder")
                    Button { media.copyFilePath() } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.plain)
                    .help("Copy path")
                }
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.65))
                .help(url.path)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var lyricsView: some View {
        if let lyrics = media.metadata.lyrics {
            VStack(alignment: .leading, spacing: 3) {
                Text("LYRICS")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.4))
                ScrollView {
                    Text(lyrics)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private var sourceInfo: some View {
        if let name = media.sourceName {
            Button { media.activateSource() } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("SOURCE")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.4))
                    HStack(spacing: 5) {
                        if let icon = media.sourceIcon {
                            Image(nsImage: icon).resizable().frame(width: 12, height: 12)
                        }
                        Text(name)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                        Image(systemName: "arrow.up.forward")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Text(media.player == nil ? "System audio" : "Media app")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(name)")
        }
    }

    private var sleepTimerMenu: some View {
        Menu {
            if media.isSleepTimerActive {
                Button {
                    media.cancelSleepTimer()
                } label: {
                    Label("Cancel sleep timer", systemImage: "xmark.circle")
                }
                Divider()
            }
            Section("Pause after") {
                ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                    Button("\(minutes) minutes") { media.setSleepTimer(minutes: minutes) }
                }
            }
            if media.hasTrack {
                Divider()
                Button {
                    media.toggleSleepAfterTrack()
                } label: {
                    Label("End of current track",
                          systemImage: media.sleepsAfterTrack ? "checkmark" : "music.note")
                }
            }
        } label: {
            SleepTimerLabel(media: media)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(media.isSleepTimerActive ? "Sleep timer is on" : "Sleep timer")
    }

    /// Copy actions for whatever is playing.
    private var trackMenu: some View {
        Menu {
            Button {
                media.copyTrackInfo()
            } label: {
                Label("Copy song info", systemImage: "doc.on.doc")
            }
            if media.metadata.album != nil {
                Button {
                    media.copyAlbum()
                } label: {
                    Label("Copy album", systemImage: "rectangle.stack")
                }
            }
            if media.metadata.webURL != nil {
                Button {
                    media.copyTrackLink()
                } label: {
                    Label("Copy link", systemImage: "link")
                }
            } else if media.metadata.fileURL != nil {
                Button {
                    media.copyFilePath()
                } label: {
                    Label("Copy file path", systemImage: "doc.on.doc")
                }
            }
            if media.metadata.fileURL != nil {
                Button {
                    media.revealFile()
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
            }
            Divider()
            if let name = media.sourceName {
                Button {
                    media.activateSource()
                } label: {
                    Label("Open \(name)", systemImage: "arrow.up.forward.app")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Copy track info and more")
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { speed in
                Button {
                    media.setPlaybackSpeed(speed)
                } label: {
                    if media.playbackSpeed == speed {
                        Label(Self.speedText(speed), systemImage: "checkmark")
                    } else {
                        Text(Self.speedText(speed))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "speedometer")
                Text(Self.speedText(media.playbackSpeed))
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(.white.opacity(0.1)))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Playback speed (some players ignore this)")
    }

    private static func speedText(_ speed: Double) -> String {
        speed == speed.rounded() ? "\(Int(speed))×" : String(format: "%g×", speed)
    }

    static func time(_ t: Double) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Moon icon that turns into the sleep timer's remaining time while it is armed.
private struct SleepTimerLabel: View {
    @ObservedObject var media: MediaController

    var body: some View {
        let tint = media.accentColors[0]
        let active = media.isSleepTimerActive
        HStack(spacing: 3) {
            Image(systemName: active ? "moon.zzz.fill" : "moon.zzz")
                .font(.system(size: 12, weight: .bold))
                .shadow(color: active ? tint.opacity(0.8) : .clear, radius: 5)
            if let end = media.sleepTimerEnd {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Self.short(max(0, end.timeIntervalSince(context.date))))
                        .font(.system(size: 9.5, weight: .heavy, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText(countsDown: true))
                }
            } else if media.sleepsAfterTrack {
                Text("End")
                    .font(.system(size: 9.5, weight: .heavy, design: .rounded))
            }
        }
        .foregroundStyle(active ? tint : Color.white.opacity(0.55))
        .padding(.horizontal, active ? 7 : 0)
        .frame(minWidth: 28, minHeight: 28)
        .background(Capsule().fill(active ? tint.opacity(0.14) : .clear))
        .contentShape(Capsule())
    }

    private static func short(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        if s >= 3600 { return "\(s / 3600)h" }
        if s >= 60 { return "\(s / 60)m" }
        return "\(s)s"
    }
}

// MARK: Today (date, weather, prayer times, events)

struct TodayTab: View {
    @ObservedObject var calendar: CalendarStore
    @ObservedObject var weather: WeatherService
    @ObservedObject var prayers: PrayerStore

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Date.now, format: .dateTime.weekday(.wide))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(NotchTab.calendar.accent)
                Text(Date.now, format: .dateTime.day())
                    .font(.system(size: 50, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, NotchTab.calendar.colors[2]],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: NotchTab.calendar.accent.opacity(0.6), radius: 14)
                Text(Date.now, format: .dateTime.month(.wide).year())
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                FaithDateLine(prayers: prayers)
                Spacer(minLength: 6)
                WeatherBlock(weather: weather)
            }
            .frame(width: 160, alignment: .leading)

            FaithCard(prayers: prayers)
                .frame(width: 236)

            VStack(alignment: .leading, spacing: 7) {
                if prayers.faithChosen, let verse = FaithCalendar.verse(for: prayers.faith) {
                    VerseCard(verse: verse, faith: prayers.faith, arabic: prayers.faith == .islam || prayers.verseInArabic)
                }
                switch calendar.access {
                case .granted:
                    if calendar.events.isEmpty {
                        EmptyState(symbol: "checkmark.seal.fill", title: "You're free",
                                   subtitle: "Nothing on your calendar for today or tomorrow.")
                    } else {
                        ForEach(calendar.events.prefix(prayers.faithChosen && prayers.faith != .none ? 2 : 4)) { EventRow(event: $0) }
                        Spacer(minLength: 0)
                    }
                case .denied:
                    EmptyState(symbol: "calendar.badge.exclamationmark", title: "Calendar access is off",
                               subtitle: "Turn it on in System Settings › Privacy & Security › Calendars.")
                case .unknown:
                    VStack(spacing: 12) {
                        Text("See your next events here, and get a heads-up 5 minutes before meetings.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                        PillButton(title: "Show my calendar", symbol: "calendar", prominent: true,
                                   tint: NotchTab.calendar.accent) { calendar.requestAccess() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct WeatherBlock: View {
    @ObservedObject var weather: WeatherService
    @State private var city = ""

    var body: some View {
        switch weather.status {
        case .needsCity,
                .failed where weather.temperature == nil:
            VStack(alignment: .leading, spacing: 5) {
                Text("Weather for…").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                TextField("Your city", text: $city)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .onSubmit { weather.setCity(city) }
            }
        default:
            if let temp = weather.temperature {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Image(systemName: weather.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 26))
                            .shadow(color: .yellow.opacity(0.4), radius: 8)
                        Text("\(Int(temp.rounded()))°")
                            .font(.system(size: 26, weight: .heavy, design: .rounded))
                    }
                    Text([weather.condition,
                          weather.high.map { "↑\(Int($0.rounded()))°" } ?? "",
                          weather.low.map { "↓\(Int($0.rounded()))°" } ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: "  "))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    if let place = weather.place {
                        Label(place.name, systemImage: "location.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .contextMenu { Button("Change city") { weather.forgetCity() } }
                    }
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Weather…").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
    }
}

/// Daily prayers for the faith the user picked, or neutral sun times and world clocks.
struct FaithCard: View {
    @ObservedObject var prayers: PrayerStore

    var body: some View {
        GlassCard(tint: tint) {
            Group {
                if !prayers.faithChosen {
                    FaithChooser(prayers: prayers)
                } else {
                    switch prayers.faith {
                    case .islam, .christianity: PrayerList(prayers: prayers)
                    case .none: SunAndClocks(prayers: prayers)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var tint: Color {
        guard prayers.faithChosen else { return .white }
        switch prayers.faith {
        case .islam: return Color(red: 0.1, green: 0.75, blue: 0.55)
        case .christianity: return Color(red: 0.95, green: 0.7, blue: 0.25)
        case .none: return Color(red: 0.3, green: 0.6, blue: 1)
        }
    }
}

/// First time only: asks which daily prayers to show. Nothing is assumed.
struct FaithChooser: View {
    @ObservedObject var prayers: PrayerStore

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Daily prayers")
                .font(.system(size: 12.5, weight: .bold))
            Text("Show prayer times in the notch? Pick yours; you can change it anytime from the … menu.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            FaithOption(symbol: "moon.stars.fill", title: "Islam", subtitle: "مواعيد الصلاة",
                        colors: [Color(red: 0.1, green: 0.75, blue: 0.55), Color(red: 0.2, green: 0.5, blue: 0.9)]) {
                prayers.choose(.islam)
            }
            FaithOption(symbol: "cross.fill", title: "Christianity", subtitle: "صلوات الأجبية",
                        colors: [Color(red: 0.95, green: 0.7, blue: 0.25), Color(red: 0.75, green: 0.35, blue: 0.9)]) {
                prayers.choose(.christianity)
            }
            FaithOption(symbol: "sun.horizon.fill", title: "None", subtitle: "Sun & world clock",
                        colors: [Color(red: 0.3, green: 0.6, blue: 1), Color(red: 0.2, green: 0.85, blue: 0.9)]) {
                prayers.choose(.none)
            }
        }
    }
}

struct FaithOption: View {
    let symbol: String
    let title: String
    let subtitle: String
    let colors: [Color]
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .shadow(color: colors[0].opacity(0.6), radius: 4)
                Text(title).font(.system(size: 11.5, weight: .bold))
                Spacer(minLength: 4)
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hover ? 0.14 : 0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { hover = $0 }
    }
}

/// Islamic prayer times or Coptic Agpeya hours, with the next one highlighted.
struct PrayerList: View {
    @ObservedObject var prayers: PrayerStore

    var body: some View {
        let christian = prayers.faith == .christianity
        let colors = christian
            ? [Color(red: 0.95, green: 0.7, blue: 0.25), Color(red: 0.75, green: 0.35, blue: 0.9)]
            : [Color(red: 0.1, green: 0.75, blue: 0.55), Color(red: 0.2, green: 0.5, blue: 0.9)]
        if prayers.today.isEmpty {
            EmptyState(symbol: "moon.stars", title: "Prayer times",
                       subtitle: "Allow location or type your city under the weather.")
        } else {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let next = prayers.next
                VStack(alignment: .leading, spacing: christian ? 1 : 3) {
                    HStack {
                        Label(christian ? "Agpeya" : "Prayer times", systemImage: christian ? "cross.fill" : "moon.stars.fill")
                            .font(.system(size: 11.5, weight: .bold))
                        Spacer()
                        if let next {
                            Text("\(next.name) in \(PrayerList.countdown(to: next.time, from: context.date))")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(colors[0])
                        }
                    }
                    .padding(.bottom, 3)
                    ForEach(prayers.today) { prayer in
                        PrayerRow(prayer: prayer, isNext: prayer == next,
                                  isPast: prayer.time < context.date && prayer != next,
                                  colors: colors, height: christian ? 19 : 20)
                    }
                }
            }
        }
    }

    static func countdown(to date: Date, from now: Date) -> String {
        let minutes = max(0, Int(date.timeIntervalSince(now) / 60))
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// For "None": sunrise, sunset, day length, and the time in a few cities.
struct SunAndClocks: View {
    @ObservedObject var prayers: PrayerStore
    private let cities: [(String, String)] = [
        ("London", "Europe/London"), ("New York", "America/New_York"),
        ("Dubai", "Asia/Dubai"), ("Tokyo", "Asia/Tokyo"),
    ]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 5) {
                if prayers.today.count == 2 {
                    let rise = prayers.today[0].time, set = prayers.today[1].time
                    HStack(spacing: 14) {
                        SunStat(symbol: "sunrise.fill", label: "Sunrise", time: rise)
                        SunStat(symbol: "sunset.fill", label: "Sunset", time: set)
                    }
                    let minutes = Int(set.timeIntervalSince(rise) / 60)
                    Text("\(minutes / 60)h \(minutes % 60)m of daylight")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                    Divider().overlay(.white.opacity(0.1))
                } else {
                    Label("World clock", systemImage: "globe.europe.africa.fill")
                        .font(.system(size: 11.5, weight: .bold))
                }
                ForEach(cities, id: \.0) { city, zone in
                    HStack {
                        Text(city).font(.system(size: 11.5, weight: .semibold))
                        Spacer()
                        Text(Self.time(context.date, zone))
                            .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
        }
    }

    static func time(_ date: Date, _ zone: String) -> String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: zone)
        f.timeStyle = .short
        return f.string(from: date)
    }
}

struct SunStat: View {
    let symbol: String
    let label: String
    let time: Date

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 18))
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                Text(time.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
            }
        }
    }
}

/// Hijri or Coptic date and the current or next occasion, under the Gregorian date.
struct FaithDateLine: View {
    @ObservedObject var prayers: PrayerStore

    var body: some View {
        if prayers.faithChosen && prayers.faith != .none {
            let islam = prayers.faith == .islam
            VStack(alignment: .leading, spacing: 4) {
                Text(islam ? FaithCalendar.hijriDate() : FaithCalendar.copticDate())
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                if let occasion = islam ? FaithCalendar.islamicOccasion() : FaithCalendar.christianOccasion() {
                    OccasionChip(occasion: occasion, tint: islam ? Color(red: 0.1, green: 0.8, blue: 0.6) : Color(red: 0.95, green: 0.7, blue: 0.25))
                }
                if islam, let ramadan = ramadanLine {
                    Text(ramadan)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.top, 4)
        }
    }

    /// During Ramadan: imsak and iftar times.
    private var ramadanLine: String? {
        guard FaithCalendar.islamicOccasion()?.title.hasPrefix("Ramadan ·") == true else { return nil }
        let times = prayers.islamicToday
        guard times.count == 6 else { return nil }
        let imsak = times[0].time.addingTimeInterval(-10 * 60).formatted(date: .omitted, time: .shortened)
        let iftar = times[4].time.formatted(date: .omitted, time: .shortened)
        return "Imsak \(imsak) · Iftar \(iftar)"
    }
}

struct OccasionChip: View {
    let occasion: FaithCalendar.Occasion
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: occasion.isOngoing ? "sparkles" : "calendar.badge.clock")
                .font(.system(size: 9, weight: .bold))
            Text(occasion.detail.isEmpty ? occasion.title : "\(occasion.title) \(occasion.detail)")
                .font(.system(size: 10, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(Capsule().fill(tint.opacity(occasion.isOngoing ? 0.55 : 0.25)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.6), lineWidth: 0.7))
        .help(occasion.arabic)
    }
}

/// Verse of the day (Bible) or ayah of the day (Quran).
struct VerseCard: View {
    let verse: FaithCalendar.Verse
    let faith: Faith
    let arabic: Bool

    var body: some View {
        let tint = faith == .islam ? Color(red: 0.1, green: 0.8, blue: 0.6) : Color(red: 0.95, green: 0.7, blue: 0.25)
        VStack(alignment: arabic ? .trailing : .leading, spacing: 3) {
            Text(arabic ? verse.arabic : (verse.english ?? verse.arabic))
                .font(.system(size: arabic ? 12.5 : 11.5, weight: .semibold))
                .multilineTextAlignment(arabic ? .trailing : .leading)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
            Text(arabic ? verse.arabicReference : verse.reference)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: arabic ? .trailing : .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.35), lineWidth: 0.7))
    }
}

struct PrayerRow: View {
    let prayer: Prayer
    let isNext: Bool
    let isPast: Bool
    var colors: [Color] = [Color(red: 0.1, green: 0.75, blue: 0.55), Color(red: 0.2, green: 0.5, blue: 0.9)]
    var height: CGFloat = 20

    var body: some View {
        HStack(spacing: 6) {
            Text(prayer.name)
                .font(.system(size: 11.5, weight: isNext ? .heavy : .semibold))
            Text(prayer.arabic)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            Spacer()
            Text(prayer.time.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 11.5, weight: isNext ? .heavy : .medium, design: .rounded).monospacedDigit())
        }
        .padding(.horizontal, 7)
        .frame(height: height)
        .background {
            if isNext {
                Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .shadow(color: colors[0].opacity(0.6), radius: 6)
            }
        }
        .opacity(isPast ? 0.45 : (prayer.isPrayer ? 1 : 0.7))
    }
}

struct EventRow: View {
    let event: CalendarEvent

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(nsColor: event.color))
                .frame(width: 4, height: 32)
                .shadow(color: Color(nsColor: event.color).opacity(0.8), radius: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(event.timeText)
                    .font(.system(size: 11, weight: event.isSoon ? .bold : .regular))
                    .foregroundStyle(event.isSoon ? Color.orange : Color.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.07)))
    }
}
