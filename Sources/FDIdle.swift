//
//  FDIdle.swift
//  待办：只认「剪藏待办」（你自己点「存成待办」收进来的）。知识库笔记里的待办不再展示。
//
//  豆包（办公模式）· 2026-12-11 改：
//  · 只保留剪藏待办（知识库 / 生活清单 / 飞书任务都不再进列表，飞书多维表格也只同步剪藏的）
//  · 扫待办改成同步只读「00_收件箱/剪藏待办.md」，修掉「明明有待办却提示空」（以前是后台重建、先返回空缓存）
//  · 卡片跟着猫走（reposition 由渲染循环每帧调用）；每行可起 25 分钟倒计时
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
    /// 豆包（办公模式）· 2026-12-14：图片待办 —— 下一行 `![[xxx.png]]` 指到的那个文件（绝对路径）
    var image: String? = nil
}

// MARK: - 完成记录

enum FDDone {
    static var file: URL { FD.stateFile("done.jsonl") }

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
        FDTodoClock.shared.cancel(key: key(t))
        FDTodoCleaner.shared.cancel(key: key(t))       // 做了就不清了
    }

    /// 豆包（办公模式）· 2026-12-15：改标题 —— 完成记录跟着新主键走（老的那一行留着当流水）
    static func rekey(from old: String, to new: String) {
        guard old != new else { return }
        var s = all()
        guard s.contains(old) else { return }
        s.insert(new)
        cache = s
        loadedAt = Date()
        let row: [String: Any] = ["t": ISO8601DateFormatter().string(from: Date()), "key": new]
        guard let d = try? JSONSerialization.data(withJSONObject: row),
              var line = String(data: d, encoding: .utf8) else { return }
        line += "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// 顺手把源头也勾掉：知识库笔记 / 生活清单
    static func closeSource(_ t: FDTodo) {
        guard let p = FDTodoSource.path(t),
              let text = try? String(contentsOfFile: p, encoding: .utf8) else { return }

        let probe = String(t.text.prefix(18))
        var lines = text.components(separatedBy: "\n")
        guard let i = FDTodoSource.line(in: text, probe: probe, open: true) else { return }
        // 记完成日期，周报才能只统计本周干的
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        let stamp = " ✅" + df.string(from: Date())
        lines[i] = lines[i].replacingOccurrences(of: "- [ ]", with: "- [x]") + stamp
        let out = lines.joined(separator: "\n")
        try? out.write(toFile: p, atomically: true, encoding: .utf8)
        FD.log("已勾掉源头：\(t.noteTitle.isEmpty ? p : t.noteTitle)")
    }

    /// 豆包（办公模式）· 2026-12-14：待办流程里「重新打开」用 —— 从完成记录撤掉，并把源头那一行还原成未勾
    static func unmark(_ t: FDTodo) {
        let k = key(t)
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            let keep = text.split(separator: "\n").filter { line in
                guard let d = line.data(using: .utf8),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let kk = o["key"] as? String else { return true }
                return kk != k
            }
            let out = keep.isEmpty ? "" : keep.joined(separator: "\n") + "\n"
            try? out.write(to: file, atomically: true, encoding: .utf8)
        }
        cache = nil
        loadedAt = .distantPast
        if let p = FDTodoSource.path(t),
           let text = try? String(contentsOfFile: p, encoding: .utf8) {
            let probe = String(t.text.prefix(18))
            var lines = text.components(separatedBy: "\n")
            if let i = lines.firstIndex(where: { $0.contains("- [x]") && $0.contains(probe) }) {
                var l = lines[i].replacingOccurrences(of: "- [x]", with: "- [ ]")
                l = l.replacingOccurrences(of: #" ✅\d{4}-\d{2}-\d{2}"#, with: "", options: .regularExpression)
                l = l.replacingOccurrences(of: #" · 结论：.*$"#, with: "", options: .regularExpression)
                lines[i] = l
                try? lines.joined(separator: "\n").write(toFile: p, atomically: true, encoding: .utf8)
            }
        }
        FDIdle.shared.invalidateCaches()
        FD.log("已重新打开：\(t.noteTitle.isEmpty ? t.text : t.noteTitle)")
    }
}

// MARK: - 空闲检测

final class FDIdle {
    static let shared = FDIdle()

    /// 豆包（办公模式）· 2026-12-10：飞书接入用 —— 已转办给别人的待办不再进列表
    static var filterOut: ((FDTodo) -> Bool)?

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
        let f = FDClip.vaultInbox.appendingPathComponent("剪藏待办.md")
        let exists = FileManager.default.fileExists(atPath: f.path)
        FD.log("待办源：\(f.path)（\(exists ? "存在" : "不存在")）")
        _ = scanTodos()
    }

    /// 勾掉一条之后要让缓存失效，否则卡片还显示旧的
    func invalidateCaches() {
        lifeCache = []; lifeAt = .distantPast
        feishuCache = []; feishuAt = .distantPast
        cachedTodos = []; cachedAt = .distantPast
    }

    /// 手动要一次（菜单里点）
    func fireNow() { onIdle?(scanTodos()) }

    // MARK: 扫待办（只认剪藏）

    private static let todoRe = try! NSRegularExpression(pattern: #"^[ \t]*[-*][ \t]+\[[ ]\][ \t]+(\S.{2,})"#,
                                                         options: [.anchorsMatchLines])

    /// 同步扫：只读「00_收件箱」里文件名带「剪藏待办」的笔记 + 飞书收进来的「@我 / 私聊」，毫秒级，不会出现「先返回空缓存」
    func scanTodos() -> [FDTodo] {
        if Date().timeIntervalSince(cachedAt) < 1.5, !cachedTodos.isEmpty { return cachedTodos }
        let out = FDIdle.openTodos()
        cachedTodos = out
        cachedAt = Date()
        return out
    }

    /// 全部待办（思维宫殿的待办页用）
    func allTodos() -> [FDTodo] { scanTodos() }

    /// 现在挂着的待办 = 剪藏待办 + 飞书收进来的（豆包（办公模式）· 2026-12-11）
    /// 飞书的只存本地、不进多维表格：多维表格同步只认 scanClips()。
    static func openTodos() -> [FDTodo] { scanClips() + FDLarkInbox.todos() }

    static func scanClips() -> [FDTodo] {
        let fm = FileManager.default
        let vault = MPIndex.vault
        let inbox = FDClip.vaultInbox
        guard let en = fm.enumerator(at: inbox,
                                     includingPropertiesForKeys: [.contentModificationDateKey],
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [FDTodo] = []
        for case let u as URL in en {
            guard u.pathExtension.lowercased() == "md", u.lastPathComponent.contains("剪藏待办") else { continue }
            guard let text = try? String(contentsOf: u, encoding: .utf8) else { continue }
            let mtime = (try? u.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? .distantPast
            let rel = u.path.replacingOccurrences(of: vault.path + "/", with: "")
            out += parse(text: text,
                         rel: rel,
                         title: u.deletingPathExtension().lastPathComponent,
                         mtime: mtime,
                         source: "剪藏")
        }
        return out
    }

    /// 豆包（办公模式）· 2026-12-14：图片待办下面缩进的那一行 `![[文件名]]`（只认「🖼」开头的任务）
    private static let embedRe = try! NSRegularExpression(pattern: #"^[ \t]*!\[\[([^\]\|]+)(\|[^\]]+)?\]\][ \t]*$"#)

    /// 图片待办对应的图片文件：先看收件箱的「剪藏图片」，再看笔记所在目录，最后按库根目录找
    static func imagePath(after range: NSRange, in ns: NSString, noteRel: String) -> String? {
        let lineEnd = NSMaxRange(ns.lineRange(for: range))
        guard lineEnd < ns.length else { return nil }
        let next = ns.lineRange(for: NSRange(location: lineEnd, length: ns.length - lineEnd))
        let line = ns.substring(with: next)
        let lns = line as NSString
        guard let m = embedRe.firstMatch(in: line, range: NSRange(location: 0, length: lns.length)) else { return nil }
        let name = lns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/") else { return nil }
        let fm = FileManager.default
        let vault = MPIndex.vault
        let candidates = [
            FDClip.imageDir.appendingPathComponent(name),
            vault.appendingPathComponent(noteRel).deletingLastPathComponent().appendingPathComponent(name),
            vault.appendingPathComponent(name)
        ]
        return candidates.first { fm.fileExists(atPath: $0.path) }?.path
    }

    /// 把一篇笔记里的 `- [ ] xxx` 解析成待办；已完成 / 被过滤掉的不返回
    static func parse(text: String, rel: String, title: String, mtime: Date, source: String, limit: Int = 400) -> [FDTodo] {
        let ns = text as NSString
        var out: [FDTodo] = []
        todoRe.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, stop in
            guard let m else { return }
            var s = ns.substring(with: m.range(at: 1))
            s = s.replacingOccurrences(of: #"\[\[([^\]\|]+)(\|[^\]]+)?\]\]"#, with: "$1",
                                       options: .regularExpression)
            s = s.replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespaces)
            if s.count > 4 {
                var cand = FDTodo(text: s, noteRel: rel, noteTitle: title, modified: mtime)
                cand.source = source
                if s.hasPrefix("🖼") { cand.image = imagePath(after: m.range, in: ns, noteRel: rel) }
                if !FDDone.isDone(cand), !FDTodoFlow.shared.isCancelled(cand), FDIdle.filterOut?(cand) != true { out.append(cand) }
            }
            if out.count >= limit { stop.pointee = true }
        }
        return out
    }

    /// 只给剪藏待办，按笔记里的先后顺序；同一条线索只给一条（豆包（办公模式）· 2026-12-15：空闲弹出的卡片也用聚合后的）
    func pick(_ n: Int = 3) -> [FDTodo] {
        Array(FDTodoThreads.shared.representatives(scanTodos()).prefix(n))
    }

    // MARK: 旧来源（已不进待办列表，只留给自检与旧脚本）

    /// 全库扫（慢）：只留给 `--lark-todos-keys` 之类的自检，列表与同步都不再用
    static func scanVault() -> [FDTodo] {
        let fm = FileManager.default
        let vault = MPIndex.vault
        guard let en = fm.enumerator(at: vault,
                                     includingPropertiesForKeys: [.contentModificationDateKey],
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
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
            out += parse(text: text,
                         rel: rel,
                         title: u.deletingPathExtension().lastPathComponent,
                         mtime: mtime,
                         source: rel.contains("剪藏待办") ? "剪藏" : "知识库")
            if out.count >= 400 { break }
        }
        out.sort { $0.modified > $1.modified }
        return out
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

    // MARK: 飞书（旧脚本生成的文件）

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
    private var rowViews: [FDTodoRow] = []
    private var hideWork: DispatchWorkItem?
    private var lastRowRefresh = Date.distantPast
    private var shownTitle: String?

    static let w: CGFloat = 400

    var onOpen: ((FDTodo) -> Void)?
    /// 点 ⏱：起 / 取消 25 分钟倒计时
    var onClock: ((FDTodo) -> Void)?

    /// 这一行代表一条线索时：线索名 + 归在一起的待办（还没做完的成员）；不是线索就是 nil
    /// 豆包（办公模式）· 2026-12-15：跟清单 / 看板一个口径
    private static func threadInfo(of t: FDTodo, in todos: [FDTodo],
                                   th: FDTodoThreads) -> (title: String?, line: String?) {
        guard FDTodoThreads.collapsed else { return (nil, nil) }
        guard let tr = th.thread(ofKey: FDDone.key(t)), tr.members.count >= 2 else { return (nil, nil) }
        let done = FDDone.all()
        var texts: [String] = []
        for m in tr.members where !done.contains(m.key) {
            texts.append(todos.first(where: { FDDone.key($0) == m.key })?.text ?? m.text)
        }
        if texts.isEmpty { texts = [t.text] }
        return (tr.title, "🧵 线索 · \(tr.members.count) 条：" + texts.joined(separator: " / "))
    }

    /// keepTimer = true 时不自动收起（手动叫出来的）；title 传 nil 用默认标题
    func show(_ todos: [FDTodo], near anchor: NSRect, keepTimer: Bool = false, title: String? = nil) {
        hideWork?.cancel()
        // 豆包（办公模式）· 2026-12-15：卡片也用聚合后的 —— 同一条线索只留一条（代表），行上显示线索名和它归在一起的待办
        let th = FDTodoThreads.shared
        let list = th.representatives(todos)
        let infos = list.map { FDTodoPanel.threadInfo(of: $0, in: todos, th: th) }
        let hasThread = infos.contains { $0.title != nil }
        rows = list
        shownTitle = title
        lastAnchor = anchor
        if panel == nil { build() }
        guard let panel, let root = panel.contentView else { return }
        root.subviews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll()

        let headH: CGFloat = 42
        let footH: CGFloat = 26
        let rowW = FDTodoPanel.w - 20
        let gap: CGFloat = 4
        // 豆包（办公模式）· 2026-12-11：每行按正文实际行数算高度，正文整段折行、不再截断；太高就出滚动条
        let heights = zip(list, infos).map {
            FDTodoRow.height(for: $0.0, width: rowW, title: $0.1.title, threadLine: $0.1.line)
        }
        let rowsH = heights.reduce(0, +) + gap * CGFloat(list.count) + 2
        let full = headH + rowsH + footH
        let h = list.isEmpty ? headH + 44 + footH : min(full, FDTodoPanel.maxHeight(near: anchor))
        scrolling = !list.isEmpty && full > h + 0.5

        let defaultHead = list.isEmpty
            ? "待办"
            : (keepTimer ? "待办 · 剪藏 + 飞书" : "歇了 \(FDIdle.shared.minutes) 分钟，这几件还挂着")
        let head = NSTextField(labelWithString: title ?? defaultHead)
        head.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        head.textColor = MPSkin.active.text
        head.lineBreakMode = .byTruncatingTail
        head.frame = NSRect(x: 16, y: h - 30, width: FDTodoPanel.w - 50, height: 18)
        root.addSubview(head)

        if list.isEmpty {
            let e = NSTextField(labelWithString: "没有没勾的待办。复制内容后点「存成待办」，或按 ⌃⌥T 直接记一条；飞书里 @你 或私聊你的消息会自动收进来。")
            e.font = NSFont.systemFont(ofSize: 11.5)
            e.textColor = MPSkin.active.text2
            e.lineBreakMode = .byWordWrapping
            e.frame = NSRect(x: 16, y: h - 30 - 34, width: FDTodoPanel.w - 32, height: 30)
            root.addSubview(e)
        } else {
            func makeRow(_ i: Int, _ t: FDTodo, _ frame: NSRect) -> FDTodoRow {
                let btn = FDTodoRow(frame: frame, todo: t, index: i,
                                    title: infos[i].title, threadLine: infos[i].line)
                btn.onTap = { [weak self] in
                    self?.onOpen?(t)
                    self?.hide()
                }
                btn.onComplete = { [weak self] in self?.complete(t) }
                btn.onClock = { [weak self] in self?.onClock?(t) }
                // 豆包（办公模式）· 2026-12-15：点缩略图 = 在应用内开大图预览，卡片收起
                btn.onPreview = { [weak self] in
                    _ = FDImagePreview.open(path: t.image ?? "")
                    self?.hide()
                }
                rowViews.append(btn)
                return btn
            }
            if scrolling {
                // 行太多：卡片高度封顶，行放进滚动视图里（原点在左上）
                let sv = NSScrollView(frame: NSRect(x: 0, y: footH, width: FDTodoPanel.w, height: h - headH - footH))
                sv.drawsBackground = false
                sv.borderType = .noBorder
                sv.hasVerticalScroller = true
                sv.autohidesScrollers = true
                sv.scrollerStyle = .overlay
                let doc = FDTodoDocView(frame: NSRect(x: 0, y: 0, width: FDTodoPanel.w, height: rowsH))
                doc.wantsLayer = true
                sv.documentView = doc
                root.addSubview(sv)
                var y: CGFloat = 0
                for (i, t) in list.enumerated() {
                    doc.addSubview(makeRow(i, t, NSRect(x: 10, y: y, width: rowW, height: heights[i])))
                    y += heights[i] + gap
                }
            } else {
                var top = h - headH - 2
                for (i, t) in list.enumerated() {
                    let hh = heights[i]
                    root.addSubview(makeRow(i, t, NSRect(x: 10, y: top - hh, width: rowW, height: hh)))
                    top -= hh + gap
                }
            }
        }

        // 右上角关闭
        let closeBtn = NSButton(frame: NSRect(x: FDTodoPanel.w - 32, y: h - 32, width: 22, height: 22))
        closeBtn.title = ""
        closeBtn.isBordered = false
        closeBtn.bezelStyle = .inline
        closeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")
        closeBtn.contentTintColor = MPSkin.active.text3
        closeBtn.target = self
        closeBtn.action = #selector(closeTapped)
        root.addSubview(closeBtn)

        let cleaning = list.contains { FDTodoCleaner.shared.remaining(FDDone.key($0)) != nil }
        // 豆包（办公模式）· 2026-12-15：有图片待办时点文字或缩略图直接预览大图
        let openHint = list.contains { $0.image != nil } ? "点文字＝跳过去 / 点图预览" : "点文字＝跳过去"
        // 豆包（办公模式）· 2026-12-15：这一行代表一条线索时，勾掉是整条线索一起做完
        let doneHint = hasThread ? "点方框＝整条线索一起做完" : "点方框＝做完了"
        let foot = NSTextField(labelWithString: cleaning
            ? "🔴 到点没处理，倒计时走完就自动清理 · \(doneHint)"
            : "\(doneHint) · \(openHint) · 点 ⏱＝25 分钟倒计时（再点取消）")
        foot.font = NSFont.systemFont(ofSize: 10)
        foot.textColor = MPSkin.active.text3
        foot.frame = NSRect(x: 16, y: 8, width: FDTodoPanel.w - 32, height: 14)
        root.addSubview(foot)

        panelH = h
        place(anchor: anchor)
        panel.orderFrontRegardless()

        // 兜底跟随（渲染循环暂停时也能跟上）
        followTimer?.invalidate()
        followTimer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.reposition() }
        if let t = followTimer { RunLoop.main.add(t, forMode: .common) }

        if !keepTimer {
            let w = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: w)
        }
    }

    /// 跟着猫走：AppDelegate 的渲染循环每帧调一次；有倒计时在跑时每秒刷新一次行
    func reposition() {
        guard let p = panel, p.isVisible else { return }
        if let a = anchorProvider?(), a != .zero {
            lastAnchor = a
            place(anchor: a)
        }
        if (FDTodoClock.shared.hasActive || FDTodoCleaner.shared.hasPending),
           Date().timeIntervalSince(lastRowRefresh) >= 1 {
            lastRowRefresh = Date()
            rowViews.forEach { $0.needsDisplay = true }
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
    /// 行太多时为 true：行在滚动视图里
    private(set) var scrolling = false
    /// 当前卡片高度（自检用）
    var height: CGFloat { panelH }
    /// 自检用：底板底色的不透明度（1 = 完全不透明）
    var debugFillAlpha: CGFloat {
        guard let c = panel?.contentView?.layer?.backgroundColor,
              let n = NSColor(cgColor: c) else { return -1 }
        return n.alphaComponent
    }
    /// 自检用：卡片上现在是哪几条（聚合后的）
    func debugRowKeys() -> [String] { rowViews.map { $0.debugKey } }
    /// 自检用：这一行显示的标题（代表线索时是线索名）
    func debugRowTitle(_ key: String) -> String? { rowViews.first { $0.debugKey == key }?.debugTitle }
    /// 自检用：这一行下面列出的归在一起的待办
    func debugRowThreadLine(_ key: String) -> String? { rowViews.first { $0.debugKey == key }?.debugThreadLine }

    /// 卡片最高能占多少：不超过所在屏幕的可见高度（留 24pt），也不超过 720
    static func maxHeight(near anchor: NSRect) -> CGFloat {
        let sc = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? NSScreen.main
        let vh = sc?.visibleFrame.height ?? 900
        return max(220, min(vh - 24, 720))
    }

    /// 勾掉：记进已完成 + 把源头也勾上 + 从卡里去掉，再问一句「要不要写处理结论」
    /// 豆包（办公模式）· 2026-12-15：这一行代表一条线索时，线索里还看得见的成员一起完成（跟清单 / 看板一个口径），
    /// 不然勾掉一条，同一条线索的下一条又冒出来
    func complete(_ t: FDTodo) {
        let open = FDIdle.openTodos()
        var members = [t]
        if FDTodoThreads.collapsed,
           let tr = FDTodoThreads.shared.thread(ofKey: FDDone.key(t)), tr.members.count >= 2 {
            let vis = Set(open.map { FDDone.key($0) })
            for m in tr.members where vis.contains(m.key) && m.key != FDDone.key(t) {
                if let mt = open.first(where: { FDDone.key($0) == m.key }) { members.append(mt) }
            }
        }
        let flow = FDTodoFlow.shared
        for mt in members {
            if flow.issue(FDDone.key(mt)) != nil {
                flow.setStatus(.done, key: FDDone.key(mt))
            } else {
                FDDone.mark(mt)
                FDDone.closeSource(mt)
            }
            FD.log("完成待办：\(mt.text.prefix(24))")
        }
        FDIdle.shared.invalidateCaches()
        rows.removeAll { FDDone.key($0) == FDDone.key(t) }
        if rows.isEmpty {
            hide()
        } else {
            show(rows, near: lastAnchor, keepTimer: true, title: shownTitle)
        }
        FDConclusionPanel.shared.ask(t)
    }

    /// 外面（到点自动清理 / 飞书同步）把列表改了：把还在的留下重新摆一遍
    func refresh() {
        guard visible else { return }
        let th = FDTodoThreads.shared
        let open = th.representatives(FDIdle.openTodos())
        let keys = Set(open.map { FDDone.key($0) })
        var keep = rows.filter { keys.contains(FDDone.key($0)) }
        // 豆包（办公模式）· 2026-12-15：代表被清掉了 → 同一条线索换一条还看得见的来代表
        for r in rows where !keys.contains(FDDone.key(r)) {
            guard let tr = th.thread(ofKey: FDDone.key(r)) else { continue }
            if let next = open.first(where: { o in tr.members.contains { $0.key == FDDone.key(o) } }),
               !keep.contains(where: { FDDone.key($0) == FDDone.key(next) }) {
                keep.append(next)
            }
        }
        if keep.count == rows.count {
            rowViews.forEach { $0.needsDisplay = true }
        } else if keep.isEmpty {
            hide()
        } else {
            show(keep, near: lastAnchor, keepTimer: true, title: shownTitle)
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
        p.contentView = host
        panel = p
        applySkin()
        // 豆包（办公模式）· 2026-12-11：皮肤模板换了 → 卡片跟着重画
        NotificationCenter.default.addObserver(forName: .mpSkinChanged, object: nil, queue: .main) { [weak self] _ in
            self?.skinChanged()
        }
        // 豆包（办公模式）· 2026-12-15：线索变了（并线索 / 重新起名）→ 卡片开着就按聚合后的重摆一遍
        NotificationCenter.default.addObserver(forName: FDTodoThreads.changed, object: nil, queue: .main) { [weak self] _ in
            self?.threadsChanged()
        }
    }

    private func threadsChanged() {
        guard visible else { return }
        let auto = hideWork != nil
        show(rows, near: lastAnchor, keepTimer: !auto, title: shownTitle)
    }

    /// 底板跟着思维宫殿的皮肤模板走（液态玻璃 · 浅色 / 深色）
    private func applySkin() {
        guard let panel, let host = panel.contentView else { return }
        let t = MPSkin.active
        panel.appearance = NSAppearance(named: t.isDark ? .darkAqua : .aqua)
        // 豆包（办公模式）· 2026-12-14：待办预览改成不透明 —— 半透明时和背后的东西叠在一起看不清
        host.layer?.backgroundColor = t.panelSolid.cgColor
        host.layer?.cornerRadius = t.panelRadius
        host.layer?.borderWidth = 1
        host.layer?.borderColor = t.panelStroke.cgColor
    }

    private func skinChanged() {
        applySkin()
        guard visible else { return }
        let auto = hideWork != nil
        show(rows, near: lastAnchor, keepTimer: !auto, title: shownTitle)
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

/// 行太多时卡片里的滚动文档视图：原点在左上，行从上往下排
private final class FDTodoDocView: NSView {
    override var isFlipped: Bool { true }
}

final class FDTodoRow: NSView {
    private let todo: FDTodo
    private let index: Int
    /// 豆包（办公模式）· 2026-12-15：这一行显示的正文 —— 代表一条线索时是线索的名字，否则是待办原文
    private let title: String?
    /// 豆包（办公模式）· 2026-12-15：这一行归在一起的待办（「🧵 线索 · N 条：…」），不是线索就没有
    private let threadLine: String?
    var debugKey: String { FDDone.key(todo) }
    var debugTitle: String? { title }
    var debugThreadLine: String? { threadLine }
    private var hover = false { didSet { needsDisplay = true } }
    var onTap: (() -> Void)?
    var onComplete: (() -> Void)?
    var onClock: (() -> Void)?
    /// 豆包（办公模式）· 2026-12-15：点缩略图 → 开大图预览（不设就自己在应用内开）
    var onPreview: (() -> Void)?
    /// 豆包（办公模式）· 2026-12-15：图片待办在行的右侧带一张缩略图；读不到图就没有
    private let thumb: NSImage?
    private var overBox = false { didSet { needsDisplay = true } }
    private var overClock = false { didSet { needsDisplay = true } }

    static let bodyFont = NSFont.systemFont(ofSize: 12)
    /// 缩略图那一块：边长 52，行高至少 64（上下各留 6）
    static let thumbBox: CGFloat = 52
    static let thumbBlock: CGFloat = 64

    /// 自检用：缩略图占的矩形（没图就是 nil）
    var debugThumbRect: NSRect? { thumbRect() }

    /// 正文可用宽度：左边让开勾选框，右边让开来源角标（图片行再让开缩略图）
    static func textWidth(rowWidth: CGFloat, hasImage: Bool = false) -> CGFloat {
        max(120, rowWidth - 32 - 46 - (hasImage ? thumbBox + 8 : 0))
    }

    /// 正文整段折行后占多高
    static func textHeight(for text: String, width: CGFloat, hasImage: Bool = false) -> CGFloat {
        let bb = NSAttributedString(string: text, attributes: [.font: bodyFont])
            .boundingRect(with: NSSize(width: textWidth(rowWidth: width, hasImage: hasImage),
                                       height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading])
        return max(15, ceil(bb.height))
    }

    /// 线索那一行（「🧵 线索 · N 条：…」）整段折行后占多高（豆包（办公模式）· 2026-12-15）
    static func threadHeight(for text: String, width: CGFloat, hasImage: Bool = false) -> CGFloat {
        let bb = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 9.5)])
            .boundingRect(with: NSSize(width: max(80, width - 118 - (hasImage ? thumbBox + 8 : 0)),
                                       height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading])
        return max(12, ceil(bb.height))
    }

    /// 这一行要占多高：上面留 6，下面留给笔记名一行（22）；代表线索时下面换成线索那一行（整段折行，不截断）
    static func height(for todo: FDTodo, width: CGFloat,
                       title: String? = nil, threadLine: String? = nil) -> CGFloat {
        // 豆包（办公模式）· 2026-12-15：图片待办 —— 正文让开缩略图，行高至少够放缩略图
        let hasImg = FDImagePreview.available(todo.image)
        let body = textHeight(for: (title?.isEmpty == false) ? title! : todo.text, width: width, hasImage: hasImg)
        let base: CGFloat
        if let s = threadLine, !s.isEmpty {
            base = body + threadHeight(for: s, width: width, hasImage: hasImg) + 16
        } else {
            base = 28 + body
        }
        return max(base, hasImg ? thumbBlock : 0)
    }

    init(frame: NSRect, todo: FDTodo, index: Int, title: String? = nil, threadLine: String? = nil) {
        self.todo = todo
        self.index = index
        self.title = title
        self.threadLine = threadLine
        if let p = todo.image { thumb = FDImagePreview.thumb(at: p, maxSide: 128) } else { thumb = nil }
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

    /// 勾选框：跟正文第一行对齐（左上），不跟整行居中
    private func boxRect() -> NSRect {
        NSRect(x: 8, y: bounds.maxY - 23, width: 18, height: 18)
    }

    /// 图片行：右侧那一列（来源角标 / 倒计时）往左让开缩略图
    private var sideInset: CGFloat { thumb == nil ? 0 : FDTodoRow.thumbBox + 8 }

    /// 右下角：倒计时（正在跑）或「⏱ 25′」起计时入口
    private func clockRect() -> NSRect {
        NSRect(x: bounds.maxX - 76 - sideInset, y: 4, width: 68, height: 18)
    }

    /// 豆包（办公模式）· 2026-12-15：缩略图那一块 —— 贴右侧、垂直居中
    private func thumbBoxRect() -> NSRect {
        NSRect(x: bounds.maxX - 8 - FDTodoRow.thumbBox,
               y: (bounds.height - FDTodoRow.thumbBox) / 2,
               width: FDTodoRow.thumbBox, height: FDTodoRow.thumbBox)
    }

    /// 缩略图实际占的矩形（没图就是 nil）
    private func thumbRect() -> NSRect? {
        guard let thumb else { return nil }
        let box = thumbBoxRect()
        let fr = FDImagePreview.fit(size: thumb.size, in: box.insetBy(dx: 1, dy: 1).size)
        return NSRect(x: box.minX + fr.minX, y: box.minY + fr.minY, width: fr.width, height: fr.height)
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; overBox = false; overClock = false }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        overBox = boxRect().contains(p)
        overClock = clockRect().contains(p)
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if boxRect().contains(p) {
            onComplete?()
        } else if clockRect().contains(p) {
            onClock?()
        } else if thumbRect() != nil, thumbBoxRect().contains(p) {
            // 豆包（办公模式）· 2026-12-15：点在缩略图上 = 开大图预览（不算点文字）
            if let f = onPreview { f() } else { _ = FDImagePreview.open(path: todo.image ?? "") }
        } else {
            onTap?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let key = FDDone.key(todo)
        let cleanLeft = FDTodoCleaner.shared.remaining(key)
        if cleanLeft != nil {
            MPSkin.active.red.withAlphaComponent(0.10).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        if hover {
            MPSkin.active.rowHover.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        // 勾选框
        let br = boxRect()
        let box = NSRect(x: br.midX - 6, y: br.midY - 6, width: 12, height: 12)
        let bp = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
        // 豆包（办公模式）· 2026-12-15：DawnUI 套件下勾选框是空框 #8a8a8a → 实心 #eee + 深色对勾
        if overBox {
            (MPDawn.on ? MPDawn.boxOn : MPSkin.active.green).setFill()
            bp.fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: box.minX + 3, y: box.midY))
            tick.line(to: NSPoint(x: box.midX - 0.5, y: box.minY + 3.4))
            tick.line(to: NSPoint(x: box.maxX - 3, y: box.maxY - 3.4))
            tick.lineWidth = 1.6
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            (MPDawn.on ? MPDawn.priInk : NSColor.black.withAlphaComponent(0.8)).setStroke()
            tick.stroke()
        } else {
            (MPDawn.on ? MPDawn.boxRing : MPSkin.active.text3).setStroke()
            bp.lineWidth = 1.2
            bp.stroke()
        }

        let accent: NSColor = {
            if todo.source == "飞书" {
                switch todo.urgency {
                case "high": return MPSkin.active.amber
                case "low": return MPSkin.active.text3
                default: return MPSkin.active.cyan
                }
            }
            let palette: [NSColor] = [MPSkin.active.cyan, MPSkin.active.accent, MPSkin.active.violet]
            return palette[index % palette.count]
        }()
        accent.setFill()
        NSBezierPath(ovalIn: NSRect(x: box.midX - 2.5, y: box.midY - 2.5, width: 5, height: 5)).fill()

        // 正文：整段折行显示（豆包（办公模式）· 2026-12-11：不再截断成一行）
        let a: [NSAttributedString.Key: Any] = [
            .font: FDTodoRow.bodyFont,
            .foregroundColor: MPSkin.active.text.withAlphaComponent(hover ? 1 : 0.86)
        ]
        let bodyText = (title?.isEmpty == false) ? title! : todo.text
        let hasImg = thumb != nil
        let bodyH = FDTodoRow.textHeight(for: bodyText, width: bounds.width, hasImage: hasImg)
        NSAttributedString(string: bodyText, attributes: a)
            .draw(with: NSRect(x: 32, y: bounds.height - 6 - bodyH,
                               width: FDTodoRow.textWidth(rowWidth: bounds.width, hasImage: hasImg), height: bodyH + 2),
                  options: [.usesLineFragmentOrigin, .usesFontLeading])

        if let s = threadLine, !s.isEmpty {
            // 代表线索：下面列出归在一起的待办（整段折行，不截断）
            let sh = FDTodoRow.threadHeight(for: s, width: bounds.width, hasImage: hasImg)
            NSAttributedString(string: s, attributes: [
                .font: NSFont.systemFont(ofSize: 9.5),
                .foregroundColor: MPSkin.active.text2
            ])
            .draw(with: NSRect(x: 32, y: bounds.height - 6 - bodyH - 4 - sh,
                               width: max(80, bounds.width - 118 - sideInset), height: sh + 2),
                  options: [.usesLineFragmentOrigin, .usesFontLeading])
        } else {
            var n = todo.noteTitle
            let noteRoom = bounds.width - 118 - sideInset          // 右下角留给倒计时（图片行再让开缩略图）
            while n.count > 4 {
                let w = NSAttributedString(string: n, attributes: [.font: NSFont.systemFont(ofSize: 9.5)]).size().width
                if w <= noteRoom { break }
                n = String(n.dropLast())
            }
            if n != todo.noteTitle { n = String(n.dropLast()) + "…" }
            let b: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9.5),
                .foregroundColor: MPSkin.active.text3
            ]
            NSAttributedString(string: n, attributes: b)
                .draw(at: NSPoint(x: 32, y: 4))
        }

        // 右上角标来源
        let hasBadge = todo.source != "知识库"
        if hasBadge {
            let label = todo.source
            let tag = NSRect(x: bounds.maxX - 38 - sideInset, y: bounds.maxY - 17, width: 32, height: 14)
            let color: NSColor = label == "飞书" ? NSColor(srgbRed: 0.20, green: 0.42, blue: 0.95, alpha: 0.9)
                              : label == "任务" ? NSColor(srgbRed: 0.16, green: 0.55, blue: 0.42, alpha: 0.92)
                              : label == "剪藏" ? NSColor(srgbRed: 0.62, green: 0.42, blue: 0.10, alpha: 0.94)
                              : label == FDLarkInbox.sourceAt ? NSColor(srgbRed: 0.20, green: 0.42, blue: 0.95, alpha: 0.9)
                              : label == FDLarkInbox.sourceDM ? NSColor(srgbRed: 0.16, green: 0.55, blue: 0.42, alpha: 0.92)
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

        // 右下角：倒计时
        let cr = clockRect()
        if let rem = FDTodoClock.shared.remaining(key) {
            let pill = NSBezierPath(roundedRect: cr, xRadius: 6, yRadius: 6)
            MPSkin.active.amber.withAlphaComponent(overClock ? 0.32 : 0.2).setFill()
            pill.fill()
            let s = NSAttributedString(string: "⏱ " + FDTodoClock.fmt(rem),
                                       attributes: [
                                        .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
                                        .foregroundColor: MPSkin.active.amber
                                       ])
            let bb = s.boundingRect(with: cr.size, options: .usesLineFragmentOrigin)
            s.draw(at: NSPoint(x: cr.midX - bb.width / 2, y: cr.midY - bb.height / 2))
        } else if let rem = cleanLeft {
            // 到点没处理：宽限期倒计时，走完自动清理
            let pill = NSBezierPath(roundedRect: cr, xRadius: 6, yRadius: 6)
            MPSkin.active.red.withAlphaComponent(overClock ? 0.34 : 0.22).setFill()
            pill.fill()
            let s = NSAttributedString(string: "🧹 " + FDTodoClock.fmt(rem),
                                       attributes: [
                                        .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
                                        .foregroundColor: MPSkin.active.red
                                       ])
            let bb = s.boundingRect(with: cr.size, options: .usesLineFragmentOrigin)
            s.draw(at: NSPoint(x: cr.midX - bb.width / 2, y: cr.midY - bb.height / 2))
        } else if hover {
            let s = NSAttributedString(string: "⏱ 25′",
                                       attributes: [
                                        .font: NSFont.systemFont(ofSize: 10),
                                        .foregroundColor: MPSkin.active.text.withAlphaComponent(overClock ? 0.8 : 0.45)
                                       ])
            let bb = s.boundingRect(with: cr.size, options: .usesLineFragmentOrigin)
            s.draw(at: NSPoint(x: cr.midX - bb.width / 2, y: cr.midY - bb.height / 2))
        }

        // 豆包（办公模式）· 2026-12-15：图片待办的缩略图（点在上面开大图预览）
        if let ti = thumb, let tr = thumbRect() {
            let shape = NSBezierPath(roundedRect: tr, xRadius: 5, yRadius: 5)
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            ti.draw(in: tr, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                    hints: [.interpolation: NSImageInterpolation.high])
            NSGraphicsContext.restoreGraphicsState()
            (hover ? MPSkin.active.accent : MPSkin.active.text3.withAlphaComponent(0.5)).setStroke()
            shape.lineWidth = 1
            shape.stroke()
        }
    }
}
