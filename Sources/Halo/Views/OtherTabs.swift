import SwiftUI

// MARK: Shelf

struct ShelfTab: View {
    @ObservedObject var shelf: ShelfStore
    let isTargeted: Bool

    var body: some View {
        if shelf.items.isEmpty {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                    .foregroundStyle(.white.opacity(isTargeted ? 0.7 : 0.22))
                EmptyState(symbol: "tray.and.arrow.down.fill",
                           title: isTargeted ? "Let go to keep it here" : "Drop files on the notch",
                           subtitle: "Keep them handy, drag them out anywhere, or AirDrop them.")
                    .symbolEffect(.bounce, value: isTargeted)
            }
        } else {
            HStack(spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.items, id: \.self) { url in
                            FileTile(url: url) { shelf.remove(url) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                VStack(spacing: 10) {
                    PillButton(title: "AirDrop", symbol: "dot.radiowaves.left.and.right", prominent: true, tint: .blue) {
                        shelf.airDrop()
                    }
                    PillButton(title: "Clear", symbol: "trash") { shelf.clear() }
                }
            }
        }
    }
}

struct FileTile: View {
    let url: URL
    let onRemove: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 6) {
            FileThumbnail(url: url, size: 56)
            Text(url.lastPathComponent)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 80)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(hover ? 0.11 : 0.05)))
        .overlay(alignment: .topTrailing) {
            if hover {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .offset(x: 5, y: -5)
            }
        }
        .onHover { hover = $0 }
        .onDrag { NSItemProvider(object: url as NSURL) }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Remove from Shelf", action: onRemove)
        }
        .help(url.path)
    }
}

// MARK: Clipboard

struct ClipboardTab: View {
    @ObservedObject var store: ClipboardStore
    @State private var copiedID: UUID?

    var body: some View {
        if store.items.isEmpty {
            EmptyState(symbol: "list.clipboard",
                       title: "Nothing copied yet",
                       subtitle: "Text you copy shows up here. Passwords are skipped.")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Recent copies")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button("Clear all") { store.clear() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                }
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(store.items) { item in
                            ClipRow(item: item, copied: copiedID == item.id) {
                                store.copy(item)
                                let newID = store.items.first?.id
                                copiedID = newID
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                    if copiedID == newID { copiedID = nil }
                                }
                            } onRemove: {
                                store.remove(item)
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }
}

struct ClipRow: View {
    let item: ClipItem
    let copied: Bool
    let onCopy: () -> Void
    let onRemove: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: onCopy) {
            HStack(spacing: 10) {
                Image(systemName: item.isLink ? "link" : "text.alignleft")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(item.isLink ? Color.cyan : Color.white.opacity(0.5))
                    .frame(width: 16)
                Text(item.preview)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 10)
                if copied {
                    Label("Copied", systemImage: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.green)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text(item.date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hover ? 0.1 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .contextMenu { Button("Delete", action: onRemove) }
        .animation(.spring(response: 0.3), value: copied)
    }
}

// MARK: Focus timer

struct TimerTab: View {
    @ObservedObject var timer: FocusTimer

    var body: some View {
        HStack(spacing: 30) {
            ZStack {
                Circle().stroke(.white.opacity(0.1), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: timer.state == .idle ? 1 : max(0.001, 1 - timer.progress))
                    .stroke(AngularGradient(colors: [.orange, .pink, .orange], center: .center),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.3), value: timer.remaining)
                VStack(spacing: 2) {
                    Text(FocusTimer.format(timer.remaining))
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.snappy, value: timer.remaining)
                    Text(timer.stateLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: 148, height: 148)

            VStack(alignment: .leading, spacing: 16) {
                Text("Focus session")
                    .font(.system(size: 17, weight: .bold))
                HStack(spacing: 8) {
                    ForEach([5, 15, 25, 50], id: \.self) { minutes in
                        PresetChip(minutes: minutes, selected: Int(timer.duration / 60) == minutes) {
                            timer.set(minutes: minutes)
                        }
                    }
                }
                HStack(spacing: 10) {
                    PillButton(title: timer.state == .running ? "Pause" : (timer.state == .paused ? "Resume" : "Start"),
                               symbol: timer.state == .running ? "pause.fill" : "play.fill",
                               prominent: true) {
                        if timer.state == .running { timer.pause() } else { timer.start() }
                    }
                    PillButton(title: "Reset", symbol: "arrow.counterclockwise") { timer.reset() }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct PresetChip: View {
    let minutes: Int
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text("\(minutes)m")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .frame(width: 44, height: 26)
                .background(Capsule().fill(selected ? Color.orange.opacity(0.9) : Color.white.opacity(hover ? 0.14 : 0.08)))
                .foregroundStyle(selected ? Color.black : Color.white)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: Notes

struct NotesTab: View {
    @AppStorage("halo.notes") private var text = ""

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: 13.5))
                .scrollContentBackground(.hidden)
                .padding(10)
            if text.isEmpty {
                Text("Jot something down… it stays here.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.leading, 15)
                    .padding(.top, 10)
                    .allowsHitTesting(false)
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
    }
}
