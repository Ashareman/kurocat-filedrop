//
//  MPHorizon.swift
//  知识库页的 Event Horizon 风格外观：主题 token、自绘列表（侧栏 / 抽屉 / 总览 / 待办 / 时间线共用）、
//  宇宙视图与提示条。
//  豆包（办公模式）· 2026-12-09：新建（知识库 UI 按 Event Horizon 风格原生重画）
//

import AppKit

// MARK: - 主题 token

/// 思维宫殿主题 token。
/// 豆包（办公模式）· 2026-12-11：Event Horizon 的深色 token 整套换成液态玻璃浅色 token（见 MPGlass.swift）。
/// 成员名不变，宫殿里几百处 EHT.xxx 自动跟着换肤。
/// 豆包（办公模式）· 2026-12-17：知识库页加了「看板风」（见 MPDashboard.swift）——
/// 看板风开着时 EHT 走 MPDash 的调色板，关着原样走皮肤；EHT 只有知识库页与客户信息卡片在用，别的页不受影响。
enum EHT {
    static var bg: NSColor { MPDash.on ? MPDash.pill : MPG.pill }      // 浮层 / 节点 / 提示框的底：乳白
    static var bg2: NSColor { MPDash.on ? MPDash.well : MPG.card }     // 次级底：半透明玻璃卡

    // 豆包（办公模式）· 2026-12-17：设计稿皮肤（MPKbKit.swift）里行 / 卡的圆角、悬停底、选中底、强调色
    static var rowRadius: CGFloat { MPDash.studio ? 8 : 3 }
    static var rowInset: CGFloat { MPDash.studio ? 4 : 0 }
    static var rowHover: NSColor { MPDash.studio ? MPDash.cardHi : EHT.green.withAlphaComponent(0.07) }
    static var rowSelected: NSColor { MPDash.studio ? MPStudio.accentSoft : EHT.green.withAlphaComponent(0.10) }
    static var rowAccent: NSColor { MPDash.studio ? MPDash.accent : EHT.green }
    static var boxFill: NSColor { MPDash.studio ? MPDash.cardHi : EHT.bg2 }
    static let side = NSColor.clear            // 侧栏 / 列表底：透明，露出玻璃 / 卡片
    static var line: NSColor { MPDash.on ? MPDash.line : MPG.line }
    static var line2: NSColor { MPDash.on ? MPDash.line2 : MPG.line2 }
    static var green: NSColor { MPDash.on ? MPDash.green : MPG.green }
    static var cyan: NSColor { MPDash.on ? MPDash.cyan : MPG.cyan }
    static var amber: NSColor { MPDash.on ? MPDash.amber : MPG.amber }
    static var red: NSColor { MPDash.on ? MPDash.red : MPG.red }
    static var violet: NSColor { MPDash.on ? MPDash.violet : MPG.violet }
    static var bright: NSColor { MPDash.on ? MPDash.text : MPG.text }
    static var text: NSColor { MPDash.on ? MPDash.text : MPG.text }
    static var text2: NSColor { MPDash.on ? MPDash.text2 : MPG.text2 }
    static var text3: NSColor { MPDash.on ? MPDash.text3 : MPG.text3 }
    static var dim: NSColor { MPDash.on ? MPDash.text3 : MPG.dim }
    static let ink = NSColor.white              // 徽标上的字：白

    static func hex(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }

    /// 正文字体（液态玻璃皮肤用系统比例字体；时钟 / 数字另用等宽数字）
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }

    /// 产品线配色：MCS 青、MTC 绿、MBB 琥珀、AIC 蓝（豆包（办公模式）· 2026-12-09：用户确认 AIC 是单独一条产品线）、其它紫
    static func lineColor(_ line: String) -> NSColor {
        switch line {
        case "MCS": return cyan
        case "MTC": return green
        case "MBB": return amber
        case "AIC": return MPDash.on ? MPDash.accent : MPG.accent
        default:    return violet
        }
    }

    static func lineOrder(_ line: String) -> Int {
        ["MCS", "MTC", "MBB", "AIC", "通用"].firstIndex(of: line) ?? 9
    }
}

// MARK: - 绘制辅助

enum EHDraw {
    static func attrs(_ font: NSFont, _ color: NSColor, _ kern: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if kern != 0 { a[.kern] = kern }
        return a
    }

    static func size(_ s: String, _ font: NSFont, _ kern: CGFloat = 0) -> NSSize {
        NSAttributedString(string: s, attributes: attrs(font, .white, kern)).size()
    }

    /// 超宽就截断加省略号
    static func fit(_ s: String, _ font: NSFont, _ maxW: CGFloat) -> String {
        if maxW <= 8 { return "" }
        if size(s, font).width <= maxW { return s }
        var t = s
        while t.count > 1, size(t + "…", font).width > maxW { t.removeLast() }
        return t + "…"
    }

    static func height(_ s: String, _ font: NSFont, _ width: CGFloat) -> CGFloat {
        ceil(NSAttributedString(string: s, attributes: attrs(font, .white))
            .boundingRect(with: NSSize(width: max(width, 1), height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }

    /// 多行文本（左上角对齐），返回占用高度
    @discardableResult
    static func text(_ s: String, _ font: NSFont, _ color: NSColor,
                     x: CGFloat, y: CGFloat, width: CGFloat, kern: CGFloat = 0) -> CGFloat {
        let a = NSAttributedString(string: s, attributes: attrs(font, color, kern))
        let r = NSRect(x: x, y: y, width: width, height: .greatestFiniteMagnitude)
        a.draw(with: r, options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(a.boundingRect(with: NSSize(width: max(width, 1), height: .greatestFiniteMagnitude),
                                   options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }

    /// 单行文本（不换行）
    static func line(_ s: String, _ font: NSFont, _ color: NSColor, x: CGFloat, y: CGFloat, kern: CGFloat = 0) {
        NSAttributedString(string: s, attributes: attrs(font, color, kern)).draw(at: NSPoint(x: x, y: y))
    }

    /// 小号大写标签
    static func label(_ s: String, x: CGFloat, y: CGFloat, color: NSColor = EHT.text3, size: CGFloat = 10.5) {
        line(s.uppercased(), EHT.mono(size, .medium), color, x: x, y: y, kern: 1.2)
    }

    static func rrect(_ r: NSRect, radius: CGFloat, fill: NSColor? = nil, stroke: NSColor? = nil,
                      lineWidth: CGFloat = 1, dash: [CGFloat]? = nil) {
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        if let fill { fill.setFill(); p.fill() }
        if let stroke {
            stroke.setStroke()
            p.lineWidth = lineWidth
            if let dash { p.setLineDash(dash, count: dash.count, phase: 0) }
            p.stroke()
        }
    }

    /// 径向渐变（圆形裁剪），colors 从中心到外圈
    static func radial(_ rect: NSRect, _ colors: [NSColor], center: NSPoint = .zero) {
        guard let g = NSGradient(colors: colors) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: rect).addClip()
        g.draw(in: rect, relativeCenterPosition: center)
        NSGraphicsContext.restoreGraphicsState()
    }

    static func hline(_ x0: CGFloat, _ x1: CGFloat, _ y: CGFloat, _ color: NSColor) {
        color.setStroke()
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x0, y: y))
        p.line(to: NSPoint(x: x1, y: y))
        p.lineWidth = 1
        p.stroke()
    }

    static func dot(_ c: NSPoint, _ r: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).fill()
    }

    static func ring(_ c: NSPoint, _ r: CGFloat, _ color: NSColor, _ width: CGFloat = 1.5) {
        color.setStroke()
        let p = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        p.lineWidth = width
        p.stroke()
    }

    /// 绕 center 把路径转 angle 弧度。
    /// 注意：AffineTransform 的 rotate / translate 是「后乘」（先做已有的，再做新的），
    /// 所以要写成 先平移到 center → 旋转 → 平移回去。写反了就会绕原点转，环会飞到别处。
    static func rotated(_ path: NSBezierPath, around c: NSPoint, _ angle: CGFloat) {
        var t = AffineTransform(translationByX: c.x, byY: c.y)
        t.rotate(byRadians: angle)
        t.translate(x: -c.x, y: -c.y)
        path.transform(using: t)
    }

    /// 行星图标：圆 + 斜环
    static func planet(_ c: NSPoint, _ r: CGFloat, _ color: NSColor) {
        color.withAlphaComponent(0.16).setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).fill()
        color.setStroke()
        let p = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        p.lineWidth = 1.5
        p.stroke()
        let ringPath = NSBezierPath(ovalIn: NSRect(x: c.x - r * 1.8, y: c.y - r * 0.42, width: r * 3.6, height: r * 0.84))
        rotated(ringPath, around: c, -0.32)
        ringPath.lineWidth = 1
        ringPath.stroke()
    }

    /// 实心胶囊徽标，返回宽度
    @discardableResult
    static func badge(_ s: String, x: CGFloat, y: CGFloat, color: NSColor, font: NSFont) -> CGFloat {
        let w = size(s, font).width + 12
        rrect(NSRect(x: x, y: y, width: w, height: 16), radius: 8, fill: color)
        line(s, font, EHT.ink, x: x + 6, y: y + 1.5)
        return w
    }

    /// 描边小标签，返回宽度
    @discardableResult
    static func chip(_ s: String, x: CGFloat, y: CGFloat, color: NSColor, font: NSFont) -> CGFloat {
        let w = size(s, font).width + 14
        rrect(NSRect(x: x, y: y, width: w, height: 18), radius: 2,
              fill: color.withAlphaComponent(0.06), stroke: color.withAlphaComponent(0.7))
        line(s, font, color, x: x + 7, y: y + 2)
        return w
    }
}

// MARK: - 自绘列表

/// 侧栏、抽屉、总览、待办、时间线共用的自绘列表：按 items 纵向排版，可点条目带悬停高亮。
final class MPListView: NSView {
    struct Col {
        let text: String
        let color: NSColor
        let align: NSTextAlignment
        init(_ text: String, _ color: NSColor = EHT.text, _ align: NSTextAlignment = .left) {
            self.text = text; self.color = color; self.align = align
        }
    }

    enum Item {
        case title(String, String, NSColor?)                // 标题, 副标题, 行星色（nil 不画）
        case chips([(String, NSColor?, Bool, (() -> Void)?)])   // 文字, 颜色, 是否选中, 点击动作
        case button(String, () -> Void)
        case alertHead(String, Int, NSColor)                 // 标题, 条数, 颜色
        case alertRow(String, String, NSColor, (() -> Void)?) // 正文, 来源, 颜色, 点击动作
        case alertEmpty(String)
        case alertEnd
        case section(String, String?)                        // 标题, 右侧小字
        case subhead(String, String?)                        // 小标题（不画分隔线）, 右侧小字
        case field(String, String, Bool, (() -> Void)?)       // 标签, 值, 是否未收集, 点击动作（nil 不可点）
        case req(String, String, (() -> Void)?)              // 主题, 内容, 点击动作
        case comm(String, String, String)                    // 日期, 形式, 要点
        case note(Bool, String, String, (() -> Void)?)       // 强相关?, 标题, 右侧小字, 点击动作
        case hint(String)
        case gap(CGFloat)
        // 侧栏
        case lineGroup(String, Int)                          // 产品线, 客户数
        case customer(Int, String, String, String, Int, Int, Bool, () -> Void)  // 枢纽, 名称, 阶段, 产品线, 篇数, 待办, 选中
        case folder(String, Int, Bool, () -> Void)           // 目录, 篇数, 选中
        // 总览
        case metrics([(String, String, String, NSColor?)])   // 标签, 数值, 小字, 数值颜色
        case tableHead([String], [CGFloat])                  // 列名, 列宽占比
        case tableRow([Col], [CGFloat], () -> Void)
        case bar(String, Int, CGFloat, () -> Void)            // 目录, 篇数, 占比 0…1
        // 待办
        case todoHead(String, String, String, Int, NSColor, () -> Void)  // 名称, 副标题, 产品线, 待办数
        case todoRow(String, String, (() -> Void)?)          // 正文, 来源
        // 时间线
        case axis([(CGFloat, String)])                       // 位置 0…1, 月份
        case lane(String, String, [(CGFloat, Bool, String, (() -> Void)?)])  // 目录, 篇数, (位置, 枢纽?, 标题, 动作)
        // 笔记正文
        case rich(NSAttributedString)
    }

    var items: [Item] = [] { didSet { relayout(); needsDisplay = true } }
    var padX: CGFloat = 14
    var drawsBackground = true
    var backgroundColor = EHT.side
    private(set) var contentHeight: CGFloat = 0
    /// 第 i 个条目的 y 坐标（调试时把抽屉滚到某一节用）
    func itemY(_ i: Int) -> CGFloat { i >= 0 && i < frames.count ? frames[i].y : 0 }

    private var frames: [(y: CGFloat, h: CGFloat)] = []
    private var cards: [(NSRect, NSColor)] = []
    private var hits: [(k: Int, rect: NSRect, action: () -> Void)] = []
    private var hovers: [Int: NSRect] = [:]
    private var chipsStore: [Int: [(rect: NSRect, text: String, color: NSColor, on: Bool, action: (() -> Void)?)]] = [:]
    private var ticks: [Int: [(rect: NSRect, title: String, hub: Bool, action: (() -> Void)?)]] = [:]
    private var hoverItem: Int?
    private var hoverTick: (rect: NSRect, title: String)?
    private var adjusting = false

    static let laneLabelW: CGFloat = 150

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    // MARK: 排版

    private func addHit(_ k: Int, _ y: CGFloat, _ h: CGFloat, hover: Bool = true, _ action: @escaping () -> Void) {
        let r = NSRect(x: 0, y: y, width: bounds.width, height: h)
        hits.append((k, r, action))
        if hover { hovers[k] = r }
    }

    private func relayout() {
        frames.removeAll(); cards.removeAll(); hits.removeAll(); hovers.removeAll()
        chipsStore.removeAll(); ticks.removeAll(); hoverTick = nil
        let w = max(bounds.width - padX * 2, 40)
        var y: CGFloat = 10
        var cardStart: (CGFloat, NSColor)?
        for (k, it) in items.enumerated() {
            var h: CGFloat = 0
            switch it {
            case .title(_, let sub, _):
                h = 26 + EHDraw.height(sub, EHT.mono(10.5), w) + 6
            case .chips(let list):
                var cx: CGFloat = 0, cy: CGFloat = 0
                var rects: [(rect: NSRect, text: String, color: NSColor, on: Bool, action: (() -> Void)?)] = []
                for (s, c, on, act) in list {
                    let cw = EHDraw.size(s, EHT.mono(10.5)).width + 14
                    if cx + cw > w, cx > 0 { cx = 0; cy += 23 }
                    rects.append((rect: NSRect(x: padX + cx, y: y + cy, width: cw, height: 18), text: s,
                                  color: c ?? EHT.text2, on: on, action: act))
                    cx += cw + 5
                }
                chipsStore[k] = rects
                h = cy + 18 + 8
            case .button(_, let action):
                h = 32
                addHit(k, y + 3, 26, action)
            case .alertHead(_, _, let color):
                h = 26
                cardStart = (y, color)
            case .alertRow(let text, let source, _, let action):
                h = EHDraw.height(text, EHT.mono(11.5, .medium), w - 24)
                  + (source.isEmpty ? 0 : EHDraw.height(source, EHT.mono(10), w - 24) + 2) + 9
                if let action { addHit(k, y, h, action) }
            case .alertEmpty(let s):
                h = EHDraw.height(s, EHT.mono(11), w - 24) + 9
            case .alertEnd:
                if let st = cardStart {
                    cards.append((NSRect(x: padX - 8, y: st.0, width: bounds.width - (padX - 8) * 2, height: y + 8 - st.0), st.1))
                }
                cardStart = nil
                h = 8
            case .section:
                h = 32
            case .subhead:
                h = 22
            case .field(_, let v, _, let action):
                h = 15 + EHDraw.height(v, EHT.mono(11.5), w) + 7
                if let action { addHit(k, y, h, action) }
            case .req(let topic, let detail, let action):
                h = EHDraw.height(topic, EHT.mono(11.5, .medium), w) + EHDraw.height(detail, EHT.mono(11), w) + 8
                if let action { addHit(k, y, h, action) }
            case .comm(_, _, let p):
                h = 15 + EHDraw.height(p, EHT.mono(11), w) + 7
            case .note(_, _, _, let action):
                h = 24
                if let action { addHit(k, y, h, action) }
            case .hint(let s):
                h = EHDraw.height(s, EHT.mono(11), w - 20) + 18
            case .gap(let g):
                h = g
            case .lineGroup:
                h = 28
            case .customer(_, _, _, _, _, _, _, let action):
                h = 42
                addHit(k, y, h, action)
            case .folder(_, _, _, let action):
                h = 25
                addHit(k, y, h, action)
            case .metrics:
                h = 70
            case .tableHead:
                h = 24
            case .tableRow(_, _, let action):
                h = 27
                addHit(k, y, h, action)
            case .bar(_, _, _, let action):
                h = 25
                addHit(k, y, h, action)
            case .todoHead(_, _, _, _, _, let action):
                h = 36
                addHit(k, y, h, action)
            case .todoRow(let text, _, let action):
                h = max(24, EHDraw.height(text, EHT.mono(11.5), w - 150)) + 8
                if let action { addHit(k, y, h, action) }
            case .axis:
                h = 22
            case .lane(_, _, let ticks):
                h = 27
                let x0 = padX + Self.laneLabelW, tw = max(w - Self.laneLabelW, 40)
                self.ticks[k] = ticks.map { t in
                    (rect: NSRect(x: x0 + t.0 * tw - 1.5, y: y + 6, width: 3, height: 15), title: t.2, hub: t.1, action: t.3)
                }
            case .rich(let a):
                h = ceil(a.boundingRect(with: NSSize(width: w, height: .greatestFiniteMagnitude),
                                        options: [.usesLineFragmentOrigin]).height) + 10
            }
            frames.append((y, h))
            y += h
        }
        contentHeight = y + 12
        if !adjusting, enclosingScrollView != nil, abs(frame.height - contentHeight) > 0.5 {
            adjusting = true
            setFrameSize(NSSize(width: frame.width, height: contentHeight))
            adjusting = false
        }
    }

    // MARK: 绘制

    override func draw(_ dirtyRect: NSRect) {
        if drawsBackground { backgroundColor.setFill(); bounds.fill() }
        for (r, c) in cards {
            EHDraw.rrect(r, radius: EHT.rowRadius, fill: c.withAlphaComponent(0.07), stroke: c.withAlphaComponent(0.45))
        }
        let x = padX
        let w = max(bounds.width - padX * 2, 40)
        if let k = hoverItem, let r = hovers[k] {
            EHT.rowHover.setFill()
            NSBezierPath(roundedRect: r.insetBy(dx: EHT.rowInset, dy: 0),
                         xRadius: EHT.rowRadius, yRadius: EHT.rowRadius).fill()
        }

        for (k, it) in items.enumerated() {
            guard k < frames.count else { break }
            let (y, h) = frames[k]
            guard y < dirtyRect.maxY, y + h > dirtyRect.minY else { continue }
            switch it {
            case .title(let name, let sub, let icon):
                var nx = x
                if let icon { EHDraw.planet(NSPoint(x: x + 8, y: y + 12), 7, icon); nx = x + 25 }
                EHDraw.line(name, EHT.mono(16, .bold), EHT.bright, x: nx, y: y)
                EHDraw.text(sub, EHT.mono(10.5), EHT.text3, x: x, y: y + 26, width: w)

            case .chips:
                for ch in chipsStore[k] ?? [] {
                    let c = ch.on ? EHT.green : ch.color
                    EHDraw.rrect(ch.rect, radius: MPDash.studio ? 6 : 2,
                                 fill: c.withAlphaComponent(ch.on ? 0.16 : 0.06),
                                 stroke: c.withAlphaComponent(ch.on ? 1 : 0.7))
                    EHDraw.line(ch.text, EHT.mono(10.5, ch.on ? .bold : .regular),
                                ch.on ? EHT.bright : c, x: ch.rect.minX + 7, y: ch.rect.minY + 2)
                }

            case .button(let title, _):
                let r = NSRect(x: x, y: y + 3, width: w, height: 26)
                let hot = hoverItem == k
                EHDraw.rrect(r, radius: EHT.rowRadius, fill: hot ? EHT.rowHover : nil,
                             stroke: hot ? EHT.rowAccent : EHT.line2)
                let f = EHT.mono(11.5)
                EHDraw.line(title, f, hot ? EHT.bright : EHT.text2, x: r.midX - EHDraw.size(title, f).width / 2, y: r.minY + 5)

            case .alertHead(let title, let count, let color):
                EHDraw.line("⚠ " + title, EHT.mono(11.5, .bold), color, x: x + 6, y: y + 6)
                if count > 0 {
                    let f = EHT.mono(11.5, .bold)
                    let s = "\(count)"
                    EHDraw.line(s, f, color, x: x + w - 6 - EHDraw.size(s, f).width, y: y + 6)
                }

            case .alertRow(let text, let source, let color, _):
                EHDraw.line("☐", EHT.mono(11.5), color, x: x + 6, y: y + 2)
                let h1 = EHDraw.text(text, EHT.mono(11.5, .medium), EHT.text, x: x + 24, y: y + 1, width: w - 30)
                if !source.isEmpty {
                    EHDraw.text(source, EHT.mono(10), EHT.text3, x: x + 24, y: y + 1 + h1 + 2, width: w - 30)
                }

            case .alertEmpty(let s):
                EHDraw.text(s, EHT.mono(11), EHT.text2, x: x + 6, y: y, width: w - 12)

            case .alertEnd:
                break

            case .section(let title, let right):
                EHDraw.hline(x, x + w, y + 10, EHT.line)
                EHDraw.line(title, EHT.mono(11, .bold), EHT.green, x: x, y: y + 15, kern: 0.8)
                if let right {
                    let f = EHT.mono(10.5)
                    EHDraw.line(right, f, EHT.text3, x: x + w - EHDraw.size(right, f).width, y: y + 16)
                }

            case .subhead(let title, let right):
                EHDraw.line(title, EHT.mono(11, .bold), EHT.cyan, x: x, y: y + 4)
                if let right {
                    let f = EHT.mono(10.5)
                    EHDraw.line(right, f, EHT.amber, x: x + w - EHDraw.size(right, f).width, y: y + 5)
                }

            case .field(let label, let value, let missing, let action):
                let hot = hoverItem == k
                EHDraw.line(label, EHT.mono(10), EHT.text3, x: x, y: y)
                if missing {
                    // 未收集：虚线框 + 右侧「+ 补充」，点一下弹补录卡片
                    let r = NSRect(x: x - 5, y: y - 2, width: w + 10, height: h - 3)
                    EHDraw.rrect(r, radius: EHT.rowRadius,
                                 fill: hot ? EHT.amber.withAlphaComponent(0.07) : nil,
                                 stroke: hot ? EHT.amber.withAlphaComponent(0.85) : EHT.line2,
                                 dash: [3, 3])
                    EHDraw.line("未收集", EHT.mono(11.5), hot ? EHT.amber : EHT.text3, x: x, y: y + 15)
                    let tag = "+ 补充"
                    let f = EHT.mono(10.5, .medium)
                    EHDraw.line(tag, f, hot ? EHT.bright : EHT.amber.withAlphaComponent(0.8),
                                x: x + w - EHDraw.size(tag, f).width, y: y + 15)
                } else {
                    EHDraw.text(value, EHT.mono(11.5), EHT.text, x: x, y: y + 15, width: w)
                    if action != nil, hot {
                        let tag = "编辑"
                        let f = EHT.mono(10.5)
                        EHDraw.line(tag, f, EHT.text3, x: x + w - EHDraw.size(tag, f).width, y: y + 16)
                    }
                }

            case .req(let topic, let detail, _):
                EHDraw.hline(x, x + w, y, EHT.line.withAlphaComponent(0.6))
                let h1 = EHDraw.text(topic, EHT.mono(11.5, .medium), EHT.text, x: x, y: y + 3, width: w)
                EHDraw.text(detail, EHT.mono(11), EHT.text2, x: x, y: y + 3 + h1, width: w)

            case .comm(let date, let form, let point):
                EHDraw.hline(x, x + w, y, EHT.line.withAlphaComponent(0.6))
                EHDraw.line(date + (form.isEmpty ? "" : " · " + form), EHT.mono(10.5), EHT.cyan, x: x, y: y + 3)
                EHDraw.text(point, EHT.mono(11), EHT.text2, x: x, y: y + 18, width: w)

            case .note(let strong, let title, let tag, _):
                let c = NSPoint(x: x + 4, y: y + 12)
                if strong { EHDraw.dot(c, 3, EHT.green) } else { EHDraw.ring(c, 2.5, EHT.text3, 1) }
                let f = EHT.mono(11.5)
                let tw = EHDraw.size(tag, EHT.mono(10)).width
                EHDraw.line(EHDraw.fit(title, f, w - tw - 26), f, EHT.text2, x: x + 16, y: y + 4)
                EHDraw.line(tag, EHT.mono(10), EHT.text3, x: x + w - tw, y: y + 5)

            case .hint(let s):
                let r = NSRect(x: x, y: y + 2, width: w, height: h - 6)
                EHDraw.rrect(r, radius: EHT.rowRadius, fill: MPDash.studio ? EHT.boxFill : nil,
                             stroke: EHT.line2, dash: [4, 3])
                EHDraw.text(s, EHT.mono(11), EHT.text2, x: x + 10, y: y + 9, width: w - 20)

            case .gap:
                break

            case .lineGroup(let line, let count):
                EHDraw.dot(NSPoint(x: x + 4, y: y + 14), 3.5, EHT.lineColor(line))
                EHDraw.label(line, x: x + 14, y: y + 8, color: EHT.lineColor(line))
                let s = "\(count)", f = EHT.mono(10)
                EHDraw.line(s, f, EHT.text3, x: x + w - EHDraw.size(s, f).width, y: y + 9)

            case .customer(_, let name, let stage, let line, let count, let todos, let selected, _):
                if selected {
                    if MPDash.studio {
                        // 设计稿：圆角行 + 浅蓝底 + 左侧一根圆头蓝条
                        let rr = NSRect(x: EHT.rowInset, y: y + 2, width: max(bounds.width - EHT.rowInset * 2, 0), height: h - 4)
                        EHT.rowSelected.setFill()
                        NSBezierPath(roundedRect: rr, xRadius: EHT.rowRadius, yRadius: EHT.rowRadius).fill()
                        EHT.rowAccent.setFill()
                        NSBezierPath(roundedRect: NSRect(x: rr.minX, y: rr.minY + 6, width: 2.5, height: rr.height - 12),
                                     xRadius: 1.25, yRadius: 1.25).fill()
                    } else {
                        EHT.green.withAlphaComponent(0.10).setFill()
                        NSBezierPath(rect: NSRect(x: 0, y: y, width: bounds.width, height: h)).fill()
                        EHT.green.setFill()
                        NSBezierPath(rect: NSRect(x: 0, y: y, width: 2, height: h)).fill()
                    }
                }
                EHDraw.planet(NSPoint(x: x + 9, y: y + 15), 6, EHT.lineColor(line))
                let f = EHT.mono(12, .bold)
                let nm = EHDraw.fit(name, f, w - 90)
                EHDraw.line(nm, f, EHT.text, x: x + 24, y: y + 6)
                EHDraw.dot(NSPoint(x: x + 24 + EHDraw.size(nm, f).width + 7, y: y + 14), 3,
                           todos > 0 ? EHT.amber : EHT.green)
                EHDraw.line(EHDraw.fit(stage.isEmpty ? "—" : stage, EHT.mono(10.5), w - 90),
                            EHT.mono(10.5), EHT.text3, x: x + 24, y: y + 23)
                let cs = "\(count) 篇", cf = EHT.mono(10.5)
                EHDraw.line(cs, cf, EHT.text3, x: x + w - EHDraw.size(cs, cf).width, y: y + 6)
                if todos > 0 {
                    let bs = "待办 \(todos)", bf = EHT.mono(10, .bold)
                    let bw = EHDraw.size(bs, bf).width + 12
                    EHDraw.badge(bs, x: x + w - bw, y: y + 22, color: EHT.amber, font: bf)
                }

            case .folder(let name, let count, let selected, _):
                if selected {
                    if MPDash.studio {
                        EHT.rowSelected.setFill()
                        NSBezierPath(roundedRect: NSRect(x: EHT.rowInset, y: y + 2, width: max(bounds.width - EHT.rowInset * 2, 0), height: h - 4),
                                     xRadius: EHT.rowRadius, yRadius: EHT.rowRadius).fill()
                    } else {
                        EHT.green.withAlphaComponent(0.10).setFill()
                        NSBezierPath(rect: NSRect(x: 0, y: y, width: bounds.width, height: h)).fill()
                    }
                }
                EHDraw.line(EHDraw.fit(name, EHT.mono(11.5), w - 40), EHT.mono(11.5),
                            selected ? EHT.bright : EHT.text2, x: x, y: y + 4)
                let cs = "\(count)", cf = EHT.mono(10.5)
                EHDraw.line(cs, cf, EHT.text3, x: x + w - EHDraw.size(cs, cf).width, y: y + 5)

            case .metrics(let list):
                let n = max(list.count, 1), gap: CGFloat = 10
                let cw = (w - gap * CGFloat(n - 1)) / CGFloat(n)
                for (i, m) in list.enumerated() {
                    let r = NSRect(x: x + CGFloat(i) * (cw + gap), y: y, width: cw, height: h - 6)
                    EHDraw.rrect(r, radius: EHT.rowRadius, fill: EHT.boxFill, stroke: EHT.line)
                    EHDraw.label(m.0, x: r.minX + 12, y: r.minY + 9)
                    EHDraw.line(m.1, EHT.mono(21, .bold), m.3 ?? EHT.bright, x: r.minX + 12, y: r.minY + 22)
                    EHDraw.line(EHDraw.fit(m.2, EHT.mono(10.5), cw - 22), EHT.mono(10.5), EHT.text3, x: r.minX + 12, y: r.minY + 48)
                }

            case .tableHead(let cols, let fr):
                var cx = x
                for (i, s) in cols.enumerated() {
                    let cwid = w * (i < fr.count ? fr[i] : 0.1)
                    if i == cols.count - 1 { EHDraw.label(s, x: x + w - EHDraw.size(s.uppercased(), EHT.mono(10.5, .medium), 1.2).width, y: y + 6) }
                    else { EHDraw.label(s, x: cx + 8, y: y + 6) }
                    cx += cwid
                }
                EHDraw.hline(x, x + w, y + h - 1, EHT.line)

            case .tableRow(let cols, let fr, _):
                var cx = x
                let f = EHT.mono(11.5)
                for (i, c) in cols.enumerated() {
                    let cwid = w * (i < fr.count ? fr[i] : 0.1)
                    let avail = cwid - 16
                    let s = EHDraw.fit(c.text, f, avail)
                    if c.align == .right || i == cols.count - 1 {
                        EHDraw.line(s, f, c.color, x: cx + cwid - 8 - EHDraw.size(s, f).width, y: y + 5)
                    } else {
                        EHDraw.line(s, f, c.color, x: cx + 8, y: y + 5)
                    }
                    cx += cwid
                }
                EHDraw.hline(x, x + w, y + h - 1, EHT.line.withAlphaComponent(0.6))

            case .bar(let name, let count, let frac, _):
                EHDraw.line(EHDraw.fit(name, EHT.mono(11.5), w * 0.42), EHT.mono(11.5), EHT.text2, x: x + 8, y: y + 4)
                let cs = "\(count)", cf = EHT.mono(11.5)
                EHDraw.line(cs, cf, EHT.text, x: x + w * 0.42 + 8 + 40 - EHDraw.size(cs, cf).width, y: y + 4)
                let bx = x + w * 0.42 + 60, bw = w - (w * 0.42 + 60)
                // 豆包（办公模式）· 2026-12-17：看板风下轨道用浅灰绿槽，不再是 Event Horizon 的深色槽
                (MPDash.on ? MPDash.well : NSColor(red: 0.047, green: 0.122, blue: 0.090, alpha: 1)).setFill()
                NSBezierPath(rect: NSRect(x: bx, y: y + 9, width: bw, height: 6)).fill()
                EHT.green.setFill()
                NSBezierPath(rect: NSRect(x: bx, y: y + 9, width: max(bw * frac, 2), height: 6)).fill()

            case .todoHead(let name, let sub, let line, let todos, _, _):
                EHDraw.rrect(NSRect(x: x, y: y + 3, width: w, height: h - 6), radius: EHT.rowRadius, fill: EHT.boxFill, stroke: EHT.line)
                EHDraw.planet(NSPoint(x: x + 16, y: y + h / 2), 6, EHT.lineColor(line))
                EHDraw.line(name, EHT.mono(12, .bold), EHT.bright, x: x + 32, y: y + 10)
                let f = EHT.mono(10.5)
                let s = EHDraw.fit(sub, f, w - 32 - EHDraw.size(name, EHT.mono(12, .bold)).width - 80)
                EHDraw.line(s, f, EHT.text3, x: x + 32 + EHDraw.size(name, EHT.mono(12, .bold)).width + 10, y: y + 12)
                if todos > 0 {
                    let bs = "\(todos)", bf = EHT.mono(10, .bold)
                    EHDraw.badge(bs, x: x + w - EHDraw.size(bs, bf).width - 24, y: y + h / 2 - 8, color: EHT.amber, font: bf)
                }

            case .todoRow(let text, let source, _):
                EHDraw.hline(x + 8, x + w - 8, y, EHT.line.withAlphaComponent(0.6))
                EHDraw.line("☐", EHT.mono(11.5), EHT.amber, x: x + 8, y: y + 5)
                let f = EHT.mono(11.5)
                EHDraw.text(text, f, EHT.text, x: x + 28, y: y + 4, width: w - 190)
                let sf = EHT.mono(10)
                let s = EHDraw.fit(source, sf, 150)
                EHDraw.line(s, sf, EHT.text3, x: x + w - 8 - EHDraw.size(s, sf).width, y: y + 6)

            case .axis(let ticks):
                let x0 = x + Self.laneLabelW, tw = max(w - Self.laneLabelW, 40)
                EHDraw.hline(x0, x + w, y + h - 1, EHT.line)
                let f = EHT.mono(10)
                for t in ticks {
                    let s = t.1
                    EHDraw.line(s, f, EHT.text3, x: x0 + t.0 * tw - EHDraw.size(s, f).width / 2, y: y + 4)
                }

            case .lane(let name, let count, _):
                let f = EHT.mono(11)
                EHDraw.line(EHDraw.fit(name, f, Self.laneLabelW - 40), f, EHT.text2, x: x, y: y + 6)
                let cf = EHT.mono(10)
                EHDraw.line(count, cf, EHT.text3, x: x + Self.laneLabelW - 34, y: y + 7)
                EHDraw.hline(x, x + w, y + h - 1, EHT.line.withAlphaComponent(0.6))
                for t in ticks[k] ?? [] {
                    let r = t.rect
                    let hot = hoverTick?.rect == r
                    (hot ? EHT.bright : (t.hub ? EHT.amber : EHT.green)).withAlphaComponent(hot ? 1 : 0.9).setFill()
                    NSBezierPath(roundedRect: r, xRadius: 1, yRadius: 1).fill()
                }

            case .rich(let a):
                a.draw(with: NSRect(x: x, y: y + 4, width: w, height: .greatestFiniteMagnitude),
                       options: [.usesLineFragmentOrigin])
            }
        }

        if let t = hoverTick {
            let f = EHT.mono(10.5)
            let s = EHDraw.fit(t.title, f, 320)
            let tw = EHDraw.size(s, f).width + 14
            let bx = min(max(t.rect.midX - tw / 2, 4), bounds.width - tw - 4)
            let r = NSRect(x: bx, y: t.rect.minY - 24, width: tw, height: 20)
            EHDraw.rrect(r, radius: 2, fill: EHT.bg, stroke: EHT.line2)
            EHDraw.line(s, f, EHT.bright, x: r.minX + 7, y: r.minY + 3)
        }
    }

    // MARK: 交互

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for (_, list) in chipsStore {
            if let ch = list.first(where: { $0.rect.contains(p) }), let a = ch.action { a(); return }
        }
        for (_, list) in ticks {
            if let t = list.first(where: { $0.rect.insetBy(dx: -3, dy: -3).contains(p) }), let a = t.action { a(); return }
        }
        for hit in hits where hit.rect.contains(p) { hit.action(); return }
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let k = hits.first(where: { $0.rect.contains(p) })?.k
        var tick: (NSRect, String)?
        for (_, list) in ticks {
            if let t = list.first(where: { $0.rect.insetBy(dx: -3, dy: -3).contains(p) }) { tick = (t.rect, t.title); break }
        }
        if k != hoverItem || tick?.1 != hoverTick?.title {
            hoverItem = k
            hoverTick = tick.map { (rect: $0.0, title: $0.1) }
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverItem != nil || hoverTick != nil { hoverItem = nil; hoverTick = nil; needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
}

// MARK: - 提示条

/// 通知堆叠里的一条（豆包（办公模式）· 2026-12-15）
private final class MPToastItem {
    let box: NSView
    var timer: Timer?
    init(box: NSView) { self.box = box }
}

final class MPToast {
    private let box = NSView()
    private let label = NSTextField(labelWithString: "")
    private var timer: Timer?
    /// 豆包（办公模式）· 2026-12-15：DawnUI 的通知堆叠 —— 每条提示各占一格，旧的上移
    private var stack: [MPToastItem] = []
    private weak var host: NSView?

    init(host: NSView) {
        self.host = host
        box.wantsLayer = true
        box.layer?.backgroundColor = MPK.pill.cgColor
        box.layer?.borderWidth = 1
        box.layer?.borderColor = MPK.hair.cgColor
        box.layer?.cornerRadius = 15
        box.layer?.shadowColor = NSColor.black.cgColor
        box.layer?.shadowOpacity = 0.14
        box.layer?.shadowOffset = NSSize(width: 0, height: -4)
        box.layer?.shadowRadius = 14
        box.isHidden = true
        label.font = EHT.mono(11.5)
        label.textColor = EHT.bright
        label.alignment = .center
        box.addSubview(label)
        host.addSubview(box)
    }

    func show(_ text: String) {
        if MPK.dawn { showStacked(text); return }
        label.stringValue = text
        label.sizeToFit()
        let w = label.frame.width + 28, h: CGFloat = 30
        box.frame = NSRect(x: 0, y: 0, width: w, height: h)
        label.frame = NSRect(x: 14, y: 7, width: label.frame.width, height: 16)
        guard let host = box.superview else { return }
        box.frame.origin = NSPoint(x: host.bounds.midX - w / 2, y: 44)
        box.isHidden = false
        box.alphaValue = 1
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.4, repeats: false) { [weak self] _ in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                self?.box.animator().alphaValue = 0
            } completionHandler: { self?.box.isHidden = true }
        }
    }

    /// DawnUI 的通知堆叠：新的一条从下面滑上来，旧的上移并淡一点；最多留 3 条
    private func showStacked(_ text: String) {
        guard let host else { return }
        let label = NSTextField(labelWithString: text)
        label.font = EHT.mono(11.5)
        label.textColor = MPDawn.tx
        label.alignment = .center
        label.sizeToFit()
        let w = label.frame.width + 28, h: CGFloat = 32
        let box = NSView(frame: NSRect(x: host.bounds.midX - w / 2, y: 20, width: w, height: h))
        box.wantsLayer = true
        box.layer?.backgroundColor = MPDawn.s2.cgColor
        box.layer?.borderWidth = 1
        box.layer?.borderColor = MPDawn.ln3.cgColor
        box.layer?.cornerRadius = 10
        box.alphaValue = 0
        box.addSubview(label)
        label.frame = NSRect(x: 14, y: (h - 16) / 2, width: label.frame.width, height: 16)
        host.addSubview(box)
        let item = MPToastItem(box: box)
        stack.append(item)
        while stack.count > 3 { let old = stack.removeFirst(); old.timer?.invalidate(); old.box.removeFromSuperview() }
        restack(animated: true)
        item.timer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak self] _ in
            self?.dismiss(item)
        }
    }

    private func dismiss(_ item: MPToastItem) {
        guard let i = stack.firstIndex(where: { $0 === item }) else { return }
        stack.remove(at: i)
        item.timer?.invalidate()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.3
            ctx.timingFunction = MPDawn.out
            item.box.animator().alphaValue = 0
        } completionHandler: { item.box.removeFromSuperview() }
        restack(animated: true)
    }

    /// 重新排位：最新的在最下面贴着 44pt，越旧越往上、越淡
    private func restack(animated: Bool) {
        guard let host, !stack.isEmpty else { return }
        let n = stack.count
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? 0.42 : 0
            ctx.timingFunction = MPDawn.spring
            for (i, it) in stack.enumerated() {
                let age = n - 1 - i
                it.box.animator().frame.origin = NSPoint(x: host.bounds.midX - it.box.frame.width / 2,
                                                         y: 44 + CGFloat(age) * 38)
                it.box.animator().alphaValue = max(0.45, 1 - 0.25 * CGFloat(age))
            }
        }
    }
}

// MARK: - 宇宙视图

/// 黑洞 = 知识库，行星 = 客户项目，行星外的小行星带 = 该客户的笔记，琥珀脉冲 = 有待办。
final class MPUniverseView: NSView {
    var onPick: ((Int) -> Void)?
    var selectedHub: Int? { didSet { needsDisplay = true } }

    private var stars: [(x: CGFloat, y: CGFloat, r: CGFloat, p: CGFloat, s: CGFloat)] = []
    private var planets: [(hub: Int, x: CGFloat, y: CGFloat, r: CGFloat, key: String, sub: String, color: NSColor, todos: Int, members: Int)] = []
    private var phase: CGFloat = 0
    private var timer: Timer?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else if !isHidden { start() }
    }
    override func viewDidHide() { super.viewDidHide(); stop() }
    override func viewDidUnhide() { super.viewDidUnhide(); start() }

    private func start() {
        guard timer == nil, window != nil else { return }
        timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.phase += 1.0 / 30.0
            self.needsDisplay = true
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        // 液态玻璃：星空是玻璃上嵌的一块深色卡（LiquidGlass 的深色材质 #20232b），外面一圈留玻璃
        let uText = NSColor(white: 1, alpha: 0.92), uText2 = NSColor(white: 1, alpha: 0.62), uText3 = NSColor(white: 1, alpha: 0.42)
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 14, dy: 14), xRadius: 24, yRadius: 24)
        EHT.hex(0x20, 0x23, 0x2b).withAlphaComponent(0.94).setFill()
        card.fill()
        NSGraphicsContext.saveGraphicsState()
        card.addClip()   // 卡片外一律不画
        if stars.isEmpty {
            stars = (0..<520).map { _ in
                (x: CGFloat.random(in: 0...1), y: CGFloat.random(in: 0...1),
                 r: CGFloat.random(in: 0.3...1.4), p: CGFloat.random(in: 0...6.28), s: CGFloat.random(in: 0.4...2.0))
            }
        }
        let T = phase
        for s in stars {
            let a = 0.32 + 0.42 * sin(T * s.s + s.p)
            NSColor(red: 0.84, green: 0.92, blue: 1.0, alpha: a).setFill()
            NSBezierPath(rect: NSRect(x: s.x * bounds.width, y: s.y * bounds.height, width: s.r, height: s.r)).fill()
        }

        let cx = bounds.midX, cy = bounds.height * 0.47
        let R = min(max(min(bounds.width, bounds.height) * 0.05, 22), 46)

        // 黑洞辉光
        EHDraw.radial(NSRect(x: cx - R * 4.2, y: cy - R * 4.2, width: R * 8.4, height: R * 8.4),
                      [NSColor(red: 1, green: 0.69, blue: 0.33, alpha: 0.5),
                       NSColor(red: 1, green: 0.47, blue: 0.16, alpha: 0.16),
                       NSColor(red: 1, green: 0.47, blue: 0.16, alpha: 0)])

        // 轨道 + 行星位置
        let ci = MPCustomerIndex.shared
        let list = ci.customers
        let span = min(bounds.width * 0.44, bounds.height * 0.72)
        planets.removeAll()
        for (k, c) in list.enumerated() {
            let orbit = R * 2.4 + span * (CGFloat(k) + 0.5) / CGFloat(max(list.count, 1))
            let a = CGFloat(k) * (CGFloat.pi * 2 / CGFloat(max(list.count, 1))) * 0.9 + 0.6 + T * (0.045 - CGFloat(k) * 0.004)
            NSColor(red: 0.47, green: 0.78, blue: 1.0, alpha: 0.10).setStroke()
            let o = NSBezierPath(ovalIn: NSRect(x: cx - orbit, y: cy - orbit * 0.56, width: orbit * 2, height: orbit * 1.12))
            o.lineWidth = 1
            o.stroke()
            let m = c.strong.count + c.mentions.count
            planets.append((hub: c.hub, x: cx + cos(a) * orbit, y: cy + sin(a) * orbit * 0.56,
                            r: 9 + min(12, CGFloat(m) * 0.45), key: c.key,
                            sub: "\(c.line) · \(m) 篇 · 待办 \(c.todos.count)",
                            color: EHT.lineColor(c.line), todos: c.todos.count, members: m))
        }

        // 吸积盘
        for k in 0..<8 {
            let sh = 0.5 + 0.5 * sin(T * 1.7 + CGFloat(k) * 0.8)
            let rx = R * (1.32 + CGFloat(k) * 0.12), ry = R * (0.40 + CGFloat(k) * 0.032)
            let p = NSBezierPath(ovalIn: NSRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
            EHDraw.rotated(p, around: NSPoint(x: cx, y: cy), -0.38)
            NSColor(red: 1, green: (140 + CGFloat(k) * 12 + sh * 20) / 255, blue: (46 + CGFloat(k) * 9) / 255,
                     alpha: 0.6 - CGFloat(k) * 0.06).setStroke()
            p.lineWidth = 2.4
            p.stroke()
        }
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: cx - R, y: cy - R, width: R * 2, height: R * 2)).fill()
        EHDraw.ring(NSPoint(x: cx, y: cy), R, NSColor(red: 1, green: 0.85, blue: 0.59, alpha: 0.95), 1.6)
        let f = EHT.mono(11, .bold)
        let s = "知识库"
        EHDraw.line(s, f, NSColor(red: 1, green: 0.84, blue: 0.59, alpha: 0.9), x: cx - EHDraw.size(s, f).width / 2, y: cy + R + 8)

        for p in planets {
            // 小行星带
            let m = min(80, p.members)
            for q in 0..<m {
                let aa = CGFloat(q) * 2.399 + T * 0.22 + CGFloat(p.hub)
                let rr = p.r * 1.9 + CGFloat(q % 9) * p.r * 0.3
                NSColor(red: 0.93, green: 0.96, blue: 1.0, alpha: 0.85).setFill()
                NSBezierPath(rect: NSRect(x: p.x + cos(aa) * rr, y: p.y + sin(aa) * rr * 0.62, width: 1.3, height: 1.3)).fill()
            }
            EHDraw.radial(NSRect(x: p.x - p.r, y: p.y - p.r, width: p.r * 2, height: p.r * 2),
                          [.white, p.color, EHT.hex(0x07, 0x13, 0x0e)], center: NSPoint(x: -0.35, y: -0.35))
            EHDraw.ring(NSPoint(x: p.x, y: p.y), p.r, p.color.withAlphaComponent(0.55), 1)
            let ringPath = NSBezierPath(ovalIn: NSRect(x: p.x - p.r * 1.75, y: p.y - p.r * 0.5, width: p.r * 3.5, height: p.r))
            EHDraw.rotated(ringPath, around: NSPoint(x: p.x, y: p.y), -0.35)
            p.color.setStroke()
            ringPath.lineWidth = 1.2
            ringPath.stroke()
            if p.todos > 0 {
                let ph = (T * 0.7 + CGFloat(p.hub) * 0.3).truncatingRemainder(dividingBy: 1)
                EHDraw.ring(NSPoint(x: p.x, y: p.y), p.r + ph * p.r * 1.7,
                            EHT.amber.withAlphaComponent((1 - ph) * 0.85), 1.5)
            }
            if selectedHub == p.hub {
                let sel = NSBezierPath(ovalIn: NSRect(x: p.x - p.r - 7, y: p.y - p.r - 7, width: p.r * 2 + 14, height: p.r * 2 + 14))
                sel.setLineDash([3, 3], count: 2, phase: 0)
                uText.setStroke()
                sel.lineWidth = 1.5
                sel.stroke()
            }
            let kf = EHT.mono(12, .bold)
            EHDraw.line(p.key, kf, uText, x: p.x - EHDraw.size(p.key, kf).width / 2, y: p.y + p.r + 14)
            let sf = EHT.mono(10)
            EHDraw.line(p.sub, sf, uText2, x: p.x - EHDraw.size(p.sub, sf).width / 2, y: p.y + p.r + 30)
        }

        // 图例
        var lx: CGFloat = 14
        let ly = bounds.maxY - 24
        for (text, col, dashed) in [("黑洞 = 知识库", NSColor(red: 1, green: 0.71, blue: 0.37, alpha: 1), false),
                                    ("行星 = 客户项目", EHT.cyan, false),
                                    ("小行星带 = 该客户的笔记", uText2, true),
                                    ("琥珀脉冲 = 有待办", EHT.amber, false)] {
            EHDraw.ring(NSPoint(x: lx + 5, y: ly + 7), 4, col, 1.4)
            _ = dashed
            EHDraw.line(text, EHT.mono(10.5), uText3, x: lx + 14, y: ly)
            lx += 14 + EHDraw.size(text, EHT.mono(10.5)).width + 16
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for pl in planets where hypot(p.x - pl.x, p.y - pl.y) < pl.r + 8 {
            onPick?(pl.hub)
            return
        }
    }
}
