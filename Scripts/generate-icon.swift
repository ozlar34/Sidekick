#!/usr/bin/env swift

// Run from the repository root with swift Scripts/generate-icon.swift.
// The 160-point canvas includes the transparent margin and shadow.
// Both app and menu bar artwork use the same path for the mask.

import AppKit
import SwiftUI

func rgb(_ n: Int) -> Color {
    Color(red: Double(n >> 16) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
}
func gradient(_ ns: Int..., from a: UnitPoint = .top, to b: UnitPoint = .bottom) -> LinearGradient {
    LinearGradient(colors: ns.map(rgb), startPoint: a, endPoint: b)
}
func panel(_ n: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: n, style: .continuous) }
func base(_ color: LinearGradient) -> some View {
    panel(30).fill(color)
        .overlay(
            panel(30).strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.6), .white.opacity(0.1), .black.opacity(0.17)], startPoint: .top,
                    endPoint: .bottom), lineWidth: 1.55)
        )
        .frame(width: 130, height: 130)
}
func rim(_ radius: CGFloat, _ power: Double = 0.85) -> some View {
    panel(radius).strokeBorder(
        LinearGradient(
            colors: [.white.opacity(power), .white.opacity(0.13), .white.opacity(0.4)], startPoint: .topLeading,
            endPoint: .bottomTrailing), lineWidth: 1.55)
}

struct Mask: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: .init(x: 0.6, y: 1.6))
        p.addQuadCurve(to: .init(x: 3.4, y: 0.6), control: .init(x: 0.4, y: -0.8))
        p.addCurve(to: .init(x: 32, y: 5), control1: .init(x: 12, y: 4.5), control2: .init(x: 20, y: 1))
        p.addCurve(to: .init(x: 60.6, y: 0.6), control1: .init(x: 44, y: 1), control2: .init(x: 52, y: 4.5))
        p.addQuadCurve(to: .init(x: 63.4, y: 1.6), control: .init(x: 63.6, y: -0.8))
        p.addCurve(to: .init(x: 43, y: 27), control1: .init(x: 61, y: 18), control2: .init(x: 56, y: 28))
        p.addCurve(to: .init(x: 32, y: 22), control1: .init(x: 37, y: 26.6), control2: .init(x: 35, y: 22))
        p.addCurve(to: .init(x: 21, y: 27), control1: .init(x: 29, y: 22), control2: .init(x: 27, y: 26.6))
        p.addCurve(to: .init(x: 0.6, y: 1.6), control1: .init(x: 8, y: 28), control2: .init(x: 3, y: 18))
        p.closeSubpath()
        return p.applying(.init(scaleX: r.width / 64, y: r.height / 28))
    }
}
struct Visor: View {
    var mono: Bool = false
    var body: some View {
        ZStack {
            if mono {
                Mask().fill(.black)
            } else {
                Mask().fill(gradient(0x504087, 0x211856, 0x120f38, from: .topLeading, to: .bottomTrailing))
                    .overlay(Mask().stroke(gradient(0x8272c0, 0x211651), lineWidth: 0.7))
            }
            ForEach([CGFloat(-1), 1], id: \.self) { sign in
                Capsule().fill(.white).frame(width: 15, height: 8.7)
                    .rotationEffect(.degrees(-sign * 13))
                    .offset(x: sign * 13.4, y: 0.7).blendMode(mono ? .destinationOut : .normal)
            }
        }.frame(width: 64, height: 28).compositingGroup()
    }
}
struct BackPage: View {
    var body: some View {
        panel(14).fill(gradient(0xb9edff, 0x80a1fc, 0x4275f4))
            .overlay(rim(14)).frame(width: 64, height: 90)
            .shadow(color: rgb(0x26127a).opacity(0.32), radius: 4, x: -2, y: 4)
    }
}
struct Cape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: .init(x: 92, y: 39))
        p.addCurve(to: .init(x: 24, y: 61), control1: .init(x: 58, y: 73), control2: .init(x: 50, y: 41))
        p.addQuadCurve(to: .init(x: 24, y: 64), control: .init(x: 21, y: 63))
        p.addCurve(to: .init(x: 35, y: 108), control1: .init(x: 36, y: 75), control2: .init(x: 34, y: 93))
        p.addQuadCurve(to: .init(x: 39, y: 110), control: .init(x: 35, y: 113))
        p.addCurve(to: .init(x: 96, y: 116), control1: .init(x: 56, y: 94), control2: .init(x: 68, y: 130))
        p.closeSubpath()
        return p
    }
}
let frost = gradient(0xffffff, 0xfcfbff, 0xdedfff)
let shade = rgb(0x261177).opacity(0.40)
let softInk = rgb(0xa6a6f1)
let ink = rgb(0x5743dc)
struct Dash: View {
    var body: some View {
        ZStack {
            ZStack {
                Cape().fill(
                    gradient(
                        0xff9f53, 0xff4846, 0xc61153, from: .init(x: 0.22, y: 0.30), to: .init(x: 0.41, y: 0.71)))
                Path { p in
                    p.move(to: .init(x: 23, y: 63))
                    p.addCurve(
                        to: .init(x: 86, y: 49), control1: .init(x: 46, y: 57), control2: .init(x: 65, y: 93))
                    p.addCurve(
                        to: .init(x: 44, y: 107), control1: .init(x: 83, y: 85), control2: .init(x: 68, y: 82))
                    p.addLine(to: .init(x: 27, y: 117))
                    p.closeSubpath()
                }.fill(
                    gradient(
                        0xd41b48, 0xff6241, 0xff8a52, from: .init(x: 0.3, y: 0.38), to: .init(x: 0.22, y: 0.68)))
                Path { p in
                    p.move(to: .init(x: 34, y: 109))
                    p.addCurve(
                        to: .init(x: 82, y: 74), control1: .init(x: 53, y: 75), control2: .init(x: 60, y: 103))
                    p.addLine(to: .init(x: 82, y: 124))
                    p.addLine(to: .init(x: 34, y: 117))
                    p.closeSubpath()
                }.fill(gradient(0xaa1044, 0xff5d3d, from: .init(x: 0.30, y: 0.56), to: .init(x: 0.31, y: 0.72)))
            }.frame(width: 160, height: 160).clipShape(Cape())
                .overlay(
                    Cape().stroke(
                        gradient(0xffd099, 0xff715d, from: .init(x: 0.25, y: 0.30), to: .init(x: 0.31, y: 0.66)),
                        lineWidth: 1)
                )
                .rotationEffect(.degrees(-6)).offset(x: 0, y: -1)
                .shadow(color: shade, radius: 3, y: 4)
            BackPage().rotationEffect(.degrees(8)).offset(x: 7, y: 2)
            ZStack {
                panel(15).fill(frost).overlay(rim(15)).frame(width: 65, height: 88)
                Visor().scaleEffect(1.12).offset(y: -15)
                VStack(alignment: .leading, spacing: 7.6) {
                    Capsule().fill(ink).frame(width: 36, height: 6.5)
                    Capsule().fill(softInk).frame(width: 26, height: 5.5)
                }.offset(y: 17)
            }.compositingGroup().shadow(color: shade, radius: 4, x: -2, y: 4)
                .rotationEffect(.degrees(16)).offset(x: 18, y: -5)
        }
    }
}

struct AppIcon: View {
    var body: some View {
        ZStack {
            base(gradient(0x9bafff, 0x574cf4, 0x3022a8, from: .topLeading, to: .bottomTrailing))
            Dash()
        }.frame(width: 160, height: 160).compositingGroup()
            .shadow(color: .black.opacity(0.16), radius: 4, y: 4)
            .shadow(color: .black.opacity(0.12), radius: 0.7, y: 1)
    }
}

struct LensDash: View {
    var body: some View {
        ZStack {
            Dash().scaleEffect(0.89).offset(x: -12, y: -3)
            ZStack {
                Capsule().fill(gradient(0x9caaff, 0x4433c7)).frame(width: 14, height: 48)
                    .overlay(Capsule().stroke(rgb(0x4334ac), lineWidth: 1.4))
                    .rotationEffect(.degrees(-43)).offset(x: 28, y: 34)
                Circle().fill(gradient(0xa6f1ff, 0x61b2ff)).opacity(0.56)
                    .overlay(Circle().stroke(rgb(0xffffff).opacity(0.94), lineWidth: 3))
                    .overlay(Circle().inset(by: 6).trim(from: 0.53, to: 0.68).stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round)))
                    .frame(width: 44, height: 44)
                Circle().stroke(gradient(0x5d50bf, 0x190f54), lineWidth: 6).frame(width: 49, height: 49)
            }.offset(x: 28, y: 7)
            Image(systemName: "sparkle").font(.system(size: 22, weight: .medium)).foregroundStyle(rgb(0xff9f24)).offset(x: -49, y: -43)
            Image(systemName: "sparkle").font(.system(size: 13, weight: .bold)).foregroundStyle(rgb(0x927eff)).offset(x: -63, y: -26)
        }.frame(width: 160, height: 160)
    }
}

// Render once at full resolution, then filter down so the small versions
// retain the thin lines, alpha around the cape and the transparent eye holes.
@MainActor
func render(_ view: some View, pixels: Int, points: CGFloat) -> CGImage {
    let renderer = ImageRenderer(content: view)
    renderer.scale = CGFloat(pixels) / points
    guard let image = renderer.cgImage, image.width == pixels, image.height == pixels else {
        fatalError("Expected a square image of \(pixels) pixels")
    }
    return image
}

func png(_ image: CGImage, size: Int) -> Data {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    return bitmap.representation(using: .png, properties: [:])!
}

try MainActor.assumeIsolated {
    let resources = URL(fileURLWithPath: "Resources", isDirectory: true)
    let set = resources.appendingPathComponent("AppIcon.iconset")
    try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    let search = render(LensDash(), pixels: 640, points: 160)
    try png(search, size: 208).write(to: resources.appendingPathComponent("DashSearch.png"), options: .atomic)
    let icon = render(AppIcon(), pixels: 1024, points: 160)
    let mask = Visor(mono: true).scaleEffect(0.28).rotationEffect(.degrees(12)).frame(width: 18, height: 18)
    let status = render(mask, pixels: 288, points: 18)
    try png(icon, size: 1024).write(to: resources.appendingPathComponent("AppIcon_master.png"), options: .atomic)
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        for points in [16, 32, 128, 256, 512] {
            let name = "icon_\(points)x\(points)\(suffix).png"
            try png(icon, size: points * scale).write(to: set.appendingPathComponent(name), options: .atomic)
        }
        let name = "StatusBarIconTemplate\(suffix).png"
        try png(status, size: 18 * scale).write(to: resources.appendingPathComponent(name), options: .atomic)
    }

    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    task.arguments = ["-c", "icns", "-o", resources.appendingPathComponent("AppIcon.icns").path, set.path]
    try task.run()
    task.waitUntilExit()
    exit(task.terminationStatus)
}
