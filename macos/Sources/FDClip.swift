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

final class FDClipBubble {
    private var panel: NSPanel?
    private var text = ""
    private var timer: Timer?

    var onSave: ((String) -> Void)?
    var onTodo: ((String) -> Void)?

    static let w: CGFloat = 372

    var visible: Bool { panel?.isVisible ?? false }

    func build() {
        guard panel == nil else { return }
        let h: CGFloat = 128
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: FDClipBubble.w, height: h),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSView(frame: NSRect(x: 0, y: 0, width: FDClipBubble.w, height: h))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 0.97).cgColor
        host.layer?.cornerRadius = 13
        host.layer?.borderWidth = 1
        host.layer?.borderColor = NSColor(white: 1, alpha: 0.1).cgColor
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
            warn.textColor = NSColor(srgbRed: 1, green: 0.72, blue: 0.33, alpha: 1)
            warn.lineBreakMode = .byTruncatingTail
            warn.frame = NSRect(x: 44, y: h - 72, width: FDClipBubble.w - 60, height: 15)
            root.addSubview(warn)
        }

        let b1 = actionButton("收进知识库", x: 14, y: 14, w: 150, accent: NSColor(srgbRed: 0.2, green: 0.42, blue: 0.95, alpha: 1))
        b1.target = self; b1.action = #selector(saveTapped)
        root.addSubview(b1)

        let b2 = actionButton("存成待办", x: 174, y: 14, w: 120, accent: NSColor(srgbRed: 0.16, green: 0.55, blue: 0.42, alpha: 1))
        b2.target = self; b2.action = #selector(todoTapped)
        root.addSubview(b2)

        let hint = NSTextField(labelWithString: "8 秒后收起")
        hint.font = NSFont.systemFont(ofSize: 9.5)
        hint.textColor = NSColor(white: 1, alpha: 0.28)
        hint.alignment = .right
        hint.frame = NSRect(x: FDClipBubble.w - 78, y: 18, width: 62, height: 12)
        root.addSubview(hint)

        // 位置：猫头正上方，放不下就放下方
        var x = catFrame.midX - FDClipBubble.w / 2
        var y = catFrame.maxY - 40
        if let sc = NSScreen.screens.first(where: { $0.frame.intersects(catFrame) }) {
            let vf = sc.visibleFrame
            y = min(max(y, vf.minY + 8), vf.maxY - h - 8)
            x = min(max(x, vf.minX + 8), vf.maxX - FDClipBubble.w - 8)
        }
        panel.setFrame(NSRect(x: x, y: y, width: FDClipBubble.w, height: h), display: true)
        panel.orderFrontRegardless()

        timer?.invalidate()
        let t = Timer(timeInterval: 8, repeats: false) { [weak self] _ in self?.autoDismiss() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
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

    @objc private func dismissed() { hide(userActed: true) }

    /// 超时消失不该静默，否则第二次复制就弹不出来了
    private func autoDismiss() { hide(userActed: false) }

    func hide(userActed: Bool) {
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
