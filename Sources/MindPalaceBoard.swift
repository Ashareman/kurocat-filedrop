//
//  MindPalaceBoard.swift
//  思维宫殿「待办」页的看板子页：把 Multica（github.com/multica-ai/multica）的流程落到界面上。
//
//  · 五列：待办（待排期 + 待办）/ 进行中 / 待评审 / 阻塞 / 已完成（已完成 + 已取消）
//  · 拖卡换列 = 改状态；点卡开详情抽屉（状态 / 指派 / 运行记录 / 活动流 / 评论）
//  · 评审门：智能体交付只到「待评审」，人点「评审通过」才算完成
//  · 收件箱：需要人拍板的事（待评审 / 运行失败）集中在这里
//  · 执行设置：自动开工、失败重试、超时、执行目录、各家 agent CLI 的命令参数
//
//  皮肤沿用思维宫殿的模板（MPG token + MPGlass 卡片），后台换肤时一起变。
//
//  豆包（办公模式）· 2026-12-14 新增
//

import AppKit

// MARK: - 小工具

final class MPFlipped: NSView {
    override var isFlipped: Bool { true }
    /// 豆包（办公模式）· 2026-12-14：在空白处按下（看板用它开始框选）；没设就照常往上递
    var onMouseDown: ((NSEvent) -> Void)?
    override func mouseDown(with event: NSEvent) {
        if let h = onMouseDown { h(event) } else { super.mouseDown(with: event) }
    }
}

/// 一段文字折行后占多高
func mpTextHeight(_ s: String, _ font: NSFont, _ width: CGFloat, maxLines: Int = 0) -> CGFloat {
    let line = ceil(font.pointSize * 1.34)
    let bb = NSAttributedString(string: s, attributes: [.font: font])
        .boundingRect(with: NSSize(width: max(20, width), height: .greatestFiniteMagnitude),
                      options: [.usesLineFragmentOrigin, .usesFontLeading])
    var h = max(line, ceil(bb.height))
    if maxLines > 0 { h = min(h, line * CGFloat(maxLines)) }
    return h
}

/// 会折行的标签（高度已算好）
func mpWrapLabel(_ s: String, _ font: NSFont, _ color: NSColor, _ width: CGFloat, maxLines: Int = 0) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = font
    l.textColor = color
    l.lineBreakMode = maxLines > 0 ? .byTruncatingTail : .byWordWrapping
    l.maximumNumberOfLines = maxLines > 0 ? maxLines : 0
    l.preferredMaxLayoutWidth = width
    l.frame = NSRect(x: 0, y: 0, width: width, height: mpTextHeight(s, font, width, maxLines: maxLines))
    l.autoresizingMask = [.width]
    return l
}

/// 主按钮：靛蓝胶囊 + 白字（评审通过 / 开工这类主动作）
final class MPAccentButton: NSButton {
    var onTap: (() -> Void)?

    convenience init(title: String) {
        self.init(frame: .zero)
        self.title = title
        isBordered = false
        refusesFirstResponder = true
        wantsLayer = true
        // 豆包（办公模式）· 2026-12-15：DawnUI 套件下是它的主按钮 .bt.pri —— 底 #ececec + 字 #111、无投影
        layer?.backgroundColor = (MPDawn.on ? MPDawn.pri : MPG.accent).cgColor
        layer?.shadowColor = MPG.accent.cgColor
        layer?.shadowOpacity = MPDawn.on ? 0 : 0.28
        layer?.shadowOffset = NSSize(width: 0, height: -3)
        layer?.shadowRadius = 8
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: MPG.font(12.5, .semibold), .foregroundColor: MPDawn.on ? MPDawn.priInk : MPG.onAccent
        ])
        target = self
        action = #selector(fire)
    }

    override func layout() {
        super.layout()
        // 豆包（办公模式）· 2026-12-15：DawnUI 的按钮是小圆角
        layer?.cornerRadius = MPDawn.on ? min(bounds.height / 2, 8) : bounds.height / 2
    }

    @objc private func fire() { onTap?() }
}

/// 闭包版下拉框
final class MPPopup: NSPopUpButton {
    var onPick: ((Int) -> Void)?

    convenience init() {
        self.init(frame: .zero, pullsDown: false)
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = MPG.buttonFill.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = MPG.buttonStroke.cgColor
        layer?.cornerRadius = MPDawn.on ? 8 : 14
        target = self
        action = #selector(fire)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = MPDawn.on ? min(bounds.height / 2, 8) : bounds.height / 2
    }

    @objc private func fire() { onPick?(indexOfSelectedItem) }
}

extension FDFlowStatus {
    var color: NSColor {
        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：DawnUI 的状态色 —— 进行中 = 青柠，待评审 = 琥珀，阻塞 = 红，完成 = 绿
            switch self {
            case .backlog: return MPDawn.mu
            case .todo: return MPDawn.dim
            case .inProgress: return MPDawn.lime
            case .inReview: return MPDawn.amber
            case .blocked: return MPDawn.red
            case .done: return MPDawn.green
            case .cancelled: return MPDawn.mu
            }
        }
        switch self {
        case .backlog: return MPG.text3
        case .todo: return MPG.cyan
        case .inProgress: return MPG.accent
        case .inReview: return MPG.violet
        case .blocked: return MPG.red
        case .done: return MPG.green
        case .cancelled: return MPG.text3
        }
    }
}

/// 这一条待办在清单行 / 卡片上要挂的徽标（没有就 nil）
func mpFlowChips(_ it: FDFlowIssue?) -> String? {
    guard let it, it.status != .todo || it.assignee != .me || !it.runs.isEmpty else { return nil }
    var parts: [String] = []
    if it.status != .todo { parts.append(it.status.label) }
    switch it.assignee {
    case .none: parts.append("未指派")
    case .me: break
    case .agent(let id): parts.append("🤖 " + FDTodoFlow.shared.spec(id).name)
    }
    if let r = it.lastRun {
        switch r.state {
        case "running": parts.append("运行中 · 第 \(r.attempt) 次")
        case "queued": parts.append(r.reason != nil ? "排队中 · 等运行时" : "排队中")
        case "succeeded": parts.append("已交付")
        case "failed", "timeout": parts.append("第 \(r.attempt) 次失败")
        case "cancelled": parts.append("运行已取消")
        default: break
        }
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

// MARK: - 卡片

/// 菜单项的靶子（闭包版 target-action）
private final class MPBoardMenuAction: NSObject {
    let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func fire() { body() }
}

final class MPBoardCard: NSView {
    let issue: FDFlowIssue
    var onPress: ((MPBoardCard, NSEvent) -> Void)?
    /// 豆包（办公模式）· 2026-12-14：这条待办归在一条线索里时，卡片上挂个角标
    var threadBadge: String?
    /// 豆包（办公模式）· 2026-12-14：合并显示时，代表卡上显示的是线索的名字（按内容重新起的），
    /// 不是某一条消息的原文
    var displayText: String
    /// 豆包（办公模式）· 2026-12-14：拖着另一张卡停在这张卡上时，0…1 的聚拢进度
    var mergeHot: CGFloat = 0 {
        didSet {
            guard mergeHot != oldValue else { return }
            needsDisplay = true
            // 豆包（办公模式）· 2026-12-16：聚拢目标卡的边框上有一道光在转（边缘流光）
            beam.setActive(mergeHot > 0)
        }
    }
    /// 豆包（办公模式）· 2026-12-16：聚光 —— 鼠标在卡上移动时一团柔光跟着走，把卡的边缘照亮
    let spot = MPSpotState()
    /// 豆包（办公模式）· 2026-12-16：边缘流光（Border Beam）
    private let beam = MPBeam(color: MPG.accent)
    /// 豆包（办公模式）· 2026-12-16：液态玻璃边缘的透镜缓存
    private let lens = MPGlassLensCache()
    var debugSpot: MPSpotState { spot }
    var debugBeam: MPBeam { beam }
    private(set) var selected = false
    /// 豆包（办公模式）· 2026-12-14：被选择框 / ⌘ 点选选中（等着一起并成线索）
    var multiSelected = false { didSet { if multiSelected != oldValue { needsDisplay = true } } }
    /// 豆包（办公模式）· 2026-12-14：这张卡上的关键角色（「👤 名字」）
    var personText: String?
    /// 豆包（办公模式）· 2026-12-17：卡上的标签（客户 / 项目 / 型号 / feature），在正文下面单独排，最多两行
    var tagItems: [FDTodoTagChip] = [] { didSet { needsDisplay = true } }
    /// 豆包（办公模式）· 2026-12-17：正在按哪个标签筛（命中的那个标签画得更实）
    var activeTag: FDTodoTagChip? { didSet { needsDisplay = true } }
    /// 豆包（办公模式）· 2026-12-17：点了卡上的某个标签（看板拿去筛选 / 取消筛选）
    var onTagTap: ((FDTodoTagChip) -> Void)?
    private var tagRects: [(rect: NSRect, chip: FDTodoTagChip)] = []
    static let tagRowH: CGFloat = 19
    static let tagFont: NSFont = MPG.font(10.5, .medium)

    /// 标签的颜色：客户蓝 / 项目绿 / 型号紫 / feature 琥珀
    static func tagColor(_ k: FDTodoTagKind) -> NSColor {
        switch k {
        case .customer: return MPG.accent
        case .project: return MPG.green
        case .model: return MPG.violet
        case .feature: return MPG.amber
        }
    }

    /// 标签排成几行：每行两格（卡片窄，一行放不下四个），最多三行；字太长就在格子里截断，多的写成「+N」。
    /// 以前是「从左往右排、放不下换行、最多两行、多了写…」—— 结果客户和项目把位置占完，
    /// 型号和 feature 永远看不到，等于白认。每项是（要画的字, 对应的标签（「+N」没有）, 这片的宽度）
    static func tagRows(_ tags: [FDTodoTagChip], width: CGFloat)
        -> [[(String, FDTodoTagChip?, CGFloat)]] {
        guard !tags.isEmpty else { return [] }
        let gap: CGFloat = 5
        let cell = max(40, (width - 10 - 14 - gap) / 2)
        func w(_ t: String) -> CGFloat { EHDraw.size(t, tagFont).width + 14 }
        func fit(_ s: String) -> String {
            guard w(s) > cell else { return s }
            // 先砍到 48 个字再量：量字宽的循环是平方级的，超长的值会把整页卡死
            var t = String(s.prefix(48))
            while t.count > 2, w(t + "…") > cell { t.removeLast() }
            return t + "…"
        }
        let maxCells = 6
        var rows: [[(String, FDTodoTagChip?, CGFloat)]] = []
        var i = 0
        while i < tags.count, rows.count < 3 {
            var row: [(String, FDTodoTagChip?, CGFloat)] = []
            for _ in 0..<2 {
                guard i < tags.count else { break }
                if i == maxCells - 1, tags.count > maxCells {
                    let more = "+\(tags.count - (maxCells - 1))"
                    row.append((more, nil, w(more)))
                    i = tags.count
                    break
                }
                let text = fit(tags[i].label)
                row.append((text, tags[i], w(text)))
                i += 1
            }
            if !row.isEmpty { rows.append(row) }
        }
        return rows
    }

    /// 标签这一块占多高
    static func tagsHeight(_ tags: [FDTodoTagChip], width: CGFloat) -> CGFloat {
        let n = tagRows(tags, width: width).count
        return n == 0 ? 0 : CGFloat(n) * tagRowH + 5
    }

    /// 自检用：卡上实际画出来的标签
    func debugTagTexts() -> [String] {
        MPBoardCard.tagRows(tagItems, width: bounds.width).flatMap { $0.map { $0.0 } }
    }
    /// 豆包（办公模式）· 2026-12-14：鼠标移上来 / 移开（弹这条线索的说明用）
    var onHover: ((MPBoardCard, Bool) -> Void)?
    /// 豆包（办公模式）· 2026-12-14：已收尾的卡上有个「归档」小按钮 —— 点了就归档，页面上再也看不到
    var canArchive = false
    var onArchive: (() -> Void)?
    private var archiveRect: NSRect = .zero
    private var hover = false
    /// 豆包（办公模式）· 2026-12-15：图片待办在卡上带一张缩略图（点开看大图）；读不到图就没有
    private let thumbImg: NSImage?
    private var thumbRect: NSRect = .zero
    /// 点缩略图（不设就自己在应用内开大图预览）
    var onPreview: (() -> Void)?
    /// 缩略图那一块的高度
    static let thumbH: CGFloat = 84

    /// 自检用：卡上缩略图实际占的矩形（没图就是空矩形）
    var debugThumbRect: NSRect { thumbRect }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    static func height(for it: FDFlowIssue, width: CGFloat, text: String? = nil,
                       tags: [FDTodoTagChip] = []) -> CGFloat {
        let th = mpTextHeight(text ?? it.text, MPG.font(12.5, .medium), width - 26, maxLines: 4)
        // 豆包（办公模式）· 2026-12-15：图片待办多出缩略图那一块
        // 豆包（办公模式）· 2026-12-17：有标签再让出标签那一块
        return 10 + th + tagsHeight(tags, width: width) + 6
            + (FDImagePreview.available(it.image) ? thumbH + 8 : 0) + 20 + 9
    }

    init(issue: FDFlowIssue) {
        self.issue = issue
        displayText = issue.text
        if let p = issue.image { thumbImg = FDImagePreview.thumb(at: p, maxSide: 320) } else { thumbImg = nil }
        super.init(frame: .zero)
        wantsLayer = true
        spot.onChange = { [weak self] in self?.needsDisplay = true }
        if let l = layer { beam.attach(to: l) }
        // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 卡片的边缘是一圈清玻璃斜面（位置变了才重新取样）
        lens.host = self
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        beam.layout(in: bounds, radius: 12)
    }

    func setSelected(_ on: Bool) {
        guard selected != on else { return }
        selected = on
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if canArchive, archiveRect.contains(p) { onArchive?(); return }
        // 豆包（办公模式）· 2026-12-17：点在标签上 = 按这个标签筛（不拖卡、不开详情）
        if let hit = tagRects.first(where: { $0.rect.contains(p) }) { onTagTap?(hit.chip); return }
        // 豆包（办公模式）· 2026-12-15：点在缩略图上 = 开大图预览，不算拖卡
        if thumbRect.contains(p) {
            if let f = onPreview { f() } else { _ = FDImagePreview.open(path: issue.image ?? "") }
            return
        }
        onPress?(self, event)
    }

    override func mouseEntered(with event: NSEvent) {
        hover = true
        needsDisplay = true
        spot.enter(convert(event.locationInWindow, from: nil))
        onHover?(self, true)
    }

    override func mouseMoved(with event: NSEvent) {
        spot.move(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        needsDisplay = true
        spot.exit()
        onHover?(self, false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    private func chips() -> [(String, NSColor)] {
        var out: [(String, NSColor)] = []
        // 豆包（办公模式）· 2026-12-15：关键角色排最前 —— 放不下别的角标时它也留在卡上
        if let p = personText, !p.isEmpty { out.append((p, MPG.text2)) }
        if let b = threadBadge, !b.isEmpty { out.append(("🧵 " + b, MPG.accent)) }
        switch issue.assignee {
        case .none: out.append(("未指派", MPG.text3))
        case .me: out.append(("我", MPG.text2))
        case .agent(let id): out.append(("🤖 " + FDTodoFlow.shared.spec(id).name, MPG.accent))
        }
        if let r = issue.lastRun {
            switch r.state {
            case "running": out.append(("运行中 · 第 \(r.attempt) 次", MPG.accent))
            case "queued": out.append((r.reason != nil ? "排队中 · 等运行时" : "排队中", MPG.amber))
            case "succeeded": out.append(("已交付", MPG.green))
            case "failed", "timeout": out.append(("第 \(r.attempt) 次失败", MPG.red))
            case "cancelled": out.append(("运行已取消", MPG.text3))
            default: break
            }
        }
        if issue.status == .backlog { out.append(("待排期", MPG.text3)) }
        if issue.status == .cancelled { out.append(("已取消", MPG.text3)) }
        if let b = issue.blockedReason, !b.isEmpty { out.append(("卡在：" + b, MPG.red)) }
        return out
    }

    /// 底部这一行画哪些角标：从左往右排，排不下就不画。
    /// 豆包（办公模式）· 2026-12-15：这一行在改「松手并入」那次被删掉了（卡片下面空着一行），现在补回来；
    /// 关键角色排最前，名字太长就截短，始终留在卡上。
    private func visibleChips() -> [(String, NSColor, NSFont)] {
        let all = chips()
        guard !all.isEmpty else { return [] }
        let hasPerson = !(personText ?? "").isEmpty
        var x: CGFloat = 14
        // 右下角可能被「松手并入」或选择框的勾占着
        let rightLimit: CGFloat
        if mergeHot > 0 {
            rightLimit = bounds.width - 8 - (EHDraw.size("松手并入", MPG.font(10.5, .semibold)).width + 14) - 6
        } else if multiSelected {
            rightLimit = bounds.width - 32
        } else {
            rightLimit = bounds.width - 8
        }
        var out: [(String, NSColor, NSFont)] = []
        for (i, chip) in all.enumerated() {
            let f = MPG.font(10.5, (i == 0 && hasPerson) ? .semibold : .medium)
            var text = String(chip.0.prefix(48))
            var w = EHDraw.size(text, f).width + 14
            if x + w > rightLimit {
                // 第一个是关键角色：放不下就截短名字；别的角标直接不画
                guard i == 0, rightLimit - x >= 56 else { break }
                let room = rightLimit - x - 14 - EHDraw.size("…", f).width
                while text.count > 2, EHDraw.size(text, f).width > room { text = String(text.dropLast()) }
                text += "…"
                w = EHDraw.size(text, f).width + 14
            }
            out.append((text, chip.1, f))
            x += w + 5
        }
        return out
    }

    /// 自检用：卡片底部这一行实际画出来的角标
    func debugChipTexts() -> [String] { visibleChips().map { $0.0 } }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：DawnUI 的卡片 = 近黑渐变 + 内描边；选中 = 浅色描边；多选 = 橙色描边
            if multiSelected {
                MPDawn.s2.setFill()
                path.fill()
                MPDawn.accent.setStroke()
                path.lineWidth = 1.5
                path.stroke()
            } else if selected {
                MPDawn.s3.setFill()
                path.fill()
                MPDawn.hi.setStroke()
                path.lineWidth = 1.5
                path.stroke()
            } else {
                MPDawn.tile(r, radius: 12,
                            top: hover ? MPDawn.s2 : MPDawn.hex(0x18, 0x18, 0x1b),
                            bottom: hover ? MPDawn.s1 : MPDawn.hex(0x11, 0x11, 0x13),
                            stroke: hover ? MPDawn.ln3 : MPDawn.hex(0x2a, 0x2a, 0x2e))
            }
        } else {
            (selected ? MPG.pill : (multiSelected ? MPG.accentSoft : (hover ? MPG.cardHi : MPG.card))).setFill()
            path.fill()
            if multiSelected {
                MPG.accent.setStroke()
                path.lineWidth = 2
            } else {
                (selected ? MPG.accent.withAlphaComponent(0.55) : MPG.hair).setStroke()
                path.lineWidth = 1
            }
            path.stroke()
            // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 边缘一圈清玻璃斜面 + 左上高光 + 右下暗线
            MPGlassLens.draw(in: bounds, radius: 12, of: self, kind: .card,
                             image: lens.image(for: self, rect: bounds, radius: 12, kind: .card),
                             dark: MPSkin.active.isDark)
        }

        // 豆包（办公模式）· 2026-12-16：聚光 —— 面上的一团柔光 + 被照亮的那段边（画在正文下面）
        MPSpot.draw(in: bounds, radius: 12, at: spot.point, strength: spot.value)

        let bar = NSBezierPath(roundedRect: NSRect(x: 6, y: 8, width: 3, height: max(8, bounds.height - 16)),
                               xRadius: 1.5, yRadius: 1.5)
        issue.status.color.setFill()
        bar.fill()

        let th = mpTextHeight(displayText, MPG.font(12.5, .medium), bounds.width - 26, maxLines: 4)
        let textRect = NSRect(x: 14, y: 9, width: bounds.width - 26, height: th + 1)
        NSAttributedString(string: displayText, attributes: [
            .font: MPG.font(12.5, .medium), .foregroundColor: MPG.text
        ]).draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])

        // 豆包（办公模式）· 2026-12-17：标签（客户 / 项目 / 型号 / feature）—— 正文下面，点一下按它筛
        let rows = MPBoardCard.tagRows(tagItems, width: bounds.width)
        var rects: [(NSRect, FDTodoTagChip)] = []
        var ty = 9 + th + 5
        for row in rows {
            var tx: CGFloat = 14
            for (text, chip, w) in row {
                let r = NSRect(x: tx, y: ty, width: w, height: MPBoardCard.tagRowH - 1)
                let on = chip.flatMap { c in activeTag.map { $0.sameAs(c) } } ?? false
                let color = chip.map { MPBoardCard.tagColor($0.kind) } ?? MPG.text3
                let rad: CGFloat = MPDawn.on ? 6 : 8.5
                let pill = NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad)
                if MPDawn.on {
                    (on ? color.withAlphaComponent(0.38) : MPDawn.s3).setFill()
                } else {
                    color.withAlphaComponent(on ? 0.26 : 0.12).setFill()
                }
                pill.fill()
                if on {
                    color.setStroke()
                    pill.lineWidth = 1
                    pill.stroke()
                }
                let sz = EHDraw.size(text, MPBoardCard.tagFont)
                EHDraw.line(text, MPBoardCard.tagFont, color, x: tx + 7,
                            y: r.minY + (r.height - sz.height) / 2 + 0.5)
                if let chip { rects.append((r, chip)) }
                tx += w + 5
            }
            ty += MPBoardCard.tagRowH
        }
        tagRects = rects
        let tagsH = rows.isEmpty ? 0 : CGFloat(rows.count) * MPBoardCard.tagRowH + 5

        // 豆包（办公模式）· 2026-12-15：图片待办的缩略图（点在上面开大图预览，不算拖卡）
        if let ti = thumbImg {
            let availW = bounds.width - 28
            let fr = FDImagePreview.fit(size: ti.size, in: NSSize(width: availW, height: MPBoardCard.thumbH))
            let r = NSRect(x: 14 + fr.minX, y: 9 + th + tagsH + 6, width: fr.width, height: fr.height)
            thumbRect = r
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).addClip()
            ti.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                    hints: [.interpolation: NSImageInterpolation.high])
            NSGraphicsContext.restoreGraphicsState()
            let bp = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            (MPDawn.on ? MPDawn.ln3 : MPG.hair).setStroke()
            bp.lineWidth = 1
            bp.stroke()
        } else {
            thumbRect = .zero
        }

        // 底部角标（豆包（办公模式）· 2026-12-15：补回来；关键角色排最前，始终留在卡上）
        var cx: CGFloat = 14
        let cy = bounds.height - 9 - 18
        for (s, c, f) in visibleChips() {
            let w = EHDraw.size(s, f).width + 14
            // 豆包（办公模式）· 2026-12-15：DawnUI 的角标是 s3 的小方块，不是带色的胶囊
            let rad: CGFloat = MPDawn.on ? 6 : 9
            let pill = NSBezierPath(roundedRect: NSRect(x: cx, y: cy, width: w, height: 18),
                                    xRadius: rad, yRadius: rad)
            if MPDawn.on { MPDawn.s3.setFill() } else { c.withAlphaComponent(0.13).setFill() }
            pill.fill()
            let sz = EHDraw.size(s, f)
            EHDraw.line(s, f, c, x: cx + 7, y: cy + (18 - sz.height) / 2 + 0.5)
            cx += w + 5
        }

        // 聚拢目标（豆包（办公模式）· 2026-12-14）：拖着的卡压在这张卡上，松手就并进来
        // 边框加粗 + 右下角「松手并入」，不再有停住自动合并的进度环
        if mergeHot > 0 {
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12)
            MPG.accent.setStroke()
            ring.lineWidth = 2.5
            ring.stroke()
            let f = MPG.font(10.5, .semibold)
            let t = "松手并入"
            let w = EHDraw.size(t, f).width + 14
            let py = bounds.height - 9 - 18
            MPG.accent.setFill()
            NSBezierPath(roundedRect: NSRect(x: bounds.width - 8 - w, y: py, width: w, height: 18),
                         xRadius: MPDawn.on ? 6 : 9, yRadius: MPDawn.on ? 6 : 9).fill()
            let sz = EHDraw.size(t, f)
            EHDraw.line(t, f, MPG.ink, x: bounds.width - 8 - w + 7, y: py + (18 - sz.height) / 2 + 0.5)
        }
        // 被选择框选中：右下角打个勾
        if multiSelected, mergeHot == 0 {
            let c = NSPoint(x: bounds.width - 17, y: bounds.height - 18)
            if MPDawn.on {
                MPDawn.pri.setFill()
                NSBezierPath(roundedRect: NSRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18),
                             xRadius: 5, yRadius: 5).fill()
            } else {
                MPG.accent.setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)).fill()
            }
            let ck = NSBezierPath()
            ck.move(to: NSPoint(x: c.x - 4.5, y: c.y + 0.5))
            ck.line(to: NSPoint(x: c.x - 1.2, y: c.y - 3))
            ck.line(to: NSPoint(x: c.x + 4.8, y: c.y + 3.6))
            (MPDawn.on ? MPDawn.priInk : MPG.ink).setStroke()
            ck.lineWidth = 1.8
            ck.lineCapStyle = .round
            ck.lineJoinStyle = .round
            ck.stroke()
        }
        // 豆包（办公模式）· 2026-12-14：已收尾的卡，鼠标移上来时右上角出现「归档」
        if canArchive, hover, mergeHot == 0, !multiSelected {
            let f = MPG.font(10.5, .semibold)
            let t = "归档"
            let w = EHDraw.size(t, f).width + 16
            archiveRect = NSRect(x: bounds.width - 8 - w, y: 7, width: w, height: 18)
            let pill = NSBezierPath(roundedRect: archiveRect,
                                    xRadius: MPDawn.on ? 6 : 9, yRadius: MPDawn.on ? 6 : 9)
            MPG.pill.setFill()
            pill.fill()
            MPG.accent.withAlphaComponent(0.6).setStroke()
            pill.lineWidth = 1
            pill.stroke()
            let sz = EHDraw.size(t, f)
            EHDraw.line(t, f, MPG.accent, x: archiveRect.minX + 8,
                        y: archiveRect.minY + (18 - sz.height) / 2 + 0.5)
        } else {
            archiveRect = .zero
        }
    }
}

// MARK: - 一列

final class MPBoardColumn: NSView {
    let index: Int
    let title: String
    let statuses: [FDFlowStatus]
    var isDropTarget = false { didSet { needsDisplay = true } }

    private let head = NSTextField(labelWithString: "")
    /// 豆包（办公模式）· 2026-12-14：列头上的小按钮（已完成列用：全部归档）
    private let headBtn = MPTapButton(title: "")
    private let scroll = NSScrollView()
    private let doc = MPFlipped()
    private var cards: [MPBoardCard] = []
    /// 豆包（办公模式）· 2026-12-16：液态玻璃边缘的透镜缓存
    private let lens = MPGlassLensCache()

    /// 豆包（办公模式）· 2026-12-14：在列的空白处按下（看板用它开始框选）
    var onBlankPress: ((NSEvent) -> Void)?
    /// 豆包（办公模式）· 2026-12-14：列头小按钮被点了
    var onHeadTap: (() -> Void)?
    var headButtonTitle: String? {
        didSet {
            headBtn.setTitle(headButtonTitle ?? "")
            headBtn.isHidden = (headButtonTitle == nil)
            needsLayout = true
        }
    }

    override var isFlipped: Bool { true }
    var cardViews: [MPBoardCard] { cards }

    init(index: Int, title: String, statuses: [FDFlowStatus]) {
        self.index = index
        self.title = title
        self.statuses = statuses
        super.init(frame: .zero)
        wantsLayer = true
        head.font = MPG.font(13, .semibold)
        head.textColor = MPG.text2
        head.lineBreakMode = .byTruncatingTail
        addSubview(head)
        headBtn.isHidden = true
        headBtn.onTap = { [weak self] in self?.onHeadTap?() }
        addSubview(headBtn)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        doc.onMouseDown = { [weak self] ev in self?.onBlankPress?(ev) }
        addSubview(scroll)
        lens.host = self
    }

    required init?(coder: NSCoder) { fatalError() }

    func setCards(_ items: [FDFlowIssue], selected: String?, badges: [String: String] = [:],
                  titles: [String: String] = [:], persons: [String: String] = [:],
                  tags: [String: [FDTodoTagChip]] = [:], activeTag: FDTodoTagChip? = nil,
                  multi: Set<String> = [], archivable: Bool = false) {
        cards.forEach { $0.removeFromSuperview() }
        cards = items.map { MPBoardCard(issue: $0) }
        for c in cards {
            c.threadBadge = badges[c.issue.key]
            if let t = titles[c.issue.key], !t.isEmpty { c.displayText = t }
            c.personText = persons[c.issue.key]
            // 豆包（办公模式）· 2026-12-17：卡上的标签（客户 / 项目 / 型号 / feature）
            c.tagItems = tags[c.issue.key] ?? []
            c.activeTag = activeTag
            c.multiSelected = multi.contains(c.issue.key)
            c.canArchive = archivable
            doc.addSubview(c)
        }
        head.stringValue = "\(title) · \(items.count)"
        // 豆包（办公模式）· 2026-12-15：DawnUI 的列头是字距拉开的小标题
        if MPDawn.on { head.attributedStringValue = MPDawn.cap(head.stringValue, size: 10.5, color: MPDawn.mu) }
        layoutCards()
        applySelection(selected, multi: multi)
    }

    /// 豆包（办公模式）· 2026-12-14：这个点（列坐标）下面压着哪张卡（拖动聚拢时找目标用）
    func card(at p: NSPoint) -> MPBoardCard? {
        guard !isHidden, scroll.frame.contains(p) else { return nil }
        let q = doc.convert(p, from: self)
        return cards.first { $0.frame.contains(q) }
    }

    func applySelection(_ key: String?, multi: Set<String> = []) {
        for c in cards {
            c.setSelected(c.issue.key == key)
            c.multiSelected = multi.contains(c.issue.key)
        }
    }

    /// 豆包（办公模式）· 2026-12-14：选择框（列坐标）碰到的卡；滚出可视范围的不算
    func cards(intersecting r: NSRect) -> [MPBoardCard] {
        guard !isHidden else { return [] }
        let vis = r.intersection(scroll.frame)
        guard !vis.isNull, vis.width > 0, vis.height > 0 else { return [] }
        let q = doc.convert(vis, from: self)
        return cards.filter { $0.frame.intersects(q) }
    }

    /// 豆包（办公模式）· 2026-12-14：列里最后一张卡下面的一点空白（列坐标）；没有空白就 nil
    func blankPointBelowCards() -> NSPoint? {
        guard !isHidden else { return nil }
        let bottom = cards.map { $0.frame.maxY }.max() ?? 0
        let y = max(bottom + 14, scroll.frame.height - 12)
        guard y < scroll.frame.maxY - 2 else { return nil }
        let q = doc.convert(NSPoint(x: scroll.bounds.midX, y: y), from: self)
        guard !cards.contains(where: { $0.frame.contains(q) }) else { return nil }
        return convert(q, from: doc)
    }

    override func mouseDown(with event: NSEvent) {
        if let h = onBlankPress { h(event) } else { super.mouseDown(with: event) }
    }

    /// 豆包（办公模式）· 2026-12-17：标签变了也只改卡上的标签再重排 —— 卡的高度要跟着标签行数变
    func layoutCards() {
        let w = max(120, bounds.width - 16)
        var y: CGFloat = 8
        for c in cards {
            let h = MPBoardCard.height(for: c.issue, width: w, text: c.displayText, tags: c.tagItems)
            c.frame = NSRect(x: 8, y: y, width: w, height: h)
            y += h + 8
        }
        doc.frame = NSRect(x: 0, y: 0, width: max(120, bounds.width), height: max(y, bounds.height - 38))
    }

    override func layout() {
        super.layout()
        let hb: CGFloat = headBtn.isHidden ? 0 : 88
        head.frame = NSRect(x: 14, y: 10, width: max(60, bounds.width - 28 - hb), height: 20)
        if hb > 0 { headBtn.frame = NSRect(x: bounds.width - 12 - 80, y: 6, width: 80, height: 26) }
        scroll.frame = NSRect(x: 0, y: 38, width: max(120, bounds.width), height: max(60, bounds.height - 38))
        layoutCards()
    }

    override func draw(_ dirtyRect: NSRect) {
        let rr: CGFloat = MPDawn.on ? 14 : 18
        let r = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: rr, yRadius: rr)
        (isDropTarget ? MPG.accentSoft : MPG.well).setFill()
        r.fill()
        (isDropTarget ? MPG.accent.withAlphaComponent(0.65) : MPG.hair).setStroke()
        r.lineWidth = isDropTarget ? 1.5 : 1
        r.stroke()
        // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 列的边缘是一圈更宽的清玻璃斜面，
        // 斜带从底板穿过去时会被折弯
        if !MPDawn.on {
            MPGlassLens.draw(in: bounds, radius: rr, of: self, kind: .column,
                             image: lens.image(for: self, rect: bounds, radius: rr, kind: .column),
                             dark: MPSkin.active.isDark)
        }
    }
}

// MARK: - 详情抽屉

final class MPIssueDrawer: NSView {
    var onChanged: (() -> Void)?
    var onOpenSource: ((FDFlowIssue) -> Void)?
    /// 豆包（办公模式）· 2026-12-14：改状态交给看板（合并显示时整条线索一起改）
    var onStatus: ((FDFlowStatus, FDFlowIssue) -> Void)?
    /// 点线索里的某条成员 → 看板切到那张卡
    var onSelectKey: ((String) -> Void)?
    /// 豆包（办公模式）· 2026-12-14：已收尾的 → 归档（页面上再也看不到它）
    var onArchive: ((FDFlowIssue) -> Void)?
    /// 能并进来的待办（看板给：清单里的全部）
    var candidates: (() -> [FDTodo])?
    /// 豆包（办公模式）· 2026-12-15：改标题前后（看板自己改状态时不对账，这里同理）
    var onRenaming: ((Bool) -> Void)?
    /// 豆包（办公模式）· 2026-12-15：改成功了 —— 旧主键 → 新主键（看板要把选中的卡切到新主键上）
    var onRenamed: ((String, String) -> Void)?

    private let scroll = NSScrollView()
    private let doc = MPFlipped()
    private var key: String?
    /// 豆包（办公模式）· 2026-12-16：正在从卡片原位展开 / 原路收回（期间不按当前宽度重排内容）
    var isMorphing = false
    /// 内容的透明度（展开 / 收回途中跟着进度走）
    var contentAlpha: CGFloat {
        get { scroll.alphaValue }
        set { scroll.alphaValue = newValue }
    }
    private var expanded: Set<String> = []
    private var editingThread = false
    /// 豆包（办公模式）· 2026-12-15：正在改这条待办自己的标题（线索的标题在下面单独改）
    private var editingTitle = false
    private var renameDraft = ""
    private var renameError: String?
    private var y: CGFloat = 14
    private var builtWidth: CGFloat = -1
    private let pad: CGFloat = 16

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        // 原位展开 / 收回途中：内容保持最终宽度，只是被滚动区裁着露出一角
        let docW = (isMorphing && builtWidth > 60) ? builtWidth : bounds.width
        doc.frame = NSRect(x: 0, y: 0, width: docW, height: max(doc.frame.height, bounds.height))
        guard !isMorphing else { return }
        // 宽度变了（比如刚进页、窗口拉大）就按新宽度重排一遍
        if abs(builtWidth - bounds.width) > 0.5, bounds.width > 60 {
            rebuild(FDTodoFlow.shared.issue(key ?? ""))
        }
    }

    func show(_ it: FDFlowIssue?) {
        if it?.key != key {
            expanded.removeAll()
            editingThread = false
            editingTitle = false
            renameDraft = ""
            renameError = nil
        }
        key = it?.key
        rebuild(it)
    }

    // MARK: 搭

    private func put(_ v: NSView, _ h: CGFloat, gap: CGFloat = 8, x: CGFloat? = nil, w: CGFloat? = nil) {
        let cw = w ?? (bounds.width - pad * 2)
        v.frame = NSRect(x: x ?? pad, y: y, width: cw, height: h)
        doc.addSubview(v)
        y += h + gap
    }

    private func sectionTitle(_ s: String) {
        let l = NSTextField(labelWithString: s)
        l.font = MPG.font(11.5, .semibold)
        l.textColor = MPG.text3
        put(l, 16, gap: 6)
    }

    /// 一排小按钮，排不下就换行
    private func putButtons(_ acts: [NSButton], cw: CGFloat) {
        guard !acts.isEmpty else { return }
        var x: CGFloat = 0
        var rowY = y
        let rowH: CGFloat = 28
        for b in acts {
            let w = EHDraw.size(b.title, MPG.font(12.5, .medium)).width + 28
            if x + w > cw { x = 0; rowY += rowH + 6 }
            b.frame = NSRect(x: pad + x, y: rowY, width: w, height: rowH)
            doc.addSubview(b)
            x += w + 6
        }
        y = rowY + rowH + 12
    }

    private func rebuild(_ it: FDFlowIssue?) {
        doc.subviews.forEach { $0.removeFromSuperview() }
        builtWidth = bounds.width
        y = 14
        let flow = FDTodoFlow.shared
        guard let it, let key else {
            let l = mpWrapLabel("点一张卡看详情。\n\n拖卡换列 = 改状态：\n待办 → 进行中 → 待评审 → 已完成\n\n派给智能体的待办会自动排队、开工；智能体交付后停在「待评审」，你点「评审通过」才算完成。",
                                MPG.font(12.5), MPG.text3, bounds.width - pad * 2)
            put(l, l.frame.height)
            doc.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(y + 10, bounds.height))
            return
        }
        let cw = bounds.width - pad * 2

        // 豆包（办公模式）· 2026-12-15：这条待办自己的标题 —— 右上角「改标题」可以改
        // （改的是源头：剪藏待办那一行 / 飞书收进来的那条消息；线索的名字在下面单独改）
        if editingTitle {
            let tw = MPGlassWell(frame: NSRect(x: 0, y: 0, width: cw, height: 30))
            let tf = NSTextField(string: renameDraft.isEmpty ? it.text : renameDraft)
            tf.font = MPG.font(13, .medium)
            tf.placeholderString = "这条待办的标题"
            tf.target = self
            tf.action = #selector(MPIssueDrawer.titleEntered(_:))
            tw.embed(tf)
            put(tw, 30, gap: 6)
            if let e = renameError, !e.isEmpty {
                let el = mpWrapLabel(e, MPG.font(11.5), MPG.red, cw)
                put(el, el.frame.height, gap: 6)
            }
            let save = MPAccentButton(title: "保存")
            save.onTap = { [weak self] in self?.commitTitle(tf.stringValue, it: it) }
            let cancel = MPTapButton(title: "取消")
            cancel.onTap = { [weak self] in
                self?.editingTitle = false
                self?.renameDraft = ""
                self?.renameError = nil
                self?.rebuild(flow.issue(key))
            }
            putButtons([save, cancel], cw: cw)
        } else {
            let editW = EHDraw.size("✏️ 改标题", MPG.font(12.5, .medium)).width + 28
            let title = mpWrapLabel(it.text, MPG.font(14, .semibold), MPG.text, max(120, cw - editW - 8))
            put(title, title.frame.height, gap: 4)
            let edit = MPTapButton(title: "✏️ 改标题")
            edit.frame = NSRect(x: pad + cw - editW, y: 14, width: editW, height: 24)
            edit.onTap = { [weak self] in
                self?.editingTitle = true
                self?.renameDraft = it.text
                self?.renameError = nil
                self?.rebuild(flow.issue(key))
            }
            doc.addSubview(edit)
        }
        var metaText = it.noteTitle.isEmpty ? it.source : "\(it.source) · \(it.noteTitle)"
        metaText += " · 更新于 " + FDTodoFlow.stamp(it.updatedAt)
        let meta = mpWrapLabel(metaText, MPG.font(11), MPG.text3, cw, maxLines: 2)
        put(meta, meta.frame.height, gap: 12)

        // 豆包（办公模式）· 2026-12-15：图片待办 —— 抽屉里直接预览（点开看大图）
        if let p = it.image, let img = FDImagePreview.image(at: p) {
            let maxH: CGFloat = 220
            let h = min(maxH, max(60, cw * img.size.height / max(1, img.size.width)))
            let thumb = FDImageThumb(image: img, path: p)
            thumb.radius = 8
            put(thumb, h, gap: 12)
        }

        // 豆包（办公模式）· 2026-12-14：关键角色 —— 除了我之外，这件事最该找谁
        buildKeyPerson(it, cw: cw)
        buildTags(it, cw: cw)

        // 豆包（办公模式）· 2026-12-14：线索（同一件事的几条待办 + 补充说明）
        buildThread(it, key: key, cw: cw)

        // 状态
        sectionTitle("状态")
        var x: CGFloat = 0
        var rowY = y
        let rowH: CGFloat = 28
        for s in FDFlowStatus.allCases {
            let t = (s == it.status ? "● " : "") + s.label
            let w = EHDraw.size(t, MPG.font(12.5, .medium)).width + 26
            if x + w > cw { x = 0; rowY += rowH + 6 }
            let b = MPTapButton(title: t)
            b.frame = NSRect(x: pad + x, y: rowY, width: w, height: rowH)
            b.onTap = { [weak self] in self?.applyStatus(s, it: it) }
            doc.addSubview(b)
            x += w + 6
        }
        y = rowY + rowH + 12

        // 指派
        sectionTitle("指派")
        let pop = MPPopup()
        let specs = flow.specs()
        let rts = flow.runtimes()
        var titles = ["未指派", "我"]
        for sp in specs {
            let rt = rts.first { $0.id == sp.id }
            titles.append(sp.name + (rt?.online == true ? "（在线）" : "（未安装）"))
        }
        pop.addItems(withTitles: titles)
        switch it.assignee {
        case .none: pop.selectItem(at: 0)
        case .me: pop.selectItem(at: 1)
        case .agent(let id): pop.selectItem(at: 2 + (specs.firstIndex { $0.id == id } ?? 0))
        }
        pop.onPick = { [weak self] i in
            if i == 0 { flow.assign(.none, key: key) }
            else if i == 1 { flow.assign(.me, key: key) }
            else if i - 2 < specs.count { flow.assign(.agent(specs[i - 2].id), key: key) }
            self?.onChanged?()
        }
        put(pop, 28, gap: 8)
        if case .agent(let id) = it.assignee {
            let sp = flow.spec(id)
            let rt = rts.first { $0.id == id }
            let hint = rt?.online == true
                ? "已指派给 \(sp.name)：\(sp.displayCommand)"
                : "本机没检测到 \(sp.bins.first ?? id)，这条会一直排队等你处理；装好之前它不会自己跑。"
            let hl = mpWrapLabel(hint, MPG.font(11), rt?.online == true ? MPG.text3 : MPG.amber, cw)
            put(hl, hl.frame.height, gap: 10)
        }

        // 动作
        let running = it.runningRun
        let queued = it.queuedRun
        var acts: [NSButton] = []
        if it.status == .inReview {
            let ok = MPAccentButton(title: "评审通过")
            ok.onTap = { [weak self] in self?.applyStatus(.done, it: it) }
            acts.append(ok)
            let back = MPTapButton(title: "打回")
            back.onTap = { [weak self] in self?.applyStatus(.todo, it: it) }
            acts.append(back)
        }
        if let r = running {
            let b = MPTapButton(title: "取消运行")
            b.onTap = { flow.cancelRun(key: key, runID: r.id); self.onChanged?() }
            acts.append(b)
        }
        if let r = queued {
            let go = MPAccentButton(title: "开工")
            go.onTap = { flow.startRun(key: key, runID: r.id); self.onChanged?() }
            acts.append(go)
            let b = MPTapButton(title: "撤掉排队")
            b.onTap = { flow.cancelRun(key: key, runID: r.id, why: "手动撤掉排队"); self.onChanged?() }
            acts.append(b)
        }
        if running == nil, queued == nil, let last = it.lastRun,
           last.state == "failed" || last.state == "timeout" || last.state == "cancelled" {
            let b = MPTapButton(title: "重试")
            b.onTap = { _ = flow.retry(key: key); self.onChanged?() }
            acts.append(b)
        }
        if it.status != .done && it.status != .cancelled {
            let b = MPTapButton(title: "标记完成")
            b.onTap = { [weak self] in self?.applyStatus(.done, it: it) }
            acts.append(b)
        } else {
            // 豆包（办公模式）· 2026-12-14：已收尾的可以重新打开（等同于把卡拖回前面的列）
            let b = MPTapButton(title: "重新打开")
            b.onTap = { [weak self] in self?.applyStatus(.todo, it: it) }
            acts.append(b)
            let k = MPTapButton(title: "标为阻塞")
            k.onTap = { [weak self] in self?.applyStatus(.blocked, it: it) }
            acts.append(k)
            // 豆包（办公模式）· 2026-12-14：已收尾的可以归档 —— 页面上再也看不到它
            let a = MPTapButton(title: "归档")
            a.onTap = { [weak self] in self?.onArchive?(it) }
            acts.append(a)
        }
        if !it.noteTitle.isEmpty || it.link != nil {
            let b = MPTapButton(title: "打开来源")
            b.onTap = { [weak self] in self?.onOpenSource?(it) }
            acts.append(b)
        }
        if !acts.isEmpty {
            putButtons(acts, cw: cw)
        }

        // 运行记录
        if !it.runs.isEmpty {
            sectionTitle("运行记录（最近 \(min(5, it.runs.count)) 次）")
            for r in it.runs.suffix(5).reversed() {
                let name = flow.spec(r.agent).name
                let isOpen = expanded.contains(r.id)
                let started = r.startedAt.map { FDTodoFlow.stamp($0) } ?? "未开始"
                var head = (isOpen ? "▾ " : "▸ ") + "\(name) · 第 \(r.attempt) 次 · \(r.stateLabel)"
                head += " · \(started) · \(r.durationText)"
                let hb = MPTapButton(title: head)
                hb.alignment = .left
                hb.onTap = { [weak self] in
                    if isOpen { self?.expanded.remove(r.id) } else { self?.expanded.insert(r.id) }
                    self?.rebuild(flow.issue(key))
                }
                put(hb, 28, gap: 4)
                if let reason = r.reason, !reason.isEmpty {
                    let rl = mpWrapLabel(reason, MPG.font(11), MPG.amber, cw)
                    put(rl, rl.frame.height, gap: 4, x: pad + 8, w: cw - 8)
                }
                if isOpen {
                    if let s = r.summary, !s.isEmpty {
                        let sl = mpWrapLabel("结论：" + s, MPG.font(11.5, .medium), MPG.text2, cw - 8)
                        put(sl, sl.frame.height, gap: 4, x: pad + 8, w: cw - 8)
                    }
                    let lines = r.log.suffix(80).map { l -> String in
                        let t = l.text.count > 300 ? String(l.text.prefix(300)) + "…" : l.text
                        return FDTodoFlow.stamp(l.at) + "  " + t
                    }
                    let text = lines.isEmpty ? "（还没有输出）" : lines.joined(separator: "\n")
                    let f = MPG.mono(10.5)
                    let h = min(260, mpTextHeight(text, f, cw - 20))
                    let box = NSView()
                    box.wantsLayer = true
                    box.layer?.backgroundColor = MPG.inputFill.cgColor
                    box.layer?.cornerRadius = 10
                    box.layer?.borderWidth = 1
                    box.layer?.borderColor = MPG.hair.cgColor
                    box.layer?.masksToBounds = true
                    let ll = mpWrapLabel(text, f, MPG.text2, cw - 20)
                    ll.frame.origin = NSPoint(x: 10, y: 8)
                    box.addSubview(ll)
                    put(box, h + 16, gap: 8, x: pad + 8, w: cw - 8)
                }
            }
            y += 6
        }

        // 活动流
        sectionTitle("活动流（最近 \(min(15, it.events.count)) 条）")
        for e in it.events.suffix(15).reversed() {
            let l = mpWrapLabel("\(FDTodoFlow.stamp(e.at)) · \(e.who) · \(e.text)", MPG.font(11.5),
                                e.kind == "comment" ? MPG.text : MPG.text2, cw)
            put(l, l.frame.height, gap: 6)
        }
        y += 6

        // 评论
        sectionTitle("留一句")
        let well = MPGlassWell(frame: NSRect(x: 0, y: 0, width: cw - 84, height: 30))
        let field = NSTextField(string: "")
        field.placeholderString = it.status == .blocked ? "卡在哪？" : "写给这件事的话"
        field.font = MPG.font(12)
        well.embed(field)
        well.frame = NSRect(x: pad, y: y, width: cw - 84, height: 30)
        doc.addSubview(well)
        let send = MPTapButton(title: "评论")
        send.frame = NSRect(x: pad + cw - 76, y: y, width: 76, height: 30)
        send.onTap = { [weak self] in
            let t = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            flow.comment(key: key, who: "我", text: t)
            self?.onChanged?()
        }
        doc.addSubview(send)
        y += 30 + 16

        doc.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(y, bounds.height))
    }

    // MARK: 关键角色（豆包（办公模式）· 2026-12-14）

    private func buildKeyPerson(_ it: FDFlowIssue, cw: CGFloat) {
        let t = it.todo
        let p = FDKeyPerson.person(for: t)
        sectionTitle("关键角色（除了我之外最该找谁）")
        var line = "未识别"
        if let p, !p.name.isEmpty {
            line = p.name
            if let d = p.detail, !d.isEmpty { line += " · " + d }
            line += "（\(FDKeyPerson.byLabel(p.by))）"
        } else if p?.by == "ai" {
            line = "AI 看过了：没有关键角色"
        }
        let l = mpWrapLabel(line, MPG.font(12.5, .medium), MPG.text, cw)
        put(l, l.frame.height, gap: 6)

        let well = MPGlassWell(frame: NSRect(x: 0, y: 0, width: cw - 150, height: 30))
        let f = NSTextField(string: p?.name ?? "")
        f.font = MPG.font(12)
        f.placeholderString = "手动填名字"
        well.embed(f)
        well.frame = NSRect(x: pad, y: y, width: cw - 150, height: 30)
        doc.addSubview(well)
        let save = MPTapButton(title: "保存")
        save.frame = NSRect(x: pad + cw - 144, y: y, width: 66, height: 30)
        save.onTap = { [weak self] in
            FDKeyPerson.setManual(f.stringValue, for: t)
            self?.onChanged?()
        }
        doc.addSubview(save)
        // 飞书来源：重新查一次通讯录；剪藏的：让模型再抽一次
        let fromLark = FDLarkInbox.isInbox(t)
        let ask = MPTapButton(title: fromLark ? "查通讯录" : "AI 识别")
        ask.frame = NSRect(x: pad + cw - 72, y: y, width: 72, height: 30)
        ask.onTap = { [weak self] in
            if fromLark, let id = p?.openID { FDKeyPerson.enrich(id, force: true) }
            else if fromLark { FDKeyPerson.request(t, refresh: true) }
            else { FDKeyPerson.request(t, refresh: true) }
            self?.onChanged?()
        }
        doc.addSubview(ask)
        y += 30 + 12
    }

    // MARK: 标签（豆包（办公模式）· 2026-12-17）

    private func buildTags(_ it: FDFlowIssue, cw: CGFloat) {
        let t = it.todo
        let s = FDTodoTags.tags(for: t)
        sectionTitle("标签（哪个客户 · 哪个项目 · 什么型号 · 讨论哪块 feature）")
        var line = "还没认"
        if let s {
            line = s.slots.isEmpty ? "认过了：没有可贴的标签"
                : s.slots.map { "\($0.0.label) \($0.1)" }.joined(separator: " · ")
            line += "（\(FDTodoTags.byLabel(s.by))）"
        }
        let l = mpWrapLabel(line, MPG.font(12.5, .medium), MPG.text, cw)
        put(l, l.frame.height, gap: 6)

        var fields: [FDTodoTagKind: NSTextField] = [:]
        let fw = (cw - 8) / 2
        for (i, k) in FDTodoTagKind.allCases.enumerated() {
            let well = MPGlassWell(frame: NSRect(x: 0, y: 0, width: fw, height: 30))
            let f = NSTextField(string: s?.value(k) ?? "")
            f.font = MPG.font(12)
            f.placeholderString = k.label
            well.embed(f)
            well.frame = NSRect(x: pad + CGFloat(i % 2) * (fw + 8), y: y + CGFloat(i / 2) * 36,
                                width: fw, height: 30)
            doc.addSubview(well)
            fields[k] = f
        }
        y += 2 * 36 + 2
        let save = MPTapButton(title: "保存")
        save.frame = NSRect(x: pad, y: y, width: 66, height: 30)
        save.onTap = { [weak self] in
            var v: [FDTodoTagKind: String] = [:]
            for (k, f) in fields { v[k] = f.stringValue }
            FDTodoTags.setManual(v, for: t)
            self?.onChanged?()
        }
        doc.addSubview(save)
        let ask = MPTapButton(title: "AI 识别")
        ask.frame = NSRect(x: pad + 72, y: y, width: 76, height: 30)
        ask.onTap = { [weak self] in
            FDTodoTags.request(t, refresh: true)
            self?.onChanged?()
        }
        doc.addSubview(ask)
        let hint = NSTextField(labelWithString: "手填的会钉住；「AI 识别」重新认一遍")
        hint.font = MPG.font(11)
        hint.textColor = MPG.text3
        hint.lineBreakMode = .byTruncatingTail
        hint.frame = NSRect(x: pad + 156, y: y + 7, width: max(60, cw - 156), height: 16)
        doc.addSubview(hint)
        y += 30 + 12
    }

    // MARK: 改这条待办自己的标题（豆包（办公模式）· 2026-12-15）

    @objc private func titleEntered(_ sender: NSTextField) {
        guard let key, let it = FDTodoFlow.shared.issue(key) else { return }
        commitTitle(sender.stringValue, it: it)
    }

    private func commitTitle(_ raw: String, it: FDFlowIssue) {
        onRenaming?(true)
        let r = FDTodoRename.rename(it.todo, to: raw)
        onRenaming?(false)
        if r.ok, r.changed {
            editingTitle = false
            renameDraft = ""
            renameError = nil
            if let onRenamed {
                onRenamed(it.key, r.newKey)
            } else {
                key = r.newKey
                rebuild(FDTodoFlow.shared.issue(r.newKey))
            }
            return
        }
        if r.ok {                               // 没改：当作取消
            editingTitle = false
            renameDraft = ""
            renameError = nil
            rebuild(FDTodoFlow.shared.issue(it.key))
            return
        }
        renameError = r.message
        renameDraft = FDTodoConclusion.oneLine(raw)
        rebuild(FDTodoFlow.shared.issue(it.key))
    }

    // MARK: 自检用（改标题 · 豆包（办公模式）· 2026-12-15）

    func debugEditButton() -> Bool {
        doc.subviews.contains { b in (b as? NSButton)?.title.contains("改标题") == true }
    }
    func debugTitleEditing() -> Bool { editingTitle }
    func debugRenameError() -> String? { renameError }
    func debugBeginTitleEdit() {
        guard let key else { return }
        editingTitle = true
        renameDraft = ""
        renameError = nil
        rebuild(FDTodoFlow.shared.issue(key))
    }
    @discardableResult
    func debugCommitTitle(_ raw: String) -> Bool {
        guard let key, let it = FDTodoFlow.shared.issue(key) else { return false }
        commitTitle(raw, it: it)
        return true
    }

    private func applyStatus(_ s: FDFlowStatus, it: FDFlowIssue) {
        if let onStatus {
            onStatus(s, it)
            return
        }
        let flow = FDTodoFlow.shared
        if s == .done {
            flow.setStatus(.done, key: it.key)
            FDConclusionPanel.shared.ask(it.todo)      // 跟清单里勾掉一样：问一句要不要写处理结论
        } else {
            flow.setStatus(s, key: it.key)
        }
        onChanged?()
    }

    // MARK: 线索（豆包（办公模式）· 2026-12-14）

    private func buildThread(_ it: FDFlowIssue, key: String, cw: CGFloat) {
        let th = FDTodoThreads.shared
        let flow = FDTodoFlow.shared
        sectionTitle("线索")
        guard let t = th.thread(ofKey: key) else {
            let l = mpWrapLabel("这条还没归到线索里。同一件事的几条待办可以并到一起，线索会带上说明。",
                                MPG.font(11.5), MPG.text3, cw)
            put(l, l.frame.height, gap: 8)
            var acts: [NSButton] = []
            let newBtn = MPTapButton(title: "＋ 建线索")
            newBtn.onTap = { [weak self] in
                _ = th.create(title: "", members: [FDThreadMember(todo: it.todo)])
                self?.onChanged?()
            }
            acts.append(newBtn)
            let mergeBtn = MPTapButton(title: "并入其他待办…")
            mergeBtn.onTap = { [weak self] in self?.pickMerge(it: it, threadID: nil) }
            acts.append(mergeBtn)
            putButtons(acts, cw: cw)
            return
        }

        if editingThread {
            let tw = MPGlassWell(frame: NSRect(x: 0, y: 0, width: cw, height: 30))
            let tf = NSTextField(string: t.title)
            tf.font = MPG.font(12.5, .medium)
            tf.placeholderString = "线索标题"
            tw.embed(tf)
            put(tw, 30, gap: 6)
            let sw = MPGlassWell(frame: NSRect(x: 0, y: 0, width: cw, height: 64))
            let sf = NSTextField(string: t.summary)
            sf.font = MPG.font(12)
            sf.placeholderString = "补充说明：这件事到底是什么、现在到哪一步"
            sw.embed(sf, inset: NSSize(width: 8, height: 6))
            put(sw, 64, gap: 6)
            let save = MPAccentButton(title: "保存")
            save.onTap = { [weak self] in
                th.rename(id: t.id, title: tf.stringValue)
                th.setSummary(id: t.id, summary: sf.stringValue)
                self?.editingThread = false
                self?.onChanged?()
            }
            let cancel = MPTapButton(title: "取消")
            cancel.onTap = { [weak self] in
                self?.editingThread = false
                self?.rebuild(flow.issue(key))
            }
            putButtons([save, cancel], cw: cw)
        } else {
            let tl = mpWrapLabel(t.title, MPG.font(13.5, .semibold), MPG.text, cw)
            put(tl, tl.frame.height, gap: 4)
            if !t.summary.isEmpty {
                let sl = mpWrapLabel(t.summary, MPG.font(11.5), MPG.text2, cw)
                put(sl, sl.frame.height, gap: 4)
            }
            let done = t.members.filter { m in
                guard let i = flow.issue(m.key) else { return true }
                return i.status.isTerminal
            }.count
            let nameTag = t.titleBy == "ai" ? "AI 起名"
                : (t.titleBy == "local" ? "本地起名" : (t.titleBy == "manual" ? "手动起名" : ""))
            let metaText = "\(t.isAuto ? "自动归类" : "手动聚合") · \(t.members.count) 条待办"
                + (done > 0 ? "（已结 \(done)）" : "")
                + (nameTag.isEmpty ? "" : " · " + nameTag)
                + " · 更新于 " + FDTodoFlow.stamp(t.updatedAt)
            let ml = mpWrapLabel(metaText, MPG.font(10.5), MPG.text3, cw)
            put(ml, ml.frame.height, gap: 8)

            var acts: [NSButton] = []
            let mergeBtn = MPTapButton(title: "并入待办…")
            mergeBtn.onTap = { [weak self] in self?.pickMerge(it: it, threadID: t.id) }
            acts.append(mergeBtn)
            // 豆包（办公模式）· 2026-12-14：每次聚合都会自动重新起名；这里可以手动让它再起一次
            if t.members.count >= 2 {
                let reBtn = MPTapButton(title: "✨ 重新起名")
                reBtn.onTap = { [weak self] in
                    th.regenerate(id: t.id)
                    self?.onChanged?()
                }
                acts.append(reBtn)
            }
            let editBtn = MPTapButton(title: "改线索名 / 说明")
            editBtn.onTap = { [weak self] in
                self?.editingThread = true
                self?.rebuild(flow.issue(key))
            }
            acts.append(editBtn)
            let disBtn = MPTapButton(title: "拆散")
            disBtn.onTap = { [weak self] in
                th.dissolve(id: t.id)
                self?.onChanged?()
            }
            acts.append(disBtn)
            putButtons(acts, cw: cw)
        }

        // 成员：点一下切到那张卡；右边可以拆出来
        for m in t.members {
            let iss = flow.issue(m.key)
            let state = iss.map { $0.status.label } ?? "已清理"
            let rowW = t.members.count > 1 ? cw - 62 : cw
            let head = mpWrapLabel(m.text, MPG.font(12, .medium),
                                   m.key == key ? MPG.text : MPG.text2, rowW - 12, maxLines: 3)
            let sub = mpWrapLabel("\(m.who) · \(FDTodoFlow.stamp(m.at)) · \(state)"
                                  + (m.key == key ? " · 当前这张" : ""),
                                  MPG.font(10.5), MPG.text3, rowW - 12, maxLines: 2)
            let h = max(30, head.frame.height + sub.frame.height + 12)
            let row = MPTapButton(title: "")
            row.frame = NSRect(x: pad, y: y, width: rowW, height: h)
            row.alignment = .left
            row.onTap = { [weak self] in
                guard m.key != key else { return }
                self?.onSelectKey?(m.key)
            }
            doc.addSubview(row)
            head.frame.origin = NSPoint(x: 12, y: 6)
            row.addSubview(head)
            sub.frame.origin = NSPoint(x: 12, y: 6 + head.frame.height)
            row.addSubview(sub)
            if t.members.count > 1 {
                let out = MPTapButton(title: "拆出")
                out.frame = NSRect(x: pad + cw - 56, y: y + (h - 24) / 2, width: 56, height: 24)
                out.onTap = { [weak self] in
                    _ = th.remove(key: m.key)
                    self?.onChanged?()
                }
                doc.addSubview(out)
            }
            y += h + 6
        }
        y += 4

        // 手动补的备注
        for n in t.notes where n.kind == "note" {
            let rowW = cw - 50
            let l = mpWrapLabel("\(n.who) · \(FDTodoFlow.stamp(n.at))：\(n.text)",
                                MPG.font(11.5), MPG.text2, rowW - 12)
            let h = max(26, l.frame.height + 10)
            let box = NSView()
            box.wantsLayer = true
            box.layer?.backgroundColor = MPG.inputFill.cgColor
            box.layer?.cornerRadius = 8
            put(box, h, gap: 4)
            l.frame.origin = NSPoint(x: 8, y: 5)
            box.addSubview(l)
            let del = MPTapButton(title: "删")
            del.frame = NSRect(x: pad + cw - 44, y: y - h - 4 + (h - 22) / 2, width: 44, height: 22)
            del.onTap = { [weak self] in
                th.removeNote(id: t.id, noteID: n.id)
                self?.onChanged?()
            }
            doc.addSubview(del)
        }

        let well = MPGlassWell(frame: NSRect(x: 0, y: 0, width: cw - 76, height: 30))
        let field = NSTextField(string: "")
        field.placeholderString = "给这件事补一句"
        field.font = MPG.font(12)
        well.embed(field)
        well.frame = NSRect(x: pad, y: y, width: cw - 76, height: 30)
        doc.addSubview(well)
        let add = MPTapButton(title: "补充")
        add.frame = NSRect(x: pad + cw - 68, y: y, width: 68, height: 30)
        add.onTap = { [weak self] in
            let s = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return }
            _ = th.addNote(id: t.id, who: "我", text: s)
            self?.onChanged?()
        }
        doc.addSubview(add)
        y += 30 + 14
    }

    /// 弹个菜单挑一条待办并进来（没有线索就现建一条，把两条放一起）
    private func pickMerge(it: FDFlowIssue, threadID: String?) {
        let todos = candidates?() ?? []
        MPThreadPick.pop(todos, excluding: [it.key], in: self) { [weak self] t in
            let th = FDTodoThreads.shared
            let m = FDThreadMember(todo: t)
            if let id = threadID ?? th.thread(ofKey: it.key)?.id {
                th.merge([m], into: id)
            } else {
                _ = th.create(title: "", members: [FDThreadMember(todo: it.todo), m])
            }
            self?.onChanged?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rr: CGFloat = MPDawn.on ? 12 : 18
        let r = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: rr, yRadius: rr)
        MPG.card.setFill()
        r.fill()
        MPG.hair.setStroke()
        r.lineWidth = 1
        r.stroke()
    }
}

// MARK: - 收件箱浮层

final class MPInboxPanel: NSView {
    var onPick: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let doc = MPFlipped()
    private let scroll = NSScrollView()
    private var y: CGFloat = 12

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        MPGlass.card(self, radius: MPDawn.on ? 12 : 18, clip: true)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    func reload() {
        doc.subviews.forEach { $0.removeFromSuperview() }
        y = 12
        let flow = FDTodoFlow.shared
        let cw = bounds.width - 24
        let head = NSTextField(labelWithString: "收件箱 · 需要你拍板的事")
        head.font = MPG.font(13, .semibold)
        head.textColor = MPG.text
        head.frame = NSRect(x: 12, y: y, width: cw - 150, height: 20)
        doc.addSubview(head)
        let all = MPTapButton(title: "全部已读")
        all.frame = NSRect(x: bounds.width - 12 - 76, y: y - 3, width: 76, height: 26)
        all.onTap = { flow.markAllRead() }
        doc.addSubview(all)
        let close = MPTapButton(title: "关闭")
        close.frame = NSRect(x: bounds.width - 12 - 76 - 6 - 56, y: y - 3, width: 56, height: 26)
        close.onTap = { [weak self] in self?.onClose?() }
        doc.addSubview(close)
        y += 30

        let items = flow.allNotices()
        if items.isEmpty {
            let l = mpWrapLabel("还没有需要拍板的事。\n智能体交付了结果、或者运行失败了，会出现在这里。",
                                MPG.font(12), MPG.text3, cw)
            l.frame = NSRect(x: 12, y: y, width: cw, height: l.frame.height)
            doc.addSubview(l)
            y += l.frame.height + 10
        }
        for n in items.prefix(20) {
            let k = n.key, id = n.id
            let text = (n.read ? "" : "● ") + n.text
            let tw = cw - 24
            let th = mpTextHeight(text, MPG.font(12), tw, maxLines: 3)
            let rowH = max(28, th + 10)
            let b = MPTapButton(title: "")
            b.frame = NSRect(x: 12, y: y, width: cw, height: rowH)
            b.onTap = { [weak self] in
                flow.markRead(id)
                self?.onPick?(k)
            }
            doc.addSubview(b)
            let tl = mpWrapLabel(text, MPG.font(12), MPG.text, tw, maxLines: 3)
            tl.frame = NSRect(x: 12, y: y + (rowH - th) / 2, width: tw, height: th)
            doc.addSubview(tl)
            y += rowH + 2
            let t = NSTextField(labelWithString: FDTodoFlow.stamp(n.at)
                                + (n.kind == "review" ? " · 待评审" : " · 运行失败"))
            t.font = MPG.font(10.5)
            t.textColor = n.kind == "review" ? MPG.violet : MPG.red
            t.frame = NSRect(x: 16, y: y, width: cw - 8, height: 14)
            doc.addSubview(t)
            y += 18
        }
        doc.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(y + 8, bounds.height))
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
    }
}

// MARK: - 执行设置浮层

final class MPFlowSettingsPanel: NSView {
    var onClose: (() -> Void)?
    var onSaved: (() -> Void)?

    private let scroll = NSScrollView()
    private let doc = MPFlipped()
    private var y: CGFloat = 16
    private let pad: CGFloat = 18
    private var dirField: NSTextField?
    private var autoStartBox: NSButton?
    private var retryBox: NSButton?
    private var retryPop: MPPopup?
    private var timeoutPop: MPPopup?
    private var enableBoxes: [String: NSButton] = [:]
    private var argFields: [String: NSTextField] = [:]
    private var skinObserver: NSObjectProtocol?
    /// 自检用：界面上智能体的顺序（id、是否在线）
    private var shownIDs: [String] = []
    private var shownOnline: [String: Bool] = [:]

    /// 自检用：界面上智能体的顺序
    func debugOrder() -> [(id: String, online: Bool)] {
        shownIDs.map { ($0, shownOnline[$0] ?? false) }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applySkin()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        addSubview(scroll)
        // 皮肤模板换了 → 底板跟着换
        skinObserver = NotificationCenter.default.addObserver(forName: .mpSkinChanged, object: nil,
                                                              queue: .main) { [weak self] _ in
            self?.applySkin()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let o = skinObserver { NotificationCenter.default.removeObserver(o) }
    }

    /// 豆包（办公模式）· 2026-12-15：不透明底板（和待办卡片同一个颜色），不再透出背后的看板
    private func applySkin() {
        MPGlass.card(self, radius: MPDawn.on ? 12 : 20, fill: MPSkin.active.panelSolid, clip: true)
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
    }

    private func put(_ v: NSView, _ h: CGFloat, gap: CGFloat = 8, x: CGFloat? = nil, w: CGFloat? = nil) {
        let cw = w ?? (bounds.width - pad * 2)
        v.frame = NSRect(x: x ?? pad, y: y, width: cw, height: h)
        doc.addSubview(v)
        y += h + gap
    }

    private func section(_ s: String) {
        let l = NSTextField(labelWithString: s)
        l.font = MPG.font(11.5, .semibold)
        l.textColor = MPG.text3
        // 豆包（办公模式）· 2026-12-15：DawnUI 的小标题字距拉开
        if MPDawn.on { l.attributedStringValue = MPDawn.cap(s, size: 10.5, color: MPDawn.mu) }
        put(l, 16, gap: 6)
    }

    /// 布尔开关：液态玻璃用系统勾选框；DawnUI 用拉伸开关（豆包（办公模式）· 2026-12-15）
    private func toggle(_ title: String, on: Bool, width: CGFloat) -> NSButton {
        if MPDawn.on {
            let sw = MPDawnSwitch(label: title, on: on)
            sw.frame = NSRect(x: 0, y: 0, width: width, height: 22)
            return sw
        }
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = on ? .on : .off
        b.font = MPG.font(12.5)
        return b
    }

    func reload() {
        doc.subviews.forEach { $0.removeFromSuperview() }
        enableBoxes = [:]
        argFields = [:]
        y = 16
        let flow = FDTodoFlow.shared
        let s = flow.settingsSnapshot()
        let cw = bounds.width - pad * 2

        let head = NSTextField(labelWithString: "智能体执行设置")
        head.font = MPG.font(15, .semibold)
        head.textColor = MPG.text
        put(head, 22, gap: 10)

        section("在哪个目录里干活")
        let well = MPGlassWell(frame: NSRect(x: 0, y: 0, width: cw - 170, height: 30))
        let f = NSTextField(string: s.workdir.isEmpty ? FD.vault.path : s.workdir)
        f.font = MPG.font(12)
        well.embed(f)
        dirField = f
        well.frame = NSRect(x: pad, y: y, width: cw - 170, height: 30)
        doc.addSubview(well)
        let pick = MPTapButton(title: "选择…")
        pick.frame = NSRect(x: pad + cw - 164, y: y, width: 76, height: 30)
        pick.onTap = { [weak self] in self?.pickDir() }
        doc.addSubview(pick)
        let vault = MPTapButton(title: "用知识库")
        vault.frame = NSRect(x: pad + cw - 82, y: y, width: 82, height: 30)
        vault.onTap = { [weak self] in self?.dirField?.stringValue = FD.vault.path }
        doc.addSubview(vault)
        y += 30 + 12

        section("规则")
        let a = toggle("排队中的运行自动开工（Autopilot）", on: s.autoStart, width: cw)
        autoStartBox = a
        put(a, 22, gap: 4)
        let b = toggle("失败后自动重试", on: s.autoRetry, width: cw)
        retryBox = b
        put(b, 22, gap: 8)

        let rl = NSTextField(labelWithString: "最多重试")
        rl.font = MPG.font(12.5)
        rl.textColor = MPG.text2
        rl.frame = NSRect(x: pad, y: y, width: 70, height: 26)
        doc.addSubview(rl)
        let rp = MPPopup()
        rp.addItems(withTitles: ["不重试", "1 次", "2 次", "3 次"])
        rp.selectItem(at: min(3, max(0, s.maxRetries)))
        rp.frame = NSRect(x: pad + 74, y: y, width: 110, height: 28)
        retryPop = rp
        doc.addSubview(rp)
        let tl = NSTextField(labelWithString: "单次超时")
        tl.font = MPG.font(12.5)
        tl.textColor = MPG.text2
        tl.frame = NSRect(x: pad + 210, y: y, width: 70, height: 26)
        doc.addSubview(tl)
        let tp = MPPopup()
        let mins = [5, 10, 20, 40, 60]
        tp.addItems(withTitles: mins.map { "\($0) 分钟" })
        tp.selectItem(at: mins.firstIndex(of: s.timeoutMinutes) ?? 2)
        tp.frame = NSRect(x: pad + 284, y: y, width: 110, height: 28)
        timeoutPop = tp
        doc.addSubview(tp)
        y += 28 + 14

        section("智能体（本机装了才跑得起来；已部署的排在前面；没装的会标「未安装」，派给它的待办会一直排队）")
        let rts = flow.runtimes()
        // 豆包（办公模式）· 2026-12-15：已部署（在线）的排前面，组内保持原来的顺序
        let ordered = flow.specs().enumerated().sorted { lhs, rhs in
            let a = rts.first { $0.id == lhs.element.id }?.online == true
            let b = rts.first { $0.id == rhs.element.id }?.online == true
            if a != b { return a }
            return lhs.offset < rhs.offset
        }.map { $0.element }
        shownIDs = ordered.map { $0.id }
        shownOnline = Dictionary(rts.map { ($0.id, $0.online) }, uniquingKeysWith: { a, _ in a })
        for sp in ordered {
            let rt = rts.first { $0.id == sp.id }
            // 豆包（办公模式）· 2026-12-15：DawnUI 下开关更宽，后面几列整体让一让；状态前面加个在线状态点
            let shift: CGFloat = MPDawn.on ? 18 : 0
            let box = toggle("", on: !s.agentOff.contains(sp.id), width: 20)
            box.frame = NSRect(x: pad, y: y, width: 20 + shift, height: 24)
            doc.addSubview(box)
            enableBoxes[sp.id] = box
            let name = NSTextField(labelWithString: sp.name)
            name.font = MPG.font(12.5, .medium)
            name.textColor = MPG.text
            name.frame = NSRect(x: pad + 24 + shift, y: y, width: 150, height: 24)
            doc.addSubview(name)
            let st = NSTextField(labelWithString: rt?.online == true
                                 ? "在线" + (rt?.version.map { " · " + $0 } ?? "")
                                 : "未安装")
            st.font = MPG.font(11)
            st.textColor = rt?.online == true ? MPG.green : MPG.text3
            st.lineBreakMode = .byTruncatingTail
            if MPDawn.on {
                let dot = MPDawnPresence(frame: NSRect(x: pad + 178 + shift, y: y + 7, width: 12, height: 12))
                dot.state = rt?.online == true ? .online : .offline
                doc.addSubview(dot)
            }
            st.frame = NSRect(x: pad + 178 + shift + (MPDawn.on ? 16 : 0), y: y + 2,
                              width: cw - 178 - shift - (MPDawn.on ? 16 : 0), height: 20)
            doc.addSubview(st)
            y += 26
            let aw = MPGlassWell(frame: NSRect(x: 0, y: 0, width: cw - 24 - shift, height: 26), radius: 8)
            let af = NSTextField(string: sp.args.joined(separator: " "))
            af.font = MPG.mono(11)
            af.placeholderString = sp.args.joined(separator: " ")
            aw.embed(af, inset: NSSize(width: 8, height: 2))
            aw.frame = NSRect(x: pad + 24 + shift, y: y, width: cw - 24 - shift, height: 26)
            doc.addSubview(aw)
            argFields[sp.id] = af
            y += 26 + 8
        }

        let note = mpWrapLabel("参数里的 {prompt} 会换成待办正文；各家 CLI 的无头参数不一样，装了哪个就在它那一行改。",
                               MPG.font(11), MPG.text3, cw)
        put(note, note.frame.height, gap: 12)

        let save = MPAccentButton(title: "保存")
        save.frame = NSRect(x: bounds.width - pad - 90, y: y, width: 90, height: 30)
        save.onTap = { [weak self] in self?.save() }
        doc.addSubview(save)
        let again = MPTapButton(title: "重新探测")
        again.frame = NSRect(x: bounds.width - pad - 90 - 8 - 90, y: y, width: 90, height: 30)
        again.onTap = { [weak self] in self?.reload() }
        doc.addSubview(again)
        let cancel = MPTapButton(title: "取消")
        cancel.frame = NSRect(x: bounds.width - pad - 90 - 8 - 90 - 8 - 64, y: y, width: 64, height: 30)
        cancel.onTap = { [weak self] in self?.onClose?() }
        doc.addSubview(cancel)
        y += 30 + 16

        doc.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(y, bounds.height))
    }

    private func pickDir() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.directoryURL = URL(fileURLWithPath: dirField?.stringValue ?? FD.vault.path)
        if p.runModal() == .OK, let u = p.url { dirField?.stringValue = u.path }
    }

    private func save() {
        let flow = FDTodoFlow.shared
        let mins = [5, 10, 20, 40, 60]
        let dir = (dirField?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
        let auto = autoStartBox?.state == .on
        let retry = retryBox?.state == .on
        let maxR = retryPop?.indexOfSelectedItem ?? 1
        let tmo = mins[timeoutPop?.indexOfSelectedItem ?? 2]
        var off: [String] = []
        var args: [String: [String]] = [:]
        for (id, box) in enableBoxes where box.state == .off { off.append(id) }
        for (id, f) in argFields {
            let a = f.stringValue.split(separator: " ").map(String.init)
            if !a.isEmpty { args[id] = a }
        }
        flow.updateSettings {
            $0.workdir = dir == FD.vault.path ? "" : dir
            $0.autoStart = auto
            $0.autoRetry = retry
            $0.maxRetries = maxR
            $0.timeoutMinutes = tmo
            $0.agentOff = off
            $0.agentArgs = args
        }
        onSaved?()
        onClose?()
    }
}

// MARK: - 看板

final class MPTodoBoard: NSView {
    var onChanged: (() -> Void)?
    var onOpenSource: ((FDFlowIssue) -> Void)?

    private struct Drag {
        let key: String
        let start: NSPoint
        var moved: Bool
    }

    private let inboxBtn = MPTapButton(title: "📥 收件箱")
    private let settingsBtn = MPTapButton(title: "执行设置")
    /// 豆包（办公模式）· 2026-12-14：同一件事的几条待办合并成一张卡
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下是拉伸开关（开关 + 一行字）
    private let collapseBtn: NSView = MPDawn.on ? MPDawnSwitchButton(title: "合并：开")
        : MPTapButton(title: "🧵 合并：开")
    /// 豆包（办公模式）· 2026-12-15：意图提示 —— 指针慢下来才出线索说明
    private let tipIntent = MPDawnIntent()
    /// 豆包（办公模式）· 2026-12-14：中间几列可以隐藏（「待办」列始终显示）
    private let colsBtn = MPTapButton(title: "列")
    /// 豆包（办公模式）· 2026-12-17：按标签筛（客户 / 项目 / 型号 / feature）；正在筛时按钮上写着筛的是哪个
    private let tagBtn = MPTapButton(title: "🏷 标签")
    private var tagFilter: FDTodoTagChip?
    private var tagObserver: NSObjectProtocol?
    /// 豆包（办公模式）· 2026-12-14：鼠标移到聚合的待办上时弹出来的线索说明
    private var tipView: MPThreadTip?
    /// 豆包（办公模式）· 2026-12-14：自己正在改状态时，别让流程变更通知拿旧清单去对账
    private var mutating = 0
    private var personObserver: NSObjectProtocol?
    /// 豆包（办公模式）· 2026-12-17：待办标签（客户 / 项目 / 型号 / feature）认出来了就刷新
    private var tagsObserver: NSObjectProtocol?
    /// 豆包（办公模式）· 2026-12-14：看板上也能起 25 分钟倒计时（时钟跟着进看板）
    private let clockBtn = MPTapButton(title: "⏱ 25′")
    private let clockLabel = NSTextField(labelWithString: "")
    private var clockTimer: Timer?
    private let runtimeLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: MPTodoBoard.hintDefault)
    private static let hintDefault = "拖卡换列 · 拖到卡上松手 = 并成线索 · 空白处框选"
    private let columnsBox = NSView()
    private var columns: [MPBoardColumn] = []
    private let drawer = MPIssueDrawer()
    private let ghost = NSTextField(labelWithString: "")
    private var inboxPanel: MPInboxPanel?
    private var settingsPanel: MPFlowSettingsPanel?

    private var open: [FDTodo] = []
    private var selectedKey: String?
    private var drag: Drag?
    private var monitor: Any?
    private var observer: NSObjectProtocol?
    private var threadObserver: NSObjectProtocol?

    // MARK: 隐藏列（豆包（办公模式）· 2026-12-14）

    private struct BoardUI: Codable { var hiddenColumns: [Int] = [] }
    private static var uiCache: (path: String, ui: BoardUI)?
    private static var uiFile: URL { FD.stateFile("board-ui.json") }

    static func loadHiddenColumns() -> Set<Int> {
        let p = uiFile.path
        if let c = uiCache, c.path == p { return Set(c.ui.hiddenColumns) }
        var ui = BoardUI()
        if let d = try? Data(contentsOf: uiFile), let x = try? JSONDecoder().decode(BoardUI.self, from: d) {
            ui = x
        }
        uiCache = (p, ui)
        return Set(ui.hiddenColumns)
    }

    static func saveHiddenColumns(_ s: Set<Int>) {
        let ui = BoardUI(hiddenColumns: Array(s).sorted())
        uiCache = (uiFile.path, ui)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: uiFile.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let d = try? enc.encode(ui) { try? d.write(to: uiFile, options: .atomic) }
    }

    /// 第一列（待办）不能藏；只认 1…<列数
    private var hiddenCols: Set<Int> {
        MPTodoBoard.loadHiddenColumns().filter { $0 >= 1 && $0 < FDFlowStatus.boardColumns.count }
    }

    /// 豆包（办公模式）· 2026-12-14：拖动聚拢 —— 拖着的卡压在另一张卡上，松手才并成一条线索
    private var hoverCard: MPBoardCard?
    private var dragTitle = ""

    /// 豆包（办公模式）· 2026-12-14：选择框 —— 空白处拖出一个框选中多张卡，再点「并成一条线索」
    private var multiSel: Set<String> = []
    private struct Marquee { var start: NSPoint; var current: NSPoint; var base: Set<String> }
    private var marquee: Marquee?
    private let marqueeView = NSView()
    private let selBar = NSView()
    private let selLabel = NSTextField(labelWithString: "")
    private let mergeBtn = MPTapButton(title: "🧵 并成一条线索")
    private let clearSelBtn = MPTapButton(title: "取消")

    private let drawerW: CGFloat = 372
    /// 豆包（办公模式）· 2026-12-16：详情区的最终位置（layout 里记下来，原位展开 / 收回用它）
    private var drawerHome: NSRect = .zero
    /// 详情是不是正开着：点卡片从原位展开，再点同一张卡原路收回
    private var detailOpen = false
    /// 这次按下的是不是「已经开着的那张卡」（没拖动就松手 = 收起详情）
    private var toggleClose = false
    /// 详情是什么时候展开的（刚展开就再点一下不算「再点关闭」，免得双击被当成关了）
    private var openedAt = Date.distantPast
    private lazy var drawerZoom = MPZoom(view: drawer)
    /// 豆包（办公模式）· 2026-12-16：收件箱有未读时按钮上的边缘流光
    private let inboxBeam = MPBeam(color: MPG.accent)

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        inboxBtn.onTap = { [weak self] in self?.toggleInbox() }
        settingsBtn.onTap = { [weak self] in self?.toggleSettings() }
        clockBtn.onTap = { [weak self] in self?.toggleClock() }
        if let b = collapseBtn as? MPTapButton { b.onTap = { [weak self] in self?.toggleCollapse() } }
        if let b = collapseBtn as? MPDawnSwitchButton { b.onTap = { [weak self] in self?.toggleCollapse() } }
        colsBtn.onTap = { [weak self] in self?.popColumnsMenu() }
        tagBtn.onTap = { [weak self] in self?.tagButtonTap() }
        addSubview(inboxBtn)
        if let l = inboxBtn.layer { inboxBeam.attach(to: l) }
        addSubview(settingsBtn)
        addSubview(clockBtn)
        addSubview(collapseBtn)
        addSubview(colsBtn)
        addSubview(tagBtn)
        clockLabel.font = MPG.font(12)
        clockLabel.lineBreakMode = .byTruncatingTail
        addSubview(clockLabel)
        runtimeLabel.font = MPG.font(12)
        runtimeLabel.textColor = MPG.text2
        runtimeLabel.lineBreakMode = .byTruncatingTail
        addSubview(runtimeLabel)
        hintLabel.font = MPG.font(11.5)
        hintLabel.textColor = MPG.text3
        addSubview(hintLabel)

        for (i, def) in FDFlowStatus.boardColumns.enumerated() {
            let c = MPBoardColumn(index: i, title: def.title, statuses: def.statuses)
            if i == FDFlowStatus.boardColumns.count - 1 {
                // 豆包（办公模式）· 2026-12-14：已完成列的列头：全部归档
                c.headButtonTitle = "全部归档"
                c.onHeadTap = { [weak self] in self?.archiveAllFinished() }
            }
            columns.append(c)
            columnsBox.addSubview(c)
        }
        applyHiddenColumns()
        addSubview(columnsBox)

        drawer.onChanged = { [weak self] in
            self?.reload(open: self?.open ?? [])
            self?.onChanged?()
        }
        drawer.onOpenSource = { [weak self] it in self?.onOpenSource?(it) }
        drawer.candidates = { [weak self] in self?.open ?? [] }
        drawer.onSelectKey = { [weak self] k in self?.debugSelect(k) }
        drawer.onStatus = { [weak self] s, it in self?.applyStatus(s, key: it.key) }
        drawer.onArchive = { [weak self] it in
            self?.archive(keys: self?.groupKeys(of: it.key) ?? [it.key])
        }
        // 豆包（办公模式）· 2026-12-15：改标题期间不对账（主键正在搬），改完把选中的卡切到新主键上
        drawer.onRenaming = { [weak self] on in
            guard let self else { return }
            self.mutating += on ? 1 : -1
        }
        drawer.onRenamed = { [weak self] old, new in
            guard let self else { return }
            self.selectedKey = new
            if self.multiSel.contains(old) {
                self.multiSel.remove(old)
                self.multiSel.insert(new)
            }
            // 源头已经改了：按新的清单重读一遍（不能拿旧清单去对账）
            FDIdle.shared.invalidateCaches()
            self.reload(open: FDIdle.shared.allTodos())
            self.onChanged?()
        }
        addSubview(drawer)

        ghost.font = MPG.font(12, .semibold)
        ghost.textColor = MPG.text
        ghost.alignment = .center
        ghost.lineBreakMode = .byTruncatingTail
        ghost.wantsLayer = true
        ghost.layer?.backgroundColor = MPG.pill.cgColor
        ghost.layer?.borderWidth = 1
        ghost.layer?.borderColor = MPG.accent.withAlphaComponent(0.6).cgColor
        ghost.layer?.cornerRadius = 12
        ghost.layer?.shadowColor = NSColor.black.cgColor
        ghost.layer?.shadowOpacity = 0.18
        ghost.layer?.shadowOffset = NSSize(width: 0, height: -4)
        ghost.layer?.shadowRadius = 10
        ghost.isHidden = true
        addSubview(ghost)

        // 选择框的合并条：浮在看板底部正中，选中了才出现
        selBar.wantsLayer = true
        selBar.layer?.backgroundColor = MPG.pill.cgColor
        selBar.layer?.borderWidth = 1
        selBar.layer?.borderColor = MPG.hair.cgColor
        selBar.layer?.cornerRadius = 19
        selBar.layer?.shadowColor = NSColor.black.cgColor
        selBar.layer?.shadowOpacity = 0.16
        selBar.layer?.shadowOffset = NSSize(width: 0, height: -4)
        selBar.layer?.shadowRadius = 12
        selBar.isHidden = true
        selLabel.font = MPG.font(12.5, .semibold)
        selLabel.textColor = MPG.text
        selLabel.lineBreakMode = .byTruncatingTail
        mergeBtn.onTap = { [weak self] in self?.mergeSelected() }
        clearSelBtn.onTap = { [weak self] in self?.clearMulti() }
        selBar.addSubview(selLabel)
        selBar.addSubview(mergeBtn)
        selBar.addSubview(clearSelBtn)
        addSubview(selBar)

        // 拖出来的选择框
        marqueeView.wantsLayer = true
        marqueeView.layer?.backgroundColor = MPG.accent.withAlphaComponent(0.14).cgColor
        marqueeView.layer?.borderWidth = 1.5
        marqueeView.layer?.borderColor = MPG.accent.withAlphaComponent(0.85).cgColor
        marqueeView.layer?.cornerRadius = 6
        marqueeView.isHidden = true
        addSubview(marqueeView)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let threadObserver { NotificationCenter.default.removeObserver(threadObserver) }
        if let personObserver { NotificationCenter.default.removeObserver(personObserver) }
        if let tagsObserver { NotificationCenter.default.removeObserver(tagsObserver) }
        if let monitor { NSEvent.removeMonitor(monitor) }
        clockTimer?.invalidate()
    }

    /// 进页时调用：跟着流程的变化刷新
    func start() {
        guard observer == nil else { return }
        // 豆包（办公模式）· 2026-12-14：修「拖回来的待办又被取消」——
        // 自己正在改状态时不对账（否则刚拖回来的那条不在旧清单里，会被判成「源头已不在」又取消）；
        // 别人改的（后台运行收尾、自动巡检）一律用最新清单
        observer = NotificationCenter.default.addObserver(forName: FDTodoFlow.changed, object: nil, queue: .main) {
            [weak self] _ in
            guard let self, self.window != nil, !self.isHidden, self.mutating == 0 else { return }
            self.reload(open: FDIdle.shared.allTodos())
        }
        threadObserver = NotificationCenter.default.addObserver(forName: FDTodoThreads.changed, object: nil, queue: .main) {
            [weak self] _ in
            guard let self, self.window != nil, !self.isHidden, self.mutating == 0 else { return }
            self.reload(open: self.open)
        }
        personObserver = NotificationCenter.default.addObserver(forName: FDKeyPerson.changed, object: nil, queue: .main) {
            [weak self] _ in
            guard let self, self.window != nil, !self.isHidden else { return }
            self.reload(open: self.open)
        }
        // 豆包（办公模式）· 2026-12-17：后台认出来的标签（规则 / AI）到了就重画 —— 只改卡上的标签，
        // 不重建整块看板（以前每认完一条就 reload 一次：所有卡销毁重建再重画，主线程连轴转，页面像卡死）
        tagsObserver = NotificationCenter.default.addObserver(forName: FDTodoTags.changed, object: nil, queue: .main) {
            [weak self] _ in
            guard let self, self.window != nil, !self.isHidden else { return }
            self.refreshTags()
        }
        clockTimer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshClock() }
        RunLoop.main.add(t, forMode: .common)
        clockTimer = t
        refreshClock()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let threadObserver { NotificationCenter.default.removeObserver(threadObserver) }
        threadObserver = nil
        if let personObserver { NotificationCenter.default.removeObserver(personObserver) }
        personObserver = nil
        if let tagsObserver { NotificationCenter.default.removeObserver(tagsObserver) }
        tagsObserver = nil
        hideTip()
        clockTimer?.invalidate()
        clockTimer = nil
        endDrag()
        endMarquee()
        multiSel.removeAll()
        refreshSelBar()
        inboxPanel?.removeFromSuperview(); inboxPanel = nil
        settingsPanel?.removeFromSuperview(); settingsPanel = nil
    }

    // MARK: 线索

    /// 合并显示开关：同一件事的几条待办合成一张卡
    func toggleCollapse() {
        FDTodoThreads.collapsed.toggle()
        reload(open: open)
        onChanged?()
    }

    /// 改一张卡的状态；合并显示时跟它同一组的成员一起改（见 groupKeys）
    func applyStatus(_ s: FDFlowStatus, key: String) {
        setGroup(groupKeys(of: key), to: s, column: nil)
    }

    /// 豆包（办公模式）· 2026-12-14：这张卡代表谁 —— 合并显示时是它那条线索里跟它同一组的成员：
    /// 同样还没做完的在一起，同样已收尾（已完成 / 已取消）的在一起，第一条是这一组的代表卡。
    /// 没合并显示、或没归进线索，就是它自己。
    private func groupKeys(of key: String) -> [String] {
        let flow = FDTodoFlow.shared
        guard FDTodoThreads.collapsed, let t = FDTodoThreads.shared.thread(ofKey: key) else { return [key] }
        let terminal = flow.issue(key)?.status.isTerminal ?? false
        let ks = t.members.compactMap { m -> String? in
            guard let i = flow.issue(m.key), i.status.isTerminal == terminal else { return nil }
            return m.key
        }
        return ks.contains(key) ? ks : [key] + ks
    }

    /// 把一组卡改成某个状态。column 给了就按那一列的含义改（拖放），否则直接用 target（抽屉里点的）。
    /// 整组里只要有一条是从「已完成 / 已取消」往回走的，就是重新打开：先把状态挪回来，
    /// 再把源头放回清单（归档的那一行搬回来 / 飞书那条重新打开）；源头找不回来的那条放回已完成列，不留半截。
    private func setGroup(_ group: [String], to target: FDFlowStatus, column: Int?) {
        mutating += 1
        defer { mutating -= 1 }
        let flow = FDTodoFlow.shared
        func status(for it: FDFlowIssue) -> FDFlowStatus {
            guard let column else { return target }
            if column == 0 { return it.status == .backlog ? .backlog : .todo }
            if column == 4 { return it.status == .cancelled ? .cancelled : .done }
            return FDFlowStatus.boardColumns[column].statuses[0]
        }
        let keys = group.compactMap { flow.issue($0) }
            .filter { status(for: $0) != $0.status }.map { $0.key }
        guard !keys.isEmpty else { return }

        let reopening = keys.filter { (flow.issue($0)?.status.isTerminal ?? false)
            && !(status(for: flow.issue($0)!).isTerminal) }
        var reopened = 0
        var stuck = 0
        if !reopening.isEmpty {
            for k in reopening {
                guard let it = flow.issue(k) else { continue }
                flow.setStatus(status(for: it), key: k)            // 已完成 → 顺带撤掉完成记录
                if let now = flow.issue(k) { FDTodoRevive.restore(now.todo) }
            }
            FDIdle.shared.invalidateCaches()
            open = FDIdle.shared.allTodos()
            let openKeys = Set(open.map { FDDone.key($0) })
            for k in reopening where !openKeys.contains(k) {
                flow.setStatus(.cancelled, key: k)                 // 源头不在清单里：放回已完成列
                stuck += 1
            }
            reopened = reopening.count - stuck
            if reopened == 0 {
                flashHint("拖不回来：源头已经不在清单里（已转办或已清理）")
                reload(open: open)
                onChanged?()
                return
            }
            if let first = reopening.first(where: { openKeys.contains($0) }) {
                selectedKey = groupKeys(of: first).first
            }
        } else {
            for (i, k) in keys.enumerated() {
                guard let cur = flow.issue(k) else { continue }
                let s = status(for: cur)
                if s == .done {
                    flow.setStatus(.done, key: k)
                    if i == 0 { FDConclusionPanel.shared.ask(cur.todo) }
                } else {
                    flow.setStatus(s, key: k)
                }
            }
        }
        reload(open: open)
        onChanged?()
        if reopened > 0 {
            let name = column.map { FDFlowStatus.boardColumns[$0].title } ?? target.label
            flashHint("已重新打开 \(reopened) 条 · 回到「\(name)」"
                + (stuck > 0 ? "；另有 \(stuck) 条源头不在清单里，没动" : ""))
        }
    }

    // MARK: 倒计时

    /// 豆包（办公模式）· 2026-12-14：给选中的卡起 / 撤 25 分钟倒计时
    private func toggleClock() {
        guard let k = selectedKey else { flashHint("先点一张卡，再起倒计时"); return }
        guard let t = open.first(where: { FDDone.key($0) == k }) else {
            flashHint("只有清单里的待办能倒计时")
            return
        }
        FDTodoClock.shared.toggle(t, minutes: 25)
        refreshClock()
    }

    private func refreshClock() {
        let clock = FDTodoClock.shared
        let sel = selectedKey.flatMap { clock.entry($0) }
        if let e = sel ?? clock.active.first {
            let r = max(0, Int(e.endsAt.timeIntervalSinceNow))
            clockLabel.stringValue = String(format: "⏱ %02d:%02d · %@", r / 60, r % 60, String(e.text.prefix(12)))
            clockLabel.textColor = r < 60 ? MPG.red : MPG.green
        } else {
            clockLabel.stringValue = "⏱ 没在倒计时"
            clockLabel.textColor = MPG.text3
        }
        clockBtn.setTitle(sel != nil ? "⏱ 取消" : "⏱ 25′")
    }

    private func flashHint(_ s: String) {
        hintLabel.stringValue = s
        hintLabel.textColor = MPG.amber
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            guard let self else { return }
            self.hintLabel.stringValue = MPTodoBoard.hintDefault
            self.hintLabel.textColor = MPG.text3
        }
    }

    func debugClockText() -> String { clockLabel.stringValue }

    // MARK: 布局

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        inboxBtn.frame = NSRect(x: 0, y: 0, width: 118, height: 30)
        clockBtn.frame = NSRect(x: 126, y: 0, width: 72, height: 30)
        clockLabel.frame = NSRect(x: 206, y: 6, width: 150, height: 18)
        settingsBtn.frame = NSRect(x: w - 96, y: 0, width: 96, height: 30)
        let hintW: CGFloat = 286
        hintLabel.frame = NSRect(x: w - 96 - 12 - hintW, y: 6, width: hintW, height: 18)
        hintLabel.alignment = .right
        let collapseW: CGFloat = MPDawn.on ? 98 : 104
        collapseBtn.frame = NSRect(x: w - 96 - 12 - hintW - 8 - collapseW, y: 0, width: collapseW, height: 30)
        colsBtn.frame = NSRect(x: collapseBtn.frame.minX - 8 - 84, y: 0, width: 84, height: 30)
        // 豆包（办公模式）· 2026-12-17：标签筛选按钮排在「列」左边；正在筛时按钮变宽，写着筛的是哪个
        let tagW = max(84, EHDraw.size(tagBtn.title, MPG.font(12.5, .medium)).width + 30)
        tagBtn.frame = NSRect(x: colsBtn.frame.minX - 8 - tagW, y: 0, width: tagW, height: 30)
        runtimeLabel.frame = NSRect(x: 364, y: 6,
                                    width: max(60, tagBtn.frame.minX - 12 - 364), height: 18)

        let top: CGFloat = 42
        let home = NSRect(x: w - drawerW, y: top, width: drawerW, height: max(120, h - top))
        drawerHome = home
        // 原位展开 / 收回途中不碰详情区的位置（动画自己每帧在摆）
        if !drawerZoom.running { drawer.frame = home }
        // 豆包（办公模式）· 2026-12-16：收件箱按钮上的流光跟着按钮的圆角走
        inboxBeam.layout(in: inboxBtn.bounds, radius: MPDawn.on ? min(inboxBtn.bounds.height / 2, 8) : inboxBtn.bounds.height / 2)
        columnsBox.frame = NSRect(x: 0, y: top, width: max(300, w - drawerW - 12), height: max(120, h - top))
        let gap: CGFloat = 10
        // 豆包（办公模式）· 2026-12-14：只排可见的列，藏起来的列不占位置
        let shown = columns.filter { !$0.isHidden }
        let cw = max(120, (columnsBox.bounds.width - gap * CGFloat(max(0, shown.count - 1)))
                     / CGFloat(max(1, shown.count)))
        var cx: CGFloat = 0
        for c in shown {
            c.frame = NSRect(x: cx, y: 0, width: cw, height: columnsBox.bounds.height)
            cx += cw + gap
        }
        if let p = inboxPanel {
            p.frame = NSRect(x: 0, y: 36, width: min(460, w - 20), height: min(360, max(140, h - 60)))
            p.reload()
        }
        if let p = settingsPanel {
            // 居中在列区里，不盖住右侧详情抽屉
            let aw = columnsBox.bounds.width
            let pw = min(680, max(320, aw - 24)), ph = min(620, max(260, h - 40))
            p.frame = NSRect(x: max(8, (aw - pw) / 2), y: (h - ph) / 2, width: pw, height: ph)
            p.reload()
        }

        // 选择框的合并条：浮在看板底部正中
        let bw: CGFloat = 392, bh: CGFloat = 38
        selBar.frame = NSRect(x: columnsBox.frame.minX + max(8, (columnsBox.bounds.width - bw) / 2),
                              y: columnsBox.frame.maxY - bh - 12, width: bw, height: bh)
        selLabel.frame = NSRect(x: 16, y: 10, width: 100, height: 18)
        mergeBtn.frame = NSRect(x: 120, y: 5, width: 176, height: 28)
        clearSelBtn.frame = NSRect(x: 304, y: 5, width: 72, height: 28)
    }

    // MARK: 数据

    /// 豆包（办公模式）· 2026-12-17：标签变了 —— 只改卡上的标签再重排高度，不重建整块看板
    /// （原因见 MPTodoPage.refreshTags）。正在按标签筛的时候命中范围可能变，那才整页对一次
    func refreshTags() {
        if tagFilter != nil { reload(open: open); return }
        let flow = FDTodoFlow.shared
        for col in columns {
            for c in col.cardViews {
                var sets: [FDTodoTagSet] = []
                for k in groupKeys(of: c.issue.key) {
                    guard let iss = flow.issue(k) else { continue }
                    if FDTodoTags.tags(for: iss.todo) == nil { FDTodoTags.request(iss.todo) }
                    if let s = FDTodoTags.tags(for: iss.todo) { sets.append(s) }
                }
                c.tagItems = FDTodoTags.chips(for: sets)
            }
            col.layoutCards()
        }
        refreshToolbar()
    }

    func reload(open todos: [FDTodo]) {
        open = todos
        // 拖着的时候卡片会重建：聚拢目标作废，下一次移动事件重新认
        if drag != nil { hoverCard = nil }
        let flow = FDTodoFlow.shared
        let th = FDTodoThreads.shared
        flow.reconcile(open: todos)
        for t in todos { flow.touch(t) }
        let all = flow.allIssues()
        let byKey = Dictionary(all.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let openKeys = Set(todos.map { FDDone.key($0) })
        // 豆包（办公模式）· 2026-12-14：合并显示时，线索里非代表的成员先不画
        let hidden = FDTodoThreads.collapsed ? th.hiddenKeys(visible: openKeys) : []
        // 豆包（办公模式）· 2026-12-14：已收尾的（已完成 / 已取消）也按线索合并成一张卡
        let doneKeys = Set(all.filter { $0.status.isTerminal }.map { $0.key })
        let hiddenDone = FDTodoThreads.collapsed ? th.hiddenKeys(visible: doneKeys) : []
        var badges: [String: String] = [:]
        for k in openKeys { if let b = th.badge(forKey: k) { badges[k] = b } }
        for k in doneKeys where !hiddenDone.contains(k) {
            if let t = th.thread(ofKey: k), t.members.count >= 2 {
                let closed = t.members.filter { (flow.issue($0.key)?.status.isTerminal ?? false) }.count
                badges[k] = "线索 · \(t.members.count) 条 · 已结 \(closed)"
            }
        }
        // 豆包（办公模式）· 2026-12-14：合并显示时，代表卡上显示线索的名字（每次聚合都按内容重新起的）
        var titles: [String: String] = [:]
        if FDTodoThreads.collapsed {
            for k in openKeys {
                if let t = th.thread(ofKey: k), t.members.count >= 2 { titles[k] = t.title }
            }
            for k in doneKeys where !hiddenDone.contains(k) {
                if let t = th.thread(ofKey: k), t.members.count >= 2 { titles[k] = t.title }
            }
        }

        if let k = selectedKey, byKey[k] == nil { selectedKey = nil }
        for (i, col) in columns.enumerated() {
            let def = FDFlowStatus.boardColumns[i]
            var items = all.filter { def.statuses.contains($0.status) && !hidden.contains($0.key) }
            if i == 0 {
                // 清单里的待办按笔记顺序排；已经在别的状态里的（比如待评审）不重复出现在这一列
                items = todos.compactMap { byKey[FDDone.key($0)] }
                    .filter { ($0.status == .todo || $0.status == .backlog) && !hidden.contains($0.key) }
                    + items.filter { !openKeys.contains($0.key) }
            } else if i == 4 {
                items = Array(items.filter { !hiddenDone.contains($0.key) }
                    .sorted { $0.updatedAt > $1.updatedAt }.prefix(40))
            }
            // 豆包（办公模式）· 2026-12-17：卡上的标签 —— 代表卡显示整组（线索）里出现过的；还没认过的在后台补
            var tags: [String: [FDTodoTagChip]] = [:]
            for it in items {
                var sets: [FDTodoTagSet] = []
                for k in groupKeys(of: it.key) {
                    guard let iss = flow.issue(k) else { continue }
                    if FDTodoTags.tags(for: iss.todo) == nil { FDTodoTags.request(iss.todo) }
                    if let s = FDTodoTags.tags(for: iss.todo) { sets.append(s) }
                }
                tags[it.key] = FDTodoTags.chips(for: sets)
            }
            // 正在按某个标签筛：只留带这个标签的卡
            if let f = tagFilter {
                items = items.filter { tags[$0.key]?.contains { $0.sameAs(f) } ?? false }
            }
            var persons: [String: String] = [:]
            for it in items {
                if let l = FDKeyPerson.label(FDKeyPerson.person(for: it.todo)) { persons[it.key] = l }
            }
            col.setCards(items, selected: selectedKey, badges: badges, titles: titles,
                         persons: persons, tags: tags, activeTag: tagFilter,
                         multi: multiSel, archivable: i == columns.count - 1)
            col.onBlankPress = { [weak self] ev in self?.blankPress(ev) }
            for c in col.cardViews {
                c.onPress = { [weak self] card, ev in self?.beginPress(card, ev) }
                c.onHover = { [weak self] card, on in self?.showTip(for: card, on) }
                let ck = c.issue.key
                c.onArchive = { [weak self] in self?.archive(keys: self?.groupKeys(of: ck) ?? [ck]) }
                c.onTagTap = { [weak self] chip in self?.toggleTagFilter(chip) }
            }
        }
        // 豆包（办公模式）· 2026-12-17：按标签筛的时候，选中的那张卡如果被筛掉了，详情也一起收掉
        // （不然右边还开着一条看板上已经看不见的待办）
        if tagFilter != nil, detailOpen,
           !columns.contains(where: { $0.cardViews.contains { $0.issue.key == selectedKey } }) {
            detailOpen = false
            drawer.show(nil)
        }
        hideTip()
        // 选中的卡如果已经不在看板上了（被并进别的线索 / 勾掉了）就清掉
        if !multiSel.isEmpty {
            let shown = Set(columns.flatMap { $0.cardViews.map { $0.issue.key } })
            if !multiSel.isSubset(of: shown) { multiSel.formIntersection(shown); applyMulti() }
        }
        refreshToolbar()
        refreshClock()
        // 豆包（办公模式）· 2026-12-16：选中没了（归档 / 勾掉）→ 详情区回到空状态；正在展开的动画直接落位
        if selectedKey == nil {
            if drawerZoom.running { drawerZoom.cancel() }
            detailOpen = false
        }
        drawer.show(selectedKey.flatMap { byKey[$0] })
        if let p = inboxPanel { p.reload() }
    }

    private func refreshToolbar() {
        let flow = FDTodoFlow.shared
        let unread = flow.unreadNotices().count
        inboxBtn.setTitle(unread > 0 ? "📥 收件箱 · \(unread)" : "📥 收件箱")
        // 豆包（办公模式）· 2026-12-16：有未读时收件箱按钮上转一道流光
        inboxBeam.setActive(unread > 0)
        let collapseTitle = FDTodoThreads.collapsed ? "合并：开" : "合并：关"
        (collapseBtn as? MPTapButton)?.setTitle(FDTodoThreads.collapsed ? "🧵 合并：开" : "🧵 合并：关")
        (collapseBtn as? MPDawnSwitchButton)?.setTitle(collapseTitle)
        (collapseBtn as? MPDawnSwitchButton)?.setOn(FDTodoThreads.collapsed)
        // 豆包（办公模式）· 2026-12-17：正在按哪个标签筛
        if let f = tagFilter { tagBtn.setTitle("🏷 \(f.kind.label)：\(f.text) ✕") }
        else { tagBtn.setTitle("🏷 标签") }
        needsLayout = true
        let rts = flow.runtimes()
        let on = rts.filter { $0.online }
        if on.isEmpty {
            runtimeLabel.stringValue = "本机没装任何 agent CLI：派给智能体的待办会排队，等你处理"
            runtimeLabel.textColor = MPG.amber
        } else {
            runtimeLabel.stringValue = "在线智能体：" + on.map { $0.name }.joined(separator: "、")
                + " · 未安装 \(rts.count - on.count) 个"
            runtimeLabel.textColor = MPG.text2
        }
    }

    private func applySelection() {
        for c in columns { c.applySelection(selectedKey, multi: multiSel) }
        refreshClock()
    }

    // MARK: 拖拽

    private func beginPress(_ card: MPBoardCard, _ event: NSEvent) {
        endDrag()
        endMarquee()
        hideTip()
        // ⌘ / Shift 点一张卡：加选或减选（不拖）
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift) {
            toggleMulti(card.issue.key)
            return
        }
        if !multiSel.isEmpty { multiSel.removeAll(); applyMulti() }
        // 豆包（办公模式）· 2026-12-16：点卡片 = 从卡片原位展开详情；再点同一张卡（不拖）= 原路收回
        toggleClose = detailOpen && card.issue.key == selectedKey
            && Date().timeIntervalSince(openedAt) > 0.45
        selectedKey = card.issue.key
        applySelection()
        drawer.show(FDTodoFlow.shared.issue(card.issue.key))
        if !detailOpen { openDetail(from: card) }
        drag = Drag(key: card.issue.key, start: event.locationInWindow, moved: false)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) {
            [weak self] ev in
            guard let self, let d = self.drag else { return ev }
            if ev.type == .leftMouseUp {
                self.finishDrag(at: self.convert(ev.locationInWindow, from: nil))
                return ev
            }
            let p = self.convert(ev.locationInWindow, from: nil)
            if !d.moved {
                let dx = ev.locationInWindow.x - d.start.x
                let dy = ev.locationInWindow.y - d.start.y
                guard dx * dx + dy * dy > 36 else { return ev }
                self.drag = Drag(key: d.key, start: d.start, moved: true)
                self.dragTitle = String(card.displayText.prefix(26))
                self.ghost.stringValue = self.dragTitle
                self.ghost.isHidden = false
            }
            self.moveGhost(to: p)
            let hit = self.columns.first { !$0.isHidden && $0.frame.contains(self.columnsBox.convert(p, from: self)) }
            self.updateHover(p, dragging: d.key)
            let overCard = self.hoverCard != nil
            for c in self.columns { c.isDropTarget = (c === hit) && !overCard }
            return ev
        }
    }

    private func moveGhost(to p: NSPoint) {
        let w: CGFloat = 200
        ghost.frame = NSRect(x: p.x - w / 2, y: p.y - 16, width: w, height: 32)
        ghost.layer?.cornerRadius = 16
    }

    // MARK: 拖动聚拢（豆包（办公模式）· 2026-12-14）：松手才并

    /// 拖着的卡现在压在谁身上：压着自己、或压着同一条线索里的卡，都不算
    private func hoverTarget(at p: NSPoint, dragging key: String) -> MPBoardCard? {
        var hit: MPBoardCard?
        for col in columns where !col.isHidden {
            if let c = col.card(at: col.convert(p, from: self)) { hit = c; break }
        }
        guard let card = hit else { return nil }
        guard card.issue.key != key else { return nil }
        let th = FDTodoThreads.shared
        if let a = th.thread(ofKey: key), let b = th.thread(ofKey: card.issue.key), a.id == b.id { return nil }
        return card
    }

    private func updateHover(_ p: NSPoint, dragging key: String) {
        let card = hoverTarget(at: p, dragging: key)
        if card !== hoverCard {
            hoverCard?.mergeHot = 0
            hoverCard = card
            card?.mergeHot = 1
        }
        ghost.stringValue = card == nil ? dragTitle : "松手 · 并成一条线索"
    }

    /// 两张卡聚拢：拖着的这张（连同它那条线索）并进目标卡所在的线索；两边都没有线索就现建一条。
    /// 每次聚合后线索都会按内容重新起名。
    func gather(key a: String, into b: String) {
        guard a != b else { return }
        let th = FDTodoThreads.shared
        let flow = FDTodoFlow.shared
        let ta = th.thread(ofKey: a), tb = th.thread(ofKey: b)
        if let ta, let tb, ta.id == tb.id {
            flashHint("这两张卡已经在同一条线索里了")
            return
        }
        func member(_ k: String) -> FDThreadMember? {
            if let m = th.thread(ofKey: k)?.members.first(where: { $0.key == k }) { return m }
            return flow.issue(k).map { FDThreadMember(todo: $0.todo) }
        }
        if let tb {
            let ms = ta?.members ?? member(a).map { [$0] } ?? []
            th.merge(ms, into: tb.id)
        } else if let ta {
            if let m = member(b) { th.merge([m], into: ta.id) }
        } else if let ma = member(a), let mb = member(b) {
            th.create(title: "", members: [ma, mb])
        } else { return }

        let tid = th.thread(ofKey: b)?.id ?? th.thread(ofKey: a)?.id
        // 选中拖过来的这张所在的那一组（已完成的卡并进线索后，还选已完成那一组）
        if let rep = groupKeys(of: a).first { selectedKey = rep }
        reload(open: open)
        let t = tid.flatMap { th.thread(id: $0) }
        flashHint("已并成一条线索：\(t?.title ?? "") · \(t?.members.count ?? 0) 条待办（抽屉里可拆散）")
        onChanged?()
    }

    // MARK: 选择框与多条聚合（豆包（办公模式）· 2026-12-14）

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard columnsBox.frame.contains(p), inboxPanel == nil, settingsPanel == nil else {
            super.mouseDown(with: event)
            return
        }
        beginMarquee(at: p, add: MPTodoBoard.additive(event))
    }

    /// 列里的空白处按下（列和它的文档视图把事件递过来）
    private func blankPress(_ event: NSEvent) {
        beginMarquee(at: convert(event.locationInWindow, from: nil), add: MPTodoBoard.additive(event))
    }

    private static func additive(_ event: NSEvent) -> Bool {
        event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift)
    }

    /// 从 p 开始拖出一个选择框；按住 ⌘ / Shift 是在已有选择上加选
    private func beginMarquee(at p: NSPoint, add: Bool) {
        endDrag()
        endMarquee()
        let base = add ? multiSel : []
        if !add, !multiSel.isEmpty { multiSel.removeAll(); applyMulti() }
        marquee = Marquee(start: p, current: p, base: base)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) {
            [weak self] ev in
            guard let self, self.marquee != nil else { return ev }
            let q = self.convert(ev.locationInWindow, from: nil)
            if ev.type == .leftMouseUp { self.finishMarquee(at: q); return ev }
            self.marquee?.current = q
            self.updateMarquee()
            return ev
        }
    }

    private var marqueeRect: NSRect? {
        guard let m = marquee else { return nil }
        return NSRect(x: min(m.start.x, m.current.x), y: min(m.start.y, m.current.y),
                      width: abs(m.current.x - m.start.x), height: abs(m.current.y - m.start.y))
    }

    private func updateMarquee() {
        guard let r = marqueeRect else { return }
        marqueeView.frame = r
        marqueeView.isHidden = r.width < 4 && r.height < 4
        var hits = marquee?.base ?? []
        for col in columns where !col.isHidden {
            for c in col.cards(intersecting: col.convert(r, from: self)) { hits.insert(c.issue.key) }
        }
        multiSel = hits
        applyMulti()
    }

    private func finishMarquee(at p: NSPoint) {
        marquee?.current = p
        let r = marqueeRect ?? .zero
        if r.width < 5, r.height < 5 {
            // 只点了一下空白：清掉选择
            if marquee?.base.isEmpty ?? true { multiSel.removeAll() }
        } else {
            updateMarquee()
        }
        endMarquee()
        applyMulti()
    }

    private func endMarquee() {
        if marquee != nil, let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        marquee = nil
        marqueeView.isHidden = true
    }

    private func applyMulti() {
        for c in columns {
            for v in c.cardViews { v.multiSelected = multiSel.contains(v.issue.key) }
        }
        refreshSelBar()
    }

    private func refreshSelBar() {
        selBar.isHidden = multiSel.isEmpty
        guard !multiSel.isEmpty else { return }
        selLabel.stringValue = "已选 \(multiSel.count) 张"
        mergeBtn.alphaValue = multiSel.count >= 2 ? 1 : 0.45
        selBar.needsLayout = true
    }

    /// ⌘ / Shift 点一张卡：加选或减选
    private func toggleMulti(_ key: String) {
        if multiSel.contains(key) { multiSel.remove(key) } else { multiSel.insert(key) }
        applyMulti()
    }

    private func clearMulti() { multiSel.removeAll(); applyMulti() }

    private func mergeSelected() { gatherMany(Array(multiSel)) }

    /// 多条选中聚合：选中的卡连同它们各自所在的线索并成一条；每次聚合都按内容重新起名
    func gatherMany(_ keys: [String]) {
        let th = FDTodoThreads.shared
        let flow = FDTodoFlow.shared
        var order: [String: Int] = [:]
        var n = 0
        for col in columns {
            for v in col.cardViews { order[v.issue.key] = n; n += 1 }
        }
        let ks = Array(Set(keys)).sorted {
            (order[$0] ?? Int.max, $0) < (order[$1] ?? Int.max, $1)
        }
        guard ks.count >= 2 else { flashHint("至少选两张卡才能并成一条线索"); return }
        let tids = Set(ks.compactMap { th.thread(ofKey: $0)?.id })
        if tids.count == 1, ks.allSatisfy({ th.thread(ofKey: $0)?.id == tids.first }) {
            flashHint("这些卡已经在同一条线索里了")
            return
        }
        var ms: [FDThreadMember] = []
        for k in ks {
            if let t = th.thread(ofKey: k) {
                for m in t.members where !ms.contains(where: { $0.key == m.key }) { ms.append(m) }
            } else if let m = flow.issue(k).map({ FDThreadMember(todo: $0.todo) }) {
                ms.append(m)
            }
        }
        guard ms.count >= 2 else { return }
        // 目标线索：选中的卡里已有的线索（成员最多的那条）；都没有就现建一条
        let target = tids.compactMap { th.thread(id: $0) }.max { $0.members.count < $1.members.count }
        let tid: String?
        if let target {
            th.merge(ms.filter { m in !target.members.contains(where: { $0.key == m.key }) }, into: target.id)
            tid = target.id
        } else {
            tid = th.create(title: "", members: ms)?.id
        }
        multiSel.removeAll()
        applyMulti()
        if let rep = ks.first.flatMap({ groupKeys(of: $0).first }) { selectedKey = rep }
        reload(open: open)
        let t = tid.flatMap { th.thread(id: $0) }
        flashHint("已并成一条线索：\(t?.title ?? "") · \(t?.members.count ?? 0) 条待办（抽屉里可拆散）")
        onChanged?()
    }

    private func finishDrag(at p: NSPoint) {
        let d = drag
        let target = d.flatMap { $0.moved ? hoverTarget(at: p, dragging: $0.key) : nil }
        let wasToggle = toggleClose
        endDrag()
        guard let d, d.moved else {
            // 豆包（办公模式）· 2026-12-16：点的是已经开着的那张卡、没拖 → 详情原路收回
            if wasToggle, let k = d?.key, let c = cardView(for: k) { collapseDetail(to: c) }
            return
        }
        if let target {
            // 松手在另一张卡上：并成线索（不换列）
            gather(key: d.key, into: target.issue.key)
            return
        }
        let local = columnsBox.convert(p, from: self)
        guard let col = columns.first(where: { !$0.isHidden && $0.frame.contains(local) }) else { return }
        drop(key: d.key, toColumn: col.index)
    }

    private func endDrag() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        drag = nil
        toggleClose = false
        hoverCard?.mergeHot = 0
        hoverCard = nil
        ghost.isHidden = true
        for c in columns { c.isDropTarget = false }
    }

    // MARK: 原位展开 / 原路收回（豆包（办公模式）· 2026-12-16）

    private func cardView(for key: String) -> MPBoardCard? {
        for col in columns {
            if let c = col.cardViews.first(where: { $0.issue.key == key }) { return c }
        }
        return nil
    }

    /// 点卡片：详情区从这张卡的位置和大小展开到最终位置，内容跟着淡入
    private func openDetail(from card: MPBoardCard) {
        detailOpen = true
        openedAt = Date()
        guard drawerHome.width > 60, !MPDawn.reduceMotion else { return }
        let r = card.convert(card.bounds, to: self)
        drawer.isMorphing = true
        drawerZoom.onProgress = { [weak self] t in
            self?.drawer.contentAlpha = max(0, min(1, (t - 0.12) / 0.6))
        }
        drawerZoom.onDone = { [weak self] in
            guard let self else { return }
            self.drawer.isMorphing = false
            self.drawer.contentAlpha = 1
            self.drawer.needsLayout = true
        }
        drawerZoom.open(from: r, to: drawerHome)
    }

    /// 再点同一张卡：详情区原路收回成这张卡的大小，收完回到空状态
    private func closeDetail(to card: MPBoardCard) {
        detailOpen = false
        guard drawerHome.width > 60, !MPDawn.reduceMotion else { drawer.show(nil); return }
        let r = card.convert(card.bounds, to: self)
        drawer.isMorphing = true
        drawerZoom.onProgress = { [weak self] t in
            self?.drawer.contentAlpha = max(0, min(1, (t - 0.12) / 0.6))
        }
        drawerZoom.onDone = { [weak self] in
            guard let self else { return }
            self.drawer.isMorphing = false
            self.drawer.contentAlpha = 1
            self.drawer.frame = self.drawerHome
            self.drawer.show(nil)
        }
        drawerZoom.close(to: r, from: drawerHome)
    }

    private func collapseDetail(to card: MPBoardCard) {
        selectedKey = nil
        applySelection()
        closeDetail(to: card)
    }

    /// 把一张卡放到某一列 = 改状态（合并显示时跟它同一组的成员一起改；已完成的卡可以拖回前面的列）
    func drop(key: String, toColumn index: Int) {
        guard index >= 0, index < FDFlowStatus.boardColumns.count,
              FDTodoFlow.shared.issue(key) != nil else { return }
        setGroup(groupKeys(of: key), to: FDFlowStatus.boardColumns[index].statuses[0], column: index)
    }

    // MARK: 隐藏列（豆包（办公模式）· 2026-12-14）

    private func applyHiddenColumns() {
        let hid = hiddenCols
        for (i, c) in columns.enumerated() {
            c.isHidden = (i != 0 && hid.contains(i))
        }
        colsBtn.setTitle(hid.isEmpty ? "列" : "列 · 藏 \(hid.count)")
    }

    private func toggleColumn(_ i: Int) {
        guard i >= 1, i < columns.count else { return }
        var s = hiddenCols
        if s.contains(i) { s.remove(i) } else { s.insert(i) }
        MPTodoBoard.saveHiddenColumns(s)
        applyHiddenColumns()
        hideTip()
        needsLayout = true
        reload(open: open)
        onChanged?()
    }

    /// 「列」按钮：列出除「待办」以外的每一列，打勾的是显示着的
    private func popColumnsMenu() {
        let menu = NSMenu()
        var keep: [MPBoardMenuAction] = []
        let hid = hiddenCols
        for i in 1..<columns.count {
            let on = !hid.contains(i)
            let it = NSMenuItem(title: (on ? "✓ " : "　") + "显示「" + FDFlowStatus.boardColumns[i].title + "」列",
                                action: #selector(MPBoardMenuAction.fire), keyEquivalent: "")
            let a = MPBoardMenuAction { [weak self] in self?.toggleColumn(i) }
            it.target = a
            keep.append(a)
            menu.addItem(it)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: colsBtn.frame.minX, y: colsBtn.frame.maxY + 4), in: self)
        _ = keep
    }

    // MARK: 标签筛选（豆包（办公模式）· 2026-12-17）

    /// 点「标签」按钮：正在筛就取消；没筛就弹出看板上现有的标签
    private func tagButtonTap() {
        if tagFilter != nil {
            tagFilter = nil
            reload(open: open)
            return
        }
        popTagsMenu()
    }

    private func setTagFilter(_ chip: FDTodoTagChip) {
        tagFilter = chip
        reload(open: open)
        flashHint("只看「\(chip.kind.label)：\(chip.text)」· 再点一次这个标签或「标签」按钮取消")
    }

    /// 点卡上的标签：同一个标签再点一次 = 取消
    private func toggleTagFilter(_ chip: FDTodoTagChip) {
        if let f = tagFilter, f.sameAs(chip) {
            tagFilter = nil
            reload(open: open)
            flashHint("已取消标签筛选")
        } else {
            setTagFilter(chip)
        }
    }

    private func popTagsMenu() {
        var counts: [String: (FDTodoTagChip, Int)] = [:]
        var order: [String] = []
        for col in columns where !col.isHidden {
            for c in col.cardViews {
                for ch in c.tagItems {
                    let k = ch.kind.rawValue + "|" + ch.text.lowercased()
                    if var cur = counts[k] { cur.1 += 1; counts[k] = cur }
                    else { counts[k] = (ch, 1); order.append(k) }
                }
            }
        }
        let menu = NSMenu()
        var keep: [MPBoardMenuAction] = []
        let at = NSPoint(x: tagBtn.frame.minX, y: tagBtn.frame.maxY + 4)
        guard !order.isEmpty else {
            menu.addItem(NSMenuItem(title: "看板上还没有标签（后台正在认，也可以在详情里手填）",
                                    action: nil, keyEquivalent: ""))
            menu.popUp(positioning: nil, at: at, in: self)
            return
        }
        for kind in FDTodoTagKind.allCases {
            let keys = order.filter { counts[$0]?.0.kind == kind }
                .sorted { (counts[$0]?.0.text ?? "") < (counts[$1]?.0.text ?? "") }
            guard !keys.isEmpty else { continue }
            let head = NSMenuItem(title: kind.label, action: nil, keyEquivalent: "")
            head.isEnabled = false
            menu.addItem(head)
            for key in keys {
                guard let (chip, n) = counts[key] else { continue }
                let it = NSMenuItem(title: "\(chip.text)　\(n)",
                                    action: #selector(MPBoardMenuAction.fire), keyEquivalent: "")
                let a = MPBoardMenuAction { [weak self] in self?.setTagFilter(chip) }
                it.target = a
                keep.append(a)
                menu.addItem(it)
            }
        }
        menu.popUp(positioning: nil, at: at, in: self)
        _ = keep
    }

    // MARK: 悬停说明（豆包（办公模式）· 2026-12-14）

    private func hideTip() {
        tipIntent.cancel()
        tipView?.removeFromSuperview()
        tipView = nil
    }

    /// 鼠标移到一张卡上：它要是代表一条线索，就把这条例线的说明弹出来
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下走意图提示 —— 指针慢下来才出，已经开着就即时跟随
    private func showTip(for card: MPBoardCard, _ on: Bool) {
        guard on, drag == nil, inboxPanel == nil, settingsPanel == nil else { hideTip(); return }
        let th = FDTodoThreads.shared
        guard let t = th.thread(ofKey: card.issue.key), t.members.count >= 2 else { hideTip(); return }
        if MPDawn.on, tipView == nil {
            tipIntent.move(to: NSEvent.mouseLocation) { [weak self] in self?.showTipNow(for: card) }
            return
        }
        tipIntent.cancel()
        showTipNow(for: card)
    }

    private func showTipNow(for card: MPBoardCard) {
        let th = FDTodoThreads.shared
        guard let t = th.thread(ofKey: card.issue.key), t.members.count >= 2 else { hideTip(); return }
        let flow = FDTodoFlow.shared
        let done = t.members.filter { flow.issue($0.key)?.status.isTerminal ?? true }.count
        hideTip()
        let tip = MPThreadTip(thread: t, done: done)
        let tw = MPThreadTip.width
        let thh = MPThreadTip.height(for: t, width: tw)
        let f = card.convert(card.bounds, to: self)
        var x = f.minX - tw - 8
        if x < 8 { x = f.maxX + 8 }                 // 最左边那列放不下：挪到卡片右边，别盖住卡
        if x + tw > bounds.width - 8 { x = max(8, bounds.width - tw - 8) }
        var y = f.minY - 4
        y = min(max(8, y), max(8, bounds.height - thh - 8))
        tip.frame = NSRect(x: x, y: y, width: tw, height: thh)
        addSubview(tip)
        tipView = tip
    }

    // MARK: 归档（豆包（办公模式）· 2026-12-14）

    /// 归档一组已收尾的待办：页面上再也看不到它们（数据还留在文件里）
    func archive(keys: [String]) {
        let flow = FDTodoFlow.shared
        var n = 0
        for k in keys where flow.issue(k)?.status.isTerminal == true {
            flow.setArchived(true, key: k)
            n += 1
        }
        guard n > 0 else { return }
        if let s = selectedKey, keys.contains(s) { selectedKey = nil }
        multiSel.subtract(keys)
        hideTip()
        reload(open: open)
        onChanged?()
        flashHint("已归档 \(n) 条 · 页面上不再显示")
    }

    /// 已完成列的「全部归档」：把已收尾的一次性全归档
    func archiveAllFinished() {
        let n = FDTodoFlow.shared.archiveAllFinished()
        selectedKey = nil
        multiSel.removeAll()
        hideTip()
        reload(open: open)
        onChanged?()
        flashHint(n > 0 ? "已归档 \(n) 条 · 页面上不再显示" : "没有可归档的")
    }

    // MARK: 浮层

    private func toggleInbox() {
        if inboxPanel != nil {
            inboxPanel?.removeFromSuperview(); inboxPanel = nil
            return
        }
        settingsPanel?.removeFromSuperview(); settingsPanel = nil
        let p = MPInboxPanel(frame: NSRect(x: 0, y: 36, width: 460, height: 320))
        p.onClose = { [weak self] in
            self?.inboxPanel?.removeFromSuperview(); self?.inboxPanel = nil
        }
        p.onPick = { [weak self] k in
            guard let self else { return }
            self.selectedKey = k
            self.inboxPanel?.removeFromSuperview(); self.inboxPanel = nil
            self.reload(open: self.open)
        }
        addSubview(p)
        inboxPanel = p
        needsLayout = true
        p.reload()
    }

    private func toggleSettings() {
        if settingsPanel != nil {
            settingsPanel?.removeFromSuperview(); settingsPanel = nil
            return
        }
        inboxPanel?.removeFromSuperview(); inboxPanel = nil
        let p = MPFlowSettingsPanel(frame: NSRect(x: 40, y: 40, width: 680, height: 600))
        p.onClose = { [weak self] in
            self?.settingsPanel?.removeFromSuperview(); self?.settingsPanel = nil
        }
        p.onSaved = { [weak self] in
            guard let self else { return }
            self.reload(open: self.open)
            self.onChanged?()
        }
        addSubview(p)
        settingsPanel = p
        needsLayout = true
        p.reload()
    }

    // MARK: 自检用

    func debugCounts() -> [Int] { columns.map { $0.cardViews.count } }
    func debugColumnFrames() -> [NSRect] { columns.map { $0.frame } }

    func debugSelect(_ key: String?) {
        selectedKey = key
        reload(open: open)
    }

    // MARK: 自检用（改标题 / 执行设置 · 豆包（办公模式）· 2026-12-15）

    func debugSelectedKey() -> String? { selectedKey }
    // 豆包（办公模式）· 2026-12-16：原位展开 / 收回、边缘流光
    func debugDrawerHome() -> NSRect { drawerHome }
    func debugDrawerFrame() -> NSRect { drawer.frame }
    func debugDrawerMorphing() -> Bool { drawer.isMorphing }
    func debugDrawerContentAlpha() -> CGFloat { drawer.contentAlpha }
    func debugDetailOpen() -> Bool { detailOpen }
    func debugInboxBeamRunning() -> Bool { inboxBeam.running }
    func debugCardRect(_ key: String) -> NSRect {
        cardView(for: key).map { $0.convert($0.bounds, to: self) } ?? .zero
    }
    /// 自检用：把某张卡设成聚拢目标（nil = 清掉）
    func debugSetMergeHot(_ key: String?) -> Bool {
        for col in columns { for c in col.cardViews { c.mergeHot = 0 } }
        guard let key, let c = cardView(for: key) else { return false }
        c.mergeHot = 1
        return c.debugBeam.running
    }
    /// 自检用：点一张卡（只走「原位展开」这段，不装鼠标监视器）
    func debugOpenFromCard(_ key: String) -> Bool {
        guard let c = cardView(for: key) else { return false }
        selectedKey = key
        applySelection()
        drawer.show(FDTodoFlow.shared.issue(key))
        if !detailOpen { openDetail(from: c) }
        return true
    }
    /// 自检用：再点同一张卡（只走「原路收回」这段）
    func debugCloseToCard(_ key: String) -> Bool {
        guard let c = cardView(for: key) else { return false }
        collapseDetail(to: c)
        return true
    }
    /// 自检用：手动推进详情区的展开 / 收回动画（不依赖主循环里的定时器）
    func debugTickDrawer(_ dt: TimeInterval) -> Bool { drawerZoom.dawnTick(dt) }
    func debugDrawerHasTitleEdit() -> Bool { drawer.debugEditButton() }
    func debugDrawerTitleEditing() -> Bool { drawer.debugTitleEditing() }
    func debugDrawerRenameError() -> String? { drawer.debugRenameError() }
    func debugBeginTitleEdit() { drawer.debugBeginTitleEdit() }
    func debugCommitTitle(_ raw: String) { _ = drawer.debugCommitTitle(raw) }
    func debugSettingsOpaque() -> Bool {
        guard let c = settingsPanel?.layer?.backgroundColor else { return false }
        return c.alpha >= 0.999
    }
    func debugSettingsOrder() -> [(id: String, online: Bool)] { settingsPanel?.debugOrder() ?? [] }

    func debugKey(inColumn index: Int) -> String? {
        guard index >= 0, index < columns.count else { return nil }
        return columns[index].cardViews.first?.issue.key
    }

    func debugBadge(inColumn index: Int) -> String? {
        guard index >= 0, index < columns.count else { return nil }
        return columns[index].cardViews.first?.threadBadge
    }

    func debugHasCard(_ key: String) -> Bool {
        columns.contains { $0.cardViews.contains { $0.issue.key == key } }
    }

    func debugCollapseTitle() -> String {
        (collapseBtn as? MPTapButton)?.title ?? (collapseBtn as? MPDawnSwitchButton)?.title ?? ""
    }

    func debugToggleCollapse() { toggleCollapse() }

    /// 豆包（办公模式）· 2026-12-14：自检拖动聚拢用
    /// 豆包（办公模式）· 2026-12-14：某张卡上的角标文字
    func debugBadge(key: String) -> String? {
        columns.flatMap { $0.cardViews }.first { $0.issue.key == key }?.threadBadge
    }
    func debugCardKeys(inColumn index: Int) -> [String] {
        guard index >= 0, index < columns.count else { return [] }
        return columns[index].cardViews.map { $0.issue.key }
    }

    func debugGather(key a: String, into b: String) { gather(key: a, into: b) }

    // 豆包（办公模式）· 2026-12-17：标签自检用 —— 某张卡上实际画出来的标签、按某个标签筛 / 取消
    func debugTagTexts(key: String) -> [String] {
        columns.flatMap { $0.cardViews }.first { $0.issue.key == key }?.debugTagTexts() ?? []
    }
    func debugSetTagFilter(_ chip: FDTodoTagChip?) {
        tagFilter = chip
        reload(open: open)
    }
    /// 豆包（办公模式）· 2026-12-17：自检用 —— 这张卡还是不是原来那个对象（标签变化时不该重建整块看板）
    func debugCardIdentity(key: String) -> ObjectIdentifier? {
        columns.flatMap { $0.cardViews }.first { $0.issue.key == key }.map { ObjectIdentifier($0) }
    }
    /// 豆包（办公模式）· 2026-12-17：自检用 —— 这张卡上的标签原值（不按格子宽度截断）
    func debugTagValues(key: String) -> [String] {
        columns.flatMap { $0.cardViews }.first { $0.issue.key == key }?.tagItems.map { $0.text } ?? []
    }
    func debugTagButtonTitle() -> String { tagBtn.title }

    func debugHint() -> String { hintLabel.stringValue }

    func debugCardText(_ key: String) -> String? {
        for c in columns {
            if let v = c.cardViews.first(where: { $0.issue.key == key }) { return v.displayText }
        }
        return nil
    }

    // MARK: 自检用（选择框与松手合并 · 豆包（办公模式）· 2026-12-14）

    /// 拖着 key 这张卡压到某列第 card 张卡上时，认出来的聚拢目标是谁
    func debugHoverTarget(column: Int, card: Int, dragging key: String) -> String? {
        guard column >= 0, column < columns.count else { return nil }
        let col = columns[column]
        guard card >= 0, card < col.cardViews.count else { return nil }
        let c = col.cardViews[card]
        let inColumn = c.convert(NSPoint(x: c.bounds.midX, y: c.bounds.midY), to: col)
        return hoverTarget(at: convert(inColumn, from: col), dragging: key)?.issue.key
    }

    /// 看板上现在选中的卡（按列里的先后）
    func debugMultiKeys() -> [String] {
        columns.flatMap { $0.cardViews.map { $0.issue.key } }.filter { multiSel.contains($0) }
    }
    func debugSelBarText() -> String { selBar.isHidden ? "" : selLabel.stringValue + " · " + mergeBtn.title }
    func debugGhostText() -> String { ghost.stringValue }
    func debugToggleMulti(_ key: String) { toggleMulti(key) }
    func debugClearMulti() { clearMulti() }
    func debugMergeSelected() { mergeSelected() }
    func debugEndDrag() { endDrag() }
    func debugCardCenter(_ key: String) -> NSPoint? {
        for col in columns {
            if let c = col.cardViews.first(where: { $0.issue.key == key }) {
                return c.convert(NSPoint(x: c.bounds.midX, y: c.bounds.midY), to: self)
            }
        }
        return nil
    }
    /// 模拟在 a 按下、拖到 b（不松手，留着选择框给截图）
    func debugMarqueePreview(from a: NSPoint, to b: NSPoint) {
        beginMarquee(at: a, add: false)
        marquee?.current = b
        updateMarquee()
    }
    /// 模拟在 a 按下、拖到 b 松手
    func debugMarquee(from a: NSPoint, to b: NSPoint) {
        debugMarqueePreview(from: a, to: b)
        finishMarquee(at: b)
    }
    func debugEndMarquee() { endMarquee() }
    /// 模拟把 key 拖起来压到 target 上停 seconds 秒、不松手：返回这期间有没有被合并
    func debugHold(key: String, over target: String, seconds: TimeInterval) -> Bool {
        guard let p = debugCardCenter(target) else { return false }
        drag = Drag(key: key, start: p, moved: true)
        dragTitle = "自检"
        ghost.isHidden = false
        moveGhost(to: p)
        updateHover(p, dragging: key)
        let until = Date().addingTimeInterval(seconds)
        while Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        let th = FDTodoThreads.shared
        guard let a = th.thread(ofKey: key), let b = th.thread(ofKey: target) else { return false }
        return a.id == b.id
    }
    /// 留着「松手并入」的提示给截图
    func debugHoverPill(key: String, over target: String) {
        guard let p = debugCardCenter(target) else { return }
        drag = Drag(key: key, start: p, moved: true)
        dragTitle = "自检"
        ghost.isHidden = false
        moveGhost(to: p)
        updateHover(p, dragging: key)
    }
    /// 模拟把 key 拖到 target 这张卡上松手
    func debugRelease(key: String, over target: String) {
        guard let p = debugCardCenter(target) else { return }
        drag = Drag(key: key, start: p, moved: true)
        finishDrag(at: p)
    }
    /// 模拟把 key 拖到某一列的空白处松手；那一列没有空白就返回 false
    func debugReleaseBlank(key: String, column: Int) -> Bool {
        guard column >= 0, column < columns.count,
              let q = columns[column].blankPointBelowCards() else { return false }
        let p = convert(q, from: columns[column])
        drag = Drag(key: key, start: p, moved: true)
        finishDrag(at: p)
        return true
    }

    // MARK: 自检用（隐藏列 / 悬停说明 / 关键角色 / 归档 · 豆包（办公模式）· 2026-12-14）

    func debugHiddenColumns() -> [Int] {
        columns.enumerated().compactMap { $0.element.isHidden ? $0.offset : nil }
    }
    func debugToggleColumn(_ i: Int) { toggleColumn(i) }
    func debugColsButtonTitle() -> String { colsBtn.title }
    func debugShowTip(key: String) -> Bool {
        guard let c = columns.flatMap({ $0.cardViews }).first(where: { $0.issue.key == key }) else {
            return false
        }
        showTipNow(for: c)
        return tipView != nil
    }
    func debugTipText() -> String { tipView?.debugText ?? "" }
    func debugTipOpaque() -> Bool { tipView?.debugOpaque ?? false }
    func debugHideTip() { hideTip() }
    func debugPersonText(_ key: String) -> String? {
        columns.flatMap { $0.cardViews }.first { $0.issue.key == key }?.personText
    }
    /// 自检用：这张卡底部实际画出来的角标
    func debugChipTexts(_ key: String) -> [String] {
        columns.flatMap { $0.cardViews }.first { $0.issue.key == key }?.debugChipTexts() ?? []
    }
    /// 自检用：把这张卡离屏截一张图
    func debugCardSnapshot(_ key: String, to path: String) -> Bool {
        guard let c = columns.flatMap({ $0.cardViews }).first(where: { $0.issue.key == key }),
              let rep = c.bitmapImageRepForCachingDisplay(in: c.bounds) else { return false }
        c.cacheDisplay(in: c.bounds, to: rep)
        guard let d = rep.representation(using: .png, properties: [:]) else { return false }
        try? d.write(to: URL(fileURLWithPath: path))
        return FileManager.default.fileExists(atPath: path)
    }
    func debugCanArchive(_ key: String) -> Bool {
        columns.flatMap { $0.cardViews }.first { $0.issue.key == key }?.canArchive ?? false
    }
    func debugArchive(key: String) { archive(keys: groupKeys(of: key)) }
    func debugArchiveAll() { archiveAllFinished() }

    func debugToggleInbox() { toggleInbox() }
    func debugToggleSettings() { toggleSettings() }
    func debugToggleClock() { toggleClock() }
}

// MARK: - 命令行自检（界面部分）

extension FDTodoFlowSelfTest {
    static func runBoard(prefix: String) -> Bool {
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print((cond ? "PASS  " : "FAIL  ") + what)
            if !cond { ok = false }
        }
        func snap(_ v: NSView, _ path: String) {
            v.layoutSubtreeIfNeeded()
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                try? d.write(to: URL(fileURLWithPath: path))
            }
        }

        let flow = FDTodoFlow.shared
        let open = FDIdle.scanClips()
        // 垫一层宫殿底色，截图里才看得出玻璃卡片的层次
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 1320, height: 680))
        holder.wantsLayer = true
        holder.layer?.backgroundColor = MPSkin.active.backdropTint.cgColor
        let board = MPTodoBoard(frame: holder.bounds)
        holder.addSubview(board)
        board.reload(open: open)
        let counts = board.debugCounts()
        check(counts.count == 5, "看板五列：待办 / 进行中 / 待评审 / 阻塞 / 已完成")
        check(counts[0] >= 5, "待办列里有清单里的待办（\(counts[0]) 条）")
        check(counts[2] >= 1, "待评审列里有智能体交付的（\(counts[2]) 条）")
        check(counts[4] >= 2, "已完成列里有已取消的（\(counts[4]) 条）")
        let allKeys = (0..<5).compactMap { board.debugKey(inColumn: $0) }
        check(Set(allKeys).count == allKeys.count, "同一张卡不会出现在两列里")
        snap(holder, prefix + "-board.png")
        check(FileManager.default.fileExists(atPath: prefix + "-board.png"), "看板能离屏截图")

        // 点开待评审那张卡 → 抽屉
        if let k = board.debugKey(inColumn: 2) {
            board.debugSelect(k)
            snap(holder, prefix + "-board-detail.png")
            check(FileManager.default.fileExists(atPath: prefix + "-board-detail.png"), "详情抽屉能离屏截图")
            // 拖回「待办」= 打回
            board.drop(key: k, toColumn: 0)
            check(flow.issue(k)?.status == .todo, "拖回待办列 = 打回")
            // 拖到「已完成」= 评审通过（会问处理结论）
            FDConclusionPanel.askSecondsOverride = 1
            board.drop(key: k, toColumn: 4)
            check(flow.issue(k)?.status == .done && FDDone.isDone(flow.issue(k)!.todo),
                  "拖到已完成列 = 评审通过并勾掉源头")
            FDConclusionPanel.shared.hide()
            FDConclusionPanel.askSecondsOverride = nil
            // 再拖回「进行中」= 重新打开
            board.drop(key: k, toColumn: 1)
            check(flow.issue(k)?.status == .inProgress && !FDDone.isDone(flow.issue(k)!.todo),
                  "从已完成拖回进行中 = 重新打开")
            board.drop(key: k, toColumn: 0)
        } else {
            check(false, "待评审列里有卡")
        }

        // 收件箱 / 设置浮层
        // 看板上的倒计时
        if let k = board.debugKey(inColumn: 0) {
            board.debugSelect(k)
            board.debugToggleClock()
            let txt = board.debugClockText()
            check(FDTodoClock.shared.entry(k) != nil && txt.contains("⏱"),
                  "看板上能给选中的卡起倒计时（\(txt)）")
            board.debugToggleClock()
            check(FDTodoClock.shared.entry(k) == nil, "再点一次撤掉倒计时")
        } else {
            check(false, "待办列里有卡")
        }

        board.debugToggleInbox()
        board.layoutSubtreeIfNeeded()
        snap(holder, prefix + "-board-inbox.png")
        check(FileManager.default.fileExists(atPath: prefix + "-board-inbox.png"), "收件箱浮层能离屏截图")
        board.debugToggleInbox()
        board.debugToggleSettings()
        board.layoutSubtreeIfNeeded()
        snap(holder, prefix + "-board-settings.png")
        check(FileManager.default.fileExists(atPath: prefix + "-board-settings.png"), "执行设置浮层能离屏截图")
        board.debugToggleSettings()

        // 清单行上的徽标
        let failKey = open.first { $0.text.hasPrefix("FAIL") }.map { FDDone.key($0) }
        let chips = mpFlowChips(failKey.flatMap { flow.issue($0) })
        check(chips?.contains("失败") == true, "清单行会挂「失败」徽标（\(chips ?? "无")）")
        let plain = mpFlowChips(nil)
        check(plain == nil, "没进过流程的待办不挂徽标")

        // 线索：豆包（办公模式）· 2026-12-14
        let th = FDTodoThreads.shared
        th.resetForTest()
        let wasCollapsed = FDTodoThreads.collapsed
        let modelWas = FDThreadNaming.useModel
        FDThreadNaming.useModel = false          // 自检不联网：只用本地起名
        let pair = open.filter { $0.text.hasPrefix("写周报") || $0.text.hasPrefix("回复客户邮件") }
        if pair.count == 2, let t = th.create(title: "周报与客户邮件", members: pair.map { FDThreadMember(todo: $0) }) {
            let k1 = FDDone.key(pair[0]), k2 = FDDone.key(pair[1])
            check(th.badge(forKey: k1) == "线索 · 2 条", "手动聚合成线索，卡片挂「线索 · 2 条」角标")
            board.reload(open: open)
            check(board.debugHasCard(k1) && !board.debugHasCard(k2), "合并显示：只画代表那张卡")
            check(board.debugBadge(inColumn: 0)?.contains("线索") == true, "代表卡上挂着线索角标")
            board.debugSelect(k1)
            snap(holder, prefix + "-board-thread.png")
            check(FileManager.default.fileExists(atPath: prefix + "-board-thread.png"), "线索抽屉能离屏截图")
            board.drop(key: k1, toColumn: 1)
            check(flow.issue(k1)?.status == .inProgress && flow.issue(k2)?.status == .inProgress,
                  "拖卡：整条线索一起改状态")
            board.drop(key: k1, toColumn: 0)
            check(flow.issue(k1)?.status == .todo && flow.issue(k2)?.status == .todo, "拖回去：整条线索一起回待办")
            board.debugToggleCollapse()
            check(board.debugCollapseTitle().contains("关") && board.debugHasCard(k2),
                  "关掉合并：每条待办各占一张卡")
            board.debugToggleCollapse()
            check(board.debugCollapseTitle().contains("开") && !board.debugHasCard(k2), "再打开合并：又合成一张")
            let tp = MPThreadsPage(frame: NSRect(x: 0, y: 0, width: 900, height: 420))
            tp.reload()
            check(tp.debugCount() == 1 && tp.debugFirstTitle() == "周报与客户邮件", "线索页列出一条线索")
            snap(tp, prefix + "-threads.png")
            check(FileManager.default.fileExists(atPath: prefix + "-threads.png"), "线索页能离屏截图")
            let pairKeys = Set(pair.map { FDDone.key($0) })
            let wasOnly = MPThreadsPage.onlyMulti
            if let solo = open.first(where: { !pairKeys.contains(FDDone.key($0)) }),
               let s = th.create(title: "单条线索", members: [FDThreadMember(todo: solo)]) {
                tp.reload()
                check(tp.debugCount() == 1 && tp.debugHeader().contains("另 1 条"),
                      "只有一条待办的线索默认不列，标题写明另有几条：" + tp.debugHeader())
                tp.debugToggleOnlyMulti()
                check(tp.debugCount() == 2, "关掉「只看多条」后单条也列出来")
                tp.debugToggleOnlyMulti()
                check(tp.debugCount() == 1, "再打开又只剩多条")
                th.dissolve(id: s.id)
            }
            MPThreadsPage.onlyMulti = wasOnly
            th.dissolve(id: t.id)
            board.reload(open: open)
            check(board.debugHasCard(k2) && board.debugBadge(inColumn: 0) == nil,
                  "拆散后两条各归各位、角标消失")
        } else {
            check(false, "清单里有两条可以归成线索的待办")
        }
        // 标签：豆包（办公模式）· 2026-12-17 —— 卡上显示客户 / 项目 / 型号 / feature，点标签按它筛
        if let w = open.first(where: { $0.text.hasPrefix("写周报") }),
           let m = open.first(where: { $0.text.hasPrefix("回复客户邮件") }) {
            let kw = FDDone.key(w), km = FDDone.key(m)
            FDTodoTags.setManual([.customer: "大华", .project: "SC236 项目", .model: "SC236",
                                   .feature: "PCB 改版"], for: w)
            FDTodoTags.setManual([.customer: "大华", .project: "天线案", .model: "FM350",
                                   .feature: "IMEI 规则"], for: m)
            board.reload(open: open)
            board.layoutSubtreeIfNeeded()      // 卡片要先排好版，卡宽才是真的
            let drawn = board.debugTagTexts(key: kw)
            check(drawn.count == 4 && drawn[0] == "大华" && drawn[1].hasPrefix("SC236")
                  && drawn[2].hasPrefix("SC236") && drawn[3].hasPrefix("PCB"),
                  "卡上四个标签都在：客户 / 项目 / 型号 / feature（只显示值，格子窄就截断）："
                  + drawn.joined(separator: " | "))
            let drawn2 = board.debugTagTexts(key: km)
            check(drawn2.count == 4 && drawn2[0] == "大华" && drawn2[2].hasPrefix("FM350"),
                  "第二条待办有自己的一套标签：" + drawn2.joined(separator: " | "))
            snap(holder, prefix + "-board-tags.png")
            check(FileManager.default.fileExists(atPath: prefix + "-board-tags.png"), "带标签的看板能离屏截图")
            // 豆包（办公模式）· 2026-12-17：后台认出来的标签到了 —— 卡还是原来那些卡，只改标签
            // （离屏自检没有窗口，观察者会直接返回，所以这里直接调刷新）
            let cardBefore = board.debugCardIdentity(key: kw)
            FDTodoTags.setManual([.customer: "大华", .project: "SC236 项目", .model: "SC236",
                                   .feature: "PCB 改版 v2"], for: w)
            board.refreshTags()
            board.layoutSubtreeIfNeeded()
            check(board.debugCardIdentity(key: kw) == cardBefore
                  && board.debugTagValues(key: kw).last == "PCB 改版 v2",
                  "标签变化：只改卡上的标签，卡不重建（不会整页重排重画）")
            FDTodoTags.setManual([.customer: "大华", .project: "SC236 项目", .model: "SC236",
                                   .feature: "PCB 改版"], for: w)
            board.reload(open: open)
            let before = board.debugCounts().reduce(0, +)
            board.debugSetTagFilter(FDTodoTagChip(kind: .model, text: "FM350"))
            check(board.debugCounts().reduce(0, +) == 1 && board.debugHasCard(km) && !board.debugHasCard(kw),
                  "按型号 FM350 筛：只剩带这个型号的那张卡")
            check(board.debugTagButtonTitle().contains("FM350"), "工具栏按钮写着正在筛的标签："
                  + board.debugTagButtonTitle())
            snap(holder, prefix + "-board-tags-filter.png")
            board.debugSetTagFilter(nil)
            check(board.debugCounts().reduce(0, +) == before && board.debugTagButtonTitle() == "🏷 标签",
                  "取消筛选：卡都回来了，按钮恢复成「标签」")
            try? FileManager.default.removeItem(at: FDTodoTags.file)
            FDTodoTags.resetForTest()
            board.reload(open: open)
            board.layoutSubtreeIfNeeded()
            check(board.debugTagTexts(key: kw).isEmpty && board.debugTagTexts(key: km).isEmpty,
                  "清掉标签后卡上不再画")
        } else {
            check(false, "清单里有可以打标签的两条待办")
        }

        // 松手聚合 + 选择框（豆包（办公模式）· 2026-12-14）
        let gA = open.first { $0.text.hasPrefix("FAIL") }.map { FDDone.key($0) }
        let gB = open.first { $0.text.hasPrefix("HANG") }.map { FDDone.key($0) }
        let gC = open.first { $0.text.hasPrefix("NOISY") }.map { FDDone.key($0) }
        let gD = open.first { $0.text.hasPrefix("BACKLOG") }.map { FDDone.key($0) }
        let kW = open.first { $0.text.hasPrefix("写周报") }.map { FDDone.key($0) }
        let kM = open.first { $0.text.hasPrefix("回复客户邮件") }.map { FDDone.key($0) }
        if let gA, let gB, let gC, let gD, let kW, let kM {
            board.reload(open: open)
            let keys0 = board.debugCardKeys(inColumn: 0)
            if let ia = keys0.firstIndex(of: gA) {
                check(board.debugHoverTarget(column: 0, card: ia, dragging: gA) == nil,
                      "压在自己身上不算聚拢")
                check(board.debugHoverTarget(column: 0, card: ia, dragging: gB) == gA,
                      "拖到这张卡上：认得出聚拢目标")
            } else {
                check(false, "待办列里找得到要拖的卡")
            }
            check(board.debugHold(key: gA, over: gB, seconds: 1.0) == false,
                  "压住 1 秒不松手：不会自动合并")
            check(board.debugGhostText() == "松手 · 并成一条线索",
                  "压着的时候提示松手才并：" + board.debugGhostText())
            board.debugHoverPill(key: gA, over: gB)
            snap(holder, prefix + "-board-release.png")
            check(FileManager.default.fileExists(atPath: prefix + "-board-release.png"), "松手前的提示能离屏截图")
            board.debugEndDrag()
            board.debugRelease(key: gA, over: gB)
            let gt = th.thread(ofKey: gA)
            check(gt != nil && gt?.id == th.thread(ofKey: gB)?.id, "松手在另一张卡上：两张卡并成一条线索")
            check(flow.issue(gA)?.status == .todo && flow.issue(gB)?.status == .todo, "松手在卡上：只并线索，不换列")
            check(board.debugHint().contains("已并成一条线索"), "提示写明已并成一条线索：" + board.debugHint())
            check(board.debugHasCard(gA) && !board.debugHasCard(gB), "合并显示：另一张收进代表卡里")
            check(board.debugCardText(gA) == gt?.title,
                  "卡片换成线索的新名字：「\(gt?.title ?? "")」")
            board.debugSelect(gA)
            snap(holder, prefix + "-board-gather.png")
            check(FileManager.default.fileExists(atPath: prefix + "-board-gather.png"), "聚拢后的看板能离屏截图")
            let seq1 = gt?.nameSeq ?? 0
            board.debugGather(key: gC, into: gA)
            let gt2 = th.thread(ofKey: gC)
            check(gt2?.id == gt?.id && gt2?.members.count == 3, "再并一张进来：并进同一条线索")
            check((gt2?.nameSeq ?? 0) == seq1 + 1, "每次聚合都重新起一次名")
            check(gt2?.title == FDThreadNaming.local(gt2?.members ?? []),
                  "新名字按三条的内容重新生成：「\(gt2?.title ?? "")」")
            board.debugGather(key: gC, into: gA)
            check(th.count() == 1 && board.debugHint().contains("已经在同一条线索里"),
                  "同一条线索里的两张卡再聚拢：不动")
            check(board.debugReleaseBlank(key: gD, column: 1) && flow.issue(gD)?.status == .inProgress,
                  "松手在空白处：换列改状态")
            check(board.debugReleaseBlank(key: gD, column: 0) && flow.issue(gD)?.status == .todo,
                  "再松回待办列的空白处：回到待办")

            // 选择框：框住两张相邻的卡（线索的代表卡 + 一条还没归类的）→ 点「并成一条线索」
            check(board.debugMultiKeys().isEmpty && board.debugSelBarText().isEmpty, "没选的时候不出现合并条")
            if let pA = board.debugCardCenter(gA), let pD = board.debugCardCenter(gD) {
                board.debugMarqueePreview(from: NSPoint(x: pA.x - 6, y: pA.y - 6),
                                         to: NSPoint(x: pD.x + 6, y: pD.y + 6))
                check(board.debugMultiKeys() == [gA, gD],
                      "选择框圈住两张卡：" + board.debugMultiKeys().joined(separator: ","))
                check(board.debugSelBarText().contains("已选 2 张") && board.debugSelBarText().contains("并成一条线索"),
                      "底部出现合并条：" + board.debugSelBarText())
                snap(holder, prefix + "-board-select.png")
                check(FileManager.default.fileExists(atPath: prefix + "-board-select.png"), "选择框能离屏截图")
                board.debugEndMarquee()
                let seq0 = th.thread(ofKey: gA)?.nameSeq ?? 0
                board.debugMergeSelected()
                let st = th.thread(ofKey: gD)
                check(st != nil && st?.id == th.thread(ofKey: gA)?.id && st?.members.count == 4 && th.count() == 1,
                      "点「并成一条线索」：选中的两张（连同各自的线索）并成一条线索")
                check((st?.nameSeq ?? 0) == seq0 + 1 && st?.title == FDThreadNaming.local(st?.members ?? []),
                      "合并后重新起名：「\(st?.title ?? "")」")
                check(board.debugMultiKeys().isEmpty && board.debugSelBarText().isEmpty, "合并后选择清空")
                check(board.debugCardText(gA) == st?.title, "代表卡换成线索的新名字")
                snap(holder, prefix + "-board-select-merged.png")
            } else {
                check(false, "待办列里找得到要框选的卡")
            }
            board.debugToggleMulti(gA)
            check(board.debugMultiKeys() == [gA], "⌘ 点一张：选中")
            board.debugMergeSelected()
            check(th.count() == 1 && board.debugHint().contains("至少选两张"), "只选一张点合并：不动，只提示")
            board.debugToggleMulti(gA)
            check(board.debugMultiKeys().isEmpty, "再点一次：取消选中")
            // 两条线索并成一条：先点选两条没归类的并成一条新线索，再和上面那条并
            board.debugToggleMulti(kW)
            board.debugToggleMulti(kM)
            board.debugMergeSelected()
            let t2 = th.thread(ofKey: kW)
            check(th.count() == 2 && t2?.members.count == 2, "点选两条没归类的：并成一条新线索")
            board.debugToggleMulti(gA)
            board.debugToggleMulti(kW)
            let seq2 = th.thread(ofKey: gA)?.nameSeq ?? 0
            board.debugMergeSelected()
            let big = th.thread(ofKey: gA)
            check(th.count() == 1 && big?.members.count == 6, "点选跨线索的两张：并成一条线索（6 条待办）")
            check((big?.nameSeq ?? 0) == seq2 + 1 && big?.title == FDThreadNaming.local(big?.members ?? []),
                  "合并后按全部内容重新起名：「\(big?.title ?? "")」")
            board.debugToggleCollapse()
            board.debugToggleMulti(gA)
            board.debugToggleMulti(gB)
            board.debugMergeSelected()
            check(th.count() == 1 && board.debugHint().contains("已经在同一条线索里"),
                  "同一条线索里的两张卡再合并：不动")
            board.debugClearMulti()
            board.debugToggleCollapse()
            board.debugToggleMulti(gA)
            board.debugMarquee(from: NSPoint(x: 5, y: 5), to: NSPoint(x: 6, y: 6))
            check(board.debugMultiKeys().isEmpty, "点一下空白：清掉选择")
            th.dissolve(id: big?.id ?? "")
            board.reload(open: open)
            check(board.debugCardText(gB) == open.first { FDDone.key($0) == gB }?.text,
                  "拆散后卡片恢复成待办原文")

            // 已完成的也保持聚合、可以拖回前面（豆包（办公模式）· 2026-12-14）
            let notePath = FDClip.vaultInbox.appendingPathComponent("剪藏待办.md").path
            func noteText() -> String { (try? String(contentsOfFile: notePath, encoding: .utf8)) ?? "" }
            func todoOf(_ k: String) -> FDTodo? { open.first { FDDone.key($0) == k } }
            FDConclusionPanel.askSecondsOverride = 1
            board.reload(open: FDIdle.scanClips())
            if let t = th.create(title: "周报与客户邮件",
                                 members: [kW, kM].compactMap { todoOf($0).map { FDThreadMember(todo: $0) } }) {
                let wHead = "- [ ] " + String((todoOf(kW)?.text ?? "").prefix(8))
                let mHead = "- [ ] " + String((todoOf(kM)?.text ?? "").prefix(8))
                board.reload(open: FDIdle.scanClips())
                // 整条线索做完
                board.drop(key: kW, toColumn: 4)
                FDConclusionPanel.shared.hide()
                check(flow.issue(kW)?.status == .done && flow.issue(kM)?.status == .done,
                      "整条线索拖到已完成：一起完成")
                check(noteText().contains(wHead.replacingOccurrences(of: "- [ ] ", with: "- [x] ")),
                      "源头那一行勾掉了")
                check(board.debugCardKeys(inColumn: 4).contains(kW)
                    && !board.debugCardKeys(inColumn: 4).contains(kM),
                    "已完成列里也按线索合成一张卡")
                check(board.debugBadge(key: kW)?.contains("线索 · 2 条") == true,
                      "已完成列的代表卡挂着线索角标：" + (board.debugBadge(key: kW) ?? "无"))
                check(board.debugCardText(kW) == t.title, "已完成列的代表卡显示线索名字")
                board.debugSelect(kW)
                snap(holder, prefix + "-board-done-thread.png")
                check(FileManager.default.fileExists(atPath: prefix + "-board-done-thread.png"),
                      "已完成列的线索卡能离屏截图")
                // 拖回待办
                board.drop(key: kW, toColumn: 0)
                check(flow.issue(kW)?.status == .todo && flow.issue(kM)?.status == .todo,
                      "已完成的卡拖回待办：整条线索重新打开")
                check(noteText().contains(wHead) && noteText().contains(mHead), "源头笔记里两行都还原成未勾")
                check(board.debugCardKeys(inColumn: 0).contains(kW)
                    && !board.debugCardKeys(inColumn: 0).contains(kM),
                    "回到待办列：还是合成一张卡")
                check(!board.debugCardKeys(inColumn: 4).contains(kW), "已完成列里没有了")
                check(board.debugHint().contains("已重新打开 2 条"),
                      "提示写明重新打开：" + board.debugHint())
                // 拖回阻塞
                board.drop(key: kW, toColumn: 3)
                check(flow.issue(kW)?.status == .blocked && flow.issue(kM)?.status == .blocked,
                      "拖回阻塞：整条线索一起标为阻塞")
                check(board.debugCardKeys(inColumn: 3).contains(kW), "阻塞列里出现这条线索")
                // 混着做完的：做完的留在已完成，没做完的不动
                flow.setStatus(.done, key: kM)
                board.reload(open: FDIdle.scanClips())
                check(flow.issue(kM)?.status == .done && flow.issue(kW)?.status == .blocked,
                      "只做完其中一条：另一条不动")
                check(board.debugCardKeys(inColumn: 4).contains(kM)
                    && board.debugCardKeys(inColumn: 3).contains(kW), "两个列里各有一张卡")
                board.drop(key: kW, toColumn: 0)
                check(flow.issue(kW)?.status == .todo && flow.issue(kM)?.status == .done,
                      "拖没做完的那张：已完成的不会被带回来")
                board.drop(key: kM, toColumn: 0)
                check(flow.issue(kM)?.status == .todo && flow.issue(kW)?.status == .todo,
                      "把已完成的那张拖回待办：只有它重新打开")
                th.dissolve(id: t.id)
            } else {
                check(false, "能建出周报与客户邮件这条线索")
            }
            // 已取消的卡：源头那一行被删掉了，拖回来时重新写一行
            if let gone = flow.allIssues().first(where: { $0.text.hasPrefix("GONE") }) {
                let kGone = gone.key
                board.reload(open: FDIdle.scanClips())
                check(flow.issue(kGone)?.status == .cancelled, "源头删掉的那条在已完成列（已取消）")
                board.drop(key: kGone, toColumn: 0)
                check(flow.issue(kGone)?.status == .todo, "已取消的卡拖回待办：重新打开")
                check(noteText().contains("- [ ] " + gone.todo.text), "源头笔记里重新写回这一行")
                check(board.debugCardKeys(inColumn: 0).contains(kGone), "待办列里出现这张卡")
            } else {
                check(false, "清单里有源头被删掉的那条")
            }
            // 两条都做完的卡，在已完成列里并成线索，再整条拖回阻塞
            board.reload(open: FDIdle.scanClips())
            board.drop(key: gC, toColumn: 4)
            board.drop(key: gD, toColumn: 4)
            FDConclusionPanel.shared.hide()
            board.debugRelease(key: gC, over: gD)
            check(th.thread(ofKey: gC)?.id == th.thread(ofKey: gD)?.id,
                  "已完成列里两张卡松手聚合：并成一条线索")
            check(board.debugCardKeys(inColumn: 4).contains(gC)
                && !board.debugCardKeys(inColumn: 4).contains(gD), "聚合成一张卡")
            board.drop(key: gC, toColumn: 3)
            check(flow.issue(gC)?.status == .blocked && flow.issue(gD)?.status == .blocked,
                  "拖回阻塞：两条一起")
            // 被自动清理的（那一行已经挪进归档笔记）：拖回来时搬回源头
            if let dTodo = todoOf(gD) {
                let arch = FDTodoClean.archiveURL
                let moved = FDTodoClean.move(dTodo, dueAt: Date())
                board.reload(open: FDIdle.scanClips())
                check(moved && flow.issue(gD)?.status == .cancelled,
                      "到点自动清理：那一行挪进归档笔记，卡进已完成列")
                board.drop(key: gD, toColumn: 0)
                let archText = (try? String(contentsOf: arch, encoding: .utf8)) ?? ""
                check(flow.issue(gD)?.status == .todo, "清理掉的卡拖回待办：重新打开")
                check(noteText().contains("- [ ] " + dTodo.text) && !archText.contains(dTodo.text),
                      "那一行从归档笔记搬回源头")
                check(flow.issue(gC)?.status == .blocked, "同一条线索里另一条不动")
            }
            FDConclusionPanel.askSecondsOverride = nil
            board.reload(open: FDIdle.scanClips())
        } else {
            check(false, "清单里有可以聚拢的待办")
        }
        // ===== 五点 + 归档（豆包（办公模式）· 2026-12-14）=====
        board.reload(open: FDIdle.scanClips())

        // ⑤ 已完成的又弹出来：看着板的时候拖动，观察者要拿最新的清单对账；人工排的卡不被自动收回
        let win = NSWindow(contentRect: holder.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        win.contentView = holder
        // 挑一张没跑过智能体的卡（跑过的那张本来就该被收回）
        let manualKey = board.debugCardKeys(inColumn: 0).first { flow.issue($0)?.runs.isEmpty == true }
        if let kA = manualKey {
            board.start()
            board.drop(key: kA, toColumn: 1)
            check(flow.issue(kA)?.status == .inProgress,
                  "⑤ 看着板拖到进行中：留在进行中，不会被「源头已不在清单里」取消")
            check(board.debugCardKeys(inColumn: 1).contains(kA), "⑤ 进行中列里看得到这张卡")
            flow.debugBackdate(key: kA, seconds: 600)
            flow.recoverStale()
            check(flow.issue(kA)?.status == .inProgress, "⑤ 人工排进进行中的卡：不会被自动收回待办")
            board.drop(key: kA, toColumn: 0)
            check(flow.issue(kA)?.status == .todo, "⑤ 拖回待办")
            board.stop()
        } else {
            check(false, "⑤ 待办列里有卡")
        }
        if let withRuns = flow.allIssues().first(where: { !$0.runs.isEmpty && $0.activeRuns.isEmpty }) {
            let kr = withRuns.key
            flow.setStatus(.inProgress, key: kr)
            flow.debugBackdate(key: kr, seconds: 600)
            flow.recoverStale()
            check(flow.issue(kr)?.status == .todo, "⑤ 跑过智能体、卡住没动静的：5 分钟后收回到待办")
        } else {
            check(false, "⑤ 有跑过智能体的卡")
        }
        win.contentView = nil

        // ③ 看板中间的列可以藏（「待办」列藏不了）
        board.reload(open: FDIdle.scanClips())
        board.layoutSubtreeIfNeeded()
        check(board.debugHiddenColumns().isEmpty && board.debugColsButtonTitle() == "列", "③ 默认五列都显示")
        board.debugToggleColumn(0)
        check(board.debugHiddenColumns().isEmpty, "③ 「待办」列藏不了")
        board.debugToggleColumn(1)
        board.layoutSubtreeIfNeeded()
        let fr = board.debugColumnFrames()
        check(board.debugHiddenColumns() == [1] && board.debugColsButtonTitle() == "列 · 藏 1",
              "③ 中间的列藏起来了：「\(board.debugColsButtonTitle())」")
        check(fr.count == 5 && fr[0].width > 0 && fr[2].minX - fr[0].maxX <= 11,
              "③ 藏起来的列不占位置（待办列和待评审列紧挨着）")
        check(MPTodoBoard.loadHiddenColumns() == [1], "③ 藏哪几列记在 board-ui.json 里")
        board.debugToggleColumn(1)
        board.layoutSubtreeIfNeeded()
        check(board.debugHiddenColumns().isEmpty && MPTodoBoard.loadHiddenColumns().isEmpty, "③ 再点一次：恢复显示")

        // ④ 鼠标移到聚合的待办上：弹出这条线索的说明
        let fresh = FDIdle.scanClips()
        let tp1 = fresh.first { $0.text.hasPrefix("写周报") }
        let tp2 = fresh.first { $0.text.hasPrefix("回复客户邮件") }
        if let tp1, let tp2,
           let t = th.create(title: "悬停说明用", members: [tp1, tp2].map { FDThreadMember(todo: $0) }) {
            board.reload(open: FDIdle.scanClips())
            let k1 = FDDone.key(tp1)
            check(board.debugShowTip(key: k1), "④ 鼠标移到聚合的待办上：弹出这条线索的说明")
            check(board.debugTipOpaque(), "④ 线索说明的底色不透明（不透出背后的列）")
            let tip = board.debugTipText()
            check(tip.contains("悬停说明用") && tip.contains("2"), "④ 说明里写着线索名和条数：「\(tip)」")
            snap(holder, prefix + "-board-tip.png")
            check(FileManager.default.fileExists(atPath: prefix + "-board-tip.png"), "④ 线索说明能离屏截图")
            board.debugHideTip()
            check(board.debugTipText().isEmpty, "④ 移开就收起")
            th.dissolve(id: t.id)
            board.reload(open: FDIdle.scanClips())
            check(!board.debugShowTip(key: k1), "④ 没归类的待办不弹说明")
            board.debugHideTip()
        } else {
            check(false, "④ 清单里有两条可以归成线索的待办")
        }

        // ② 关键角色：卡片上挂「👤 名字」
        if let kP = board.debugKey(inColumn: 0),
           let todoP = FDIdle.scanClips().first(where: { FDDone.key($0) == kP }) {
            FDKeyPerson.setManual("李工", for: todoP)
            board.reload(open: FDIdle.scanClips())
            check(board.debugPersonText(kP) == "👤 李工", "② 卡片上挂着关键角色")
            // 豆包（办公模式）· 2026-12-15：关键角色要画在卡片上、排在最前；这一行放不下别的角标时它也留着
            check(board.debugChipTexts(kP).first == "👤 李工", "② 关键角色画在卡片底部这一行、排在最前")
            check(board.debugCardSnapshot(kP, to: prefix + "-card-person.png"), "② 带关键角色的卡片能离屏截图")
            let longName = String(repeating: "欧阳", count: 30)
            FDKeyPerson.setManual(longName, for: todoP)
            board.reload(open: FDIdle.scanClips())
            let tight = board.debugChipTexts(kP)
            check(tight.count == 1 && tight[0].hasPrefix("👤 ") && tight[0].hasSuffix("…"),
                  "② 这一行放不下时：关键角色截短名字也留在卡上（「\(tight.first ?? "")」）")
            FDKeyPerson.setManual("李工", for: todoP)
            board.reload(open: FDIdle.scanClips())
        } else {
            check(false, "② 待办列里有卡")
        }

        // ⑥ 归档：已完成的归档后页面上再也看不到（数据还留在文件里）
        board.reload(open: FDIdle.scanClips())
        FDConclusionPanel.askSecondsOverride = 1
        if let kF = board.debugKey(inColumn: 0) {
            flow.setArchived(true, key: kF)
            check(!flow.isArchived(kF) && board.debugHasCard(kF), "⑥ 还没收尾的不能归档")
            board.drop(key: kF, toColumn: 4)
            FDConclusionPanel.shared.hide()
            check(flow.issue(kF)?.status == .done && board.debugCanArchive(kF), "⑥ 已完成的卡上出现「归档」")
            board.debugArchive(key: kF)
            check(flow.isArchived(kF) && !board.debugHasCard(kF), "⑥ 归档后页面上再也看不到")
            check(flow.allIssues().allSatisfy { $0.key != kF }
                  && flow.allIssues(includeArchived: true).contains { $0.key == kF }, "⑥ 数据还留在文件里")
            flow.setArchived(false, key: kF)
            board.reload(open: FDIdle.scanClips())
            check(board.debugHasCard(kF), "⑥ 取消归档又回来了")
        } else {
            check(false, "⑥ 待办列里有卡")
        }
        let nAll = flow.allIssues(includeArchived: true).filter { $0.status.isTerminal && !$0.archived }.count
        board.debugArchiveAll()
        FDConclusionPanel.shared.hide()
        check(nAll > 0 && board.debugCardKeys(inColumn: 4).isEmpty,
              "⑥ 「全部归档」：已收尾的 \(nAll) 条都收起来了")
        check(board.debugHint().contains("已归档"), "⑥ 提示写明已归档：" + board.debugHint())
        FDConclusionPanel.askSecondsOverride = nil

        // ===== 改标题 + 执行设置（豆包（办公模式）· 2026-12-15）=====
        board.reload(open: FDIdle.scanClips())
        if let kR = board.debugCardKeys(inColumn: 0).first(where: {
            (FDTodoThreads.shared.thread(ofKey: $0)?.members.count ?? 0) < 2
                && flow.issue($0)?.activeRuns.isEmpty == true
        }), let oldTodo = FDIdle.scanClips().first(where: { FDDone.key($0) == kR }) {
            board.debugSelect(kR)
            check(board.debugDrawerHasTitleEdit() && !board.debugDrawerTitleEditing(),
                  "抽屉右上角有「改标题」入口，平时不显示输入框")
            board.debugBeginTitleEdit()
            check(board.debugDrawerTitleEditing(), "点「改标题」：出现输入框")
            snap(holder, prefix + "-board-rename.png")
            board.debugCommitTitle("   ")
            check(board.debugDrawerRenameError()?.contains("不能为空") == true && board.debugDrawerTitleEditing(),
                  "空标题：拦下并写明原因，输入框留着")
            let newText = "改名自检：" + String(oldTodo.text.prefix(6))
            board.debugCommitTitle(newText)
            let moved = FDIdle.scanClips().first { $0.text == newText }
            check(flow.issue(kR) == nil && moved != nil, "源头那一行换成了新标题，旧主键的卡没了")
            check(board.debugSelectedKey() == moved.map { FDDone.key($0) }, "选中的卡跟着切到新主键")
            check(!board.debugDrawerTitleEditing(), "改完后收起输入框")
            if let nk = moved.map({ FDDone.key($0) }) {
                check(board.debugCardText(nk) == newText, "卡片上显示新标题")
            }
        } else {
            check(false, "待办列里有卡可以改名")
        }
        board.debugToggleSettings()
        board.layoutSubtreeIfNeeded()
        check(board.debugSettingsOpaque(), "执行设置浮层的底色不透明")
        let order = board.debugSettingsOrder()
        let online = order.filter { $0.online }.map { $0.id }
        check(order.count > 1 && Array(order.prefix(online.count)).map { $0.id } == online,
              "已部署的智能体排在前面（\(online.count)/\(order.count) 个在线）")
        snap(holder, prefix + "-board-settings.png")
        board.debugToggleSettings()

        FDThreadNaming.useModel = modelWas
        FDTodoThreads.collapsed = wasCollapsed

        return ok
    }
}
