//
//  FDClip.swift
//  复制了东西 → 猫头冒💡 → 一键收进知识库 / 存成待办。
//

import AppKit
import CryptoKit

// MARK: - 剪贴板监视

final class FDClipWatcher {
    static let shared = FDClipWatcher()

    private var timer: Timer?
    private var lastCount = NSPasteboard.general.changeCount
    private var lastShownText = ""
    private var lastShownAt = Date.distantPast
    private var pausedUntil = Date.distantPast

    var onClip: ((String) -> Void)?
    var isBubbleVisible: (() -> Bool)?
    var isEnabled: (() -> Bool)?

    var enabled = true

    func start() {
        timer?.invalidate()
        lastCount = NSPasteboard.general.changeCount
        let t = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        FD.log("剪贴板监听已启动")
    }

    /// 刚做过一次选择，安静一会儿
    func pause(_ seconds: TimeInterval = 45) {
        pausedUntil = Date().addingTimeInterval(seconds)
    }

    private func tick() {
        guard enabled, (isEnabled?() ?? true) else { return }
        let pb = NSPasteboard.general
        guard pb.changeCount != lastCount else { return }
        lastCount = pb.changeCount

        guard Date() > pausedUntil else { return }

        // 只接文本；复制文件走上一条拖拽路径，不在这里掺和
        guard let s = pb.string(forType: .string) else { return }
        let text = FDClip.normalize(s)
        guard FDClip.worth(text) else { return }

        // 同内容也放行：可能是想再存一份，判重交给气泡去提示
        lastShownText = text
        lastShownAt = Date()

        onClip?(text)
    }
}

// MARK: - 内容处理

enum FDClip {
    static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    static func worth(_ t: String) -> Bool {
        guard t.count >= 8, t.count <= 6000 else { return false }
        // 纯标点、纯空白不算
        let meaningful = t.filter { !$0.isWhitespace && !$0.isPunctuation }
        return meaningful.count >= 6
    }

    static var vaultInbox: URL {
        MPIndex.vault.appendingPathComponent("00_收件箱")
    }

    /// 收进知识库：按天一个剪藏文件，一条一段
    @discardableResult
    static func saveToVault(_ text: String) -> String {
        let fm = FileManager.default
        try? fm.createDirectory(at: vaultInbox, withIntermediateDirectories: true)
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        let url = vaultInbox.appendingPathComponent("剪藏-\(df.string(from: Date())).md")

        var body = ""
        if !fm.fileExists(atPath: url.path) {
            body += "# 剪藏 \(df.string(from: Date()))\n\n"
                + "> 复制时由桌面猫收集，可以随时整理进对应主题。\n\n"
        }
        let title = firstLine(text)
        body += "## \(tf.string(from: Date()))\(title.isEmpty ? "" : " · \(title)")\n\n"
        body += "```\n\(text.count > 4000 ? String(text.prefix(4000)) + "\n…" : text)\n```\n\n"
        body += "来源：\(frontAppName())\n\n"

        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(body.data(using: .utf8)!); try? h.close()
        } else {
            try? body.write(to: url, atomically: true, encoding: .utf8)
        }
        FDIdle.shared.invalidateCaches()
        record(text, action: "知识库")
        let rel = url.path.replacingOccurrences(of: MPIndex.vault.path + "/", with: "")
        FD.log("剪藏已存：\(rel)")
        return rel
    }

    /// 存成待办：写进收件箱的待办清单，空闲卡片会自动读到
    @discardableResult
    static func saveAsTodo(_ text: String) -> String {
        let fm = FileManager.default
        try? fm.createDirectory(at: vaultInbox, withIntermediateDirectories: true)
        let url = vaultInbox.appendingPathComponent("剪藏待办.md")
        if !fm.fileExists(atPath: url.path) {
            try? "# 剪藏待办\n\n复制内容后点「存成待办」会落到这里，干完改成 `[x]`。\n\n"
                .write(to: url, atomically: true, encoding: .utf8)
        }
        var one = firstLine(text)
        if one.isEmpty { one = String(text.prefix(40)) }
        if one.count > 60 { one = String(one.prefix(59)) + "…" }
        one = one.replacingOccurrences(of: "\n", with: " ")
        let line = "- [ ] \(one)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
        FDIdle.shared.invalidateCaches()
        record(text, action: "待办")
        FD.log("剪藏待办已加：\(one)")
        return one
    }

    // MARK: 重复检测

    static var historyFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/clip-history.jsonl")
    }

    static func digest(_ t: String) -> String {
        let d = SHA256.hash(data: Data(normalize(t).utf8))
        return d.compactMap { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    /// 记一笔，供下次判重
    static func record(_ text: String, action: String) {
        let row: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: Date()),
            "h": digest(text),
            "a": action,
            "head": firstLine(text)
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: row),
              var s = String(data: d, encoding: .utf8) else { return }
        s += "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: historyFile.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: historyFile) {
            h.seekToEndOfFile(); h.write(s.data(using: .utf8)!); try? h.close()
        } else {
            try? s.write(to: historyFile, atomically: true, encoding: .utf8)
        }
    }

    /// 这段以前收过吗？返回「多久之前、收进哪了」
    static func previous(_ text: String) -> (action: String, minutes: Int)? {
        guard let content = try? String(contentsOf: historyFile, encoding: .utf8) else { return nil }
        let h = digest(text)
        let iso = ISO8601DateFormatter()
        var best: (String, Date)?
        for line in content.split(separator: "\n").suffix(300) {
            guard let d = line.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  (o["h"] as? String) == h,
                  let a = o["a"] as? String,
                  let ts = o["t"] as? String,
                  let date = iso.date(from: ts) else { continue }
            if best == nil || date > best!.1 { best = (a, date) }
        }
        guard let (action, date) = best else { return nil }
        let mins = Int(Date().timeIntervalSince(date) / 60)
        return (action, mins)
    }

    static func firstLine(_ t: String) -> String {
        for l in t.components(separatedBy: "\n") {
            let s = l.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { continue }
            return s.count > 30 ? String(s.prefix(29)) + "…" : s
        }
        return ""
    }

    static func frontAppName() -> String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "未知"
    }
}

// MARK: - 💡 气泡

/// 能感知鼠标进出的容器（无边框面板里普通 NSView 收不到 hover）
final class FDClipHostView: NSView {
    var onHover: ((Bool) -> Void)?
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

final class FDClipBubble {
    private var panel: NSPanel?
    private var text = ""
    private var timer: Timer?
    /// 猫当前位置（AppDelegate 注入），气泡跟着走
    var anchorProvider: (() -> NSRect)?
    private var follow: Timer?
    private var tick: Timer?
    private var remaining: Double = 8
    private var hovering = false
    private var hintLabel: NSTextField?
    private var bubbleH: CGFloat = 128

    var onSave: ((String) -> Void)?
    var onTodo: ((String) -> Void)?
    var onWeekly: ((String) -> Void)?
    var onAsk: ((String) -> Void)?

    static let w: CGFloat = 372

    var visible: Bool { panel?.isVisible ?? false }

    /// 调试：直接弹一次并截图
    func debugShow(_ text: String, to path: String) {
        build()
        show(text, near: NSRect(x: 600, y: 300, width: 360, height: 380))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let v = self?.panel?.contentView,
                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                try? d.write(to: URL(fileURLWithPath: path))
                FD.log("气泡快照 → \(path)")
            }
        }
    }

    func build() {
        guard panel == nil else { return }
        let h: CGFloat = 168
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: FDClipBubble.w, height: h),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = FDClipHostView(frame: NSRect(x: 0, y: 0, width: FDClipBubble.w, height: h))
        host.wantsLayer = true
        host.layer?.backgroundColor = FDTheme.panel.withAlphaComponent(0.97).cgColor
        host.layer?.cornerRadius = 13
        host.layer?.borderWidth = 1
        host.layer?.borderColor = NSColor(white: 1, alpha: 0.1).cgColor
        host.onHover = { [weak self] inside in
            guard let self else { return }
            self.hovering = inside
            self.hintLabel?.stringValue = inside ? "已暂停 · 移开继续" : "8 秒后收起"
        }
        p.contentView = host
        panel = p
    }

    func show(_ content: String, near catFrame: NSRect, duplicate: String? = nil) {
        build()
        text = content
        guard let panel, let root = panel.contentView else { return }
        root.subviews.forEach { $0.removeFromSuperview() }
        let h = panel.frame.height

        let bulb = NSTextField(labelWithString: "💡")
        bulb.font = NSFont.systemFont(ofSize: 20)
        bulb.frame = NSRect(x: 14, y: h - 40, width: 28, height: 24)
        root.addSubview(bulb)

        let head = NSTextField(labelWithString: duplicate == nil ? "这段要收起来吗？" : "这段刚才收过了")
        head.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        head.textColor = NSColor(white: 1, alpha: 0.92)
        head.frame = NSRect(x: 44, y: h - 34, width: 240, height: 17)
        root.addSubview(head)

        let close = NSButton(frame: NSRect(x: FDClipBubble.w - 30, y: h - 36, width: 20, height: 20))
        close.title = ""
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")
        close.contentTintColor = NSColor(white: 1, alpha: 0.4)
        close.target = self
        close.action = #selector(dismissed)
        root.addSubview(close)

        // 内容预览
        var preview = FDClip.normalize(content).replacingOccurrences(of: "\n", with: " ")
        if preview.count > 46 { preview = String(preview.prefix(45)) + "…" }
        let pv = NSTextField(labelWithString: preview)
        pv.font = NSFont.systemFont(ofSize: 11.5)
        pv.textColor = NSColor(white: 1, alpha: 0.55)
        pv.lineBreakMode = .byTruncatingTail
        pv.frame = NSRect(x: 44, y: h - 54, width: FDClipBubble.w - 60, height: 16)
        root.addSubview(pv)

        if let dup = duplicate {
            let warn = NSTextField(labelWithString: dup)
            warn.font = NSFont.systemFont(ofSize: 10.5)
            warn.textColor = FDTheme.warn
            warn.lineBreakMode = .byTruncatingTail
            warn.frame = NSRect(x: 44, y: h - 72, width: FDClipBubble.w - 60, height: 15)
            root.addSubview(warn)
        }

        let b1 = actionButton("收进知识库", x: 14, y: 62, w: 132, accent: FDTheme.accent)
        b1.target = self; b1.action = #selector(saveTapped)
        root.addSubview(b1)

        let b2 = actionButton("存成待办", x: 152, y: 62, w: 100, accent: FDTheme.raised)
        b2.target = self; b2.action = #selector(todoTapped)
        root.addSubview(b2)

        let b3 = actionButton("记入周报", x: 258, y: 62, w: 100, accent: FDTheme.raised)
        b3.target = self; b3.action = #selector(weeklyTapped)
        root.addSubview(b3)

        let ask = actionButton("怎么不问问神奇的猫猫呢？", x: 14, y: 20, w: FDClipBubble.w - 28, accent: FDTheme.accentSoft)
        ask.target = self
        ask.action = #selector(askTapped)
        // 描边款：底色很淡，避免和上面的主按钮抢
        ask.layer?.borderWidth = 1
        ask.layer?.borderColor = FDTheme.accent.withAlphaComponent(0.55).cgColor
        ask.attributedTitle = NSAttributedString(string: "怎么不问问神奇的猫猫呢？", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: FDTheme.accent
        ])
        root.addSubview(ask)

        let hint = NSTextField(labelWithString: "8 秒后收起")
        hint.font = NSFont.systemFont(ofSize: 9)
        hint.textColor = FDTheme.text3
        hint.alignment = .right
        hint.frame = NSRect(x: FDClipBubble.w - 110, y: 6, width: 96, height: 11)
        root.addSubview(hint)
        hintLabel = hint

        bubbleH = h
        place(catFrame)
        panel.orderFrontRegardless()

        follow?.invalidate()
        follow = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            guard let self, let p = self.panel, p.isVisible else { return }
            guard let a = self.anchorProvider?(), a != .zero else { return }
            self.place(a)
        }
        if let f = follow { RunLoop.main.add(f, forMode: .common) }

        // 倒计时：鼠标在气泡上就暂停，移开继续
        timer?.invalidate()
        tick?.invalidate()
        remaining = 8
        hovering = false
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard !self.hovering else { return }
            self.remaining -= 0.25
            if self.remaining <= 0 { self.autoDismiss() }
        }
        RunLoop.main.add(t, forMode: .common)
        tick = t
        timer = t
    }

    /// 气泡位置：猫头上方 40，出屏就收回可见区
    private func place(_ catFrame: NSRect) {
        guard let panel else { return }
        let h = bubbleH
        var x = catFrame.midX - FDClipBubble.w / 2
        var y = catFrame.maxY - 40
        if let sc = NSScreen.screens.first(where: { $0.frame.intersects(catFrame) }) {
            let vf = sc.visibleFrame
            y = min(max(y, vf.minY + 8), vf.maxY - h - 8)
            x = min(max(x, vf.minX + 8), vf.maxX - FDClipBubble.w - 8)
        }
        let target = NSRect(x: x, y: y, width: FDClipBubble.w, height: h)
        if !panel.frame.equalTo(target) { panel.setFrame(target, display: false) }
    }

    /// 豆包（办公模式）· 2026-12-11：跟着猫走（渲染循环每帧调一次，拖猫时不掉队）
    func reposition() {
        guard let p = panel, p.isVisible else { return }
        guard let a = anchorProvider?(), a != .zero else { return }
        place(a)
    }

    private func actionButton(_ title: String, x: CGFloat, y: CGFloat, w: CGFloat, accent: NSColor) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.isBordered = false
        b.bezelStyle = .inline
        b.frame = NSRect(x: x, y: y, width: w, height: 28)
        b.wantsLayer = true
        b.layer?.backgroundColor = accent.cgColor
        b.layer?.cornerRadius = 7
        b.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ])
        return b
    }

    @objc private func saveTapped() {
        onSave?(text)
        hide(userActed: true)
    }

    @objc private func todoTapped() {
        onTodo?(text)
        hide(userActed: true)
    }

    @objc private func askTapped() {
        onAsk?(text)
        hide(userActed: true)
    }

    @objc private func weeklyTapped() {
        onWeekly?(text)
        hide(userActed: true)
    }

    @objc private func dismissed() { hide(userActed: true) }

    /// 超时消失不该静默，否则第二次复制就弹不出来了
    private func autoDismiss() { hide(userActed: false) }

    func hide(userActed: Bool) {
        follow?.invalidate()
        follow = nil
        tick?.invalidate()
        tick = nil
        timer?.invalidate()
        panel?.orderOut(nil)
        if userActed { FDClipWatcher.shared.pause() }
    }

    func hide() { hide(userActed: false) }

    func snapshot(to path: String) {
        guard let v = panel?.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
            FD.log("💡快照 → \(path)")
        }
    }
}
