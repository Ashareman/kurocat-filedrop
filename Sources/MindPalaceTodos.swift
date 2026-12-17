//
//  MindPalaceTodos.swift
//  KuroCat
//
//  思维宫殿「待办」页：时钟 + 倒计时 + 剪藏待办清单（只认剪藏出来的待办）。
//
//  豆包（办公模式）· 2026-12-11 新增
//

import AppKit

/// 点了就跑的小按钮（闭包版 target-action）· 液态玻璃胶囊（GlassButton：rounded-full + bg-white/60 + border-black/10）
/// 豆包（办公模式）· 2026-12-15：DawnUI 套件下是它的次要按钮 .bt —— 小圆角、无投影
final class MPTapButton: NSButton, MPDawnOwnHover {
    var onTap: (() -> Void)?
    private var hover = false

    convenience init(title: String) {
        self.init(frame: .zero)
        self.title = title
        self.isBordered = false
        self.refusesFirstResponder = true
        self.wantsLayer = true
        self.layer?.borderWidth = 1
        self.layer?.borderColor = MPG.buttonStroke.cgColor
        self.layer?.shadowColor = NSColor.black.cgColor
        self.layer?.shadowOpacity = MPDawn.on ? 0 : 0.08
        self.layer?.shadowOffset = NSSize(width: 0, height: -2)
        self.layer?.shadowRadius = 6
        self.target = self
        self.action = #selector(fire)
        applyTitle()
        applyFill()
        // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 按钮也是一小块玻璃（边缘透镜 + 高光 + 指针光）
        MPGlass.lens(self, .pill)
    }

    /// 改标题（同时更新深色字）
    func setTitle(_ s: String) {
        title = s
        applyTitle()
    }

    private func applyTitle() {
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: MPG.font(12.5, .medium), .foregroundColor: MPG.text
        ])
    }

    private func applyFill() {
        layer?.backgroundColor = (hover ? MPG.buttonFillHi : MPG.buttonFill).cgColor
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = MPDawn.on ? min(bounds.height / 2, 8) : bounds.height / 2
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hover = true; applyFill() }
    override func mouseExited(with event: NSEvent) { hover = false; applyFill() }

    @objc private func fire() { onTap?() }
}

/// 清单的滚动文档视图：原点在左上，行从上往下排
private final class MPTodoDoc: NSView {
    override var isFlipped: Bool { true }
}

/// 清单里的一行：勾选框 + 标题（点开笔记）+ 剩余时间 + 倒计时按钮
final class MPTodoRow: NSView {
    let todo: FDTodo
    let key: String
    /// 豆包（办公模式）· 2026-12-14：这一行显示的标题 —— 代表一条线索时是线索的名字（跟看板一个口径），
    /// 否则是待办原文
    let title: String
    /// 豆包（办公模式）· 2026-12-14：关键角色（「👤 名字」）
    /// 豆包（办公模式）· 2026-12-17：后台认出来后直接改这一行，不重建整页
    var person: String? { didSet { needsDisplay = true } }
    /// 豆包（办公模式）· 2026-12-17：标签（客户 / 项目 / 型号 / feature），排在关键角色后面
    var tags: [FDTodoTagChip] { didSet { needsDisplay = true } }
    var onDone: (() -> Void)?
    var onOpen: (() -> Void)?
    var onClock: (() -> Void)?
    var onSelect: (() -> Void)?
    /// 豆包（办公模式）· 2026-12-14：点线索角标 → 跳到看板看这条线索
    var onThread: (() -> Void)?
    /// 豆包（办公模式）· 2026-12-14：鼠标移上来 / 移开（弹这条线索的说明用）
    var onHover: ((MPTodoRow, Bool) -> Void)?

    private let box: NSButton
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下勾选后先让对勾弹出来，再走完成
    private var doneFired = false
    /// 标题的点击区（透明的按钮），文字由本行自己画：整段折行，不截断
    private let titleBtn: NSButton
    private var textRect: NSRect = .zero
    private let remain = NSTextField(labelWithString: "")
    private let clockBtn = MPTapButton(title: "⏱ 25′")
    private let threadBtn = NSButton(title: "", target: nil, action: nil)
    private var badgeText: String?
    private var badgeRect: NSRect = .zero
    /// 豆包（办公模式）· 2026-12-15：图片待办在行的右侧带一张缩略图（点开看大图）；读不到图就没有
    private let thumb: FDImageThumb?
    /// 豆包（办公模式）· 2026-12-16：聚光叠层 —— 鼠标在行上移动时一团柔光跟着走，把行的边缘照亮
    private let spotView = MPSpotlightView(frame: .zero)
    var debugSpotView: MPSpotlightView { spotView }
    /// 正文实际可用宽度（图片行要让开缩略图）
    private var textW: CGFloat = 0

    /// 豆包（办公模式）· 2026-12-15：缩略图那一块（宽 × 高 + 间距）
    static let thumbW: CGFloat = 56
    static let thumbH: CGFloat = 42
    static let thumbGap: CGFloat = 8

    /// 自检用
    var debugThumb: FDImageThumb? { thumb }
    var debugTextRect: NSRect { textRect }

    /// 正文可用宽度：左边让开勾选框，右边让开剩余时间与倒计时按钮（图片行再让开缩略图）
    static func textWidth(rowWidth: CGFloat, hasImage: Bool = false) -> CGFloat {
        max(80, rowWidth - 202 - (hasImage ? thumbW + thumbGap : 0))
    }

    /// 正文整段折行后占多高
    static func textHeight(for text: String, width: CGFloat, hasImage: Bool = false) -> CGFloat {
        let bb = NSAttributedString(string: text, attributes: [.font: MPG.font(13, .medium)])
            .boundingRect(with: NSSize(width: textWidth(rowWidth: width, hasImage: hasImage),
                                       height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading])
        return max(16, ceil(bb.height))
    }

    /// 这一行要占多高（豆包（办公模式）· 2026-12-11：按正文实际行数算，不再固定一行）
    static func height(for title: String, width: CGFloat, hasImage: Bool = false) -> CGFloat {
        max(40, 18 + textHeight(for: title, width: width, hasImage: hasImage))
    }

    /// 按待办原文算高度（猫身卡片等别处还在用）
    static func height(for todo: FDTodo, width: CGFloat) -> CGFloat {
        height(for: todo.text, width: width, hasImage: FDImagePreview.available(todo.image))
    }

    /// 豆包（办公模式）· 2026-12-11：飞书收进来的待办在正文下面多一行「谁在哪说的 · 时间」
    static func subtitle(for todo: FDTodo) -> String? {
        guard FDLarkInbox.isInbox(todo) else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MM-dd HH:mm"
        return "\(todo.noteTitle) · \(df.string(from: todo.modified))"
    }

    /// 豆包（办公模式）· 2026-12-14：流程徽标（状态 / 指派 / 运行结果），没进过流程的不显示
    static func chips(for todo: FDTodo) -> String? {
        mpFlowChips(FDTodoFlow.shared.issue(FDDone.key(todo)))
    }

    /// 豆包（办公模式）· 2026-12-14：这条待办归在一条线索里（两条以上才显示）
    static func threadBadge(for todo: FDTodo) -> String? {
        FDTodoThreads.shared.badge(forKey: FDDone.key(todo))
    }

    static func height2(for todo: FDTodo, title: String? = nil, person: String? = nil,
                         tags: [FDTodoTagChip] = [], width: CGFloat) -> CGFloat {
        // 豆包（办公模式）· 2026-12-15：图片待办 —— 正文让开缩略图，行高至少够放缩略图
        let hasImg = FDImagePreview.available(todo.image)
        let base = height(for: (title?.isEmpty == false) ? title! : todo.text, width: width, hasImage: hasImg)
            + (subtitle(for: todo) == nil ? 0 : 27)
            + ((chips(for: todo) ?? threadBadge(for: todo) ?? person ?? (tags.isEmpty ? nil : ""))
               == nil ? 0 : 20)
        return max(base, hasImg ? thumbH + 16 : 0)
    }

    init(todo: FDTodo, title: String? = nil, person: String? = nil, tags: [FDTodoTagChip] = []) {
        self.todo = todo
        self.key = FDDone.key(todo)
        self.title = (title?.isEmpty == false) ? title! : todo.text
        self.person = person
        self.tags = tags
        self.thumb = FDImageThumb.make(path: todo.image, maxSide: 192)
        // 豆包（办公模式）· 2026-12-15：DawnUI 套件下是它的勾选框（空框 → 实心 + 对勾回弹）
        box = MPDawn.on ? MPDawnCheckBox() : NSButton(checkboxWithTitle: "", target: nil, action: nil)
        titleBtn = NSButton(title: "", target: nil, action: nil)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = MPDawn.on ? 10 : 12
        layer?.borderWidth = 1
        layer?.borderColor = MPG.hair.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = MPDawn.on ? 0 : 0.07
        layer?.shadowOffset = NSSize(width: 0, height: -3)
        layer?.shadowRadius = 8
        // 豆包（办公模式）· 2026-12-16：液态皮肤视觉升级 —— 行本身是一块玻璃（边缘透镜 + 高光）。
        // 聚光由本行自己的 spotView 负责，所以这层不跟指针。
        MPGlass.lens(self, .row, radius: 12, pointer: false)

        box.target = self
        box.action = #selector(tapDone)
        if !MPDawn.on { box.controlSize = .small }
        addSubview(box)

        titleBtn.isBordered = false
        titleBtn.alignment = .left
        titleBtn.target = self
        titleBtn.action = #selector(tapOpen)
        addSubview(titleBtn)

        remain.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        remain.textColor = MPG.amber
        remain.alignment = .right
        addSubview(remain)

        clockBtn.onTap = { [weak self] in self?.onClock?() }
        addSubview(clockBtn)

        threadBtn.isBordered = false
        threadBtn.isTransparent = true
        threadBtn.target = self
        threadBtn.action = #selector(tapThread)
        addSubview(threadBtn)

        // 豆包（办公模式）· 2026-12-15：点缩略图 = 和点这条待办一样（图片待办就是开大图预览）
        if let t = thumb {
            t.onTap = { [weak self] in self?.onOpen?() }
            addSubview(t)
        }

        // 豆包（办公模式）· 2026-12-16：聚光叠层盖在最上面，不拦鼠标
        spotView.frame = bounds
        spotView.autoresizingMask = [.width, .height]
        spotView.layer?.cornerRadius = layer?.cornerRadius ?? 12
        addSubview(spotView)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        spotView.spot.enter(convert(event.locationInWindow, from: nil))
        onHover?(self, true)
    }
    override func mouseMoved(with event: NSEvent) {
        spotView.spot.move(convert(event.locationInWindow, from: nil))
    }
    override func mouseExited(with event: NSEvent) {
        spotView.spot.exit()
        onHover?(self, false)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let sub = MPTodoRow.subtitle(for: todo)
        let th = MPTodoRow.textHeight(for: title, width: w, hasImage: thumb != nil)
        // 正文从顶上 8pt 起排；副标题占底部 27pt（height2 里已经留出来）
        let top = bounds.height - 8
        textW = MPTodoRow.textWidth(rowWidth: w, hasImage: thumb != nil)
        textRect = NSRect(x: 36, y: top - th, width: textW, height: th + 1)
        titleBtn.frame = textRect
        // 豆包（办公模式）· 2026-12-15：缩略图放在剩余时间左边，和正文顶对齐
        thumb?.frame = NSRect(x: w - 10 - 66 - 8 - 74 - MPTodoRow.thumbGap - MPTodoRow.thumbW,
                              y: bounds.height - 8 - MPTodoRow.thumbH,
                              width: MPTodoRow.thumbW, height: MPTodoRow.thumbH)
        box.frame = MPDawn.on ? NSRect(x: 10, y: bounds.height - 8 - 18, width: 16, height: 18)
            : NSRect(x: 10, y: bounds.height - 8 - 18, width: 18, height: 20)
        clockBtn.frame = NSRect(x: w - 10 - 66, y: (bounds.height - 26) / 2, width: 66, height: 26)
        remain.frame = NSRect(x: w - 10 - 66 - 8 - 74, y: (bounds.height - 18) / 2, width: 74, height: 18)
        // 豆包（办公模式）· 2026-12-14：线索角标的位置（和流程徽标同一行）
        let lineY: CGFloat = MPTodoRow.subtitle(for: todo) == nil ? 6 : 28
        if let b = MPTodoRow.threadBadge(for: todo) {
            let s = "🧵 " + b
            let bw = EHDraw.size(s, MPG.font(10.5, .semibold)).width + 14
            badgeText = s
            badgeRect = NSRect(x: 36, y: lineY - 1, width: bw, height: 17)
        } else {
            badgeText = nil
            badgeRect = .zero
        }
        threadBtn.frame = badgeRect
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard textRect.width > 0 else { return }
        NSAttributedString(string: title, attributes: [
            .font: MPG.font(13, .medium), .foregroundColor: MPG.text
        ]).draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        if let sub = MPTodoRow.subtitle(for: todo) {
            NSAttributedString(string: sub, attributes: [
                .font: MPG.font(10.5), .foregroundColor: MPG.text3
            ]).draw(with: NSRect(x: 36, y: 5, width: textW, height: 14),
                    options: [.usesLineFragmentOrigin])
        }
        // 豆包（办公模式）· 2026-12-14：线索角标 + 流程徽标（状态 / 指派 / 运行结果）
        var cx: CGFloat = 36
        if let b = badgeText, badgeRect.width > 0 {
            let f = MPG.font(10.5, .semibold)
            let pill = NSBezierPath(roundedRect: badgeRect,
                                    xRadius: MPDawn.on ? 6 : 8.5, yRadius: MPDawn.on ? 6 : 8.5)
            if MPDawn.on { MPDawn.s3.setFill() } else { MPG.accent.withAlphaComponent(0.13).setFill() }
            pill.fill()
            let sz = EHDraw.size(b, f)
            EHDraw.line(b, f, MPG.accent, x: badgeRect.minX + 7,
                        y: badgeRect.minY + (badgeRect.height - sz.height) / 2 + 0.5)
            cx = badgeRect.maxX + 6
        }
        let y: CGFloat = MPTodoRow.subtitle(for: todo) == nil ? 6 : 28
        // 豆包（办公模式）· 2026-12-14：关键角色（除了我之外最该找谁）
        if let p = person, !p.isEmpty {
            let f = MPG.font(10.5, .semibold)
            let pw = EHDraw.size(p, f).width + 14
            let pr = NSRect(x: cx, y: y - 1, width: pw, height: 17)
            if MPDawn.on { MPDawn.s3.setFill() } else { MPG.text3.withAlphaComponent(0.13).setFill() }
            NSBezierPath(roundedRect: pr,
                         xRadius: MPDawn.on ? 6 : 8.5, yRadius: MPDawn.on ? 6 : 8.5).fill()
            let sz = EHDraw.size(p, f)
            EHDraw.line(p, f, MPG.text2, x: pr.minX + 7, y: pr.minY + (pr.height - sz.height) / 2 + 0.5)
            cx = pr.maxX + 6
        }
        // 豆包（办公模式）· 2026-12-17：标签（客户 / 项目 / 型号 / feature），放不下就不画。
        // 右边要给倒计时按钮（和正在走的剩余时间）留位置：剩余时间没显示时只需留按钮那一条
        let rightReserve: CGFloat = remain.isHidden ? 88 : 158
        for chip in tags {
            let f = MPG.font(10.5, .semibold)
            let pw = EHDraw.size(chip.label, f).width + 14
            guard cx + pw <= bounds.width - rightReserve else { break }
            let pr = NSRect(x: cx, y: y - 1, width: pw, height: 17)
            let c = MPBoardCard.tagColor(chip.kind)
            if MPDawn.on { MPDawn.s3.setFill() } else { c.withAlphaComponent(0.13).setFill() }
            NSBezierPath(roundedRect: pr,
                         xRadius: MPDawn.on ? 6 : 8.5, yRadius: MPDawn.on ? 6 : 8.5).fill()
            let sz = EHDraw.size(chip.label, f)
            EHDraw.line(chip.label, f, c, x: pr.minX + 7, y: pr.minY + (pr.height - sz.height) / 2 + 0.5)
            cx = pr.maxX + 6
        }
        if let chips = MPTodoRow.chips(for: todo) {
            NSAttributedString(string: chips, attributes: [
                .font: MPG.font(10.5, .medium), .foregroundColor: MPG.accent
            ]).draw(with: NSRect(x: cx, y: y, width: max(40, bounds.width - cx - 90), height: 15),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    override func mouseDown(with event: NSEvent) { onSelect?() }

    @objc private func tapDone() {
        guard !doneFired else { return }
        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：先让对勾弹出来，再走完成
            doneFired = true
            box.state = .on
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in self?.onDone?() }
            return
        }
        onDone?()
    }
    @objc private func tapOpen() { onSelect?(); onOpen?() }
    @objc private func tapThread() { onThread?() }

    func setSelected(_ on: Bool) {
        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：DawnUI 下选中 = 亮一档的面 + 浅色描边
            layer?.backgroundColor = (on ? MPDawn.s2 : MPDawn.s1).cgColor
            layer?.borderColor = (on ? MPDawn.hi : MPDawn.ln2).cgColor
            return
        }
        layer?.backgroundColor = (on ? MPG.pill : MPG.card).cgColor
        layer?.borderColor = (on ? MPG.accent.withAlphaComponent(0.55) : MPG.hair).cgColor
    }

    func setRemaining(_ s: TimeInterval?) {
        if let s {
            remain.stringValue = FDTodoClock.fmt(s)
            remain.textColor = MPG.amber
            remain.isHidden = false
            clockBtn.setTitle("取消")
        } else {
            remain.stringValue = ""
            remain.isHidden = true
            clockBtn.setTitle("⏱ 25′")
        }
    }

    /// 到点没处理：宽限期倒计时（走完自动清理）
    func setCleanup(_ s: TimeInterval?) {
        guard let s else { return }
        remain.stringValue = "🧹 " + FDTodoClock.fmt(s)
        remain.textColor = .systemRed
        remain.isHidden = false
    }
}

final class MPTodoPage: NSView {
    private let clockCard = NSView()
    private let cdCard = NSView()
    private let clockLabel = NSTextField(labelWithString: "00:00:00")
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下时钟 / 倒计时是滚轮计数器
    private let clockOdo = MPDawnOdometer()
    private let cdOdo = MPDawnOdometer()
    private let dateLabel = NSTextField(labelWithString: "")
    private let cdTitle = NSTextField(labelWithString: "")
    private let cdLabel = NSTextField(labelWithString: "--:--")
    private let cdHint = NSTextField(labelWithString: "")
    private var cdButtons: [MPTapButton] = []
    private let cancelBtn = MPTapButton(title: "取消")
    private let headerLabel = NSTextField(labelWithString: "")
    private let refreshBtn = MPTapButton(title: "刷新")
    private let openNoteBtn = MPTapButton(title: "打开剪藏待办笔记")
    private let emptyLabel = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let doc = MPTodoDoc()
    /// 豆包（办公模式）· 2026-12-14：列表 | 看板 | 线索
    private let modeTabs = MPModeTabs(labels: ["列表", "看板", "线索"])
    private let board = MPTodoBoard()
    private let threadsPage = MPThreadsPage()
    private var mode = 0

    private var timer: Timer?
    private var threadObserver: NSObjectProtocol?
    private var allTodos: [FDTodo] = []
    private var hiddenCount = 0
    private var todos: [FDTodo] = []
    private var selectedKey: String?
    private var rows: [String: MPTodoRow] = [:]
    /// 豆包（办公模式）· 2026-12-14：代表行显示的线索名字（跟看板同一口径）
    private var rowTitles: [String: String] = [:]
    /// 豆包（办公模式）· 2026-12-14：鼠标移到聚合的待办上时弹出来的线索说明
    private var tipView: MPThreadTip?
    /// 豆包（办公模式）· 2026-12-15：意图提示 —— 指针慢下来才出线索说明
    private let tipIntent = MPDawnIntent()
    private var personObserver: NSObjectProtocol?
    /// 豆包（办公模式）· 2026-12-17：待办标签（客户 / 项目 / 型号 / feature）认出来了就刷新
    private var tagsObserver: NSObjectProtocol?
    private let green = MPG.green
    private var laidOutWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        timer?.invalidate()
        if let threadObserver { NotificationCenter.default.removeObserver(threadObserver) }
        if let personObserver { NotificationCenter.default.removeObserver(personObserver) }
    }

    /// 进页时调用：重新扫一遍剪藏待办，并开每秒一次的时钟
    func start() {
        reload()
        timer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if threadObserver == nil {
            threadObserver = NotificationCenter.default.addObserver(forName: FDTodoThreads.changed,
                                                                    object: nil, queue: .main) {
                [weak self] _ in
                guard let self, self.window != nil, !self.isHidden else { return }
                self.reload()
            }
        }
        if personObserver == nil {
            personObserver = NotificationCenter.default.addObserver(forName: FDKeyPerson.changed,
                                                                     object: nil, queue: .main) {
                [weak self] _ in
                guard let self, self.window != nil, !self.isHidden else { return }
                self.refreshTags()
            }
        }
        if tagsObserver == nil {
            tagsObserver = NotificationCenter.default.addObserver(forName: FDTodoTags.changed,
                                                                   object: nil, queue: .main) {
                [weak self] _ in
                guard let self, self.window != nil, !self.isHidden else { return }
                self.refreshTags()
            }
        }
        if mode == 1 { board.start() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let threadObserver { NotificationCenter.default.removeObserver(threadObserver) }
        threadObserver = nil
        if let personObserver { NotificationCenter.default.removeObserver(personObserver) }
        personObserver = nil
        if let tagsObserver { NotificationCenter.default.removeObserver(tagsObserver) }
        tagsObserver = nil
        hideTip()
        board.stop()
    }

    /// 豆包（办公模式）· 2026-12-14：鼠标移到一行上：它要是代表一条线索，就把这条例线的说明弹出来
    private func hideTip() {
        tipIntent.cancel()
        tipView?.removeFromSuperview()
        tipView = nil
    }

    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下走意图提示 —— 指针慢下来才出，已经开着就即时跟随
    private func showTip(for row: MPTodoRow, _ on: Bool) {
        guard on, mode == 0 else { hideTip(); return }
        let th = FDTodoThreads.shared
        guard let t = th.thread(ofKey: row.key), t.members.count >= 2 else { hideTip(); return }
        if MPDawn.on, tipView == nil {
            tipIntent.move(to: NSEvent.mouseLocation) { [weak self] in self?.showTipNow(for: row) }
            return
        }
        tipIntent.cancel()
        showTipNow(for: row)
    }

    private func showTipNow(for row: MPTodoRow) {
        let th = FDTodoThreads.shared
        guard let t = th.thread(ofKey: row.key), t.members.count >= 2 else { hideTip(); return }
        let flow = FDTodoFlow.shared
        let done = t.members.filter { flow.issue($0.key)?.status.isTerminal ?? true }.count
        hideTip()
        let tip = MPThreadTip(thread: t, done: done)
        let tw = MPThreadTip.width
        let thh = MPThreadTip.height(for: t, width: tw)
        let f = row.convert(row.bounds, to: self)
        let x = max(8, f.maxX - tw - 16)
        var y = f.maxY + 6
        if y + thh > bounds.height - 8 { y = max(8, f.minY - thh - 6) }
        tip.frame = NSRect(x: x, y: y, width: tw, height: thh)
        addSubview(tip)
        tipView = tip
    }

    /// 豆包（办公模式）· 2026-12-14：列表 / 看板 / 线索 切换
    func setMode(_ i: Int) {
        mode = i
        modeTabs.setSelected(i)
        let list = (i == 0)
        for v in [clockCard, cdCard, scroll, emptyLabel, headerLabel, openNoteBtn, refreshBtn] {
            v.isHidden = !list
        }
        board.isHidden = (i != 1)
        threadsPage.isHidden = (i != 2)
        hideTip()
        if i == 1 {
            board.reload(open: allTodos)
            board.start()
        } else {
            board.stop()
        }
        if i == 2 { threadsPage.reload() }
        needsLayout = true
    }

    /// 跳到看板并选中这条线索（或某条待办）
    private func openThread(id: String?, key: String? = nil) {
        setMode(1)
        let visible = Set(allTodos.map { FDDone.key($0) })
        if let id, let t = FDTodoThreads.shared.thread(id: id) {
            let ks = FDTodoThreads.shared.memberKeys(of: t.id, visible: visible)
            board.debugSelect(ks.first ?? t.members.first?.key)
        } else {
            board.debugSelect(key)
        }
    }

    // MARK: - 搭建

    private func build() {
        wantsLayer = true
        for c in [clockCard, cdCard] {
            MPGlass.card(c, radius: MPDawn.on ? 14 : 24)
            addSubview(c)
        }

        clockLabel.font = .monospacedDigitSystemFont(ofSize: 58, weight: .light)
        clockLabel.textColor = MPG.text
        dateLabel.font = MPG.font(14)
        dateLabel.textColor = MPG.text2
        clockCard.addSubview(clockLabel)
        clockCard.addSubview(dateLabel)
        // 豆包（办公模式）· 2026-12-15：DawnUI 套件下时钟是滚轮计数器，底下那个普通标签收起来（否则两层数字叠在一起）
        clockLabel.isHidden = MPDawn.on
        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：DawnUI 套件下时钟 / 倒计时换成滚轮计数器
            clockOdo.font = .monospacedDigitSystemFont(ofSize: 58, weight: .light)
            clockOdo.color = MPDawn.hi
            clockCard.addSubview(clockOdo)
            cdOdo.font = .monospacedDigitSystemFont(ofSize: 46, weight: .medium)
            cdOdo.color = MPDawn.mu
            cdCard.addSubview(cdOdo)
        }

        // 豆包（办公模式）· 2026-12-11：倒计时标题折成两行，不再只显示一行
        cdTitle.font = .systemFont(ofSize: 12.5)
        cdTitle.textColor = MPG.text2
        cdTitle.maximumNumberOfLines = 2
        cdTitle.lineBreakMode = .byWordWrapping
        cdLabel.font = .monospacedDigitSystemFont(ofSize: 46, weight: .medium)
        cdCard.addSubview(cdTitle)
        cdCard.addSubview(cdLabel)
        cdLabel.isHidden = MPDawn.on
        for m in [5, 15, 25, 45] {
            let b = MPTapButton(title: "\(m) 分钟")
            b.onTap = { [weak self] in self?.startCountdown(minutes: m) }
            cdCard.addSubview(b)
            cdButtons.append(b)
        }
        cancelBtn.onTap = { [weak self] in self?.cancelCountdown() }
        cdCard.addSubview(cancelBtn)
        cdHint.font = .systemFont(ofSize: 11.5)
        cdHint.textColor = MPG.text3
        cdHint.maximumNumberOfLines = 2
        cdHint.lineBreakMode = .byWordWrapping
        cdHint.stringValue = "先点右边一条待办，再点上面的分钟数；到点猫会响铃并把这条待办叫出来。"
        cdCard.addSubview(cdHint)

        headerLabel.font = MPG.font(15, .semibold)
        headerLabel.textColor = MPG.text
        addSubview(headerLabel)
        refreshBtn.onTap = { [weak self] in self?.reload() }
        addSubview(refreshBtn)
        openNoteBtn.onTap = { [weak self] in self?.openClipNote() }
        addSubview(openNoteBtn)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = doc
        addSubview(scroll)

        emptyLabel.font = MPG.font(13)
        emptyLabel.textColor = MPG.text3
        emptyLabel.alignment = .center
        emptyLabel.maximumNumberOfLines = 3
        emptyLabel.stringValue = "还没有待办。\n复制一段文字 → 拖到猫身上（或按 ⌃⌥T）→ 选「存成待办」；\n飞书里 @你 或私聊你的消息也会自动收进来。"
        addSubview(emptyLabel)

        // 豆包（办公模式）· 2026-12-14：列表 | 看板 | 线索
        modeTabs.onChange = { [weak self] i in self?.setMode(i) }
        addSubview(modeTabs)
        board.isHidden = true
        board.onChanged = { [weak self] in self?.reload() }
        board.onOpenSource = { [weak self] it in
            // 豆包（办公模式）· 2026-12-15：图片待办在应用内预览（读不出来才丢给系统「预览」）
            if let p = it.image, FileManager.default.fileExists(atPath: p) {
                if !FDImagePreview.open(path: p) { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
            }
            else if let l = it.link, !l.isEmpty, let u = URL(string: l) { NSWorkspace.shared.open(u) }
            else { self?.openRel(it.noteRel) }
        }
        addSubview(board)
        threadsPage.isHidden = true
        threadsPage.onPick = { [weak self] t in self?.openThread(id: t.id) }
        addSubview(threadsPage)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        clockCard.frame = NSRect(x: 28, y: 26, width: 400, height: 150)
        clockLabel.frame = NSRect(x: 22, y: 22, width: 356, height: 68)
        clockOdo.frame = NSRect(x: 20, y: 20, width: 300, height: 72)
        dateLabel.frame = NSRect(x: 24, y: 100, width: 356, height: 22)

        cdCard.frame = NSRect(x: 28, y: 196, width: 400, height: 262)
        cdTitle.frame = NSRect(x: 22, y: 16, width: 356, height: 34)
        cdLabel.frame = NSRect(x: 22, y: 50, width: 356, height: 58)
        cdOdo.frame = NSRect(x: 20, y: 50, width: 220, height: 58)
        for (i, b) in cdButtons.enumerated() {
            b.frame = NSRect(x: 22 + CGFloat(i) * 88, y: 118, width: 80, height: 28)
        }
        cancelBtn.frame = NSRect(x: 22, y: 156, width: 80, height: 28)
        cdHint.frame = NSRect(x: 22, y: 198, width: 356, height: 44)

        let rightX: CGFloat = 456
        let rightW = max(300, w - rightX - 28)
        let tabsW = modeTabs.frame.width
        modeTabs.frame = NSRect(x: rightX, y: 24, width: tabsW, height: 32)
        headerLabel.frame = NSRect(x: rightX + tabsW + 12, y: 30, width: max(80, rightW - 240 - tabsW - 12), height: 24)
        openNoteBtn.frame = NSRect(x: w - 28 - 152, y: 26, width: 152, height: 28)
        refreshBtn.frame = NSRect(x: w - 28 - 152 - 8 - 64, y: 26, width: 64, height: 28)
        scroll.frame = NSRect(x: rightX, y: 68, width: rightW, height: max(120, h - 68 - 24))
        emptyLabel.frame = NSRect(x: rightX, y: 130, width: rightW, height: 76)
        board.frame = NSRect(x: 28, y: 66, width: max(300, w - 56), height: max(160, h - 66 - 20))
        threadsPage.frame = board.frame
        if abs(laidOutWidth - rightW) > 0.5 { layoutRows(width: rightW) }
    }

    // MARK: - 数据

    func reload() {
        allTodos = FDIdle.shared.allTodos()
        // 豆包（办公模式）· 2026-12-14：合并显示时，同一线索里非代表的待办先不列
        let visible = Set(allTodos.map { FDDone.key($0) })
        let hidden = FDTodoThreads.collapsed ? FDTodoThreads.shared.hiddenKeys(visible: visible) : []
        hiddenCount = hidden.count
        todos = allTodos.filter { !hidden.contains(FDDone.key($0)) }
        if let k = selectedKey, !todos.contains(where: { FDDone.key($0) == k }) { selectedKey = nil }
        if selectedKey == nil { selectedKey = todos.first.map { FDDone.key($0) } }
        // 豆包（办公模式）· 2026-12-14：每条待办都进流程（默认 待办 · 指派给我），行上才有徽标
        for t in allTodos { FDTodoFlow.shared.touch(t) }
        // 豆包（办公模式）· 2026-12-14：列表和看板一个口径 —— 代表行显示线索的名字（每次聚合都会重新起名）
        rowTitles = [:]
        if FDTodoThreads.collapsed {
            let th = FDTodoThreads.shared
            for t in todos {
                let k = FDDone.key(t)
                if let tr = th.thread(ofKey: k), tr.members.count >= 2 { rowTitles[k] = tr.title }
            }
        }
        // 豆包（办公模式）· 2026-12-14：关键角色 —— 剪藏的待办让模型抽（每轮最多补 12 条，别一次排太多）
        var asked = 0
        for t in allTodos where asked < 12 {
            if FDKeyPerson.person(for: t) == nil, !FDLarkInbox.isInbox(t) {
                FDKeyPerson.request(t)
                asked += 1
            }
        }
        rebuildRows()
        headerLabel.stringValue = "待办 · \(todos.count) 条"
            + (hiddenCount > 0 ? "（另 \(hiddenCount) 条并在线索里）" : "")
        let list = (mode == 0)
        emptyLabel.isHidden = !list || !todos.isEmpty
        scroll.isHidden = !list || todos.isEmpty
        if mode == 1 { board.reload(open: allTodos) }
        if mode == 2 { threadsPage.reload() }
        tick()
    }

    /// 豆包（办公模式）· 2026-12-17：后台认出来的标签 / 关键角色到了 —— 只改行上的字，不重建整页。
    /// 以前每认完一条就整页 reload：259 行全部销毁重建再重画一次，后台是两条两条地认的，
    /// 主线程连轴转好几分钟，页面看起来像卡死（这就是「打开待办页面直接卡死」的原因）
    func refreshTags() {
        for t in todos {
            let k = FDDone.key(t)
            if FDTodoTags.tags(for: t) == nil { FDTodoTags.request(t) }
            guard let r = rows[k] else { continue }
            r.tags = FDTodoTags.chips(for: t)
            r.person = FDKeyPerson.label(FDKeyPerson.person(for: t))
        }
        let w = scroll.frame.width > 0 ? scroll.frame.width : max(300, bounds.width - 484)
        layoutRows(width: w)
    }

    private func rebuildRows() {
        rows.values.forEach { $0.removeFromSuperview() }
        rows = [:]
        hideTip()
        for t in todos {
            let k = FDDone.key(t)
            // 豆包（办公模式）· 2026-12-17：还没认过标签的，在后台补认（规则先认，认不出的交给 AI）
            if FDTodoTags.tags(for: t) == nil { FDTodoTags.request(t) }
            let r = MPTodoRow(todo: t, title: rowTitles[k],
                              person: FDKeyPerson.label(FDKeyPerson.person(for: t)),
                              tags: FDTodoTags.chips(for: t))
            r.onDone = { [weak self] in
                // 豆包（办公模式）· 2026-12-14：跟看板一个口径 —— 这一行代表整条线索时，勾掉就是整条线索一起完成；
                // 不然勾掉一条，同一线索的下一条又冒出来
                let flow = FDTodoFlow.shared
                var members = [t]
                if FDTodoThreads.collapsed,
                   let tr = FDTodoThreads.shared.thread(ofKey: k), tr.members.count >= 2 {
                    let all = self?.allTodos ?? []
                    let vis = Set(all.map { FDDone.key($0) })
                    for m in tr.members where vis.contains(m.key) && m.key != k {
                        if let mt = all.first(where: { FDDone.key($0) == m.key }) { members.append(mt) }
                    }
                }
                for mt in members {
                    if flow.issue(FDDone.key(mt)) != nil {
                        flow.setStatus(.done, key: FDDone.key(mt))
                    } else {
                        FDDone.mark(mt)
                        FDDone.closeSource(mt)
                    }
                }
                FDIdle.shared.invalidateCaches()
                self?.reload()
                FDConclusionPanel.shared.ask(t)          // 豆包（办公模式）· 2026-12-11：问一句要不要写处理结论
            }
            r.onOpen = { [weak self] in
                // 豆包（办公模式）· 2026-12-11：飞书收进来的跳到那条消息，剪藏的打开笔记
                // 豆包（办公模式）· 2026-12-15：图片待办在应用内预览（读不出来才丢给系统「预览」）
                if let p = t.image, FileManager.default.fileExists(atPath: p) {
                    if !FDImagePreview.open(path: p) { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
                }
                else if let l = t.link, !l.isEmpty, let u = URL(string: l) { NSWorkspace.shared.open(u) }
                else { self?.openRel(t.noteRel) }
            }
            r.onSelect = { [weak self] in self?.select(k) }
            r.onThread = { [weak self] in self?.openThread(id: nil, key: k) }
            r.onHover = { [weak self] row, on in self?.showTip(for: row, on) }
            r.onClock = { [weak self] in
                FDTodoClock.shared.toggle(t, minutes: 25)
                self?.tick()
            }
            doc.addSubview(r)
            rows[k] = r
        }
        let w = scroll.frame.width > 0 ? scroll.frame.width : max(300, bounds.width - 484)
        layoutRows(width: w)
    }

    private func layoutRows(width: CGFloat) {
        laidOutWidth = width
        // 豆包（办公模式）· 2026-12-11：每行按正文行数算高度，从上往下排
        var y: CGFloat = 2
        for t in todos {
            guard let r = rows[FDDone.key(t)] else { continue }
            let h = MPTodoRow.height2(for: t, title: rowTitles[FDDone.key(t)],
                                       person: rows[FDDone.key(t)]?.person,
                                       tags: rows[FDDone.key(t)]?.tags ?? [], width: width)
            r.frame = NSRect(x: 0, y: y, width: width, height: h)
            y += h + 4
        }
        doc.frame = NSRect(x: 0, y: 0, width: width, height: max(y + 2, 10))
        applySelection()
    }

    private func select(_ key: String) {
        selectedKey = key
        applySelection()
        tick()
    }

    private func applySelection() {
        for (k, r) in rows { r.setSelected(k == selectedKey) }
    }

    // MARK: - 倒计时

    private func startCountdown(minutes: Int) {
        guard let k = selectedKey, let t = todos.first(where: { FDDone.key($0) == k }) else {
            NSSound.beep()
            return
        }
        FDTodoClock.shared.start(t, minutes: minutes)
        tick()
    }

    private func cancelCountdown() {
        if let k = selectedKey, FDTodoClock.shared.entry(k) != nil {
            FDTodoClock.shared.cancel(key: k)
        } else if let first = FDTodoClock.shared.active.first {
            FDTodoClock.shared.cancel(key: first.key)
        }
        tick()
    }

    // MARK: - 每秒刷新

    private func tick() {
        let now = Date()
        let tf = DateFormatter()
        tf.locale = Locale(identifier: "en_US_POSIX")
        tf.dateFormat = "HH:mm:ss"
        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：DawnUI 套件下只有变了的位在滚
            clockOdo.set(tf.string(from: now), animated: true)
        } else {
            clockLabel.stringValue = tf.string(from: now)
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy年M月d日 EEEE"
        dateLabel.stringValue = df.string(from: now)

        var shown: FDTodoClock.Entry?
        if let k = selectedKey, let e = FDTodoClock.shared.entry(k) { shown = e }
        else { shown = FDTodoClock.shared.active.first }
        if let e = shown, let rem = FDTodoClock.shared.remaining(e.key) {
            setCD(FDTodoClock.fmt(rem), rem < 60 ? MPG.amber : green)
            cdTitle.stringValue = "倒计时 · " + e.text
        } else if let k = selectedKey, let left = FDTodoCleaner.shared.remaining(k) {
            // 豆包（办公模式）· 2026-12-11：到点没处理，宽限期走完自动清理
            setCD(FDTodoClock.fmt(left), .systemRed)
            cdTitle.stringValue = "到点没处理 · \(FDTodoClock.fmt(left)) 后自动清理"
        } else {
            setCD("--:--", MPG.text3)
            cdTitle.stringValue = todos.isEmpty ? "倒计时 · 先记一条待办" : "倒计时 · 点一条待办，再点下面的分钟数"
        }
        for (k, r) in rows {
            r.setRemaining(FDTodoClock.shared.remaining(k))
            r.setCleanup(FDTodoCleaner.shared.remaining(k))
        }
    }

    /// 倒计时数字：液态玻璃是普通标签；DawnUI 是滚轮计数器（豆包（办公模式）· 2026-12-15）
    private func setCD(_ s: String, _ c: NSColor) {
        if MPDawn.on {
            cdOdo.set(s, animated: true)
            cdOdo.color = c
        } else {
            cdLabel.stringValue = s
            cdLabel.textColor = c
        }
    }

    // MARK: - 打开笔记

    private func openClipNote() {
        let f = FDClip.vaultInbox.appendingPathComponent("剪藏待办.md")
        let rel = f.path.replacingOccurrences(of: MPIndex.vault.path + "/", with: "")
        openRel(rel)
    }

    private func openRel(_ rel: String) {
        guard !rel.isEmpty else { return }
        var c = URLComponents()
        c.scheme = "obsidian"
        c.host = "open"
        c.queryItems = [
            URLQueryItem(name: "vault", value: FD.vault.lastPathComponent),
            URLQueryItem(name: "file", value: rel.replacingOccurrences(of: ".md", with: ""))
        ]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }

    // MARK: 自检用（豆包（办公模式）· 2026-12-14）

    /// 豆包（办公模式）· 2026-12-17：自检用 —— 某一行上挂的标签
    func debugRowTags(key: String) -> [String] { rows[key]?.tags.map { $0.label } ?? [] }
    /// 豆包（办公模式）· 2026-12-17：自检用 —— 这一行还是不是原来那个对象（标签变化时不该重建整页）
    func debugRowIdentity(key: String) -> ObjectIdentifier? { rows[key].map { ObjectIdentifier($0) } }

    func debugRowKeys() -> [String] { todos.map { FDDone.key($0) } }
    func debugRowTitle(_ key: String) -> String? { rows[key]?.title }
    func debugRowPerson(_ key: String) -> String? { rows[key]?.person }
    func debugComplete(_ key: String) { rows[key]?.onDone?() }
    func debugShowTip(key: String) -> Bool {
        guard let r = rows[key] else { return false }
        showTipNow(for: r)
        return tipView != nil
    }
    func debugTipText() -> String { tipView?.debugText ?? "" }
    func debugHideTip() { hideTip() }
}
