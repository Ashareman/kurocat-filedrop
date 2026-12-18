//
//  FDClip.swift
//  复制了东西 → 猫头冒💡 → 一键收进知识库 / 存成待办。
//
//  豆包（办公模式）· 2026-12-14：剪贴板里的图片也能认（截图、右键「复制图片」）——
//  气泡里出缩略图，可以存成待办 / 收进知识库 / 记入周报；图片统一转成 PNG 落到收件箱的「剪藏图片」。
//
//  豆包（办公模式）· 2026-12-17：气泡上每个功能都标出快捷键（⌃⌥1 收进知识库 / ⌃⌥2 存成待办 / ⌃⌥3 记入周报 /
//  ⌃⌥4 问猫猫 / ⌃⌥空格 看大图 / ⌃⌥X 收起），气泡在的时候才注册（见 FDHotkeys.FDBubbleKey）。
//

import AppKit
import CryptoKit

// MARK: - 剪贴板里的一条内容

/// 剪贴板里的一张图（豆包（办公模式）· 2026-12-14）
struct FDClipImage {
    /// 统一转成 PNG 再落盘
    let png: Data
    /// 像素宽高
    let width: Int
    let height: Int
    /// PNG 内容的 SHA256 前 16 位，判重用
    let digest: String
    /// 剪贴板里跟着图片的文字（网址 / 文件名 / 替代文字），可能为空
    let caption: String

    var image: NSImage? { NSImage(data: png) }
    var sizeText: String { "\(width)×\(height)" }
}

enum FDClipItem {
    case text(String)
    case image(FDClipImage)
}

/// 剪贴板这次该按什么处理
enum FDClipKind: Equatable {
    case text
    case image
}

// MARK: - 剪贴板监视

final class FDClipWatcher {
    static let shared = FDClipWatcher()

    private var timer: Timer?
    private var lastCount = NSPasteboard.general.changeCount
    private var lastShownText = ""
    private var lastShownAt = Date.distantPast
    private var pausedUntil = Date.distantPast
    /// 豆包（办公模式）· 2026-12-14：图片正在后台转 PNG（转完才冒泡），期间不再读第二张
    private var converting = false

    var onClip: ((String) -> Void)?
    /// 豆包（办公模式）· 2026-12-14：图片（截图 / 右键复制图片）
    var onClipImage: ((FDClipImage) -> Void)?
    var isBubbleVisible: (() -> Bool)?
    var isEnabled: (() -> Bool)?
    /// 自检用：换一个剪贴板（默认系统剪贴板）
    var pasteboard: NSPasteboard = .general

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
        let pb = pasteboard
        guard pb.changeCount != lastCount else { return }
        lastCount = pb.changeCount

        guard Date() > pausedUntil else { return }
        scan(pb)
    }

    /// 读一次剪贴板：文字照旧直接冒泡；图片先在后台转成 PNG 再冒泡（不卡猫的渲染）。
    /// 复制的是文件（Finder 里 ⌘C）照旧不掺和 —— 那条走拖拽 /「剪贴板里的文件」。
    func scan(_ pb: NSPasteboard) {
        let text = pb.string(forType: .string).map(FDClip.normalize)
        switch FDClip.classify(text: text, hasImage: FDClip.hasImage(pb), hasFileURL: FDClip.hasFileURL(pb)) {
        case .image:
            guard !converting, let raw = FDClip.rawImage(from: pb) else { return }
            converting = true
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let img = FDClip.makeImage(raw: raw, caption: text ?? "")
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.converting = false
                    guard let img, Date() > self.pausedUntil else { return }
                    self.lastShownAt = Date()
                    self.onClipImage?(img)
                }
            }
        case .text:
            guard let text else { return }
            // 同内容也放行：可能是想再存一份，判重交给气泡去提示
            lastShownText = text
            lastShownAt = Date()
            onClip?(text)
        case .none:
            return
        }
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

        append(body, to: url)
        FDIdle.shared.invalidateCaches()
        record(text, action: "知识库")
        // 豆包（办公模式）· 2026-12-18：自写知识库不点燃监视目录的归档事件
        FDWatchFolder.shared.noteSelfMutation(vaultInbox)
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
        append(line, to: url)
        FDIdle.shared.invalidateCaches()
        record(text, action: "待办")
        FDWatchFolder.shared.noteSelfMutation(vaultInbox)
        FD.log("剪藏待办已加：\(one)")
        return one
    }

    private static func append(_ s: String, to url: URL) {
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(s.data(using: .utf8)!); try? h.close()
        } else {
            try? s.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: 图片（豆包（办公模式）· 2026-12-14）

    /// 剪贴板里算「图片」的类型：截图一般是 TIFF / PNG，右键复制图片还可能是 JPEG / HEIC / GIF / BMP / WebP
    static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff,
        NSPasteboard.PasteboardType("public.jpeg"),
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("com.compuserve.gif"),
        NSPasteboard.PasteboardType("com.microsoft.bmp"),
        NSPasteboard.PasteboardType("org.webmproject.webp"),
    ]

    static func hasImage(_ pb: NSPasteboard) -> Bool {
        guard let types = pb.types else { return false }
        return imageTypes.contains { types.contains($0) }
    }

    /// 复制的是文件（Finder 里选中文件按 ⌘C）：照旧走拖拽那条路，不在这里认成图片
    static func hasFileURL(_ pb: NSPasteboard) -> Bool {
        guard let types = pb.types else { return false }
        return types.contains(.fileURL) || types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType"))
    }

    /// 按类型优先级取第一份能用的图片数据（不做转换，快）
    static func rawImage(from pb: NSPasteboard) -> Data? {
        guard let types = pb.types else { return nil }
        guard let t = imageTypes.first(where: { types.contains($0) }) else { return nil }
        return pb.data(forType: t)
    }

    /// 统一转成 PNG（像素尺寸不变），顺带量出宽高；本来就带 alpha 的 PNG 直接用原字节
    static func png(from raw: Data) -> (data: Data, width: Int, height: Int)? {
        guard let rep = NSBitmapImageRep(data: raw) else { return nil }
        let w = rep.pixelsWide, h = rep.pixelsHigh
        guard w > 0, h > 0 else { return nil }
        if raw.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return (raw, w, h) }
        guard let out = rep.representation(using: .png, properties: [:]) else { return nil }
        return (out, w, h)
    }

    static func makeImage(raw: Data, caption: String) -> FDClipImage? {
        guard let p = png(from: raw) else { return nil }
        return FDClipImage(png: p.data, width: p.width, height: p.height,
                           digest: digest(p.data), caption: normalize(caption))
    }

    static func digest(_ d: Data) -> String {
        let h = SHA256.hash(data: d)
        return h.compactMap { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    /// 这次复制该按文字还是按图片处理：
    /// 复制的是文件 → 不处理；带图片且文字不像是正文（没有 / 太短 / 只是网址、路径、文件名）→ 图片；否则文字。
    static func classify(text: String?, hasImage: Bool, hasFileURL: Bool) -> FDClipKind? {
        if hasFileURL { return nil }
        let t = text ?? ""
        if hasImage, t.isEmpty || !worth(t) || looksLikeBareReference(t) { return .image }
        return worth(t) ? .text : nil
    }

    /// 只有一行、没空格，看着像网址 / 路径 / 文件名 —— 多半是图片自己带的引用，不是正文
    static func looksLikeBareReference(_ t: String) -> Bool {
        guard !t.contains("\n"), !t.contains(" "), !t.contains("\t") else { return false }
        let l = t.lowercased()
        if l.hasPrefix("http://") || l.hasPrefix("https://") || l.hasPrefix("file://") { return true }
        if l.hasPrefix("/") || l.hasPrefix("~/") { return true }
        let exts = ["png", "jpg", "jpeg", "gif", "tiff", "tif", "bmp", "webp", "heic", "heif", "svg", "pdf"]
        return exts.contains { l.hasSuffix("." + $0) }
    }

    /// 图片统一落在这里（收件箱下的子目录，笔记里用 `![[文件名]]` 引用）
    static var imageDir: URL { vaultInbox.appendingPathComponent("剪藏图片") }

    /// `剪藏图片-2026-12-14-175501.png`，同名已存在就加序号
    static func imageFileName(_ d: Date = Date()) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd-HHmmss"
        df.locale = Locale(identifier: "en_US_POSIX")
        let base = "剪藏图片-\(df.string(from: d))"
        let fm = FileManager.default
        var name = base + ".png"
        var n = 2
        while fm.fileExists(atPath: imageDir.appendingPathComponent(name).path) {
            name = "\(base)-\(n).png"
            n += 1
        }
        return name
    }

    /// 图片落盘，返回文件位置
    @discardableResult
    static func writeImage(_ img: FDClipImage) -> URL? {
        let fm = FileManager.default
        try? fm.createDirectory(at: imageDir, withIntermediateDirectories: true)
        let url = imageDir.appendingPathComponent(imageFileName())
        do {
            try img.png.write(to: url, options: .atomic)
        } catch {
            FD.log("剪藏图片写入失败：\(error.localizedDescription)")
            return nil
        }
        return url
    }

    /// 待办 / 笔记里给图片起的标题：`🖼 图片 12-14 17:55（1204×768）· 跟着图的文字`
    static func imageTitle(_ img: FDClipImage, _ d: Date = Date()) -> String {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        df.locale = Locale(identifier: "en_US_POSIX")
        var s = "🖼 图片 \(df.string(from: d))（\(img.sizeText)）"
        if !img.caption.isEmpty {
            var c = firstLine(img.caption).replacingOccurrences(of: "\n", with: " ")
            if c.count > 30 { c = String(c.prefix(29)) + "…" }
            s += " · " + c
        }
        return s
    }

    /// 图片存成待办：图片落到「剪藏图片」，待办清单里加一行，下一行缩进嵌图（Obsidian 里就排在待办下面）
    @discardableResult
    static func saveImageAsTodo(_ img: FDClipImage) -> (title: String, imageRel: String)? {
        guard let file = writeImage(img) else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: vaultInbox, withIntermediateDirectories: true)
        let note = vaultInbox.appendingPathComponent("剪藏待办.md")
        if !fm.fileExists(atPath: note.path) {
            try? "# 剪藏待办\n\n复制内容后点「存成待办」会落到这里，干完改成 `[x]`。\n\n"
                .write(to: note, atomically: true, encoding: .utf8)
        }
        let title = imageTitle(img)
        append("- [ ] \(title)\n  ![[\(file.lastPathComponent)]]\n", to: note)
        FDIdle.shared.invalidateCaches()
        record(h: img.digest, action: "待办", head: title)
        FDWatchFolder.shared.noteSelfMutation(vaultInbox)
        let rel = file.path.replacingOccurrences(of: MPIndex.vault.path + "/", with: "")
        FD.log("剪藏图片待办已加：\(title) · \(rel)")
        return (title, rel)
    }

    /// 图片收进知识库：落到「剪藏图片」，当天的剪藏文件里嵌进去
    @discardableResult
    static func saveImageToVault(_ img: FDClipImage) -> String? {
        guard let file = writeImage(img) else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: vaultInbox, withIntermediateDirectories: true)
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        let note = vaultInbox.appendingPathComponent("剪藏-\(df.string(from: Date())).md")

        var body = ""
        if !fm.fileExists(atPath: note.path) {
            body += "# 剪藏 \(df.string(from: Date()))\n\n"
                + "> 复制时由桌面猫收集，可以随时整理进对应主题。\n\n"
        }
        let title = imageTitle(img)
        body += "## \(tf.string(from: Date())) · \(title)\n\n"
        body += "![[\(file.lastPathComponent)]]\n\n"
        body += "来源：\(frontAppName())\n\n"
        append(body, to: note)
        FDIdle.shared.invalidateCaches()
        record(h: img.digest, action: "知识库", head: title)
        FDWatchFolder.shared.noteSelfMutation(vaultInbox)
        let rel = note.path.replacingOccurrences(of: MPIndex.vault.path + "/", with: "")
        FD.log("剪藏图片已存：\(rel)")
        return rel
    }

    /// 自检 / 截图用：现画一张图
    static func sampleImage(width: Int = 960, height: Int = 600, caption: String = "") -> FDClipImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let r = NSRect(x: 0, y: 0, width: width, height: height)
        NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.24, blue: 0.46, alpha: 1),
                   ending: NSColor(srgbRed: 0.52, green: 0.30, blue: 0.62, alpha: 1))?
            .draw(in: r, angle: 35)
        NSColor.white.withAlphaComponent(0.92).setFill()
        NSBezierPath(roundedRect: NSRect(x: width / 12, y: height / 6,
                                         width: width - width / 6, height: height - height / 3),
                     xRadius: 18, yRadius: 18).fill()
        let s = "示例截图 \(width)×\(height)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: CGFloat(max(14, height / 18)), weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 0.16, green: 0.20, blue: 0.35, alpha: 1)
        ]
        let sz = s.size(withAttributes: attrs)
        s.draw(at: NSPoint(x: (CGFloat(width) - sz.width) / 2, y: (CGFloat(height) - sz.height) / 2),
               withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        let data = rep.representation(using: .png, properties: [:])!
        return FDClipImage(png: data, width: width, height: height, digest: digest(data), caption: caption)
    }

    // MARK: 重复检测

    /// 剪藏历史；`FILEDROP_CLIP_HISTORY` 只给自检用，指向临时文件，不动真实记录
    static var historyFile: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_CLIP_HISTORY"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/clip-history.jsonl")
    }

    static func digest(_ t: String) -> String {
        digest(Data(normalize(t).utf8))
    }

    /// 记一笔，供下次判重
    static func record(_ text: String, action: String) {
        record(h: digest(text), action: action, head: firstLine(text))
    }

    /// 图片按内容摘要记（文字按文字摘要记，字段一样）
    static func record(h: String, action: String, head: String) {
        let row: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: Date()),
            "h": h,
            "a": action,
            "head": head
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: row),
              var s = String(data: d, encoding: .utf8) else { return }
        s += "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: historyFile.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        append(s, to: historyFile)
    }

    /// 这段以前收过吗？返回「多久之前、收进哪了」
    static func previous(_ text: String) -> (action: String, minutes: Int)? {
        previous(h: digest(text))
    }

    /// 这张图以前收过吗？
    static func previous(h: String) -> (action: String, minutes: Int)? {
        guard let content = try? String(contentsOf: historyFile, encoding: .utf8) else { return nil }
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

/// 键帽样式的小标签（豆包（办公模式）· 2026-12-17）：把快捷键画在按钮里，不挡点击
final class FDKeycap: NSView {
    let text: String

    init(_ text: String,
         fg: NSColor = NSColor(white: 1, alpha: 0.96),
         bg: NSColor = NSColor(white: 1, alpha: 0.20),
         stroke: NSColor = NSColor(white: 1, alpha: 0.34)) {
        self.text = text
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        let w = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 12
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: 17))
        wantsLayer = true
        layer?.backgroundColor = bg.cgColor
        layer?.cornerRadius = 4.5
        layer?.borderWidth = 0.5
        layer?.borderColor = stroke.cgColor
        let l = NSTextField(labelWithString: text)
        l.font = font
        l.textColor = fg
        l.alignment = .center
        l.frame = NSRect(x: 0, y: 0, width: w, height: 17)
        addSubview(l)
    }

    required init?(coder: NSCoder) { return nil }

    /// 点到键帽上算点到它底下的按钮
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 贴到某个控件的右侧内沿、垂直居中
    func pinRight(of v: NSView, inset: CGFloat = 6) {
        frame.origin = NSPoint(x: v.frame.maxX - frame.width - inset,
                               y: v.frame.midY - frame.height / 2)
    }

    /// 贴到某个控件的左边、垂直居中
    func pinLeft(of v: NSView, gap: CGFloat = 5) {
        frame.origin = NSPoint(x: v.frame.minX - frame.width - gap,
                               y: v.frame.midY - frame.height / 2)
    }
}

final class FDClipBubble {
    private var panel: NSPanel?
    private var item: FDClipItem?
    private var timer: Timer?
    /// 猫当前位置（AppDelegate 注入），气泡跟着走
    var anchorProvider: (() -> NSRect)?
    private var follow: Timer?
    private var tick: Timer?
    private var remaining: Double = 8
    private var hovering = false
    private var hintLabel: NSTextField?
    private var bubbleH: CGFloat = 128
    /// 豆包（办公模式）· 2026-12-17：这次气泡上画了哪些快捷键键帽（自检用）
    private var shownKeys: Set<FDBubbleKey> = []
    var debugShownKeys: Set<FDBubbleKey> { shownKeys }

    /// 豆包（办公模式）· 2026-12-14：回调统一收一条剪贴板内容（文字或图片）
    var onSave: ((FDClipItem) -> Void)?
    var onTodo: ((FDClipItem) -> Void)?
    var onWeekly: ((FDClipItem) -> Void)?
    var onAsk: ((FDClipItem) -> Void)?

    static let w: CGFloat = 372

    var visible: Bool { panel?.isVisible ?? false }
    /// 自检用：底板底色的不透明度（1 = 完全不透明）
    var debugFillAlpha: CGFloat {
        guard let c = panel?.contentView?.layer?.backgroundColor,
              let n = NSColor(cgColor: c) else { return -1 }
        return n.alphaComponent
    }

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

    /// 调试：弹一次图片气泡并截图
    func debugShow(image: FDClipImage, to path: String) {
        build()
        show(image: image, near: NSRect(x: 600, y: 300, width: 360, height: 380))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let v = self?.panel?.contentView,
                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                try? d.write(to: URL(fileURLWithPath: path))
                FD.log("图片气泡快照 → \(path)")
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
        // 豆包（办公模式）· 2026-12-14：剪藏气泡改成不透明 —— 原来 97% 不透明，会透出背后的一点东西
        host.layer?.backgroundColor = FDTheme.panel.cgColor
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
        // 豆包（办公模式）· 2026-12-17：气泡在的时候按到快捷键，和点按钮走同一条路
        FDHotkeys.shared.onBubble = { [weak self] k in self?.fireKey(k) }
    }

    /// 顶部：💡 + 标题 + 关闭
    private func addHead(_ root: NSView, h: CGFloat, title: String) {
        let bulb = NSTextField(labelWithString: "💡")
        bulb.font = NSFont.systemFont(ofSize: 20)
        bulb.frame = NSRect(x: 14, y: h - 40, width: 28, height: 24)
        root.addSubview(bulb)

        let head = NSTextField(labelWithString: title)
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

        // 收起：⌃⌥X（键帽画在 ✕ 的左边）
        if FDHotkeys.shared.bubbleReady(.close) {
            let cap = FDKeycap(FDBubbleKey.close.display)
            cap.pinLeft(of: close)
            root.addSubview(cap)
            shownKeys.insert(.close)
        }
    }

    /// 豆包（办公模式）· 2026-12-17：热键注册上了才画键帽 —— 被占用 / 注册失败的不画，免得指了个按了没反应的键
    @discardableResult
    private func addKeycap(_ k: FDBubbleKey, on v: NSView, in root: NSView,
                           fg: NSColor = NSColor(white: 1, alpha: 0.96),
                           bg: NSColor = NSColor(white: 1, alpha: 0.20),
                           stroke: NSColor = NSColor(white: 1, alpha: 0.34)) -> FDKeycap? {
        guard FDHotkeys.shared.bubbleReady(k) else { return nil }
        let cap = FDKeycap(k.display, fg: fg, bg: bg, stroke: stroke)
        cap.pinRight(of: v)
        root.addSubview(cap)
        shownKeys.insert(k)
        return cap
    }

    /// 底部：三个动作 + 「问问猫猫」（没文字可问时换一句说明）+ 倒计时提示
    private func addActions(_ root: NSView, askTitle: String?, askHint: String? = nil) {
        // 豆包（办公模式）· 2026-12-17：三个动作并排，标题靠左、右边留给键帽（⌃⌥1 / ⌃⌥2 / ⌃⌥3）
        let b1 = actionButton("收进知识库", x: 14, y: 62, w: 124, accent: FDTheme.accent)
        b1.target = self; b1.action = #selector(saveTapped)
        root.addSubview(b1)

        let b2 = actionButton("存成待办", x: 144, y: 62, w: 104, accent: FDTheme.raised)
        b2.target = self; b2.action = #selector(todoTapped)
        root.addSubview(b2)

        let b3 = actionButton("记入周报", x: 254, y: 62, w: 104, accent: FDTheme.raised)
        b3.target = self; b3.action = #selector(weeklyTapped)
        root.addSubview(b3)

        addKeycap(.save, on: b1, in: root)
        addKeycap(.todo, on: b2, in: root)
        addKeycap(.weekly, on: b3, in: root)

        if let askTitle {
            let ask = actionButton(askTitle, x: 14, y: 20, w: FDClipBubble.w - 28, accent: FDTheme.accentSoft, centered: true)
            ask.target = self
            ask.action = #selector(askTapped)
            // 描边款：底色很淡，避免和上面的主按钮抢
            ask.layer?.borderWidth = 1
            ask.layer?.borderColor = FDTheme.accent.withAlphaComponent(0.55).cgColor
            ask.attributedTitle = NSAttributedString(string: askTitle, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: FDTheme.accent,
                .paragraphStyle: centeredParagraph()
            ])
            root.addSubview(ask)
            // ⌃⌥4（描边款用强调色）
            addKeycap(.ask, on: ask, in: root,
                      fg: FDTheme.accent,
                      bg: FDTheme.accent.withAlphaComponent(0.14),
                      stroke: FDTheme.accent.withAlphaComponent(0.38))
        } else if let askHint {
            let l = NSTextField(labelWithString: askHint)
            l.font = NSFont.systemFont(ofSize: 10.5)
            l.textColor = NSColor(white: 1, alpha: 0.38)
            l.alignment = .center
            l.lineBreakMode = .byTruncatingTail
            l.frame = NSRect(x: 14, y: 24, width: FDClipBubble.w - 28, height: 16)
            root.addSubview(l)
        }

        let hint = NSTextField(labelWithString: "8 秒后收起")
        hint.font = NSFont.systemFont(ofSize: 9)
        hint.textColor = FDTheme.text3
        hint.alignment = .right
        hint.frame = NSRect(x: FDClipBubble.w - 110, y: 6, width: 96, height: 11)
        root.addSubview(hint)
        hintLabel = hint
    }

    func show(_ content: String, near catFrame: NSRect, duplicate: String? = nil) {
        build()
        item = .text(content)
        guard let panel, let root = panel.contentView else { return }
        // 豆包（办公模式）· 2026-12-17：气泡在的时候把快捷键注册上（先注册，再按结果画键帽）
        FDHotkeys.shared.bubbleShow(ask: true, image: false)
        shownKeys.removeAll()
        let h: CGFloat = 168
        panel.setContentSize(NSSize(width: FDClipBubble.w, height: h))
        root.subviews.forEach { $0.removeFromSuperview() }

        addHead(root, h: h, title: duplicate == nil ? "这段要收起来吗？" : "这段刚才收过了")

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

        addActions(root, askTitle: "怎么不问问神奇的猫猫呢？")

        bubbleH = h
        place(catFrame)
        panel.orderFrontRegardless()
        startTimers()
    }

    /// 豆包（办公模式）· 2026-12-14：图片气泡 —— 缩略图 + 尺寸 / 跟着图的文字
    func show(image img: FDClipImage, near catFrame: NSRect, duplicate: String? = nil) {
        build()
        item = .image(img)
        guard let panel, let root = panel.contentView else { return }
        // 跟着的文字只是网址 / 文件名时没法拿去问猫猫：换一句说明，别让人点了没反应
        let hasCaption = !img.caption.isEmpty
        let canAsk = hasCaption && FDClip.worth(img.caption) && !FDClip.looksLikeBareReference(img.caption)
        // 豆包（办公模式）· 2026-12-17：气泡在的时候把快捷键注册上（先注册，再按结果画键帽）
        FDHotkeys.shared.bubbleShow(ask: canAsk, image: true)
        shownKeys.removeAll()
        let h: CGFloat = 292
        panel.setContentSize(NSSize(width: FDClipBubble.w, height: h))
        root.subviews.forEach { $0.removeFromSuperview() }

        addHead(root, h: h, title: duplicate == nil ? "这张图要收起来吗？" : "这张图刚才收过了")

        // 缩略图（豆包（办公模式）· 2026-12-15：点一下在应用内看大图）
        let thumbW: CGFloat = 160, thumbH: CGFloat = 120
        let iv = FDImageThumb(image: img.image, path: nil)
        iv.frame = NSRect(x: 44, y: h - 54 - thumbH, width: thumbW, height: thumbH)
        iv.radius = 8
        iv.onTap = { [weak self] in
            guard let self, case .image(let im) = self.item, let full = im.image else { return }
            FDImagePreview.open(image: full, title: "剪贴板里的图片")
        }
        root.addSubview(iv)

        // 右侧：尺寸 + 跟着图的文字
        let infoX = 44 + thumbW + 12
        let infoW = FDClipBubble.w - infoX - 14
        let kb = Double(img.png.count) / 1024
        let sizeText = "\(img.sizeText) · PNG · "
            + (kb >= 1024 ? String(format: "%.1f MB", kb / 1024) : String(format: "%.0f KB", max(1, kb)))
        let sz = NSTextField(labelWithString: sizeText)
        sz.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        sz.textColor = NSColor(white: 1, alpha: 0.72)
        sz.lineBreakMode = .byTruncatingTail
        sz.frame = NSRect(x: infoX, y: h - 54 - 18, width: infoW, height: 15)
        root.addSubview(sz)

        let cap = NSTextField(wrappingLabelWithString: hasCaption ? img.caption : "剪贴板里没有跟着文字")
        cap.font = NSFont.systemFont(ofSize: 10.5)
        cap.textColor = NSColor(white: 1, alpha: hasCaption ? 0.55 : 0.32)
        cap.maximumNumberOfLines = 5
        cap.lineBreakMode = .byTruncatingTail
        // 豆包（办公模式）· 2026-12-17：下面留一行放「⌃⌥空格 看大图」
        cap.frame = NSRect(x: infoX, y: h - 54 - thumbH, width: infoW, height: thumbH - 40)
        root.addSubview(cap)

        if FDHotkeys.shared.bubbleReady(.preview) {
            let pc = FDKeycap(FDBubbleKey.preview.display)
            pc.frame.origin = NSPoint(x: infoX, y: h - 90)
            root.addSubview(pc)
            let pl = NSTextField(labelWithString: "看大图")
            pl.font = NSFont.systemFont(ofSize: 10.5)
            pl.textColor = NSColor(white: 1, alpha: 0.55)
            pl.frame = NSRect(x: pc.frame.maxX + 6, y: h - 90, width: 60, height: 17)
            root.addSubview(pl)
            shownKeys.insert(.preview)
        }

        if let dup = duplicate {
            let warn = NSTextField(labelWithString: dup)
            warn.font = NSFont.systemFont(ofSize: 10.5)
            warn.textColor = FDTheme.warn
            warn.lineBreakMode = .byTruncatingTail
            warn.frame = NSRect(x: 44, y: 98, width: FDClipBubble.w - 60, height: 15)
            root.addSubview(warn)
        }

        if canAsk {
            addActions(root, askTitle: "怎么不问问神奇的猫猫呢？")
        } else {
            addActions(root, askTitle: nil,
                       askHint: hasCaption ? "跟着图的只是网址 / 文件名，没法拿去问猫猫"
                                           : "图片没带文字 · 存成待办后可以在笔记里补一句")
        }

        bubbleH = h
        place(catFrame)
        panel.orderFrontRegardless()
        startTimers()
    }

    private func startTimers() {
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

    private func centeredParagraph() -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        return ps
    }

    /// 豆包（办公模式）· 2026-12-17：三个小按钮的标题靠左（右边留给键帽）；`centered` 的照旧居中
    private func actionButton(_ title: String, x: CGFloat, y: CGFloat, w: CGFloat, accent: NSColor,
                              centered: Bool = false) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.isBordered = false
        b.bezelStyle = .inline
        b.frame = NSRect(x: x, y: y, width: w, height: 28)
        b.wantsLayer = true
        b.layer?.backgroundColor = accent.cgColor
        b.layer?.cornerRadius = 7
        let ps = NSMutableParagraphStyle()
        if centered {
            ps.alignment = .center
        } else {
            ps.alignment = .left
            ps.firstLineHeadIndent = 9
            ps.headIndent = 9
        }
        b.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
            .paragraphStyle: ps
        ])
        b.alignment = centered ? .center : .left
        return b
    }

    /// 豆包（办公模式）· 2026-12-17：气泡在的时候按到了快捷键 —— 和点按钮走同一条路
    func fireKey(_ k: FDBubbleKey) {
        guard let panel, panel.isVisible, item != nil else { return }
        switch k {
        case .save: saveTapped()
        case .todo: todoTapped()
        case .weekly: weeklyTapped()
        case .ask: askTapped()
        case .close: dismissed()
        case .preview:
            // 看大图不收气泡：图还在，可以接着存
            if case .image(let im) = item, let full = im.image {
                FDImagePreview.open(image: full, title: "剪贴板里的图片")
            }
        }
    }

    @objc private func saveTapped() {
        if let item { onSave?(item) }
        hide(userActed: true)
    }

    @objc private func todoTapped() {
        if let item { onTodo?(item) }
        hide(userActed: true)
    }

    @objc private func askTapped() {
        if let item { onAsk?(item) }
        hide(userActed: true)
    }

    @objc private func weeklyTapped() {
        if let item { onWeekly?(item) }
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
        // 豆包（办公模式）· 2026-12-17：气泡收起就注销它的快捷键，不占着别的应用的按键
        FDHotkeys.shared.bubbleHide()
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

// MARK: - 剪贴板图片自检（豆包（办公模式）· 2026-12-14）

/// 离线自检：识别规则 / 转 PNG / 落盘 / 待办清单 / 判重 / 清理 / 气泡截图。
/// 全程只碰临时知识库、临时状态目录、临时剪藏历史（入口处有护栏），不碰系统剪贴板、不碰真实数据。
enum FDClipImageSelfTest {
    private static func wait(_ sec: Double = 4, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(sec)
        while Date() < end {
            if cond() { return true }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return cond()
    }

    static func run(prefix: String) -> Bool {
        var total = 0, failed = 0
        func check(_ ok: Bool, _ msg: String) {
            total += 1
            if ok { print("  ✅ \(msg)") } else { failed += 1; print("  ❌ \(msg)") }
        }
        let fm = FileManager.default
        try? fm.createDirectory(at: FDClip.vaultInbox, withIntermediateDirectories: true)
        let longText = "这是从文档里复制的一段正文，足够长，里面还夹着一张图一起进了剪贴板。"

        // A. 识别规则
        check(FDClip.classify(text: nil, hasImage: true, hasFileURL: false) == .image, "只有图片 → 按图片")
        check(FDClip.classify(text: "ab", hasImage: true, hasFileURL: false) == .image, "图片 + 太短的文字 → 按图片")
        check(FDClip.classify(text: "https://example.com/a.png", hasImage: true, hasFileURL: false) == .image,
              "图片 + 网址 → 按图片")
        check(FDClip.classify(text: "/Users/x/Desktop/shot.png", hasImage: true, hasFileURL: false) == .image,
              "图片 + 路径 → 按图片")
        check(FDClip.classify(text: longText, hasImage: true, hasFileURL: false) == .text,
              "图片 + 正文 → 仍按文字（不改原来的剪藏）")
        check(FDClip.classify(text: longText, hasImage: false, hasFileURL: false) == .text, "只有文字 → 按文字")
        check(FDClip.classify(text: "abc", hasImage: false, hasFileURL: false) == nil, "太短的文字 → 不冒泡")
        check(FDClip.classify(text: nil, hasImage: true, hasFileURL: true) == nil, "复制的是文件 → 不掺和")
        check(FDClip.looksLikeBareReference("shot.JPEG"), "文件名算引用")
        check(!FDClip.looksLikeBareReference("带 空格"), "带空格不算引用")
        check(!FDClip.looksLikeBareReference("两行\n文字"), "多行不算引用")

        // B. 转 PNG
        let a = FDClip.sampleImage(width: 320, height: 200)
        let rep = NSBitmapImageRep(data: a.png)!
        let tiff = rep.representation(using: .tiff, properties: [:])!
        let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])!
        check(FDClip.png(from: a.png)?.data == a.png, "PNG 原样保留")
        let fromTiff = FDClip.png(from: tiff)
        check(fromTiff?.width == 320 && fromTiff?.height == 200, "TIFF → PNG，尺寸不变")
        check(fromTiff?.data.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true, "TIFF 转出来确实是 PNG")
        check(FDClip.png(from: jpeg)?.width == 320, "JPEG → PNG，尺寸不变")
        check(FDClip.png(from: Data("not an image at all".utf8)) == nil, "读不出来的数据 → 不要")
        let b = FDClip.sampleImage(width: 321, height: 200)
        check(a.digest != b.digest && a.digest.count == 16, "不同图片摘要不同")

        // C. 剪贴板读取（自建剪贴板，不碰系统剪贴板）
        let pb = NSPasteboard(name: NSPasteboard.Name("kc-clip-test-\(UUID().uuidString)"))
        pb.clearContents()
        pb.setData(a.png, forType: .png)
        check(FDClip.hasImage(pb) && !FDClip.hasFileURL(pb), "认得出剪贴板里的图片")
        check(FDClip.rawImage(from: pb) == a.png, "取得到图片数据")

        let w = FDClipWatcher.shared
        w.pasteboard = pb
        var gotText: String?
        var gotImage: FDClipImage?
        w.onClip = { gotText = $0 }
        w.onClipImage = { gotImage = $0 }

        gotText = nil; gotImage = nil
        w.scan(pb)
        check(wait { gotImage != nil }, "只有图片 → 冒图片气泡")
        check(gotImage?.width == 320 && gotImage?.height == 200, "冒泡的是原尺寸")

        gotText = nil; gotImage = nil
        pb.clearContents()
        pb.setString(longText, forType: .string)
        pb.setData(a.png, forType: .png)
        w.scan(pb)
        check(wait(0.6) { gotText != nil } && gotImage == nil, "图片 + 正文 → 冒文字气泡，不冒图片")

        gotText = nil; gotImage = nil
        pb.clearContents()
        pb.writeObjects([URL(fileURLWithPath: "/tmp/kc-not-exist.png") as NSURL])
        pb.setData(a.png, forType: .png)
        check(FDClip.hasFileURL(pb), "认得出复制的是文件")
        w.scan(pb)
        _ = wait(0.4) { false }
        check(gotText == nil && gotImage == nil, "复制文件 → 不冒泡")

        gotText = nil; gotImage = nil
        pb.clearContents()
        pb.setString(longText, forType: .string)
        w.scan(pb)
        check(gotText == longText, "只有文字 → 照旧冒文字气泡")

        gotText = nil; gotImage = nil
        pb.clearContents()
        pb.setString("https://example.com/a.png", forType: .string)
        pb.setData(a.png, forType: .tiff)
        w.scan(pb)
        check(wait { gotImage != nil } && gotImage?.caption == "https://example.com/a.png",
              "图片 + 网址 → 冒图片气泡，网址留作说明")

        w.onClip = nil
        w.onClipImage = nil
        w.pasteboard = .general
        pb.releaseGlobally()

        // D. 存成待办
        let cap = "这是一段很长的跟着图片一起复制的说明文字，用来验证标题会被截断"
        let img = FDClip.sampleImage(width: 640, height: 400, caption: cap)
        guard let r = FDClip.saveImageAsTodo(img) else {
            check(false, "图片存成待办")
            print("clip-image-test: \(total - failed)/\(total) 通过")
            return false
        }
        let file = FDClip.imageDir.appendingPathComponent(URL(fileURLWithPath: r.imageRel).lastPathComponent)
        check(fm.fileExists(atPath: file.path), "图片落进收件箱的「剪藏图片」")
        check((try? Data(contentsOf: file))?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true, "落盘的是 PNG")
        check(r.title.hasPrefix("🖼 图片 ") && r.title.contains("640×400"), "待办标题带尺寸：\(r.title)")
        check(r.title.hasSuffix("…") && r.title.count < 80, "跟着的长文字被截断")
        let note = FDClip.vaultInbox.appendingPathComponent("剪藏待办.md")
        let noteText = (try? String(contentsOf: note, encoding: .utf8)) ?? ""
        check(noteText.contains("- [ ] \(r.title)\n  ![[\(file.lastPathComponent)]]"),
              "待办清单里是一行待办 + 下一行缩进嵌图")
        let todos = FDIdle.scanClips()
        let todo = todos.first { $0.text == r.title }
        check(todo != nil, "待办列表扫得到这条图片待办")
        check(todo?.source == "剪藏" && todo?.image == file.path, "扫出来带着图片路径")
        check(todo?.image != nil && fm.fileExists(atPath: todo!.image!), "图片路径真实存在")
        check(FDClip.previous(h: img.digest)?.action == "待办", "判重：这张图收进过待办")
        check(FDClip.previous("一段从没存过的文字内容") == nil, "判重：无关文字不受影响")

        // 文字待办不受影响
        let one = FDClip.saveAsTodo("一段普通的文字待办，用来看图片改动没碰坏它")
        let plain = FDIdle.scanClips().first { $0.text == one }
        check(plain != nil && plain?.image == nil, "文字待办照旧，没有图片路径")

        // 勾掉
        if let t = todo {
            FDDone.mark(t)
            FDDone.closeSource(t)
            let after = (try? String(contentsOf: note, encoding: .utf8)) ?? ""
            check(after.contains("- [x] \(r.title)"), "勾掉后源头那一行变成已完成")
            check(after.contains("  ![[\(file.lastPathComponent)]]"), "嵌图那一行还在")
            check(!FDIdle.scanClips().contains { $0.text == r.title }, "勾掉后不再出现在待办列表")
        }

        // E. 收进知识库
        let img2 = FDClip.sampleImage(width: 300, height: 200)
        if let rel = FDClip.saveImageToVault(img2) {
            let day = (try? String(contentsOf: MPIndex.vault.appendingPathComponent(rel), encoding: .utf8)) ?? ""
            check(rel.hasPrefix("00_收件箱/剪藏-") && day.contains("🖼 图片"), "收进知识库：当天剪藏文件里有标题")
            check(day.contains("![[") && day.contains("来源："), "收进知识库：嵌了图并记了来源")
            check(FDClip.previous(h: img2.digest)?.action == "知识库", "判重：这张图收进过知识库")
        } else {
            check(false, "图片收进知识库")
        }

        // F. 记入周报
        let img3 = FDClip.sampleImage(width: 200, height: 120)
        if FDWeekly.appendImageMaterial(img3) != nil {
            let m = (try? String(contentsOf: FDWeekly.materialFile(), encoding: .utf8)) ?? ""
            check(m.contains("**🖼 图片 ") && m.contains("（剪贴板）"), "周报素材里有一行图片记录")
            check(m.contains("  ![["), "周报素材里嵌了图")
            let mats = FDWeekly.collect().materials.filter { $0.contains("🖼") }
            check(mats.count == 1, "周报收集时图片只算一条（嵌图行不算一条）")
        } else {
            check(false, "图片记入周报")
        }

        // G. 到点没处理自动清理
        let img4 = FDClip.sampleImage(width: 260, height: 180)
        if let r4 = FDClip.saveImageAsTodo(img4), let t4 = FDIdle.scanClips().first(where: { $0.text == r4.title }) {
            let name4 = URL(fileURLWithPath: r4.imageRel).lastPathComponent
            check(FDTodoClean.move(t4, dueAt: Date()), "到点清理：源头那一行挪走")
            let after = (try? String(contentsOf: note, encoding: .utf8)) ?? ""
            check(!after.contains(r4.title) && !after.contains("![[" + name4 + "]]"), "待办行和嵌图行一起挪走")
            let arch = (try? String(contentsOf: FDTodoClean.archiveURL, encoding: .utf8)) ?? ""
            check(arch.contains("- [-] 🖼 图片") && arch.contains("![[" + name4 + "]]"), "归档笔记里留着待办行和图")
        } else {
            check(false, "到点清理图片待办")
        }

        // H. 气泡截图 + 快捷键键帽（豆包（办公模式）· 2026-12-17）
        let bubble = FDClipBubble()
        var saved: FDClipItem?
        var todoed: FDClipItem?
        var weekly: FDClipItem?
        var asked: FDClipItem?
        bubble.onSave = { saved = $0 }
        bubble.onTodo = { todoed = $0 }
        bubble.onWeekly = { weekly = $0 }
        bubble.onAsk = { asked = $0 }
        bubble.debugShow(image: img, to: prefix + "-bubble-image.png")
        _ = wait(1.0) { false }
        let shot = prefix + "-bubble-image.png"
        check(fm.fileExists(atPath: shot) && ((try? fm.attributesOfItem(atPath: shot)[.size] as? Int) ?? 0) > 0,
              "图片气泡截图已生成")
        check(bubble.debugShownKeys.contains(.preview), "图片气泡上有「看大图」键帽")
        bubble.debugShow(longText, to: prefix + "-bubble-text.png")
        _ = wait(1.0) { false }
        check(fm.fileExists(atPath: prefix + "-bubble-text.png"), "文字气泡截图照旧能生成")
        let keys = bubble.debugShownKeys
        check([FDBubbleKey.save, .todo, .weekly, .ask, .close].allSatisfy { keys.contains($0) },
              "文字气泡上五个功能的键帽都在（\(keys.count) 个）")
        check(FDHotkeys.shared.bubbleReady(.save) && FDHotkeys.shared.bubbleReady(.ask),
              "气泡在的时候它的快捷键注册着")
        check(FDBubbleKey.save.display == "⌃⌥1" && FDBubbleKey.preview.display == "⌃⌥空格"
                && FDBubbleKey.close.display == "⌃⌥X",
              "键帽上写的是 ⌃⌥1 / ⌃⌥2 / ⌃⌥3 / ⌃⌥4 / ⌃⌥空格 / ⌃⌥X")

        // 真的往事件队列里投一个气泡热键事件：Carbon 回调 → 按签名分流 → 气泡动作（不靠真的按键）
        check(FDHotkeys.postBubbleHotKey(.weekly), "气泡热键事件投递成功")
        _ = wait(2.0) { weekly != nil }
        check(weekly != nil, "⌃⌥3 记入周报：走了一遍 Carbon 热键回调，和点按钮一样")
        check(!bubble.visible, "做完动作气泡收起")
        check(!FDHotkeys.shared.bubbleReady(.save), "气泡收起后快捷键注销，不占别的应用的按键")
        bubble.fireKey(.save)
        check(saved == nil, "气泡没在的时候按快捷键没反应")

        // 图片气泡：没有可问的文字时不该有「问猫猫」键帽；⌃⌥2 存的是图片
        bubble.debugShow(image: FDClip.sampleImage(caption: ""), to: prefix + "-bubble-image2.png")
        _ = wait(0.4) { false }
        check(!bubble.debugShownKeys.contains(.ask), "图片没带可问的文字：不画「问猫猫」键帽")
        _ = FDHotkeys.postBubbleHotKey(.todo)
        _ = wait(2.0) { todoed != nil }
        if case .image? = todoed { check(true, "⌃⌥2 存成待办：存的是这张图") }
        else { check(false, "⌃⌥2 存成待办：存的是这张图") }

        // ⌃⌥X 收起：不触发任何动作
        bubble.debugShow(longText, to: prefix + "-bubble-text2.png")
        _ = wait(0.4) { false }
        _ = FDHotkeys.postBubbleHotKey(.close)
        _ = wait(1.0) { !bubble.visible }
        check(!bubble.visible && saved == nil && asked == nil, "⌃⌥X 收起：不触发任何动作")

        // ⌃⌥1 / ⌃⌥4
        bubble.debugShow(longText, to: prefix + "-bubble-text3.png")
        _ = wait(0.4) { false }
        _ = FDHotkeys.postBubbleHotKey(.ask)
        _ = wait(2.0) { asked != nil }
        check(asked != nil && saved == nil, "⌃⌥4 问问猫猫：问的是气泡里这段文字")
        bubble.debugShow(longText, to: prefix + "-bubble-text4.png")
        _ = wait(0.4) { false }
        _ = FDHotkeys.postBubbleHotKey(.save)
        _ = wait(2.0) { saved != nil }
        check(saved != nil, "⌃⌥1 收进知识库：和点按钮一样")
        bubble.hide()

        print("clip-image-test: \(total - failed)/\(total) 通过")
        return failed == 0
    }
}
