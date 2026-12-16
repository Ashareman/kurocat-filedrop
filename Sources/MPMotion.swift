//
//  MPMotion.swift
//  思维宫殿 · 五个交互动效
//
//  豆包（办公模式）· 2026-12-16：新增
//
//  取自抖音「短耳兔AI」《5个AI交互动效提示词》里的五种交互方式：
//    ① 液态玻璃胶囊选中 —— 点到另一项时不是呆板切换，而是像一滴水一样被拉长、流过去、再轻轻回弹
//    ② 聚光 —— 鼠标在卡片上移动时有一团柔光跟着走，把卡片的边缘照亮
//    ③ 边缘流光 Border Beam —— 一道光沿着卡片边框一圈一圈转（拖动聚拢的目标卡 / 有未读的收件箱）
//    ④ 点击原位展开放大 —— 点卡片从原位展开成详情，再点同一张卡原路收回
//    ⑤ 玻璃停靠栏 —— 底部居中的浮动玻璃栏，只放图标；悬停时当前图标放大、相邻图标跟随放大、上方显示名称
//  只用 AppKit / CoreAnimation；Windows 端可按同一套参数用 transform + CSS 变量复刻。
//

import AppKit
import QuartzCore

// MARK: - ① 液态玻璃胶囊

/// 液态玻璃胶囊（页签的选中滑块）。
/// 两沿各挂一根弹簧：前沿先冲（快、略带过冲），后沿慢半拍跟上并回弹 —— 中间被拉长时腰往里收，
/// 像一滴水被拉过去；落位后腰回到原宽。
final class MPLiquidCapsuleView: NSView, MPDawnTickable {
    private let left: MPDawnSpring
    private let right: MPDawnSpring
    /// 腰往哪边偏：1 = 往右流（腰靠近拖尾），-1 = 往左流，0 = 正中
    private let lean = MPDawnSpring(0, response: 0.4, damping: 1)
    private let restWidth: CGFloat
    private let inset: CGFloat

    private var minX: CGFloat { min(left.value, right.value) }
    private var maxX: CGFloat { max(left.value, right.value) }
    private var width: CGFloat { maxX - minX }

    /// 胶囊现在的矩形（自检用）
    var capsuleRect: NSRect {
        NSRect(x: minX, y: inset, width: width, height: max(0, bounds.height - inset * 2))
    }
    /// 比静止时拉长了多少（腰的深浅跟着它走）
    var stretch: CGFloat { max(0, width - restWidth) }
    /// 腰的位置（0…1，0.5 = 正中）
    var waist: CGFloat { 0.5 - 0.13 * max(-1, min(1, lean.value)) }
    var settled: Bool { left.atRest && right.atRest && lean.atRest }

    init(x: CGFloat, width: CGFloat, inset: CGFloat) {
        restWidth = width
        self.inset = inset
        left = MPDawnSpring(x, response: 0.5, damping: 0.5)
        right = MPDawnSpring(x + width, response: 0.5, damping: 0.5)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("MPLiquidCapsuleView 不支持 xib") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // 鼠标事件留给页签

    /// 流到另一个位置
    func move(to x: CGFloat, width w: CGFloat, animated: Bool) {
        let l = x, r = x + w
        guard animated, !MPDawn.reduceMotion else {
            left.snap(l); right.snap(r); lean.snap(0)
            needsDisplay = true
            return
        }
        if l >= left.target {
            right.to(r, response: 0.30, damping: 0.84)
            left.to(l, response: 0.56, damping: 0.60, delay: 0.09)
            lean.to(1, response: 0.4, damping: 1)
        } else {
            left.to(l, response: 0.30, damping: 0.84)
            right.to(r, response: 0.56, damping: 0.60, delay: 0.09)
            lean.to(-1, response: 0.4, damping: 1)
        }
        needsDisplay = true
        MPDawnClock.shared.add(self)
    }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        let a = left.dawnTick(dt)
        let b = right.dawnTick(dt)
        if !a, !b, lean.target != 0 { lean.to(0, response: 0.35, damping: 1) }
        let c = lean.dawnTick(dt)
        needsDisplay = true
        return a || b || c
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = capsuleRect
        guard r.width > 1, r.height > 1 else { return }
        let rad = r.height / 2
        let neck = min(rad * 0.62, stretch * 0.24)
        let w = waist
        let path = MPLiquidCapsuleView.path(r, neck: neck, waist: w)

        // 投影：把胶囊从槽里「抬」起来
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.16)
        sh.shadowOffset = NSSize(width: 0, height: -2)
        sh.shadowBlurRadius = 7
        sh.set()
        MPG.pill.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 胶囊体是一滴放大的水：
        // 整颗都把背后的极光往中心折弯、颜色放大 1.5 倍，再盖一层 tint（中间白、边上透出颜色）。
        // 运动中每帧重取样（56×24pt @2x，约 0.1ms）；不在宫殿里（找不到极光底板）时退回原来的白胶囊。
        let dark = MPSkin.active.isDark
        var spec = MPLens.Spec()
        spec.band = r.height / 2
        spec.strength = 16
        spec.tint = dark ? 0.16 : 0.55
        spec.alpha = 0.96
        if let img = MPGlassLens.image(for: self, rect: r, radius: rad, spec: spec) {
            NSImage(cgImage: img, size: r.size).draw(in: r, from: .zero, operation: .sourceOver, fraction: 1,
                                                      respectFlipped: true,
                                                      hints: [.interpolation: NSImageInterpolation.high])
        } else {
            MPG.pill.setFill()
            path.fill()
        }
        // 虹彩边：只留最外 1pt 的一圈（裁成「水滴 − 内缩 1pt 的水滴」的环再铺）
        NSGraphicsContext.saveGraphicsState()
        let inner = MPLiquidCapsuleView.path(r.insetBy(dx: 1, dy: 1), neck: max(0, neck - 0.7), waist: w)
        let ring = NSBezierPath()
        ring.append(path)
        ring.append(inner)
        ring.windingRule = .evenOdd
        ring.addClip()
        NSGradient(colors: MPG.iri.map { $0.withAlphaComponent(0.85) })?.draw(in: r, angle: 35)
        NSGraphicsContext.restoreGraphicsState()
        // 上半部一层高光：水滴的鼓面
        NSGradient(colors: [NSColor(white: 1, alpha: dark ? 0.28 : 0.5), NSColor(white: 1, alpha: 0)])?
            .draw(in: NSRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// 两端是半圆、上下沿中间往里凹 neck 的水滴形（y 轴朝上的坐标系）
    private static func path(_ r: NSRect, neck: CGFloat, waist: CGFloat) -> NSBezierPath {
        let rad = min(r.height / 2, r.width / 2)
        let lx = r.minX + rad, rx = r.maxX - rad
        let cy = r.midY
        let p = NSBezierPath()
        guard rx - lx > 1 else {
            p.appendOval(in: NSRect(x: r.midX - rad, y: r.minY, width: rad * 2, height: r.height))
            return p
        }
        let d = rx - lx
        let wx = lx + d * min(0.8, max(0.2, waist))
        let top = r.maxY, bot = r.minY
        // 控制点离端点太近会打结：各段按自己的长度取
        let ql = min(d * 0.22, (wx - lx) * 0.6)
        let qr = min(d * 0.22, (rx - wx) * 0.6)
        p.move(to: NSPoint(x: lx, y: top))
        // 上沿：两端水平相切，中间往里凹
        p.curve(to: NSPoint(x: wx, y: top - neck),
                controlPoint1: NSPoint(x: lx + ql, y: top),
                controlPoint2: NSPoint(x: wx - ql, y: top - neck))
        p.curve(to: NSPoint(x: rx, y: top),
                controlPoint1: NSPoint(x: wx + qr, y: top - neck),
                controlPoint2: NSPoint(x: rx - qr, y: top))
        p.appendArc(withCenter: NSPoint(x: rx, y: cy), radius: rad, startAngle: 90, endAngle: -90, clockwise: true)
        // 下沿
        p.curve(to: NSPoint(x: wx, y: bot + neck),
                controlPoint1: NSPoint(x: rx - qr, y: bot),
                controlPoint2: NSPoint(x: wx + qr, y: bot + neck))
        p.curve(to: NSPoint(x: lx, y: bot),
                controlPoint1: NSPoint(x: wx - ql, y: bot + neck),
                controlPoint2: NSPoint(x: lx + ql, y: bot))
        p.appendArc(withCenter: NSPoint(x: lx, y: cy), radius: rad, startAngle: 270, endAngle: 90, clockwise: true)
        p.close()
        return p
    }
}

// MARK: - ② 聚光

/// 聚光的状态：鼠标在哪、亮到几成（淡入淡出走弹簧）
final class MPSpotState: MPDawnTickable {
    private(set) var point: NSPoint = .zero
    private let strength = MPDawnSpring(0, response: 0.3, damping: 1)
    private var inside = false
    /// 每次有变化就回调（视图据此重画）
    var onChange: (() -> Void)?

    /// 0…1 的亮度
    var value: CGFloat { max(0, min(1, strength.value)) }
    var isInside: Bool { inside }

    func enter(_ p: NSPoint) {
        inside = true
        point = p
        strength.to(1, response: 0.28, damping: 1)
        kick()
    }

    func move(_ p: NSPoint) {
        point = p
        guard !inside else { kick(); return }
        enter(p)
    }

    func exit() {
        inside = false
        strength.to(0, response: 0.42, damping: 1)
        kick()
    }

    /// 自检 / 调试：直接摆到某处
    func place(_ p: NSPoint, on: Bool) {
        point = p
        inside = on
        strength.snap(on ? 1 : 0)
        onChange?()
    }

    private func kick() {
        onChange?()
        MPDawnClock.shared.add(self)
    }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        let moving = strength.dawnTick(dt)
        onChange?()
        return moving
    }
}

enum MPSpot {
    /// 脸上的柔光：深色皮肤用白光，浅色皮肤用强调色
    static var glow: NSColor {
        MPSkin.active.isDark ? NSColor(white: 1, alpha: 0.13) : MPG.accent.withAlphaComponent(0.11)
    }
    /// 被照亮的那一段边
    static var edge: NSColor {
        MPSkin.active.isDark ? NSColor(white: 1, alpha: 0.92) : MPG.accent.withAlphaComponent(0.9)
    }
    /// 柔光能照多远
    static let reach: CGFloat = 210

    /// 圆角矩形的 CGPath（NSBezierPath.cgPath 要 macOS 14，这里自己拼）
    static func roundedPath(_ r: NSRect, radius: CGFloat) -> CGPath {
        let rad = max(0, min(radius, r.width / 2, r.height / 2))
        let p = CGMutablePath()
        p.addRoundedRect(in: r, cornerWidth: rad, cornerHeight: rad)
        return p
    }

    /// 在 r（圆角 radius）里、以 p 为中心画一团柔光，并把离 p 近的那一段边照亮
    static func draw(in r: NSRect, radius: CGFloat, at p: NSPoint, strength s: CGFloat) {
        guard s > 0.01, r.width > 2, r.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let cs = CGColorSpaceCreateDeviceRGB()
        func col(_ c: NSColor, _ k: CGFloat) -> CGColor { c.withAlphaComponent(c.alphaComponent * k).cgColor }

        // 1) 面上的一团柔光
        ctx.saveGState()
        ctx.addPath(roundedPath(r, radius: radius))
        ctx.clip()
        if let g = CGGradient(colorsSpace: cs,
                              colors: [col(glow, s), col(glow, s * 0.35), col(glow, 0)] as CFArray,
                              locations: [0, 0.45, 1]) {
            ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: reach, options: [])
        }
        ctx.restoreGState()

        // 2) 离鼠标近的那一段边被照亮
        let inset = 0.75
        let ring = roundedPath(r.insetBy(dx: inset, dy: inset), radius: max(0, radius - inset))
        ctx.saveGState()
        ctx.addPath(ring)
        ctx.setLineWidth(1.6)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        if let g = CGGradient(colorsSpace: cs,
                              colors: [col(edge, s), col(edge, s * 0.3), col(edge, 0)] as CFArray,
                              locations: [0, 0.5, 1]) {
            ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: reach, options: [])
        }
        ctx.restoreGState()
    }
}

/// 清单行的聚光叠层：盖在行上，不拦鼠标
final class MPSpotlightView: NSView {
    let spot = MPSpotState()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        spot.onChange = { [weak self] in self?.needsDisplay = true }
    }

    required init?(coder: NSCoder) { fatalError("MPSpotlightView 不支持 xib") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        MPSpot.draw(in: bounds, radius: layer?.cornerRadius ?? 12, at: spot.point, strength: spot.value)
    }
}

// MARK: - ③ 边缘流光 Border Beam

/// 一道光沿着圆角边框一圈一圈转。
/// 结构：宿主图层 → 「光晕带」（宽描边形状做遮罩 + 锥形渐变，低透明度）+「光芯」（细描边形状做遮罩 + 锥形渐变，白芯），
/// 两个渐变都绕中心匀速旋转。转一圈约 2.4 秒。
final class MPBeam {
    private let host = CALayer()
    private let glowHost = CALayer()
    private let coreHost = CALayer()
    private let glowMask = CAShapeLayer()
    private let coreMask = CAShapeLayer()
    private let glow = CAGradientLayer()
    private let core = CAGradientLayer()
    private(set) var running = false
    var color: NSColor { didSet { applyColors() } }
    /// 转一圈要多久
    var duration: CFTimeInterval = 2.4
    /// 光芯的粗细 / 光晕带的宽度
    var lineWidth: CGFloat = 2.4
    var glowWidth: CGFloat = 9

    init(color: NSColor = MPG.accent) {
        self.color = color
        host.isHidden = true
        host.opacity = 0
        for m in [glowMask, coreMask] {
            m.fillColor = nil
            m.strokeColor = NSColor.black.cgColor
        }
        glowMask.lineWidth = glowWidth
        coreMask.lineWidth = lineWidth
        for g in [glow, core] {
            g.type = .conic
            g.startPoint = CGPoint(x: 0.5, y: 0.5)
            g.endPoint = CGPoint(x: 0.5, y: 0)          // 亮芯在 0°（正上方），两侧拖着渐隐的尾巴
        }
        glowHost.mask = glowMask
        glowHost.addSublayer(glow)
        coreHost.mask = coreMask
        coreHost.addSublayer(core)
        host.addSublayer(glowHost)
        host.addSublayer(coreHost)
        applyColors()
    }

    private func applyColors() {
        let c = color.usingColorSpace(.sRGB) ?? color
        let a = c.alphaComponent
        let white = NSColor.white.cgColor
        core.colors = [white,
                       c.withAlphaComponent(a * 0.7).cgColor,
                       c.withAlphaComponent(0).cgColor,
                       c.withAlphaComponent(0).cgColor,
                       c.withAlphaComponent(a * 0.7).cgColor,
                       white]
        core.locations = [0, 0.06, 0.24, 0.76, 0.94, 1]
        glow.colors = [c.withAlphaComponent(a * 0.5).cgColor,
                       c.withAlphaComponent(a * 0.2).cgColor,
                       c.withAlphaComponent(0).cgColor,
                       c.withAlphaComponent(0).cgColor,
                       c.withAlphaComponent(a * 0.2).cgColor,
                       c.withAlphaComponent(a * 0.5).cgColor]
        glow.locations = [0, 0.07, 0.27, 0.73, 0.93, 1]
    }

    /// 挂到某个视图的图层上（盖在内容之上）
    func attach(to layer: CALayer) {
        guard host.superlayer == nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.addSublayer(host)
        CATransaction.commit()
    }

    func detach() { host.removeFromSuperlayer() }

    /// 按视图当前大小重排（视图 bounds 变了就再调一次）
    func layout(in b: NSRect, radius: CGFloat) {
        guard b.width > 2, b.height > 2 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.frame = b
        for l in [glowHost, coreHost, glowMask, coreMask] { l.frame = b }
        let side = ceil(hypot(b.width, b.height)) + 4
        let square = CGRect(x: b.midX - side / 2, y: b.midY - side / 2, width: side, height: side)
        glow.frame = square
        core.frame = square
        glowMask.path = MPSpot.roundedPath(b, radius: radius)
        coreMask.path = MPSpot.roundedPath(b.insetBy(dx: 0.5, dy: 0.5), radius: max(0, radius - 0.5))
        CATransaction.commit()
    }

    func setActive(_ on: Bool) {
        if on { start() } else { stop() }
    }

    func start() {
        guard !running else { return }
        running = true
        host.isHidden = false
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = CGFloat.pi * 2
        spin.duration = duration
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        for g in [glow, core] { g.add(spin, forKey: "spin") }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        host.opacity = 1
        CATransaction.commit()
    }

    func stop() {
        guard running else { return }
        running = false
        for g in [glow, core] { g.removeAnimation(forKey: "spin") }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.22)
        host.opacity = 0
        CATransaction.commit()
    }

    /// 自检用：流光层确实挂在宿主的图层里
    var attached: Bool { host.superlayer != nil }
}

// MARK: - ④ 原位放大 / 原路收回

/// 把一个视图从 from 矩形（父视图坐标）变到 to 矩形，或反过来。走弹簧：展开略带一点过冲，收回不拖泥带水。
final class MPZoom: MPDawnTickable {
    private weak var view: NSView?
    private let p = MPDawnSpring(1, response: 0.46, damping: 0.84)
    private var from: NSRect = .zero
    private var to: NSRect = .zero
    private var opening = true
    private(set) var running = false
    /// 落位 / 收回完成
    var onDone: (() -> Void)?
    /// 每一帧的进度（0…1，展开时可能略超过 1）
    var onProgress: ((CGFloat) -> Void)?

    init(view: NSView) { self.view = view }

    var progress: CGFloat { p.value }

    func open(from r: NSRect, to dest: NSRect) { start(r, dest, opening: true) }
    func close(to r: NSRect, from dest: NSRect) { start(r, dest, opening: false) }

    private func start(_ r: NSRect, _ dest: NSRect, opening: Bool) {
        guard r.width > 1, r.height > 1, dest.width > 1, dest.height > 1 else {
            onDone?()
            return
        }
        from = r
        to = dest
        self.opening = opening
        running = true
        if opening {
            p.snap(0)
            p.to(1, response: 0.46, damping: 0.84)
        } else {
            p.snap(1)
            p.to(0, response: 0.34, damping: 0.95)
        }
        apply()
        MPDawnClock.shared.add(self)
    }

    /// 立刻落到位（不做动画）
    func cancel() {
        guard running else { return }
        p.snap(opening ? 1 : 0)
        apply()
        running = false
        onDone?()
    }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        let moving = p.dawnTick(dt)
        apply()
        if !moving {
            running = false
            onDone?()
        }
        return moving
    }

    private func apply() {
        guard let v = view else { return }
        let t = max(0, min(1.08, p.value))
        let r = NSRect(x: from.minX + (to.minX - from.minX) * t,
                       y: from.minY + (to.minY - from.minY) * t,
                       width: max(8, from.width + (to.width - from.width) * t),
                       height: max(8, from.height + (to.height - from.height) * t))
        v.frame = r
        onProgress?(max(0, min(1, t)))
    }
}

// MARK: - ⑤ 玻璃停靠栏

struct MPDockItem {
    let symbol: String      // SF Symbol 名
    let emoji: String       // 读不到符号时的替代
    let title: String
    let action: () -> Void

    init(symbol: String, emoji: String, title: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.emoji = emoji
        self.title = title
        self.action = action
    }
}

/// 浮动玻璃停靠栏的内容：只放图标；鼠标扫过时指到的图标放大、左右相邻的跟着放大，上方显示名称
final class MPGlassDockView: NSView, MPDawnTickable {
    let items: [MPDockItem]
    var onPick: ((Int) -> Void)?

    let iconSize: CGFloat = 44
    let gap: CGFloat = 10
    let padX: CGFloat = 14
    let plateH: CGFloat = 60
    /// 两侧给放大留的余量
    let grow: CGFloat = 28
    /// 底边留给投影和放大溢出的距离
    private let bottom: CGFloat = 16
    private let labelH: CGFloat = 24
    private let labelGap: CGFloat = 10
    /// 最大放大到几倍、影响范围（高斯的 σ）
    private let amp: CGFloat = 0.62
    private let sigma: CGFloat = 46

    private var springs: [MPDawnSpring] = []
    private let labelAlpha = MPDawnSpring(0, response: 0.22, damping: 1)
    private var mouseX: CGFloat?
    private var tracking: NSTrackingArea?
    private var iconCache: [String: NSImage] = [:]

    init(items: [MPDockItem]) {
        self.items = items
        super.init(frame: .zero)
        wantsLayer = true
        springs = items.map { _ in MPDawnSpring(1, response: 0.3, damping: 0.62) }
        frame.size = intrinsicSize
    }

    required init?(coder: NSCoder) { fatalError("MPGlassDockView 不支持 xib") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 底板（玻璃板）在视图里的矩形；视图坐标 y 轴朝上
    var plateRect: NSRect {
        NSRect(x: grow, y: bottom, width: max(0, bounds.width - grow * 2), height: plateH)
    }

    var intrinsicSize: NSSize {
        let n = CGFloat(items.count)
        return NSSize(width: n * iconSize + max(0, n - 1) * gap + padX * 2 + grow * 2,
                      height: bottom + plateH + labelGap + labelH + 6)
    }

    /// 第 i 个图标静止时的中心 x
    func restCenter(_ i: Int) -> CGFloat {
        plateRect.minX + padX + iconSize / 2 + CGFloat(i) * (iconSize + gap)
    }

    private func targetScale(_ i: Int, mx: CGFloat) -> CGFloat {
        let d = mx - restCenter(i)
        return 1 + amp * exp(-(d * d) / (2 * sigma * sigma))
    }

    /// 每个图标的中心：别的图标长大多少，就把自己往外推开一半（连续，不会跳）
    private func centers() -> [CGFloat] {
        let n = items.count
        var out: [CGFloat] = []
        for i in 0..<n {
            var push: CGFloat = 0
            let ci = restCenter(i)
            for j in 0..<n where j != i {
                let g = (iconSize * max(1, springs[j].value) - iconSize) / 2
                push += ci > restCenter(j) ? g : -g
            }
            out.append(ci + push)
        }
        return out
    }

    private func iconRects() -> [NSRect] {
        let c = centers()
        return (0..<items.count).map { i in
            let w = iconSize * max(1, springs[i].value)
            return NSRect(x: c[i] - w / 2, y: plateRect.midY - w / 2, width: w, height: w)
        }
    }

    /// 鼠标指着第几个（按静止位置认，图标被推着走时不会来回跳）
    var hoveredIndex: Int? {
        guard let mx = mouseX else { return nil }
        var best: Int?
        var bd = CGFloat.greatestFiniteMagnitude
        for i in items.indices {
            let d = abs(mx - restCenter(i))
            if d < bd { bd = d; best = i }
        }
        return bd <= (iconSize + gap) * 0.8 ? best : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let plate = plateRect
        guard plate.width > 10 else { return }
        let t = MPSkin.active
        let rad = MPDawn.on ? 14 : plate.height / 2
        let path = NSBezierPath(roundedRect: plate, xRadius: rad, yRadius: rad)

        if !MPDawn.on {
            // 玻璃皮肤：板子下面垫一层柔和的投影
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(0.22)
            sh.shadowOffset = NSSize(width: 0, height: -6)
            sh.shadowBlurRadius = 16
            sh.set()
            t.panelSolid.setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        t.panelSolid.setFill()
        path.fill()
        t.panelStroke.setStroke()
        path.lineWidth = 1
        path.stroke()

        let rs = iconRects()
        let hot = hoveredIndex
        for (i, r) in rs.enumerated() {
            drawIcon(items[i], index: i, in: r, hot: i == hot)
        }

        // 名称：浮在指着的图标上方
        let a = max(0, min(1, labelAlpha.value))
        if a > 0.02, let h = hot, h < items.count {
            let f = MPG.font(12, .medium)
            let s = items[h].title
            let sz = EHDraw.size(s, f)
            let w = sz.width + 20
            let x = min(max(plate.minX, rs[h].midX - w / 2), max(plate.minX, plate.maxX - w))
            let lr = NSRect(x: x, y: plate.maxY + labelGap, width: w, height: labelH)
            let lp = NSBezierPath(roundedRect: lr, xRadius: MPDawn.on ? 7 : lr.height / 2,
                                  yRadius: MPDawn.on ? 7 : lr.height / 2)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.setAlpha(a)
            t.panelSolid.setFill()
            lp.fill()
            t.panelStroke.setStroke()
            lp.lineWidth = 1
            lp.stroke()
            EHDraw.line(s, f, MPG.text, x: lr.minX + 10, y: lr.minY + (lr.height - sz.height) / 2 + 0.5)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func drawIcon(_ it: MPDockItem, index: Int, in r: NSRect, hot: Bool) {
        let side = r.width * 0.58
        let box = NSRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side)
        if let img = iconImage(index, side: side, hot: hot) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .high
            img.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            let f = NSFont.systemFont(ofSize: side * 0.8)
            let sz = EHDraw.size(it.emoji, f)
            EHDraw.line(it.emoji, f, hot ? MPG.text : MPG.text2, x: r.midX - sz.width / 2, y: r.midY - sz.height / 2)
        }
    }

    /// 按实际大小取符号图并上色（按尺寸缓存，放大过程中始终清晰）
    private func iconImage(_ i: Int, side: CGFloat, hot: Bool) -> NSImage? {
        let key = "\(i)-\(hot ? 1 : 0)-\(Int(side.rounded()))"
        if let c = iconCache[key] { return c }
        guard let base = NSImage(systemSymbolName: items[i].symbol, accessibilityDescription: items[i].title) else {
            return nil
        }
        let sized = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: side, weight: .medium)) ?? base
        let color = hot ? MPG.text : MPG.text2
        let out = NSImage(size: sized.size, flipped: false) { rect in
            sized.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            color.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        out.isTemplate = false
        iconCache[key] = out
        return out
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { aim(at: convert(event.locationInWindow, from: nil).x) }
    override func mouseMoved(with event: NSEvent) { aim(at: convert(event.locationInWindow, from: nil).x) }
    override func mouseExited(with event: NSEvent) { aim(at: nil) }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = iconRects().firstIndex { $0.contains(p) } ?? hoveredIndex
        guard let i, i < items.count else { return }
        onPick?(i)
    }

    /// 把鼠标摆到某个 x（nil = 移开）；自检也用它
    func aim(at x: CGFloat?) {
        mouseX = x
        for i in springs.indices {
            springs[i].to(x == nil ? 1 : targetScale(i, mx: x!), response: 0.3, damping: 0.62)
        }
        labelAlpha.to(x == nil ? 0 : 1, response: 0.22, damping: 1)
        needsDisplay = true
        MPDawnClock.shared.add(self)
    }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        var moving = false
        for s in springs where s.dawnTick(dt) { moving = true }
        if labelAlpha.dawnTick(dt) { moving = true }
        needsDisplay = true
        return moving
    }

    // 自检用
    var debugScales: [CGFloat] { springs.map { $0.value } }
    var debugCenters: [CGFloat] { centers() }
    var debugLabelAlpha: CGFloat { max(0, min(1, labelAlpha.value)) }
    var debugTitle: String? { hoveredIndex.flatMap { items[$0].title } }
    func debugPick(_ i: Int) { onPick?(i) }
}

/// 猫的快捷停靠栏：鼠标在猫身上停一下，屏幕底部正中弹出；离开猫和停靠栏半秒后收起
final class MPQuickDock {
    static let shared = MPQuickDock()

    var items: [MPDockItem] = []
    /// 猫在屏幕上的位置（猫被隐藏时给空矩形）
    var catFrame: (() -> NSRect)?
    var enabled = true

    private var panel: NSPanel?
    private var view = MPGlassDockView(items: [])
    private var builtCount = -1
    private var timer: Timer?
    private var dwell: TimeInterval = 0
    private var away: TimeInterval = 0
    private let tick: TimeInterval = 0.08
    static let dwellNeed: TimeInterval = 0.32
    static let awayNeed: TimeInterval = 0.5

    var isVisible: Bool { panel?.isVisible ?? false }

    enum Step { case idle, wait, show, hide, keep }

    /// 纯逻辑：鼠标在哪、停了多久 → 下一步（自检直接喂数据）
    static func decide(onCat: Bool, onDock: Bool, visible: Bool,
                       dwell: TimeInterval, away: TimeInterval, tick: TimeInterval) -> Step {
        if onDock { return .keep }
        if onCat { return visible ? .keep : (dwell + tick >= dwellNeed ? .show : .wait) }
        if !visible { return .idle }
        return away + tick >= awayNeed ? .hide : .keep
    }

    /// 鼠标从猫附近经过时叫一下（AppDelegate 的鼠标监视器里调）
    func noteMouseMoved() {
        guard enabled, timer == nil else { return }
        let t = Timer(timeInterval: tick, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func step() {
        let m = NSEvent.mouseLocation
        let cat = catFrame?() ?? .zero
        let onCat = cat.width > 1 && cat.insetBy(dx: 2, dy: 2).contains(m)
        let onDock = panel.map { $0.isVisible && $0.frame.insetBy(dx: -8, dy: -8).contains(m) } ?? false
        switch MPQuickDock.decide(onCat: onCat, onDock: onDock, visible: isVisible,
                                  dwell: dwell, away: away, tick: tick) {
        case .keep: dwell = 0; away = 0
        case .wait: dwell += tick
        case .show: dwell = 0; away = 0; show()
        case .hide: hide()
        case .idle: dwell = 0; away = 0; stopTimer()
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func ensurePanel() -> NSPanel {
        if let p = panel, builtCount == items.count { return p }
        panel?.orderOut(nil)
        view = MPGlassDockView(items: items)
        view.onPick = { [weak self] i in
            guard let self, i < self.items.count else { return }
            let act = self.items[i].action
            self.hide()
            act()
        }
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: view.intrinsicSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.contentView = view
        panel = p
        builtCount = items.count
        return p
    }

    /// 弹出（屏幕可见区域底部正中）
    func show(animated: Bool = true) {
        guard !items.isEmpty else { return }
        let cat = catFrame?() ?? .zero
        let scr = NSScreen.screens.first { $0.frame.contains(NSPoint(x: cat.midX, y: cat.midY)) } ?? NSScreen.main
        let vf = scr?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let p = ensurePanel()
        let size = view.intrinsicSize
        let dest = NSRect(x: vf.midX - size.width / 2, y: vf.minY + 4, width: size.width, height: size.height)
        view.aim(at: nil)
        if animated, !MPDawn.reduceMotion {
            p.setFrame(NSRect(x: dest.minX, y: dest.minY - 14, width: dest.width, height: dest.height), display: false)
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                p.animator().setFrame(dest, display: true)
                p.animator().alphaValue = 1
            }
        } else {
            p.setFrame(dest, display: true)
            p.alphaValue = 1
            p.orderFrontRegardless()
        }
    }

    func hide() {
        panel?.orderOut(nil)
        dwell = 0
        away = 0
        stopTimer()
    }

    // 自检用
    var debugPanel: NSPanel? { panel }
    var debugView: MPGlassDockView { view }
}

// MARK: - 自检（豆包（办公模式）· 2026-12-16）

enum MPMotionSelfTest {
    private static func snapshot(_ v: NSView, _ path: String) -> Bool {
        guard v.bounds.width > 1, v.bounds.height > 1,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let d = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? d.write(to: URL(fileURLWithPath: path))) != nil
    }

    /// 让主循环转一会儿（窗口的图层要提交过一次才画得出来）
    private static func pump(_ sec: Double = 0.5) {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(sec))
    }

    /// 截窗口实际合成出来的画面（含图层）；截不到就退回 cacheDisplay
    private static func windowShot(_ w: NSWindow, _ content: NSView, _ path: String, wait: Double = 0.5) -> Bool {
        pump(wait)
        if w.windowNumber > 0,
           let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber),
                                            [.boundsIgnoreFraming, .bestResolution]) {
            let rep = NSBitmapImageRep(cgImage: cg)
            if let d = rep.representation(using: .png, properties: [:]),
               (try? d.write(to: URL(fileURLWithPath: path))) != nil { return true }
        }
        return snapshot(content, path)
    }

    static func run(prefix: String) -> Bool {
        var total = 0, failed = 0
        func check(_ ok: Bool, _ msg: String) {
            total += 1
            if ok { print("  ✅ \(msg)") } else { failed += 1; print("  ❌ \(msg)") }
        }
        let fm = FileManager.default
        try? fm.createDirectory(at: URL(fileURLWithPath: prefix).deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        let step = 1.0 / 120.0

        // ── A. ① 液态玻璃胶囊选中 ──
        let tabs = MPModeTabs(labels: ["知识库", "归位", "检索", "导师", "待办"])
        tabs.frame = NSRect(x: 0, y: 0, width: tabs.intrinsicContentSize.width, height: 32)
        tabs.layoutSubtreeIfNeeded()
        let itemW = tabs.debugItemRect(0).width
        let target = tabs.debugItemRect(3)
        tabs.setSelected(3)
        var maxW: CGFloat = 0
        var passed = false
        var overshoot: CGFloat = 0
        var shot = false
        var midX: CGFloat = 0
        var maxNeck: CGFloat = 0
        for _ in 0..<360 {
            _ = tabs.dawnTick(step)
            let r = tabs.debugLensRect
            maxW = max(maxW, r.width)
            if MPDawn.on {
                if !shot, r.width > itemW * 1.3 {
                    shot = snapshot(tabs, prefix + "-capsule-stretch.png")
                    midX = r.midX
                }
            } else if let cap = tabs.debugCapsule {
                if !shot, cap.stretch > itemW * 0.35 {
                    shot = snapshot(tabs, prefix + "-capsule-stretch.png")
                    midX = cap.capsuleRect.midX
                    maxNeck = min((cap.capsuleRect.height / 2) * 0.62, cap.stretch * 0.24)
                }
                // 后沿越过目标之后才算过冲
                let lx = cap.capsuleRect.minX
                if passed { overshoot = max(overshoot, target.minX - lx) }
                if lx >= target.minX - 0.5 { passed = true }
            }
        }
        if MPDawn.on {
            check(tabs.debugCapsule == nil, "DawnUI 皮肤：页签还是虫伸缩，不用液态胶囊")
            check(maxW > itemW * 1.3, "DawnUI：切换途中胶囊被拉长（\(Int(itemW)) → \(Int(maxW))）")
            check(shot && midX > tabs.debugItemRect(0).midX && midX < target.midX + 1, "DawnUI：拉长那一帧在起点和终点之间")
        } else {
            check(tabs.debugCapsule != nil, "玻璃皮肤：页签的选中滑块是液态胶囊")
            check(maxW > itemW * 1.25, "切换途中像水滴一样被拉长（\(Int(itemW)) → \(Int(maxW))）")
            check(shot && midX > tabs.debugItemRect(0).midX && midX < target.midX + 1 && maxNeck > 2,
                  "拉长时腰往里收，而且是从起点流向终点（腰深 \(String(format: "%.1f", maxNeck))pt）")
            check(overshoot > 0.5 && overshoot < 40, "后沿追上后冲过一点再回弹（过冲 \(String(format: "%.1f", overshoot))pt）")
        }
        let settled = tabs.debugLensRect
        check(abs(settled.minX - target.minX) < 0.5 && abs(settled.width - itemW) < 0.5, "落位后停在第 4 项、回到原宽")
        check(snapshot(tabs, prefix + "-capsule-settled.png"), "落位后的截图")

        // ── B. ② 聚光 ──
        let todo = FDTodo(text: "聚光自检：把客户反馈整理成周报", noteRel: "00_收件箱/剪藏待办.md",
                          noteTitle: "剪藏待办", modified: Date(), source: "剪藏")
        let rowW: CGFloat = 560
        let row = MPTodoRow(todo: todo)
        row.frame = NSRect(x: 0, y: 0, width: rowW, height: MPTodoRow.height2(for: todo, width: rowW))
        row.layoutSubtreeIfNeeded()
        let rowSpot = row.debugSpotView
        check(rowSpot.spot.value == 0 && rowSpot.spot.isInside == false, "清单行：鼠标没进来时不画聚光")
        rowSpot.spot.enter(NSPoint(x: rowW * 0.82, y: row.frame.height * 0.55))
        for _ in 0..<90 { _ = rowSpot.spot.dawnTick(step) }
        check(rowSpot.spot.value > 0.98 && abs(rowSpot.spot.point.x - rowW * 0.82) < 0.5, "清单行：柔光落在鼠标位置")
        check(snapshot(row, prefix + "-spot-row.png"), "清单行聚光截图")
        rowSpot.spot.move(NSPoint(x: 40, y: row.frame.height * 0.5))
        check(abs(rowSpot.spot.point.x - 40) < 0.5, "清单行：鼠标一动柔光跟着走")
        rowSpot.spot.exit()
        for _ in 0..<150 { _ = rowSpot.spot.dawnTick(step) }
        check(rowSpot.spot.value < 0.02, "清单行：移开后淡出")

        let now = Date()
        func issue(_ t: FDTodo) -> FDFlowIssue {
            FDFlowIssue(key: FDDone.key(t), text: t.text, noteRel: t.noteRel, noteTitle: t.noteTitle,
                        source: t.source, link: nil, status: .todo, assignee: .me,
                        createdAt: now, updatedAt: now, blockedReason: nil, runs: [], events: [], image: nil)
        }
        let cardW: CGFloat = 240
        let lone = issue(todo)
        let card = MPBoardCard(issue: lone)
        card.frame = NSRect(x: 0, y: 0, width: cardW, height: MPBoardCard.height(for: lone, width: cardW))
        card.layoutSubtreeIfNeeded()
        card.debugSpot.enter(NSPoint(x: 28, y: 18))
        for _ in 0..<90 { _ = card.debugSpot.dawnTick(step) }
        check(card.debugSpot.value > 0.98, "看板卡：聚光亮起")
        check(snapshot(card, prefix + "-spot-card.png"), "看板卡聚光截图")
        card.debugSpot.exit()

        // ── C. ③ 边缘流光 ──
        check(!card.debugBeam.running, "没在聚拢：卡上没有流光")
        card.mergeHot = 1
        check(card.debugBeam.running && card.debugBeam.attached, "拖到卡上（聚拢目标）：流光开始转")
        card.mergeHot = 0
        check(!card.debugBeam.running, "拖走：流光停")

        // ── D. ④ 原位展开放大（带窗口的看板）──
        let inbox = FDClip.vaultInbox
        try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        let note = inbox.appendingPathComponent("剪藏待办.md")
        let lines = ["写周报：本周客户反馈", "回复客户邮件，确认 IMEI 规则", "联调脚本回归", "整理广和通平台商机"]
        try? ("# 剪藏待办\n\n" + lines.map { "- [ ] \($0)" }.joined(separator: "\n") + "\n")
            .write(to: note, atomically: true, encoding: .utf8)
        FDIdle.shared.invalidateCaches()
        let todos = FDIdle.scanClips()
        check(todos.count == lines.count, "扫到 \(lines.count) 条剪藏待办")
        let flow = FDTodoFlow.shared
        flow.resetForTest()

        let win = MPWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 680),
                           styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        win.isOpaque = true
        win.backgroundColor = MPSkin.active.backdropTint
        win.hidesOnDeactivate = false
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 1320, height: 680))
        holder.wantsLayer = true
        holder.layer?.backgroundColor = MPSkin.active.backdropTint.cgColor
        win.contentView = holder
        let board = MPTodoBoard(frame: holder.bounds)
        holder.addSubview(board)
        board.reload(open: todos)
        board.layoutSubtreeIfNeeded()
        win.orderFront(nil)

        guard let k = board.debugKey(inColumn: 0) else {
            check(false, "待办列里有卡")
            print("motion-test: \(total - failed)/\(total) 通过")
            return false
        }
        let home = board.debugDrawerHome()
        check(home.width > 300 && !board.debugDetailOpen(), "初始：详情区在右侧、没展开任何卡")
        let cardRect = board.debugCardRect(k)
        check(cardRect.width > 50 && cardRect.maxX < home.minX, "卡片在详情区左边")

        check(board.debugOpenFromCard(k), "点卡片：从卡片原位展开详情")
        check(board.debugDetailOpen() && board.debugSelectedKey() == k, "卡片被选中、详情标记为已展开")
        // 主循环里的 120Hz 定时器在自检里不一定按点触发，这里手动推进动画（每步 1/120 秒）
        for _ in 0..<10 { _ = board.debugTickDrawer(step) }
        let mid = board.debugDrawerFrame()
        check(mid.width > cardRect.width + 4 && mid.width < home.width - 4,
              "展开途中：详情区正从卡片大小长到最终大小（宽 \(Int(cardRect.width)) → \(Int(mid.width)) → \(Int(home.width))）")
        check(board.debugDrawerContentAlpha() < 0.99, "展开途中：内容跟着淡入")
        check(windowShot(win, holder, prefix + "-zoom-opening.png", wait: 0.02), "展开途中的截图")
        for _ in 0..<240 { _ = board.debugTickDrawer(step) }
        let full = board.debugDrawerFrame()
        check(abs(full.minX - home.minX) < 0.5 && abs(full.width - home.width) < 0.5 && abs(full.height - home.height) < 0.5,
              "展开完成：详情区回到最终位置和大小")
        check(board.debugDrawerContentAlpha() > 0.99 && !board.debugDrawerMorphing(), "展开完成：内容不透明、不再处于动画中")
        check(windowShot(win, holder, prefix + "-zoom-open.png"), "展开后的截图")

        check(board.debugCloseToCard(k), "再点同一张卡：原路收回")
        check(!board.debugDetailOpen() && board.debugSelectedKey() == nil, "卡片取消选中")
        for _ in 0..<6 { _ = board.debugTickDrawer(step) }
        let shrinking = board.debugDrawerFrame()
        check(shrinking.width < home.width - 4, "收回途中：详情区在缩小（宽 \(Int(shrinking.width))）")
        check(windowShot(win, holder, prefix + "-zoom-closing.png", wait: 0.02), "收回途中的截图")
        for _ in 0..<240 { _ = board.debugTickDrawer(step) }
        let back = board.debugDrawerFrame()
        check(abs(back.minX - home.minX) < 0.5 && abs(back.width - home.width) < 0.5, "收回完成：详情区回到原位")
        check(board.debugDrawerContentAlpha() > 0.99 && !board.debugDrawerMorphing(), "收回完成：内容不透明")

        // 换一张卡：详情已经开着时只换内容，不再从卡片放大
        check(board.debugOpenFromCard(k), "再点开一次")
        for _ in 0..<240 { _ = board.debugTickDrawer(step) }
        let keys = board.debugCardKeys(inColumn: 0)
        if let k2 = keys.first(where: { $0 != k }) {
            check(board.debugOpenFromCard(k2), "换一张卡：详情已开着")
            for _ in 0..<10 { _ = board.debugTickDrawer(step) }
            let f2 = board.debugDrawerFrame()
            check(abs(f2.width - home.width) < 1 && board.debugSelectedKey() == k2, "换卡只换内容，详情区不动")
        } else {
            check(false, "待办列里有第二张卡")
        }

        // 收件箱有未读时按钮上转流光
        flow.debugPushNotice(key: k, text: "自检：有新的待评审")
        board.reload(open: todos)
        board.layoutSubtreeIfNeeded()
        check(board.debugInboxBeamRunning(), "收件箱有未读：按钮上的流光开始转")
        pump(0.4)
        check(windowShot(win, holder, prefix + "-beam-inbox.png", wait: 0.05), "收件箱流光截图")
        // 聚拢目标卡上的流光
        check(board.debugSetMergeHot(k), "把卡设成聚拢目标")
        pump(0.3)
        check(windowShot(win, holder, prefix + "-beam-merge.png", wait: 0.05), "聚拢目标流光截图")
        board.debugSetMergeHot(nil)
        flow.markAllRead()
        board.reload(open: todos)
        board.layoutSubtreeIfNeeded()
        check(!board.debugInboxBeamRunning(), "未读清掉：收件箱流光停")
        win.orderOut(nil)

        // ── E. ⑤ 玻璃停靠栏 ──
        let dock = MPQuickDock.shared
        var picked = -1
        func item(_ s: String, _ e: String, _ t: String, _ i: Int) -> MPDockItem {
            MPDockItem(symbol: s, emoji: e, title: t) { picked = i }
        }
        dock.items = [
            item("building.columns", "🏛", "思维宫殿", 0),
            item("plus.circle", "➕", "存一条待办", 1),
            item("checklist", "📋", "待办卡片", 2),
            item("doc.on.clipboard", "📎", "剪藏剪贴板", 3),
            item("magnifyingglass", "🔍", "检索知识库", 4),
            item("tray.full", "📨", "飞书", 5),
            item("gearshape", "⚙️", "设置", 6),
        ]
        dock.enabled = false      // 自检里不靠真实鼠标触发
        dock.show(animated: false)
        guard let panel = dock.debugPanel else {
            check(false, "停靠栏搭起来了")
            print("motion-test: \(total - failed)/\(total) 通过")
            return false
        }
        let dv = dock.debugView
        let vf = (panel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        check(dock.isVisible && !panel.isOpaque && panel.level == .floating, "停靠栏：浮在最上层、不透明底板")
        check(abs(panel.frame.midX - vf.midX) < 2 && panel.frame.minY < vf.minY + 20, "停靠栏：贴着屏幕可见区域底部正中")
        check(abs(dv.plateRect.midX - dv.bounds.midX) < 0.5 && dv.debugScales.allSatisfy { abs($0 - 1) < 0.01 },
              "没悬停时图标一样大、整排居中")
        check(windowShot(panel, dv, prefix + "-dock.png", wait: 0.1), "停靠栏截图")

        dv.aim(at: dv.restCenter(3))
        for _ in 0..<140 { _ = dv.dawnTick(step) }
        let s = dv.debugScales
        check(s[3] > 1.5, "悬停的图标放大最多（×\(String(format: "%.2f", s[3]))）")
        check(s[2] > 1.2 && s[4] > 1.2 && s[2] > s[1] + 0.1 && s[1] > s[0] + 0.02,
              "相邻图标跟着放大，离得越远放得越少（×\(String(format: "%.2f", s[2])) / ×\(String(format: "%.1f", s[1])) / ×\(String(format: "%.2f", s[0]))）")
        check(dv.debugTitle == "剪藏剪贴板" && dv.debugLabelAlpha > 0.95, "上方显示名称")
        let c = dv.debugCenters
        var gaps: [CGFloat] = []
        for i in 0..<(c.count - 1) { gaps.append(c[i + 1] - c[i]) }
        check(gaps.allSatisfy { $0 > dv.iconSize + dv.gap - 0.5 } && abs(c[3] - dv.restCenter(3)) < 0.5,
              "放大的图标把邻居推开、互不重叠，被指的图标留在原位")
        check(windowShot(panel, dv, prefix + "-dock-hover.png", wait: 0.05), "悬停截图")

        dv.aim(at: nil)
        for _ in 0..<200 { _ = dv.dawnTick(step) }
        check(dv.debugScales.allSatisfy { abs($0 - 1) < 0.02 } && dv.debugLabelAlpha < 0.05, "移开后图标回弹、名称消失")

        dv.debugPick(5)
        check(picked == 5 && !dock.isVisible, "点图标 → 触发动作并收起停靠栏")
        dock.hide()
        dock.enabled = true

        // 触发逻辑（纯数据，不依赖真实鼠标位置）
        let D = MPQuickDock.self
        check(D.decide(onCat: true, onDock: false, visible: false, dwell: 0, away: 0, tick: 0.08) == .wait
              && D.decide(onCat: true, onDock: false, visible: false, dwell: 0.3, away: 0, tick: 0.08) == .show
              && D.decide(onCat: false, onDock: true, visible: true, dwell: 0, away: 9, tick: 0.08) == .keep
              && D.decide(onCat: false, onDock: false, visible: true, dwell: 0, away: 0.1, tick: 0.08) == .keep
              && D.decide(onCat: false, onDock: false, visible: true, dwell: 0, away: 0.45, tick: 0.08) == .hide
              && D.decide(onCat: false, onDock: false, visible: false, dwell: 0, away: 0, tick: 0.08) == .idle,
              "触发逻辑：在猫身上停够 0.32 秒弹出；鼠标在停靠栏上不收起；离开两者 0.5 秒后收起")

        print("motion-test: \(total - failed)/\(total) 通过")
        return failed == 0
    }
}
