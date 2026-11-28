import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct NotchView: View {
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        let size = vm.currentSize
        let shape = NotchShape(topRadius: vm.topRadius, bottomRadius: vm.bottomRadius)

        ZStack(alignment: .top) {
            NotchBackground(vm: vm, shape: shape)

            if vm.isOpen {
                OpenNotchContent(vm: vm)
                    .padding(.horizontal, vm.topRadius)
                    .transition(.asymmetric(
                        insertion: .opacity
                            .combined(with: .scale(scale: 0.9, anchor: .top))
                            .animation(.spring(response: 0.42, dampingFraction: 0.8).delay(0.06)),
                        removal: .opacity.animation(.easeOut(duration: 0.1))))
            } else {
                CollapsedNotchContent(vm: vm)
                    .padding(.horizontal, vm.topRadius)
                    .transition(.opacity.animation(.easeInOut(duration: 0.2)))
            }
        }
        .frame(width: size.width + vm.topRadius * 2, height: size.height, alignment: .top)
        .clipShape(shape)
        .shadow(color: .black.opacity(vm.isOpen ? 0.55 : 0), radius: 24, y: 12)
        // Closed + music: a soft glow in the cover's color under the notch.
        .shadow(color: !vm.isOpen && vm.activity == .music ? vm.media.accent.opacity(0.75) : .clear, radius: 9, y: 2)
        .onDrop(of: [UTType.fileURL], isTargeted: $vm.isDropTargeted) { providers in
            vm.shelf.add(providers)
            vm.tab = .shelf
            return true
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.44, dampingFraction: 0.78), value: vm.isOpen)
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: vm.activity)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: Background

struct NotchBackground: View {
    @ObservedObject var vm: NotchViewModel
    let shape: NotchShape

    var body: some View {
        ZStack(alignment: .top) {
            if vm.isOpen && vm.style != .midnight {
                if vm.style == .aurora {
                    // Saturated color under the glass, plus a dark base so it never washes out.
                    Color.black.opacity(0.55)
                    AuroraView(colors: vm.auroraPalette)
                        .opacity(0.85)
                        .animation(.easeInOut(duration: 0.8), value: vm.tab)
                }
                Rectangle()
                    .fill(.clear)
                    .glassEffect(.regular.tint(.black.opacity(vm.style == .aurora ? 0.28 : 0.55)), in: shape)
                // A second dark layer keeps text readable over white windows.
                shape.fill(LinearGradient(colors: [.black.opacity(0.35), .black.opacity(vm.style == .aurora ? 0.05 : 0.15)],
                                          startPoint: .top, endPoint: .bottom))
                // Fade to black at the top so the panel grows out of the hardware notch.
                LinearGradient(colors: [.black, .black.opacity(0.85), .black.opacity(0)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: vm.notchSize.height + 26)
                // Light catching the glass edge.
                shape.stroke(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.08), .white.opacity(0.3)],
                                            startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
            } else {
                Color.black
            }
            if vm.isOpen && vm.isDropTargeted {
                shape.fill(Color.accentColor.opacity(0.22))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: Closed state

struct CollapsedNotchContent: View {
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        HStack(spacing: 0) {
            leading.frame(width: vm.earWidth)
            Color.clear.frame(width: vm.notchSize.width)
            trailing.frame(width: vm.earWidth)
        }
        .frame(height: vm.notchSize.height)
    }

    @ViewBuilder private var leading: some View {
        switch vm.activity {
        case .music:
            ArtworkView(image: vm.media.artwork, size: 20, radius: 5)
        case .timer:
            Image(systemName: vm.timer.state == .paused ? "pause.fill" : "timer")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.orange)
        case .charging:
            Image(systemName: "bolt.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.green)
                .symbolEffect(.pulse)
        case .recording:
            RecordingDot()
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder private var trailing: some View {
        switch vm.activity {
        case .music:
            AudioBars(isPlaying: vm.media.isPlaying, color: vm.media.accent)
                .frame(width: 18, height: 12)
        case .timer:
            Text(FocusTimer.format(vm.timer.remaining))
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.orange)
                .contentTransition(.numericText(countsDown: true))
        case .charging:
            Text("\(vm.battery.level)%")
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.green)
        case .recording:
            if let n = vm.capture.countdown {
                Text("\(n)")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .foregroundStyle(.red)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: n)
            } else {
                RecordingClock(start: vm.capture.recordingStart)
            }
        case .none:
            EmptyView()
        }
    }
}

// MARK: Open state

struct OpenNotchContent: View {
    @ObservedObject var vm: NotchViewModel
    @Namespace private var tabNamespace

    var body: some View {
        let side = (vm.openSize.width - vm.notchSize.width) / 2
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 2) {
                    ForEach(NotchTab.allCases) { tab in
                        TabButton(tab: tab, selected: $vm.tab, namespace: tabNamespace)
                    }
                }
                .padding(.leading, 14)
                .frame(width: side, alignment: .leading)

                Color.clear.frame(width: vm.notchSize.width)

                HStack(spacing: 12) {
                    BatteryBadge(battery: vm.battery)
                    SettingsMenu(vm: vm)
                }
                .padding(.trailing, 16)
                .frame(width: side, alignment: .trailing)
            }
            .frame(height: vm.notchSize.height)

            Group {
                switch vm.tab {
                case .home: HomeTab(media: vm.media)
                case .system: SystemTab(sys: vm.system, battery: vm.battery)
                case .controls: ControlsTab(controls: vm.controls, audio: vm.audio)
                case .capture: CaptureTab(capture: vm.capture, audio: vm.audio)
                case .calendar: CalendarTab(calendar: vm.calendar)
                case .shelf: ShelfTab(shelf: vm.shelf, isTargeted: vm.isDropTargeted)
                case .clipboard: ClipboardTab(store: vm.clipboard)
                case .timer: TimerTab(timer: vm.timer)
                case .notes: NotesTab()
                }
            }
            .id(vm.tab)
            .transition(.blurReplace)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .animation(.smooth(duration: 0.28), value: vm.tab)
    }
}

struct TabButton: View {
    let tab: NotchTab
    @Binding var selected: NotchTab
    let namespace: Namespace.ID
    @State private var hover = false

    var body: some View {
        Button {
            selected = tab
        } label: {
            ZStack {
                if selected == tab {
                    Capsule()
                        .fill(LinearGradient(colors: [tab.colors[0], tab.colors[1]], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.7))
                        .shadow(color: tab.accent.opacity(0.7), radius: 7)
                        .matchedGeometryEffect(id: "tab", in: namespace)
                } else if hover {
                    Capsule().fill(.white.opacity(0.1))
                }
                Image(systemName: tab.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected == tab ? Color.white : (hover ? tab.accent : Color.white.opacity(0.55)))
            }
            .frame(width: 30, height: 22)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(tab.title)
    }
}

struct BatteryBadge: View {
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        if battery.hasBattery {
            HStack(spacing: 5) {
                Text("\(battery.level)%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
                Image(systemName: battery.symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(battery.tint)
            }
        }
    }
}

struct SettingsMenu: View {
    @ObservedObject var vm: NotchViewModel
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Menu {
            Picker("Style", selection: $vm.style) {
                ForEach(NotchStyle.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
            Divider()
            Toggle("Launch at Login", isOn: Binding(
                get: { launchAtLogin },
                set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        launchAtLogin = on
                    } catch {
                        NSSound.beep()
                    }
                }))
            Text("Open anywhere: ⌃⌥Space")
            Divider()
            Button("Quit Halo") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
