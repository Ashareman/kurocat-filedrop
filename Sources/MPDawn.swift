//
//  MPDawn.swift
//  思维宫殿 · DawnUI 皮肤套件
//
//  豆包（办公模式）· 2026-12-15：新增
//
//  观感与微交互移植自开源项目 DawnUI（https://github.com/csuyincs-creator/dawnui）。
//  DawnUI 采用 PolyForm Noncommercial 1.0.0 许可：非商用可自由使用，商用须先取得作者许可，
//  再分发时须保留下面这段声明。
//
//  Required Notice: Copyright 2026 清晨方白晓 (Fang Baixiao in the morning)
//  DawnUI is licensed under the PolyForm Noncommercial License, Version 1.0.0
//  (https://polyformproject.org/licenses/noncommercial/1.0.0).
//  商用须先取得作者许可（csuyincs@gmail.com）。完整声明见仓库根目录 THIRD_PARTY_NOTICES.md。
//
//  移植过来的微交互：
//    · 按钮（.bt / .bt.pri）：次要 = 底 s3 + 内描边 ln3，悬停 s4；主按钮 = 底 #ececec + 字 #111；按下 scale(.94) 再回弹
//    · 粘滞标签栏：选中胶囊前沿先冲、后沿慢半拍跟上并回弹（虫伸缩 stretch）
//    · 下划线标签：下划线贴合文字宽度，同样虫伸缩
//    · 拉伸开关：滑块在移动中拉长，到位后回弹
//    · 待办清单：勾选框从空框变实心，对勾带回弹弹出
//    · 滚轮计数器：每位一列 0–9 上下滚
//    · 橡皮搜索框：聚焦时像橡皮一样弹性展开
//    · 通知堆叠：新通知从上方落下，把旧的推向后层
//    · 在线状态点：在线 / 离开 / 离线
//    · 意图提示：指针慢下来才出提示，已经开着就即时跟随
//  Windows 端可把同一套常量映射成 CSS 变量（--bg / --s1…--s4 / --ln…--ln3 / --tx / --dim / --mu）。
//

import AppKit
import ObjectiveC

// MARK: - 调色与缓动

enum MPDawn {
    /// 当前皮肤是不是 DawnUI
    static var on: Bool { MPSkin.active.kit == .dawn }

    static func hex(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }

    // lib/set-07/kit.css 的令牌
    static let bg = hex(0x0a, 0x0a, 0x0a)
    static let brick = hex(0x11, 0x11, 0x11)
    static let s1 = hex(0x17, 0x17, 0x17)
    static let s2 = hex(0x1d, 0x1d, 0x1d)
    static let s3 = hex(0x25, 0x25, 0x25)
    static let s4 = hex(0x2f, 0x2f, 0x2f)
    static let ln = hex(0x27, 0x27, 0x27)
    static let ln2 = hex(0x34, 0x34, 0x34)
    static let ln3 = hex(0x4a, 0x4a, 0x4a)
    static let mu = hex(0x8a, 0x8a, 0x8a)
    static let dim = hex(0xb0, 0xb0, 0xb0)
    static let tx = hex(0xe8, 0xe8, 0xe8)
    static let hi = hex(0xfa, 0xfa, 0xfa)
    /// 主按钮：底 #ececec + 字 #111，悬停 #fff
    static let pri = hex(0xec, 0xec, 0xec)
    static let priHi = hex(0xff, 0xff, 0xff)
    static let priInk = hex(0x11, 0x11, 0x11)
    /// 聚焦描边 / 唯一强调色
    static let focus = hex(0x9a, 0x9a, 0x9a)
    static let accent = hex(0xfe, 0x4d, 0x00)
    /// 状态色（仪表盘组）
    static let lime = hex(0xd4, 0xff, 0x1c)
    static let amber = hex(0xff, 0xb2, 0x1e)
    static let green = hex(0x22, 0xc5, 0x5e)
    static let red = hex(0xef, 0x44, 0x44)

    /// 勾选框（待办清单）：空框内描边 #8a8a8a，勾上底 #eee
    static let boxRing = hex(0x8a, 0x8a, 0x8a)
    static let boxOn = hex(0xee, 0xee, 0xee)
    /// 开关：轨道 关 #4a4a4a → 开 #e9e9e9；滑块 关 #d0d0d0 → 开 #2b2b2b
    static let trackOff = hex(0x4a, 0x4a, 0x4a)
    static let trackOn = hex(0xe9, 0xe9, 0xe9)
    static let knobOff = hex(0xd0, 0xd0, 0xd0)
    static let knobOn = hex(0x2b, 0x2b, 0x2b)
    /// 页签槽 / 选中胶囊
    static let tabTrack = hex(0x1e, 0x1e, 0x1e)
    static let tabStroke = hex(0x2c, 0x2c, 0x2c)
    static let tabLens = hex(0xf4, 0xf4, 0xf4)

    // 缓动
    static let spring = CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1)
    static let out = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
    static let io = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.2, 1)

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// 两个颜色之间按 t（0…1）过渡
    static func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        let x = a.usingColorSpace(.sRGB) ?? a
        let y = b.usingColorSpace(.sRGB) ?? b
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        x.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        y.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        let u = max(0, min(1, t))
        return NSColor(srgbRed: ar + (br - ar) * u, green: ag + (bg - ag) * u,
                       blue: ab + (bb - ab) * u, alpha: aa + (ba - aa) * u)
    }

    /// 两个颜色是不是同一个（差一点点算同一个）
    static func same(_ a: NSColor?, _ b: NSColor?) -> Bool {
        guard let a, let b else { return false }
        let x = a.usingColorSpace(.sRGB) ?? a
        let y = b.usingColorSpace(.sRGB) ?? b
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        x.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        y.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return abs(ar - br) < 0.02 && abs(ag - bg) < 0.02 && abs(ab - bb) < 0.02 && abs(aa - ba) < 0.02
    }

    /// 小标题（.cap）：大写、小字号、字距拉开
    static func cap(_ s: String, size: CGFloat = 10.5, color: NSColor = MPDawn.mu) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: color, .kern: 0.7
        ])
    }

    /// 仪表盘卡片：近黑渐变 + 内描边（09 组的卡片画法）
    static func tile(_ r: NSRect, radius: CGFloat = 12,
                     top: NSColor = hex(0x18, 0x18, 0x1b), bottom: NSColor = hex(0x11, 0x11, 0x13),
                     stroke: NSColor = hex(0x2a, 0x2a, 0x2e)) {
        let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGradient(colors: [top, bottom])?.draw(in: r, angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        let inner = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5),
                                 xRadius: max(0, radius - 0.5), yRadius: max(0, radius - 0.5))
        stroke.setStroke()
        inner.lineWidth = 1
        inner.stroke()
    }
}

// MARK: - 标记

/// 自己管悬停变色的控件：全局的悬停变色不重复处理（按下回弹照常）
protocol MPDawnOwnHover {}
/// 自己管全部交互的控件（勾选框 / 开关）：按下回弹与悬停变色都不碰
protocol MPDawnSelfManaged {}

// MARK: - 公共时钟与弹簧

protocol MPDawnTickable: AnyObject {
    /// 走一帧；返回 false = 已经停稳，时钟不再管它
    func dawnTick(_ dt: TimeInterval) -> Bool
}

/// 所有弹簧共用一个 120Hz 的时钟；全停了就关掉
final class MPDawnClock {
    static let shared = MPDawnClock()
    private let table = NSHashTable<AnyObject>.weakObjects()
    private var timer: Timer?
    private var last: CFTimeInterval = 0

    func add(_ t: MPDawnTickable) {
        table.add(t)
        guard timer == nil else { return }
        last = CACurrentMediaTime()
        let tm = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    private func step() {
        let now = CACurrentMediaTime()
        let dt = min(1.0 / 30.0, max(0.001, now - last))
        last = now
        var moving = false
        for o in table.allObjects {
            guard let t = o as? MPDawnTickable else { table.remove(o); continue }
            if t.dawnTick(dt) { moving = true } else { table.remove(o) }
        }
        if !moving { timer?.invalidate(); timer = nil }
    }

    /// 自检用：时钟里还有几个在动 / 时钟是否开着
    var activeCount: Int { table.allObjects.count }
    var running: Bool { timer != nil }
}

/// 阻尼弹簧：response = 响应时间（秒），damping = 阻尼比（1 不回弹，越小回弹越多）；可以带着速度改目标
final class MPDawnSpring: MPDawnTickable {
    private(set) var value: CGFloat
    private(set) var target: CGFloat
    private(set) var velocity: CGFloat = 0
    private var response: CGFloat
    private var damping: CGFloat
    private var delay: TimeInterval = 0

    init(_ v: CGFloat, response: CGFloat = 0.5, damping: CGFloat = 0.6) {
        value = v
        target = v
        self.response = response
        self.damping = damping
    }

    var atRest: Bool { abs(value - target) < 0.002 && abs(velocity) < 0.02 }

    func to(_ t: CGFloat, response r: CGFloat? = nil, damping d: CGFloat? = nil, delay: TimeInterval = 0) {
        if let r { response = r }
        if let d { damping = d }
        if MPDawn.reduceMotion { snap(t); return }
        target = t
        self.delay = delay
    }

    func snap(_ t: CGFloat) {
        value = t
        target = t
        velocity = 0
        delay = 0
    }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        if delay > 0 { delay -= dt; return true }
        let w = 2 * CGFloat.pi / max(0.01, response)
        let k = w * w
        let c = 2 * damping * w
        var rest = CGFloat(dt)
        while rest > 0 {
            let h = min(rest, 1.0 / 240.0)
            let a = -k * (value - target) - c * velocity
            velocity += a * h
            value += velocity * h
            rest -= h
        }
        if atRest { value = target; velocity = 0; return false }
        return true
    }
}

/// 虫伸缩（stretch）：一条有左右两沿的东西，前沿先冲（快、不回弹），后沿慢半拍跟上并回弹
final class MPDawnWorm: MPDawnTickable {
    private let left: MPDawnSpring
    private let right: MPDawnSpring
    var minX: CGFloat { min(left.value, right.value) }
    var maxX: CGFloat { max(left.value, right.value) }
    var width: CGFloat { maxX - minX }
    /// 目标位置（左沿）
    var targetMinX: CGFloat { min(left.target, right.target) }
    var atRest: Bool { left.atRest && right.atRest }

    init(x: CGFloat, width: CGFloat) {
        left = MPDawnSpring(x, response: 0.5, damping: 0.55)
        right = MPDawnSpring(x + width, response: 0.5, damping: 0.55)
    }

    func move(to x: CGFloat, width w: CGFloat, animated: Bool) {
        let l = x, r = x + w
        guard animated, !MPDawn.reduceMotion else { left.snap(l); right.snap(r); return }
        if l >= left.target {
            right.to(r, response: 0.28, damping: 1.0)
            left.to(l, response: 0.5, damping: 0.55, delay: 0.08)
        } else {
            left.to(l, response: 0.28, damping: 1.0)
            right.to(r, response: 0.5, damping: 0.55, delay: 0.08)
        }
    }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        let a = left.dawnTick(dt)
        let b = right.dawnTick(dt)
        return a || b
    }
}

/// 虫伸缩画出来的东西：页签的选中胶囊、下划线标签的下划线
final class MPDawnWormView: NSView, MPDawnTickable {
    private let worm: MPDawnWorm
    var color: NSColor = MPDawn.hi { didSet { needsDisplay = true } }
    /// <0 = 胶囊（高度的一半）
    var radius: CGFloat = -1 { didSet { needsDisplay = true } }

    init(x: CGFloat, width: CGFloat) {
        worm = MPDawnWorm(x: x, width: width)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("MPDawnWormView 不支持 xib") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 当前画出来的矩形（自检用）
    var wormRect: NSRect { NSRect(x: worm.minX, y: 0, width: worm.width, height: bounds.height) }
    var settled: Bool { worm.atRest }

    func move(to x: CGFloat, width: CGFloat, animated: Bool) {
        worm.move(to: x, width: width, animated: animated)
        needsDisplay = true
        if animated { MPDawnClock.shared.add(self) }
    }

    func dawnTick(_ dt: TimeInterval) -> Bool { step(dt) }

    /// 走一帧（外面的页签要跟着重画文字时自己调）
    func step(_ dt: TimeInterval) -> Bool {
        let moving = worm.dawnTick(dt)
        needsDisplay = true
        return moving
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = wormRect
        guard r.width > 0.5 else { return }
        let rad = radius < 0 ? r.height / 2 : radius
        color.setFill()
        NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad).fill()
    }
}

// MARK: - 按下回弹与悬停变色（全局）

private var kDawnBaseKey: UInt8 = 0

/// DawnUI 的按钮手感：按下去 scale(.94)，松手回弹；悬停时次要按钮 s3 → s4、主按钮 #ececec → #fff。
/// 用一个本地事件监视器统一处理，不用改每一处按钮的创建代码。
final class MPDawnPress {
    static let shared = MPDawnPress()
    private var down: NSButton?
    private var hover: NSButton?
    private var monitors: [Any] = []
    private(set) var installed = false

    func install() {
        guard !installed else { return }
        installed = true
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in self?.onDown(e); return e })
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] e in self?.onUp(e); return e })
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] e in self?.onMove(e); return e })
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
        guard MPDawn.on, let w = e.window, let cv = w.contentView else { return nil }
        var v: NSView? = cv.hitTest(e.locationInWindow)
        while let cur = v {
            if let b = cur as? NSButton { return eligible(b) ? b : nil }
            v = cur.superview
        }
        return nil
    }

    /// 自检用：某个按钮会不会有按下回弹
    func eligible(_ b: NSButton) -> Bool {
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
        guard MPDawn.on, !MPDawn.reduceMotion, let l = b.layer else { return }
        let to: CGFloat = down ? 0.94 : 1
        let from = (l.presentation()?.value(forKeyPath: "transform.scale") as? NSNumber)?.doubleValue ?? (down ? 1 : 0.94)
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = from
        anim.toValue = to
        anim.duration = down ? 0.12 : 0.32
        anim.timingFunction = down ? MPDawn.out : MPDawn.spring
        l.transform = CATransform3DMakeScale(to, to, 1)
        l.add(anim, forKey: "dawn.press")
    }

    private func baseColor(_ b: NSButton) -> NSColor? {
        if let c = objc_getAssociatedObject(b, &kDawnBaseKey) as? NSColor { return c }
        guard let cg = b.layer?.backgroundColor, let c = NSColor(cgColor: cg) else { return nil }
        objc_setAssociatedObject(b, &kDawnBaseKey, c, .OBJC_ASSOCIATION_RETAIN)
        return c
    }

    private func paint(_ b: NSButton, hover: Bool) {
        guard MPDawn.on, !(b is MPDawnOwnHover), let l = b.layer, b.window != nil else { return }
        guard let base = baseColor(b) else { return }
        if hover {
            // 只有 DawnUI 的次要按钮（s3）与主按钮（#ececec）才变色，别的底色不动
            if MPDawn.same(base, MPDawn.s3) { l.backgroundColor = MPDawn.s4.cgColor }
            else if MPDawn.same(base, MPDawn.pri) { l.backgroundColor = MPDawn.priHi.cgColor }
        } else {
            l.backgroundColor = base.cgColor
        }
    }
}

// MARK: - 勾选框（待办清单：空框 → 实心 + 对勾带回弹弹出）

final class MPDawnCheckBox: NSButton, MPDawnSelfManaged, MPDawnTickable {
    /// 勾选框右边的文字（标题交给这里画）
    var label: String? { didSet { needsDisplay = true } }
    var labelFont = NSFont.systemFont(ofSize: 12.5) { didSet { needsDisplay = true } }
    /// 0 = 空框，1 = 实心 + 对勾
    private let fill = MPDawnSpring(0, response: 0.35, damping: 0.5)

    static let side: CGFloat = 14

    convenience init(label: String? = nil, on: Bool = false) {
        let f = NSFont.systemFont(ofSize: 12.5)
        self.init(frame: NSRect(x: 0, y: 0, width: Self.side + 4 + (label.map { EHDraw.size($0, f).width + 4 } ?? 0),
                                height: 18))
        self.label = label
        setButtonType(.switch)
        isBordered = false
        wantsLayer = true
        focusRingType = .none
        state = on ? .on : .off
        fill.snap(on ? 1 : 0)
    }

    /// 自检用：0…1 的填充进度
    var debugProgress: CGFloat { fill.value }
    var debugTarget: CGFloat { fill.target }

    override var state: NSControl.StateValue {
        didSet { sync() }
    }

    private func sync() {
        let want: CGFloat = state == .on ? 1 : 0
        guard abs(fill.target - want) > 0.01 else { return }
        fill.to(want)
        MPDawnClock.shared.add(self)
    }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        let moving = fill.dawnTick(dt)
        needsDisplay = true
        return moving
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.side + 4 + (label.map { EHDraw.size($0, labelFont).width + 4 } ?? 0), height: 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        sync()
        let side = Self.side
        let box = NSRect(x: 1, y: (bounds.height - side) / 2, width: side, height: side)
        let p = max(0, min(1.25, fill.value))
        let path = NSBezierPath(roundedRect: box, xRadius: 3.5, yRadius: 3.5)
        if p > 0.01 {
            MPDawn.boxOn.withAlphaComponent(min(1, p)).setFill()
            path.fill()
        }
        if p < 0.99 {
            MPDawn.boxRing.withAlphaComponent(1 - p).setStroke()
            let ring = NSBezierPath(roundedRect: box.insetBy(dx: 0.6, dy: 0.6), xRadius: 3, yRadius: 3)
            ring.lineWidth = 1.2
            ring.stroke()
        }
        // 对勾：scale(0) → scale(1)，带一点过冲
        if p > 0.02 {
            let c = NSPoint(x: box.midX, y: box.midY)
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: c.x - 3.2 * p, y: c.y + 0.2 * p))
            tick.line(to: NSPoint(x: c.x - 0.9 * p, y: c.y - 2.4 * p))
            tick.line(to: NSPoint(x: c.x + 3.4 * p, y: c.y + 2.6 * p))
            tick.lineWidth = 1.7
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            MPDawn.priInk.setStroke()
            tick.stroke()
        }
        if let label, !label.isEmpty {
            let sz = EHDraw.size(label, labelFont)
            NSAttributedString(string: label, attributes: EHDraw.attrs(labelFont, MPDawn.tx))
                .draw(at: NSPoint(x: side + 8, y: (bounds.height - sz.height) / 2))
        }
    }
}

// MARK: - 开关（拉伸开关：滑块在移动中拉长，到位后回弹）

final class MPDawnSwitch: NSButton, MPDawnSelfManaged, MPDawnTickable {
    /// 开关右边的文字
    var label: String? { didSet { needsDisplay = true } }
    var labelFont = NSFont.systemFont(ofSize: 12.5) { didSet { needsDisplay = true } }
    static let trackW: CGFloat = 34
    static let trackH: CGFloat = 20
    /// 滑块：关 = 左沿 2、宽 14；开 = 左沿 18、宽 14
    private let worm = MPDawnWorm(x: 2, width: 14)
    /// 0 = 关，1 = 开（跟着滑块的位置算）
    private var mix: CGFloat { max(0, min(1, ((worm.minX + worm.maxX) / 2 - 9) / 16)) }

    convenience init(label: String? = nil, on: Bool = false) {
        let f = NSFont.systemFont(ofSize: 12.5)
        self.init(frame: NSRect(x: 0, y: 0,
                                width: Self.trackW + 8 + (label.map { EHDraw.size($0, f).width + 4 } ?? 0),
                                height: 20))
        self.label = label
        setButtonType(.switch)
        isBordered = false
        wantsLayer = true
        focusRingType = .none
        state = on ? .on : .off
        worm.move(to: on ? 18 : 2, width: 14, animated: false)
    }

    /// 自检用：滑块当前的左沿
    var debugKnobX: CGFloat { worm.minX }
    var debugKnobW: CGFloat { worm.width }
    var settled: Bool { worm.atRest }

    override var state: NSControl.StateValue {
        didSet { sync() }
    }

    private func sync() {
        let want: CGFloat = state == .on ? 18 : 2
        guard abs(worm.targetMinX - want) > 0.01 else { return }
        worm.move(to: want, width: 14, animated: true)
        MPDawnClock.shared.add(self)
    }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        let moving = worm.dawnTick(dt)
        needsDisplay = true
        return moving
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.trackW + 8 + (label.map { EHDraw.size($0, labelFont).width + 4 } ?? 0), height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        sync()
        let tr = NSRect(x: 0, y: (bounds.height - Self.trackH) / 2, width: Self.trackW, height: Self.trackH)
        let m = mix
        MPDawn.mix(MPDawn.trackOff, MPDawn.trackOn, m).setFill()
        NSBezierPath(roundedRect: tr, xRadius: Self.trackH / 2, yRadius: Self.trackH / 2).fill()
        let k = NSRect(x: worm.minX, y: tr.minY + 2, width: worm.width, height: Self.trackH - 4)
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.35)
        sh.shadowBlurRadius = 5
        sh.shadowOffset = NSSize(width: 0, height: -2)
        NSGraphicsContext.saveGraphicsState()
        sh.set()
        MPDawn.mix(MPDawn.knobOff, MPDawn.knobOn, m).setFill()
        NSBezierPath(roundedRect: k, xRadius: k.height / 2, yRadius: k.height / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
        if let label, !label.isEmpty {
            let sz = EHDraw.size(label, labelFont)
            NSAttributedString(string: label, attributes: EHDraw.attrs(labelFont, MPDawn.tx))
                .draw(at: NSPoint(x: Self.trackW + 8, y: (bounds.height - sz.height) / 2))
        }
    }
}

// MARK: - 开关 + 一行字（工具栏上的「合并：开」这类开关）

/// DawnUI 套件下的工具栏开关：拉伸开关在左，字在右。
/// 用法和 MPTapButton 对齐（onTap / setTitle / title），换肤时整块换掉。
final class MPDawnSwitchButton: NSView {
    var onTap: (() -> Void)?
    private let sw = MPDawnSwitch()
    private let text = NSTextField(labelWithString: "")

    var title: String { get { text.stringValue } set { text.stringValue = newValue } }

    init(title: String) {
        super.init(frame: .zero)
        sw.target = self
        sw.action = #selector(fire)
        addSubview(sw)
        text.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        text.textColor = MPDawn.tx
        text.lineBreakMode = .byTruncatingTail
        addSubview(text)
        text.stringValue = title
    }

    required init?(coder: NSCoder) { fatalError() }

    func setTitle(_ s: String) { text.stringValue = s }
    func setOn(_ on: Bool) { sw.state = on ? .on : .off }
    var isOn: Bool { sw.state == .on }

    @objc private func fire() { onTap?() }

    override func layout() {
        super.layout()
        let h = MPDawnSwitch.trackH
        sw.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: MPDawnSwitch.trackW, height: h)
        text.frame = NSRect(x: MPDawnSwitch.trackW + 8, y: (bounds.height - 16) / 2,
                            width: max(20, bounds.width - MPDawnSwitch.trackW - 8), height: 16)
    }
}

// MARK: - 滚轮计数器（每位一列 0–9 上下滚）

final class MPDawnOdometer: NSView, MPDawnTickable {
    var font = NSFont.monospacedDigitSystemFont(ofSize: 24, weight: .bold) { didSet { needsDisplay = true } }
    var color: NSColor = MPDawn.hi { didSet { needsDisplay = true } }
    private(set) var text = ""
    private var cols: [(ch: Character, pos: MPDawnSpring)] = []
    /// 每一行的行距：DawnUI 原版是 24px / 21px ≈ 1.14 倍字号
    private var lineH: CGFloat { ceil(font.pointSize * 1.16) }

    /// 改数字：位数不变时每一位各自滚到新数字；位数变了从右边对齐补位
    func set(_ s: String, animated: Bool = true) {
        text = s
        var next = Array(s)
        while next.count < cols.count { next.insert(" ", at: 0) }
        while cols.count < next.count {
            let ch = next[cols.count]
            cols.insert((ch, MPDawnSpring(Self.digit(ch), response: 0.7, damping: 0.55)), at: 0)
        }
        for i in cols.indices {
            let ch = next[i]
            let d = Self.digit(ch)
            if ch.isNumber {
                if animated && cols[i].ch.isNumber { cols[i].pos.to(d) } else { cols[i].pos.snap(d) }
                if animated { MPDawnClock.shared.add(self) }
            } else {
                cols[i].pos.snap(0)
            }
            cols[i].ch = ch
        }
        needsDisplay = true
    }

    private static func digit(_ c: Character) -> CGFloat { CGFloat(c.wholeNumberValue ?? 0) }

    /// 自检用：每一位当前的位置
    var debugPositions: [CGFloat] { cols.map { $0.pos.value } }
    var debugColumns: String { String(cols.map { $0.ch }) }
    var settled: Bool { cols.allSatisfy { $0.pos.atRest } }

    func dawnTick(_ dt: TimeInterval) -> Bool {
        var moving = false
        for i in cols.indices where cols[i].pos.dawnTick(dt) { moving = true }
        needsDisplay = true
        return moving
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(cols.count) * EHDraw.size("0", font).width, height: lineH)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dw = EHDraw.size("0", font).width
        let h = lineH
        let top = (bounds.height - h) / 2
        var x: CGFloat = 0
        for col in cols {
            let r = NSRect(x: x, y: top, width: dw, height: h)
            if col.ch.isNumber {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: r).addClip()
                for d in 0...9 {
                    let s = "\(d)"
                    let sz = EHDraw.size(s, font)
                    let y = r.minY + (CGFloat(d) - col.pos.value) * h
                    NSAttributedString(string: s, attributes: EHDraw.attrs(font, color))
                        .draw(at: NSPoint(x: r.midX - sz.width / 2, y: y + (h - sz.height) / 2))
                }
                NSGraphicsContext.restoreGraphicsState()
            } else {
                let s = String(col.ch)
                let sz = EHDraw.size(s, font)
                NSAttributedString(string: s, attributes: EHDraw.attrs(font, color))
                    .draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.minY + (h - sz.height) / 2))
            }
            x += dw
        }
    }
}

// MARK: - 进度环（下载进度环 / 字数环）

final class MPDawnRing: NSView {
    /// 0…1
    var fraction: CGFloat = 1 { didSet { needsDisplay = true } }
    var color: NSColor = MPDawn.hi { didSet { needsDisplay = true } }
    var lineWidth: CGFloat = 2 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let c = NSPoint(x: bounds.midX, y: bounds.midY)
        let r = max(1, min(bounds.width, bounds.height) / 2 - lineWidth / 2 - 0.5)
        let track = NSBezierPath()
        track.appendArc(withCenter: c, radius: r, startAngle: 0, endAngle: 360, clockwise: false)
        track.lineWidth = lineWidth
        MPDawn.s4.setStroke()
        track.stroke()
        let f = max(0, min(1, fraction))
        guard f > 0.001 else { return }
        let arc = NSBezierPath()
        arc.appendArc(withCenter: c, radius: r, startAngle: 90, endAngle: 90 - 360 * f, clockwise: true)
        arc.lineWidth = lineWidth
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }
}

// MARK: - 在线状态点（在线 / 离开 / 离线）

final class MPDawnPresence: NSView {
    enum State { case online, away, offline }
    var state: State = .offline { didSet { needsDisplay = true } }
    /// 在线时的呼吸（0…1），由外面按时间给
    var pulse: CGFloat = 0 { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: 12, height: 12) }

    override func draw(_ dirtyRect: NSRect) {
        let c = NSPoint(x: bounds.midX, y: bounds.midY)
        let r = min(bounds.width, bounds.height) / 2 - 1
        switch state {
        case .online:
            let halo = NSBezierPath(ovalIn: NSRect(x: c.x - r - 2, y: c.y - r - 2,
                                                   width: (r + 2) * 2, height: (r + 2) * 2))
            MPDawn.green.withAlphaComponent(0.22 * (1 - pulse)).setFill()
            halo.fill()
            MPDawn.green.setFill()
            NSBezierPath(ovalIn: NSRect(x: c.x - r + 1, y: c.y - r + 1, width: (r - 1) * 2, height: (r - 1) * 2)).fill()
        case .away:
            MPDawn.amber.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - r + 1, y: c.y - r + 1, width: (r - 1) * 2, height: (r - 1) * 2))
            ring.lineWidth = 1.5
            ring.stroke()
            MPDawn.amber.setFill()
            NSBezierPath(ovalIn: NSRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3)).fill()
        case .offline:
            MPDawn.ln3.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - r + 1, y: c.y - r + 1, width: (r - 1) * 2, height: (r - 1) * 2))
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }
}

// MARK: - 意图提示（指针慢下来才出提示；已经开着就即时跟随）

final class MPDawnIntent {
    private var last = NSPoint.zero
    private var lastT: CFTimeInterval = 0
    private var timer: Timer?
    private var armed: (() -> Void)?
    /// 速度阈值（点 / 秒）与要慢多久（秒）
    var speedLimit: CGFloat = 55
    var dwell: TimeInterval = 0.09

    /// 指针进到某个东西上：够慢并停够久才调 show
    func move(to p: NSPoint, show: @escaping () -> Void) {
        let now = CACurrentMediaTime()
        if lastT > 0, now - lastT > 0 {
            let v = hypot(p.x - last.x, p.y - last.y) / CGFloat(now - lastT)
            if v > speedLimit * 6 {
                cancel()   // 甩过去的：不出提示
                last = p; lastT = now
                return
            }
        }
        last = p
        lastT = now
        guard timer == nil else { return }
        armed = show
        let tm = Timer(timeInterval: dwell, repeats: false) { [weak self] _ in
            guard let self, let s = self.armed else { return }
            self.timer = nil
            self.armed = nil
            s()
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        armed = nil
    }

    var pending: Bool { timer != nil }
}

// MARK: - 自检

enum MPDawnSelfTest {
    private static var failed = 0
    private static func check(_ ok: Bool, _ what: String) {
        if ok { print("  ✓ \(what)") } else { failed += 1; print("  ✗ \(what)") }
    }

    /// 等弹簧都停稳（最多等几秒）；返回停稳时是否真的停了
    @discardableResult
    static func settle(_ limit: TimeInterval = 4) -> Bool {
        let end = Date().addingTimeInterval(limit)
        while Date() < end {
            if !MPDawnClock.shared.running { return true }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        return !MPDawnClock.shared.running
    }

    static func run(prefix: String) -> Bool {
        failed = 0
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        MPDawnPress.shared.install()
        let keep = MPSkin.override
        MPSkin.override = MPSTemplate.dawn.id
        defer { MPSkin.override = keep }

        print("DawnUI 皮肤自检")

        // 1) 模板
        let t = MPSkin.active
        check(t.id == "dawn" && t.kit == .dawn && t.isDark, "模板 \(t.name)：id=dawn、套件=dawn、深色")
        check(MPSkin.all.contains { $0.id == "dawn" }, "皮肤菜单里能找到 DawnUI")
        check(MPDawn.on, "MPDawn.on 跟着模板走")
        check(t.panelSolid.alphaComponent == 1 && t.card.alphaComponent == 1, "底板与卡片都是不透明的")
        check(MPDawn.same(MPDawn.mix(MPDawn.s3, MPDawn.pri, 0), MPDawn.s3) && MPDawn.same(MPDawn.mix(MPDawn.s3, MPDawn.pri, 1), MPDawn.pri),
              "颜色过渡两端对得上")
        let s0 = MPDawnSpring(0)
        s0.to(10, response: 0.3, damping: 1)
        var over = false
        for _ in 0..<240 { if s0.dawnTick(1.0 / 120.0) { if s0.value > 10.01 { over = true } } }
        check(abs(s0.value - 10) < 0.01 && !over, "弹簧：临界阻尼不过冲并停稳")

        // 2) 组件都在一块画板上（下面截图看）
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 300))
        root.wantsLayer = true
        root.layer?.backgroundColor = MPDawn.bg.cgColor

        let sec1 = MPDawn.cap("BUTTONS")
        sec1.draw(at: NSPoint(x: 24, y: 262))
        let b1 = MPTapButton(title: "次要按钮")
        b1.frame = NSRect(x: 24, y: 224, width: 96, height: 30)
        root.addSubview(b1)
        let b2 = MPAccentButton(title: "主按钮")
        b2.frame = NSRect(x: 130, y: 224, width: 96, height: 30)
        root.addSubview(b2)
        let b3 = NSButton(title: "原样按钮", target: nil, action: nil)
        b3.frame = NSRect(x: 236, y: 224, width: 96, height: 30)
        MPGlass.pillButton(b3, height: 30)
        root.addSubview(b3)

        let sec2 = MPDawn.cap("CHECK · SWITCH")
        sec2.draw(at: NSPoint(x: 24, y: 190))
        let ck1 = MPDawnCheckBox(label: "待勾选", on: false)
        ck1.frame = NSRect(x: 24, y: 156, width: 100, height: 20)
        root.addSubview(ck1)
        let ck2 = MPDawnCheckBox(label: "已勾选", on: true)
        ck2.frame = NSRect(x: 130, y: 156, width: 100, height: 20)
        root.addSubview(ck2)
        let sw1 = MPDawnSwitch(label: "关", on: false)
        sw1.frame = NSRect(x: 240, y: 156, width: 80, height: 20)
        root.addSubview(sw1)
        let sw2 = MPDawnSwitch(label: "开", on: true)
        sw2.frame = NSRect(x: 330, y: 156, width: 80, height: 20)
        root.addSubview(sw2)
        let pr = MPDawnPresence(frame: NSRect(x: 424, y: 160, width: 12, height: 12))
        pr.state = .online
        root.addSubview(pr)
        let pr2 = MPDawnPresence(frame: NSRect(x: 446, y: 160, width: 12, height: 12))
        pr2.state = .away
        root.addSubview(pr2)
        let pr3 = MPDawnPresence(frame: NSRect(x: 468, y: 160, width: 12, height: 12))
        pr3.state = .offline
        root.addSubview(pr3)

        let sec3 = MPDawn.cap("TABS · FIELD · NUMBERS")
        sec3.draw(at: NSPoint(x: 24, y: 122))
        let tabs = MPModeTabs(labels: ["列表", "看板", "线索"])
        tabs.frame = NSRect(x: 24, y: 80, width: tabs.frame.width, height: 32)
        root.addSubview(tabs)
        let well = MPGlassWell(frame: NSRect(x: 350, y: 80, width: 186, height: 32))
        let fld = NSTextField(string: "")
        fld.placeholderString = "输入框"
        fld.font = MPG.font(12.5)
        well.embed(fld)
        root.addSubview(well)
        let od = MPDawnOdometer(frame: NSRect(x: 24, y: 20, width: 160, height: 34))
        od.set("24:59", animated: false)
        root.addSubview(od)
        let ring = MPDawnRing(frame: NSRect(x: 200, y: 22, width: 30, height: 30))
        ring.fraction = 0.65
        root.addSubview(ring)

        // 3) 按下回弹：只认扁平按钮，勾选框 / 开关不参与
        check(MPDawnPress.shared.eligible(b1) && MPDawnPress.shared.eligible(b2) && MPDawnPress.shared.eligible(b3),
              "按下回弹：次要 / 主 / 原样按钮都参与")
        check(!MPDawnPress.shared.eligible(ck1) && !MPDawnPress.shared.eligible(sw1), "按下回弹：勾选框与开关不参与")
        MPDawnPress.shared.debugPress(b1, down: true)
        let sx = b1.layer?.value(forKeyPath: "transform.scale.x") as? NSNumber
        check(abs((sx?.doubleValue ?? 0) - 0.94) < 0.001, "按下时缩到 0.94")
        MPDawnPress.shared.debugPress(b1, down: false)
        let sx2 = b1.layer?.value(forKeyPath: "transform.scale.x") as? NSNumber
        check(abs((sx2?.doubleValue ?? 0) - 1) < 0.001, "松手回到 1")

        // 4) 勾选框：勾上后填充进度走到 1
        ck1.state = .on
        check(abs(ck1.debugTarget - 1) < 0.01, "勾选框：目标变成实心")
        _ = settle()
        check(abs(ck1.debugProgress - 1) < 0.01, "勾选框：实心 + 对勾画完")
        ck1.state = .off
        _ = settle()
        check(abs(ck1.debugProgress) < 0.01, "勾选框：取消后回到空框")

        // 5) 开关：滑块拉长再回弹到位
        sw1.state = .on
        var maxW: CGFloat = 0
        for _ in 0..<40 {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.016))
            maxW = max(maxW, sw1.debugKnobW)
        }
        _ = settle()
        check(maxW > 14.6, "开关：滑块在移动中拉长（最宽 \(String(format: "%.1f", maxW))）")
        check(abs(sw1.debugKnobX - 18) < 0.01 && abs(sw1.debugKnobW - 14) < 0.01 && sw1.settled, "开关：到位后回弹成圆形")

        // 6) 页签：虫伸缩 —— 前沿先动、后沿跟上
        tabs.setSelected(2)
        var stretched = false
        for _ in 0..<30 {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.016))
            if tabs.debugLensWidth > 56.8 { stretched = true }
        }
        _ = settle()
        check(stretched, "页签：选中胶囊先拉伸")
        check(abs(tabs.debugLensRect.minX - tabs.debugItemRect(2).minX) < 0.5
              && abs(tabs.debugLensRect.width - tabs.debugItemRect(2).width) < 0.5, "页签：胶囊停到目标位置")
        check(tabs.debugSelectedTextDark, "页签：选中项的字是深色（压在浅色胶囊上）")

        // 7) 输入框聚焦描边
        NotificationCenter.default.post(name: NSControl.textDidBeginEditingNotification, object: fld)
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        let focusOn = well.layer?.borderColor.flatMap { NSColor(cgColor: $0) }
        check(MPDawn.same(focusOn, MPDawn.focus), "输入框：聚焦时描边变亮")
        NotificationCenter.default.post(name: NSControl.textDidEndEditingNotification, object: fld)
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        let focusOff = well.layer?.borderColor.flatMap { NSColor(cgColor: $0) }
        check(MPDawn.same(focusOff, MPDawn.ln2), "输入框：失焦后描边恢复")

        // 8) 滚轮计数器
        od.set("24:58")
        _ = settle()
        let pos = od.debugPositions
        check(pos.count == 5 && abs(pos[0] - 2) < 0.01 && abs(pos[1] - 4) < 0.01 && abs(pos[3] - 5) < 0.01
              && abs(pos[4] - 8) < 0.01 && od.settled, "滚轮计数器：每一位滚到新数字")
        od.set("1:05")
        _ = settle()
        check(od.debugColumns == " 1:05", "滚轮计数器：位数变了从右边对齐补位")

        // 9) 意图提示
        let intent = MPDawnIntent()
        var shown = false
        intent.move(to: NSPoint(x: 10, y: 10)) { shown = true }
        check(intent.pending && !shown, "意图提示：刚移上来先不出")
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
        check(shown, "意图提示：停够一会儿才出")
        intent.move(to: NSPoint(x: 400, y: 300)) { shown = true }
        check(!intent.pending, "意图提示：甩过去的不出")
        intent.cancel()

        // 10) 截图
        let win = NSWindow(contentRect: root.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = root
        win.appearance = NSAppearance(named: .darkAqua)
        win.orderFrontRegardless()
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
        if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                try? d.write(to: URL(fileURLWithPath: prefix + "-dawn.png"))
                check(true, "截图：\(prefix)-dawn.png")
            } else { check(false, "截图写盘") }
        } else { check(false, "截图") }
        win.orderOut(nil)

        // 11) 换回别的皮肤后，套件跟着退场
        MPSkin.override = MPSTemplate.glassLight.id
        check(!MPDawn.on, "切回液态玻璃后 MPDawn.on 为假")
        MPSkin.override = MPSTemplate.dawn.id

        print(failed == 0 ? "全部通过" : "有 \(failed) 项没过")
        return failed == 0
    }

    /// 运行时换肤自检：真实使用中在猫的菜单里换皮肤走的就是这条路径
    /// （MPSkin.set → 发 .mpSkinChanged → 宫殿 / 待办卡片 / 结论弹窗 / 快速存待办面板 / 执行设置各自重搭）。
    /// 2026-12-15 14:58 线上崩溃（EXC_BREAKPOINT，栈里是菜单动作 → 通知 → 观察者）就是这条路径。
    static func runSkinSwitch() -> Bool {
        failed = 0
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        func pump(_ sec: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(sec)) }

        print("运行时换肤自检")
        let keep = MPSkin.override
        MPSkin.override = MPSTemplate.glassDark.id
        MindPalace.shared.open()
        pump(0.8)
        check(MindPalace.shared.isOpen, "宫殿开出来了（液态玻璃 · 深色）")
        // 三个浮窗 + 一个独立的看板也搭起来
        FDQuickTodoPanel.shared.debugBuild()
        FDConclusionPanel.shared.debugBuild()
        let board = MPTodoBoard(frame: NSRect(x: 0, y: 0, width: 1320, height: 680))
        board.reload(open: FDIdle.scanClips())
        // 四个页签都过一遍
        for tab in 0...3 {
            MindPalace.shared.selectTab(tab, animated: false)
            pump(0.25)
        }
        for id in [MPSTemplate.dawn.id, MPSTemplate.glassLight.id, MPSTemplate.glassDark.id, MPSTemplate.dawn.id] {
            MPSkin.override = id
            NotificationCenter.default.post(name: .mpSkinChanged, object: nil)
            pump(0.7)
            check(MindPalace.shared.isOpen, "换成「\(MPSkin.active.name)」之后宫殿还开着")
            check(MPDawn.on == (id == MPSTemplate.dawn.id), "套件跟着模板走：\(MPSkin.active.name)")
            for tab in 0...3 {
                MindPalace.shared.selectTab(tab, animated: false)
                pump(0.15)
            }
            check(MindPalace.shared.isOpen, "换肤后四个页签都能切")
        }
        MindPalace.shared.close()
        pump(0.2)
        MPSkin.override = keep
        print(failed == 0 ? "全部通过" : "有 \(failed) 项没过")
        return failed == 0
    }
}
