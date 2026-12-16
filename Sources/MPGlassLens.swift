//
//  MPGlassLens.swift
//  思维宫殿 · 液态玻璃的材质
//
//  豆包（办公模式）· 2026-12-16：新增（液态皮肤视觉升级）
//
//  参照 LiquidGlass-Vue（github.com/TuDouPn/LiquidGlass-Vue，MIT）及其移植的上游 Liquid Glass UI
//  （github.com/bilalgursen/liquid-glass）的材质模型：
//    · 玻璃把背后的画面折弯，越靠边越强 —— 边缘把画面往中心拉
//    · 正面把折弯后的画面磨砂、颜色放大 1.5 倍、盖一层 tint；浅色玻璃的边缘不画线
//    · 边缘光朝指针倾斜；极边缘有一根深色细线；色散（红 / 蓝的位移略有不同）
//    · 弹簧交互：按下去压扁、松手像凝胶一样弹回；静止时不跑渲染循环
//  落到 AppKit（只用 CoreGraphics，不依赖 WebGL）：
//    · MPAurora        窗口里的一层彩色极光底 —— 给玻璃提供「可折射的颜色」。示例里那张卡就放在
//                      linear-gradient(120deg, #95c9ff 30%, #f2ace2 50%, #ffe29d 70%) 上
//    · MPLens          逐像素重采样：边缘环带里每个点去底板更靠中心的位置取色，红 / 蓝各偏一点
//    · MPGlassLens     画玻璃边（透镜环 + 高光 + 内层回声 + 暗线 + 指针光），自绘的面直接调它
//    · MPGlassLensView 盖在玻璃面上的叠层（不拦鼠标），给「图层背景」式的面用
//    · MPGlassPress    玻璃按钮按下压扁、松手回弹（全局一个事件监视器）
//  静止时不重画：只有位置 / 大小变了才重新取样（5Hz 几何校验，窗口不可见时什么都不做）。
//  Windows 端：同一套参数映射到 LiquidGlass-Vue 的 GlassCard（refraction / dispersion / rimIntensity）。
//

import AppKit
import QuartzCore

// MARK: - 极光底

/// 窗口里的一层彩色底（设计稿 1320×820，1 像素 = 1pt；窗口多大都按比例铺）。
/// 既是画在窗口里的图，也是透镜取样的数据源 —— 两边永远是同一份颜色。
final class MPAurora {
    static let design = NSSize(width: 1320, height: 820)
    /// 每新建一份底板 +1（透镜的缓存键里带着它）
    private(set) static var version = 0

    let w: Int
    let h: Int
    /// RGBA8，行 0 = 最底下一行（y 向上）
    let px: UnsafeMutablePointer<UInt8>
    let cg: CGImage
    let dark: Bool

    struct Blob { let x: CGFloat, y: CGFloat, r: CGFloat, hex: UInt32, a: CGFloat }
    struct Ribbon { let x0: CGFloat, y0: CGFloat, x1: CGFloat, y1: CGFloat, width: CGFloat, hex: UInt32, a: CGFloat }
    struct Palette {
        /// 120° 线性渐变的色标（位置 0…1，从左上到右下）
        let base: [(CGFloat, UInt32)]
        let blobs: [Blob]
        /// 柔边斜带：给折射一点「边」可弯
        let ribbons: [Ribbon]
        /// 最后盖一层奶白 / 墨黑
        let milk: (UInt32, CGFloat)
    }

    /// 浅色：LiquidGlass-Vue 示例里那张渐变（#95c9ff → #f2ace2 → #ffe29d）+ 几团同色系的柔光
    /// 深色：同一套玻璃换成深蓝 / 紫 / 青
    static func palette(dark: Bool) -> Palette {
        if dark {
            return Palette(
                base: [(0, 0x0a0f1f), (0.5, 0x17123a), (1, 0x0b2536)],
                blobs: [
                    Blob(x: 0.16, y: 0.82, r: 0.46, hex: 0x6d5cff, a: 0.55),
                    Blob(x: 0.74, y: 0.88, r: 0.38, hex: 0x22d3ee, a: 0.40),
                    Blob(x: 0.86, y: 0.30, r: 0.42, hex: 0xe879f9, a: 0.34),
                    Blob(x: 0.34, y: 0.16, r: 0.44, hex: 0x3b82f6, a: 0.44),
                    Blob(x: 0.52, y: 0.52, r: 0.30, hex: 0x818cf8, a: 0.20),
                ],
                ribbons: [
                    Ribbon(x0: 0.02, y0: 0.30, x1: 0.98, y1: 0.74, width: 0.085, hex: 0xffffff, a: 0.11),
                    Ribbon(x0: 0.02, y0: 0.66, x1: 0.98, y1: 0.20, width: 0.060, hex: 0xa5f3fc, a: 0.13),
                    Ribbon(x0: 0.02, y0: 0.48, x1: 0.98, y1: 0.52, width: 0.030, hex: 0x818cf8, a: 0.16),
                ],
                milk: (0x000000, 0.16))
        }
        return Palette(
            base: [(0, 0x95c9ff), (0.5, 0xf2ace2), (1, 0xffe29d)],
            blobs: [
                Blob(x: 0.16, y: 0.80, r: 0.44, hex: 0x7fe3ff, a: 0.70),
                Blob(x: 0.60, y: 0.88, r: 0.38, hex: 0xa9a0ff, a: 0.62),
                Blob(x: 0.88, y: 0.44, r: 0.42, hex: 0xffc58a, a: 0.70),
                Blob(x: 0.36, y: 0.20, r: 0.40, hex: 0xf9a8d4, a: 0.58),
                Blob(x: 0.82, y: 0.08, r: 0.32, hex: 0xa7f3d0, a: 0.50),
            ],
            ribbons: [
                Ribbon(x0: 0.02, y0: 0.30, x1: 0.98, y1: 0.74, width: 0.085, hex: 0xffffff, a: 0.46),
                Ribbon(x0: 0.02, y0: 0.66, x1: 0.98, y1: 0.20, width: 0.060, hex: 0xffffff, a: 0.36),
                Ribbon(x0: 0.02, y0: 0.48, x1: 0.98, y1: 0.52, width: 0.030, hex: 0x7fe3ff, a: 0.30),
            ],
            milk: (0xffffff, 0.34))
    }

    private static var cache: [Bool: MPAurora] = [:]

    /// 当前皮肤用的那份（每种明暗各缓存一份）
    static func shared(dark: Bool) -> MPAurora {
        if let c = cache[dark] { return c }
        let a = MPAurora(dark: dark)
        cache[dark] = a
        return a
    }

    init(dark: Bool) {
        self.dark = dark
        w = Int(MPAurora.design.width); h = Int(MPAurora.design.height)
        let buf = UnsafeMutableRawPointer.allocate(byteCount: w * h * 4, alignment: 8)
        px = buf.assumingMemoryBound(to: UInt8.self)
        let ctx = CGContext(data: buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: MPAurora.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let pal = MPAurora.palette(dark: dark)
        // 120° 线性渐变：从左上往右下
        let dir = CGVector(dx: sin(120 * CGFloat.pi / 180), dy: cos(120 * CGFloat.pi / 180))
        let cx = CGFloat(w) / 2, cy = CGFloat(h) / 2
        let half = (abs(dir.dx) * CGFloat(w) + abs(dir.dy) * CGFloat(h)) / 2
        let g = CGGradient(colorsSpace: MPAurora.space, colors: pal.base.map { MPAurora.col($0.1) } as CFArray,
                           locations: pal.base.map { $0.0 })!
        ctx.drawLinearGradient(g, start: CGPoint(x: cx - dir.dx * half, y: cy - dir.dy * half),
                               end: CGPoint(x: cx + dir.dx * half, y: cy + dir.dy * half), options: [])
        let m = CGFloat(min(w, h))
        for b in pal.blobs {
            let rg = CGGradient(colorsSpace: MPAurora.space,
                                colors: [MPAurora.col(b.hex, b.a), MPAurora.col(b.hex, b.a * 0.52),
                                         MPAurora.col(b.hex, 0)] as CFArray,
                                locations: [0, 0.5, 1])!
            let ctr = CGPoint(x: b.x * CGFloat(w), y: b.y * CGFloat(h))
            ctx.drawRadialGradient(rg, startCenter: ctr, startRadius: 0, endCenter: ctr, endRadius: b.r * m,
                                   options: [.drawsAfterEndLocation])
        }
        // 丝带：几条由宽到窄叠出来的柔边斜带
        ctx.saveGState()
        ctx.setLineCap(.round)
        for rb in pal.ribbons {
            let steps = 7
            for k in 0..<steps {
                let t = CGFloat(k) / CGFloat(steps - 1)
                let a = rb.a * (0.25 + 0.75 * t) / CGFloat(steps) * 2.2
                ctx.setStrokeColor(MPAurora.col(rb.hex, a))
                ctx.setLineWidth(rb.width * m * (1 - 0.72 * t))
                ctx.move(to: CGPoint(x: rb.x0 * CGFloat(w), y: rb.y0 * CGFloat(h)))
                let mx = (rb.x0 + rb.x1) / 2 * CGFloat(w), my = (rb.y0 + rb.y1) / 2 * CGFloat(h)
                ctx.addQuadCurve(to: CGPoint(x: rb.x1 * CGFloat(w), y: rb.y1 * CGFloat(h)),
                                 control: CGPoint(x: mx, y: my + 0.16 * m))
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
        ctx.setFillColor(MPAurora.col(pal.milk.0, pal.milk.1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        cg = ctx.makeImage()!
        MPAurora.version += 1
    }

    /// 自检用：10px 一条的竖色带（位移只要超过 10px 就落到另一条里，一眼能看出折没折）
    init(testPattern: Bool) {
        dark = false
        w = Int(MPAurora.design.width); h = Int(MPAurora.design.height)
        let buf = UnsafeMutableRawPointer.allocate(byteCount: w * h * 4, alignment: 8)
        px = buf.assumingMemoryBound(to: UInt8.self)
        let ctx = CGContext(data: buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: MPAurora.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let cols: [UInt32] = [0xe11d48, 0x2563eb, 0x16a34a, 0xf59e0b, 0x7c3aed, 0xffffff]
        for x in stride(from: 0, to: w, by: 10) {
            ctx.setFillColor(MPAurora.col(cols[(x / 10) % cols.count]))
            ctx.fill(CGRect(x: CGFloat(x), y: 0, width: 10, height: CGFloat(h)))
        }
        cg = ctx.makeImage()!
        MPAurora.version += 1
    }

    deinit { px.deallocate() }

    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func col(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: a)
    }

    /// 双线性取样（坐标 = 设计稿像素，画布坐标 y 向上；越界夹到边上）。结果写进 out[0..2]，0…255
    @inline(__always) func sample(_ x: CGFloat, _ y: CGFloat, _ out: UnsafeMutablePointer<Float>) {
        var fx = x, fy = CGFloat(h - 1) - y      // 缓冲第 0 行是画布最上面一行：画布坐标 y 向上，取样要翻一下
        if fx < 0 { fx = 0 } else if fx > CGFloat(w - 1) { fx = CGFloat(w - 1) }
        if fy < 0 { fy = 0 } else if fy > CGFloat(h - 1) { fy = CGFloat(h - 1) }
        let x0 = Int(fx), y0 = Int(fy)
        let x1 = x0 + 1 < w ? x0 + 1 : x0, y1 = y0 + 1 < h ? y0 + 1 : y0
        let tx = Float(fx - CGFloat(x0)), ty = Float(fy - CGFloat(y0))
        let p00 = px + (y0 * w + x0) * 4, p10 = px + (y0 * w + x1) * 4
        let p01 = px + (y1 * w + x0) * 4, p11 = px + (y1 * w + x1) * 4
        for c in 0..<3 {
            let a = Float(p00[c]) + (Float(p10[c]) - Float(p00[c])) * tx
            let b = Float(p01[c]) + (Float(p11[c]) - Float(p01[c])) * tx
            out[c] = a + (b - a) * ty
        }
    }

    /// 某一点的颜色（自检 / 调试用）
    func color(at x: CGFloat, y: CGFloat) -> NSColor {
        let o = UnsafeMutablePointer<Float>.allocate(capacity: 3)
        defer { o.deallocate() }
        sample(x, y, o)
        return NSColor(srgbRed: CGFloat(o[0]) / 255, green: CGFloat(o[1]) / 255, blue: CGFloat(o[2]) / 255, alpha: 1)
    }
}

// MARK: - 透镜

enum MPLens {
    struct Spec {
        /// 边缘环宽（pt）
        var band: CGFloat = 9
        /// 边缘把背后的画面往中心拉多少（pt）
        var strength: CGFloat = 26
        /// 色散：红 / 蓝的位移差比例
        var dispersion: CGFloat = 0.10
        /// 颜色放大倍数
        var saturation: CGFloat = 1.5
        /// 往 tintColor 靠多少
        var tint: CGFloat = 0.10
        var tintColor: (Float, Float, Float) = (255, 255, 255)
        /// 环带整体不透明度（往外最实、往内淡出）
        var alpha: CGFloat = 0.94
    }

    /// 把一块玻璃的边缘环画出来。
    /// rect = 这块玻璃在极光底板上的位置（设计稿像素，y 向上）；size = 玻璃自身的大小（pt）。
    /// 输出图：第 0 行是屏幕最上面一行；环带以外是透明的。
    static func render(aurora: MPAurora, rect: CGRect, size: CGSize, radius: CGFloat,
                       spec: Spec, scale: CGFloat) -> CGImage? {
        let W = max(1, Int((size.width * scale).rounded(.up)))
        let H = max(1, Int((size.height * scale).rounded(.up)))
        guard W * H < 24_000_000 else { return nil }
        let buf = UnsafeMutableRawPointer.allocate(byteCount: W * H * 4, alignment: 8)
        buf.initializeMemory(as: UInt8.self, repeating: 0, count: W * H * 4)   // 位图上下文不清缓冲：环带以外必须是透明
        let out = buf.assumingMemoryBound(to: UInt8.self)
        let hw = size.width / 2, hh = size.height / 2
        let r = min(radius, hw, hh)
        let bx0 = rect.minX, by1 = rect.maxY
        let sx = rect.width / max(size.width, 0.01), sy = rect.height / max(size.height, 0.01)
        let inv = 1 / scale
        let rp = UnsafeMutablePointer<Float>.allocate(capacity: 3)
        defer { rp.deallocate() }
        for j in 0..<H {
            let yTop = (CGFloat(j) + 0.5) * inv
            let qy = abs(yTop - hh) - (hh - r)
            let row = out + j * W * 4
            for i in 0..<W {
                let x = (CGFloat(i) + 0.5) * inv
                let qx = abs(x - hw) - (hw - r)
                let ox = max(qx, 0), oy = max(qy, 0)
                let l2 = ox * ox + oy * oy
                let s = r - l2.squareRoot() - min(max(qx, qy), 0)      // 往里多少（pt），<0 在外面
                if s >= spec.band { continue }                           // 面内不画
                // 朝里的法线
                var nx: CGFloat = 0, ny: CGFloat = 0
                if l2 > 1e-9 {
                    let l = l2.squareRoot()
                    nx = (x < hw ? ox : -ox) / l
                    ny = (yTop < hh ? oy : -oy) / l
                } else if qx > qy { nx = x < hw ? 1 : -1 } else { ny = yTop < hh ? 1 : -1 }
                let t = s <= 0 ? 1 : 1 - s / spec.band
                let a = spec.strength * t * t
                let dx = nx * a, dy = ny * a
                aurora.sample(bx0 + (x + dx) * sx, by1 - (yTop + dy) * sy, rp)
                let rr = rp[0], gg = rp[1]
                let aR = a * (1 - spec.dispersion), aB = a * (1 + spec.dispersion)
                aurora.sample(bx0 + (x + nx * aR) * sx, by1 - (yTop + ny * aR) * sy, rp)
                aurora.sample(bx0 + (x + nx * aB) * sx, by1 - (yTop + ny * aB) * sy, rp)
                let cb = rp[2]
                let lum = 0.2126 * rr + 0.7152 * gg + 0.0722 * cb
                let sat = Float(spec.saturation)
                var r0 = lum + (rr - lum) * sat, g0 = lum + (gg - lum) * sat, b0 = lum + (cb - lum) * sat
                let tint = Float(spec.tint)
                r0 += (spec.tintColor.0 - r0) * tint
                g0 += (spec.tintColor.1 - g0) * tint
                b0 += (spec.tintColor.2 - b0) * tint
                let al = Float(spec.alpha) * (0.34 + 0.66 * Float(t))
                let o = row + i * 4
                o[0] = UInt8(max(0, min(255, r0)) * al)
                o[1] = UInt8(max(0, min(255, g0)) * al)
                o[2] = UInt8(max(0, min(255, b0)) * al)
                o[3] = UInt8(255 * al)
            }
        }
        let dp = CGDataProvider(dataInfo: nil, data: buf, size: W * H * 4) { _, data, _ in
            UnsafeMutableRawPointer(mutating: data).deallocate()
        }
        return CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4,
                       space: MPAurora.space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: dp!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// MARK: - 画玻璃边

enum MPGlassLens {
    enum Kind { case card, row, column, panel, pill, well }

    static func spec(_ k: Kind, size: NSSize, dark: Bool) -> MPLens.Spec {
        var s = MPLens.Spec()
        switch k {
        case .card:
            // 大块的面（抽屉 / 整页容器）环宽一点
            if min(size.width, size.height) > 180 { s.band = 9; s.strength = 22 } else { s.band = 7; s.strength = 24 }
        case .row: s.band = 6; s.strength = 20
        case .column: s.band = 9; s.strength = 22
        case .panel: s.band = 9; s.strength = 22
        case .pill: s.band = 5; s.strength = 14
        case .well: s.band = 5; s.strength = 14
        }
        if dark { s.tint = 0.03; s.alpha = 0.92 } else { s.tint = 0.12; s.alpha = 0.94 }
        return s
    }

    /// 宿主里某个矩形在极光底板上的位置（设计稿像素，y 向上）；不在宫殿里（找不到底板）返回 nil
    static func auroraRect(of view: NSView, _ rect: NSRect) -> CGRect? {
        var v: NSView? = view
        while let cur = v {
            if let bd = cur as? MPGlassBackdrop {
                let r = view.convert(rect, to: bd.content)
                let kx = MPAurora.design.width / max(1, bd.bounds.width)
                let ky = MPAurora.design.height / max(1, bd.bounds.height)
                return CGRect(x: r.minX * kx, y: r.minY * ky, width: r.width * kx, height: r.height * ky)
            }
            v = cur.superview
        }
        return nil
    }

    /// 现取一张透镜图（不缓存；给每帧都在动的页签胶囊用）
    static func image(for view: NSView, rect: NSRect, radius: CGFloat, spec: MPLens.Spec) -> CGImage? {
        guard let ar = auroraRect(of: view, rect) else { return nil }
        let scale: CGFloat = rect.width * rect.height <= 20_000 ? 2 : 1
        return MPLens.render(aurora: MPAurora.shared(dark: MPSkin.active.isDark), rect: ar, size: rect.size,
                             radius: radius, spec: spec, scale: scale)
    }

    /// 一圈渐变描边：裁成「外框 − 内框」的环再铺渐变
    static func strokeRing(_ rect: NSRect, _ rad: CGFloat, _ width: CGFloat, colors: [NSColor],
                           from: NSPoint, to: NSPoint) {
        guard rect.width > width * 2, rect.height > width * 2 else { return }
        let o = NSBezierPath(roundedRect: rect, xRadius: rad, yRadius: rad)
        let i = NSBezierPath(roundedRect: rect.insetBy(dx: width, dy: width),
                             xRadius: max(0, rad - width), yRadius: max(0, rad - width))
        let ring = NSBezierPath()
        ring.append(o)
        ring.append(i)
        ring.windingRule = .evenOdd
        NSGraphicsContext.saveGraphicsState()
        ring.addClip()
        NSGradient(colors: colors)?.draw(from: from, to: to, options: [])
        NSGraphicsContext.restoreGraphicsState()
    }

    /// 在 rect（宿主坐标系）里画玻璃边：透镜环 + 高光 + 暗线 + 内层回声（+ 指针光）
    static func draw(in rect: NSRect, radius: CGFloat, of view: NSView, kind: Kind,
                     image: CGImage?, dark: Bool, spot: MPSpotState? = nil) {
        guard rect.width > 4, rect.height > 4 else { return }
        let rad = max(0, min(radius, rect.width / 2, rect.height / 2))
        let s = spec(kind, size: rect.size, dark: dark)
        let outer = NSBezierPath(roundedRect: rect, xRadius: rad, yRadius: rad)
        let innerRect = rect.insetBy(dx: s.band, dy: s.band)
        let hasBand = innerRect.width > 2 && innerRect.height > 2
        if let img = image, hasBand {
            NSGraphicsContext.saveGraphicsState()
            let ring = NSBezierPath()
            ring.append(outer)
            ring.append(NSBezierPath(roundedRect: innerRect, xRadius: max(0, rad - s.band), yRadius: max(0, rad - s.band)))
            ring.windingRule = .evenOdd
            ring.addClip()
            NSImage(cgImage: img, size: rect.size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                                                         respectFlipped: true,
                                                         hints: [.interpolation: NSImageInterpolation.high])
            NSGraphicsContext.restoreGraphicsState()
        }
        // 光从左上来：上沿 / 左沿最亮，往右下淡出；右下沿一根极细的暗线；环的内沿再亮一道（内层回声）
        let flipped = view.isFlipped
        let tl = NSPoint(x: rect.minX, y: flipped ? rect.minY : rect.maxY)
        let br = NSPoint(x: rect.maxX, y: flipped ? rect.maxY : rect.minY)
        let w1 = NSColor(white: 1, alpha: 1)
        strokeRing(rect, rad, 1.3,
                   colors: dark ? [w1.withAlphaComponent(0.70), w1.withAlphaComponent(0.20), w1.withAlphaComponent(0.05)]
                                : [w1.withAlphaComponent(0.98), w1.withAlphaComponent(0.34), w1.withAlphaComponent(0.10)],
                   from: tl, to: br)
        strokeRing(rect, rad, 1.0,
                   colors: [NSColor(white: 0, alpha: 0), NSColor(white: 0, alpha: dark ? 0.30 : 0.10)],
                   from: tl, to: br)
        if hasBand {
            strokeRing(innerRect, max(0, rad - s.band), 1.0,
                       colors: [w1.withAlphaComponent(dark ? 0.24 : 0.50), w1.withAlphaComponent(0)],
                       from: tl, to: br)
        }
        if let spot { MPSpot.draw(in: rect, radius: rad, at: spot.point, strength: spot.value) }
    }
}

// MARK: - 取样缓存 + 几何校验

/// 每个玻璃面一份：透镜图只取样一次，位置 / 大小 / 底板变了才重取。
final class MPGlassLensCache {
    weak var host: NSView?
    private var image: CGImage?
    private var key = ""
    /// 取样过几次（自检用）
    private(set) var renders = 0
    /// 当前这张透镜图（自检用）
    var current: CGImage? { image }

    init(host: NSView? = nil) {
        self.host = host
        MPGlassLensClock.shared.add(self)
    }

    func invalidate() {
        image = nil
        key = ""
    }

    static func key(for view: NSView, rect: NSRect, radius: CGFloat, kind: MPGlassLens.Kind) -> String {
        guard let ar = MPGlassLens.auroraRect(of: view, rect) else { return "none" }
        return "\(kind)|\(Int(ar.minX * 4))|\(Int(ar.minY * 4))|\(Int(ar.width * 4))|\(Int(ar.height * 4))"
            + "|\(Int(radius * 4))|\(MPAurora.version)"
    }

    func image(for view: NSView, rect: NSRect, radius: CGFloat, kind: MPGlassLens.Kind) -> CGImage? {
        let k = MPGlassLensCache.key(for: view, rect: rect, radius: radius, kind: kind)
        guard k != key else { return image }
        key = k
        renders += 1
        guard k != "none" else { image = nil; return nil }
        let s = MPGlassLens.spec(kind, size: rect.size, dark: MPSkin.active.isDark)
        image = MPGlassLens.image(for: view, rect: rect, radius: radius, spec: s)
        return image
    }

    /// 几何校验（5Hz）：宿主的位置 / 大小变了就作废并让宿主重画。返回有没有变。
    @discardableResult func validate() -> Bool {
        guard let h = host, h.window?.isVisible == true else { return false }
        let rad = MPGlassLensView.radius(of: h, fixed: (h as? MPGlassLensView)?.fixedRadius)
        let k = MPGlassLensCache.key(for: h, rect: h.bounds, radius: rad, kind: .card)
        guard k != key else { return false }
        image = nil
        key = ""
        h.needsDisplay = true
        return true
    }
}

/// 几何校验的共享时钟：只在有玻璃面注册时开着，全没了就关
final class MPGlassLensClock {
    static let shared = MPGlassLensClock()
    private let table = NSHashTable<MPGlassLensCache>.weakObjects()
    private var timer: Timer?

    func add(_ c: MPGlassLensCache) {
        table.add(c)
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func remove(_ c: MPGlassLensCache) {
        table.remove(c)
        if table.allObjects.isEmpty { timer?.invalidate(); timer = nil }
    }

    private func tick() {
        let all = table.allObjects
        guard !all.isEmpty else { timer?.invalidate(); timer = nil; return }
        for c in all { c.validate() }
    }
}

// MARK: - 叠层

/// 盖在玻璃面上的叠层：不拦鼠标，自己跟着宿主的大小走。
/// 给「图层背景」式的面用（MPGlass.card / 胶囊按钮 / 输入槽 / 清单行）；自绘的面在 draw 里直接调 MPGlassLens.draw。
final class MPGlassLensView: NSView {
    let kind: MPGlassLens.Kind
    /// 固定圆角；nil = 跟宿主图层的圆角
    var fixedRadius: CGFloat?
    /// 宿主自己有没有聚光（有就不重复跟指针）
    var tracksPointer: Bool {
        didSet { updateTrackingAreas() }
    }

    var cache: MPGlassLensCache!
    private let spot = MPSpotState()
    private var tracking: NSTrackingArea?

    /// 自检用
    var debugCache: MPGlassLensCache { cache }
    var debugSpot: MPSpotState { spot }

    init(kind: MPGlassLens.Kind, radius: CGFloat? = nil, pointer: Bool = true) {
        self.kind = kind
        self.fixedRadius = radius
        self.tracksPointer = pointer
        super.init(frame: .zero)
        wantsLayer = true
        spot.onChange = { [weak self] in self?.needsDisplay = true }
        cache = MPGlassLensCache(host: self)
    }

    required init?(coder: NSCoder) { fatalError("MPGlassLensView 不支持 xib") }

    deinit { MPGlassLensClock.shared.remove(cache) }

    override var isFlipped: Bool { superview?.isFlipped ?? false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 玻璃面的圆角：固定值 → 宿主图层的圆角 → 短边的一半
    static func radius(of view: NSView, fixed: CGFloat?) -> CGFloat {
        if let f = fixed { return f }
        if let r = view.layer?.cornerRadius, r > 0 { return r }
        return min(view.bounds.width, view.bounds.height) / 2
    }

    private var resolvedRadius: CGFloat {
        MPGlassLensView.radius(of: superview ?? self, fixed: fixedRadius)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        cache.invalidate()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cache.invalidate()
        needsDisplay = true
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        cache.invalidate()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t); tracking = nil }
        guard tracksPointer, window != nil else { return }
        tracking = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(tracking!)
    }

    override func mouseEntered(with event: NSEvent) { spot.enter(convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { spot.move(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { spot.exit() }

    override func draw(_ dirtyRect: NSRect) {
        guard !MPDawn.on else { return }
        let rad = resolvedRadius
        let img = cache.image(for: self, rect: bounds, radius: rad, kind: kind)
        MPGlassLens.draw(in: bounds, radius: rad, of: self, kind: kind, image: img,
                         dark: MPSkin.active.isDark, spot: tracksPointer ? spot : nil)
    }
}

// MARK: - 按下凝胶回弹

private var kGlassBaseKey: UInt8 = 0

/// 玻璃按钮的手感：按下去压到 0.955（快、几乎不回弹），松手像凝胶一样弹回并带一点过冲；
/// 悬停时底色提亮一档。用一个本地事件监视器统一处理，不用改每一处按钮的创建代码。
/// DawnUI 套件有自己的 MPDawnPress，两边各管各的。
final class MPGlassPress {
    static let shared = MPGlassPress()
    private var down: NSButton?
    private var hover: NSButton?
    private var monitors: [Any] = []
    private(set) var installed = false

    func install() {
        guard !installed else { return }
        installed = true
        func tap(_ mask: NSEvent.EventTypeMask, _ fn: @escaping (NSEvent) -> Void) {
            monitors.append(NSEvent.addLocalMonitorForEvents(matching: mask) { e in fn(e); return e })
        }
        tap(.leftMouseDown) { [weak self] in self?.onDown($0) }
        tap(.leftMouseUp) { [weak self] in self?.onUp($0) }
        tap(.mouseMoved) { [weak self] in self?.onMove($0) }
    }

    private func onDown(_ e: NSEvent) {
        guard let b = pick(e) else { return }
        down = b
        squash(b, down: true)
    }

    private func onUp(_ e: NSEvent) {
        guard let b = down else { return }
        down = nil
        squash(b, down: false)
    }

    private func onMove(_ e: NSEvent) {
        let b = pick(e)
        if b === hover { return }
        if let h = hover { paint(h, hover: false) }
        hover = b
        if let b { paint(b, hover: true) }
    }

    /// 这个点下面压着的是不是我们画的那种扁平按钮
    private func pick(_ e: NSEvent) -> NSButton? {
        guard !MPDawn.on, let w = e.window, let cv = w.contentView else { return nil }
        var v: NSView? = cv.hitTest(e.locationInWindow)
        while let cur = v {
            if let b = cur as? NSButton { return eligible(b) ? b : nil }
            v = cur.superview
        }
        return nil
    }

    /// 自检用：某个按钮会不会有按下回弹
    func eligible(_ b: NSButton) -> Bool {
        guard !MPDawn.on else { return false }
        guard b.isEnabled, !b.isHidden, !b.isBordered, b.wantsLayer, let l = b.layer else { return false }
        guard !(b is MPDawnSelfManaged) else { return false }
        guard let cell = b.cell as? NSButtonCell else { return false }
        // 会自己切换状态的（勾选框 / 单选 / 开关）不参与
        guard cell.showsStateBy.rawValue == 0 else { return false }
        guard let bg = l.backgroundColor, let c = NSColor(cgColor: bg) else { return false }
        return c.alphaComponent > 0.05 && b.bounds.width >= 18 && b.bounds.height >= 14
    }

    /// 自检用：模拟按下 / 松开
    func debugPress(_ b: NSButton, down: Bool) { squash(b, down: down) }

    private func squash(_ b: NSButton, down: Bool) {
        guard !MPDawn.on, !MPDawn.reduceMotion, let l = b.layer else { return }
        let to: CGFloat = down ? 0.955 : 1
        let from = (l.presentation()?.value(forKeyPath: "transform.scale") as? NSNumber)?.doubleValue ?? (down ? 1 : 0.955)
        let anim = CASpringAnimation(keyPath: "transform.scale")
        anim.fromValue = from
        anim.toValue = to
        anim.mass = 1
        anim.stiffness = down ? 460 : 340
        anim.damping = down ? 30 : 15            // 松手阻尼小 → 弹回来时带一点过冲
        anim.duration = down ? 0.16 : 0.55
        l.transform = CATransform3DMakeScale(to, to, 1)
        l.add(anim, forKey: "glass.press")
    }

    private func baseColor(_ b: NSButton) -> NSColor? {
        let raw: Any? = objc_getAssociatedObject(b, &kGlassBaseKey)
        if let c = raw as? NSColor { return c }
        guard let cg = b.layer?.backgroundColor, let c = NSColor(cgColor: cg) else { return nil }
        objc_setAssociatedObject(b, &kGlassBaseKey, c, .OBJC_ASSOCIATION_RETAIN)
        return c
    }

    private func paint(_ b: NSButton, hover: Bool) {
        // 自己管悬停的按钮（比如 MPTapButton）不重复上色
        guard !MPDawn.on, !(b is MPDawnOwnHover), let l = b.layer, b.window != nil else { return }
        guard let base = baseColor(b)?.usingColorSpace(.sRGB) else { return }
        var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, a: CGFloat = 0
        base.getRed(&r, green: &g, blue: &bl, alpha: &a)
        let k: CGFloat = hover ? (MPSkin.active.isDark ? 0.10 : 0.38) : 0
        l.backgroundColor = NSColor(srgbRed: r + (1 - r) * k, green: g + (1 - g) * k, blue: bl + (1 - bl) * k,
                                    alpha: a).cgColor
    }
}

// MARK: - 离线自检

/// 液态玻璃材质自检：只在本进程里搭一个离屏场景，不显示窗口、不碰任何状态。
///   KuroCat --glass-test <截图前缀>
enum MPGlassLensSelfTest {
    static func run(prefix: String) -> Bool {
        var ok = true
        func check(_ name: String, _ cond: Bool) {
            print("\(cond ? "✓" : "✗") \(name)")
            if !cond { ok = false }
        }
        func px(_ img: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
            let p = MPGlassLensSelfTest.read(img)
            let i = (y * img.width + x) * 4
            return (Int(p[i]), Int(p[i + 1]), Int(p[i + 2]), Int(p[i + 3]))
        }

        // ── 极光底 ──
        let light = MPAurora(dark: false), darkA = MPAurora(dark: true)
        let tl = light.color(at: 120, y: 740), br = light.color(at: 1200, y: 80)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        tl.getRed(&r, green: &g, blue: &b, alpha: &a)
        check("极光底 · 浅色左上偏蓝", b > r)
        br.getRed(&r, green: &g, blue: &b, alpha: &a)
        check("极光底 · 浅色右下偏暖", r > b)
        let mid = darkA.color(at: 660, y: 410)
        mid.getRed(&r, green: &g, blue: &b, alpha: &a)
        check("极光底 · 深色整体偏暗", (r + g + b) / 3 < 0.35)
        check("极光底 · 每种明暗各缓存一份", MPAurora.shared(dark: false) === MPAurora.shared(dark: false)
              && MPAurora.shared(dark: false) !== MPAurora.shared(dark: true))

        // ── 透镜（用高对比的测试底，位移一眼能看出来）──
        let pat = MPAurora(testPattern: true)
        let rect = CGRect(x: 300, y: 200, width: 200, height: 100)
        let spec = MPLens.Spec()
        let img = MPLens.render(aurora: pat, rect: rect, size: CGSize(width: 200, height: 100),
                                radius: 12, spec: spec, scale: 2)!
        // 左边沿正中：环带里这个点应该显示「更靠中心」那条色带（没折弯时是红 0xe11d48，折弯后是蓝 0x2563eb）
        let edge = px(img, 2, img.height / 2)
        check("透镜 · 边缘把背后的画面往中心拉", edge.2 > edge.0 && edge.0 < 140)
        let centre = px(img, img.width / 2, img.height / 2)
        check("透镜 · 环带以外透明", centre.3 == 0)
        var noDisp = spec
        noDisp.dispersion = 0
        let flat = MPLens.render(aurora: pat, rect: rect, size: CGSize(width: 200, height: 100),
                                 radius: 12, spec: noDisp, scale: 2)!
        let a1 = MPGlassLensSelfTest.read(img), a2 = MPGlassLensSelfTest.read(flat)
        var split = 0
        for i in stride(from: 0, to: a1.count, by: 4) where a1[i] != a2[i] || a1[i + 2] != a2[i + 2] { split += 1 }
        check("透镜 · 色散（红 / 蓝的位移不同）", split > 20)
        // 颜色放大 1.5 倍：同一条色带，透镜里的饱和度比底板高（这步不盖 tint，单独取一张）
        var pure = spec
        pure.tint = 0
        let sat = MPLens.render(aurora: pat, rect: rect, size: CGSize(width: 200, height: 100),
                                radius: 12, spec: pure, scale: 2)!
        let au = pat.color(at: 315, y: 250), le = px(sat, 8, img.height / 2)
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0
        au.getRed(&ar, green: &ag, blue: &ab, alpha: &a)
        let spreadAur = max(ar, ag, ab) - min(ar, ag, ab)
        let spreadLens = CGFloat(max(le.0, le.1, le.2) - min(le.0, le.1, le.2)) / 255 / max(0.01, CGFloat(le.3) / 255)
        check("透镜 · 颜色放大（比底板更鲜艳）", spreadLens > spreadAur * 1.15)

        // ── 叠层 ──
        let scene = MPGlassLensSelfTest.scene(dark: false)
        guard let lens = scene.card.subviews.compactMap({ $0 as? MPGlassLensView }).first else {
            check("叠层 · 盖在面上", false)
            return false
        }
        check("叠层 · 盖在面上", lens.superview === scene.card)
        check("叠层 · 不拦鼠标", lens.hitTest(NSPoint(x: lens.bounds.midX, y: lens.bounds.midY)) == nil)
        check("叠层 · 跟着宿主的大小走", lens.frame == scene.card.bounds)
        lens.cache.invalidate()
        _ = lens.cache.image(for: lens, rect: lens.bounds, radius: 12, kind: lens.kind)
        let n0 = lens.cache.renders
        check("叠层 · 取样出透镜图", lens.cache.current != nil && n0 == 1)
        _ = lens.cache.image(for: lens, rect: lens.bounds, radius: 12, kind: lens.kind)
        check("叠层 · 位置没变不重取", lens.cache.renders == n0)
        scene.card.frame.origin.x += 40
        lens.cache.host = scene.card
        lens.cache.invalidate()
        _ = lens.cache.image(for: lens, rect: lens.bounds, radius: 12, kind: lens.kind)
        let first = lens.cache.current
        scene.card.frame.origin.x += 40
        let moved = lens.cache.image(for: lens, rect: lens.bounds, radius: 12, kind: lens.kind)
        check("叠层 · 位置变了重新取样", lens.cache.renders == n0 + 2 && moved != nil && moved !== first)
        // 没有底板（浮窗）：不画透镜，但也不崩
        let lone = MPGlassLensView(kind: .pill, radius: 14)
        lone.frame = NSRect(x: 0, y: 0, width: 90, height: 28)
        _ = lone.cache.image(for: lone, rect: lone.bounds, radius: 14, kind: .pill)
        check("叠层 · 不在宫殿里时不画透镜", lone.cache.current == nil)

        // ── 高光方向（左上来光）──
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 80, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.black.setFill()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: 120, height: 80))
        MPGlassLens.strokeRing(NSRect(x: 0, y: 0, width: 120, height: 80), 16, 1.3,
                               colors: [NSColor(white: 1, alpha: 1), NSColor(white: 1, alpha: 0.1)],
                               from: NSPoint(x: 0, y: 80), to: NSPoint(x: 120, y: 0))
        NSGraphicsContext.restoreGraphicsState()
        let lum = { (x: Int, y: Int) -> Int in
            let c = rep.colorAt(x: x, y: y)!
            return Int((c.redComponent + c.greenComponent + c.blueComponent) / 3 * 255)
        }
        check("高光 · 左上沿比右下沿亮", lum(20, 0) > lum(100, 79) + 60)

        // ── 按下回弹 ──
        MPGlassPress.shared.install()
        let btn = NSButton(title: "测试", target: nil, action: nil)
        btn.frame = NSRect(x: 0, y: 0, width: 90, height: 28)
        MPGlass.pillButton(btn, height: 28)
        check("按下 · 扁平胶囊按钮参与", MPGlassPress.shared.eligible(btn))
        MPGlassPress.shared.debugPress(btn, down: true)
        let s1 = (btn.layer?.value(forKeyPath: "transform.scale.x") as? NSNumber)?.doubleValue ?? 0
        MPGlassPress.shared.debugPress(btn, down: false)
        let s2 = (btn.layer?.value(forKeyPath: "transform.scale.x") as? NSNumber)?.doubleValue ?? 0
        check("按下 · 压到 0.955、松手回到 1", abs(s1 - 0.955) < 0.001 && abs(s2 - 1) < 0.001)

        // ── 取样耗时（滚动 / 拖动时每个面每帧都要重取一次，太慢会掉帧）──
        // 豆包（办公模式）· 2026-12-16
        let cases: [(String, CGSize, CGFloat, MPGlassLens.Kind)] = [
            ("列表行 950×62", CGSize(width: 950, height: 62), 12, .row),
            ("看板卡 220×96", CGSize(width: 220, height: 96), 12, .card),
            ("看板列 236×680", CGSize(width: 236, height: 680), 18, .column),
            ("胶囊按钮 96×24", CGSize(width: 96, height: 24), 12, .pill),
        ]
        var ms: [String: Double] = [:]
        for (name, size, rad, kind) in cases {
            let sp = MPGlassLens.spec(kind, size: size, dark: false)
            let r0 = CGRect(x: 200, y: 120, width: size.width, height: size.height)
            let sc: CGFloat = size.width * size.height <= 20_000 ? 2 : 1   // 与线上同一档：大的面按 1 倍取样
            let t0 = CFAbsoluteTimeGetCurrent()
            for _ in 0..<20 {
                _ = MPLens.render(aurora: light, rect: r0, size: size, radius: rad, spec: sp, scale: sc)
            }
            ms[name] = (CFAbsoluteTimeGetCurrent() - t0) / 20 * 1000
            print(String(format: "  取样耗时 %@（%.0f 倍）：%.2f ms", name, sc, ms[name]!))
        }
        check("耗时 · 列表行一帧内取完（< 3 ms）", (ms["列表行 950×62"] ?? 99) < 3)
        check("耗时 · 看板卡一帧内取完（< 2 ms）", (ms["看板卡 220×96"] ?? 99) < 2)

        // ── DawnUI 套件不盖叠层 ──
        MPSkin.override = "dawn"
        let dv = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        MPGlass.card(dv)
        check("DawnUI · 不盖叠层", dv.subviews.allSatisfy { !($0 is MPGlassLensView) })
        check("DawnUI · 按钮不参与玻璃按下回弹", !MPGlassPress.shared.eligible(btn))
        MPSkin.override = "glass-light"

        // ── 截图 ──（挪过位置的那张卡先挪回去）
        scene.card.frame.origin.x -= 80
        MPGlassLensSelfTest.shot(scene.root, prefix + "-light.png")
        let dscene = MPGlassLensSelfTest.scene(dark: true)
        MPGlassLensSelfTest.shot(dscene.root, prefix + "-dark.png")
        let dawnScene = MPGlassLensSelfTest.scene(dark: true, skin: "dawn")
        MPGlassLensSelfTest.shot(dawnScene.root, prefix + "-dawn.png")
        MPSkin.override = nil
        print(ok ? "液态玻璃材质自检通过" : "液态玻璃材质自检有失败项")
        return ok
    }

    /// 读回一张图的全部像素（RGBA8，行 0 = 最上面一行）
    static func read(_ img: CGImage) -> [UInt8] {
        let w = img.width, h = img.height
        let buf = UnsafeMutableRawPointer.allocate(byteCount: w * h * 4, alignment: 8)
        defer { buf.deallocate() }
        buf.initializeMemory(as: UInt8.self, repeating: 0, count: w * h * 4)   // 不清零的话会画在残留内存上
        let ctx = CGContext(data: buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: MPAurora.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Array(UnsafeBufferPointer(start: buf.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
    }

    /// 离屏场景：底板 + 顶栏（页签 / 输入槽 / 按钮）+ 五列 + 若干卡片
    static func scene(dark: Bool, skin: String? = nil) -> (root: NSView, card: NSView) {
        if let s = skin { MPSkin.override = s } else { MPSkin.override = dark ? "glass-dark" : "glass-light" }
        let w: CGFloat = 1320, h: CGFloat = 820
        let bd = MPGlassBackdrop(frame: NSRect(x: 0, y: 0, width: w, height: h))
        let top = NSView(frame: NSRect(x: 0, y: h - 52, width: w, height: 52))
        let title = NSTextField(labelWithString: "思维宫殿")
        title.font = MPG.mono(15, .semibold)
        title.textColor = MPG.text
        title.frame = NSRect(x: 86, y: 16, width: 100, height: 20)
        top.addSubview(title)
        let tabs = MPModeTabs(labels: ["知识库", "归位", "检索", "导师", "待办"])
        tabs.frame = NSRect(x: 186, y: 10, width: tabs.frame.width, height: 32)
        tabs.setSelected(1, animated: false)
        top.addSubview(tabs)
        let well = MPGlassWell(frame: NSRect(x: 520, y: 10, width: 206, height: 32))
        let sf = NSSearchField(frame: .zero)
        sf.font = MPG.font(12.5)
        sf.placeholderString = "搜笔记名"
        well.embed(sf)
        top.addSubview(well)
        for (i, t) in ["重新布局", "收件箱"].enumerated() {
            let b = NSButton(title: t, target: nil, action: nil)
            b.frame = NSRect(x: w - 110 - CGFloat(1 - i) * 104, y: 14, width: 96, height: 24)
            MPGlass.pillButton(b, height: 24)
            top.addSubview(b)
        }
        bd.addSubview(top)

        var firstCard: NSView?
        let texts = ["确认 FAE 需求排期", "回复客户邮件并同步进展", "整理本周会议纪要", "核对样机发货清单"]
        for i in 0..<5 {
            let col = NSView(frame: NSRect(x: 40 + CGFloat(i) * 250, y: 40, width: 236, height: 680))
            MPGlass.card(col, radius: 18, fill: MPG.well, shadow: false)
            bd.addSubview(col)
            let head = NSTextField(labelWithString: "\(["待处理", "处理中", "待确认", "已阻塞", "已完成"][i]) · 4")
            head.font = MPG.font(13, .semibold)
            head.textColor = MPG.text2
            head.frame = NSRect(x: 14, y: 650, width: 200, height: 20)
            col.addSubview(head)
            for k in 0..<4 {
                let c = NSView(frame: NSRect(x: 8, y: 540 - CGFloat(k) * 106, width: 220, height: 96))
                MPGlass.card(c, radius: 12)
                let t = NSTextField(labelWithString: texts[(k + i) % texts.count])
                t.font = MPG.font(12.5, .medium)
                t.textColor = MPG.text
                t.frame = NSRect(x: 14, y: 60, width: 192, height: 20)
                c.addSubview(t)
                let chip = NSTextField(labelWithString: "👤 莫露鹏")
                chip.font = MPG.font(10.5, .semibold)
                chip.textColor = MPG.text2
                chip.frame = NSRect(x: 14, y: 12, width: 120, height: 16)
                c.addSubview(chip)
                col.addSubview(c)
                if firstCard == nil { firstCard = c }
            }
        }
        return (bd, firstCard ?? bd)
    }

    static func shot(_ v: NSView, _ path: String) {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
            print("截图 → \(path)")
        }
    }
}
