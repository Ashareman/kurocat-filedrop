//
//  FDTodoDone.swift
//  待办的两种收尾：
//  · 做完了 → 问一句「要不要写处理结论」，写了就记在源头那一行 + 本地记录里（同步时推到飞书多维表格）
//  · 倒计时到点没处理 → 先提醒，宽限期（可设）一过自动清理：这一行挪到「已清理待办」，猫和飞书都不再留它
//
//  豆包（办公模式）· 2026-12-11 新增
//

import AppKit

// MARK: - 源头在哪

enum FDTodoSource {
    /// 这条待办的源头文件（剪藏待办 / 生活清单 / 知识库笔记）
    static func path(_ t: FDTodo) -> String? {
        if t.source == "生活" { return FDIdle.lifeFile.path }
        if !t.noteRel.isEmpty { return MPIndex.vault.appendingPathComponent(t.noteRel).path }
        return nil
    }

    /// 源头文件里对应的那个复选框行（`- [ ]` / `- [x]`）
    static func line(in text: String, probe: String, open: Bool) -> Int? {
        let mark = open ? "- [ ]" : "- [x]"
        let lines = text.components(separatedBy: "\n")
        return lines.firstIndex { $0.contains(mark) && $0.contains(probe) }
    }
}

// MARK: - 处理结论

enum FDTodoConclusion {
    struct Entry {
        let at: Date
        let key: String
        let text: String
        let noteRel: String
        let noteTitle: String
        let source: String
        let conclusion: String
    }

    static var file: URL { FD.stateFile("todo-conclusions.jsonl") }

    private static var cache: [Entry]?
    private static var loadedAt = Date.distantPast

    static func all() -> [Entry] {
        if let c = cache, Date().timeIntervalSince(loadedAt) < 30 { return c }
        var out: [Entry] = []
        let iso = ISO8601DateFormatter()
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                guard let d = line.data(using: .utf8),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let c = o["c"] as? String, !c.isEmpty else { continue }
                out.append(Entry(at: (o["t"] as? String).flatMap { iso.date(from: $0) } ?? Date(),
                                 key: o["key"] as? String ?? "",
                                 text: o["text"] as? String ?? "",
                                 noteRel: o["noteRel"] as? String ?? "",
                                 noteTitle: o["noteTitle"] as? String ?? "",
                                 source: o["source"] as? String ?? "剪藏",
                                 conclusion: c))
            }
        }
        cache = out
        loadedAt = Date()
        return out
    }

    /// 记下结论：本地记录 + 源头那一行后面追加「 · 结论：xxx」
    @discardableResult
    static func save(_ t: FDTodo, _ conclusion: String) -> Bool {
        let c = oneLine(conclusion)
        guard !c.isEmpty else { return false }
        let row: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: Date()),
            "key": FDDone.key(t),
            "text": t.text,
            "noteRel": t.noteRel,
            "noteTitle": t.noteTitle,
            "source": t.source,
            "c": c
        ]
        append(row, to: file)
        writeBack(t, c)
        cache = nil
        loadedAt = .distantPast
        FD.log("处理结论已记：\(t.text.prefix(18)) → \(c.prefix(40))")
        return true
    }

    /// 压成一行（结论里换行会破坏 Markdown 列表）
    static func oneLine(_ s: String) -> String {
        s.replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 豆包（办公模式）· 2026-12-15：改标题 —— 结论流水里的主键和标题跟着换（历史结论本身不动）
    static func rekey(from old: String, to new: String, text: String) {
        guard old != new else { return }
        guard let raw = try? String(contentsOf: file, encoding: .utf8) else { return }
        var hit = false
        var out: [String] = []
        for line in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let d = line.data(using: .utf8),
                  var o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  (o["key"] as? String) == old else {
                out.append(String(line))
                continue
            }
            o["key"] = new
            o["text"] = text
            guard let e = try? JSONSerialization.data(withJSONObject: o),
                  let s = String(data: e, encoding: .utf8) else {
                out.append(String(line))
                continue
            }
            out.append(s)
            hit = true
        }
        guard hit else { return }
        try? out.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        cache = nil
        loadedAt = .distantPast
    }

    private static func writeBack(_ t: FDTodo, _ c: String) {
        guard let p = FDTodoSource.path(t),
              let text = try? String(contentsOfFile: p, encoding: .utf8) else { return }
        var lines = text.components(separatedBy: "\n")
        guard let i = FDTodoSource.line(in: text, probe: String(t.text.prefix(18)), open: false) else { return }
        guard !lines[i].contains(" · 结论：") else { return }     // 同一行只记一次
        lines[i] += " · 结论：" + c
        try? lines.joined(separator: "\n").write(toFile: p, atomically: true, encoding: .utf8)
    }

    private static func append(_ row: [String: Any], to url: URL) {
        guard let d = try? JSONSerialization.data(withJSONObject: row),
              var s = String(data: d, encoding: .utf8) else { return }
        s += "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(s.data(using: .utf8)!); try? h.close()
        } else {
            try? s.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - 清理记录与归档

enum FDTodoClean {
    /// 清理流水（被清掉的每一行都留一条）
    static var file: URL { FD.stateFile("cleaned.jsonl") }
    /// 归档笔记：到点没处理的待办都挪到这里
    static let archiveRel = "00_收件箱/已清理待办.md"
    static var archiveURL: URL { MPIndex.vault.appendingPathComponent(archiveRel) }

    private static func fmt(_ d: Date, _ f: String) -> String {
        let df = DateFormatter()
        df.dateFormat = f
        df.locale = Locale(identifier: "en_US_POSIX")
        return df.string(from: d)
    }

    static func log(_ t: FDTodo, dueAt: Date) {
        let row: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: Date()),
            "due": ISO8601DateFormatter().string(from: dueAt),
            "key": FDDone.key(t),
            "text": t.text,
            "noteRel": t.noteRel,
            "noteTitle": t.noteTitle,
            "source": t.source,
            "reason": "到点未处理"
        ]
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
    }

    /// 把源头那一行 `- [ ] 文本` 挪进归档笔记；挪成功返回 true（源头行已经不在就返回 false）
    @discardableResult
    static func move(_ t: FDTodo, dueAt: Date) -> Bool {
        // 豆包（办公模式）· 2026-12-11：飞书收进来的待办没有源头笔记，直接从本地清单里去掉并留一行归档
        if FDLarkInbox.isInbox(t) {
            FDLarkInbox.dismiss(t)
            archive(line: "- [ ] \(t.text) （\(t.noteTitle)）", dueAt: dueAt)
            return true
        }
        guard let p = FDTodoSource.path(t),
              let text = try? String(contentsOfFile: p, encoding: .utf8) else { return false }
        var lines = text.components(separatedBy: "\n")
        guard let i = FDTodoSource.line(in: text, probe: String(t.text.prefix(18)), open: true) else { return false }
        let raw = lines[i]
        // 豆包（办公模式）· 2026-12-14：图片待办下面缩进的那行嵌图跟着一起挪走，别在源头留一张没主的图
        var extra: String?
        if i + 1 < lines.count, lines[i + 1].trimmingCharacters(in: .whitespaces).hasPrefix("![[") {
            extra = lines[i + 1]
            lines.remove(at: i + 1)
        }
        lines.remove(at: i)
        try? lines.joined(separator: "\n").write(toFile: p, atomically: true, encoding: .utf8)
        archive(line: raw, dueAt: dueAt, extra: extra)
        return true
    }

    /// 归档笔记里的一行：`- [-] 文本 （⏰ 12-11 17:20 到点未处理，自动清理）`；extra 是跟着走的下一行（嵌图）
    static func archive(line: String, dueAt: Date, extra: String? = nil) {
        let fm = FileManager.default
        let url = archiveURL
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var body = line.replacingOccurrences(of: "- [ ]", with: "- [-]")
            + " （⏰ \(fmt(dueAt, "MM-dd HH:mm")) 到点未处理，自动清理）"
        if let extra { body += "\n" + extra }
        let day = fmt(dueAt, "yyyy-MM-dd")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            let head = """
            ---
            title: 已清理待办
            type: 收件箱
            tags:
              - 类型/待办
            status: 生效
            author: KuroCat（豆包（办公模式）开发）
            updated_by: KuroCat
            updated: \(day)
            ---

            # 已清理待办

            倒计时到点没处理的剪藏待办会自动挪到这里，猫和飞书都不再留它。
            想接着做：把这一行搬回「剪藏待办.md」，并把 `[-]` 改回 `[ ]`。

            ## \(day)

            \(body)

            """
            try? head.write(to: url, atomically: true, encoding: .utf8)
            return
        }
        var lines = text.components(separatedBy: "\n")
        // frontmatter 的 updated 跟着走（署名规则：谁改谁署名）
        for (i, l) in lines.enumerated() where i < 14 && l.hasPrefix("updated:") {
            lines[i] = "updated: \(fmt(Date(), "yyyy-MM-dd"))"
            break
        }
        var out = lines.joined(separator: "\n")
        if !out.hasSuffix("\n") { out += "\n" }
        if out.contains("\n## \(day)\n") {
            out += body + "\n"
        } else {
            out += "\n## \(day)\n\n" + body + "\n"
        }
        try? out.write(to: url, atomically: true, encoding: .utf8)
    }
}

// MARK: - 重新打开（把已收尾的待办放回清单）

/// 豆包（办公模式）· 2026-12-14：看板里把「已完成 / 已取消」的卡拖回前面的列时用。
/// 状态由流程那边先改回来（已完成 → 撤掉完成记录、源头那一行还原成未勾）；这里负责把源头补回清单：
/// · 飞书收进来的：重新打开那一条
/// · 笔记里的：被自动清理挪进归档笔记的整行搬回来；源头里已经没有这一行的就重新写一行
/// 返回补完之后清单里能不能扫到它
enum FDTodoRevive {

    @discardableResult
    static func restore(_ t: FDTodo) -> Bool {
        if FDLarkInbox.isInbox(t) {
            FDLarkInbox.restore(t)
        } else if let p = FDTodoSource.path(t) {
            restoreLine(t, in: p)
        }
        FDIdle.shared.invalidateCaches()
        return FDIdle.openTodos().contains { FDDone.key($0) == FDDone.key(t) }
    }

    private static func restoreLine(_ t: FDTodo, in path: String) {
        let probe = String(t.text.prefix(18))
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        if text.components(separatedBy: "\n").contains(where: { $0.contains("- [ ]") && $0.contains(probe) }) { return }

        // 1) 被自动清理挪进归档笔记的：整行搬回来
        let arch = FDTodoClean.archiveURL
        if let atext = try? String(contentsOf: arch, encoding: .utf8) {
            var alines = atext.components(separatedBy: "\n")
            if let i = alines.firstIndex(where: { $0.contains("- [-]") && $0.contains(probe) }) {
                var raw = alines[i].replacingOccurrences(
                    of: #"（⏰[^）]*到点未处理，自动清理）"#, with: "", options: .regularExpression)
                raw = raw.replacingOccurrences(of: "- [-]", with: "- [ ]")
                alines.remove(at: i)
                var embed: String?
                if i < alines.count, alines[i].trimmingCharacters(in: .whitespaces).hasPrefix("![[") {
                    embed = alines[i]
                    alines.remove(at: i)
                }
                try? alines.joined(separator: "\n").write(to: arch, atomically: true, encoding: .utf8)
                append(raw, embed: embed, t: t, to: path)
                FD.log("已从归档笔记搬回：\(t.text.prefix(24))")
                return
            }
        }

        // 2) 源头里已经没有了：重新写一行（图片待办把嵌图那行也带上）
        var embed: String?
        if let img = t.image, !img.isEmpty {
            embed = "  ![[\(URL(fileURLWithPath: img).lastPathComponent)]]"
        }
        append("- [ ] " + t.text, embed: embed, t: t, to: path)
        FD.log("已在源头重新写一行：\(t.text.prefix(24))")
    }

    private static func append(_ line: String, embed: String?, t: FDTodo, to path: String) {
        var text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        if text.isEmpty {
            // 源头笔记整个没了：现建一个最小的，署名按知识库的规矩来
            let title = t.noteTitle.isEmpty ? "剪藏待办" : t.noteTitle
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            text = """
            ---
            title: \(title)
            type: 收件箱
            tags:
              - 类型/待办
            status: 生效
            author: KuroCat（豆包（办公模式）开发）
            updated_by: KuroCat
            updated: \(df.string(from: Date()))
            ---

            # \(title)

            """
        }
        if !text.hasSuffix("\n") { text += "\n" }
        text += line + "\n"
        if let embed { text += embed + "\n" }
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
    }
}

// MARK: - 到点未处理 → 自动清理

final class FDTodoCleaner {
    static let shared = FDTodoCleaner()

    struct Pending: Codable {
        var key: String
        var text: String
        var noteRel: String
        var noteTitle: String
        var source: String
        var dueAt: Date
        var cleanAt: Date
    }

    private(set) var pending: [String: Pending] = [:]
    /// 真正清理了（主线程）：待办、源头行有没有挪成功
    var onClean: ((FDTodo, Bool) -> Void)?
    /// 列表有变化（排上 / 取消 / 清完）
    var onChange: (() -> Void)?

    private var timer: Timer?

    static var file: URL { FD.stateFile("todo-cleanup.json") }

    /// 宽限期（分钟）：0 = 到点立刻清；-1 = 不自动清；默认 10 分钟
    static var graceMinutes: Int {
        get {
            guard UserDefaults.standard.object(forKey: "FD.todoCleanGrace") != nil else { return 10 }
            return UserDefaults.standard.integer(forKey: "FD.todoCleanGrace")
        }
        set { UserDefaults.standard.set(newValue, forKey: "FD.todoCleanGrace") }
    }

    private init() { load() }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    /// 到点了：排上宽限期。宽限期关了（-1）就什么都不做
    func schedule(_ t: FDTodo, dueAt: Date, graceMinutes: Int? = nil) {
        let g = graceMinutes ?? FDTodoCleaner.graceMinutes
        guard g >= 0 else { return }
        let k = FDDone.key(t)
        pending[k] = Pending(key: k, text: t.text, noteRel: t.noteRel, noteTitle: t.noteTitle,
                             source: t.source, dueAt: dueAt,
                             cleanAt: Date().addingTimeInterval(Double(g) * 60))
        save()
        onChange?()
    }

    /// 做完了 / 又起了新的倒计时：不清了
    func cancel(key: String) {
        guard pending.removeValue(forKey: key) != nil else { return }
        save()
        onChange?()
    }

    /// 豆包（办公模式）· 2026-12-15：改标题 —— 排上的自动清理跟着新主键走
    func rekey(from old: String, to new: String, text: String) {
        guard old != new, var p = pending[old] else { return }
        pending.removeValue(forKey: old)
        p.key = new
        p.text = text
        pending[new] = p
        save()
        onChange?()
    }

    /// 关掉自动清理：排上的也一并撤掉
    func cancelAll() {
        guard !pending.isEmpty else { return }
        pending.removeAll()
        save()
        onChange?()
    }

    func remaining(_ key: String) -> TimeInterval? {
        pending[key].map { max(0, $0.cleanAt.timeIntervalSinceNow) }
    }

    var hasPending: Bool { !pending.isEmpty }

    func tick() {
        guard !pending.isEmpty else { return }
        let now = Date()
        let due = pending.values.filter { $0.cleanAt <= now }.sorted { $0.cleanAt < $1.cleanAt }
        guard !due.isEmpty else { return }
        let open = FDIdle.openTodos()
        var byKey: [String: FDTodo] = [:]
        for t in open { byKey[FDDone.key(t)] = t }
        for p in due {
            pending.removeValue(forKey: p.key)
            // 宽限期内可能已经勾掉了，或者源头那一行已经不在了
            guard !FDDone.all().contains(p.key), let t = byKey[p.key] else { continue }
            clean(t, dueAt: p.dueAt)
        }
        save()
    }

    /// 清理一条：留痕 → 源头行挪到归档 → 猫和飞书都不再留它
    func clean(_ t: FDTodo, dueAt: Date = Date()) {
        let k = FDDone.key(t)
        FDTodoClock.shared.cancel(key: k)
        FDTodoClean.log(t, dueAt: dueAt)
        let moved = FDTodoClean.move(t, dueAt: dueAt)
        FDIdle.shared.invalidateCaches()
        // 豆包（办公模式）· 2026-12-11：多维表格只管剪藏待办，飞书收进来的不在表里，不用通知
        if !FDLarkInbox.isInbox(t) { FDLarkTodos.noteCleaned(t) }
        FD.log("到点未处理，已自动清理：\(t.text.prefix(24))（\(moved ? "已挪到已清理待办" : "源头行没找到")）")
        onClean?(t, moved)
        onChange?()
    }

    private func load() {
        guard let d = try? Data(contentsOf: FDTodoCleaner.file),
              let arr = try? JSONDecoder().decode([Pending].self, from: d) else { return }
        for p in arr { pending[p.key] = p }
    }

    private func save() {
        let url = FDTodoCleaner.file
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(pending.values.sorted { $0.cleanAt < $1.cleanAt }) else { return }
        try? d.write(to: url, options: .atomic)
    }
}

// MARK: - 完成时的「要不要写处理结论」

private final class FDPillButton: NSButton {
    enum Kind { case primary, plain }

    private let kind: Kind

    init(title: String, kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        focusRingType = .none
        font = .systemFont(ofSize: 12.5, weight: .medium)
        layer?.cornerRadius = 8
        // 豆包（办公模式）· 2026-12-15：DawnUI 套件下：主按钮 = 底 #ececec + 字 #111；次要按钮 = s3 + ln3 描边
        switch kind {
        case .primary:
            layer?.backgroundColor = (MPDawn.on ? MPDawn.pri : MPSkin.active.accent).cgColor
            contentTintColor = MPDawn.on ? MPDawn.priInk : MPSkin.active.onAccent
        case .plain:
            layer?.backgroundColor = (MPDawn.on ? MPDawn.s3 : MPSkin.active.buttonFill).cgColor
            layer?.borderWidth = 1
            layer?.borderColor = (MPDawn.on ? MPDawn.ln3 : MPSkin.active.buttonStroke).cgColor
            contentTintColor = MPDawn.on ? MPDawn.tx : MPSkin.active.text
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { alphaValue = isHighlighted ? 0.7 : 1 } }
}

private final class FDCountdownBar: NSView {
    var fraction: CGFloat = 1 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width * max(0, min(1, fraction))
        MPSkin.active.accent.withAlphaComponent(0.85).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: w, height: bounds.height)).fill()
    }
}

private final class FDNoteTextView: NSTextView {
    var onCancel: (() -> Void)?
    var onSubmit: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?(); return }                      // Esc
        if event.modifierFlags.contains(.command), event.keyCode == 36 || event.keyCode == 76 {
            onSubmit?(); return                                               // ⌘↵
        }
        super.keyDown(with: event)
    }
}

final class FDConclusionPanel: NSObject, NSTextViewDelegate {
    static let shared = FDConclusionPanel()

    private var panel: FDKeyPanel?
    private var todo: FDTodo?
    private var timer: Timer?
    private var deadline = Date.distantFuture
    private var writing = false
    private var panelH: CGFloat = 0
    private var anchor: NSRect = .zero
    private var textView: FDNoteTextView?
    private var placeholder: NSTextField?
    private var countLabel: NSTextField?
    private var bar: FDCountdownBar?
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下倒计时是进度环 + 秒数
    private var ring: MPDawnRing?

    /// 猫在哪，浮窗就靠在哪（由 AppDelegate 注入）
    var anchorProvider: (() -> NSRect)?
    /// 结论存好了
    var onSaved: ((FDTodo, String) -> Void)?

    static let w: CGFloat = 400

    /// 问一句之后多久自动收起（秒）；默认 20
    static var askSeconds: TimeInterval {
        if let o = askSecondsOverride { return o }
        let v = UserDefaults.standard.double(forKey: "FD.todoDoneAskSeconds")
        return v > 0 ? v : 20
    }
    /// 只给命令行自检用：改这个就不碰真实设置
    static var askSecondsOverride: TimeInterval?

    var visible: Bool { panel?.isVisible ?? false }

    /// 做完了，问一句。`rect` 不传就靠猫
    func ask(_ t: FDTodo, near rect: NSRect? = nil) {
        todo = t
        writing = false
        if let rect { anchor = rect }
        else if let a = anchorProvider?(), a != .zero { anchor = a }
        if anchor == .zero {
            let f = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            anchor = NSRect(x: f.midX - 80, y: f.midY - 80, width: 160, height: 160)
        }
        rebuild()
        deadline = Date().addingTimeInterval(FDConclusionPanel.askSeconds)
        timer?.invalidate()
        let tm = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
        tick()
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        todo = nil
        panel?.orderOut(nil)
    }

    /// 自检用：直接进「写结论」这一面
    func debugWrite(_ t: FDTodo, near rect: NSRect? = nil) {
        ask(t, near: rect)
        writing = true
        rebuild()
    }

    func snapshot(to path: String) {
        guard let v = panel?.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
        }
    }

    // MARK: 搭建

    private func rebuild() {
        if panel == nil { build() }
        guard let p = panel, let root = p.contentView, let t = todo else { return }
        root.subviews.forEach { $0.removeFromSuperview() }
        textView = nil; placeholder = nil; countLabel = nil; bar = nil; ring = nil

        let w = FDConclusionPanel.w
        // 豆包（办公模式）· 2026-12-11：待办正文整段折行显示（最多 6 行），弹窗跟着变高，不再只露一行
        let baseH: CGFloat = writing ? 226 : 132
        let labelBase: CGFloat = writing ? 16 : 34
        let fullH = ceil(NSAttributedString(string: t.text, attributes: [.font: NSFont.systemFont(ofSize: 12)])
            .boundingRect(with: NSSize(width: w - 32, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        let labelH = min(max(fullH, labelBase), 6 * 17)
        let h = baseH + max(0, labelH - labelBase)
        panelH = h

        let title = NSTextField(labelWithString: writing ? "写处理结论" : "做完了")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = MPSkin.active.text
        title.frame = NSRect(x: 16, y: h - 34, width: 160, height: 18)
        root.addSubview(title)

        let todoLabel = NSTextField(labelWithString: t.text)
        todoLabel.font = .systemFont(ofSize: 12)
        todoLabel.textColor = MPSkin.active.text2
        todoLabel.lineBreakMode = .byWordWrapping
        todoLabel.maximumNumberOfLines = 6
        todoLabel.frame = writing
            ? NSRect(x: 16, y: h - 42 - labelH, width: w - 32, height: labelH)
            : NSRect(x: 16, y: h - 38 - labelH, width: w - 32, height: labelH)
        root.addSubview(todoLabel)

        let closeBtn = NSButton(frame: NSRect(x: w - 32, y: h - 34, width: 22, height: 22))
        closeBtn.title = ""
        closeBtn.isBordered = false
        closeBtn.bezelStyle = .inline
        closeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")
        closeBtn.contentTintColor = MPSkin.active.text3
        closeBtn.target = self
        closeBtn.action = #selector(onSkip)
        root.addSubview(closeBtn)

        if writing {
            let hint = NSTextField(labelWithString: "⌘↵ 保存 · Esc 取消")
            hint.font = .systemFont(ofSize: 10.5)
            hint.textColor = MPSkin.active.text3
            hint.alignment = .right
            hint.frame = NSRect(x: w - 200, y: h - 33, width: 160, height: 14)
            root.addSubview(hint)

            let well = NSView(frame: NSRect(x: 16, y: 54, width: w - 32, height: 100))
            well.wantsLayer = true
            well.layer?.backgroundColor = MPSkin.active.well.cgColor
            well.layer?.cornerRadius = 8
            well.layer?.borderWidth = 1
            well.layer?.borderColor = MPSkin.active.line2.cgColor
            root.addSubview(well)

            let sv = NSScrollView(frame: NSRect(x: 4, y: 4, width: well.frame.width - 8, height: well.frame.height - 8))
            sv.drawsBackground = false
            sv.hasVerticalScroller = true
            sv.borderType = .noBorder
            well.addSubview(sv)

            let tv = FDNoteTextView(frame: NSRect(x: 0, y: 0, width: sv.frame.width, height: sv.frame.height))
            tv.isRichText = false
            tv.font = .systemFont(ofSize: 13)
            tv.textColor = MPSkin.active.text
            tv.insertionPointColor = MPSkin.active.accent
            tv.drawsBackground = false
            tv.isVerticallyResizable = true
            tv.isHorizontallyResizable = false
            tv.autoresizingMask = [.width]
            tv.textContainerInset = NSSize(width: 4, height: 4)
            tv.textContainer?.widthTracksTextView = true
            tv.delegate = self
            tv.onCancel = { [weak self] in self?.hide() }
            tv.onSubmit = { [weak self] in self?.onSave() }
            sv.documentView = tv
            textView = tv

            let ph = NSTextField(labelWithString: "怎么处理的？一句话也行")
            ph.font = .systemFont(ofSize: 13)
            ph.textColor = MPSkin.active.text3.withAlphaComponent(0.75)
            ph.frame = NSRect(x: 8, y: well.frame.height - 26, width: well.frame.width - 16, height: 18)
            well.addSubview(ph)
            placeholder = ph

            let cancel = FDPillButton(title: "取消", kind: .plain)
            cancel.frame = NSRect(x: w - 16 - 76 - 8 - 104, y: 14, width: 76, height: 30)
            cancel.target = self
            cancel.action = #selector(onSkip)
            root.addSubview(cancel)

            let save = FDPillButton(title: "保存结论", kind: .primary)
            save.frame = NSRect(x: w - 16 - 104, y: 14, width: 104, height: 30)
            save.target = self
            save.action = #selector(onSave)
            root.addSubview(save)
        } else {
            let ask = NSTextField(labelWithString: "要不要写处理结论？")
            ask.font = .systemFont(ofSize: 12.5, weight: .medium)
            ask.textColor = MPSkin.active.text
            ask.frame = NSRect(x: 16, y: 22, width: 190, height: 18)
            root.addSubview(ask)

            if MPDawn.on {
                let r = MPDawnRing(frame: NSRect(x: 16, y: 43, width: 16, height: 16))
                r.color = MPDawn.hi
                root.addSubview(r)
                ring = r
            }
            let count = NSTextField(labelWithString: "")
            count.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            count.textColor = MPSkin.active.text3
            count.alignment = .left
            count.frame = NSRect(x: MPDawn.on ? 38 : 16, y: 44, width: 190, height: 14)
            root.addSubview(count)
            countLabel = count

            let skip = FDPillButton(title: "不用了", kind: .plain)
            skip.frame = NSRect(x: w - 16 - 80 - 8 - 92, y: 18, width: 80, height: 30)
            skip.target = self
            skip.action = #selector(onSkip)
            root.addSubview(skip)

            let write = FDPillButton(title: "写结论", kind: .primary)
            write.frame = NSRect(x: w - 16 - 92, y: 18, width: 92, height: 30)
            write.target = self
            write.action = #selector(onWrite)
            root.addSubview(write)

            let b = FDCountdownBar(frame: NSRect(x: 0, y: 0, width: w, height: 2))
            root.addSubview(b)
            bar = b
        }

        place()
        p.orderFrontRegardless()
        if writing {
            NSApp.activate(ignoringOtherApps: true)
            p.makeKeyAndOrderFront(nil)
            if let tv = textView { p.makeFirstResponder(tv) }
        }
    }

    private func build() {
        let p = FDKeyPanel(contentRect: NSRect(x: 0, y: 0, width: FDConclusionPanel.w, height: 132),
                           styleMask: [.borderless],
                           backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false

        let host = NSView(frame: NSRect(x: 0, y: 0, width: FDConclusionPanel.w, height: 132))
        host.wantsLayer = true
        host.layer?.borderWidth = 1
        host.layer?.masksToBounds = true
        p.contentView = host
        panel = p
        applySkin()
        // 豆包（办公模式）· 2026-12-11：皮肤模板换了 → 弹窗跟着重画
        NotificationCenter.default.addObserver(forName: .mpSkinChanged, object: nil, queue: .main) { [weak self] _ in
            self?.skinChanged()
        }
    }

    /// 底板跟着思维宫殿的皮肤模板走
    private func applySkin() {
        guard let p = panel, let host = p.contentView else { return }
        let t = MPSkin.active
        p.appearance = NSAppearance(named: t.isDark ? .darkAqua : .aqua)
        // 豆包（办公模式）· 2026-12-14：处理结论弹窗改成不透明 —— 半透明时和背后的东西叠在一起看不清
        host.layer?.backgroundColor = t.panelSolid.cgColor
        host.layer?.cornerRadius = t.panelRadius
        host.layer?.borderColor = t.panelStroke.cgColor
    }

    /// 自检用：把弹窗搭起来（不显示）
    func debugBuild() { if panel == nil { build() } }
    /// 自检用：底板底色的不透明度（1 = 完全不透明）
    var debugFillAlpha: CGFloat {
        guard let c = panel?.contentView?.layer?.backgroundColor,
              let n = NSColor(cgColor: c) else { return -1 }
        return n.alphaComponent
    }

    private func skinChanged() {
        applySkin()
        guard visible, todo != nil else { return }
        let draft = textView?.string ?? ""
        rebuild()
        if !draft.isEmpty, let tv = textView {
            tv.string = draft
            placeholder?.isHidden = false
        }
    }

    /// 靠在猫的右边（放不下就左边），不压住猫身上的待办卡片
    private func place() {
        guard let p = panel else { return }
        let w = FDConclusionPanel.w, h = panelH
        var x = anchor.maxX + 14
        var y = anchor.midY - h / 2
        if let sc = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? NSScreen.main {
            let vf = sc.visibleFrame
            if x + w > vf.maxX - 8 { x = anchor.minX - w - 14 }
            if x < vf.minX + 8 { x = min(max(vf.midX - w / 2, vf.minX + 8), vf.maxX - w - 8) }
            y = min(max(y, vf.minY + 8), vf.maxY - h - 8)
        }
        let target = NSRect(x: x, y: y, width: w, height: h)
        if !p.frame.equalTo(target) { p.setFrame(target, display: true) }
    }

    private func tick() {
        guard let p = panel, p.isVisible else {
            timer?.invalidate(); timer = nil
            return
        }
        if let a = anchorProvider?(), a != .zero { anchor = a }
        place()
        guard !writing else { return }
        let left = deadline.timeIntervalSinceNow
        if left <= 0 { hide(); return }                    // 到时间没理它，自己收起
        countLabel?.stringValue = "\(Int(ceil(left))) 秒后自动关闭"
        bar?.fraction = CGFloat(left / FDConclusionPanel.askSeconds)
        ring?.fraction = CGFloat(left / FDConclusionPanel.askSeconds)
    }

    // MARK: 动作

    @objc private func onSkip() { hide() }

    @objc private func onWrite() {
        writing = true
        rebuild()
    }

    @objc private func onSave() {
        guard let t = todo, let tv = textView else { return }
        let text = FDTodoConclusion.oneLine(tv.string)
        guard !text.isEmpty else { NSSound.beep(); return }
        guard FDTodoConclusion.save(t, text) else { NSSound.beep(); return }
        hide()
        onSaved?(t, text)
    }

    func textDidChange(_ notification: Notification) {
        placeholder?.isHidden = !(textView?.string.isEmpty ?? true)
    }
}

// MARK: - 命令行自检

/// 豆包（办公模式）· 2026-12-11：跑一遍「完成 → 问结论 → 写结论」「到点没处理 → 自动清理」。
/// 全在临时知识库 + 临时状态目录里（FILEDROP_VAULT / FILEDROP_STATE / KUROCAT_LARK_STATE），不动真实数据。
enum FDTodoSelfTest {
    static func run(prefix: String) -> Bool {
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print((cond ? "PASS  " : "FAIL  ") + what)
            if !cond { ok = false }
        }
        let fm = FileManager.default
        let inbox = FDClip.vaultInbox
        try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        let note = inbox.appendingPathComponent("剪藏待办.md")
        try? "# 剪藏待办\n\n- [ ] 写周报：本周客户反馈\n- [ ] 回复客户邮件，确认 IMEI 规则\n- [ ] sip1221lr1n\n"
            .write(to: note, atomically: true, encoding: .utf8)
        FDIdle.shared.invalidateCaches()
        let todos = FDIdle.scanClips()
        check(todos.count == 3, "扫到 3 条剪藏待办")
        guard todos.count == 3 else { return false }
        let near = NSRect(x: 600, y: 400, width: 160, height: 160)

        // 1. 做完了 → 问一句 → 写结论
        let a = todos[0]
        FDDone.mark(a)
        FDDone.closeSource(a)
        FDIdle.shared.invalidateCaches()
        FDConclusionPanel.shared.ask(a, near: near)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        check(FDConclusionPanel.shared.visible, "完成时弹出「要不要写处理结论」")
        FDConclusionPanel.shared.snapshot(to: prefix + "-ask.png")
        FDConclusionPanel.shared.hide()
        check(FDTodoConclusion.save(a, "已整理成周报\n并发出"), "保存处理结论")
        let after = (try? String(contentsOf: note, encoding: .utf8)) ?? ""
        check(after.contains("- [x] 写周报：本周客户反馈 ✅") && after.contains(" · 结论：已整理成周报 并发出"),
              "结论写回源头那一行（换行压成一行）")
        check(FDTodoConclusion.all().count == 1, "结论进了本地记录")

        // 2. 写结论那一面
        FDConclusionPanel.shared.debugWrite(todos[2], near: near)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        FDConclusionPanel.shared.snapshot(to: prefix + "-write.png")
        check(FDConclusionPanel.shared.visible, "「写结论」这一面能打开")
        FDConclusionPanel.shared.hide()

        // 3. 没人理的弹窗到时间自己收起
        FDConclusionPanel.askSecondsOverride = 1
        FDConclusionPanel.shared.ask(todos[2], near: near)
        RunLoop.current.run(until: Date().addingTimeInterval(1.6))
        check(!FDConclusionPanel.shared.visible, "弹窗到时间没理它，自动收起")
        FDConclusionPanel.askSecondsOverride = nil

        // 4. 到点没处理 → 宽限期 → 自动清理
        let b = todos[1]
        FDTodoClock.shared.start(b, minutes: 25)
        FDTodoCleaner.shared.schedule(b, dueAt: Date(), graceMinutes: 10)
        check(FDTodoCleaner.shared.hasPending, "到点后排上自动清理（宽限 10 分钟）")
        check((FDTodoCleaner.shared.remaining(FDDone.key(b)) ?? 0) > 9 * 60, "宽限期倒计时读得出来")
        let card = FDTodoPanel()
        card.show([b], near: near, keepTimer: true, title: "⏰ 到点了 · 10 分钟后自动清理")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        card.snapshot(to: prefix + "-due.png")
        card.hide()
        FDTodoCleaner.shared.schedule(b, dueAt: Date(), graceMinutes: 0)
        FDTodoCleaner.shared.tick()
        let after2 = (try? String(contentsOf: note, encoding: .utf8)) ?? ""
        check(!after2.contains("- [ ] 回复客户邮件"), "到点没处理的已从剪藏待办里挪走")
        let arch = (try? String(contentsOf: FDTodoClean.archiveURL, encoding: .utf8)) ?? ""
        check(arch.contains("- [-] 回复客户邮件，确认 IMEI 规则 （⏰ ") && arch.contains("到点未处理，自动清理）"),
              "已挪进「已清理待办」并留痕")
        check(!FDTodoCleaner.shared.hasPending, "清理后宽限队列清空")
        check(FDIdle.scanClips().count == 1, "清单里只剩 1 条")
        check(FDTodoClock.shared.entry(FDDone.key(b)) == nil, "这条的倒计时也撤了")
        let cleanedLog = (try? String(contentsOf: FDTodoClean.file, encoding: .utf8)) ?? ""
        check(cleanedLog.contains("到点未处理"), "清理流水里有这一条")

        // 5. 宽限期内做完了 → 不清
        let c = todos[2]
        FDTodoCleaner.shared.schedule(c, dueAt: Date(), graceMinutes: 10)
        FDDone.mark(c)
        check(!FDTodoCleaner.shared.hasPending, "宽限期内做完 → 不再清理")
        FDIdle.shared.invalidateCaches()
        check(FDIdle.scanClips().isEmpty, "三条都收尾了")

        // 6. 长待办整段显示（豆包（办公模式）· 2026-12-11：修「待办的事情显示不全」）
        let longText = "关注下这个邮件，客户想问我们有没有相关问题的经验，但是给不出明确答复，需要先和研发确认射频指标，再回复客户，另外把这次的结论补进 FAQ，链接 https://example.com/a/very/long/path/that/should/not/be/cut-off-1234567890"
        let many = (0..<12).map { "- [ ] 第\($0 + 1)条 · " + longText }.joined(separator: "\n")
        try? ("# 剪藏待办\n\n" + many + "\n").write(to: note, atomically: true, encoding: .utf8)
        FDIdle.shared.invalidateCaches()
        let longs = FDIdle.scanClips()
        check(longs.count == 12, "长待办扫到 12 条")
        let rowW = FDTodoPanel.w - 20
        let short = FDTodo(text: "短待办", noteRel: "", noteTitle: "剪藏待办", modified: Date())
        let oneH = FDTodoRow.height(for: longs[0], width: rowW)
        let shortH = FDTodoRow.height(for: short, width: rowW)
        check(oneH > shortH + 30, "长待办占多行（行高 \(Int(shortH)) → \(Int(oneH))）")
        check(shortH < 46, "短待办仍是一行高")
        let card2 = FDTodoPanel()
        card2.show(Array(longs.prefix(3)), near: near, keepTimer: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        check(card2.height > 3 * 44 + 68, "三行长待办的卡片跟着变高（\(Int(card2.height))）")
        check(card2.debugFillAlpha >= 0.999, "待办预览卡片的底板不透明（\(card2.debugFillAlpha)）")
        check(!card2.scrolling, "三行还不至于出滚动条")
        card2.snapshot(to: prefix + "-long.png")
        card2.show(longs, near: near, keepTimer: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        check(card2.scrolling, "十二条太长：卡片出滚动条")
        check(card2.height <= FDTodoPanel.maxHeight(near: near) + 0.5, "卡片高度封顶，不超过屏幕")
        card2.snapshot(to: prefix + "-scroll.png")
        card2.hide()

        // 思维宫殿待办页：长待办整段折行
        FDTodoClock.shared.start(longs[0], minutes: 25)
        let page = MPTodoPage(frame: NSRect(x: 0, y: 0, width: 1100, height: 620))
        page.start()
        page.layoutSubtreeIfNeeded()
        if let rep = page.bitmapImageRepForCachingDisplay(in: page.bounds) {
            page.cacheDisplay(in: page.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                try? d.write(to: URL(fileURLWithPath: prefix + "-page.png"))
            }
        }
        page.stop()
        FDTodoClock.shared.cancel(key: FDDone.key(longs[0]))
        check(FileManager.default.fileExists(atPath: prefix + "-page.png"), "宫殿待办页能离屏截图")

        // 列表页：代表行显示线索名、挂关键角色、悬停说明、勾代表行整条线索一起完成（豆包（办公模式）· 2026-12-14）
        let th = FDTodoThreads.shared
        th.resetForTest()
        let wasCollapsed = FDTodoThreads.collapsed
        let wasModel = FDThreadNaming.useModel
        FDThreadNaming.useModel = false
        FDTodoThreads.collapsed = true
        let pair = Array(longs.prefix(2))
        if let t = th.create(title: "长待办归类", members: pair.map { FDThreadMember(todo: $0) }) {
            let k1 = FDDone.key(pair[0]), k2 = FDDone.key(pair[1])
            FDKeyPerson.setManual("李工", for: pair[0])
            // 豆包（办公模式）· 2026-12-17：列表行上也显示标签（客户 / 项目 / 型号 / feature）
            FDTodoTags.setManual([.customer: "大华", .project: "SC236 项目", .model: "SC236",
                                   .feature: "PCB 改版"], for: pair[0])
            let page2 = MPTodoPage(frame: NSRect(x: 0, y: 0, width: 1100, height: 620))
            page2.start()
            check(page2.debugRowTags(key: k1) == ["大华", "SC236 项目", "SC236", "PCB 改版"],
                  "列表：行上挂着客户 / 项目 / 型号 / feature 四个标签（只显示值）")
            // 豆包（办公模式）· 2026-12-17：后台认出来的标签到了 —— 行还是原来那些行，只改标签
            // （离屏自检没有窗口，观察者会直接返回，所以这里直接调刷新）
            let rowBefore = page2.debugRowIdentity(key: k1)
            FDTodoTags.setManual([.customer: "大华", .project: "SC236 项目", .model: "SC236",
                                   .feature: "PCB 改版 v2"], for: pair[0])
            page2.refreshTags()
            check(page2.debugRowIdentity(key: k1) == rowBefore
                  && page2.debugRowTags(key: k1).last == "PCB 改版 v2",
                  "列表：标签变化时行不重建，只改标签")
            FDTodoTags.setManual([.customer: "大华", .project: "SC236 项目", .model: "SC236",
                                   .feature: "PCB 改版"], for: pair[0])
            page2.layoutSubtreeIfNeeded()
            if let rep = page2.bitmapImageRepForCachingDisplay(in: page2.bounds) {
                page2.cacheDisplay(in: page2.bounds, to: rep)
                if let d = rep.representation(using: .png, properties: [:]) {
                    try? d.write(to: URL(fileURLWithPath: prefix + "-page-tags.png"))
                }
            }
            check(FileManager.default.fileExists(atPath: prefix + "-page-tags.png"), "带标签的列表页能离屏截图")
            check(page2.debugRowKeys().contains(k1) && !page2.debugRowKeys().contains(k2),
                  "列表：合并显示时只列代表行")
            check(page2.debugRowTitle(k1) == t.title, "列表：代表行显示线索名（跟看板一致）")
            check(page2.debugRowPerson(k1) == "👤 李工", "列表：行上挂着关键角色")
            check(page2.debugShowTip(key: k1) && page2.debugTipText().contains(t.title),
                  "列表：鼠标移上去弹出线索说明")
            page2.debugHideTip()
            check(page2.debugTipText().isEmpty, "列表：移开就收起")
            FDConclusionPanel.askSecondsOverride = 1
            page2.debugComplete(k1)
            FDConclusionPanel.shared.hide()
            FDConclusionPanel.askSecondsOverride = nil
            check(FDDone.isDone(pair[0]) && FDDone.isDone(pair[1]), "列表：勾代表行 = 整条线索一起完成")
            page2.stop()
            th.dissolve(id: t.id)
        } else {
            check(false, "能建出线索")
        }
        FDThreadNaming.useModel = wasModel
        FDTodoThreads.collapsed = wasCollapsed
        th.resetForTest()
        try? FileManager.default.removeItem(at: FDKeyPerson.file)
        FDKeyPerson.reload()
        try? FileManager.default.removeItem(at: FDTodoTags.file)
        FDTodoTags.reload()

        // 猫身待办卡片：空闲弹出的是聚合后的（豆包（办公模式）· 2026-12-15）
        th.resetForTest()
        let wasCollapsed2 = FDTodoThreads.collapsed
        let wasModel2 = FDThreadNaming.useModel
        FDThreadNaming.useModel = false
        FDTodoThreads.collapsed = true
        let trio = Array(longs[2...4])
        if let t = th.create(title: "卡片归类", members: trio.map { FDThreadMember(todo: $0) }) {
            let k1 = FDDone.key(trio[0])
            FDIdle.shared.invalidateCaches()
            let picked = FDIdle.shared.pick(3)
            check(picked.count == 3 && FDDone.key(picked[0]) == k1
                  && !picked.contains { FDDone.key($0) == FDDone.key(trio[1]) }
                  && !picked.contains { FDDone.key($0) == FDDone.key(trio[2]) },
                  "卡片：空闲弹出的三条是聚合后的（同一条线索只给一条）")
            let card5 = FDTodoPanel()
            card5.show(picked, near: near, keepTimer: true)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            check(card5.debugRowKeys() == picked.map { FDDone.key($0) }, "卡片：只列代表行")
            check(card5.debugRowTitle(k1) == t.title, "卡片：代表行显示线索名（跟清单 / 看板一致）")
            let line = card5.debugRowThreadLine(k1) ?? ""
            check(line.contains("线索 · 3 条") && line.contains(String(trio[1].text.prefix(12))),
                  "卡片：行下列出归在一起的待办")
            card5.snapshot(to: prefix + "-thread-card.png")
            FDConclusionPanel.askSecondsOverride = 1
            card5.complete(trio[0])
            FDConclusionPanel.shared.hide()
            FDConclusionPanel.askSecondsOverride = nil
            check(FDDone.isDone(trio[0]) && FDDone.isDone(trio[1]) && FDDone.isDone(trio[2]),
                  "卡片：勾掉 = 整条线索一起完成")
            check(card5.visible && !card5.debugRowKeys().contains(k1)
                  && card5.debugRowKeys().count == 2, "卡片：这条线索做完后从卡片里去掉，剩下的两条还在")
            card5.hide()
            th.dissolve(id: t.id)
        } else {
            check(false, "卡片：能建出线索")
        }
        FDThreadNaming.useModel = wasModel2
        FDTodoThreads.collapsed = wasCollapsed2
        th.resetForTest()
        FDIdle.shared.invalidateCaches()

        // 结论弹窗：长待办不再只露一行
        FDConclusionPanel.shared.ask(longs[0], near: near)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        FDConclusionPanel.shared.snapshot(to: prefix + "-ask-long.png")
        check(FDConclusionPanel.shared.visible, "长待办也能弹出「要不要写处理结论」")
        FDConclusionPanel.shared.hide()

        // 7. 待办窗口跟着思维宫殿的皮肤模板走（豆包（办公模式）· 2026-12-11）
        //    只在本进程里临时换模板，不写用户的真实设置
        let dark = MPSkin.all.first { $0.isDark } ?? MPSkin.all[0]
        MPSkin.override = dark.id
        NotificationCenter.default.post(name: .mpSkinChanged, object: nil)
        check(MPSkin.active.id == dark.id, "皮肤模板切到「\(dark.name)」")
        let card3 = FDTodoPanel()
        card3.show(Array(longs.prefix(3)), near: near, keepTimer: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        card3.snapshot(to: prefix + "-dark-card.png")
        check(card3.visible, "深色模板下待办卡片能打开")
        FDConclusionPanel.shared.ask(longs[0], near: near)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        FDConclusionPanel.shared.snapshot(to: prefix + "-dark-ask.png")
        check(FDConclusionPanel.shared.visible, "深色模板下结论弹窗能打开")
        FDConclusionPanel.shared.hide()
        card3.hide()
        // 开着的时候换模板：卡片不消失，跟着重画
        let card4 = FDTodoPanel()
        card4.show([short], near: near, keepTimer: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        MPSkin.override = MPSkin.all[0].id
        NotificationCenter.default.post(name: .mpSkinChanged, object: nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        check(card4.visible, "开着的时候换模板：卡片还在、跟着重画")
        card4.snapshot(to: prefix + "-light-card.png")
        card4.hide()

        // 8. 飞书 @我 / 私聊收进来的待办（豆包（办公模式）· 2026-12-11）
        let me = "ou_me"
        func m(_ id: String, _ name: String, _ sid: String, _ text: String,
               mentions: [[String: String]] = [], partner: String? = nil,
               time: String = "2026-12-11 18:39") -> [String: Any] {
            var d: [String: Any] = ["message_id": id, "msg_type": "text", "create_time": time,
                                    "deleted": false, "content": text,
                                    "chat_name": partner == nil ? "SC236-NA-24-00软件研发沟通群" : "\(name)的会话",
                                    "chat_type": partner == nil ? "group" : "p2p",
                                    "sender": ["id": sid, "name": name, "sender_type": "user"],
                                    "message_app_link": "https://applink.feishu.cn/client/chat/open?openChatId=oc_x"]
            if !mentions.isEmpty { d["mentions"] = mentions }
            if let partner { d["chat_partner"] = ["open_id": partner] }
            return d
        }
        let mine = ["id": me, "key": "@_user_1", "name": "钟创桂 Horace zhong"]
        FDLarkInbox.wipe()
        FDLarkInbox.ingest(
            at: [m("om_t1", "古兆强 Zhaoqiang Gu", "ou_g",
                   "@钟创桂 Horace zhong 让他们抓紧把PCB改一版，评审前把包地补完整", mentions: [mine])],
            dm: [m("om_t2", "汪鹏 Bob Wang", "ou_w",
                   "收件人: 林烁\n手机号码: 19925568301\n地址: 广东省深圳市南山区西丽街道",
                   partner: "ou_w", time: "2026-12-11 18:22")],
            me: me)
        let lark = FDLarkInbox.todos()
        check(lark.count == 2, "飞书：群里 @我 1 条 + 私聊 1 条收进待办")
        FDIdle.shared.invalidateCaches()
        check(FDIdle.openTodos().contains { $0.source == FDLarkInbox.sourceAt }
              && FDIdle.openTodos().contains { $0.source == FDLarkInbox.sourceDM },
              "和剪藏待办排在同一张清单里（猫身卡片 / 宫殿待办页）")
        check(FDIdle.scanClips().allSatisfy { !FDLarkInbox.isInbox($0) },
              "飞书的不混进剪藏清单（多维表格同步只认剪藏）")
        check(MPTodoRow.subtitle(for: lark[0]) != nil && MPTodoRow.subtitle(for: short) == nil,
              "宫殿待办页：飞书的行多一行「谁在哪说的 · 时间」")
        let card5 = FDTodoPanel()
        card5.show(lark, near: near, keepTimer: true, title: "飞书 @我 / 私聊 · 2 条")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        card5.snapshot(to: prefix + "-lark-card.png")
        card5.hide()
        // 宫殿待办页只看飞书这两条（把剪藏笔记临时清空，截图里才看得见）
        try? "# 剪藏待办\n".write(to: note, atomically: true, encoding: .utf8)
        FDIdle.shared.invalidateCaches()
        let page2 = MPTodoPage(frame: NSRect(x: 0, y: 0, width: 1100, height: 620))
        page2.start()
        page2.layoutSubtreeIfNeeded()
        if let rep = page2.bitmapImageRepForCachingDisplay(in: page2.bounds) {
            page2.cacheDisplay(in: page2.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                try? d.write(to: URL(fileURLWithPath: prefix + "-lark-page.png"))
            }
        }
        page2.stop()
        check(FileManager.default.fileExists(atPath: prefix + "-lark-page.png"), "带飞书待办的宫殿待办页能离屏截图")
        // 到点没处理：飞书的没有源头笔记，直接从本地清单去掉并留一行归档
        let due = lark[1]
        FDTodoCleaner.shared.clean(due, dueAt: Date())
        check(FDLarkInbox.todos().count == 1, "到点没处理：飞书待办从清单里去掉")
        let arch2 = (try? String(contentsOf: FDTodoClean.archiveURL, encoding: .utf8)) ?? ""
        check(arch2.contains(String(due.text.prefix(12))) && arch2.contains(due.noteTitle),
              "飞书的也留一行归档（带「私聊 · 谁」）")
        FDLarkInbox.dismissAll()
        check(FDLarkInbox.todos().isEmpty, "全部清掉")

        print(ok ? "TODO-TEST OK" : "TODO-TEST FAILED")
        return ok
    }
}
