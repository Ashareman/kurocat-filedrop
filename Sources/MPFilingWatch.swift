//
//  MPFilingWatch.swift
//  思维宫殿「归位」页顶上的监视目录设置：选一个目录，往里面存文件就自动走归位判定链
//
//  豆包（办公模式）· 2026-12-17：按用户要求把「指定目录自动归位」的设置从设置页挪到归位页 ——
//  设置页只留一行指引。开关 / 选目录 / 清除 / 立即扫描 / 重认全部的行为和设置页原来的一致。
//

import AppKit

/// 宫殿皮肤的开关（液态玻璃用强调色轨道，DawnUI 用它的轨道色）
final class MPFilingSwitch: NSControl {
    var isOn: Bool = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        isOn.toggle()
        if let action { NSApp.sendAction(action, to: target, from: self) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let track = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: track, xRadius: track.height * 0.5, yRadius: track.height * 0.5)
        if MPDawn.on {
            (isOn ? MPDawn.trackOn : MPDawn.trackOff).setFill()
        } else {
            (isOn ? MPG.accent : MPG.well).setFill()
        }
        path.fill()
        if !isOn && !MPDawn.on {
            MPG.hair.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        let d = bounds.height - 4
        let kx = isOn ? (bounds.width - d - 2) : 2
        let knob = NSBezierPath(ovalIn: NSRect(x: kx, y: 2, width: d, height: d))
        if MPDawn.on {
            (isOn ? MPDawn.knobOn : MPDawn.knobOff).setFill()
        } else {
            NSColor.white.setFill()
        }
        knob.fill()
    }
}

/// 归位页顶上的一条：监视目录开关 + 目录 + 立即扫描 / 重认全部
final class MPFilingWatchView: NSView {
    static let height: CGFloat = 78

    /// 设置变了（开关 / 换目录 / 扫描 / 重认）：让外面把统计和流水重读一遍
    var onChanged: (() -> Void)?

    private let wf = FDWatchFolder.shared
    private var observer: NSObjectProtocol?
    private var titleLabel: NSTextField?
    private var statusLabel: NSTextField?
    private var pathLabel: NSTextField?
    private var sw: MPFilingSwitch?
    private var chooseBtn: MPTapButton?
    private var clearBtn: MPTapButton?
    private var scanBtn: MPTapButton?
    private var reallBtn: MPTapButton?

    private static let row1Y: CGFloat = 14
    private static let row2Y: CGFloat = 40
    private static let pad: CGFloat = 22

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
        observer = NotificationCenter.default.addObserver(forName: .fdWatchChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("MPFilingWatchView 不支持 xib") }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: 搭界面

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = MPG.font(size, weight)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    private func button(_ title: String, width: CGFloat, tap: @escaping () -> Void) -> MPTapButton {
        let b = MPTapButton(title: title)
        b.onTap = tap
        b.frame = NSRect(x: 0, y: Self.row2Y, width: width, height: 24)
        return b
    }

    private func build() {
        let title = label("监视目录 · 存进去就自动归位", size: 12.5, weight: .semibold, color: MPG.text)
        addSubview(title); titleLabel = title

        let status = label("", size: 11.5, weight: .regular, color: MPG.text2)
        addSubview(status); statusLabel = status

        let path = label("", size: 12, weight: .regular, color: MPG.text2)
        path.lineBreakMode = .byTruncatingMiddle
        addSubview(path); pathLabel = path

        let s = MPFilingSwitch(frame: NSRect(x: 0, y: Self.row1Y + 1, width: 36, height: 20))
        s.target = self
        s.action = #selector(switchChanged(_:))
        addSubview(s); sw = s

        let choose = button("选择…", width: 60) { [weak self] in
            guard let self else { return }
            self.pick(turnOn: self.wf.isEnabled)
        }
        addSubview(choose); chooseBtn = choose

        let clear = button("清除", width: 50) { [weak self] in
            self?.apply(path: nil, enabled: false)
        }
        addSubview(clear); clearBtn = clear

        let scan = button("立即扫描", width: 72) { [weak self] in
            guard let self else { return }
            self.wf.scanNow()
            self.refresh()
            self.onChanged?()
        }
        addSubview(scan); scanBtn = scan

        let reall = button("重认全部", width: 72) { [weak self] in
            guard let self else { return }
            self.wf.recognizeAll()
            self.refresh()
            self.onChanged?()
        }
        addSubview(reall); reallBtn = reall
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let pad = Self.pad
        let swW: CGFloat = 36
        sw?.frame = NSRect(x: w - pad - swW, y: Self.row1Y + 1, width: swW, height: 20)

        if let t = titleLabel {
            t.sizeToFit()
            t.frame.origin = NSPoint(x: pad, y: Self.row1Y)
            let sx = t.frame.maxX + 12
            statusLabel?.frame = NSRect(x: sx, y: Self.row1Y + 2,
                                        width: max(0, (w - pad - swW - 12) - sx), height: 18)
        }

        var x = w - pad
        for b in [reallBtn, scanBtn, clearBtn, chooseBtn] {
            guard let b else { continue }
            let bw = b.frame.width
            x -= bw
            b.frame = NSRect(x: x, y: Self.row2Y, width: bw, height: 24)
            x -= 6
        }
        pathLabel?.frame = NSRect(x: pad, y: Self.row2Y + 3, width: max(0, x - pad), height: 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let cr = NSRect(x: 8, y: 6, width: max(w - 16, 40), height: bounds.height - 12)
        if MPDawn.on {
            MPDawn.tile(cr, radius: 12)
        } else {
            let card = NSBezierPath(roundedRect: cr, xRadius: 14, yRadius: 14)
            MPG.card.setFill(); card.fill()
            MPG.hair.setStroke(); card.lineWidth = 1; card.stroke()
        }
    }

    // MARK: 状态

    /// 把监视目录现在的状态画到这条上（开关、目录、状态行、哪些按钮能点）
    func refresh() {
        let dir = wf.dir
        let on = wf.isEnabled && dir != nil
        sw?.isOn = on
        if let dir {
            pathLabel?.stringValue = (dir.path as NSString).abbreviatingWithTildeInPath
            pathLabel?.textColor = MPG.text
            pathLabel?.toolTip = dir.path
        } else if wf.path.isEmpty {
            pathLabel?.stringValue = "还没选目录"
            pathLabel?.textColor = MPG.text3
            pathLabel?.toolTip = nil
        } else {
            pathLabel?.stringValue = "目录不见了：" + (wf.path as NSString).abbreviatingWithTildeInPath
            pathLabel?.textColor = MPG.red
            pathLabel?.toolTip = wf.path
        }
        statusLabel?.stringValue = wf.statusLine(FDArchiveLog.stats())
        statusLabel?.textColor = (wf.isEnabled && dir == nil) ? MPG.red : MPG.text2
        clearBtn?.alphaValue = wf.path.isEmpty ? 0.45 : 1
        scanBtn?.alphaValue = on ? 1 : 0.45
        reallBtn?.alphaValue = on ? 1 : 0.45
        needsDisplay = true
    }

    // MARK: 动作

    @objc private func switchChanged(_ sender: MPFilingSwitch) {
        if sender.isOn, wf.dir == nil {
            // 还没选目录：先选，选完自动打开
            sender.isOn = false
            pick(turnOn: true)
            return
        }
        apply(path: wf.path.isEmpty ? nil : wf.path, enabled: sender.isOn)
    }

    /// 选目录面板回来 / 自检：把设置落到监视目录上
    private func apply(path: String?, enabled: Bool) {
        wf.configure(path: path, enabled: enabled)
        refresh()
        onChanged?()
    }

    private func pick(turnOn: Bool) {
        guard let win = window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "就这个目录"
        panel.message = "把文件存进这个目录，猫会自动识别并归档"
        panel.beginSheetModal(for: win) { [weak self] resp in
            guard let self else { return }
            if resp == .OK, let u = panel.url {
                self.apply(path: u.path, enabled: turnOn || self.wf.isEnabled)
            } else {
                self.refresh()
            }
        }
    }

    // MARK: 自检用

    var debugIsOn: Bool { sw?.isOn ?? false }
    var debugPathText: String { pathLabel?.stringValue ?? "" }
    var debugStatusText: String { statusLabel?.stringValue ?? "" }
    var debugButtonTitles: [String] { [chooseBtn, clearBtn, scanBtn, reallBtn].compactMap { $0?.title } }

    /// 自检：相当于在选目录面板里选了一个目录
    func debugApply(path: String?, enabled: Bool) { apply(path: path, enabled: enabled) }
    /// 自检：相当于点了开关（没选目录时不会弹面板，直接按现在的目录开 / 关）
    func debugToggle(_ on: Bool) {
        if on, wf.dir == nil { return }
        apply(path: wf.path.isEmpty ? nil : wf.path, enabled: on)
    }
    /// 自检：点「立即扫描」/「重认全部」
    func debugTap(_ which: String) {
        if which == "scan" { scanBtn?.onTap?() }
        if which == "reall" { reallBtn?.onTap?() }
        if which == "clear" { clearBtn?.onTap?() }
    }
}

// MARK: - 离线自检（豆包（办公模式）· 2026-12-17）

/// 归位页监视目录这条的离线自检：临时状态 + 临时目录（`FILEDROP_STATE` / `FILEDROP_ARCHIVE_FILE`），不动真实数据
enum MPFilingWatchSelfTest {
    private static var passed = 0
    private static var failed = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok {
            passed += 1
            print("  ✓ \(name)")
        } else {
            failed += 1
            print("  ✗ \(name)\(detail.isEmpty ? "" : " — " + detail)")
        }
    }

    /// 护栏：没指向临时状态 / 临时流水就直接拒绝运行
    static func guardSandbox() {
        let env = ProcessInfo.processInfo.environment
        var why: [String] = []
        if let s = env["FILEDROP_STATE"], !s.isEmpty {
            let p = (s as NSString).resolvingSymlinksInPath
            let real = ((NSHomeDirectory() + "/.filedrop") as NSString).resolvingSymlinksInPath
            if p == real || p.hasPrefix(real + "/") { why.append("FILEDROP_STATE 指着真实状态目录（\(p)）") }
        } else {
            why.append("缺少 FILEDROP_STATE")
        }
        if let f = env["FILEDROP_ARCHIVE_FILE"], !f.isEmpty {
            let d = ((f as NSString).deletingLastPathComponent as NSString).resolvingSymlinksInPath
            let real = ((NSHomeDirectory() + "/.filedrop") as NSString).resolvingSymlinksInPath
            if d == real || d.hasPrefix(real + "/") { why.append("FILEDROP_ARCHIVE_FILE 还是真实流水（\(f)）") }
        } else {
            why.append("缺少 FILEDROP_ARCHIVE_FILE")
        }
        guard why.isEmpty else {
            FileHandle.standardError.write(Data("""
            拒绝运行 --filing-watch-test：\(why.joined(separator: "；"))。
            这项自检会改监视目录配置（watch.json / watch-seen.json）并往归档流水里写测试记录，必须先指向临时目录（放家目录下，别放 /tmp）：
              D=$(mktemp -d "$HOME/.kc_test.XXXXXX"); mkdir -p "$D/state" "$D/vault" "$D/shots"
              FILEDROP_STATE="$D/state" FILEDROP_ARCHIVE_FILE="$D/state/archive.jsonl" \\
              KuroCat --filing-watch-test "$D/shots"
            """.utf8))
            exit(2)
        }
    }

    static func run(shots: String) -> Bool {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".kc_filingwatch.\(UUID().uuidString.prefix(8))")
        let watch = root.appendingPathComponent("猫猫收件")
        try? fm.createDirectory(at: watch, withIntermediateDirectories: true)
        try? fm.createDirectory(at: URL(fileURLWithPath: shots), withIntermediateDirectories: true)

        // 流水里放三条监视目录送进来的记录（自动 2 · 你选的 1）
        for (name, src) in [("周报_2026-12-07.md", "规则"), ("SC999_功耗测试报告.pdf", "规则"), ("随手记.txt", "手动")] {
            var c = FDChain()
            c.via = FDWatchFolder.viaName
            c.decided = src
            FDArchiveLog.append(FDArchiveRecord(file: name, from: name, to: "公司资料/周报与汇报",
                                                fullPath: watch.appendingPathComponent(name).path,
                                                source: src, confidence: "", time: Date(), chain: c))
        }

        let w = FDWatchFolder.shared
        w.resetForTest()
        w.handler = { _ in }          // 自检里不真的送给归档管线
        w.toast = { _ in }
        defer {
            w.handler = { FDController.shared.commitToTop($0, via: FDWatchFolder.viaName) }
            w.toast = nil
            w.resetForTest()
            try? fm.removeItem(at: root)
        }

        let v = MPFilingWatchView(frame: NSRect(x: 0, y: 0, width: 832, height: MPFilingWatchView.height))
        var changed = 0
        v.onChanged = { changed += 1 }

        check("四个按钮都在：选择… / 清除 / 立即扫描 / 重认全部",
              v.debugButtonTitles == ["选择…", "清除", "立即扫描", "重认全部"], v.debugButtonTitles.joined(separator: " / "))
        check("初始：开关关着、还没选目录", !v.debugIsOn && v.debugPathText == "还没选目录", v.debugPathText)
        check("初始：状态行提示先选目录", v.debugStatusText == "关着 · 先选一个目录", v.debugStatusText)

        // 选目录并打开（相当于在面板里选了目录）
        v.debugApply(path: watch.path, enabled: true)
        check("选完目录自动打开", v.debugIsOn && w.isEnabled, "on=\(v.debugIsOn) enabled=\(w.isEnabled)")
        check("目录显示成缩写路径", v.debugPathText.hasSuffix("猫猫收件") && v.debugPathText.hasPrefix("~/"),
              v.debugPathText)
        check("状态行报已归档 3（自动 2 · 你选的 1）",
              v.debugStatusText.contains("已归档 3") && v.debugStatusText.contains("自动 2") && v.debugStatusText.contains("你选的 1"),
              v.debugStatusText)
        check("配置写盘：开关和路径",
              (try? Data(contentsOf: FDWatchFolder.configFile)).flatMap { try? JSONDecoder().decode(FDWatchFolder.Config.self, from: $0) }
                .map { $0.enabled && $0.path == watch.path } == true)
        check("设置变了会通知外面（重读统计和流水）", changed == 1, "changed=\(changed)")

        // 关掉开关：目录留着
        v.debugToggle(false)
        check("关掉开关：目录还在、状态行说关着", !v.debugIsOn && v.debugStatusText == "关着"
              && v.debugPathText.hasSuffix("猫猫收件"), "\(v.debugStatusText) / \(v.debugPathText)")
        check("关掉后配置写盘", w.isEnabled == false && w.path == watch.path)

        // 再打开
        v.debugToggle(true)
        check("再打开", v.debugIsOn && w.isEnabled)

        // 立即扫描 / 重认全部 不会崩，且目录里现有的文件先记成基线
        v.debugTap("scan")
        v.debugTap("reall")
        check("立即扫描 / 重认全部 不出错", changed == 5, "changed=\(changed)")

        // 目录不见了
        try? fm.removeItem(at: watch)
        v.refresh()
        check("目录不见了：开关显示关、路径标红提示", !v.debugIsOn && v.debugPathText.hasPrefix("目录不见了："),
              v.debugPathText)
        check("目录不见了：状态行说明", v.debugStatusText.hasPrefix("目录不见了："), v.debugStatusText)

        // 清除
        v.debugTap("clear")
        check("清除：回到「还没选目录」", v.debugPathText == "还没选目录" && !w.isEnabled, v.debugPathText)

        // 离屏截图：开着 + 目录在的样子
        try? fm.createDirectory(at: watch, withIntermediateDirectories: true)
        v.debugApply(path: watch.path, enabled: true)
        v.layoutSubtreeIfNeeded()
        if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                let p = URL(fileURLWithPath: shots).appendingPathComponent("filing-watch.png")
                try? d.write(to: p)
                print("  截图 → \(p.path)")
            }
        }
        check("离屏渲染不崩", v.bounds.height == MPFilingWatchView.height)

        print("归位页监视目录自检：\(passed) 项通过，\(failed) 项失败")
        return failed == 0
    }
}
