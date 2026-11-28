// Renders the Halo app icon with SwiftUI and writes Resources/AppIcon.icns.
// Run from the repo root:  swift scripts/make-icon.swift
import AppKit
import SwiftUI

struct NotchCut: Shape {
    var flare: CGFloat
    var radius: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + flare, y: r.minY + flare), control: CGPoint(x: r.minX + flare, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + flare, y: r.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: r.minX + flare + radius, y: r.maxY), control: CGPoint(x: r.minX + flare, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - flare - radius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - flare, y: r.maxY - radius), control: CGPoint(x: r.maxX - flare, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - flare, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - flare, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct Icon: View {
    let pink = Color(red: 1, green: 0.28, blue: 0.55)
    let purple = Color(red: 0.55, green: 0.3, blue: 1)
    let blue = Color(red: 0.15, green: 0.6, blue: 1)
    let cyan = Color(red: 0.2, green: 0.95, blue: 0.95)
    let orange = Color(red: 1, green: 0.6, blue: 0.2)

    var body: some View {
        let squircle = RoundedRectangle(cornerRadius: 186, style: .continuous)
        let ringColors = [pink, orange, Color(red: 1, green: 0.9, blue: 0.4), cyan, blue, purple, pink]
        ZStack {
            // Body
            squircle.fill(LinearGradient(colors: [Color(red: 0.07, green: 0.06, blue: 0.16),
                                                  Color(red: 0.03, green: 0.02, blue: 0.07)],
                                         startPoint: .top, endPoint: .bottom))
            // Aurora wash
            ZStack {
                Circle().fill(purple).frame(width: 520, height: 520).padding(260).blur(radius: 120).offset(x: -170, y: 230).opacity(0.55)
                Circle().fill(pink).frame(width: 460, height: 460).padding(260).blur(radius: 120).offset(x: 200, y: 260).opacity(0.5)
                Circle().fill(blue).frame(width: 420, height: 420).padding(280).blur(radius: 130).offset(x: 0, y: 40).opacity(0.35)
            }
            .clipShape(squircle)

            // The halo: a glowing ring of light
            ZStack {
                Circle()
                    .stroke(AngularGradient(colors: ringColors, center: .center), lineWidth: 64)
                    .frame(width: 470, height: 470)
                    .padding(160)
                    .blur(radius: 46)
                    .opacity(0.9)
                Circle()
                    .stroke(AngularGradient(colors: ringColors, center: .center), lineWidth: 40)
                    .frame(width: 470, height: 470)
                    .padding(40)
                    .blur(radius: 6)
                Circle()
                    .stroke(Color.white.opacity(0.85), lineWidth: 7)
                    .frame(width: 470, height: 470)
                    .padding(20)
                    .blur(radius: 2)
            }
            .offset(y: 70)

            // Light spilling down from the notch
            Ellipse()
                .fill(RadialGradient(colors: [Color.white.opacity(0.55), pink.opacity(0.25), .clear],
                                     center: .top, startRadius: 0, endRadius: 260))
                .frame(width: 460, height: 260)
                .padding(80)
                .blur(radius: 24)
                .offset(y: -270)

            // The notch, flush with the top edge
            NotchCut(flare: 26, radius: 58)
                .fill(Color.black)
                .frame(width: 400, height: 132)
                .shadow(color: pink.opacity(0.9), radius: 30, y: 14)
                .shadow(color: purple.opacity(0.7), radius: 60, y: 30)
                .offset(y: -412 + 66)

            // Glass rim
            squircle.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.06), .white.opacity(0.18)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 5)
        }
        .frame(width: 824, height: 824)
        .clipShape(squircle)
        .shadow(color: .black.opacity(0.45), radius: 24, y: 16)
        .frame(width: 1024, height: 1024)
    }
}

@MainActor
func render() throws {
    let renderer = ImageRenderer(content: Icon())
    renderer.scale = 1
    guard let cg = renderer.cgImage else { throw NSError(domain: "icon", code: 1) }
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let png = rep.representation(using: .png, properties: [:]) else { throw NSError(domain: "icon", code: 2) }

    let fm = FileManager.default
    let iconset = URL(fileURLWithPath: "build/AppIcon.iconset")
    try? fm.removeItem(at: iconset)
    try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
    let master = URL(fileURLWithPath: "build/icon-1024.png")
    try png.write(to: master)
    try png.write(to: URL(fileURLWithPath: "docs/images/icon.png"))

    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let px = size * scale
            let name = scale == 1 ? "icon_\(size)x\(size).png" : "icon_\(size)x\(size)@2x.png"
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
            p.arguments = ["-z", "\(px)", "\(px)", master.path, "--out", iconset.appendingPathComponent(name).path]
            p.standardOutput = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
        }
    }
    let ic = Process()
    ic.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    ic.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
    try ic.run()
    ic.waitUntilExit()
    print("Wrote Resources/AppIcon.icns and docs/images/icon.png")
}

try MainActor.assumeIsolated { try render() }
