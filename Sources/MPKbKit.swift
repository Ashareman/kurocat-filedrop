//
//  MPKbKit.swift
//  KuroCat
//
//  豆包（办公模式）· 2026-12-17：新建 —— 思维宫殿「知识库」页的「设计稿」皮肤。
//
//  做法来自抖音「夏夏会AI」《用 Codex + Figma MCP 生成想要的界面效果》：
//  先把设计稿定下来（docs/design/ 里的三件套：设计说明、W3C 令牌 JSON、静态稿 HTML），
//  再照着设计稿写代码。本文件就是设计稿 v3 的实现：
//    · 顶栏：标题 + 计数 + 视图分段控件 + 一排幽灵操作按钮（页签栏那一行三组东西不再挤在一起）
//    · 左栏：环形进度（一眼看到百分比）+ 近 7 天趋势 + 来源清单（客户 / 目录）
//    · 中间：一张内容卡，工具栏是「说明行 + 搜索槽 + 会换行的筛选标签」
//    · 右栏：渐变日期砖 + 详情卡
//    · 底栏：左边统计，右边「风格」三段控件（设计稿 / 看板 / 皮肤）+ 宇宙视图
//  同屏只有一个强调色块；不用投影，层次靠底色差和描边。
//
//  看板风（MPDashboard.swift）和跟随皮肤两套都保留，这里是第三套，也是默认的一套。
//  不依赖 macOS 专有机制（不用 Finder 标签、不用系统材质），Windows 端把同一套常量映射成颜色变量即可。
//

import AppKit

// MARK: - 三套风格

/// 知识库页的风格：设计稿（默认）/ 看板 / 皮肤
enum MPKbStyle: String {
    case studio, dash, skin

    static let key = "kb.style"

    static var current: MPKbStyle {
        get {
            if let s = UserDefaults.standard.string(forKey: key), let v = MPKbStyle(rawValue: s) { return v }
            // 老用户只写过 kb.dash.on：false 就是「跟随皮肤」
            if UserDefaults.standard.object(forKey: "kb.dash.on") as? Bool == false { return .skin }
            return .studio
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    var title: String {
        switch self {
        case .studio: return "设计稿"
        case .dash: return "看板"
        case .skin: return "皮肤"
        }
    }

    /// 点一下「风格」按钮时切到哪一套
    var next: MPKbStyle {
        switch self {
        case .studio: return .dash
        case .dash: return .skin
        case .skin: return .studio
        }
    }

    /// 在三段控件里的位置
    var index: Int {
        switch self {
        case .studio: return 0
        case .dash: return 1
        case .skin: return 2
        }
    }
}

// MARK: - 令牌（对应 docs/design/kb-page.tokens.json）

enum MPStudio {
    static var on: Bool { MPDash.studio }

    /// 选中行的浅蓝底（设计稿新增）
    static var accentSoft: NSColor { MPDash.dark ? MPDash.hex(0x1B, 0x2A, 0x47) : MPDash.hex(0xE7, 0xEE, 0xFD) }

    static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 12
    static let pagePad: CGFloat = 16, gap: CGFloat = 16, cardPad: CGFloat = 16
    static let rControl: CGFloat = 8, rInput: CGFloat = 10, rCard: CGFloat = 14
    static let headerH: CGFloat = 56, statusH: CGFloat = 28
    static let railW: CGFloat = 264, inspectorW: CGFloat = 336
    static let controlH: CGFloat = 28, inputH: CGFloat = 32, pillH: CGFloat = 24
    static let ringD: CGFloat = 64, kpiH: CGFloat = 132, trendH: CGFloat = 196, tileH: CGFloat = 92

    /// 筛选标签：选中 = 浅蓝底 + 蓝描边 + 蓝字；没选 = 白底 + 灰描边
    static func stylePill(_ b: NSButton, on: Bool) {
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        b.layer?.cornerRadius = pillH / 2
        b.layer?.backgroundColor = (on ? accentSoft : MPDash.card).cgColor
        b.layer?.borderWidth = 1
        b.layer?.borderColor = (on ? MPDash.accent : MPDash.line2).cgColor
        b.layer?.shadowOpacity = 0
        b.attributedTitle = NSAttributedString(string: b.title, attributes: [
            .font: MPDash.font(11.5, on ? .semibold : .regular),
            .foregroundColor: on ? MPDash.accent : MPDash.text2
        ])
    }

    /// 描边小按钮（宇宙视图）
    static func styleOutline(_ b: NSButton, on: Bool) {
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        b.layer?.cornerRadius = rControl
        b.layer?.backgroundColor = (on ? accentSoft : MPDash.card).cgColor
        b.layer?.borderWidth = 1
        b.layer?.borderColor = (on ? MPDash.accent : MPDash.line2).cgColor
        b.layer?.shadowOpacity = 0
        b.attributedTitle = NSAttributedString(string: b.title, attributes: [
            .font: MPDash.font(11.5, on ? .semibold : .medium),
            .foregroundColor: on ? MPDash.accent : MPDash.text2
        ])
    }
}

// MARK: - 卡片

/// 实心卡片：圆角 14 + 细描边，内容超出圆角的部分会被裁掉
class MPStudioCard: NSView {
    init(frame: NSRect = .zero, fill: NSColor? = nil) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = (fill ?? MPDash.card).cgColor
        layer?.cornerRadius = MPStudio.rCard
        layer?.borderWidth = 1
        layer?.borderColor = MPDash.hair.cgColor
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 卡片里的内容跟着卡片走：窗口缩放、栏宽变化时不用再手动摆
    override func layout() {
        super.layout()
        for v in subviews where v.autoresizingMask.contains(.width) && v.autoresizingMask.contains(.height) {
            v.frame = bounds
        }
    }
}

// MARK: - 分段控件

/// 分段控件：一条凹槽里排几个按钮，选中的那个有白底 + 细描边 + 加粗
final class MPStudioSegmented: NSView {
    private(set) var buttons: [NSButton] = []
    var selected = 0 { didSet { styleAll() } }
    let small: Bool
    let equalWidth: Bool
    private let inset: CGFloat = 3
    private let segGap: CGFloat = 2

    override var isFlipped: Bool { true }

    init(small: Bool = false, equalWidth: Bool = false) {
        self.small = small
        self.equalWidth = equalWidth
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = MPDash.well.cgColor
        layer?.cornerRadius = MPStudio.rInput
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func add(_ b: NSButton) {
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        buttons.append(b)
        addSubview(b)
        refresh()
    }

    private var segFont: NSFont { MPDash.font(small ? 11.5 : 12, .medium) }
    private func segWidth(_ b: NSButton) -> CGFloat { EHDraw.size(b.title, segFont).width + (small ? 22 : 28) }

    /// 按当前标题算出来的整条宽度
    var totalWidth: CGFloat {
        buttons.reduce(0) { $0 + segWidth($1) } + segGap * CGFloat(max(buttons.count - 1, 0)) + inset * 2
    }

    /// 标题 / 选中项变了之后调一下
    func refresh() {
        styleAll()
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override var intrinsicContentSize: NSSize { NSSize(width: totalWidth, height: MPStudio.controlH) }

    override func layout() {
        super.layout()
        let n = max(buttons.count, 1)
        let inner = totalWidth - inset * 2
        let extra = equalWidth ? max(bounds.width - inset * 2 - inner, 0) / CGFloat(n) : 0
        var x = inset
        for b in buttons {
            let w = segWidth(b) + extra
            b.frame = NSRect(x: x, y: inset, width: w, height: max(bounds.height - inset * 2, 0))
            x += w + segGap
        }
        styleAll()
    }

    func styleAll() {
        for (i, b) in buttons.enumerated() {
            let on = i == selected
            b.wantsLayer = true
            b.layer?.cornerRadius = MPStudio.rControl - 2
            b.layer?.backgroundColor = (on ? MPDash.card : NSColor.clear).cgColor
            b.layer?.borderWidth = on ? 1 : 0
            b.layer?.borderColor = MPDash.hair.cgColor
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [
                .font: MPDash.font(small ? 11.5 : 12, on ? .semibold : .medium),
                .foregroundColor: on ? MPDash.text : MPDash.text2
            ])
        }
    }
}

// MARK: - 幽灵按钮

/// 顶栏的操作按钮：平时只有字，鼠标移上去才有一块浅底
final class MPStudioGhostButton: NSButton {
    var on = false { didSet { restyle() } }
    private var hovering = false { didSet { restyle() } }
    private var track: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        refusesFirstResponder = true
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = track { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero,
                               options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        track = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); restyle() }

    func restyle() {
        wantsLayer = true
        layer?.cornerRadius = MPStudio.rControl
        layer?.backgroundColor = (hovering ? MPDash.well : NSColor.clear).cgColor
        layer?.borderWidth = 0
        layer?.shadowOpacity = 0
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: MPDash.font(12, on ? .semibold : .medium),
            .foregroundColor: on ? MPDash.text : MPDash.text2
        ])
    }
}

// MARK: - 顶栏

/// 标题 + 计数 + 视图分段控件 + 操作按钮；分段控件的左边对齐中间那一栏
final class MPStudioHeader: NSView {
    let title = NSTextField(labelWithString: "知识库")
    let counts = NSTextField(labelWithString: "")
    let views = MPStudioSegmented()
    var actions: [NSButton] = [] {
        didSet {
            for b in actions where b.superview == nil { addSubview(b) }
            needsLayout = true
        }
    }
    var railW: CGFloat = MPStudio.railW { didSet { needsLayout = true } }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title.font = MPDash.font(20, .semibold)
        title.textColor = MPDash.text
        counts.font = MPDash.font(12)
        counts.textColor = MPDash.text3
        counts.lineBreakMode = .byTruncatingTail
        counts.maximumNumberOfLines = 1
        addSubview(title)
        addSubview(counts)
        addSubview(views)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let pad = MPStudio.pagePad, gap = MPStudio.gap, H = bounds.height
        let tf = MPDash.font(20, .semibold)
        let tw = EHDraw.size(title.stringValue, tf).width
        title.frame = NSRect(x: pad, y: (H - 26) / 2, width: tw + 4, height: 26)

        // 检索时左栏让位（railW = 0）：分段控件从标题右边接上，不能压住标题
        let segX = max(pad + railW + gap, title.frame.maxX + gap)
        let cx = title.frame.maxX + 10
        let cw = max(segX - gap - cx, 0)
        counts.isHidden = cw < 60
        counts.frame = NSRect(x: cx, y: (H - 16) / 2 + 3, width: min(cw, 240), height: 16)

        // 操作按钮靠右
        let bf = MPDash.font(12, .medium)
        var rx = bounds.width - pad
        for b in actions.reversed() {
            let w = EHDraw.size(b.title, bf).width + 22
            rx -= w
            b.frame = NSRect(x: rx, y: (H - MPStudio.controlH) / 2, width: w, height: MPStudio.controlH)
            rx -= 2
            (b as? MPStudioGhostButton)?.restyle()
        }
        let segW = min(views.totalWidth, max(rx - gap - segX, 80))
        views.frame = NSRect(x: segX, y: (H - MPStudio.controlH) / 2, width: segW, height: MPStudio.controlH)
    }
}

// MARK: - 左栏：环形进度

/// 环形进度 + 百分比：一眼看到「客户档案」收集到哪一步了
final class MPStudioKPI: NSView {
    var caption = "客户档案完整度" { didSet { needsDisplay = true } }
    /// nil = 还没有可统计的档案
    var percent: Int? { didSet { needsDisplay = true } }
    var detail = "" { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let pad = MPStudio.cardPad
        let d = MPStudio.ringD
        let lw: CGFloat = 6
        let cx = pad + d / 2
        let cy = (bounds.height - d) / 2 + d / 2
        let r = d / 2 - lw / 2

        let ring = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        ring.lineWidth = lw
        MPDash.well.setStroke()
        ring.stroke()

        if let p = percent, p > 0 {
            // 翻转坐标里角度 90° 朝下：起点用 -90°（正上方），角度递增就是屏幕上顺时针
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r,
                          startAngle: -90, endAngle: -90 + 360 * CGFloat(min(p, 100)) / 100, clockwise: false)
            arc.lineWidth = lw
            arc.lineCapStyle = .round
            MPDash.lime.setStroke()
            arc.stroke()
        }

        let tx = pad + d + 16
        EHDraw.line(caption, MPDash.font(11, .medium), MPDash.text3, x: tx, y: 18)
        let big = MPDash.mono(28, .bold)
        if let p = percent {
            let s = "\(p)"
            EHDraw.line(s, big, MPDash.text, x: tx - 1, y: 36)
            let bw = EHDraw.size(s, big).width
            EHDraw.line("%", MPDash.mono(13, .semibold), MPDash.text3, x: tx + bw + 3, y: 50)
        } else {
            EHDraw.line("—", big, MPDash.text3, x: tx - 1, y: 36)
        }
        let df = MPDash.font(11)
        let lines = detail.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for (i, ln) in lines.prefix(2).enumerated() {
            EHDraw.line(EHDraw.fit(ln, df, max(bounds.width - tx - pad, 40)), df, MPDash.text3, x: tx, y: 76 + CGFloat(i) * 16)
        }
    }
}

// MARK: - 左栏：趋势（看板那套换小一号）

/// 设计稿里的趋势卡：数字和柱状图放在同一列；点柱子，日期和数值在柱顶原地出现
final class MPStudioTrendView: MPDashTrendView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        chartTop = 80
        chartBottom = 150
        chartMaxH = 58
        bigSize = 28
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - 左栏：来源清单卡

/// 「客户 / 目录」分段控件 + 清单
final class MPStudioSourcesCard: MPStudioCard {
    let side = MPStudioSegmented(small: true, equalWidth: true)
    private(set) var scroll: NSScrollView?

    override init(frame: NSRect = .zero, fill: NSColor? = nil) {
        super.init(frame: frame, fill: fill)
        addSubview(side)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func addScroll(_ s: NSScrollView) {
        scroll = s
        s.autoresizingMask = []
        addSubview(s)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // 卡片本身不翻转：y 从下往上算，分段控件贴在卡片顶上
        let pad = MPStudio.s3
        side.frame = NSRect(x: pad, y: bounds.maxY - pad - MPStudio.controlH,
                            width: max(bounds.width - pad * 2, 40), height: MPStudio.controlH)
        scroll?.frame = NSRect(x: 0, y: 0, width: bounds.width,
                               height: max(side.frame.minY - MPStudio.s2, 20))
    }
}

/// 左栏：进度卡、趋势卡、来源清单卡（吃掉剩余高度）；窗口太矮时先收趋势卡
final class MPStudioRail: NSView {
    /// 进度 / 趋势各自是一张实心卡（没数据时也看得出是一块内容，不是坏了）
    let kpiCard = MPStudioCard(frame: NSRect(x: 0, y: 0, width: MPStudio.railW, height: MPStudio.kpiH))
    let trendCard = MPStudioCard(frame: NSRect(x: 0, y: 0, width: MPStudio.railW, height: MPStudio.trendH))
    let kpi = MPStudioKPI(frame: .zero)
    let trend = MPStudioTrendView(frame: .zero)
    let sources = MPStudioSourcesCard()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        kpi.autoresizingMask = [.width, .height]
        kpiCard.addSubview(kpi)
        trend.autoresizingMask = [.width, .height]
        trendCard.addSubview(trend)
        sources.autoresizingMask = []
        addSubview(kpiCard)
        addSubview(trendCard)
        addSubview(sources)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let g = MPStudio.s3, W = bounds.width, H = bounds.height
        var y: CGFloat = 0
        kpiCard.frame = NSRect(x: 0, y: y, width: W, height: MPStudio.kpiH)
        y += MPStudio.kpiH + g
        let hideTrend = H < MPStudio.kpiH + g + MPStudio.trendH + g + 140
        trendCard.isHidden = hideTrend
        if !hideTrend {
            trendCard.frame = NSRect(x: 0, y: y, width: W, height: MPStudio.trendH)
            y += MPStudio.trendH + g
        }
        sources.frame = NSRect(x: 0, y: y, width: W, height: max(H - y, 60))
    }
}

// MARK: - 搜索槽里的放大镜

/// 自己画的放大镜（系统那个搜索图标在圆角槽里会被裁掉一半）
final class MPStudioSearchIcon: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let c = bounds.height / 2
        let ring = NSBezierPath(ovalIn: NSRect(x: 2, y: c - 3, width: 9, height: 9))
        ring.lineWidth = 1.5
        MPK.text3.setStroke()
        ring.stroke()
        let handle = NSBezierPath()
        handle.move(to: NSPoint(x: 11, y: c - 3))
        handle.line(to: NSPoint(x: 15, y: c - 7))
        handle.lineWidth = 1.5
        handle.lineCapStyle = .round
        handle.stroke()
    }
}

// MARK: - 右栏

/// 渐变日期砖：紫 → 蓝绿
final class MPStudioDateTile: NSView {
    var caption = "今天" { didSet { needsDisplay = true } }
    var dateText = "" { didSet { needsDisplay = true } }
    var subText = "" { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = MPStudio.rCard
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        // 翻转坐标里角度 100° 指向左下：第一个颜色在上面
        if let g = NSGradient(colors: [MPDash.gradTop, MPDash.gradBottom]) { g.draw(in: bounds, angle: 100) }
        let pad = MPStudio.cardPad
        EHDraw.line(caption, MPDash.font(10.5, .medium), MPDash.panelInk2, x: pad, y: 14)
        EHDraw.line(dateText, MPDash.font(24, .bold), MPDash.panelInk, x: pad, y: 32)
        let sf = MPDash.font(11.5, .medium)
        EHDraw.line(EHDraw.fit(subText, sf, bounds.width - pad * 2), sf, MPDash.panelInk2, x: pad, y: 66)
    }
}

/// 右栏：日期砖 + 详情卡
final class MPStudioInspector: NSView {
    let tile = MPStudioDateTile(frame: NSRect(x: 0, y: 0, width: MPStudio.inspectorW, height: MPStudio.tileH))
    let detail = MPStudioCard(frame: .zero)

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        tile.autoresizingMask = []
        detail.autoresizingMask = []
        addSubview(tile)
        addSubview(detail)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let g = MPStudio.s3, W = bounds.width, H = bounds.height
        tile.frame = NSRect(x: 0, y: 0, width: W, height: MPStudio.tileH)
        detail.frame = NSRect(x: 0, y: MPStudio.tileH + g, width: W, height: max(H - MPStudio.tileH - g, 60))
    }
}

// MARK: - 底栏

/// 左边统计；右边「风格」三段控件 + 宇宙视图按钮
final class MPStudioStatus: NSView {
    let stats = NSTextField(labelWithString: "")
    let styleLabel = NSTextField(labelWithString: "风格")
    let styles = MPStudioSegmented(small: true)
    var extras: [NSButton] = [] {
        didSet {
            for b in extras where b.superview == nil { addSubview(b) }
            needsLayout = true
        }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        stats.font = MPDash.font(11)
        stats.textColor = MPDash.text3
        stats.lineBreakMode = .byTruncatingTail
        stats.maximumNumberOfLines = 1
        styleLabel.font = MPDash.font(11)
        styleLabel.textColor = MPDash.text3
        addSubview(stats)
        addSubview(styleLabel)
        addSubview(styles)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let pad = MPStudio.pagePad, H = bounds.height
        let ctrlH: CGFloat = 24
        let styleW = styles.totalWidth
        let sx = bounds.width - pad - styleW
        styles.frame = NSRect(x: sx, y: (H - ctrlH) / 2, width: styleW, height: ctrlH)
        let labW = EHDraw.size(styleLabel.stringValue, MPDash.font(11)).width
        styleLabel.frame = NSRect(x: sx - labW - 8, y: (H - 14) / 2 + 1, width: labW + 2, height: 14)

        let bf = MPDash.font(11.5, .medium)
        var rx = styleLabel.frame.minX - 12
        for b in extras.reversed() {
            let w = EHDraw.size(b.title, bf).width + 20
            rx -= w
            b.frame = NSRect(x: rx, y: (H - ctrlH) / 2, width: w, height: ctrlH)
            rx -= 6
        }
        stats.frame = NSRect(x: pad, y: (H - 14) / 2 + 1, width: max(rx - pad - 12, 40), height: 14)
    }
}

// MARK: - 整页外壳

/// 顶栏 + 三栏 + 底栏。检索视图里左右两栏让位，中间那张卡铺满
final class MPStudioShell: NSView {
    let header = MPStudioHeader()
    let rail = MPStudioRail()
    let center = MPStudioCard(frame: .zero)
    let inspector = MPStudioInspector()
    let status = MPStudioStatus()

    var searching = false { didSet { needsLayout = true } }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for v in [header, rail, center, inspector, status] as [NSView] {
            v.autoresizingMask = []
            addSubview(v)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let pad = MPStudio.pagePad, gap = MPStudio.gap
        let W = bounds.width, H = bounds.height
        header.frame = NSRect(x: 0, y: 0, width: W, height: MPStudio.headerH)
        status.frame = NSRect(x: 0, y: H - MPStudio.statusH, width: W, height: MPStudio.statusH)

        let bodyY = MPStudio.headerH
        let bodyH = max(H - MPStudio.headerH - MPStudio.statusH, 0)
        let railW = searching ? 0 : min(MPStudio.railW, max(W * 0.20, 200))
        let insW = searching ? 0 : min(MPStudio.inspectorW, max(W * 0.26, 240))
        rail.isHidden = searching
        inspector.isHidden = searching
        rail.frame = NSRect(x: pad, y: bodyY, width: railW, height: bodyH)
        let cx = pad + (searching ? 0 : railW + gap)
        let cw = W - pad * 2 - (searching ? 0 : railW + gap + insW + gap)
        center.frame = NSRect(x: cx, y: bodyY, width: max(cw, 120), height: bodyH)
        inspector.frame = NSRect(x: W - pad - insW, y: bodyY, width: insW, height: bodyH)
        header.railW = railW
    }
}
