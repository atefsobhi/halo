import SwiftUI

struct SystemTab: View {
    @ObservedObject var sys: SystemMonitor
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        HStack(spacing: 16) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    GaugeCard(title: "CPU", value: sys.cpu, history: sys.cpuHistory,
                              colors: [Color(red: 0.1, green: 0.85, blue: 1), Color(red: 0.25, green: 0.4, blue: 1)],
                              detail: "\(sys.coreCount) cores")
                    GaugeCard(title: "GPU", value: sys.gpu ?? 0, history: sys.gpuHistory,
                              colors: [Color(red: 0.75, green: 0.35, blue: 1), Color(red: 1, green: 0.3, blue: 0.6)],
                              detail: sys.gpu == nil ? "n/a" : "Apple GPU")
                    GaugeCard(title: "Memory", value: sys.memoryFraction * 100, history: sys.memoryHistory,
                              colors: [Color(red: 0.25, green: 1, blue: 0.55), Color(red: 0.1, green: 0.75, blue: 0.7)],
                              detail: "\(gb(sys.memoryUsed)) / \(gb(sys.memoryTotal)) GB")
                    GaugeCard(title: battery.isCharging ? "Charging" : "Battery", value: Double(battery.level), history: [],
                              colors: battery.level <= 20 && !battery.onAC
                                  ? [.red, .orange]
                                  : [Color(red: 1, green: 0.85, blue: 0.2), Color(red: 0.3, green: 0.95, blue: 0.4)],
                              detail: batteryDetail)
                }
                HStack(spacing: 8) {
                    StatChip(symbol: "arrow.down", text: SystemMonitor.rate(sys.netIn), tint: .cyan)
                    StatChip(symbol: "arrow.up", text: SystemMonitor.rate(sys.netOut), tint: .pink)
                    StatChip(symbol: "internaldrive.fill",
                             text: ByteCountFormatter.string(fromByteCount: sys.diskFree, countStyle: .decimal) + " free",
                             tint: .orange)
                    StatChip(symbol: "thermometer.medium", text: sys.thermalText, tint: thermalColor)
                }
                Text(healthLine)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ProcessList(sys: sys)
                .frame(width: 236)
        }
        .onAppear { sys.setActive(true) }
        .onDisappear { sys.setActive(false) }
    }

    private func gb(_ bytes: UInt64) -> String {
        String(format: "%.1f", Double(bytes) / 1_073_741_824)
    }

    private var batteryDetail: String {
        if battery.onAC, let w = sys.adapterWatts { return "\(w) W adapter" }
        if let t = sys.timeRemaining {
            let m = Int(t / 60)
            return "\(m / 60)h \(m % 60)m left"
        }
        return battery.onAC ? "On power" : "On battery"
    }

    private var healthLine: String {
        var parts: [String] = []
        if let h = sys.batteryHealth { parts.append("Battery health \(h)%") }
        if let c = sys.batteryCycles { parts.append("\(c) cycles") }
        if let t = sys.batteryTemperature { parts.append(String(format: "%.0f°C", t)) }
        if let w = sys.batteryWatts, w > 0.5 { parts.append(String(format: "%.1f W %@", w, battery.onAC ? "in" : "draw")) }
        return parts.joined(separator: "  ·  ")
    }

    private var thermalColor: Color {
        switch sys.thermal {
        case .nominal: return .mint
        case .fair: return .yellow
        case .serious: return .orange
        default: return .red
        }
    }
}

struct GaugeCard: View {
    let title: String
    let value: Double
    let history: [Double]
    let colors: [Color]
    let detail: String

    var body: some View {
        GlassCard(tint: colors[0]) {
            VStack(spacing: 5) {
                ZStack {
                    Circle().stroke(.white.opacity(0.1), lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: min(max(value, 0), 100) / 100)
                        .stroke(AngularGradient(colors: colors + [colors[0]], center: .center),
                                style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .shadow(color: colors[0].opacity(0.7), radius: 6)
                        .animation(.spring(response: 0.6), value: value)
                    Text("\(Int(value.rounded()))%")
                        .font(.system(size: 14, weight: .heavy, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(.snappy, value: Int(value.rounded()))
                }
                .frame(width: 58, height: 58)
                Text(title).font(.system(size: 11.5, weight: .bold))
                Text(detail)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Sparkline(values: history, color: colors[0])
                    .frame(height: 14)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
        }
    }
}

struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { geo in
            if values.count > 1 {
                let w = geo.size.width, h = geo.size.height
                let step = w / CGFloat(max(values.count - 1, 1))
                let points = values.enumerated().map { i, v in
                    CGPoint(x: CGFloat(i) * step, y: h - CGFloat(min(max(v, 0), 100) / 100) * h)
                }
                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: h))
                        points.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: points.last?.x ?? w, y: h))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.45), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.addLines(points)
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

struct StatChip: View {
    let symbol: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, minHeight: 24)
        .background(Capsule().fill(tint.opacity(0.14)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.3), lineWidth: 0.7))
    }
}

struct ProcessList: View {
    @ObservedObject var sys: SystemMonitor

    var body: some View {
        GlassCard(tint: .cyan) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Top apps").font(.system(size: 12, weight: .bold))
                    Spacer()
                    SortChip(title: "CPU", on: sys.sort == .cpu) { sys.sort = .cpu }
                    SortChip(title: "RAM", on: sys.sort == .memory) { sys.sort = .memory }
                }
                .padding(.bottom, 2)
                ForEach(sys.processes) { proc in
                    ProcessRow(proc: proc, showMemory: sys.sort == .memory)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
        }
    }
}

struct SortChip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(on ? Color.cyan.opacity(0.85) : Color.white.opacity(0.08)))
                .foregroundStyle(on ? Color.black : Color.white.opacity(0.7))
        }
        .buttonStyle(.plain)
    }
}

struct ProcessRow: View {
    let proc: SystemMonitor.Proc
    let showMemory: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 7) {
            Group {
                if let icon = proc.app?.icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "gearshape.fill").resizable().padding(2).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: 17, height: 17)
            Text(proc.name)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            if hover, let app = proc.app {
                Button {
                    if NSEvent.modifierFlags.contains(.option) { app.forceTerminate() } else { app.terminate() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.red.opacity(0.9))
                }
                .buttonStyle(.plain)
                .help("Quit (hold ⌥ to force quit)")
            } else {
                Text(showMemory ? memory : String(format: "%.0f%%", proc.cpu))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(usageColor)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(hover ? 0.08 : 0)))
        .onHover { hover = $0 }
    }

    private var memory: String {
        proc.memoryMB >= 1024 ? String(format: "%.1f GB", proc.memoryMB / 1024) : String(format: "%.0f MB", proc.memoryMB)
    }

    private var usageColor: Color {
        let load = showMemory ? proc.memoryMB / 2048 : proc.cpu / 100
        if load > 0.6 { return .red }
        if load > 0.25 { return .orange }
        return .white.opacity(0.7)
    }
}
