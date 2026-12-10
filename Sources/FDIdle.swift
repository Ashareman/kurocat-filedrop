//
//  FDIdle.swift
//  键盘空闲 N 分钟后，从知识库里挑几条没勾的待办递过来。
//

import AppKit

struct FDTodo {
    let text: String
    let noteRel: String
    let noteTitle: String
    let modified: Date
    var link: String? = nil
    var source: String = "知识库"
    var urgency: String = "mid"
}

// MARK: - 完成记录

enum FDDone {
    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/done.jsonl")
    }

    static func key(_ t: FDTodo) -> String {
        "\(t.source)|\(t.text)|\(t.noteRel)|\(t.noteTitle)"
    }

    private static var cache: Set<String>?
    private static var loadedAt = Date.distantPast

    static func all() -> Set<String> {
        if let c = cache, Date().timeIntervalSince(loadedAt) < 30 { return c }
        var s = Set<String>()
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                if let d = line.data(using: .utf8),
                   let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let k = o["key"] as? String { s.insert(k) }
            }
        }
        cache = s; loadedAt = Date()
        return s
    }

    static func isDone(_ t: FDTodo) -> Bool { all().contains(key(t)) }

    static func mark(_ t: FDTodo) {
        let row: [String: Any] = ["t": ISO8601DateFormatter().string(from: Date()), "key": key(t)]
        guard let d = try? JSONSerialization.data(withJSONObject: row),
              var s = String(data: d, encoding: .utf8) else { return }
        s += "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile(); h.write(s.data(using: .utf8)!); try? h.close()
        } else {
            try? s.write(to: file, atomically: true, encoding: .utf8)
        }
        cache = all().union([key(t)])
        loadedAt = Date()
        FDIdle.shared.invalidateCaches()
    }

    /// 顺手把源头也勾掉：知识库笔记 / 生活清单
    static func closeSource(_ t: FDTodo) {
        let fm = FileManager.default
        var path: String?
        if t.source == "生活" {
            path = FDIdle.lifeFile.path
        } else if !t.noteRel.isEmpty {
            path = MPIndex.vault.appendingPathComponent(t.noteRel).path
        }
        guard let p = path, let text = try? String(contentsOfFile: p, encoding: .utf8) else { return }

        let probe = String(t.text.prefix(18))
        var lines = text.components(separatedBy: "\n")
        for (i, l) in lines.enumerated() {
            guard l.contains("- [ ]"), l.contains(probe) else { continue }
            // 记完成日期，周报才能只统计本周干的
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            df.locale = Locale(identifier: "en_US_POSIX")
            let stamp = " ✅" + df.string(from: Date())
            lines[i] = l.replacingOccurrences(of: "- [ ]", with: "- [x]") + stamp
            let out = lines.joined(separator: "\n")
            try? out.write(toFile: p, atomically: true, encoding: .utf8)
            FD.log("已勾掉源头：\(t.noteTitle.isEmpty ? p : t.noteTitle)")
            return
        }
    }
}

// MARK: - 空闲检测

final class FDIdle {
    static let shared = FDIdle()

    /// 豆包（办公模式）· 2026-12-10：飞书接入用 —— 已转办给别人的待办不再进列表
    static var filterOut: ((FDTodo) -> Bool)?
    /// 豆包（办公模式）· 2026-12-10：飞书多维表格里直接加的待办
    static var extraTodos: (() -> [FDTodo])?

    private var lastKeyAt = Date()
    private var armed = true          // 本轮闲置是否还没提示过
    private var timer: Timer?
    private var cachedTodos: [FDTodo] = []
    private var cachedAt = Date.distantPast
    var onIdle: (([FDTodo]) -> Void)?
    var isPanelVisible: (() -> Bool)?

    var minutes: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: "FD.idleMinutes")
            return v == 0 ? 3 : v          // 0 表示没设过；关闭用 -1
        }
        set { UserDefaults.standard.set(newValue, forKey: "FD.idleMinutes") }
    }

    var enabled: Bool { minutes > 0 }
    var interval: TimeInterval { TimeInterval(max(1, minutes) * 60) }

    func start() {
        timer?.invalidate()
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        FD.log("空闲提醒：\(minutes) 分钟，已启用")
    }

    /// 每敲一次键就调
    func noteKey() {
        lastKeyAt = Date()
        armed = true
    }

    private func tick() {
        guard enabled else { return }
        guard armed else { return }
        guard Date().timeIntervalSince(lastKeyAt) >= interval else { return }
        if isPanelVisible?() == true { return }
        armed = false
        let todos = scanTodos()
        onIdle?(todos)
        FD.log("空闲 \(minutes) 分钟，给出 \(todos.count) 条待办")
    }

    func reset() { lastKeyAt = Date(); armed = true }

    /// 启动时先热一把，免得第一次弹卡片是空的
    func warmUp() {
        let v = MPIndex.vault
        let exists = FileManager.default.fileExists(atPath: v.path)
        FD.log("待办源：\(v.path)（\(exists ? "存在" : "不存在")）")
        _ = scanTodos()
        _ = scanFeishu()
        _ = scanLife()
    }

    /// 勾掉一条之后要让三个缓存都失效，否则卡片还显示旧的
    func invalidateCaches() {
        lifeCache = []; lifeAt = .distantPast
        feishuCache = []; feishuAt = .distantPast
        cachedTodos = []; cachedAt = .distantPast
    }

    /// 手动要一次（菜单里点）
    func fireNow() { onIdle?(scanTodos()) }

    // MARK: 扫待办

    private var todoBuilding = false

    /// 不在主线程扫库：过期就后台重建，本次先返回旧结果
    func scanTodos() -> [FDTodo] {
        if Date().timeIntervalSince(cachedAt) < 180, !cachedTodos.isEmpty { return cachedTodos }
        guard !todoBuilding else { return cachedTodos }
        todoBuilding = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let out = FDIdle.scanVault()
            DispatchQueue.main.async {
                self?.cachedTodos = out
                self?.cachedAt = Date()
                self?.todoBuilding = false
            }
        }
        return cachedTodos
    }

    /// 纯扫描，可在后台跑
    static func scanVault() -> [FDTodo] {
        let fm = FileManager.default
        let vault = MPIndex.vault
        guard let en = fm.enumerator(at: vault,
                                     includingPropertiesForKeys: [.contentModificationDateKey],
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let re = try! NSRegularExpression(pattern: #"^[ \t]*[-*][ \t]+\[[ ]\][ \t]+(\S.{2,})"#,
                                         options: [.anchorsMatchLines])
        var out: [FDTodo] = []

        for case let u as URL in en {
            guard u.pathExtension.lowercased() == "md" else { continue }
            let p = u.path
            guard !p.contains("/.workbuddy/"), !p.contains("/filedrop/"),
                  !p.contains("/kurocat/"), !p.contains("/90_模板/"),
                  !p.contains("/.obsidian/") else { continue }
            guard let text = try? String(contentsOf: u, encoding: .utf8) else { continue }
            let mtime = (try? u.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? .distantPast
            let rel = p.replacingOccurrences(of: vault.path + "/", with: "")
            let title = u.deletingPathExtension().lastPathComponent

            let ns = text as NSString
            re.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, stop in
                guard let m else { return }
                var s = ns.substring(with: m.range(at: 1))
                s = s.replacingOccurrences(of: #"\[\[([^\]\|]+)(\|[^\]]+)?\]\]"#, with: "$1",
                                           options: .regularExpression)
                s = s.replacingOccurrences(of: "**", with: "")
                    .trimmingCharacters(in: .whitespaces)
                if s.count > 4 {
                    var cand = FDTodo(text: s, noteRel: rel, noteTitle: title, modified: mtime)
                    if rel.contains("剪藏待办") { cand.source = "剪藏" }
                    if !FDDone.isDone(cand), FDIdle.filterOut?(cand) != true { out.append(cand) }
                }
                if out.count >= 400 { stop.pointee = true }
            }
        }
        out.sort { $0.modified > $1.modified }
        return out
    }

    /// 混着来：飞书/任务最多两条，生活清单一条，知识库补齐
    func pick(_ n: Int = 3) -> [FDTodo] {
        let feishu = scanFeishu()
        var out: [FDTodo] = []

        // 1. 你自己点「存成待办」收进来的最优先（可以同一条笔记出多条）
        let clips = scanTodos().filter { $0.source == "剪藏" }
        out += clips.prefix(min(2, n))
        if out.count >= n { return Array(out.prefix(n)) }

        // 1.5 飞书多维表格里直接加的
        if let extra = FDIdle.extraTodos?(), let first = extra.first, out.count < n { out.append(first) }
        if out.count >= n { return Array(out.prefix(n)) }

        // 2. 飞书任务
        if out.count < n { out += feishu.filter { $0.source == "任务" }.prefix(1) }
        // 3. 群里 @ 到的
        if out.count < n { out += feishu.filter { $0.source == "飞书" }.prefix(1) }
        if out.count >= n { return Array(out.prefix(n)) }

        // 4. 生活类补一条
        if let life = scanLife().first, out.count < n { out.append(life) }
        if out.count >= n { return Array(out.prefix(n)) }

        // 知识库补齐，优先非工作目录
        let prefs = ["06_培训与分享", "05_竞品与选型", "00_收件箱"]
        var pool = scanTodos()
        pool.sort { a, b in
            let pa = prefs.firstIndex { a.noteRel.hasPrefix($0) } ?? 99
            let pb = prefs.firstIndex { b.noteRel.hasPrefix($0) } ?? 99
            return pa < pb
        }
        var seen = Set<String>()
        for t in pool {
            if out.count >= n { break }
            if seen.contains(t.noteRel) { continue }
            seen.insert(t.noteRel)
            out.append(t)
        }
        return Array(out.prefix(n))
    }

    /// 生活清单：~/.filedrop/life-todos.md，自己随手加，格式就是 "- [ ] 内容"
    static var lifeFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/life-todos.md")
    }

    private var lifeCache: [FDTodo] = []
    private var lifeAt = Date.distantPast

    func scanLife() -> [FDTodo] {
        if Date().timeIntervalSince(lifeAt) < 60, !lifeCache.isEmpty { return lifeCache }
        guard let text = try? String(contentsOf: FDIdle.lifeFile, encoding: .utf8) else {
            lifeCache = []; lifeAt = Date(); return []
        }
        var out: [FDTodo] = []
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("- [ ]") else { continue }
            let body = t.replacingOccurrences(of: "- [ ]", with: "").trimmingCharacters(in: .whitespaces)
            if body.count < 2 { continue }
            var todo = FDTodo(text: body, noteRel: "", noteTitle: "生活清单", modified: Date())
            todo.source = "生活"
            if !FDDone.isDone(todo), FDIdle.filterOut?(todo) != true { out.append(todo) }
        }
        lifeCache = out
        lifeAt = Date()
        return out
    }

    // MARK: 飞书

    private var feishuCache: [FDTodo] = []
    private var feishuAt = Date.distantPast

    static var feishuFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/feishu-todos.json")
    }

    /// 读 tools/feishu_todos.py 生成的 JSON
    func scanFeishu() -> [FDTodo] {
        if Date().timeIntervalSince(feishuAt) < 120, !feishuCache.isEmpty { return feishuCache }
        guard let data = try? Data(contentsOf: FDIdle.feishuFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["items"] as? [[String: Any]] else {
            feishuCache = []; feishuAt = Date(); return []
        }
        let df = ISO8601DateFormatter()
        let gen = (obj["generated"] as? String).flatMap { df.date(from: $0) } ?? Date()
        var out: [FDTodo] = []
        for it in items {
            guard let t = it["text"] as? String, !t.isEmpty else { continue }
            var todo = FDTodo(text: t,
                              noteRel: "",
                              noteTitle: (it["note"] as? String) ?? "飞书",
                              modified: gen)
            todo.link = it["link"] as? String
            todo.source = (it["source"] as? String) ?? "飞书"
            todo.urgency = (it["urgency"] as? String) ?? "mid"
            if !FDDone.isDone(todo), FDIdle.filterOut?(todo) != true { out.append(todo) }
        }
        feishuCache = out
        feishuAt = Date()
        return out
    }
}

// MARK: - 待办卡片

final class FDTodoPanel: NSObject {
    private var panel: NSPanel?
    private var rows: [FDTodo] = []
    private var hideWork: DispatchWorkItem?

    static let w: CGFloat = 400

    var onOpen: ((FDTodo) -> Void)?

    func show(_ todos: [FDTodo], near anchor: NSRect, keepTimer: Bool = false) {
        hideWork?.cancel()
        rows = todos
        lastAnchor = anchor
        if panel == nil { build() }
        guard let panel, let root = panel.contentView else { return }
        root.subviews.forEach { $0.removeFromSuperview() }

        let headH: CGFloat = 42
        let rowH: CGFloat = 44
        let footH: CGFloat = 26
        let h = headH + CGFloat(max(todos.count, 1)) * rowH + footH

        let head = NSTextField(labelWithString: todos.isEmpty ? "歇了一会儿" : "歇了 \(FDIdle.shared.minutes) 分钟，这几件还挂着")
        head.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        head.textColor = NSColor(white: 1, alpha: 0.92)
        head.frame = NSRect(x: 16, y: h - 30, width: FDTodoPanel.w - 32, height: 18)
        root.addSubview(head)

        if todos.isEmpty {
            let e = NSTextField(labelWithString: "库里没找到没勾的待办。要么都干完了，要么该写点新东西了。")
            e.font = NSFont.systemFont(ofSize: 11.5)
            e.textColor = NSColor(white: 1, alpha: 0.55)
            e.lineBreakMode = .byWordWrapping
            e.frame = NSRect(x: 16, y: h - 30 - 34, width: FDTodoPanel.w - 32, height: 30)
            root.addSubview(e)
        } else {
            for (i, t) in todos.enumerated() {
                let y = h - headH - CGFloat(i + 1) * rowH + 6
                let btn = FDTodoRow(frame: NSRect(x: 10, y: y, width: FDTodoPanel.w - 20, height: rowH - 4),
                                    todo: t, index: i)
                btn.onTap = { [weak self] in
                    self?.onOpen?(t)
                    self?.hide()
                }
                btn.onComplete = { [weak self] in self?.complete(t) }
                root.addSubview(btn)
            }
        }

        // 右上角关闭
        let closeBtn = NSButton(frame: NSRect(x: FDTodoPanel.w - 32, y: h - 32, width: 22, height: 22))
        closeBtn.title = ""
        closeBtn.isBordered = false
        closeBtn.bezelStyle = .inline
        closeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")
        closeBtn.contentTintColor = NSColor(white: 1, alpha: 0.45)
        closeBtn.target = self
        closeBtn.action = #selector(closeTapped)
        root.addSubview(closeBtn)

        let foot = NSTextField(labelWithString: "点左边方框＝做完了 · 点文字＝跳过去 · 敲键盘收起")
        foot.font = NSFont.systemFont(ofSize: 10)
        foot.textColor = NSColor(white: 1, alpha: 0.32)
        foot.frame = NSRect(x: 16, y: 8, width: FDTodoPanel.w - 32, height: 14)
        root.addSubview(foot)

        panelH = h
        place(anchor: anchor)
        panel.orderFrontRegardless()

        // 跟着猫走：猫被拖动或自动游走时，卡片同步移动
        followTimer?.invalidate()
        followTimer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            guard let self, let p = self.panel, p.isVisible else { return }
            guard let a = self.anchorProvider?(), a != .zero else { return }
            self.lastAnchor = a
            self.place(anchor: a)
        }
        if let t = followTimer { RunLoop.main.add(t, forMode: .common) }

        if !keepTimer {
            let w = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: w)
        }
    }

    private func place(anchor: NSRect) {
        guard let panel else { return }
        let h = panelH > 0 ? panelH : 220
        var x = anchor.midX - FDTodoPanel.w / 2
        var y = anchor.maxY + 10
        if let sc = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) {
            let vf = sc.visibleFrame
            if y + h > vf.maxY { y = anchor.minY - h - 10 }
            x = min(max(x, vf.minX + 8), vf.maxX - FDTodoPanel.w - 8)
            y = min(max(y, vf.minY + 8), vf.maxY - h - 8)
        }
        let target = NSRect(x: x, y: y, width: FDTodoPanel.w, height: h)
        if !panel.frame.equalTo(target) {
            panel.setFrame(target, display: false)
        }
    }

    private var lastAnchor: NSRect = .zero
    /// 猫当前位置（由 AppDelegate 注入），卡片跟着它走
    var anchorProvider: (() -> NSRect)?
    private var followTimer: Timer?
    private var panelH: CGFloat = 0

    /// 勾掉：记进已完成 + 把源头也勾上 + 从卡里去掉
    func complete(_ t: FDTodo) {
        FDDone.mark(t)
        FDDone.closeSource(t)
        FD.log("完成待办：\(t.text.prefix(24))")
        rows.removeAll { FDDone.key($0) == FDDone.key(t) }
        if rows.isEmpty {
            hide()
        } else {
            show(rows, near: lastAnchor, keepTimer: true)
        }
    }

    @objc private func closeTapped() { hide() }

    func hide() {
        hideWork?.cancel()
        followTimer?.invalidate()
        followTimer = nil
        panel?.orderOut(nil)
        FDIdle.shared.reset()
    }

    var visible: Bool { panel?.isVisible ?? false }

    private func build() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: FDTodoPanel.w, height: 200),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let host = NSView(frame: NSRect(x: 0, y: 0, width: FDTodoPanel.w, height: 200))
        host.wantsLayer = true
        host.layer?.backgroundColor = FDTheme.panel.withAlphaComponent(0.97).cgColor
        host.layer?.cornerRadius = 13
        host.layer?.borderWidth = 1
        host.layer?.borderColor = NSColor(white: 1, alpha: 0.09).cgColor
        p.contentView = host
        panel = p
    }

    func snapshot(to path: String) {
        guard let v = panel?.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
            FD.log("待办快照 → \(path)")
        }
    }
}

// MARK: - 一行

final class FDTodoRow: NSView {
    private let todo: FDTodo
    private let index: Int
    private var hover = false { didSet { needsDisplay = true } }
    var onTap: (() -> Void)?
    var onComplete: (() -> Void)?
    private var overBox = false { didSet { needsDisplay = true } }

    init(frame: NSRect, todo: FDTodo, index: Int) {
        self.todo = todo
        self.index = index
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    private func boxRect() -> NSRect {
        NSRect(x: 8, y: bounds.midY - 9, width: 18, height: 18)
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; overBox = false }

    override func mouseMoved(with event: NSEvent) {
        overBox = boxRect().contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        if boxRect().contains(convert(event.locationInWindow, from: nil)) {
            onComplete?()
        } else {
            onTap?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if hover {
            NSColor(white: 1, alpha: 0.07).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        // 勾选框
        let box = NSRect(x: 10, y: bounds.midY - 6, width: 12, height: 12)
        let bp = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
        if overBox {
            NSColor.systemGreen.withAlphaComponent(0.9).setFill()
            bp.fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: box.minX + 3, y: box.midY))
            tick.line(to: NSPoint(x: box.midX - 0.5, y: box.minY + 3.4))
            tick.line(to: NSPoint(x: box.maxX - 3, y: box.maxY - 3.4))
            tick.lineWidth = 1.6
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            NSColor.black.withAlphaComponent(0.8).setStroke()
            tick.stroke()
        } else {
            NSColor(white: 1, alpha: 0.28).setStroke()
            bp.lineWidth = 1.2
            bp.stroke()
        }

        let accent: NSColor = {
            if todo.source == "飞书" {
                switch todo.urgency {
                case "high": return .systemOrange
                case "low": return NSColor(white: 1, alpha: 0.45)
                default: return .systemTeal
                }
            }
            let palette: [NSColor] = [.systemTeal, .systemBlue, .systemPurple]
            return palette[index % palette.count]
        }()
        accent.setFill()
        NSBezierPath(ovalIn: NSRect(x: 13.5, y: bounds.midY - 2.5, width: 5, height: 5)).fill()

        let hasBadge = todo.source != "知识库"
        let room = hasBadge ? bounds.width - 88 : bounds.width - 40
        var text = todo.text
        while text.count > 6 {
            let w = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])
                .size().width
            if w <= room { break }
            text = String(text.dropLast())
        }
        if text != todo.text { text = String(text.dropLast()) + "…" }
        let a: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor(white: 1, alpha: hover ? 1 : 0.86)
        ]
        NSAttributedString(string: text, attributes: a)
            .draw(at: NSPoint(x: 32, y: bounds.midY - 2))

        var n = todo.noteTitle
        let noteRoom = hasBadge ? bounds.width - 96 : bounds.width - 44
        while n.count > 4 {
            let w = NSAttributedString(string: n, attributes: [.font: NSFont.systemFont(ofSize: 9.5)]).size().width
            if w <= noteRoom { break }
            n = String(n.dropLast())
        }
        if n != todo.noteTitle { n = String(n.dropLast()) + "…" }
        let b: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5),
            .foregroundColor: NSColor(white: 1, alpha: 0.34)
        ]
        NSAttributedString(string: n, attributes: b)
            .draw(at: NSPoint(x: 32, y: bounds.midY - 16))

        // 右上角标来源
        if todo.source != "知识库" {
            let label = todo.source
            let tag = NSRect(x: bounds.maxX - 38, y: bounds.midY + 3, width: 32, height: 14)
            let color: NSColor = label == "飞书" ? NSColor(srgbRed: 0.20, green: 0.42, blue: 0.95, alpha: 0.9)
                              : label == "任务" ? NSColor(srgbRed: 0.16, green: 0.55, blue: 0.42, alpha: 0.92)
                              : label == "剪藏" ? NSColor(srgbRed: 0.62, green: 0.42, blue: 0.10, alpha: 0.94)
                              : NSColor(srgbRed: 0.55, green: 0.38, blue: 0.12, alpha: 0.92)
            color.setFill()
            NSBezierPath(roundedRect: tag, xRadius: 4, yRadius: 4).fill()
            let t: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 8.5, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let s = NSAttributedString(string: label, attributes: t)
            let bb = s.boundingRect(with: tag.size, options: .usesLineFragmentOrigin)
            s.draw(at: NSPoint(x: tag.midX - bb.width / 2, y: tag.midY - bb.height / 2))
        }
    }
}
