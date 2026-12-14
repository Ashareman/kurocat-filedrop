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
        layer?.backgroundColor = MPG.accent.cgColor
        layer?.shadowColor = MPG.accent.cgColor
        layer?.shadowOpacity = 0.28
        layer?.shadowOffset = NSSize(width: 0, height: -3)
        layer?.shadowRadius = 8
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: MPG.font(12.5, .semibold), .foregroundColor: MPG.onAccent
        ])
        target = self
        action = #selector(fire)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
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
        layer?.cornerRadius = 14
        target = self
        action = #selector(fire)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    @objc private func fire() { onPick?(indexOfSelectedItem) }
}

extension FDFlowStatus {
    var color: NSColor {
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

final class MPBoardCard: NSView {
    let issue: FDFlowIssue
    var onPress: ((MPBoardCard, NSEvent) -> Void)?
    /// 豆包（办公模式）· 2026-12-14：这条待办归在一条线索里时，卡片上挂个角标
    var threadBadge: String?
    /// 豆包（办公模式）· 2026-12-14：合并显示时，代表卡上显示的是线索的名字（按内容重新起的），
    /// 不是某一条消息的原文
    var displayText: String
    /// 豆包（办公模式）· 2026-12-14：拖着另一张卡停在这张卡上时，0…1 的聚拢进度
    var mergeHot: CGFloat = 0 { didSet { if mergeHot != oldValue { needsDisplay = true } } }
    private(set) var selected = false
    private var hover = false

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    static func height(for it: FDFlowIssue, width: CGFloat, text: String? = nil) -> CGFloat {
        let th = mpTextHeight(text ?? it.text, MPG.font(12.5, .medium), width - 26, maxLines: 4)
        return 10 + th + 6 + 20 + 9
    }

    init(issue: FDFlowIssue) {
        self.issue = issue
        displayText = issue.text
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func setSelected(_ on: Bool) {
        guard selected != on else { return }
        selected = on
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) { onPress?(self, event) }

    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    private func chips() -> [(String, NSColor)] {
        var out: [(String, NSColor)] = []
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

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
        (selected ? MPG.pill : (hover ? MPG.cardHi : MPG.card)).setFill()
        path.fill()
        (selected ? MPG.accent.withAlphaComponent(0.55) : MPG.hair).setStroke()
        path.lineWidth = 1
        path.stroke()

        let bar = NSBezierPath(roundedRect: NSRect(x: 6, y: 8, width: 3, height: max(8, bounds.height - 16)),
                               xRadius: 1.5, yRadius: 1.5)
        issue.status.color.setFill()
        bar.fill()

        let th = mpTextHeight(displayText, MPG.font(12.5, .medium), bounds.width - 26, maxLines: 4)
        let textRect = NSRect(x: 14, y: 9, width: bounds.width - 26, height: th + 1)
        NSAttributedString(string: displayText, attributes: [
            .font: MPG.font(12.5, .medium), .foregroundColor: MPG.text
        ]).draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])

        // 聚拢进度（豆包（办公模式）· 2026-12-14）：边框一圈亮起来 + 右上角一个进度环，满了就并成一条线索
        if mergeHot > 0 {
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12)
            MPG.accent.withAlphaComponent(0.25 + 0.75 * mergeHot).setStroke()
            ring.lineWidth = 1.5 + 2 * mergeHot
            ring.stroke()
            // 放在右下角，别压住卡片的文字
            let c = NSPoint(x: bounds.width - 22, y: bounds.height - 20)
            let dot = NSBezierPath(ovalIn: NSRect(x: c.x - 12, y: c.y - 12, width: 24, height: 24))
            MPG.pill.setFill()
            dot.fill()
            MPG.hair.setStroke()
            dot.lineWidth = 1
            dot.stroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: c, radius: 7, startAngle: 90,
                          endAngle: 90 - 360 * mergeHot, clockwise: true)
            MPG.accent.setStroke()
            arc.lineWidth = 2.5
            arc.lineCapStyle = .round
            arc.stroke()
        }

        // 底部徽标：从左往右排，排不下就不画
        var x: CGFloat = 14
        let f = MPG.font(10.5, .medium)
        let rightLimit = bounds.width - 8 - (mergeHot > 0 ? 30 : 0)   // 聚拢进度环占着右下角
        for (s, c) in chips() {
            let w = EHDraw.size(s, f).width + 14
            if x + w > rightLimit { break }
            let pill = NSBezierPath(roundedRect: NSRect(x: x, y: bounds.height - 9 - 18, width: w, height: 18),
                                    xRadius: 9, yRadius: 9)
            c.withAlphaComponent(0.13).setFill()
            pill.fill()
            let sz = EHDraw.size(s, f)
            EHDraw.line(s, f, c, x: x + 7, y: bounds.height - 9 - 18 + (18 - sz.height) / 2 + 0.5)
            x += w + 5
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
    private let scroll = NSScrollView()
    private let doc = MPFlipped()
    private var cards: [MPBoardCard] = []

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
        addSubview(head)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setCards(_ items: [FDFlowIssue], selected: String?, badges: [String: String] = [:],
                  titles: [String: String] = [:]) {
        cards.forEach { $0.removeFromSuperview() }
        cards = items.map { MPBoardCard(issue: $0) }
        for c in cards {
            c.threadBadge = badges[c.issue.key]
            if let t = titles[c.issue.key], !t.isEmpty { c.displayText = t }
            doc.addSubview(c)
        }
        head.stringValue = "\(title) · \(items.count)"
        layoutCards()
        applySelection(selected)
    }

    /// 豆包（办公模式）· 2026-12-14：这个点（列坐标）下面压着哪张卡（拖动聚拢时找目标用）
    func card(at p: NSPoint) -> MPBoardCard? {
        guard scroll.frame.contains(p) else { return nil }
        let q = doc.convert(p, from: self)
        return cards.first { $0.frame.contains(q) }
    }

    func applySelection(_ key: String?) {
        for c in cards { c.setSelected(c.issue.key == key) }
    }

    private func layoutCards() {
        let w = max(120, bounds.width - 16)
        var y: CGFloat = 8
        for c in cards {
            let h = MPBoardCard.height(for: c.issue, width: w, text: c.displayText)
            c.frame = NSRect(x: 8, y: y, width: w, height: h)
            y += h + 8
        }
        doc.frame = NSRect(x: 0, y: 0, width: max(120, bounds.width), height: max(y, bounds.height - 38))
    }

    override func layout() {
        super.layout()
        head.frame = NSRect(x: 14, y: 10, width: max(60, bounds.width - 28), height: 20)
        scroll.frame = NSRect(x: 0, y: 38, width: max(120, bounds.width), height: max(60, bounds.height - 38))
        layoutCards()
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 18, yRadius: 18)
        (isDropTarget ? MPG.accentSoft : MPG.well).setFill()
        r.fill()
        (isDropTarget ? MPG.accent.withAlphaComponent(0.65) : MPG.hair).setStroke()
        r.lineWidth = isDropTarget ? 1.5 : 1
        r.stroke()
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
    /// 能并进来的待办（看板给：清单里的全部）
    var candidates: (() -> [FDTodo])?

    private let scroll = NSScrollView()
    private let doc = MPFlipped()
    private var key: String?
    private var expanded: Set<String> = []
    private var editingThread = false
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
        doc.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(doc.frame.height, bounds.height))
        // 宽度变了（比如刚进页、窗口拉大）就按新宽度重排一遍
        if abs(builtWidth - bounds.width) > 0.5, bounds.width > 60 {
            rebuild(FDTodoFlow.shared.issue(key ?? ""))
        }
    }

    func show(_ it: FDFlowIssue?) {
        if it?.key != key { expanded.removeAll(); editingThread = false }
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

        let title = mpWrapLabel(it.text, MPG.font(14, .semibold), MPG.text, cw)
        put(title, title.frame.height, gap: 4)
        var metaText = it.noteTitle.isEmpty ? it.source : "\(it.source) · \(it.noteTitle)"
        metaText += " · 更新于 " + FDTodoFlow.stamp(it.updatedAt)
        let meta = mpWrapLabel(metaText, MPG.font(11), MPG.text3, cw, maxLines: 2)
        put(meta, meta.frame.height, gap: 12)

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
            let editBtn = MPTapButton(title: "改标题 / 说明")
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
        let r = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 18, yRadius: 18)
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
        MPGlass.card(self, radius: 18, clip: true)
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

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        MPGlass.card(self, radius: 20, clip: true)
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
        put(l, 16, gap: 6)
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
        let a = NSButton(checkboxWithTitle: "排队中的运行自动开工（Autopilot）", target: nil, action: nil)
        a.state = s.autoStart ? .on : .off
        a.font = MPG.font(12.5)
        autoStartBox = a
        put(a, 22, gap: 4)
        let b = NSButton(checkboxWithTitle: "失败后自动重试", target: nil, action: nil)
        b.state = s.autoRetry ? .on : .off
        b.font = MPG.font(12.5)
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

        section("智能体（本机装了才跑得起来；没装的会标「未安装」，派给它的待办会一直排队）")
        let rts = flow.runtimes()
        for sp in flow.specs() {
            let rt = rts.first { $0.id == sp.id }
            let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
            box.state = s.agentOff.contains(sp.id) ? .off : .on
            box.frame = NSRect(x: pad, y: y, width: 20, height: 24)
            doc.addSubview(box)
            enableBoxes[sp.id] = box
            let name = NSTextField(labelWithString: sp.name)
            name.font = MPG.font(12.5, .medium)
            name.textColor = MPG.text
            name.frame = NSRect(x: pad + 24, y: y, width: 150, height: 24)
            doc.addSubview(name)
            let st = NSTextField(labelWithString: rt?.online == true
                                 ? "在线" + (rt?.version.map { " · " + $0 } ?? "")
                                 : "未安装")
            st.font = MPG.font(11)
            st.textColor = rt?.online == true ? MPG.green : MPG.text3
            st.lineBreakMode = .byTruncatingTail
            st.frame = NSRect(x: pad + 178, y: y + 2, width: cw - 178, height: 20)
            doc.addSubview(st)
            y += 26
            let aw = MPGlassWell(frame: NSRect(x: 0, y: 0, width: cw - 24, height: 26), radius: 8)
            let af = NSTextField(string: sp.args.joined(separator: " "))
            af.font = MPG.mono(11)
            af.placeholderString = sp.args.joined(separator: " ")
            aw.embed(af, inset: NSSize(width: 8, height: 2))
            aw.frame = NSRect(x: pad + 24, y: y, width: cw - 24, height: 26)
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
    private let collapseBtn = MPTapButton(title: "🧵 合并：开")
    /// 豆包（办公模式）· 2026-12-14：看板上也能起 25 分钟倒计时（时钟跟着进看板）
    private let clockBtn = MPTapButton(title: "⏱ 25′")
    private let clockLabel = NSTextField(labelWithString: "")
    private var clockTimer: Timer?
    private let runtimeLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "拖卡换列 · 停在另一张卡上 = 并成线索")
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

    /// 豆包（办公模式）· 2026-12-14：拖动聚拢 —— 拖着的卡压在另一张卡上，停住别松手就并成一条线索
    private let gatherDwell: TimeInterval = 0.5
    private var hoverCard: MPBoardCard?
    private var hoverSince: Date?
    private var dwellTimer: Timer?
    private var dragTitle = ""

    private let drawerW: CGFloat = 372

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        inboxBtn.onTap = { [weak self] in self?.toggleInbox() }
        settingsBtn.onTap = { [weak self] in self?.toggleSettings() }
        clockBtn.onTap = { [weak self] in self?.toggleClock() }
        collapseBtn.onTap = { [weak self] in self?.toggleCollapse() }
        addSubview(inboxBtn)
        addSubview(settingsBtn)
        addSubview(clockBtn)
        addSubview(collapseBtn)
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
            columns.append(c)
            columnsBox.addSubview(c)
        }
        addSubview(columnsBox)

        drawer.onChanged = { [weak self] in
            self?.reload(open: self?.open ?? [])
            self?.onChanged?()
        }
        drawer.onOpenSource = { [weak self] it in self?.onOpenSource?(it) }
        drawer.candidates = { [weak self] in self?.open ?? [] }
        drawer.onSelectKey = { [weak self] k in self?.debugSelect(k) }
        drawer.onStatus = { [weak self] s, it in self?.applyStatus(s, key: it.key) }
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
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let threadObserver { NotificationCenter.default.removeObserver(threadObserver) }
        if let monitor { NSEvent.removeMonitor(monitor) }
        clockTimer?.invalidate()
        dwellTimer?.invalidate()
    }

    /// 进页时调用：跟着流程的变化刷新
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: FDTodoFlow.changed, object: nil, queue: .main) {
            [weak self] _ in
            guard let self, self.window != nil, !self.isHidden else { return }
            self.reload(open: self.open)
        }
        threadObserver = NotificationCenter.default.addObserver(forName: FDTodoThreads.changed, object: nil, queue: .main) {
            [weak self] _ in
            guard let self, self.window != nil, !self.isHidden else { return }
            self.reload(open: self.open)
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
        clockTimer?.invalidate()
        clockTimer = nil
        endDrag()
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

    /// 改一张卡的状态；合并显示时整条线索里还看得见的成员一起改
    func applyStatus(_ s: FDFlowStatus, key: String) {
        let flow = FDTodoFlow.shared
        let keys = affectedKeys(key)
        for (i, k) in keys.enumerated() {
            guard let iss = flow.issue(k), iss.status != s else { continue }
            if s == .done {
                flow.setStatus(.done, key: k)
                if i == 0 { FDConclusionPanel.shared.ask(iss.todo) }
            } else {
                flow.setStatus(s, key: k)
            }
        }
        reload(open: open)
        onChanged?()
    }

    private func affectedKeys(_ key: String) -> [String] {
        let th = FDTodoThreads.shared
        guard FDTodoThreads.collapsed, let t = th.thread(ofKey: key) else { return [key] }
        let visible = Set(open.map { FDDone.key($0) })
        let ks = th.memberKeys(of: t.id, visible: visible)
        return ks.isEmpty ? [key] : ks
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
            self.hintLabel.stringValue = "拖卡换列 · 停在另一张卡上 = 并成线索"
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
        collapseBtn.frame = NSRect(x: w - 96 - 12 - hintW - 8 - 104, y: 0, width: 104, height: 30)
        runtimeLabel.frame = NSRect(x: 364, y: 6, width: max(60, w - 364 - 96 - 12 - hintW - 8 - 104 - 12), height: 18)

        let top: CGFloat = 42
        drawer.frame = NSRect(x: w - drawerW, y: top, width: drawerW, height: max(120, h - top))
        columnsBox.frame = NSRect(x: 0, y: top, width: max(300, w - drawerW - 12), height: max(120, h - top))
        let gap: CGFloat = 10
        let cw = max(120, (columnsBox.bounds.width - gap * CGFloat(columns.count - 1)) / CGFloat(columns.count))
        for (i, c) in columns.enumerated() {
            c.frame = NSRect(x: CGFloat(i) * (cw + gap), y: 0, width: cw, height: columnsBox.bounds.height)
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
    }

    // MARK: 数据

    func reload(open todos: [FDTodo]) {
        open = todos
        // 拖着的时候卡片会重建：聚拢目标作废，下一次移动事件重新认
        if drag != nil { hoverCard = nil; hoverSince = nil }
        let flow = FDTodoFlow.shared
        let th = FDTodoThreads.shared
        flow.reconcile(open: todos)
        for t in todos { flow.touch(t) }
        let all = flow.allIssues()
        let byKey = Dictionary(all.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let openKeys = Set(todos.map { FDDone.key($0) })
        // 豆包（办公模式）· 2026-12-14：合并显示时，线索里非代表的成员先不画
        let hidden = FDTodoThreads.collapsed ? th.hiddenKeys(visible: openKeys) : []
        var badges: [String: String] = [:]
        for k in openKeys { if let b = th.badge(forKey: k) { badges[k] = b } }
        // 豆包（办公模式）· 2026-12-14：合并显示时，代表卡上显示线索的名字（每次聚合都按内容重新起的）
        var titles: [String: String] = [:]
        if FDTodoThreads.collapsed {
            for k in openKeys {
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
                items = Array(items.sorted { $0.updatedAt > $1.updatedAt }.prefix(40))
            }
            col.setCards(items, selected: selectedKey, badges: badges, titles: titles)
            for c in col.cardViews {
                c.onPress = { [weak self] card, ev in self?.beginPress(card, ev) }
            }
        }
        refreshToolbar()
        refreshClock()
        drawer.show(selectedKey.flatMap { byKey[$0] })
        if let p = inboxPanel { p.reload() }
    }

    private func refreshToolbar() {
        let flow = FDTodoFlow.shared
        let unread = flow.unreadNotices().count
        inboxBtn.setTitle(unread > 0 ? "📥 收件箱 · \(unread)" : "📥 收件箱")
        collapseBtn.setTitle(FDTodoThreads.collapsed ? "🧵 合并：开" : "🧵 合并：关")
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
        for c in columns { c.applySelection(selectedKey) }
        refreshClock()
    }

    // MARK: 拖拽

    private func beginPress(_ card: MPBoardCard, _ event: NSEvent) {
        endDrag()
        selectedKey = card.issue.key
        applySelection()
        drawer.show(FDTodoFlow.shared.issue(card.issue.key))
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
            let hit = self.columns.first { $0.frame.contains(self.columnsBox.convert(p, from: self)) }
            for c in self.columns { c.isDropTarget = (c === hit) }
            self.updateHover(p, dragging: d.key)
            return ev
        }
    }

    private func moveGhost(to p: NSPoint) {
        let w: CGFloat = 200
        ghost.frame = NSRect(x: p.x - w / 2, y: p.y - 16, width: w, height: 32)
        ghost.layer?.cornerRadius = 16
    }

    // MARK: 拖动聚拢（豆包（办公模式）· 2026-12-14）

    /// 拖着的卡现在压在谁身上：压着自己、或压着同一条线索里的卡，都不算
    private func hoverTarget(at p: NSPoint, dragging key: String) -> MPBoardCard? {
        var hit: MPBoardCard?
        for col in columns {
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
            hoverSince = card == nil ? nil : Date()
            if card != nil { startDwellTimer() }
        }
        ghost.stringValue = card == nil ? dragTitle : "停住别松手 · 并成一条线索"
    }

    private func startDwellTimer() {
        guard dwellTimer == nil else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tickDwell() }
        RunLoop.main.add(t, forMode: .common)
        dwellTimer = t
    }

    /// 手停着不动时事件不会再进来，靠这个定时器把聚拢进度走完
    private func tickDwell() {
        guard let d = drag, d.moved, let card = hoverCard, let since = hoverSince else { return }
        let k = min(1, max(0, Date().timeIntervalSince(since) / gatherDwell))
        card.mergeHot = CGFloat(k)
        if k >= 1 {
            let from = d.key, to = card.issue.key
            endDrag()
            gather(key: from, into: to)
        }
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
        let visible = Set(open.map { FDDone.key($0) })
        if let tid, let rep = th.memberKeys(of: tid, visible: visible).first { selectedKey = rep }
        reload(open: open)
        let t = tid.flatMap { th.thread(id: $0) }
        flashHint("已并成一条线索：\(t?.title ?? "") · \(t?.members.count ?? 0) 条待办（抽屉里可拆散）")
        onChanged?()
    }

    private func finishDrag(at p: NSPoint) {
        let d = drag
        endDrag()
        guard let d, d.moved else { return }
        let local = columnsBox.convert(p, from: self)
        guard let col = columns.first(where: { $0.frame.contains(local) }) else { return }
        drop(key: d.key, toColumn: col.index)
    }

    private func endDrag() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        drag = nil
        dwellTimer?.invalidate()
        dwellTimer = nil
        hoverCard?.mergeHot = 0
        hoverCard = nil
        hoverSince = nil
        ghost.isHidden = true
        for c in columns { c.isDropTarget = false }
    }

    /// 把一张卡放到某一列 = 改状态（合并显示时整条线索一起改）
    func drop(key: String, toColumn index: Int) {
        let flow = FDTodoFlow.shared
        guard index >= 0, index < FDFlowStatus.boardColumns.count,
              flow.issue(key) != nil else { return }
        let keys = affectedKeys(key)
        for (i, k) in keys.enumerated() {
            guard let cur = flow.issue(k) else { continue }
            let target: FDFlowStatus
            if index == 0 { target = cur.status == .backlog ? .backlog : .todo }
            else if index == 4 { target = cur.status == .cancelled ? .cancelled : .done }
            else { target = FDFlowStatus.boardColumns[index].statuses[0] }
            guard target != cur.status else { continue }
            if target == .done {
                flow.setStatus(.done, key: k)
                if i == 0 { FDConclusionPanel.shared.ask(cur.todo) }
            } else {
                flow.setStatus(target, key: k)
            }
        }
        reload(open: open)
        onChanged?()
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

    func debugSelect(_ key: String?) {
        selectedKey = key
        reload(open: open)
    }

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

    func debugCollapseTitle() -> String { collapseBtn.title }

    func debugToggleCollapse() { toggleCollapse() }

    /// 豆包（办公模式）· 2026-12-14：自检拖动聚拢用
    func debugCardKeys(inColumn index: Int) -> [String] {
        guard index >= 0, index < columns.count else { return [] }
        return columns[index].cardViews.map { $0.issue.key }
    }

    func debugGather(key a: String, into b: String) { gather(key: a, into: b) }

    func debugHint() -> String { hintLabel.stringValue }

    func debugCardText(_ key: String) -> String? {
        for c in columns {
            if let v = c.cardViews.first(where: { $0.issue.key == key }) { return v.displayText }
        }
        return nil
    }

    /// 自检截图用：把某张卡的聚拢进度环点亮到 value
    func debugHoverRing(column: Int, card: Int, value: CGFloat) {
        guard column >= 0, column < columns.count,
              card >= 0, card < columns[column].cardViews.count else { return }
        columns[column].cardViews[card].mergeHot = value
    }

    /// 拖着 key 这张卡压到某列第 card 张卡上时，认出来的聚拢目标是谁
    func debugHoverTarget(column: Int, card: Int, dragging key: String) -> String? {
        guard column >= 0, column < columns.count else { return nil }
        let col = columns[column]
        guard card >= 0, card < col.cardViews.count else { return nil }
        let c = col.cardViews[card]
        let inColumn = c.convert(NSPoint(x: c.bounds.midX, y: c.bounds.midY), to: col)
        return hoverTarget(at: convert(inColumn, from: col), dragging: key)?.issue.key
    }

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
        // 拖动聚拢（豆包（办公模式）· 2026-12-14）：拖着的卡停在另一张卡上，就并成一条线索
        let gA = open.first { $0.text.hasPrefix("FAIL") }.map { FDDone.key($0) }
        let gB = open.first { $0.text.hasPrefix("HANG") }.map { FDDone.key($0) }
        let gC = open.first { $0.text.hasPrefix("NOISY") }.map { FDDone.key($0) }
        if let gA, let gB, let gC {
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
            board.debugGather(key: gA, into: gB)
            let gt = th.thread(ofKey: gA)
            check(gt != nil && gt?.id == th.thread(ofKey: gB)?.id, "拖到一起：两张卡并成一条线索")
            check(board.debugHint().contains("已并成一条线索"), "提示写明已并成一条线索：" + board.debugHint())
            check(board.debugHasCard(gA) && !board.debugHasCard(gB), "合并显示：另一张收进代表卡里")
            check(board.debugCardText(gA) == gt?.title,
                  "卡片换成线索的新名字：「\(gt?.title ?? "")」")
            board.debugSelect(gA)
            snap(holder, prefix + "-board-gather.png")
            check(FileManager.default.fileExists(atPath: prefix + "-board-gather.png"), "聚拢后的看板能离屏截图")
            board.debugHoverRing(column: 0, card: 0, value: 0.6)
            snap(holder, prefix + "-board-gather-ring.png")
            board.debugHoverRing(column: 0, card: 0, value: 0)
            let seq1 = gt?.nameSeq ?? 0
            board.debugGather(key: gC, into: gA)
            let gt2 = th.thread(ofKey: gC)
            check(gt2?.id == gt?.id && gt2?.members.count == 3, "再拖一张进来：并进同一条线索")
            check((gt2?.nameSeq ?? 0) == seq1 + 1, "每次聚合都重新起一次名")
            check(gt2?.title == FDThreadNaming.local(gt2?.members ?? []),
                  "新名字按三条的内容重新生成：「\(gt2?.title ?? "")」")
            board.debugGather(key: gC, into: gA)
            check(th.count() == 1 && board.debugHint().contains("已经在同一条线索里"),
                  "同一条线索里的两张卡再聚拢：不动")
            th.dissolve(id: gt?.id ?? "")
            board.reload(open: open)
            check(board.debugCardText(gB) == open.first { FDDone.key($0) == gB }?.text,
                  "拆散后卡片恢复成待办原文")
        } else {
            check(false, "清单里有可以聚拢的待办")
        }
        FDThreadNaming.useModel = modelWas
        FDTodoThreads.collapsed = wasCollapsed

        return ok
    }
}
