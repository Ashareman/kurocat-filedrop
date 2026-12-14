//  AISkillWindow.swift
//  KuroCat FileDrop
//
//  豆包（办公模式）· 2026-12-14：AI 技能编辑窗口。
//  每个用到模型的功能都有一份「操作规范」，这里可以看、改、锁、回退，
//  也可以让模型按记住的纠正重新整理。规范只管软规则；输出格式、候选清单这类硬约束留在代码里。

import AppKit

final class AISkillWindowController: NSWindowController, NSWindowDelegate {

    private let id: String
    private let spec: FDAISkillSpec

    private var rootView: FlippedView!
    private var textView: NSTextView!
    private var feedbackView: NSTextView!
    private var statusLbl: NSTextField!
    private var lockSwitch: KuroSwitchControl!
    private var optimizeBtn: KuroThemedButton!

    /// 文本框里现在装的是哪一版（已去掉首尾空白）
    private var loadedText = ""
    private var pollTimer: Timer?

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    init(id: String) {
        self.id = id
        self.spec = FDAISkills.spec(id)
            ?? FDAISkillSpec(id: id, title: id, place: "", purpose: "", input: "", output: "",
                             builtin: "", mustKeep: [])
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 600),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.backgroundColor = KuroUITheme.windowBg
        super.init(window: win)
        win.delegate = self
        win.center()
        // 先把内容填好再挂到窗口上：文本视图进了窗口之后再设文字，滚动位置会跟着插入点跑
        build()
        load()
        win.contentView = rootView
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit { pollTimer?.invalidate() }

    func windowWillClose(_ notification: Notification) {
        pollTimer?.invalidate()
        pollTimer = nil
        window?.contentView = nil
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    // MARK: 搭界面

    private func build() {
        guard let window else { return }
        let W: CGFloat = 600
        let H: CGFloat = 600
        let pad: CGFloat = 20
        let innerW = W - pad * 2
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: H))

        let title = NSTextField(labelWithString: spec.title)
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.textColor = KuroUITheme.ink
        title.frame = NSRect(x: pad, y: 12, width: innerW - 90, height: 22)
        root.addSubview(title)

        let place = NSTextField(labelWithString: spec.place)
        place.font = .systemFont(ofSize: 11.5)
        place.textColor = KuroUITheme.secondaryInk
        place.lineBreakMode = .byTruncatingTail
        place.frame = NSRect(x: pad, y: 36, width: innerW - 90, height: 15)
        root.addSubview(place)

        root.addSubview(KuroBadgePillView(
            frame: NSRect(x: W - pad - 92, y: 14, width: 92, height: 20),
            text: spec.id,
            bg: KuroUITheme.surfaceMuted,
            fg: KuroUITheme.secondaryInk
        ))

        let purpose = NSTextField(wrappingLabelWithString: spec.purpose)
        purpose.font = .systemFont(ofSize: 12.5)
        purpose.textColor = KuroUITheme.ink
        purpose.preferredMaxLayoutWidth = innerW
        purpose.frame = NSRect(x: pad, y: 56, width: innerW, height: 34)
        root.addSubview(purpose)

        let io = NSTextField(wrappingLabelWithString: L("输入：\(spec.input)\n输出：\(spec.output)",
                                                        "Input: \(spec.input)\nOutput: \(spec.output)",
                                                        "Вход: \(spec.input)\nВыход: \(spec.output)"))
        io.font = .systemFont(ofSize: 11.5)
        io.textColor = KuroUITheme.secondaryInk
        io.preferredMaxLayoutWidth = innerW
        io.frame = NSRect(x: pad, y: 92, width: innerW, height: 48)
        root.addSubview(io)

        func header(_ s: String, y: CGFloat) {
            let l = NSTextField(labelWithString: s)
            l.font = .systemFont(ofSize: 12, weight: .medium)
            l.textColor = KuroUITheme.ink
            l.frame = NSRect(x: pad, y: y, width: innerW, height: 16)
            root.addSubview(l)
        }

        header(L("操作规范（会原样拼进发给模型的话）", "Rules (sent to the model as-is)",
                 "Правила (отправляются модели как есть)"), y: 144)
        let rulesBox = makeTextBox(NSRect(x: pad, y: 164, width: innerW, height: 188), editable: true)
        textView = rulesBox.1
        root.addSubview(rulesBox.0)

        header(L("你纠正过的例子（最近 8 条，最近 3 条会一起发给模型）",
                 "Your corrections (last 8; the latest 3 are sent with the rules)",
                 "Ваши исправления (последние 8; последние 3 отправляются с правилами)"), y: 358)
        let fbBox = makeTextBox(NSRect(x: pad, y: 378, width: innerW, height: 92), editable: false)
        feedbackView = fbBox.1
        root.addSubview(fbBox.0)

        // 锁定 + 状态
        let lockLbl = NSTextField(labelWithString: L("锁定（自动优化不再动它）", "Lock (auto-optimize won't touch it)",
                                                     "Блокировка (автооптимизация не тронет)"))
        lockLbl.font = .systemFont(ofSize: 12)
        lockLbl.textColor = KuroUITheme.ink
        lockLbl.frame = NSRect(x: pad, y: 477, width: 170, height: 17)
        root.addSubview(lockLbl)
        lockSwitch = KuroSwitchControl(isOn: false, target: self, action: #selector(onToggleLock))
        lockSwitch.frame = NSRect(x: pad + 176, y: 474, width: 36, height: 20)
        root.addSubview(lockSwitch)

        statusLbl = NSTextField(labelWithString: "")
        statusLbl.font = .systemFont(ofSize: 11.5)
        statusLbl.textColor = KuroUITheme.secondaryInk
        statusLbl.lineBreakMode = .byTruncatingTail
        statusLbl.frame = NSRect(x: pad + 224, y: 477, width: innerW - 224, height: 16)
        root.addSubview(statusLbl)

        func btn(_ t: String, _ variant: KuroThemedButton.Variant, _ action: Selector, x: CGFloat, y: CGFloat, w: CGFloat) -> KuroThemedButton {
            let b = KuroThemedButton(title: t, target: self, action: action)
            b.isBordered = false
            b.variant = variant
            b.fontSize = 12
            b.frame = NSRect(x: x, y: y, width: w, height: 28)
            root.addSubview(b)
            return b
        }

        _ = btn(L("恢复内置", "Restore Built-in", "Встроенные"), .secondary, #selector(onTapRestore), x: pad, y: 500, w: 78)
        _ = btn(L("回退上一版", "Previous Version", "Предыдущая"), .secondary, #selector(onTapRollback), x: pad + 86, y: 500, w: 92)
        _ = btn(L("清空纠正样例", "Clear Corrections", "Очистить исправления"), .secondary, #selector(onTapClearFeedback), x: pad + 186, y: 500, w: 108)

        optimizeBtn = btn(L("✨ 让 AI 按纠正优化", "✨ Optimize with AI", "✨ Оптимизировать с ИИ"),
                          .secondary, #selector(onTapOptimize), x: pad, y: 534, w: 168)
        _ = btn(L("保存（记为手动改）", "Save (as manual edit)", "Сохранить (ручная правка)"),
                .primary, #selector(onTapSave), x: pad + 176, y: 534, w: 168)
        _ = btn(L("关闭", "Close", "Закрыть"), .secondary, #selector(onTapClose), x: W - pad - 70, y: 534, w: 70)

        rootView = root
    }

    private func makeTextBox(_ frame: NSRect, editable: Bool) -> (NSView, NSTextView) {
        let box = SkillBoxView(frame: frame)
        let scroll = NSScrollView(frame: NSRect(x: 1, y: 1, width: frame.width - 2, height: frame.height - 2))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: scroll.frame.width, height: scroll.frame.height))
        tv.isEditable = editable
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.font = .systemFont(ofSize: 12.5)
        tv.textColor = KuroUITheme.ink
        tv.insertionPointColor = KuroUITheme.ink
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        scroll.documentView = tv
        box.addSubview(scroll)
        return (box, tv)
    }

    // MARK: 读盘

    private func currentText() -> String {
        (FDAISkills.skill(id)?.text ?? spec.builtin).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func load() {
        let s = FDAISkills.skill(id)
        let t = currentText()
        textView.string = t
        textView.scrollToBeginningOfDocument(nil)
        loadedText = t
        lockSwitch.isOn = s?.locked ?? false
        refreshFeedback()
        describeCurrent()
    }

    private func describeCurrent() {
        guard let s = FDAISkills.skill(id) else {
            setStatus(L("还没建档", "Not created yet", "Ещё не создано"))
            return
        }
        var parts = ["v\(s.version) · \(FDAISkills.originLabel(s.origin))"]
        if s.locked { parts.append(L("已锁定", "locked", "заблокировано")) }
        if !s.enabled { parts.append(L("已停用", "disabled", "отключено")) }
        parts.append(L("纠正 \(s.stats.corrections)", "\(s.stats.corrections) corrections", "исправлений: \(s.stats.corrections)"))
        parts.append(L("调用 \(s.stats.calls)", "\(s.stats.calls) calls", "вызовов: \(s.stats.calls)"))
        setStatus(parts.joined(separator: " · "))
    }

    private func setStatus(_ s: String) {
        statusLbl.stringValue = s
        statusLbl.toolTip = s
    }

    private static func shortTime(_ iso: String) -> String {
        guard let d = ISO8601DateFormatter().date(from: iso) else { return String(iso.prefix(10)) }
        return timeFmt.string(from: d)
    }

    private func refreshFeedback() {
        let items = (FDAISkills.skill(id)?.feedback ?? []).suffix(8)
        if items.isEmpty {
            feedbackView.string = L("还没有纠正。你在应用里改掉模型的结果（线索改名、文件归宿、忽略吸收条目、岗位画像）会自动记到这里。",
                                    "No corrections yet. Changing the model's result in the app (thread name, file destination, ignored absorbed item, role profile) is recorded here.",
                                    "Исправлений пока нет. Здесь записывается, когда вы меняете результат модели в приложении.")
            return
        }
        feedbackView.string = items.reversed().map { f in
            if f.kind == "correction" {
                return "[\(Self.shortTime(f.at))] 输入「\(f.input)」\n    模型给的是「\(f.ai)」→ 你要的是「\(f.user)」"
            }
            return "[\(Self.shortTime(f.at))] 没成：输入「\(f.input)」→ 输出「\(f.ai)」（\(f.why)）"
        }.joined(separator: "\n")
    }

    // MARK: 动作

    @objc private func onTapSave() {
        let t = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else {
            setStatus(L("规范不能为空", "Rules cannot be empty", "Правила не могут быть пустыми"))
            return
        }
        guard t.count <= 2000 else {
            setStatus(L("太长了（\(t.count) 字），压到 2000 字以内", "Too long (\(t.count) chars); keep it under 2000",
                       "Слишком длинно (\(t.count) символов); до 2000"))
            return
        }
        if t == loadedText {
            setStatus(L("没改过，不用存", "No changes", "Без изменений"))
            return
        }
        guard FDAISkills.saveUser(id, text: t) else {
            setStatus(L("没存上", "Save failed", "Не сохранено"))
            return
        }
        let s = FDAISkills.skill(id)
        loadedText = t
        lockSwitch.isOn = s?.locked ?? true
        setStatus(L("已保存 v\(s?.version ?? 0)：记为「你改过」并锁定，自动优化不再动它",
                    "Saved v\(s?.version ?? 0): marked as manual edit and locked",
                    "Сохранено v\(s?.version ?? 0): ручная правка, заблокировано"))
    }

    @objc private func onTapRestore() {
        _ = FDAISkills.restoreBuiltin(id)
        load()
        setStatus(L("已恢复内置规则，并解除锁定", "Built-in rules restored and unlocked",
                    "Встроенные правила восстановлены, блокировка снята"))
    }

    @objc private func onTapRollback() {
        guard FDAISkills.rollback(id) else {
            setStatus(L("没有上一版可回退", "No previous version", "Нет предыдущей версии"))
            return
        }
        load()
        setStatus(L("已切到上一版；再按一次会切回来", "Switched to the previous version; press again to switch back",
                    "Переключено на предыдущую версию; ещё раз — вернуть"))
    }

    @objc private func onTapClearFeedback() {
        FDAISkills.clearFeedback(id)
        refreshFeedback()
        setStatus(L("纠正样例已清空", "Corrections cleared", "Исправления очищены"))
    }

    @objc private func onToggleLock() {
        FDAISkills.setLocked(id, lockSwitch.isOn)
        setStatus(lockSwitch.isOn
            ? L("已锁定：自动优化不再动它", "Locked: auto-optimize won't touch it", "Заблокировано")
            : L("已解锁：攒够纠正会自动优化", "Unlocked: auto-optimize when enough corrections",
                "Разблокировано: автооптимизация при накоплении исправлений"))
    }

    @objc private func onTapClose() {
        window?.close()
    }

    @objc private func onTapOptimize() {
        guard !FDAISkills.busy() else {
            setStatus(L("模型还在忙别的，等它跑完再试", "The model is busy; try again when it finishes",
                        "Модель занята; попробуйте позже"))
            return
        }
        guard FDAISkills.modelReady() else {
            setStatus(L("还没配好模型（~/.filedrop/llm.json）", "Model not configured (~/.filedrop/llm.json)",
                        "Модель не настроена (~/.filedrop/llm.json)"))
            return
        }
        let before = currentText()
        guard FDAISkills.optimize(id, manual: true) else {
            setStatus(L("这份规范是空的，或正在优化", "Rules are empty or already optimizing",
                        "Правила пусты или уже оптимизируются"))
            return
        }
        optimizeBtn.isEnabled = false
        setStatus(L("正在让模型按纠正重新整理…", "Asking the model to rewrite the rules from your corrections…",
                    "Модель переписывает правила по вашим исправлениям…"))
        let t0 = Date()
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            guard let self else { return }
            if FDAISkills.busy(), Date().timeIntervalSince(t0) < 90 { return }
            self.pollTimer?.invalidate()
            self.pollTimer = nil
            self.optimizeBtn.isEnabled = true
            let s = FDAISkills.skill(self.id)
            let now = self.currentText()
            let dirty = self.textView.string.trimmingCharacters(in: .whitespacesAndNewlines) != self.loadedText
            if now != before, !dirty {
                self.textView.string = now
                self.loadedText = now
            }
            self.lockSwitch.isOn = s?.locked ?? false
            self.refreshFeedback()
            if now != before {
                self.setStatus(L("已按纠正更新为 v\(s?.version ?? 0)（AI 优化）",
                                "Updated to v\(s?.version ?? 0) from your corrections (AI)",
                                "Обновлено до v\(s?.version ?? 0) по исправлениям (ИИ)"))
            } else {
                self.setStatus(L("模型没给出更好的版本（或没通过校验），已保持原样",
                                "The model gave no better version (or it failed validation); kept as is",
                                "Модель не дала лучшей версии; оставлено как есть"))
            }
        }
    }
}

// MARK: - 离屏截图自检（只看界面，不弹真窗口）

enum AISkillUIShot {
    static func run(prefix: String) -> Bool {
        // 先放一点样例数据，截出来才看得出真实样子
        let id = FDAISkillID.filingClassify
        guard let spec = FDAISkills.spec(id) else { return false }
        _ = FDAISkills.save(id, text: spec.builtin, origin: "builtin")
        FDAISkills.noteCorrection(id, input: "SC999_功耗测试报告_v2.pdf",
                                  ai: "公司资料/技术文档", user: "客户资料/SC999")
        FDAISkills.noteCorrection(id, input: "BBPOS_联调脚本.zip",
                                  ai: "学习资料/工具", user: "客户资料/BBPOS")
        FDAISkills.noteCorrection(id, input: "光感sensor日志_1208.log",
                                  ai: "个人隐私资料/其他", user: "客户资料/某客户")
        FDAISkills.noteCall(id, ok: true)
        FDAISkills.noteCall(id, ok: true)
        FDAISkills.noteCall(id, ok: false)

        let settings = SettingsWindowController()
        settings.activeTab = 3
        settings.rebuildUI()
        guard let tab = settings.window?.contentView else { return false }
        // 脱离窗口再画：不可见窗口里的 NSTextView 走 cacheDisplay 会错位
        settings.window?.contentView = nil
        var ok = save(tab, "\(prefix)-tab.png")
        let edit = AISkillWindowController(id: id)
        guard let ev = edit.window?.contentView else { return false }
        edit.window?.contentView = nil
        ok = save(ev, "\(prefix)-edit.png") && ok
        return ok
    }

    private static func save(_ v: NSView, _ path: String) -> Bool {
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let d = rep.representation(using: .png, properties: [:]) else { return false }
        let ok = (try? d.write(to: URL(fileURLWithPath: path))) != nil
        print(ok ? "PASS  截图 → \(path)" : "FAIL  截图失败 \(path)")
        return ok
    }
}

/// 文本框的底板：不翻转（滚动视图放在不翻转的容器里是 AppKit 的常规摆法）
final class SkillBoxView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        KuroUITheme.cardBg.setFill()
        path.fill()
        KuroUITheme.border.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}
