//
//  MPDashboard.swift
//  KuroCat
//
//  豆包（办公模式）· 2026-12-17：新建 —— 思维宫殿「知识库」页的看板风。
//
//  做法来自抖音「西瓜同学🍉」《从高级审美到交互，教你用AI做好Dashboard》
//  （视频画面在本机拿不到，按旁白描述实现）：
//    · 左上最大的百分比一眼看到进度；视线往下是近 7 天的柱状图，数字和图放在同一列
//    · 中间留给内容；右边单独放日期和详情；几个区域宽窄不同，卡片之间靠留白分开
//    · 浅色用低饱和的灰绿色打底，亮绿色只留给选中的柱子；右侧面板从紫色过渡到蓝绿
//    · 鼠标点在柱子上，日期和数值就在原地出现；详情面板是推开主区，不是盖住
//    · 点月亮切深色：底色变深、文字变亮，选中柱仍是浅绿，柱顶读数换成浅底深字
//
//  只换知识库页：EHT / MPK 这两套 token 只有知识库页和客户信息卡片在用，别的页与猫不受影响。
//  不依赖 macOS 专有机制（不用 Finder 标签、不用系统材质），Windows 端把同一套常量映射成颜色变量即可。
//

import AppKit

// MARK: - 调色板

enum MPDash {
    static let onKey = "kb.dash.on"
    static let darkKey = "kb.dash.dark"

    /// 知识库页用不用「卡片式」外壳：设计稿 / 看板都是 true，关掉就回到跟随皮肤的样子。
    /// （2026-12-17 改成三套风格之后，开关本身挪到 MPKbStyle；这里只留一个出口，别的代码不用动。）
    static var on: Bool {
        get { MPKbStyle.current != .skin }
        set { MPKbStyle.current = newValue ? .dash : .skin }
    }

    /// 当前是不是「设计稿」这套（MPKbKit.swift）
    static var studio: Bool { MPKbStyle.current == .studio }

    /// 看板风的深色。没人手动切过就跟着皮肤模板的深浅；点过月亮之后以用户的选择为准
    static var dark: Bool {
        get { UserDefaults.standard.object(forKey: darkKey) as? Bool ?? MPSkin.active.isDark }
        set { UserDefaults.standard.set(newValue, forKey: darkKey) }
    }

    static func hex(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }

    // 文案
    static var text: NSColor { dark ? hex(0xEC, 0xF2, 0xEE) : hex(0x1A, 0x23, 0x1F) }
    static var text2: NSColor { dark ? hex(0xB4, 0xC2, 0xBA) : hex(0x4B, 0x58, 0x52) }
    static var text3: NSColor { dark ? hex(0x7F, 0x8F, 0x87) : hex(0x7B, 0x89, 0x82) }

    // 面：低饱和灰绿打底，卡片是实心白 / 实心深色
    static var base: NSColor { dark ? hex(0x0F, 0x15, 0x12) : hex(0xEE, 0xF1, 0xEC) }
    static var card: NSColor { dark ? hex(0x18, 0x20, 0x1C) : hex(0xFF, 0xFF, 0xFF) }
    static var cardHi: NSColor { dark ? hex(0x1E, 0x29, 0x24) : hex(0xF7, 0xF9, 0xF6) }
    static var pill: NSColor { dark ? hex(0x26, 0x33, 0x2D) : hex(0xFF, 0xFF, 0xFF) }
    static var well: NSColor { dark ? hex(0x1F, 0x29, 0x24) : hex(0xE9, 0xED, 0xE7) }
    static var hair: NSColor { dark ? hex(0x2A, 0x36, 0x30) : hex(0xE3, 0xE8, 0xE1) }
    static var line: NSColor { dark ? hex(0x25, 0x30, 0x2A) : hex(0xE8, 0xEC, 0xE6) }
    static var line2: NSColor { dark ? hex(0x33, 0x41, 0x3A) : hex(0xD6, 0xDE, 0xD5) }

    // 强调色（浅底可读）
    static var accent: NSColor { dark ? hex(0x6E, 0xA0, 0xFF) : hex(0x2F, 0x6F, 0xED) }
    static var green: NSColor { dark ? hex(0x3D, 0xD6, 0x84) : hex(0x16, 0xA3, 0x4A) }
    static var cyan: NSColor { dark ? hex(0x4C, 0xC2, 0xE0) : hex(0x0E, 0x8A, 0xA8) }
    static var amber: NSColor { dark ? hex(0xF2, 0xB4, 0x4C) : hex(0xB9, 0x79, 0x0B) }
    static var red: NSColor { dark ? hex(0xF0, 0x6A, 0x6A) : hex(0xD1, 0x3B, 0x3B) }
    static var violet: NSColor { dark ? hex(0xA9, 0x93, 0xF5) : hex(0x6D, 0x55, 0xD8) }

    /// 亮绿：只留给选中的柱子（深色下也用它）
    static var lime: NSColor { hex(0x22, 0xC5, 0x5E) }
    static var limeInk: NSColor { hex(0x06, 0x1A, 0x0E) }
    static var barIdle: NSColor { dark ? hex(0x2C, 0x3A, 0x33) : hex(0xD3, 0xDC, 0xD3) }

    // 右侧面板：紫 → 蓝绿
    static var gradTop: NSColor { dark ? hex(0x4B, 0x3F, 0xA8) : hex(0x6C, 0x5C, 0xE0) }
    static var gradBottom: NSColor { dark ? hex(0x0F, 0x6F, 0x66) : hex(0x1F, 0xB5, 0xA6) }
    static var panelInk: NSColor { NSColor.white }
    static var panelInk2: NSColor { NSColor(white: 1, alpha: 0.78) }

    // 柱顶读数：浅色模式深底浅字，深色模式浅底深字
    static var tipFill: NSColor { dark ? hex(0xEC, 0xF2, 0xEE) : hex(0x1A, 0x23, 0x1F) }
    static var tipInk: NSColor { dark ? hex(0x10, 0x18, 0x14) : NSColor.white }

    static let rCard: CGFloat = 18
    static let gap: CGFloat = 16

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}

// MARK: - 知识库页的色板出口

/// 知识库页（及检索视图、客户信息卡片）用的色板：看板风开着走 MPDash，关着原样走皮肤（MPG / MPDawn）。
enum MPK {
    static var text: NSColor { MPDash.on ? MPDash.text : MPG.text }
    static var text2: NSColor { MPDash.on ? MPDash.text2 : MPG.text2 }
    static var text3: NSColor { MPDash.on ? MPDash.text3 : MPG.text3 }
    static var dim: NSColor { MPDash.on ? MPDash.text3 : MPG.dim }
    static var card: NSColor { MPDash.on ? MPDash.card : MPG.card }
    static var cardHi: NSColor { MPDash.on ? MPDash.cardHi : MPG.cardHi }
    static var pill: NSColor { MPDash.on ? MPDash.pill : MPG.pill }
    static var well: NSColor { MPDash.on ? MPDash.well : MPG.well }
    static var field: NSColor { MPDash.on ? MPDash.well : MPG.field }
    static var hair: NSColor { MPDash.on ? MPDash.hair : MPG.hair }
    static var line: NSColor { MPDash.on ? MPDash.line : MPG.line }
    static var line2: NSColor { MPDash.on ? MPDash.line2 : MPG.line2 }
    static var accent: NSColor { MPDash.on ? MPDash.accent : MPG.accent }
    static var green: NSColor { MPDash.on ? MPDash.green : MPG.green }
    static var cyan: NSColor { MPDash.on ? MPDash.cyan : MPG.cyan }
    static var amber: NSColor { MPDash.on ? MPDash.amber : MPG.amber }
    static var red: NSColor { MPDash.on ? MPDash.red : MPG.red }
    static var violet: NSColor { MPDash.on ? MPDash.violet : MPG.violet }
    static var inputFill: NSColor { MPDash.on ? MPDash.well : MPG.inputFill }
    static var buttonStroke: NSColor { MPDash.on ? MPDash.line2 : MPG.buttonStroke }
    /// 页签栏 / 抽屉 / 状态条 / 检索右栏的底：看板风下不铺底，露出来的是页面底色或卡片
    static var bar: NSColor { MPDash.on ? NSColor.clear : MPG.bar }
    static var rowFill: NSColor { MPDash.on ? MPDash.cardHi : MPG.card }
    static var rowFillHi: NSColor { MPDash.on ? MPDash.well : MPG.cardHi }
    /// DawnUI 的特殊画法只在「跟随皮肤」时生效
    static var dawn: Bool { MPDawn.on && !MPDash.on }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        MPG.font(size, weight)
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        MPG.mono(size, weight)
    }

    /// 卡片：看板风下是实心卡（不透明、无投影、不盖玻璃透镜）；跟随皮肤时原样交给 MPGlass
    static func card(_ v: NSView, radius: CGFloat? = nil, fill: NSColor? = nil, clip: Bool = false) {
        if MPDash.on {
            v.wantsLayer = true
            v.layer?.backgroundColor = (fill ?? MPDash.card).cgColor
            v.layer?.cornerRadius = radius ?? MPDash.rCard
            v.layer?.borderWidth = 1
            v.layer?.borderColor = MPDash.hair.cgColor
            v.layer?.masksToBounds = clip
            v.layer?.shadowOpacity = 0
        } else {
            MPGlass.card(v, radius: radius ?? MPG.rCard, fill: fill ?? MPG.card, clip: clip)
        }
    }

    /// 主按钮：看板风下是蓝色小圆角 + 白字；跟随皮肤时原样交给 MPGlass
    static func primaryButton(_ b: NSButton, height: CGFloat? = nil) {
        guard MPDash.on else { MPGlass.primaryButton(b, height: height); return }
        let h = height ?? b.frame.height
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        b.layer?.backgroundColor = MPDash.accent.cgColor
        b.layer?.cornerRadius = min(h / 2, 10)
        b.layer?.shadowOpacity = 0
        b.attributedTitle = NSAttributedString(string: b.title, attributes: [
            .font: MPDash.font(13, .semibold), .foregroundColor: NSColor.white
        ])
    }
}

// MARK: - 日期与趋势

struct MPDashDay {
    let date: Date
    let count: Int
}

enum MPDashDate {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return c
    }()

    private static let mdFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = cal.timeZone
        f.dateFormat = "MM-dd"
        return f
    }()

    private static let cnFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = cal.timeZone
        f.dateFormat = "M月d日"
        return f
    }()

    private static let wkFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = cal.timeZone
        f.dateFormat = "EEE"
        return f
    }()

    static func md(_ d: Date) -> String { mdFmt.string(from: d) }
    static func cn(_ d: Date) -> String { cnFmt.string(from: d) }
    static func weekday(_ d: Date) -> String { wkFmt.string(from: d) }
}

extension MPDash {
    /// 最近 days 天（今天在最后一格）每天的数量；不在窗口里的时间点不计入
    static func trend(_ mtimes: [Date], now: Date = Date(), days: Int = 7) -> [MPDashDay] {
        let cal = MPDashDate.cal
        let today = cal.startOfDay(for: now)
        let n = max(days, 1)
        var buckets = [Int](repeating: 0, count: n)
        for m in mtimes {
            let diff = cal.dateComponents([.day], from: today, to: cal.startOfDay(for: m)).day ?? 0
            if diff <= 0, diff > -n { buckets[n - 1 + diff] += 1 }
        }
        return buckets.enumerated().map { i, c in
            MPDashDay(date: cal.date(byAdding: .day, value: i - (n - 1), to: today) ?? today, count: c)
        }
    }
}

// MARK: - 面

/// 页面底板：整页铺低饱和灰绿
final class MPDashBase: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = MPDash.base.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// 实心卡片：圆角 + 细描边，内容超出圆角的部分会被裁掉
final class MPDashCard: NSView {
    init(frame: NSRect = .zero, radius: CGFloat = MPDash.rCard, fill: NSColor? = nil) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = (fill ?? MPDash.card).cgColor
        layer?.cornerRadius = radius
        layer?.borderWidth = 1
        layer?.borderColor = MPDash.hair.cgColor
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 卡片里的内容跟着卡片走：窗口缩放、栏宽变化时不用再手动摆。
    /// （自检抓到的坑：左栏清单挂进卡片时还带着旧布局的 frame，只露出列表的尾巴，上面是空的。）
    /// 豆包（办公模式）· 2026-12-17
    override func layout() {
        super.layout()
        for v in subviews where v.autoresizingMask.contains(.width) && v.autoresizingMask.contains(.height) {
            v.frame = bounds
        }
    }
}

/// 纵向堆叠：上面几块固定高，最后一块吃掉剩余；窗口太矮时从下往上收起可收起的块
final class MPDashStack: NSView {
    struct Fixed {
        let view: NSView
        let height: CGFloat
        let collapsible: Bool
    }

    var fixed: [Fixed] = []
    var filler: NSView?
    /// 给最后一块至少留这么高，否则收起可收起的块
    var minFiller: CGFloat = 96

    override func layout() {
        super.layout()
        let gap = MPDash.gap
        var y = bounds.maxY
        var budget = bounds.height
        for f in fixed {
            if f.collapsible, budget - f.height - gap < minFiller {
                f.view.isHidden = true
                continue
            }
            f.view.isHidden = false
            y -= f.height
            f.view.frame = NSRect(x: 0, y: y, width: bounds.width, height: f.height)
            y -= gap
            budget -= f.height + gap
        }
        filler?.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(y, 0))
    }
}

/// 三栏：左（进度 + 趋势 + 清单）、中（内容）、右（日期 + 详情）；三栏宽窄不同，靠留白分开
final class MPDashColumns: NSView {
    static let leftW: CGFloat = 256
    static let rightW: CGFloat = 336

    let left = MPDashStack()
    let mid = MPDashCard()
    let right = MPDashPanel()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(left)
        addSubview(mid)
        addSubview(right)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let g = MPDash.gap, W = bounds.width, H = bounds.height
        let lw = min(Self.leftW, max(W * 0.20, 200))
        let rw = min(Self.rightW, max(W * 0.26, 240))
        let mw = max(W - g * 4 - lw - rw, 120)   // 左边距 + 两道间隔 + 右边距 = 4 道留白
        let h = max(H - g * 2, 0)
        left.frame = NSRect(x: g, y: g, width: lw, height: h)
        mid.frame = NSRect(x: g * 2 + lw, y: g, width: mw, height: h)
        right.frame = NSRect(x: W - g - rw, y: g, width: rw, height: h)
    }
}

// MARK: - 左侧：进度百分比

/// 左上角的大百分比：一眼看到「客户档案」收集到哪一步了
final class MPDashKPIView: NSView {
    static let height: CGFloat = 136

    var caption = "客户档案完整度" { didSet { needsDisplay = true } }
    /// nil = 还没有可统计的档案
    var percent: Int? { didSet { needsDisplay = true } }
    var detail = "" { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let pad: CGFloat = 16
        let w = max(bounds.width - pad * 2, 40)
        EHDraw.label(caption, x: pad, y: 16, color: MPDash.text3, size: 10.5)
        let big = MPDash.mono(50, .bold)
        let track = NSRect(x: pad, y: 100, width: w, height: 6)
        if let p = percent {
            let s = "\(p)"
            EHDraw.line(s, big, MPDash.text, x: pad - 2, y: 30)
            let bw = EHDraw.size(s, big).width
            EHDraw.line("%", MPDash.mono(22, .semibold), MPDash.text3, x: pad + bw + 3, y: 52)
            EHDraw.rrect(track, radius: 3, fill: MPDash.well)
            let fw = p > 0 ? max(w * CGFloat(p) / 100, 6) : 0
            if fw > 0 { EHDraw.rrect(NSRect(x: pad, y: 100, width: fw, height: 6), radius: 3, fill: MPDash.lime) }
        } else {
            EHDraw.line("—", big, MPDash.text3, x: pad - 2, y: 30)
            EHDraw.rrect(track, radius: 3, fill: MPDash.well)
        }
        let df = MPDash.font(10.5)
        EHDraw.line(EHDraw.fit(detail, df, w), df, MPDash.text3, x: pad, y: 114)
    }
}

// MARK: - 左侧：近 7 天趋势

/// 数字和柱状图放在同一列：读完进度接着看趋势。点柱子，日期和数值就在柱顶原地出现。
class MPDashTrendView: NSView {   // 不是 final：设计稿那套（MPStudioTrendView）要继承它换一套尺寸
    static let height: CGFloat = 214
    /// 图表区在卡里的位置：设计稿那套（MPKitTrendView）把数字和柱子都收小一号
    var chartTop: CGFloat = 84
    var chartBottom: CGFloat = 172
    var chartMaxH: CGFloat = 64
    var bigSize: CGFloat = 34

    var caption = "近 7 天更新" { didSet { needsDisplay = true } }
    var days: [MPDashDay] = [] { didSet { needsDisplay = true } }
    var prevTotal = 0 { didSet { needsDisplay = true } }
    var selected: Int? { didSet { needsDisplay = true } }
    var onPick: ((Int?) -> Void)?

    private var hovered: Int?
    private var track: NSTrackingArea?

    override var isFlipped: Bool { true }

    var total: Int { days.reduce(0) { $0 + $1.count } }

    /// 第 i 根柱子的位置
    func barRect(_ i: Int) -> NSRect {
        let pad: CGFloat = 16
        let n = max(days.count, 1)
        let gap: CGFloat = 8
        let bw = max((bounds.width - pad * 2 - gap * CGFloat(n - 1)) / CGFloat(n), 6)
        let peak = max(days.map(\.count).max() ?? 0, 1)
        let h = days[i].count == 0 ? 2 : max(CGFloat(days[i].count) / CGFloat(peak) * chartMaxH, 4)
        return NSRect(x: pad + CGFloat(i) * (bw + gap), y: chartBottom - h, width: bw, height: h)
    }

    /// 当前柱顶显示读数的那根：选中的优先，其次悬停
    var tipIndex: Int? {
        if let s = selected, s >= 0, s < days.count { return s }
        if let h = hovered, h >= 0, h < days.count { return h }
        return nil
    }

    /// 鼠标落在哪根柱子上（按列算，柱子之间的空隙也算）
    func index(at p: NSPoint) -> Int? {
        guard !days.isEmpty, p.y >= chartTop - 4, p.y <= bounds.height else { return nil }
        for i in days.indices {
            let r = barRect(i)
            if p.x >= r.minX - 4, p.x <= r.maxX + 4 { return i }
        }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let pad: CGFloat = 16
        let w = max(bounds.width - pad * 2, 40)
        EHDraw.label(caption, x: pad, y: 16, color: MPDash.text3, size: 10.5)

        // 大数字 + 较上周
        let big = MPDash.mono(bigSize, .bold)
        let s = "\(total)"
        EHDraw.line(s, big, MPDash.text, x: pad - 1, y: 32)
        let bw = EHDraw.size(s, big).width
        EHDraw.line("篇", MPDash.font(13, .medium), MPDash.text2, x: pad + bw + 5, y: 32 + bigSize * 0.47)
        let diff = total - prevTotal
        let ds = diff == 0 ? "与上周持平" : (diff > 0 ? "较上周 +\(diff)" : "较上周 −\(abs(diff))")
        let df = MPDash.font(10.5, .medium)
        EHDraw.line(ds, df, diff == 0 ? MPDash.text3 : (diff > 0 ? MPDash.green : MPDash.red),
                    x: pad + w - EHDraw.size(ds, df).width, y: 32 + bigSize * 0.53)

        // 柱子：选中的用亮绿，其余是灰绿
        for i in days.indices {
            let r = barRect(i)
            let col: NSColor
            if selected == i { col = MPDash.lime }
            else if hovered == i { col = MPDash.lime.withAlphaComponent(0.42) }
            else { col = MPDash.barIdle }
            let rad = min(5, r.width / 2, r.height / 2)
            let p = NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad)
            col.setFill()
            p.fill()
            let lab = MPDashDate.weekday(days[i].date).replacingOccurrences(of: "周", with: "")
            let today = i == days.count - 1
            let lf = MPDash.font(10, today ? .bold : .medium)
            let lc = selected == i ? MPDash.text : (today ? MPDash.text2 : MPDash.text3)
            EHDraw.line(lab, lf, lc, x: r.midX - EHDraw.size(lab, lf).width / 2, y: chartBottom + 7)
        }

        // 柱顶读数：日期 + 数值，在原地出现
        if let k = tipIndex {
            let r = barRect(k)
            let tip = "\(MPDashDate.md(days[k].date)) \(MPDashDate.weekday(days[k].date)) · \(days[k].count) 篇"
            let tf = MPDash.font(10.5, .semibold)
            let tw = EHDraw.size(tip, tf).width + 16
            let tx = min(max(r.midX - tw / 2, 4), max(bounds.width - tw - 4, 4))
            let ty = r.minY - 24
            EHDraw.rrect(NSRect(x: tx, y: ty, width: tw, height: 19), radius: 9.5, fill: MPDash.tipFill)
            EHDraw.line(tip, tf, MPDash.tipInk, x: tx + 8, y: ty + 3.5)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let i = index(at: convert(event.locationInWindow, from: nil))
        if i != hovered { hovered = i; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        if hovered != nil { hovered = nil; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        guard let i = index(at: convert(event.locationInWindow, from: nil)) else { return }
        let next = selected == i ? nil : i
        selected = next
        onPick?(next)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = track { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        track = t
    }
}

// MARK: - 右侧：日期 + 详情面板

/// 紫色过渡到蓝绿的右侧面板：顶上放日期，下面一块实心卡放详情（详情文字密，实底才看得清）
final class MPDashPanel: NSView {
    static let headH: CGFloat = 100

    let card = MPDashCard(radius: 14)
    var caption = "今天" { didSet { needsDisplay = true } }
    var dateText = "" { didSet { needsDisplay = true } }
    var subText = "" { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = MPDash.rCard
        layer?.masksToBounds = true
        addSubview(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let inset: CGFloat = 12
        card.frame = NSRect(x: inset, y: inset, width: max(bounds.width - inset * 2, 0),
                            height: max(bounds.height - Self.headH - inset, 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        // 角度按逆时针从 +x 轴算：100° ≈ 从下往上偏一点，所以第一个颜色在下、第二个在上
        if let g = NSGradient(colors: [MPDash.gradBottom, MPDash.gradTop]) {
            g.draw(in: bounds, angle: 100)
        }
        let top = bounds.maxY
        EHDraw.label(caption, x: 20, y: top - 28, color: MPDash.panelInk2, size: 10.5)
        EHDraw.line(dateText, MPDash.font(24, .bold), MPDash.panelInk, x: 20, y: top - 60)
        let sf = MPDash.font(11.5, .medium)
        EHDraw.line(EHDraw.fit(subText, sf, bounds.width - 40), sf, MPDash.panelInk2, x: 20, y: top - 84)
    }
}
