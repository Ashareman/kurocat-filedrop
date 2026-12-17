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
    // 豆包（办公模式）· 2026-12-11：token 改成跟着皮肤模板走（MPSkin.active）。成员名不变，
    // 宫殿（MPG / EHT）与待办窗口都读这里，后台换模板时一起变。
    static var t: MPSTemplate { MPSkin.active }

    // 文案：neutral-900 / 600 / 400
    static var text: NSColor { t.text }
    static var text2: NSColor { t.text2 }
    static var text3: NSColor { t.text3 }
    static var bright: NSColor { t.text }
    static var dim: NSColor { t.dim }
    static let ink = NSColor.white          // 徽标上的字：白

    // 面
    static var card: NSColor { t.card }      // GlassCard: rgba(255,255,255,0.62)
    static var cardHi: NSColor { t.cardHi }  // 悬停 / 选中
    static var pill: NSColor { t.pill }      // 选中胶囊：bg-white
    static var well: NSColor { t.well }      // 页签槽：bg-black/5
    static var hair: NSColor { t.hair }      // 卡片描边
    static var line: NSColor { t.line }
    static var line2: NSColor { t.line2 }

    // 强调色（浅底可读）
    static var accent: NSColor { t.accent }
    static var accentSoft: NSColor { t.accentSoft }
    static var green: NSColor { t.green }
    static var cyan: NSColor { t.cyan }
    static var amber: NSColor { t.amber }
    static var red: NSColor { t.red }
    static var violet: NSColor { t.violet }

    /// 虹彩三色：青 → 紫 → 橙（边缘光 / 装饰）
    static var iri: [NSColor] { t.iri }

    // 圆角
    static var rSmall: CGFloat { t.rSmall }
    static var rCard: CGFloat { t.rCard }
    static var rBig: CGFloat { t.rBig }

    // 组件（原来写死的白底 / 黑描边也走 token，换模板时一起变）
    static var buttonFill: NSColor { t.buttonFill }
    static var buttonFillHi: NSColor { t.buttonFillHi }
    static var buttonStroke: NSColor { t.buttonStroke }
    static var inputFill: NSColor { t.inputFill }
    static var bar: NSColor { t.bar }
    static var field: NSColor { t.field }
    static var rimInner: NSColor { t.rimInner }
    static var rowHover: NSColor { t.rowHover }
    static var shadow: Float { t.shadow }
    static var onAccent: NSColor { t.onAccent }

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
    static var bg: NSColor { card }
    static var panel: NSColor { card }
    static var raised: NSColor { cardHi }
    static var stroke: NSColor { line2 }
    static var ok: NSColor { green }
    static var warn: NSColor { amber }
    static var danger: NSColor { red }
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
            l.shadowOpacity = MPG.shadow
            l.shadowOffset = NSSize(width: 0, height: -8)
            l.shadowRadius = 18
        } else {
            l.shadowOpacity = 0
        }
        // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 玻璃面盖一层边缘透镜 + 高光（见 MPGlassLens.swift）。
        // 不透明的面（浮窗 / 设置这类要求不透明的）不盖；DawnUI 套件在 lens() 里自己跳过。
        if fill.alphaComponent < 0.95 { lens(v, .card, radius: radius) }
    }

    /// 给玻璃面盖一层透镜 + 高光（不拦鼠标）。已经盖过 / DawnUI 套件下一律不盖。
    @discardableResult
    static func lens(_ v: NSView, _ kind: MPGlassLens.Kind, radius: CGFloat? = nil,
                     pointer: Bool = true) -> MPGlassLensView? {
        guard !MPDawn.on else { return nil }
        guard !v.subviews.contains(where: { $0 is MPGlassLensView }) else { return nil }
        let l = MPGlassLensView(kind: kind, radius: radius, pointer: pointer)
        l.frame = v.bounds
        l.autoresizingMask = [.width, .height]
        v.addSubview(l, positioned: .below, relativeTo: v.subviews.first)
        return l
    }

    /// 胶囊按钮（GlassButton：rounded-full + bg-white/60 + border-black/10 + 深色字）
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下是它的次要按钮 .bt —— 底 s3 + 内描边 ln3、小圆角、无投影
    static func pillButton(_ b: NSButton, height: CGFloat? = nil) {
        let h = height ?? b.frame.height
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        b.layer?.backgroundColor = MPG.buttonFill.cgColor
        b.layer?.borderWidth = 1
        b.layer?.borderColor = MPG.buttonStroke.cgColor
        b.layer?.cornerRadius = MPDawn.on ? min(h / 2, 8) : h / 2
        b.layer?.shadowColor = NSColor.black.cgColor
        b.layer?.shadowOpacity = MPDawn.on ? 0 : 0.08
        b.layer?.shadowOffset = NSSize(width: 0, height: -2)
        b.layer?.shadowRadius = 6
        let f = MPG.font(12.5, .medium)
        b.attributedTitle = NSAttributedString(string: b.title, attributes: [.font: f, .foregroundColor: MPG.text])
        // 豆包（办公模式）· 2026-12-16：液态皮肤下按钮也是一小块玻璃（边缘折弯 + 指针光 + 按下凝胶回弹）
        lens(b, .pill, radius: h / 2)
    }

    /// 主按钮：靛蓝胶囊 + 白字（提问 / 启动这类主动作）
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下是它的主按钮 .bt.pri —— 底 #ececec + 字 #111、小圆角、无投影
    static func primaryButton(_ b: NSButton, height: CGFloat? = nil) {
        let h = height ?? b.frame.height
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        b.layer?.backgroundColor = (MPDawn.on ? MPDawn.pri : MPG.accent).cgColor
        b.layer?.cornerRadius = MPDawn.on ? min(h / 2, 8) : h / 2
        b.layer?.shadowColor = MPG.accent.cgColor
        b.layer?.shadowOpacity = MPDawn.on ? 0 : 0.30
        b.layer?.shadowOffset = NSSize(width: 0, height: -3)
        b.layer?.shadowRadius = 8
        b.attributedTitle = NSAttributedString(string: b.title, attributes: [
            .font: MPG.font(13, .semibold), .foregroundColor: MPDawn.on ? MPDawn.priInk : MPG.onAccent
        ])
    }
}

// MARK: - 窗口玻璃底板

final class MPGlassBackdrop: NSView {
    /// 内容都加到这里（盖在玻璃之上）
    let content = NSView()
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件的窗口圆角更小
    static var radius: CGFloat { MPDawn.on ? 14 : 26 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.radius
        layer?.masksToBounds = true

        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：DawnUI 的底板是一块近黑的实心砖 —— 不做折射也不做模糊
            let plate = NSView(frame: bounds)
            plate.wantsLayer = true
            plate.layer?.backgroundColor = MPDawn.bg.cgColor
            plate.autoresizingMask = [.width, .height]
            super.addSubview(plate)
        } else {
            // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 底板从「系统玻璃 + 乳白」换成一整层彩色极光。
            // 参考项目里那张卡就放在 linear-gradient(120deg, #95c9ff 30%, #f2ace2 50%, #ffe29d 70%) 上，
            // 玻璃把背后的颜色折弯才有看头；极光同时也是透镜取样的数据源（见 MPGlassLens.swift）。
            let aurora = MPAuroraView(frame: bounds)
            aurora.autoresizingMask = [.width, .height]
            super.addSubview(aurora)
        }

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

/// 窗口里那层彩色极光底：把 1320×820 的设计稿按窗口大小铺开（只在第一次画）
final class MPAuroraView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(MPAurora.shared(dark: MPSkin.active.isDark).cg, in: bounds)
    }
}

/// 沿圆角描一圈虹彩（青 → 紫 → 橙）+ 内侧白线；不拦鼠标
final class MPGlassRimView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let R = MPGlassBackdrop.radius
        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：DawnUI 没有虹彩边缘，只有 1pt 的细线
            let line = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: R - 0.5, yRadius: R - 0.5)
            MPDawn.ln2.setStroke()
            line.lineWidth = 1
            line.stroke()
            return
        }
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

        // 内侧白线，把玻璃「抬」起来
        let white = NSBezierPath(roundedRect: bounds.insetBy(dx: 2.25, dy: 2.25), xRadius: R - 2.25, yRadius: R - 2.25)
        MPG.rimInner.setStroke()
        white.lineWidth = 1
        white.stroke()

        // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 窗口自己也按「左上来光」走：
        // 左上沿一道高光、右下沿一根极细的暗线，和卡片 / 按钮的玻璃边是同一套画法
        let dark = MPSkin.active.isDark
        let w1 = NSColor(white: 1, alpha: 1)
        let tl = NSPoint(x: bounds.minX, y: bounds.maxY), br = NSPoint(x: bounds.maxX, y: bounds.minY)
        MPGlassLens.strokeRing(bounds, R, 1.3,
                               colors: dark ? [w1.withAlphaComponent(0.55), w1.withAlphaComponent(0.12), w1.withAlphaComponent(0.0)]
                                            : [w1.withAlphaComponent(0.95), w1.withAlphaComponent(0.30), w1.withAlphaComponent(0.0)],
                               from: tl, to: br)
        MPGlassLens.strokeRing(bounds, R, 1.0,
                               colors: [NSColor(white: 0, alpha: 0), NSColor(white: 0, alpha: dark ? 0.35 : 0.14)],
                               from: tl, to: br)
    }
}

// MARK: - 胶囊页签（GlassTabs：黑 5% 的槽 + 白色胶囊滑块 + 弹簧滑动）

/// 页签文字层：必须盖在白色滑块之上，否则滑块会把选中项的字盖掉
private final class MPTabText: NSView {
    var labels: [String] = []
    var rectFor: (Int) -> NSRect = { _ in .zero }
    var selected = 0
    var hovered: Int?
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件 —— 选中胶囊盖住的字用深色，没盖住的用灰
    var dawn = false
    var lensRect: NSRect = .zero { didSet { needsDisplay = true } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // 鼠标事件留给 MPModeTabs

    override func draw(_ dirtyRect: NSRect) {
        let f = MPG.font(13, .semibold)
        for (i, s) in labels.enumerated() {
            let r = rectFor(i)
            let c: NSColor
            if dawn {
                let covered = lensRect.contains(NSPoint(x: r.midX, y: r.midY))
                c = covered ? MPDawn.priInk : (i == hovered ? MPDawn.tx : MPDawn.mu)
            } else {
                c = i == selected ? MPG.text : (i == hovered ? MPG.text2 : MPG.text3)
            }
            let sz = EHDraw.size(s, f)
            EHDraw.line(s, f, c, x: r.midX - sz.width / 2, y: r.midY - sz.height / 2 + 0.5)
        }
    }
}

final class MPModeTabs: NSView, MPDawnTickable {
    private let labels: [String]
    var onChange: ((Int) -> Void)?
    private(set) var selectedSegment = 0
    /// 自检用：一共几个页签
    var debugItemCount: Int { labels.count }
    private var hovered: Int?
    /// 豆包（办公模式）· 2026-12-16：玻璃皮肤下的选中滑块换成液态玻璃胶囊
    /// （点到另一项时像一滴水一样被拉长、流过去再轻轻回弹；见 MPMotion.swift）
    private var capsule: MPLiquidCapsuleView?
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件的选中胶囊 —— 虫伸缩（前沿先冲、后沿跟上并回弹）
    private var worm: MPDawnWormView?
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
        let r0 = rectFor(0)
        if MPDawn.on {
            layer?.backgroundColor = MPDawn.tabTrack.cgColor
            layer?.cornerRadius = height / 2
            layer?.borderWidth = 1
            layer?.borderColor = MPDawn.tabStroke.cgColor

            let wv = MPDawnWormView(x: r0.minX, width: r0.width)
            wv.color = MPDawn.tabLens
            wv.frame = bounds
            wv.autoresizingMask = [.width, .height]
            addSubview(wv)
            worm = wv
            text.dawn = true
            text.lensRect = wv.wormRect
        } else {
            layer?.backgroundColor = MPG.well.cgColor
            layer?.cornerRadius = height / 2
            layer?.borderWidth = 1
            layer?.borderColor = MPG.hair.cgColor

            let cap = MPLiquidCapsuleView(x: r0.minX, width: r0.width, inset: pad)
            cap.frame = bounds
            cap.autoresizingMask = [.width, .height]
            addSubview(cap)
            capsule = cap
            // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 槽本身也是一块玻璃（边缘透镜 + 高光）
            MPGlass.lens(self, .well, radius: height / 2)
        }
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

    // 自检用（豆包（办公模式）· 2026-12-15）
    var debugLensRect: NSRect { worm?.wormRect ?? capsule?.capsuleRect ?? .zero }
    var debugLensWidth: CGFloat { debugLensRect.width }
    var debugCapsule: MPLiquidCapsuleView? { capsule }
    func debugItemRect(_ i: Int) -> NSRect { rectFor(i) }
    var debugSelectedTextDark: Bool {
        text.lensRect.contains(NSPoint(x: rectFor(selectedSegment).midX, y: rectFor(selectedSegment).midY))
    }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        if let cap = capsule { return cap.dawnTick(dt) }
        guard let wv = worm else { return false }
        let moving = wv.step(dt)
        text.lensRect = wv.wormRect
        text.needsDisplay = true
        return moving
    }

    func setSelected(_ i: Int, animated: Bool = true) {
        guard i >= 0, i < labels.count else { return }
        let old = selectedSegment
        selectedSegment = i
        text.selected = i
        text.needsDisplay = true
        let r = rectFor(i)
        if let wv = worm {
            wv.move(to: r.minX, width: r.width, animated: animated && old != i)
            text.lensRect = wv.wormRect
            MPDawnClock.shared.add(self)
            return
        }
        if let cap = capsule {
            cap.move(to: r.minX, width: r.width, animated: animated && old != i)
            return
        }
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
    private let ink: NSColor
    private var observers: [NSObjectProtocol] = []

    /// 豆包（办公模式）· 2026-12-17：知识库页看板风要自己的底色 / 描边 / 字色 / 圆角，
    /// 加了四个带默认值的参数，别的调用点（顶栏搜索框）不用改。
    init(frame: NSRect, radius: CGFloat? = nil, fill: NSColor = MPG.inputFill,
         stroke: NSColor? = nil, ink: NSColor = MPG.text, lens: Bool = true) {
        fixedRadius = radius
        self.ink = ink
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = fill.cgColor
        // 豆包（办公模式）· 2026-12-15：DawnUI 的输入框 .fld —— 底 s1 + 内描边 ln2、小圆角
        layer?.cornerRadius = radius ?? (MPDawn.on ? 8 : frame.height / 2)
        layer?.borderWidth = 1
        layer?.borderColor = (stroke ?? (MPDawn.on ? MPDawn.ln2 : MPG.buttonStroke)).cgColor
        // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 输入槽也盖上玻璃边
        if lens { MPGlass.lens(self, .well, radius: radius) }
    }

    required init?(coder: NSCoder) { fatalError("MPGlassWell 不支持 xib") }

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    /// 以 .zero 创建、之后才布局的槽：圆角跟着实际高度走，保证是胶囊形
    override func layout() {
        super.layout()
        if MPDawn.on { layer?.cornerRadius = fixedRadius ?? 8 }
        else if fixedRadius == nil { layer?.cornerRadius = bounds.height / 2 }
    }

    /// 把一个文本框塞进胶囊里：无边框、透明底、深色字
    func embed(_ field: NSTextField, inset: NSSize = NSSize(width: 10, height: 3)) {
        field.isBezeled = false
        field.drawsBackground = false
        field.textColor = ink
        field.frame = NSRect(x: inset.width, y: inset.height,
                             width: bounds.width - inset.width * 2, height: bounds.height - inset.height * 2)
        field.autoresizingMask = [.width, .height]
        addSubview(field)
        // 豆包（办公模式）· 2026-12-15：DawnUI 的输入框聚焦时描边变亮（#9a9a9a），失焦恢复
        guard MPDawn.on else { return }
        let on = NotificationCenter.default.addObserver(
            forName: NSControl.textDidBeginEditingNotification, object: field, queue: .main) { [weak self] _ in
                self?.layer?.borderColor = MPDawn.focus.cgColor
            }
        let off = NotificationCenter.default.addObserver(
            forName: NSControl.textDidEndEditingNotification, object: field, queue: .main) { [weak self] _ in
                self?.layer?.borderColor = MPDawn.ln2.cgColor
            }
        observers.append(contentsOf: [on, off])
    }
}
