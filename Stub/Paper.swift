import SwiftUI
import AVFoundation
import CoreImage.CIFilterBuiltins

// MARK: Theme

enum PaperStyle: String, CaseIterable, Identifiable {
    case thermal, kraft
    var id: String { rawValue }

    var paper: Color { self == .thermal ? Color(red: 0.965, green: 0.962, blue: 0.950) : Color(red: 0.84, green: 0.72, blue: 0.53) }
    var ink: Color { self == .thermal ? Color(red: 0.20, green: 0.21, blue: 0.24) : Color(red: 0.25, green: 0.18, blue: 0.11) }
    var faint: Color { ink.opacity(0.45) }
    var highlight: Color { self == .thermal ? Color(red: 1, green: 0.86, blue: 0.35).opacity(0.75) : Color(red: 0.86, green: 0.42, blue: 0.30).opacity(0.45) }
    var stamp: Color { Color(red: 0.78, green: 0.16, blue: 0.14) }

    func dot(_ part: Part) -> Color {
        switch part {
        case .morning: Color(red: 0.86, green: 0.58, blue: 0.16)
        case .afternoon: Color(red: 0.27, green: 0.43, blue: 0.70)
        case .evening: ink.opacity(0.75)
        }
    }
}

extension Font {
    static func receipt(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: Shapes

/// Rectangle with a serrated top and bottom edge, like a torn-off receipt.
struct Serrated: Shape {
    var depth: CGFloat = 4
    var tooth: CGFloat = 9
    var animatableData: CGFloat {
        get { depth }
        set { depth = newValue }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = max(1, Int(r.width / tooth))
        let w = r.width / CGFloat(n)
        p.move(to: CGPoint(x: r.minX, y: r.minY + depth))
        for i in 0..<n {
            p.addLine(to: CGPoint(x: r.minX + w * (CGFloat(i) + 0.5), y: r.minY))
            p.addLine(to: CGPoint(x: r.minX + w * CGFloat(i + 1), y: r.minY + depth))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - depth))
        for i in (0..<n).reversed() {
            p.addLine(to: CGPoint(x: r.minX + w * (CGFloat(i) + 0.5), y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + w * CGFloat(i), y: r.maxY - depth))
        }
        p.closeSubpath()
        return p
    }
}

struct Wavy: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        var x = r.minX
        var up = true
        while x < r.maxX {
            let nx = min(x + 6, r.maxX)
            p.addQuadCurve(to: CGPoint(x: nx, y: r.midY), control: CGPoint(x: (x + nx) / 2, y: r.midY + (up ? -2 : 2)))
            x = nx
            up.toggle()
        }
        return p
    }
}

struct DashedRule: View {
    var color: Color
    var body: some View {
        Rectangle().fill(.clear).frame(height: 1)
            .overlay(Line().stroke(color, style: StrokeStyle(lineWidth: 1, dash: [2, 3])))
    }
}

struct Line: Shape {
    func path(in r: CGRect) -> Path {
        Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) }
    }
}

/// Fibre speckle so the paper doesn't read as a flat fill. Deterministic per seed.
struct PaperGrain: View {
    var ink: Color
    var body: some View {
        Canvas { ctx, size in
            var rng = SplitMix(seed: 42)
            for _ in 0..<Int(size.width * size.height / 140) {
                let x = Double.random(in: 0..<size.width, using: &rng)
                let y = Double.random(in: 0..<size.height, using: &rng)
                let a = Double.random(in: 0.02...0.07, using: &rng)
                ctx.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(ink.opacity(a)))
            }
        }
        .allowsHitTesting(false)
    }
}

struct SplitMix: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E3779B97F4A7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

struct GridBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { ctx, size in
            let line = scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06)
            var p = Path()
            stride(from: 0.0, through: size.width, by: 18).forEach { p.move(to: CGPoint(x: $0, y: 0)); p.addLine(to: CGPoint(x: $0, y: size.height)) }
            stride(from: 0.0, through: size.height, by: 18).forEach { p.move(to: CGPoint(x: 0, y: $0)); p.addLine(to: CGPoint(x: size.width, y: $0)) }
            ctx.stroke(p, with: .color(line), lineWidth: 0.5)
        }
        .background(scheme == .dark ? Color(white: 0.13) : Color(white: 0.955))
    }
}

// MARK: Barcode

struct Barcode: View {
    var code: String
    var ink: Color
    var body: some View {
        if let img = Self.image(code) {
            Image(decorative: img, scale: 1)
                .resizable().interpolation(.none)
                .renderingMode(.template).foregroundStyle(ink)
                .frame(height: 44)
        }
    }

    private static var cache: [String: CGImage] = [:]
    static func image(_ code: String) -> CGImage? {
        if let c = cache[code] { return c }
        let f = CIFilter.code128BarcodeGenerator()
        f.message = Data(code.utf8)
        f.quietSpace = 0
        guard let out = f.outputImage,
              // Code128 is black-on-white; turn white into transparency so it takes the ink colour.
              let masked = CIFilter(name: "CIMaskToAlpha", parameters: [kCIInputImageKey: out.applyingFilter("CIColorInvert")])?.outputImage,
              let cg = CIContext().createCGImage(masked, from: masked.extent) else { return nil }
        cache[code] = cg
        return cg
    }
}

// MARK: Sound

/// Tiny synthesised sound kit — no bundled audio files.
final class Sound {
    static let shared = Sound()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private lazy var tick = make(0.035) { t, _ in sin(2 * .pi * 2400 * t) * exp(-t * 160) * 0.35 }
    private lazy var tearBuf = make(0.55) { t, r in
        // Bursty high-passed noise: paper fibres snapping.
        let env = min(1, t * 40) * exp(-t * 4.5)
        let crackle = r.next() % 7 == 0 ? 1.0 : 0.35
        return (Double(r.next() % 2000) / 1000 - 1) * env * crackle * 0.32
    }
    private lazy var thump = make(0.3) { t, r in
        let body = sin(2 * .pi * 85 * t) * exp(-t * 18)
        let slap = (Double(r.next() % 2000) / 1000 - 1) * exp(-t * 90) * 0.5
        return (body + slap) * 0.55
    }

    private let queue = DispatchQueue(label: "stub.sound")

    private init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        queue.async { [self] in _ = (tick, tearBuf, thump); try? engine.start() } // warm up off the main thread
    }

    private func make(_ seconds: Double, _ f: (Double, inout SplitMix) -> Double) -> AVAudioPCMBuffer {
        let n = AVAudioFrameCount(seconds * format.sampleRate)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        buf.frameLength = n
        var rng = SplitMix(seed: 7)
        var prev = 0.0
        for i in 0..<Int(n) {
            let v = f(Double(i) / format.sampleRate, &rng)
            buf.floatChannelData![0][i] = Float(v - prev * 0.2) // light high-pass
            prev = v
        }
        return buf
    }

    enum Kind { case tick, tear, stamp }

    func play(_ kind: Kind) {
        guard UserDefaults.standard.object(forKey: "sounds") as? Bool ?? true else { return }
        queue.async { [self] in
            if !engine.isRunning { try? engine.start() }
            guard engine.isRunning else { return }
            let buf = switch kind { case .tick: tick; case .tear: tearBuf; case .stamp: thump }
            player.scheduleBuffer(buf, at: nil, options: .interrupts)
            player.play()
        }
    }
}

func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .levelChange) {
    NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
}
