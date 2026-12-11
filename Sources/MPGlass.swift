//
//  MPGlass.swift
//  思维宫殿 · 液态玻璃皮肤
//  豆包（办公模式）· 2026-12-11：新建
//
//  观感参考 github.com/TuDouPn/LiquidGlass-Vue（GW Nexus 视频里那个）：浅色、极淡白底、细白描边、
//  胶囊形、柔和投影、虹彩边缘、弹簧动效。翻译成 AppKit：
//    · macOS 26+ 用系统 NSGlassEffectView 做真实折射；低版本退回 NSVisualEffectView + 半透明白底
//    · 卡片 = 白底 62% + 1pt 白描边 + 柔和投影（GlassCard 的 CSS 观感）
//    · 页签 = 黑 5% 的胶囊槽 + 白色胶囊滑块（GlassTabs）
//    · 按钮 = 胶囊 + 白底 60% + 黑 10% 描边（GlassButton）
//  只动思维宫殿（EHT / MPG 两套 token 都只被宫殿用），猫与其他面板的 FDTheme 不受影响。
//  Windows 端（ref-qianyiai / Tauri）可直接用 LiquidGlass-Vue 本身实现同一套 token。
//

import AppKit

// MARK: - token

enum MPG {
    // 文案：neutral-900 / 600 / 400
    static let text   = hex(0x11, 0x18, 0x27)
    static let text2  = hex(0x4b, 0x55, 0x63)
    static let text3  = hex(0x8b, 0x94, 0xa3)
    static let bright = text
    static let dim    = hex(0xb6, 0xbd, 0xc8)
    static let ink    = NSColor.white

    // 面
    static let card   = NSColor(white: 1, alpha: 0.62)   // GlassCard: rgba(255,255,255,0.62)
    static let cardHi = NSColor(white: 1, alpha: 0.86)   // 悬停 / 选中
    static let pill   = NSColor(white: 1, alpha: 0.94)   // 选中胶囊：bg-white
    static let well   = NSColor(white: 0, alpha: 0.05)   // 页签槽：bg-black/5
    static let hair   = NSColor(white: 1, alpha: 0.85)   // 卡片描边
    static let line   = NSColor(white: 0, alpha: 0.08)
    static let line2  = NSColor(white: 0, alpha: 0.15)

    // 强调色（浅底可读）
    static let accent     = hex(0x4f, 0x6b, 0xf5)
    static let accentSoft = hex(0x4f, 0x6b, 0xf5, 0.12)
    static let green  = hex(0x0f, 0x9d, 0x6e)
    static let cyan   = hex(0x0e, 0x93, 0xc4)
    static let amber  = hex(0xd9, 0x86, 0x1b)
    static let red    = hex(0xdc, 0x4c, 0x3e)
    static let violet = hex(0x7c, 0x5c, 0xf0)

    /// 虹彩三色：青 → 紫 → 橙（边缘光 / 装饰）
    static let iri: [NSColor] = [hex(0x7f, 0xe3, 0xff), hex(0xa9, 0xa0, 0xff), hex(0xff, 0xc5, 0x8a)]

    // 圆角
    static let rSmall: CGFloat = 9
    static let rCard: CGFloat = 16
    static let rBig: CGFloat = 24

    static func hex(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// 深色字（原来用 NSColor(white: 1, alpha:) 的地方）
    static func ink(_ a: CGFloat) -> NSColor { text.withAlphaComponent(a) }

    // ── 与 FDTheme 同名的成员（宫殿内一律用这套，不碰别的面板）──
    static let bg       = card
    static let panel    = card
    static let raised   = cardHi
    static let stroke   = line2
    static let ok       = green
    static let warn     = amber
    static let danger   = red
    static let folders: [String] = ["00_收件箱", "10_客户项目", "20_产品与技术", "30_会议与沟通",
                                    "40_经验与方法", "50_行业与市场", "90_归档", "95_管理", "99_附件"]
    static func folderColor(_ f: String) -> NSColor {
        switch f {
        case "10_客户项目": return cyan
        case "20_产品与技术": return violet
        case "30_会议与沟通": return amber
        case "40_经验与方法": return green
        case "50_行业与市场": return accent
        default: return text3
        }
    }
}

// MARK: - 玻璃卡片

enum MPGlass {
    /// 把一个视图变成玻璃卡片：白底 62%、细白描边、柔和投影
    static func card(_ v: NSView, radius: CGFloat = MPG.rCard, fill: NSColor = MPG.card,
                     border: NSColor = MPG.hair, shadow: Bool = true, clip: Bool = false) {
        v.wantsLayer = true
        guard let l = v.layer else { return }
        l.backgroundColor = fill.cgColor
        l.cornerRadius = radius
        l.borderWidth = 1
        l.borderColor = border.cgColor
        l.masksToBounds = clip
        if shadow {
            l.shadowColor = NSColor.black.cgColor
            l.shadowOpacity = 0.10
            l.shadowOffset = NSSize(width: 0, height: -8)
            l.shadowRadius = 18
        } else {
            l.shadowOpacity = 0
        }
    }

    /// 胶囊按钮（GlassButton：rounded-full + bg-white/60 + border-black/10 + 深色字）
    static func pillButton(_ b: NSButton, height: CGFloat? = nil) {
        let h = height ?? b.frame.height
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        b.layer?.backgroundColor = NSColor(white: 1, alpha: 0.60).cgColor
        b.layer?.borderWidth = 1
        b.layer?.borderColor = NSColor(white: 0, alpha: 0.10).cgColor
        b.layer?.cornerRadius = h / 2
        b.layer?.shadowColor = NSColor.black.cgColor
        b.layer?.shadowOpacity = 0.08
        b.layer?.shadowOffset = NSSize(width: 0, height: -2)
        b.layer?.shadowRadius = 6
        let f = MPG.font(12.5, .medium)
        b.attributedTitle = NSAttributedString(string: b.title, attributes: [.font: f, .foregroundColor: MPG.text])
    }

    /// 主按钮：靛蓝胶囊 + 白字（提问 / 启动这类主动作）
    static func primaryButton(_ b: NSButton, height: CGFloat? = nil) {
        let h = height ?? b.frame.height
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        b.layer?.backgroundColor = MPG.accent.cgColor
        b.layer?.cornerRadius = h / 2
        b.layer?.shadowColor = MPG.accent.cgColor
        b.layer?.shadowOpacity = 0.30
        b.layer?.shadowOffset = NSSize(width: 0, height: -3)
        b.layer?.shadowRadius = 8
        b.attributedTitle = NSAttributedString(string: b.title, attributes: [
            .font: MPG.font(13, .semibold), .foregroundColor: NSColor.white
        ])
    }
}

// MARK: - 窗口玻璃底板

final class MPGlassBackdrop: NSView {
    /// 内容都加到这里（盖在玻璃之上）
    let content = NSView()
    static let radius: CGFloat = 26

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.radius
        layer?.masksToBounds = true

        let glass: NSView
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(frame: bounds)
            g.style = .regular
            g.cornerRadius = Self.radius
            g.tintColor = NSColor.white.withAlphaComponent(0.22)
            glass = g
        } else {
            let v = NSVisualEffectView(frame: bounds)
            v.material = .sidebar
            v.blendingMode = .behindWindow
            v.state = .active
            glass = v
        }
        glass.autoresizingMask = [.width, .height]
        super.addSubview(glass)

        // 乳白：玻璃本身偏透，叠一层白才有 LiquidGlass-Vue 那种「白底 62%」的观感
        let milk = NSView(frame: bounds)
        milk.wantsLayer = true
        milk.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.46).cgColor
        milk.autoresizingMask = [.width, .height]
        super.addSubview(milk)

        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        super.addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError("MPGlassBackdrop 不支持 xib") }

    /// 往内容层加子视图（内容都在玻璃之上）
    override func addSubview(_ view: NSView) { content.addSubview(view) }

    /// 虹彩边缘：盖在最上面，不拦鼠标
    func addRim() {
        let rim = MPGlassRimView(frame: bounds)
        rim.autoresizingMask = [.width, .height]
        super.addSubview(rim)
    }
}

/// 沿圆角描一圈虹彩（青 → 紫 → 橙）+ 内侧白线；不拦鼠标
final class MPGlassRimView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let R = MPGlassBackdrop.radius
        let outer = NSBezierPath(roundedRect: bounds, xRadius: R, yRadius: R)
        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: R - 1.5, yRadius: R - 1.5)
        let ring = NSBezierPath()
        ring.append(outer)
        ring.append(inner)
        ring.windingRule = .evenOdd
        NSGraphicsContext.saveGraphicsState()
        ring.addClip()
        NSGradient(colors: MPG.iri.map { $0.withAlphaComponent(0.9) })?.draw(in: bounds, angle: 35)
        NSGraphicsContext.restoreGraphicsState()

        // 内侧白线 + 极淡的外圈投影，把玻璃「抬」起来
        let white = NSBezierPath(roundedRect: bounds.insetBy(dx: 2.25, dy: 2.25), xRadius: R - 2.25, yRadius: R - 2.25)
        NSColor(white: 1, alpha: 0.75).setStroke()
        white.lineWidth = 1
        white.stroke()
    }
}

// MARK: - 胶囊页签（GlassTabs：黑 5% 的槽 + 白色胶囊滑块 + 弹簧滑动）

/// 页签文字层：必须盖在白色滑块之上，否则滑块会把选中项的字盖掉
private final class MPTabText: NSView {
    var labels: [String] = []
    var rectFor: (Int) -> NSRect = { _ in .zero }
    var selected = 0
    var hovered: Int?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // 鼠标事件留给 MPModeTabs

    override func draw(_ dirtyRect: NSRect) {
        let f = MPG.font(13, .semibold)
        for (i, s) in labels.enumerated() {
            let r = rectFor(i)
            let c = i == selected ? MPG.text : (i == hovered ? MPG.text2 : MPG.text3)
            let sz = EHDraw.size(s, f)
            EHDraw.line(s, f, c, x: r.midX - sz.width / 2, y: r.midY - sz.height / 2 + 0.5)
        }
    }
}

final class MPModeTabs: NSView {
    private let labels: [String]
    var onChange: ((Int) -> Void)?
    private(set) var selectedSegment = 0
    private var hovered: Int?
    private let lens = NSView()
    private let text = MPTabText()
    private var tracking: NSTrackingArea?

    private let itemW: CGFloat = 56
    private let gap: CGFloat = 4
    private let pad: CGFloat = 4
    private let height: CGFloat = 32

    init(labels: [String]) {
        self.labels = labels
        let w = CGFloat(labels.count) * itemW + CGFloat(max(labels.count - 1, 0)) * gap + pad * 2
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: height))
        wantsLayer = true
        layer?.backgroundColor = MPG.well.cgColor
        layer?.cornerRadius = height / 2
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.55).cgColor

        lens.wantsLayer = true
        lens.layer?.backgroundColor = MPG.pill.cgColor
        lens.layer?.cornerRadius = (height - pad * 2) / 2
        lens.layer?.shadowColor = NSColor.black.cgColor
        lens.layer?.shadowOpacity = 0.14
        lens.layer?.shadowOffset = NSSize(width: 0, height: -2)
        lens.layer?.shadowRadius = 6
        addSubview(lens)
        lens.frame = rectFor(0)
        text.frame = bounds
        text.autoresizingMask = [.width, .height]
        text.labels = labels
        text.rectFor = { [weak self] i in self?.rectFor(i) ?? .zero }
        addSubview(text)
    }

    required init?(coder: NSCoder) { fatalError("MPModeTabs 不支持 xib") }

    override var intrinsicContentSize: NSSize { NSSize(width: frame.width, height: height) }
    override var mouseDownCanMoveWindow: Bool { false }

    private func rectFor(_ i: Int) -> NSRect {
        NSRect(x: pad + CGFloat(i) * (itemW + gap), y: pad, width: itemW, height: height - pad * 2)
    }

    func setSelected(_ i: Int, animated: Bool = true) {
        guard i >= 0, i < labels.count else { return }
        let old = selectedSegment
        selectedSegment = i
        text.selected = i
        text.needsDisplay = true
        let r = rectFor(i)
        guard animated, old != i, window != nil, let layer = lens.layer else {
            lens.frame = r
            return
        }
        // 弹簧：先落到位，再用 CASpringAnimation 从旧位置追上（带一点过冲）
        let fromX = lens.frame.midX
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lens.frame = r
        CATransaction.commit()
        let spring = CASpringAnimation(keyPath: "position.x")
        spring.fromValue = fromX
        spring.toValue = r.midX
        spring.mass = 1
        spring.stiffness = 320
        spring.damping = 24
        spring.initialVelocity = 0
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "lens.x")
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for i in labels.indices where rectFor(i).contains(p) {
            setSelected(i)
            onChange?(i)
            return
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let h = labels.indices.first { rectFor($0).contains(p) }
        if h != hovered {
            hovered = h
            text.hovered = h
            text.needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hovered != nil {
            hovered = nil
            text.hovered = nil
            text.needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }
}

// MARK: - 胶囊输入槽

final class MPGlassWell: NSView {
    private let fixedRadius: CGFloat?

    init(frame: NSRect, radius: CGFloat? = nil, fill: NSColor = NSColor(white: 1, alpha: 0.60)) {
        fixedRadius = radius
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = fill.cgColor
        layer?.cornerRadius = radius ?? frame.height / 2
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 0, alpha: 0.10).cgColor
    }

    required init?(coder: NSCoder) { fatalError("MPGlassWell 不支持 xib") }

    /// 以 .zero 创建、之后才布局的槽：圆角跟着实际高度走，保证是胶囊形
    override func layout() {
        super.layout()
        if fixedRadius == nil { layer?.cornerRadius = bounds.height / 2 }
    }

    /// 把一个文本框塞进胶囊里：无边框、透明底、深色字
    func embed(_ field: NSTextField, inset: NSSize = NSSize(width: 10, height: 3)) {
        field.isBezeled = false
        field.drawsBackground = false
        field.textColor = MPG.text
        field.frame = NSRect(x: inset.width, y: inset.height,
                             width: bounds.width - inset.width * 2, height: bounds.height - inset.height * 2)
        field.autoresizingMask = [.width, .height]
        addSubview(field)
    }
}
