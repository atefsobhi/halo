import SwiftUI

// MARK: Now Playing

struct HomeTab: View {
    @ObservedObject var media: MediaController
    @State private var scrub: Double?

    var body: some View {
        HStack(spacing: 24) {
            cover
            VStack(alignment: .leading, spacing: 9) {
                titleRow
                if media.hasTrack && media.duration > 0 { scrubber }
                controlsRow
                volumeRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    private var cover: some View {
        ZStack(alignment: .bottomTrailing) {
            ArtworkView(image: media.artwork, size: 158, radius: 24)
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.05)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                .shadow(color: media.accentColors[0].opacity(0.75), radius: 28, y: 10)
                .scaleEffect(media.isPlaying ? 1 : 0.92)
                .animation(.spring(response: 0.5, dampingFraction: 0.6), value: media.isPlaying)
            if let player = media.player, let icon = player.icon {
                Button { player.activate() } label: {
                    Image(nsImage: icon).resizable().frame(width: 34, height: 34)
                        .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
                }
                .buttonStyle(PressableStyle())
                .offset(x: 10, y: 10)
                .help("Open \(player.rawValue)")
            }
        }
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
        }
    }

    private var scrubber: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let fraction = scrub ?? (media.duration > 0 ? media.elapsed / media.duration : 0)
            let shown = fraction * media.duration
            VStack(spacing: 3) {
                GlassSlider(value: fraction, colors: media.accentColors,
                            onChange: { scrub = $0 },
                            onCommit: { value in
                                media.seek(to: value * media.duration)
                                scrub = nil
                            })
                HStack {
                    Text(Self.time(shown))
                    Spacer()
                    Text("-" + Self.time(max(0, media.duration - shown)))
                }
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(scrub == nil ? 0.55 : 0.9))
            }
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 0) {
            IconToggle(symbol: "shuffle", isOn: media.shuffle, tint: media.accentColors[0]) { media.toggleShuffle() }
                .help("Shuffle")
            Spacer(minLength: 4)
            ControlButton(symbol: "gobackward.15", size: 15) { media.skip(by: -15) }.help("Back 15 seconds")
            ControlButton(symbol: "backward.fill", size: 17) { media.previous() }
            PlayButton(isPlaying: media.isPlaying, colors: media.accentColors) { media.playPause() }
                .padding(.horizontal, 6)
            ControlButton(symbol: "forward.fill", size: 17) { media.next() }
            ControlButton(symbol: "goforward.15", size: 15) { media.skip(by: 15) }.help("Forward 15 seconds")
            Spacer(minLength: 4)
            IconToggle(symbol: media.repeatMode == .one ? "repeat.1" : "repeat",
                       isOn: media.repeatMode != .off, tint: media.accentColors[0]) { media.cycleRepeat() }
                .help("Repeat")
        }
    }

    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
            GlassSlider(value: media.volume / 100, colors: [.white, .white.opacity(0.75)],
                        onChange: { media.setVolume($0 * 100, commit: false) },
                        onCommit: { media.setVolume($0 * 100, commit: true) })
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
        }
        .opacity(media.player == nil ? 0.4 : 1)
        .disabled(media.player == nil)
    }

    static func time(_ t: Double) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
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
                    .font(.system(size: 58, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, NotchTab.calendar.colors[2]],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: NotchTab.calendar.accent.opacity(0.6), radius: 14)
                Text(Date.now, format: .dateTime.month(.wide).year())
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 8)
                WeatherBlock(weather: weather)
            }
            .frame(width: 160, alignment: .leading)

            PrayerCard(prayers: prayers)
                .frame(width: 236)

            VStack(alignment: .leading, spacing: 7) {
                switch calendar.access {
                case .granted:
                    if calendar.events.isEmpty {
                        EmptyState(symbol: "checkmark.seal.fill", title: "You're free",
                                   subtitle: "Nothing on your calendar for today or tomorrow.")
                    } else {
                        ForEach(calendar.events.prefix(4)) { EventRow(event: $0) }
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
        case .needsCity, .failed where weather.temperature == nil:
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

struct PrayerCard: View {
    @ObservedObject var prayers: PrayerStore

    var body: some View {
        GlassCard(tint: Color(red: 0.1, green: 0.75, blue: 0.55)) {
            VStack(alignment: .leading, spacing: 3) {
                if prayers.hasLocation, !prayers.today.isEmpty {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        let next = prayers.next
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Label("Prayer times", systemImage: "moon.stars.fill")
                                    .font(.system(size: 11.5, weight: .bold))
                                Spacer()
                                if let next {
                                    Text("\(next.name) in \(Self.countdown(to: next.time, from: context.date))")
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundStyle(Color(red: 0.3, green: 1, blue: 0.75))
                                }
                            }
                            .padding(.bottom, 3)
                            ForEach(prayers.today) { prayer in
                                PrayerRow(prayer: prayer, isNext: prayer == next,
                                          isPast: prayer.time < context.date && prayer != next)
                            }
                        }
                    }
                } else {
                    EmptyState(symbol: "moon.stars", title: "Prayer times",
                               subtitle: "Allow location or type your city under the weather.")
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    static func countdown(to date: Date, from now: Date) -> String {
        let minutes = max(0, Int(date.timeIntervalSince(now) / 60))
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

struct PrayerRow: View {
    let prayer: Prayer
    let isNext: Bool
    let isPast: Bool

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
        .frame(height: 20)
        .background {
            if isNext {
                Capsule().fill(LinearGradient(colors: [Color(red: 0.1, green: 0.75, blue: 0.55), Color(red: 0.2, green: 0.5, blue: 0.9)],
                                              startPoint: .leading, endPoint: .trailing))
                    .shadow(color: Color(red: 0.1, green: 0.75, blue: 0.55).opacity(0.6), radius: 6)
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
