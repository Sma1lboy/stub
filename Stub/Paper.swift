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

    var sectionColors: [Color] {
        [Color(red: 0.86, green: 0.58, blue: 0.16),
         Color(red: 0.27, green: 0.43, blue: 0.70),
         ink.opacity(0.75)]
    }

    var accentWarm: Color { sectionColors[0] }
    var accentCool: Color { sectionColors[1] }

    func dot(for sectionID: String, in sections: [DaySection]) -> Color {
        switch sectionID {
        case DaySection.morningID: return sectionColors[0]
        case DaySection.afternoonID: return sectionColors[1]
        case DaySection.eveningID: return sectionColors[2]
        default:
            let idx = sections.firstIndex { $0.id == sectionID } ?? 0
            return sectionColors[idx % sectionColors.count]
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
        // Hand-torn: each tooth's height and peak position wobble a little (deterministic).
        var rng = SplitMix(seed: 3)
        func j(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat { CGFloat.random(in: lo...hi, using: &rng) }
        p.move(to: CGPoint(x: r.minX, y: r.minY + depth))
        for i in 0..<n {
            p.addLine(to: CGPoint(x: r.minX + w * (CGFloat(i) + j(0.3, 0.7)), y: r.minY + depth * j(-0.3, 0.35)))
            p.addLine(to: CGPoint(x: r.minX + w * CGFloat(i + 1), y: r.minY + depth * j(0.85, 1.2)))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - depth))
        for i in (0..<n).reversed() {
            p.addLine(to: CGPoint(x: r.minX + w * (CGFloat(i) + j(0.3, 0.7)), y: r.maxY - depth * j(-0.3, 0.35)))
            p.addLine(to: CGPoint(x: r.minX + w * CGFloat(i), y: r.maxY - depth * j(0.85, 1.2)))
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
    private lazy var feed = make(0.24) { t, _ in
        let pulse = (t * 42).truncatingRemainder(dividingBy: 1) < 0.5 ? 1.0 : 0.2
        return sin(t * 2 * .pi * 235) * pulse * min(1, t * 80, (0.24 - t) * 28) * 0.09
    }
    private lazy var tick = make(0.035) { t, _ in sin(2 * .pi * 2400 * t) * exp(-t * 160) * 0.35 }
    private lazy var tearBuf = make(0.55) { t, r in
        // Bursty high-passed noise: paper fibres snapping.
        let env = min(1, t * 40) * exp(-t * 4.5)
        let crackle = r.next() % 7 == 0 ? 1.0 : 0.35
        return (Double(r.next() % 2000) / 1000 - 1) * env * crackle * 0.32
    }
    private lazy var whir = make(0.9) { t, r in
        // Thermal print head: motor buzz chopped into line-feed steps (matches the 30-step feed).
        let step = (t * 33).truncatingRemainder(dividingBy: 1) < 0.55 ? 1.0 : 0.25
        let motor = sin(2 * .pi * 190 * t) * 0.5 + sin(2 * .pi * 380 * t) * 0.2
        let hiss = Double(r.next() % 2000) / 1000 - 1
        let env = min(1, t * 30) * min(1, (0.9 - t) * 20)
        return (motor * 0.6 + hiss * 0.4) * step * env * 0.16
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
        queue.async { [self] in _ = (tick, tearBuf, thump, whir); try? engine.start() } // warm up off the main thread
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

    enum Kind { case tick, tear, stamp, print, line }

    func play(_ kind: Kind) {
        guard UserDefaults.standard.object(forKey: "sounds") as? Bool ?? true else { return }
        queue.async { [self] in
            if !engine.isRunning { try? engine.start() }
            guard engine.isRunning else { return }
            let buf = switch kind { case .tick: tick; case .tear: tearBuf; case .stamp: thump; case .print: whir; case .line: feed }
            player.scheduleBuffer(buf, at: nil, options: .interrupts)
            player.play()
        }
    }
}

func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .levelChange) {
    NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
}

// MARK: Paper texture

/// Procedural paper: low-frequency tone mottling, pulp clouds, per-pixel grain, fibres and specks.
/// Rendered once per style into a tileable RGBA image (black = darker, white = lighter) and laid over the receipt.
enum PaperTexture {
    static let tile = CGSize(width: 380, height: 1024) // points; rendered at 2x
    private static var cache: [PaperStyle: CGImage] = [:]
    private static let lock = NSLock()

    static func cached(_ style: PaperStyle) -> CGImage? { lock.withLock { cache[style] } }

    /// Blocks while rendering (~tens of ms in Release). Call off the main thread when not cached.
    static func image(_ style: PaperStyle) -> CGImage {
        if let c = cached(style) { return c }
        let img = style == .thermal
            ? make(mottle: 0.06, cloud: 0.035, pulp: 0.03, grain: 0.05, fibres: 500, fibreAmp: 0.10, specks: 60, seed: 11)
            : make(mottle: 0.10, cloud: 0.06, pulp: 0.045, grain: 0.07, fibres: 1600, fibreAmp: 0.16, specks: 420, seed: 23)
        lock.withLock { cache[style] = img }
        return img
    }

    private static func make(mottle: Float, cloud: Float, pulp: Float, grain: Float,
                             fibres: Int, fibreAmp: Float, specks: Int, seed: UInt64) -> CGImage {
        let w = Int(tile.width) * 2, h = Int(tile.height) * 2
        var rng = SplitMix(seed: seed)
        var v = [Float](repeating: 0, count: w * h)

        // Smooth value noise on a lattice that wraps, so the tile repeats without a seam.
        func octave(_ cell: Int, _ amp: Float) {
            let gx = max(1, w / cell), gy = max(1, h / cell)
            let lat = (0..<gx * gy).map { _ in Float.random(in: -1...1, using: &rng) }
            let sx = Float(gx) / Float(w), sy = Float(gy) / Float(h)
            v.withUnsafeMutableBufferPointer { buf in
                for y in 0..<h {
                    let fy = Float(y) * sy, y0 = Int(fy), t = fy - Float(y0), ty = t * t * (3 - 2 * t)
                    let r0 = (y0 % gy) * gx, r1 = ((y0 + 1) % gy) * gx
                    for x in 0..<w {
                        let fx = Float(x) * sx, x0 = Int(fx), u = fx - Float(x0), tx = u * u * (3 - 2 * u)
                        let a0 = x0 % gx, a1 = (x0 + 1) % gx
                        let top = lat[r0 + a0] + (lat[r0 + a1] - lat[r0 + a0]) * tx
                        let bot = lat[r1 + a0] + (lat[r1 + a1] - lat[r1 + a0]) * tx
                        buf[y * w + x] += (top + (bot - top) * ty) * amp
                    }
                }
            }
        }
        octave(256, mottle)
        octave(48, cloud)
        octave(9, pulp)
        for i in 0..<v.count { v[i] += Float.random(in: -grain...grain, using: &rng) }

        // Fibres: short, slightly bent strokes; most darker, some lighter than the paper.
        for _ in 0..<fibres {
            var x = Float.random(in: 0..<Float(w), using: &rng), y = Float.random(in: 0..<Float(h), using: &rng)
            var a = Float.random(in: 0..<(2 * .pi), using: &rng)
            let bend = Float.random(in: -0.08...0.08, using: &rng)
            let len = Int.random(in: 8...40, using: &rng)
            let amp = fibreAmp * Float.random(in: 0.4...1, using: &rng) * (Float.random(in: 0..<1, using: &rng) < 0.65 ? -1 : 1)
            for _ in 0..<len {
                let ix = (Int(x) % w + w) % w, iy = (Int(y) % h + h) % h
                v[iy * w + ix] += amp
                x += cos(a); y += sin(a); a += bend
            }
        }
        // Specks: dark flecks of pulp.
        for _ in 0..<specks {
            let cx = Int.random(in: 0..<w, using: &rng), cy = Int.random(in: 0..<h, using: &rng)
            let r = Int.random(in: 0...2, using: &rng), amp = Float.random(in: 0.15...0.45, using: &rng)
            for dy in -r...r { for dx in -r...r where dx * dx + dy * dy <= r * r {
                v[((cy + dy + h) % h) * w + (cx + dx + w) % w] -= amp
            } }
        }

        // Negative → black with alpha, positive → white with alpha (premultiplied).
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<v.count {
            let a = UInt8(min(1, abs(v[i])) * 255)
            let c: UInt8 = v[i] > 0 ? a : 0
            px[i * 4] = c; px[i * 4 + 1] = c; px[i * 4 + 2] = c; px[i * 4 + 3] = a
        }
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }
}

struct PaperTextureView: View {
    var style: PaperStyle
    @State private var img: CGImage?

    init(style: PaperStyle) {
        self.style = style
        _img = State(initialValue: PaperTexture.cached(style))
    }

    var body: some View {
        ZStack {
            if let img {
                Image(decorative: img, scale: 2).resizable(resizingMode: .tile)
            }
            // Paper is slightly darker toward its long edges, as a strip off a roll is.
            LinearGradient(stops: [.init(color: .black.opacity(0.07), location: 0), .init(color: .clear, location: 0.07),
                                   .init(color: .clear, location: 0.93), .init(color: .black.opacity(0.07), location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: style) {
            let s = style
            img = await Task.detached(priority: .userInitiated) { PaperTexture.image(s) }.value
        }
    }
}
