//
//  FDLarkWindow.swift
//  飞书面板：身份 / 待办 / 吸收 / FAQ。
//  「个人画像」入口已取消，画像由这里的「登录飞书并识别岗位」生成。
//
//  豆包（办公模式）· 2026-12-10 新增
//  豆包（办公模式）· 2026-12-11 去掉 MAOWCHAT 页签
//

import AppKit

/// 纵向 NSStackView 默认不是翻转坐标系，放进 NSScrollView 后内容比窗口矮时会沉底；翻转后才是顶对齐
private final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

final class FDLarkWindowController: NSWindowController, NSWindowDelegate {

    static let shared = FDLarkWindowController()

    /// 给猫头 toast 用
    var onToast: ((String) -> Void)?

    private let winW: CGFloat = 780
    private let winH: CGFloat = 600
    private let contentW: CGFloat = 736

    private var tab = 0
    private var seg: NSSegmentedControl!
    private var statusLabel: NSTextField!
    private var busyLabel: NSTextField!
    private var scroll: NSScrollView!
    private var stack: NSStackView!
    private var fieldControls: [String: NSTextField] = [:]
    private var absorbItems: [FDLarkAbsorb.Item] = []

    // 豆包（办公模式）· 2026-12-16：无头浏览器通道的扫码图与轮询令牌
    private var qrImage: NSImage?
    /// 浏览器通道的最近一次状态（测连接 / 扫码登录时更新），设置页直接显示它
    private var browserStatus: FDBrowserLark.Status?
    private var loginToken = 0

    private var pickerWindow: NSWindow?
    private var pickerChats: [FDLark.Chat] = []
    private var pickerChecks: [NSButton] = []

    private init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: winW, height: winH),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = FDTheme.bg
        win.titlebarAppearsTransparent = true
        win.title = "飞书"
        win.minSize = NSSize(width: winW, height: 420)
        super.init(window: win)
        win.delegate = self
        win.center()
        buildChrome()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func windowWillClose(_ notification: Notification) {
        fieldControls.removeAll()
        absorbItems.removeAll()
        loginToken += 1
    }

    // MARK: 骨架

    private func buildChrome() {
        guard let win = window else { return }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: winW, height: winH))
        root.wantsLayer = true
        root.layer?.backgroundColor = FDTheme.bg.cgColor

        seg = NSSegmentedControl(labels: ["身份", "待办", "吸收", "FAQ"],
                                 trackingMode: .selectOne, target: self, action: #selector(tabChanged))
        seg.selectedSegment = 0
        seg.translatesAutoresizingMaskIntoConstraints = false

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.font = FDTheme.font(11)
        statusLabel.textColor = FDTheme.text3
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        busyLabel = NSTextField(labelWithString: "")
        busyLabel.font = FDTheme.font(12)
        busyLabel.textColor = FDTheme.accent
        busyLabel.lineBreakMode = .byTruncatingTail
        busyLabel.translatesAutoresizingMaskIntoConstraints = false

        scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        stack = FlippedStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        // .gravityAreas 会把 addArrangedSubview 的视图放到末尾重力区（内容比窗口矮时整体沉底），.fill 才是顶对齐
        stack.distribution = .fill
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack

        root.addSubview(seg)
        root.addSubview(statusLabel)
        root.addSubview(busyLabel)
        root.addSubview(scroll)

        NSLayoutConstraint.activate([
            seg.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            seg.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            statusLabel.centerYAnchor.constraint(equalTo: seg.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: seg.trailingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),
            busyLabel.topAnchor.constraint(equalTo: seg.bottomAnchor, constant: 6),
            busyLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            busyLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: busyLabel.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor)
        ])
        win.contentView = root
    }

    func present(tab: Int = 0) {
        // 豆包（办公模式）· 2026-12-11：页签从五个减到四个，越界的一律落到 FAQ
        self.tab = min(max(tab, 0), 3)
        seg.selectedSegment = self.tab
        rebuild()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// 命令行截图用：KuroCat --lark-shot 0 /tmp/p.png
    func debugShot(tab: Int, to path: String) {
        present(tab: tab)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let v = self?.window?.contentView,
                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                try? d.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    @objc private func tabChanged() {
        tab = seg.selectedSegment
        rebuild()
    }

    private func rebuild() {
        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        fieldControls.removeAll()
        setBusy("")
        statusLabel.stringValue = FDLark.cliInstalled ? "lark-cli 已就绪" : "找不到 lark-cli（可用环境变量 KUROCAT_LARK_CLI 指定）"
        switch tab {
        case 0: buildIdentity()
        case 1: buildTodos()
        case 2: buildAbsorb()
        default: buildFAQ()
        }
    }

    // MARK: 小部件

    private func add(_ v: NSView) { stack.addArrangedSubview(v) }

    private func header(_ t: String) {
        let l = NSTextField(labelWithString: t)
        l.font = FDTheme.font(13, .semibold)
        l.textColor = FDTheme.accent
        add(l)
        stack.setCustomSpacing(12, after: l)
    }

    @discardableResult
    private func text(_ t: String, _ size: CGFloat = 12, _ color: NSColor = FDTheme.text2,
                      bold: Bool = false) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: t)
        l.font = FDTheme.font(size, bold ? .semibold : .regular)
        l.textColor = color
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: contentW).isActive = true
        return l
    }

    @discardableResult
    private func addText(_ t: String, _ size: CGFloat = 12, _ color: NSColor = FDTheme.text2,
                         bold: Bool = false) -> NSTextField {
        let l = text(t, size, color, bold: bold)
        add(l)
        return l
    }

    private func button(_ title: String, _ action: Selector, tag: Int = 0) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.font = FDTheme.font(12)
        b.tag = tag
        return b
    }

    private func row(_ views: [NSView]) {
        let h = NSStackView(views: views)
        h.orientation = .horizontal
        h.spacing = 8
        h.alignment = .centerY
        add(h)
    }

    private func smallLabel(_ t: String) -> NSTextField {
        let l = NSTextField(labelWithString: t)
        l.font = FDTheme.font(12)
        l.textColor = FDTheme.text2
        return l
    }

    private func popup(_ items: [(String, Int)], selected: Int, _ action: Selector) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.addItems(withTitles: items.map { $0.0 })
        for (i, it) in items.enumerated() { p.itemArray[i].tag = it.1 }
        p.selectItem(withTag: selected)
        if p.indexOfSelectedItem < 0 { p.selectItem(at: 0) }
        p.font = FDTheme.font(12)
        p.target = self
        p.action = action
        return p
    }

    private func checkbox(_ title: String, on: Bool, _ action: Selector) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: self, action: action)
        b.state = on ? .on : .off
        b.font = FDTheme.font(12)
        return b
    }

    private func fieldRow(_ title: String, _ key: String, _ value: String) {
        let l = NSTextField(labelWithString: title)
        l.font = FDTheme.font(12)
        l.textColor = FDTheme.text2
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let f = NSTextField()
        f.stringValue = value
        f.font = FDTheme.font(12)
        f.textColor = FDTheme.text
        f.focusRingType = .none
        f.translatesAutoresizingMaskIntoConstraints = false
        f.widthAnchor.constraint(equalToConstant: contentW - 160).isActive = true
        f.heightAnchor.constraint(equalToConstant: 24).isActive = true
        fieldControls[key] = f
        let h = NSStackView(views: [l, f])
        h.orientation = .horizontal
        h.spacing = 10
        h.alignment = .centerY
        add(h)
    }

    private func setBusy(_ t: String) { busyLabel.stringValue = t }

    // MARK: 身份

    private func buildIdentity() {
        let me = FDLarkAccount.me()
        let r = FDLarkRole.last()
        let p = FDProfile.load()

        header("飞书登录")
        if me.isLoggedIn {
            var line = "\(me.name) · \(me.email)"
            if !me.city.isEmpty { line += " · \(me.city)" }
            if !me.workStation.isEmpty { line += " · 工位 \(me.workStation)" }
            addText(line, 13, FDTheme.text, bold: true)
            addText("登录于 \(FDLark.prettyTime(me.loggedAt))", 11, FDTheme.text3)
        } else {
            addText("还没登录。点「登录飞书并识别岗位」：猫会读你的飞书账号，识别岗位、给出建议，并写进知识库的画像笔记。", 12)
        }
        row([button("登录飞书并识别岗位", #selector(loginAndRecognize)),
             button("重新识别", #selector(recognizeOnly)),
             button("打开画像笔记", #selector(openProfileNote))])
        addText("识别依据：飞书群名、你最近的发言、知识库里的客户目录。飞书通讯录读不到部门和职务，所以结果可能不准 —— 直接在下面改，点「保存修正」。",
                11, FDTheme.text3)

        let how = r.recognizedAt.isEmpty ? "" : "（\(r.by == "llm" ? "模型" : "关键词规则") · \(r.confidenceText) · \(FDLark.prettyTime(r.recognizedAt))）"
        header("识别结果" + how)
        if !me.isLoggedIn && r.fields.isEmpty {
            addText("（登录后显示）", 12, FDTheme.text3)
            return
        }
        let basic = [p.name, p.enName, p.email, p.city, p.employeeNo].filter { !$0.lkTrim.isEmpty }
        if !basic.isEmpty { addText("基本信息：" + basic.joined(separator: " · "), 12, FDTheme.text2) }
        for key in FDLarkRole.editableKeys { fieldRow(FDProfileData.label(key), key, p.value(key)) }
        row([button("保存修正", #selector(saveManual))])

        if !r.evidence.isEmpty {
            header("依据")
            for e in r.evidence { addText("· " + e) }
        }
        for k in r.kept { addText("· " + k, 11, FDTheme.warn) }
        if !r.recommendations.isEmpty {
            header("建议")
            for rec in r.recommendations {
                addText(rec.title, 12, FDTheme.text, bold: true)
                addText(rec.detail)
            }
        }
    }

    @objc private func loginAndRecognize() {
        setBusy("正在登录飞书…")
        FDLarkAccount.login { [weak self] id, err in
            guard let self else { return }
            guard let id else {
                self.setBusy("")
                self.onToast?("飞书登录失败：\(err)")
                self.rebuild()
                return
            }
            self.setBusy("已登录 \(id.name)，正在读飞书群和你的发言，识别岗位…")
            FDLarkRole.recognize { r in
                self.setBusy("")
                self.onToast?(r.ok ? "岗位识别完成，已写进画像" : r.message)
                self.rebuild()
            }
        }
    }

    @objc private func recognizeOnly() {
        guard FDLarkAccount.me().isLoggedIn else {
            onToast?("先登录飞书")
            return
        }
        setBusy("正在读飞书群和你的发言，识别岗位…")
        FDLarkRole.recognize { [weak self] r in
            self?.setBusy("")
            self?.onToast?(r.ok ? "岗位识别完成，已写进画像" : r.message)
            self?.rebuild()
        }
    }

    @objc private func saveManual() {
        var f: [String: String] = [:]
        for (k, c) in fieldControls { f[k] = c.stringValue }
        let note = FDLarkRole.saveManual(f)
        onToast?(note == nil ? "保存了，但知识库笔记没写进去（看日志）" : "已保存，画像笔记已更新")
    }

    @objc private func openProfileNote() {
        NSWorkspace.shared.open(FDProfile.noteURL)
    }

    // MARK: 待办

    private func buildTodos() {
        header("待办 ↔ 飞书多维表格「KuroCat 待办」")
        let last = FDLarkTodos.lastSync
        addText(last.isEmpty ? "还没同步过。" : "上次同步：\(FDLark.prettyTime(last))", 12, FDTheme.text)
        if !FDLarkTodos.lastSummary.isEmpty { addText(FDLarkTodos.lastSummary, 12, FDTheme.text2) }
        row([button("立即同步", #selector(syncTodos)),
             button("打开多维表格", #selector(openTodoBase))])
        row([smallLabel("自动同步"),
             popup([("关闭", 0), ("每 5 分钟", 5), ("每 15 分钟", 15), ("每 30 分钟", 30), ("每 60 分钟", 60)],
                   selected: FDLarkTodos.autoMinutes, #selector(todoAutoChanged))])

        // 豆包（办公模式）· 2026-12-16：数据通道 —— 默认无头浏览器，不再弹飞书授权窗
        header("数据通道")
        row([smallLabel("通道"),
             popup([("无头浏览器（不弹授权窗）", 0), ("lark-cli（会弹飞书授权窗）", 1)],
                   selected: FDLarkTodos.channel == .browser ? 0 : 1, #selector(todoChannelChanged))])
        if FDLarkTodos.channel == .browser {
            // 状态用缓存的：现去连浏览器会卡住设置窗口（最多能等十几秒）
            let st = browserStatus
            addText("状态：" + (st?.message ?? "点「测试连接」查看"), 12, (st?.loggedIn ?? false) ? FDTheme.text : FDTheme.warn)
            row([button("扫码登录飞书", #selector(browserLogin)),
                 button("测试连接", #selector(browserProbe)),
                 button("关闭浏览器", #selector(browserStop))])
            addText("猫在后台起一个看不见的 Chrome，用你飞书网页的登录态读写多维表格，不会再弹飞书授权窗。登录过期了点「扫码登录飞书」，用飞书 App 扫码。",
                    11, FDTheme.text3)
            if let img = qrImage {
                let v = NSImageView()
                v.image = img
                v.imageScaling = .scaleProportionallyUpOrDown
                v.translatesAutoresizingMaskIntoConstraints = false
                v.widthAnchor.constraint(equalToConstant: 212).isActive = true
                v.heightAnchor.constraint(equalToConstant: 212).isActive = true
                add(v)
            }
        } else {
            addText("lark-cli 通道：授权过期时会弹飞书登录窗口。", 11, FDTheme.text3)
        }

        header("规则")
        addText("· 推：本地没勾的待办写进多维表格，负责人是你，来源笔记和客户一起带上。")
        addText("· 拉：飞书里勾掉的，本地也勾掉；转办给别人的，猫不再提醒；飞书里直接加的，会出现在猫的待办里。")
        addText("· 两边靠「本地ID」对上号（来源 + 文本 + 笔记路径的哈希），改标题不会重复建。")

        let delegated = (FDLark.section("todo")["delegated"] as? [String: [String: Any]]) ?? [:]
        if !delegated.isEmpty {
            header("已转办（\(delegated.count)）")
            for (_, v) in delegated.sorted(by: { $0.key < $1.key }).prefix(12) {
                addText("· " + (v["name"] as? String ?? "未知"), 12, FDTheme.text2)
            }
        }
    }

    @objc private func syncTodos() {
        setBusy("正在同步待办…")
        FDLarkTodos.sync { [weak self] s in
            self?.setBusy("")
            self?.onToast?(s.ok ? "待办同步完成" : s.message)
            self?.rebuild()
        }
    }

    @objc private func openTodoBase() {
        if let u = URL(string: FDLarkTodos.baseURL) { NSWorkspace.shared.open(u) }
    }

    @objc private func todoAutoChanged(_ s: NSPopUpButton) {
        FDLarkTodos.autoMinutes = s.selectedTag()
        onToast?(s.selectedTag() == 0 ? "自动同步已关" : "自动同步：每 \(s.selectedTag()) 分钟")
    }

    // MARK: 数据通道（豆包（办公模式）· 2026-12-16）

    @objc private func todoChannelChanged(_ s: NSPopUpButton) {
        FDLarkTodos.channel = s.selectedTag() == 0 ? .browser : .cli
        qrImage = nil
        browserStatus = nil
        loginToken += 1
        onToast?(s.selectedTag() == 0 ? "数据通道：无头浏览器" : "数据通道：lark-cli")
        rebuild()
    }

    @objc private func browserLogin() {
        setBusy("正在打开飞书登录页…")
        loginToken += 1
        let token = loginToken
        FDLark.queue.async { [weak self] in
            let (png, err) = FDBrowserLark.loginQR()
            DispatchQueue.main.async {
                guard let self, token == self.loginToken else { return }
                guard let png, let img = NSImage(data: png) else {
                    self.qrImage = nil
                    self.setBusy("")
                    self.onToast?(err.isEmpty ? "没拿到二维码" : err)
                    self.rebuild()
                    return
                }
                self.qrImage = img
                self.setBusy("用飞书 App 扫码（二维码 2 分钟内有效）")
                self.rebuild()
                self.pollLogin(token: token, tries: 50)
            }
        }
    }

    /// 每 3 秒看一眼扫没扫上；扫上了就收起二维码
    private func pollLogin(token: Int, tries: Int) {
        guard token == loginToken, tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, token == self.loginToken else { return }
            FDLark.queue.async {
                let st = FDBrowserLark.status(probe: true)
                DispatchQueue.main.async {
                    guard token == self.loginToken else { return }
                    self.browserStatus = st
                    if st.loggedIn {
                        self.qrImage = nil
                        self.setBusy("")
                        self.onToast?("飞书网页登录成功")
                        self.rebuild()
                    } else if tries == 1 {
                        self.qrImage = nil
                        self.setBusy("")
                        self.onToast?("二维码过期了，再点一次「扫码登录飞书」")
                        self.rebuild()
                    } else {
                        self.pollLogin(token: token, tries: tries - 1)
                    }
                }
            }
        }
    }

    @objc private func browserProbe() {
        setBusy("正在连接飞书多维表格…")
        FDLark.queue.async { [weak self] in
            let st = FDBrowserLark.status(probe: true)
            var msg = st.message
            if st.loggedIn {
                let (rows, err) = FDBrowserLark.list()
                msg = err.map { "读多维表格失败：\($0)" } ?? "连上了：多维表格里有 \(rows.count) 条记录"
            }
            DispatchQueue.main.async {
                self?.browserStatus = st
                self?.setBusy("")
                self?.onToast?(msg)
                self?.rebuild()
            }
        }
    }

    @objc private func browserStop() {
        loginToken += 1
        FDLark.queue.async { [weak self] in
            FDBrowserLark.stop()
            DispatchQueue.main.async {
                self?.browserStatus = nil
                self?.qrImage = nil
                self?.setBusy("")
                self?.onToast?("无头浏览器已关闭")
                self?.rebuild()
            }
        }
    }

    // MARK: 吸收

    private func buildAbsorb() {
        absorbItems = FDLarkAbsorb.pending()
        let sel = FDLarkAbsorb.selectedChats

        header("主动吸收飞书消息")
        let last = FDLarkAbsorb.lastRun
        addText(last.isEmpty ? "还没扫描过。" : "上次扫描：\(FDLark.prettyTime(last))", 12, FDTheme.text)
        addText("范围：" + (sel.isEmpty ? "全部群（闲聊群已排除）" : "选中的 \(sel.count) 个群"), 12, FDTheme.text2)
        row([button("立即扫描", #selector(scanNow)),
             button("全部收进知识库", #selector(acceptAll)),
             button("选择要扫的群…", #selector(pickChats))])
        row([smallLabel("自动扫描"),
             popup([("关闭", 0), ("每 15 分钟", 15), ("每 30 分钟", 30), ("每 60 分钟", 60), ("每 120 分钟", 120)],
                   selected: FDLarkAbsorb.autoMinutes, #selector(absorbAutoChanged))])
        addText("扫到值得沉淀的消息会放进候选；点「收进知识库」才真正写进 00_收件箱/飞书吸收-<日期>.md。",
                11, FDTheme.text3)

        header("候选（\(absorbItems.count)）")
        if absorbItems.isEmpty {
            addText("没有候选。点「立即扫描」看看飞书群里最近有什么值得收的。", 12, FDTheme.text3)
            return
        }
        for (i, it) in absorbItems.enumerated() {
            addText(it.title, 12, FDTheme.text, bold: true)
            var meta = "\(it.chat) · \(it.sender) · \(FDLark.prettyTime(it.time))"
            if !it.kind.isEmpty { meta += " · \(it.kind)" }
            addText(meta, 11, FDTheme.text3)
            addText(it.summary)
            var views: [NSView] = [button("收进知识库", #selector(acceptOne), tag: i),
                                   button("忽略", #selector(ignoreOne), tag: i)]
            if !it.link.isEmpty { views.append(button("原消息", #selector(openMessage), tag: i)) }
            row(views)
            let sep = NSBox()
            sep.boxType = .separator
            sep.translatesAutoresizingMaskIntoConstraints = false
            sep.widthAnchor.constraint(equalToConstant: contentW).isActive = true
            add(sep)
        }
    }

    @objc private func scanNow() {
        setBusy("正在扫描飞书群消息…")
        FDLarkAbsorb.scan { [weak self] r in
            self?.setBusy("")
            self?.onToast?(r.message)
            self?.rebuild()
        }
    }

    @objc private func acceptAll() {
        let n = FDLarkAbsorb.acceptAll()
        onToast?(n == 0 ? "没有可收的候选" : "收进知识库 \(n) 条")
        rebuild()
    }

    @objc private func acceptOne(_ s: NSButton) {
        guard s.tag < absorbItems.count else { return }
        if let u = FDLarkAbsorb.accept(absorbItems[s.tag]) {
            onToast?("已收进知识库：\(u.lastPathComponent)")
        } else {
            onToast?("写知识库失败，看日志")
        }
        rebuild()
    }

    @objc private func ignoreOne(_ s: NSButton) {
        guard s.tag < absorbItems.count else { return }
        FDLarkAbsorb.ignore(absorbItems[s.tag])
        rebuild()
    }

    @objc private func openMessage(_ s: NSButton) {
        guard s.tag < absorbItems.count, let u = URL(string: absorbItems[s.tag].link) else { return }
        NSWorkspace.shared.open(u)
    }

    @objc private func absorbAutoChanged(_ s: NSPopUpButton) {
        FDLarkAbsorb.autoMinutes = s.selectedTag()
        onToast?(s.selectedTag() == 0 ? "自动扫描已关" : "自动扫描：每 \(s.selectedTag()) 分钟")
    }

    // MARK: 选群

    @objc private func pickChats() {
        setBusy("正在读取飞书群列表…")
        FDLark.queue.async { [weak self] in
            let chats = FDLark.chats()
            DispatchQueue.main.async {
                self?.setBusy("")
                self?.showChatPicker(chats)
            }
        }
    }

    private func showChatPicker(_ chats: [FDLark.Chat]) {
        guard let parent = window else { return }
        guard !chats.isEmpty else {
            onToast?("没有读到飞书群")
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 460),
                         styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = FDTheme.bg
        w.title = "选择要扫描的群"
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 460))

        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.drawsBackground = false
        sv.borderType = .noBorder
        sv.translatesAutoresizingMaskIntoConstraints = false
        let list = FlippedStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.distribution = .fill
        list.spacing = 6
        list.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        list.translatesAutoresizingMaskIntoConstraints = false
        sv.documentView = list

        let selected = Set(FDLarkAbsorb.selectedChats)
        pickerChats = chats
        pickerChecks = []
        let tip = NSTextField(wrappingLabelWithString: "一个都不勾 = 扫全部群。")
        tip.font = FDTheme.font(11)
        tip.textColor = FDTheme.text3
        list.addArrangedSubview(tip)
        for c in chats {
            let b = NSButton(checkboxWithTitle: c.name.isEmpty ? c.id : c.name, target: nil, action: nil)
            b.font = FDTheme.font(12)
            b.state = selected.contains(c.id) ? .on : .off
            b.lineBreakMode = .byTruncatingTail
            list.addArrangedSubview(b)
            pickerChecks.append(b)
        }

        let all = NSButton(title: "全选", target: self, action: #selector(pickerAll))
        let none = NSButton(title: "清空", target: self, action: #selector(pickerNone))
        let cancel = NSButton(title: "取消", target: self, action: #selector(pickerCancel))
        let done = NSButton(title: "完成", target: self, action: #selector(pickerDone))
        for b in [all, none, cancel, done] { b.font = FDTheme.font(12) }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        let bar = NSStackView(views: [all, none, spacer, cancel, done])
        bar.orientation = .horizontal
        bar.distribution = .fill
        bar.spacing = 8
        bar.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(sv)
        root.addSubview(bar)
        NSLayoutConstraint.activate([
            sv.topAnchor.constraint(equalTo: root.topAnchor),
            sv.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sv.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            sv.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -10),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            list.topAnchor.constraint(equalTo: sv.contentView.topAnchor),
            list.leadingAnchor.constraint(equalTo: sv.contentView.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: sv.contentView.trailingAnchor)
        ])
        w.contentView = root
        pickerWindow = w
        parent.beginSheet(w, completionHandler: nil)
    }

    @objc private func pickerAll() { pickerChecks.forEach { $0.state = .on } }
    @objc private func pickerNone() { pickerChecks.forEach { $0.state = .off } }

    @objc private func pickerCancel() { closePicker() }

    @objc private func pickerDone() {
        var ids: [String] = []
        for (i, b) in pickerChecks.enumerated() where b.state == .on && i < pickerChats.count {
            ids.append(pickerChats[i].id)
        }
        FDLarkAbsorb.setSelectedChats(ids)
        closePicker()
        onToast?(ids.isEmpty ? "扫描范围：全部群" : "扫描范围：\(ids.count) 个群")
        rebuild()
    }

    private func closePicker() {
        guard let w = pickerWindow, let parent = window else { return }
        parent.endSheet(w)
        pickerWindow = nil
        pickerChecks = []
        pickerChats = []
    }

    // MARK: FAQ

    private func buildFAQ() {
        let hist = FDLarkFAQ.history()
        header("定期反哺 FAQ")
        addText("把知识库里的「问题排查」笔记和最近收进来的飞书内容整理成问答，生成飞书云文档，每周一期。发布到公司知识库前请人工过一遍。")
        if let last = hist.last {
            addText("最新一期：\(last["title"] as? String ?? "")（\(last["count"] as? Int ?? 0) 条）", 12, FDTheme.text, bold: true)
            if let u = last["url"] as? String { addText(u, 11, FDTheme.text3) }
        } else {
            addText("还没生成过。", 12, FDTheme.text3)
        }
        row([button("立即生成并发布", #selector(genFAQ)),
             button("打开最新一期", #selector(openFAQ))])

        header("自动生成")
        row([checkbox("每周自动生成一期", on: FDLarkFAQ.enabled, #selector(faqAutoToggled))])
        let days = [("周一", 2), ("周二", 3), ("周三", 4), ("周四", 5), ("周五", 6), ("周六", 7), ("周日", 1)]
        let hours = (8...22).map { ("\($0):00", $0) }
        row([smallLabel("星期"), popup(days, selected: FDLarkFAQ.weekday, #selector(faqDayChanged)),
             smallLabel("时间"), popup(hours, selected: FDLarkFAQ.hour, #selector(faqHourChanged))])
        row([checkbox("生成后发一条飞书消息给我自己", on: FDLarkFAQ.notifySelf, #selector(faqSelfToggled))])
        fieldRow("通知群（可选）", "notify_chat_id", FDLarkFAQ.notifyChatID)
        addText("通知群填飞书群的 chat_id（oc_ 开头）；留空就只发给自己。", 11, FDTheme.text3)
        row([button("保存通知设置", #selector(saveFAQNotify))])
    }

    @objc private func genFAQ() {
        setBusy("正在整理知识库并生成飞书文档…")
        FDLarkFAQ.generate { [weak self] r in
            self?.setBusy("")
            self?.onToast?(r.message)
            self?.rebuild()
        }
    }

    @objc private func openFAQ() {
        guard let u = FDLarkFAQ.history().last?["url"] as? String, let url = URL(string: u) else {
            onToast?("还没有生成过")
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func faqAutoToggled(_ s: NSButton) {
        FDLarkFAQ.enabled = s.state == .on
        onToast?(s.state == .on ? "每周自动生成已开" : "每周自动生成已关")
    }

    @objc private func faqDayChanged(_ s: NSPopUpButton) { FDLarkFAQ.weekday = s.selectedTag() }
    @objc private func faqHourChanged(_ s: NSPopUpButton) { FDLarkFAQ.hour = s.selectedTag() }
    @objc private func faqSelfToggled(_ s: NSButton) { FDLarkFAQ.notifySelf = s.state == .on }

    @objc private func saveFAQNotify() {
        FDLarkFAQ.notifyChatID = fieldControls["notify_chat_id"]?.stringValue ?? ""
        onToast?("通知设置已保存")
    }
}
