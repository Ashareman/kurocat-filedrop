//
//  MindPalaceThreads.swift
//  KuroCat
//
//  思维宫殿「待办」页的线索子页 + 挑一条待办并进线索的菜单。
//
//  · 线索 = 同一件事的几条待办归到一起，带一句补充说明
//  · 飞书收进来的消息会自动归类；这里看总览，点一条跳回看板
//
//  皮肤沿用思维宫殿的模板（MPG token + MPGlass 卡片），后台换肤时一起变。
//
//  豆包（办公模式）· 2026-12-14 新增
//

import AppKit

// MARK: - 挑一条待办

private final class MPMenuAction: NSObject {
    let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func fire() { body() }
}

enum MPThreadPick {
    /// 弹一个菜单，从待办里挑一条（排除已经在目标线索里的）
    static func pop(_ todos: [FDTodo], excluding: Set<String>, in view: NSView,
                    onPick: @escaping (FDTodo) -> Void) {
        let menu = NSMenu()
        var keep: [MPMenuAction] = []
        for t in todos where !excluding.contains(FDDone.key(t)) {
            let head = t.text.count > 46 ? String(t.text.prefix(46)) + "…" : t.text
            let title = t.noteTitle.isEmpty ? head : "\(head)  —  \(t.noteTitle)"
            let it = NSMenuItem(title: title, action: #selector(MPMenuAction.fire), keyEquivalent: "")
            let a = MPMenuAction { onPick(t) }
            it.target = a
            it.toolTip = t.text
            keep.append(a)
            menu.addItem(it)
        }
        if menu.items.isEmpty {
            menu.addItem(NSMenuItem(title: "没有别的待办可以并", action: nil, keyEquivalent: ""))
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 8, y: 8), in: view)
        _ = keep
    }
}

// MARK: - 线索列表

/// 一条线索的卡片：标题 + 补充说明 + 归进来的待办
final class MPThreadRow: NSView {
    let thread: FDThread
    var onTap: (() -> Void)?
    private let openKeys: Set<String>
    private var hover = false

    override var isFlipped: Bool { true }

    private static let memberLines = 3

    static func height(for t: FDThread, width: CGFloat) -> CGFloat {
        let w = max(120, width - 28)
        var h: CGFloat = 12
        h += mpTextHeight(t.title, MPG.font(13.5, .semibold), w, maxLines: 2) + 4
        if !t.summary.isEmpty { h += mpTextHeight(t.summary, MPG.font(11.5), w, maxLines: 3) + 4 }
        h += 16 + 6
        h += CGFloat(min(memberLines, t.members.count)) * 17
        if t.members.count > memberLines { h += 17 }
        return h + 10
    }

    init(thread: FDThread, openKeys: Set<String>) {
        self.thread = thread
        self.openKeys = openKeys
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { onTap?() }

    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：DawnUI 的线索卡 = 近黑渐变 + 内描边
            MPDawn.tile(r, radius: 12,
                        top: hover ? MPDawn.s2 : MPDawn.hex(0x18, 0x18, 0x1b),
                        bottom: hover ? MPDawn.s1 : MPDawn.hex(0x11, 0x11, 0x13),
                        stroke: hover ? MPDawn.ln3 : MPDawn.hex(0x2a, 0x2a, 0x2e))
        } else {
            let path = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
            (hover ? MPG.cardHi : MPG.card).setFill()
            path.fill()
            MPG.hair.setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        // 左边一条竖线：还有没做完的就亮，已全部做完就淡
        let live = thread.members.filter { openKeys.contains($0.key) }.count
        let bar = NSBezierPath(roundedRect: NSRect(x: 6, y: 8, width: 3, height: max(8, bounds.height - 16)),
                               xRadius: 1.5, yRadius: 1.5)
        (live > 0 ? MPG.accent : MPG.text3).setFill()
        bar.fill()

        let w = max(120, bounds.width - 28)
        var y: CGFloat = 12
        let th = mpTextHeight(thread.title, MPG.font(13.5, .semibold), w, maxLines: 2)
        NSAttributedString(string: thread.title, attributes: [
            .font: MPG.font(13.5, .semibold), .foregroundColor: MPG.text
        ]).draw(with: NSRect(x: 16, y: y, width: w, height: th + 1),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
        y += th + 4

        if !thread.summary.isEmpty {
            let sh = mpTextHeight(thread.summary, MPG.font(11.5), w, maxLines: 3)
            NSAttributedString(string: thread.summary, attributes: [
                .font: MPG.font(11.5), .foregroundColor: MPG.text2
            ]).draw(with: NSRect(x: 16, y: y, width: w, height: sh + 1),
                    options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
            y += sh + 4
        }

        let tag = thread.isAuto ? "自动归类" : "手动聚合"
        // 豆包（办公模式）· 2026-12-14：名字是谁起的
        let nameTag = thread.titleBy == "ai" ? " · AI 起名"
            : (thread.titleBy == "local" ? " · 本地起名" : (thread.titleBy == "manual" ? " · 手动起名" : ""))
        let meta = "\(tag) · \(thread.members.count) 条待办 · 未完成 \(live)\(nameTag) · 更新于 "
            + FDTodoFlow.stamp(thread.updatedAt)
        NSAttributedString(string: meta, attributes: [
            .font: MPG.font(10.5, .medium), .foregroundColor: MPG.accent
        ]).draw(with: NSRect(x: 16, y: y, width: w, height: 16),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        y += 16 + 6

        for (i, m) in thread.members.enumerated() {
            if i >= MPThreadRow.memberLines {
                let more = "… 另有 \(thread.members.count - MPThreadRow.memberLines) 条"
                NSAttributedString(string: more, attributes: [
                    .font: MPG.font(11), .foregroundColor: MPG.text3
                ]).draw(with: NSRect(x: 16, y: y, width: w, height: 16),
                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                break
            }
            let done = !openKeys.contains(m.key)
            let line = (done ? "✓ " : "· ") + m.text + "  —  " + m.who
            NSAttributedString(string: line, attributes: [
                .font: MPG.font(11.5), .foregroundColor: done ? MPG.text3 : MPG.text2
            ]).draw(with: NSRect(x: 16, y: y, width: w, height: 17),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            y += 17
        }
    }
}

// MARK: - 悬停说明（豆包（办公模式）· 2026-12-14）

/// 鼠标移到聚合的待办上时弹出来的线索说明：这条线索叫什么、补充说明、归了几条。
/// 不拦截鼠标事件（hitTest 返回 nil），移开就收。
final class MPThreadTip: NSView {
    static let width: CGFloat = 300
    private static let memberLines = 6

    private let thread: FDThread
    private let done: Int

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func height(for t: FDThread, width: CGFloat = MPThreadTip.width) -> CGFloat {
        let w = max(120, width - 28)
        var h: CGFloat = 12
        h += mpTextHeight(t.title, MPG.font(13, .semibold), w, maxLines: 2) + 4
        if !t.summary.isEmpty { h += mpTextHeight(t.summary, MPG.font(11.5), w, maxLines: 4) + 5 }
        h += 16 + 6
        h += CGFloat(min(memberLines, t.members.count)) * 17
        if t.members.count > memberLines { h += 17 }
        return h + 10
    }

    init(thread: FDThread, done: Int) {
        self.thread = thread
        self.done = done
        super.init(frame: .zero)
        wantsLayer = true
        // 豆包（办公模式）· 2026-12-14：待办预览改成不透明 —— 半透明时和背后的列叠在一起看不清
        // 豆包（办公模式）· 2026-12-15：DawnUI 的弹出层：s2 的面、ln3 的边、没有投影
        layer?.backgroundColor = (MPDawn.on ? MPDawn.s2 : MPSkin.active.panelSolid).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = (MPDawn.on ? MPDawn.ln3 : MPG.hair).cgColor
        layer?.cornerRadius = MPDawn.on ? 10 : 12
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = MPDawn.on ? 0 : 0.2
        layer?.shadowOffset = NSSize(width: 0, height: -4)
        layer?.shadowRadius = 12
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 自检用：标题 · 说明 · 归了几条
    var debugText: String { thread.title + " · " + thread.summary + " · " + String(thread.members.count) }
    /// 自检用：底色是不是完全不透明
    var debugOpaque: Bool {
        guard let c = layer?.backgroundColor, let n = NSColor(cgColor: c) else { return false }
        return n.alphaComponent >= 0.999
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = max(120, bounds.width - 28)
        var y: CGFloat = 12
        let th = mpTextHeight(thread.title, MPG.font(13, .semibold), w, maxLines: 2)
        NSAttributedString(string: thread.title, attributes: [
            .font: MPG.font(13, .semibold), .foregroundColor: MPG.text
        ]).draw(with: NSRect(x: 14, y: y, width: w, height: th + 1),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
        y += th + 4

        if !thread.summary.isEmpty {
            let sh = mpTextHeight(thread.summary, MPG.font(11.5), w, maxLines: 4)
            NSAttributedString(string: thread.summary, attributes: [
                .font: MPG.font(11.5), .foregroundColor: MPG.text2
            ]).draw(with: NSRect(x: 14, y: y, width: w, height: sh + 1),
                    options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
            y += sh + 5
        }

        let meta = "\(thread.isAuto ? "自动归类" : "手动聚合") · \(thread.members.count) 条待办"
            + (done > 0 ? "（已结 \(done)）" : "")
        NSAttributedString(string: meta, attributes: [
            .font: MPG.font(10.5, .semibold), .foregroundColor: MPG.accent
        ]).draw(with: NSRect(x: 14, y: y, width: w, height: 16),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        y += 16 + 6

        for (i, m) in thread.members.enumerated() {
            if i >= MPThreadTip.memberLines {
                NSAttributedString(string: "… 另有 \(thread.members.count - MPThreadTip.memberLines) 条", attributes: [
                    .font: MPG.font(11), .foregroundColor: MPG.text3
                ]).draw(with: NSRect(x: 14, y: y, width: w, height: 16),
                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                break
            }
            NSAttributedString(string: "· " + m.text, attributes: [
                .font: MPG.font(11.5), .foregroundColor: MPG.text2
            ]).draw(with: NSRect(x: 14, y: y, width: w, height: 17),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            y += 17
        }
    }
}

/// 线索总览
final class MPThreadsPage: NSView {
    var onPick: ((FDThread) -> Void)?

    /// 默认只列归了两条以上的；单条消息自己占一条线索的不算「线索」
    static var onlyMulti: Bool {
        get { UserDefaults.standard.object(forKey: "FD.threadsOnlyMulti") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "FD.threadsOnlyMulti") }
    }

    private let headerLabel = NSTextField(labelWithString: "")
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下这两个开关是拉伸开关（开关 + 一行字）
    private let onlyMultiBtn: NSView = MPDawn.on ? MPDawnSwitchButton(title: "只看多条：开")
        : MPTapButton(title: "只看多条：开")
    private let collapseBtn: NSView = MPDawn.on ? MPDawnSwitchButton(title: "合并：开")
        : MPTapButton(title: "🧵 合并：开")
    private let hintLabel = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let doc = MPFlipped()
    private var rows: [MPThreadRow] = []

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        headerLabel.font = MPG.font(15, .semibold)
        headerLabel.textColor = MPG.text
        addSubview(headerLabel)
        bind(onlyMultiBtn) { [weak self] in
            MPThreadsPage.onlyMulti.toggle()
            self?.reload()
        }
        addSubview(onlyMultiBtn)
        bind(collapseBtn) { [weak self] in
            FDTodoThreads.collapsed.toggle()
            self?.reload()
        }
        addSubview(collapseBtn)
        hintLabel.font = MPG.font(11.5)
        hintLabel.textColor = MPG.text3
        hintLabel.lineBreakMode = .byTruncatingTail
        addSubview(hintLabel)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    func reload() {
        rows.forEach { $0.removeFromSuperview() }
        rows = []
        let th = FDTodoThreads.shared
        let flow = FDTodoFlow.shared
        let open = Set(FDIdle.shared.allTodos().map { FDDone.key($0) })
        // 豆包（办公模式）· 2026-12-14：成员全被归档的线索不再列出来
        let all = th.all().filter { t in t.members.contains { !flow.isArchived($0.key) } }
        let multi = all.filter { $0.members.count >= 2 }
        let only = MPThreadsPage.onlyMulti
        let list = only ? multi : all
        for t in list {
            let r = MPThreadRow(thread: t, openKeys: open)
            r.onTap = { [weak self] in self?.onPick?(t) }
            doc.addSubview(r)
            rows.append(r)
        }
        let single = all.count - multi.count
        headerLabel.stringValue = only && single > 0
            ? "线索 · \(multi.count) 条（另 \(single) 条只有一条待办）"
            : "线索 · \(all.count) 条"
        label(onlyMultiBtn, only ? "只看多条：开" : "只看多条：关", on: only)
        label(collapseBtn, FDTodoThreads.collapsed ? "合并：开" : "合并：关", on: FDTodoThreads.collapsed)
        if all.isEmpty {
            hintLabel.stringValue = "还没有线索。飞书里同一件事的消息会自动归到一起；也可以在看板上点开一张卡 →「并入其他待办…」。"
        } else if only {
            hintLabel.stringValue = "点一条线索 → 跳到看板。「只看多条」关掉后，单条消息也列出来。"
        } else {
            hintLabel.stringValue = "点一条线索 → 跳到看板。「合并」关掉后，同一线索的每条待办各占一张卡。"
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        headerLabel.frame = NSRect(x: 28, y: 24, width: 300, height: 24)
        // 豆包（办公模式）· 2026-12-15：DawnUI 的开关更宽
        let collapseW: CGFloat = MPDawn.on ? 100 : 104
        let onlyW: CGFloat = MPDawn.on ? 122 : 116
        collapseBtn.frame = NSRect(x: w - 28 - collapseW, y: 22, width: collapseW, height: 30)
        onlyMultiBtn.frame = NSRect(x: collapseBtn.frame.minX - 8 - onlyW, y: 22, width: onlyW, height: 30)
        hintLabel.frame = NSRect(x: 336, y: 30, width: max(80, onlyMultiBtn.frame.minX - 336 - 12), height: 18)
        scroll.frame = NSRect(x: 38, y: 76, width: max(200, w - 76), height: max(120, h - 76 - 30))
        let rw = scroll.frame.width
        var y: CGFloat = 2
        for r in rows {
            let rh = MPThreadRow.height(for: r.thread, width: rw - 20)
            r.frame = NSRect(x: 10, y: y, width: rw - 20, height: rh)
            y += rh + 8
        }
        doc.frame = NSRect(x: 0, y: 0, width: rw, height: max(y, scroll.frame.height))
        needsDisplay = true
    }

    /// 列表背后垫一块底板，让每条线索的卡片在什么皮肤上都看得清
    override func draw(_ dirtyRect: NSRect) {
        let r = scroll.frame.insetBy(dx: -10, dy: -10)
        guard r.width > 40, r.height > 40 else { return }
        let rr: CGFloat = MPDawn.on ? 14 : 18
        let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: rr, yRadius: rr)
        MPG.well.setFill()
        p.fill()
        MPG.hair.setStroke()
        p.lineWidth = 1
        p.stroke()
    }

    /// 接上点击回调（两种按钮一个口径）
    private func bind(_ v: NSView, _ tap: @escaping () -> Void) {
        if let b = v as? MPTapButton { b.onTap = tap }
        if let b = v as? MPDawnSwitchButton { b.onTap = tap }
    }

    /// 改字 + 同步开关状态
    private func label(_ v: NSView, _ s: String, on: Bool) {
        if let b = v as? MPTapButton { b.setTitle(MPDawn.on ? s : (s.hasPrefix("合并") ? "🧵 " + s : s)) }
        if let b = v as? MPDawnSwitchButton { b.setTitle(s); b.setOn(on) }
    }

    // 自检用
    func debugCount() -> Int { rows.count }
    func debugFirstTitle() -> String? { rows.first?.thread.title }
    func debugHeader() -> String { headerLabel.stringValue }
    func debugToggleOnlyMulti() {
        (onlyMultiBtn as? MPTapButton)?.onTap?()
        (onlyMultiBtn as? MPDawnSwitchButton)?.onTap?()
    }
}
