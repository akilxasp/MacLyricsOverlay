import AppKit
import SwiftUI

/// The ASCII halo: the Halo's glow redrawn as a grid of small glowing glyphs. Bright cells near the
/// middle get hollow squares in pale, near-white colors; the glow thins out through plus signs and
/// short bars to faint dots at the edge, in deeper palette colors. A faint, blurred Halo sits behind
/// the grid as an ambient haze.
///
/// Cost: the glyph images (each with its glow baked in) are drawn once per palette and size. Each
/// frame (12 a second, the stepped look suits the style) only works out a few gaussian lobes per cell
/// and swaps the image or opacity of the cells whose glyph changed. Hidden cells cost nothing to draw.
struct GlyphHaloBackground: NSViewRepresentable {
    let palette: [Color]
    let speed: Double
    let blur: Double
    /// Grid pitch in points.
    let cell: Double
    let paused: Bool

    func makeNSView(context: Context) -> GlyphHaloView { GlyphHaloView() }

    func updateNSView(_ view: GlyphHaloView, context: Context) {
        view.update(colors: palette.map { NSColor($0).usingColorSpace(.sRGB) ?? .gray },
                    speed: paused ? 0 : speed, blur: blur, cell: cell)
    }
}

final class GlyphHaloView: NSView {
    private enum Glyph: Int, CaseIterable { case dot, bar, plus, square, gridSquare, swirl }

    private let haze: BlobView
    private let glyphs: NSView
    private var cells: [CALayer] = []
    /// Per cell: what it shows now (see `key`), -1 = empty, -2 = needs drawing.
    private var shown: [Int] = []
    /// Per cell: fixed random values for twinkle phase, rare glyphs and color jitter.
    private var seeds: [(a: Double, b: Double, c: Double)] = []
    private var centers: [(u: Double, v: Double)] = []
    /// Cells are also grouped in 3×3 blocks. Mixing in each block's glow gives the halo a stepped,
    /// pixel-art outline instead of a smooth oval.
    private var cellBlock: [Int] = []
    private var blockCenters: [(u: Double, v: Double)] = []
    private var blockGain: [Double] = []
    private var cols = 0, rows = 0
    private var gridSize: CGSize = .zero
    private var pitch: CGFloat = 0          // used pitch (may grow to cap the cell count)
    private var wantedPitch: CGFloat = 16
    private var colors: [NSColor] = []
    private var images: [Int: CGImage] = [:]
    private var imageScale: CGFloat = 0
    private var imagePitch: CGFloat = 0
    private var speed = -1.0
    private var time = 0.0
    private var lastTick = 0.0
    private var timer: Timer?

    private static let colorSteps = 8
    private static let alphaSteps = 6
    private static let fps = 12.0
    /// Seconds per loop at speed 1, like the Halo.
    private static let loop = 60.0
    private static let maxCells = 2000
    /// Glow lobes in -1…1 space: size, rest position, Lissajous cycles per loop, phase, strength.
    private static let lobes: [(r: Double, x: Double, y: Double, fx: Double, fy: Double, phase: Double, w: Double)] = [
        (0.46, 0.00, 0.00, 1, 2, 0.0, 0.75), (0.34, -0.36, 0.20, 2, 1, 1.7, 0.60),
        (0.32, 0.38, -0.16, 1, 3, 3.1, 0.60), (0.26, -0.56, -0.28, 3, 2, 4.4, 0.50),
        (0.28, 0.56, 0.26, 2, 3, 2.2, 0.50),
    ]

    override init(frame: NSRect) {
        haze = BlobView()
        glyphs = NSView()
        super.init(frame: frame)
        wantsLayer = true
        haze.alphaValue = 0.32
        haze.autoresizingMask = [.width, .height]
        addSubview(haze)
        glyphs.wantsLayer = true
        glyphs.autoresizingMask = [.width, .height]
        addSubview(glyphs)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Purely decorative: let clicks and drags reach the lyrics above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        haze.frame = bounds
        glyphs.frame = bounds
        if bounds.size != gridSize { rebuildGrid() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshImagesIfNeeded()
        updateTimer()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshImagesIfNeeded()
    }

    func update(colors new: [NSColor], speed newSpeed: Double, blur newBlur: Double, cell newCell: Double) {
        haze.update(colors: new.map(\.cgColor), speed: newSpeed, blur: newBlur)
        var redraw = false
        if new != colors {
            if !colors.isEmpty, let l = glyphs.layer {     // cross-fade to the new palette, like the Halo
                let t = CATransition()
                t.type = .fade
                t.duration = 1
                l.add(t, forKey: "palette")
            }
            colors = new
            images = [:]
            redraw = true
        }
        if abs(CGFloat(newCell) - wantedPitch) > 0.01 {
            wantedPitch = max(4, CGFloat(newCell))
            rebuildGrid()
        }
        if newSpeed != speed {
            speed = newSpeed
            updateTimer()
        }
        refreshImagesIfNeeded()
        if redraw { render() }
    }

    // MARK: Grid

    private func rebuildGrid() {
        gridSize = bounds.size
        cells.forEach { $0.removeFromSuperlayer() }
        cells = []; shown = []; seeds = []; centers = []
        cellBlock = []; blockCenters = []; blockGain = []
        let w = Double(bounds.width), h = Double(bounds.height)
        guard w > 1, h > 1, let host = glyphs.layer else { cols = 0; rows = 0; return }
        var p = Double(wantedPitch)
        while (w / p) * (h / p) > Double(Self.maxCells) { p *= 1.1 }
        pitch = CGFloat(p)
        cols = max(1, Int(w / p)); rows = max(1, Int(h / p))
        let x0 = (w - Double(cols) * p) / 2 + p / 2
        let y0 = (h - Double(rows) * p) / 2 + p / 2
        let bcols = (cols + 2) / 3, brows = (rows + 2) / 3
        for br in 0..<brows {
            for bc in 0..<bcols {
                let x = x0 + Double(bc * 3 + 1) * p, y = y0 + Double(br * 3 + 1) * p
                blockCenters.append((x / w * 2 - 1, y / h * 2 - 1))
                blockGain.append(0.75 + 0.5 * Self.hash(br * bcols + bc, 4))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for r in 0..<rows {
            for c in 0..<cols {
                let i = r * cols + c
                let x = x0 + Double(c) * p, y = y0 + Double(r) * p
                let l = CALayer()
                // Twice the pitch, so each glyph's glow can spill into its neighbours.
                l.bounds = CGRect(x: 0, y: 0, width: 2 * p, height: 2 * p)
                l.position = CGPoint(x: x, y: y)
                l.isHidden = true
                host.addSublayer(l)
                cells.append(l)
                shown.append(-2)
                seeds.append((Self.hash(i, 1), Self.hash(i, 2), Self.hash(i, 3)))
                centers.append((x / w * 2 - 1, y / h * 2 - 1))
                cellBlock.append((r / 3) * bcols + c / 3)
            }
        }
        CATransaction.commit()
        refreshImagesIfNeeded()
        render()
    }

    private func refreshImagesIfNeeded() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard scale != imageScale || pitch != imagePitch || images.isEmpty else { return }
        imageScale = scale
        imagePitch = pitch
        images = [:]
        guard pitch > 0, !colors.isEmpty else { return }
        for g in Glyph.allCases {
            for s in 0..<Self.colorSteps {
                images[Self.imageKey(g, s)] = Self.drawGlyph(g, color: tint(s), pitch: pitch, scale: scale)
            }
        }
        for l in cells { l.contentsScale = scale }
        for i in shown.indices { shown[i] = -2 }
        render()
    }

    /// Color step 0 is the hot middle (palette color washed toward white), the last step the edge.
    private func tint(_ step: Int) -> NSColor {
        let u = Double(step) / Double(Self.colorSteps - 1)
        let n = colors.count
        let f = u * Double(n - 1)
        let i = min(Int(f), n - 1), j = min(i + 1, n - 1)
        let a = colors[i], b = colors[j], t = CGFloat(f - Double(i))
        let r = a.redComponent + (b.redComponent - a.redComponent) * t
        let g = a.greenComponent + (b.greenComponent - a.greenComponent) * t
        let bl = a.blueComponent + (b.blueComponent - a.blueComponent) * t
        let white = CGFloat(pow(1 - u, 2) * 0.3)
        return NSColor(srgbRed: r + (1 - r) * white, green: g + (1 - g) * white, blue: bl + (1 - bl) * white, alpha: 1)
    }

    // MARK: Animation

    private func updateTimer() {
        timer?.invalidate()
        timer = nil
        guard window != nil, speed > 0 else { return }
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 1 / Self.fps, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = CACurrentMediaTime()
        time += min(now - lastTick, 0.5) * speed
        lastTick = now
        render()
    }

    /// Works out each cell's glow strength and shows the matching glyph, color and opacity.
    private func render() {
        guard !cells.isEmpty, !images.isEmpty else { return }
        let a = 2 * Double.pi * time / Self.loop
        let lobes = Self.lobes.map { l in
            (x: l.x + 0.16 * sin(l.fx * a + l.phase), y: l.y + 0.12 * sin(l.fy * a + l.phase * 1.3),
             r2: l.r * l.r, w: l.w)
        }
        // Soft union of the lobes, wider than tall like the Halo, faded out before the edges so the
        // grid never shows a hard border.
        func glow(_ u: Double, _ v: Double) -> Double {
            var dark = 1.0
            for l in lobes {
                let du = u - l.x, dv = (v - l.y) * 0.8
                dark *= 1 - l.w * exp(-(du * du + dv * dv) / l.r2)
            }
            return (1 - dark) * Self.smooth((1 - abs(u)) / 0.18) * Self.smooth((1 - abs(v)) / 0.25)
        }
        let blocks = blockCenters.map { glow($0.u, $0.v) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in cells.indices {
            let (u, v) = centers[i]
            let s = seeds[i]
            let b = cellBlock[i]
            var f = (0.55 * glow(u, v) + 0.45 * blocks[b]) * blockGain[b]
            // A slow ripple and per-cell twinkle give the shimmer.
            f += 0.06 * sin(u * 7 + v * 3 - a * 6) + 0.07 * sin(time * (1.5 + 2 * s.a) + s.b * 6.28)
            let key = Self.key(strength: f, seeds: s)
            guard key != shown[i] else { continue }
            shown[i] = key
            let l = cells[i]
            if key < 0 {
                l.isHidden = true
            } else {
                l.contents = images[key / 100]
                l.opacity = Float(key % 100) / Float(Self.alphaSteps - 1)
                l.isHidden = false
            }
        }
        CATransaction.commit()
    }

    /// Packs glyph, color step and opacity step into one comparable number, or -1 for an empty cell.
    private static func key(strength f: Double, seeds s: (a: Double, b: Double, c: Double)) -> Int {
        // Some mid-strength cells stay dark, so the grid has gaps like a real ASCII render.
        guard f > 0.12, f >= 0.6 || s.a >= 0.12 else { return -1 }
        let t = min(f, 1)
        let g: Glyph
        switch t {
        case ..<0.22: g = .dot
        case ..<0.34: g = .bar
        case ..<0.5: g = .plus
        default: g = s.c < 0.05 ? .swirl : s.c < 0.09 ? .gridSquare : .square
        }
        let pos = min(max((1 - t) * 1.1 - 0.05 + (s.b - 0.5) * 0.18, 0), 1)
        let step = min(Int(pos * Double(colorSteps)), colorSteps - 1)
        let alpha = 0.3 + 0.7 * pow(t, 0.7)
        let aStep = max(1, min(Int((alpha * Double(alphaSteps - 1)).rounded()), alphaSteps - 1))
        return imageKey(g, step) * 100 + aStep
    }

    private static func imageKey(_ g: Glyph, _ step: Int) -> Int { g.rawValue * colorSteps + step }

    private static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static func hash(_ i: Int, _ salt: UInt64) -> Double {
        var x = UInt64(truncatingIfNeeded: i) &* 0x9E37_79B9_7F4A_7C15 ^ (salt &* 0xBF58_476D_1CE4_E5B9)
        x ^= x >> 33; x &*= 0xFF51_AFD7_ED55_8CCD
        x ^= x >> 33; x &*= 0xC4CE_B9FE_1A85_EC53
        x ^= x >> 33
        return Double(x >> 11) / Double(UInt64(1) << 53)
    }

    // MARK: Glyph images

    /// One glyph, centered in a 2×pitch square, with a wide soft glow and a tight bright one.
    private static func drawGlyph(_ g: Glyph, color: NSColor, pitch: CGFloat, scale: CGFloat) -> CGImage? {
        let side = 2 * pitch
        let px = Int((side * scale).rounded(.up))
        guard px > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let c = side / 2
        let half = pitch * 0.3
        let box = CGRect(x: c - half, y: c - half, width: 2 * half, height: 2 * half)
        let path = CGMutablePath()
        var filled = false
        switch g {
        case .dot:
            let r = pitch * 0.08
            path.addEllipse(in: CGRect(x: c - r, y: c - r, width: 2 * r, height: 2 * r))
            filled = true
        case .bar:
            path.move(to: CGPoint(x: c, y: c - half * 0.9))
            path.addLine(to: CGPoint(x: c, y: c + half * 0.9))
        case .plus:
            path.move(to: CGPoint(x: c - half * 0.85, y: c)); path.addLine(to: CGPoint(x: c + half * 0.85, y: c))
            path.move(to: CGPoint(x: c, y: c - half * 0.85)); path.addLine(to: CGPoint(x: c, y: c + half * 0.85))
        case .square:
            path.addRoundedRect(in: box, cornerWidth: pitch * 0.06, cornerHeight: pitch * 0.06)
        case .gridSquare:
            path.addRoundedRect(in: box, cornerWidth: pitch * 0.06, cornerHeight: pitch * 0.06)
            path.move(to: CGPoint(x: box.minX, y: c)); path.addLine(to: CGPoint(x: box.maxX, y: c))
            path.move(to: CGPoint(x: c, y: box.minY)); path.addLine(to: CGPoint(x: c, y: box.maxY))
        case .swirl:
            // A small spiral, wound out from the middle.
            let n = 48, turns = 1.3
            for k in 0...n {
                let t = Double(k) / Double(n)
                let th = t * turns * 2 * Double.pi
                let r = Double(half) * 1.1 * (0.1 + 0.9 * t)
                let p = CGPoint(x: Double(c) + r * cos(th), y: Double(c) + r * sin(th))
                if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        }
        let cg = color.cgColor
        let core = color.blended(withFraction: 0.5, of: .white)?.cgColor ?? cg
        ctx.setLineWidth(max(1, pitch * 0.1))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        func draw(_ col: CGColor, glow: CGFloat, glowColor: CGColor) {
            // Shadow blur is in device pixels, unaffected by the scale above.
            ctx.setShadow(offset: .zero, blur: glow * scale, color: glowColor)
            ctx.setStrokeColor(col)
            ctx.setFillColor(col)
            ctx.addPath(path)
            if filled { ctx.fillPath() } else { ctx.strokePath() }
        }
        draw(cg, glow: pitch * 0.6, glowColor: cg)              // wide bloom
        draw(cg, glow: pitch * 0.15, glowColor: core)           // tight, brighter halo on the stroke
        return ctx.makeImage()
    }
}
