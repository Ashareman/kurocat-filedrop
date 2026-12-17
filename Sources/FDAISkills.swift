//
//  FDAISkills.swift
//  KuroCat
//
//  每个用到模型的功能都有一条「技能」（skill）：一段规范 AI 怎么做的说明，存在本地，
//  每次调用都拼进提示词。缺了自动整理生成；你纠正过的例子会记住，攒够就让模型把规范改得更准。
//
//  · 规范里只放「怎么做事」的软规则；输出格式、候选清单这类硬约束仍在代码里，模型绕不过去
//  · 只用 Foundation，Windows 客户端同样能用
//
//  豆包（办公模式）· 2026-12-14 新增
//

import Foundation

// MARK: - 登记：哪些功能用到了模型

struct FDAISkillSpec {
    let id: String
    let title: String
    /// 在哪用
    let place: String
    let purpose: String
    /// 模型看到什么
    let input: String
    /// 要求模型输出什么
    let output: String
    /// 代码里原来写死的规则（也是没配技能时的兜底）
    let builtin: String
    /// 整理 / 优化之后必须还留着的关键词（每组里至少留一个）
    let mustKeep: [[String]]
}

enum FDAISkillID {
    static let filingClassify = "filing.classify"
    static let filingTag = "filing.tag"
    static let threadNaming = "thread.naming"
    static let kbAnswer = "kb.answer"
    static let larkAbsorb = "lark.absorb"
    static let larkFAQ = "lark.faq"
    static let larkRole = "lark.role"
    /// 豆包（办公模式）· 2026-12-14：待办的「关键角色」
    static let todoKeyPerson = "todo.keyperson"
    /// 豆包（办公模式）· 2026-12-17：待办的标签（客户 / 项目 / 型号 / 讨论的 feature）
    static let todoTags = "todo.tags"
}

extension Notification.Name {
    static let fdAISkillsChanged = Notification.Name("FDAISkillsChanged")
}

// MARK: - 存盘

struct FDAISkillVersion: Codable {
    var text: String
    var origin: String
    var at: String
    var why: String
}

struct FDAISkillFeedback: Codable {
    var at: String
    /// correction = 你改过；failure = 模型输出不能用
    var kind: String
    var input: String
    var ai: String
    var user: String
    var why: String
}

struct FDAISkillStats: Codable {
    var calls = 0
    var fails = 0
    var corrections = 0
    /// 上次优化之后又攒了几条纠正
    var sinceOptimize = 0
}

struct FDAISkill: Codable {
    var text: String
    var enabled = true
    /// 你改过或亲手锁住的：自动优化不动它
    var locked = false
    /// builtin | generated | user | optimized
    var origin = "builtin"
    var version = 1
    var updatedAt = ""
    var lastOptimizedAt = ""
    var history: [FDAISkillVersion] = []
    var feedback: [FDAISkillFeedback] = []
    var stats = FDAISkillStats()
}

extension FDAISkill {
    private enum CodingKeys: String, CodingKey {
        case text, enabled, locked, origin, version, updatedAt, lastOptimizedAt, history, feedback, stats
    }

    /// 老文件缺字段也读得开
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        origin = try c.decodeIfPresent(String.self, forKey: .origin) ?? "builtin"
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        lastOptimizedAt = try c.decodeIfPresent(String.self, forKey: .lastOptimizedAt) ?? ""
        history = try c.decodeIfPresent([FDAISkillVersion].self, forKey: .history) ?? []
        feedback = try c.decodeIfPresent([FDAISkillFeedback].self, forKey: .feedback) ?? []
        stats = try c.decodeIfPresent(FDAISkillStats.self, forKey: .stats) ?? FDAISkillStats()
    }

    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(text, forKey: .text)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(locked, forKey: .locked)
        try c.encode(origin, forKey: .origin)
        try c.encode(version, forKey: .version)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(lastOptimizedAt, forKey: .lastOptimizedAt)
        try c.encode(history, forKey: .history)
        try c.encode(feedback, forKey: .feedback)
        try c.encode(stats, forKey: .stats)
    }
}

struct FDAISkillFile: Codable {
    var version = 1
    /// 缺技能时让模型整理生成
    var autoGenerate = true
    /// 攒够纠正后自动优化
    var autoOptimize = true
    /// 攒几条纠正就优化
    var threshold = 3
    var skills: [String: FDAISkill] = [:]
}

extension FDAISkillFile {
    private enum CodingKeys: String, CodingKey {
        case version, autoGenerate, autoOptimize, threshold, skills
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        autoGenerate = try c.decodeIfPresent(Bool.self, forKey: .autoGenerate) ?? true
        autoOptimize = try c.decodeIfPresent(Bool.self, forKey: .autoOptimize) ?? true
        threshold = try c.decodeIfPresent(Int.self, forKey: .threshold) ?? 3
        skills = try c.decodeIfPresent([String: FDAISkill].self, forKey: .skills) ?? [:]
    }

    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(autoGenerate, forKey: .autoGenerate)
        try c.encode(autoOptimize, forKey: .autoOptimize)
        try c.encode(threshold, forKey: .threshold)
        try c.encode(skills, forKey: .skills)
    }
}

// MARK: - 技能库

enum FDAISkills {

    /// 模型入口；自检里换成假的，不联网
    static var ask: (String, TimeInterval) -> String? = { p, t in FDLLM.ask(p, timeout: t) }
    /// 模型配好了吗；没配好就不去问
    static var modelReady: () -> Bool = { FDLLM.available }

    /// 存盘位置：`FILEDROP_SKILLS` 只给命令行自检用
    static var file: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_SKILLS"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FD.stateFile("ai-skills.json")
    }

    private static let lock = NSLock()
    private static var loaded = false
    private static var loadedPath = ""
    private static var store = FDAISkillFile()
    private static var dirty = false
    private static var pending = 0
    private static var optimizing: Set<String> = []
    private static let queue = DispatchQueue(label: "kurocat.ai-skills", qos: .utility)

    private static func now() -> String { ISO8601DateFormatter().string(from: Date()) }

    /// 压成一行并截断
    static func clip(_ s: String, _ n: Int) -> String {
        var t = s.replacingOccurrences(of: "\n", with: " ")
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > n ? String(t.prefix(n)) + "…" : t
    }

    private static func ensureLocked() {
        let p = file.path
        if !loaded || loadedPath != p {
            loaded = true
            loadedPath = p
            store = read()
            dirty = false
        }
    }

    private static func read() -> FDAISkillFile {
        guard let d = try? Data(contentsOf: file),
              let f = try? JSONDecoder().decode(FDAISkillFile.self, from: d) else { return FDAISkillFile() }
        return f
    }

    private static func saveLocked() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let d = try? enc.encode(store) { try? d.write(to: file, options: .atomic) }
        dirty = false
    }

    private static func post() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .fdAISkillsChanged, object: nil)
        }
    }

    // MARK: 读

    static func spec(_ id: String) -> FDAISkillSpec? { specs.first { $0.id == id } }

    /// 丢掉内存里的缓存，重新读文件（外部改过文件、或自检换文件时用）
    static func reload() {
        lock.lock(); loaded = false; lock.unlock()
    }

    static func skill(_ id: String) -> FDAISkill? {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return store.skills[id]
    }

    static func list() -> [(spec: FDAISkillSpec, skill: FDAISkill?)] {
        specs.map { ($0, skill($0.id)) }
    }

    static func options() -> (autoGenerate: Bool, autoOptimize: Bool, threshold: Int) {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return (store.autoGenerate, store.autoOptimize, store.threshold)
    }

    static func isEnabled(_ id: String) -> Bool { skill(id)?.enabled ?? true }

    static func originLabel(_ o: String) -> String {
        switch o {
        case "generated": return "AI 整理"
        case "user": return "你改过"
        case "optimized": return "AI 优化"
        default: return "内置"
        }
    }

    /// 规范正文：没配 / 停用 → 内置原文
    static func rules(_ id: String) -> String {
        guard let spec = spec(id) else { return "" }
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        if let s = store.skills[id], s.enabled,
           !s.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return s.text
        }
        return spec.builtin
    }

    /// 拼进提示词的一段：规范 + 最近纠正过的例子
    static func block(_ id: String) -> String {
        guard let spec = spec(id) else { return "" }
        var text = spec.builtin
        var examples: [String] = []
        lock.lock()
        ensureLocked()
        if let s = store.skills[id], s.enabled,
           !s.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = s.text
            examples = s.feedback.suffix(3)
                .filter { $0.kind == "correction" }
                .map { "- 「\(clip($0.input, 60))」→ 你给的是「\(clip($0.ai, 40))」，用户要的是「\(clip($0.user, 40))」" }
        }
        lock.unlock()
        var out = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !examples.isEmpty {
            out += "\n\n用户纠正过的例子（照着改，别再犯）：\n" + examples.joined(separator: "\n")
        }
        return out
    }

    // MARK: 写

    static func setOptions(autoGenerate: Bool? = nil, autoOptimize: Bool? = nil, threshold: Int? = nil) {
        lock.lock()
        ensureLocked()
        if let v = autoGenerate { store.autoGenerate = v }
        if let v = autoOptimize { store.autoOptimize = v }
        if let v = threshold { store.threshold = max(1, min(20, v)) }
        saveLocked()
        lock.unlock()
        post()
    }

    static func setEnabled(_ id: String, _ on: Bool) {
        lock.lock()
        ensureLocked()
        if var s = store.skills[id] {
            s.enabled = on
            store.skills[id] = s
            saveLocked()
        }
        lock.unlock()
        post()
    }

    static func setLocked(_ id: String, _ on: Bool) {
        lock.lock()
        ensureLocked()
        if var s = store.skills[id] {
            s.locked = on
            store.skills[id] = s
            saveLocked()
        }
        lock.unlock()
        post()
    }

    /// 存一版新的规范；旧的进历史。`expect` 不为空时，正文和它对不上（期间被改过）就不写
    @discardableResult
    static func save(_ id: String, text: String, origin: String, why: String = "",
                     locked: Bool? = nil, expect: String? = nil) -> Bool {
        guard let spec = spec(id) else { return false }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        lock.lock()
        ensureLocked()
        var s = store.skills[id] ?? FDAISkill(text: spec.builtin, origin: "builtin", updatedAt: now())
        if let e = expect, s.text != e { lock.unlock(); return false }
        if s.text != t {
            if !s.text.isEmpty {
                s.history.append(FDAISkillVersion(text: s.text, origin: s.origin, at: s.updatedAt, why: why))
                if s.history.count > 20 { s.history.removeFirst(s.history.count - 20) }
            }
            s.text = t
            s.version += 1
            s.origin = origin
            s.updatedAt = now()
        }
        if let l = locked { s.locked = l }
        store.skills[id] = s
        saveLocked()
        lock.unlock()
        post()
        return true
    }

    /// 你手动改了：记为「你改过」并锁定，自动优化不再动它
    @discardableResult
    static func saveUser(_ id: String, text: String) -> Bool {
        save(id, text: text, origin: "user", why: "手动修改", locked: true)
    }

    @discardableResult
    static func restoreBuiltin(_ id: String) -> Bool {
        guard let spec = spec(id) else { return false }
        return save(id, text: spec.builtin, origin: "builtin", why: "恢复内置", locked: false)
    }

    /// 回到上一版；再按一次又切回来
    @discardableResult
    static func rollback(_ id: String) -> Bool {
        lock.lock()
        ensureLocked()
        guard var s = store.skills[id], let last = s.history.last else { lock.unlock(); return false }
        let cur = FDAISkillVersion(text: s.text, origin: s.origin, at: s.updatedAt, why: "回退前的版本")
        s.text = last.text
        s.origin = last.origin
        s.updatedAt = last.at
        s.locked = (last.origin == "user")
        s.version += 1
        s.history[s.history.count - 1] = cur
        store.skills[id] = s
        saveLocked()
        lock.unlock()
        post()
        return true
    }

    static func clearFeedback(_ id: String) {
        lock.lock()
        ensureLocked()
        if var s = store.skills[id] {
            s.feedback = []
            s.stats.sinceOptimize = 0
            store.skills[id] = s
            saveLocked()
        }
        lock.unlock()
        post()
    }

    // MARK: 反馈

    static func noteCall(_ id: String, ok: Bool) {
        lock.lock()
        ensureLocked()
        if var s = store.skills[id] {
            s.stats.calls += 1
            if !ok { s.stats.fails += 1 }
            store.skills[id] = s
            dirty = true
        }
        lock.unlock()
    }

    /// 你把模型的结果改掉了：记住这次纠正，攒够就触发优化
    static func noteCorrection(_ id: String, input: String, ai: String, user: String) {
        guard spec(id) != nil else { return }
        var due = false
        lock.lock()
        ensureLocked()
        if var s = store.skills[id] {
            let i = clip(input, 160), a = clip(ai, 80), u = clip(user, 80)
            let dup = s.feedback.last.map { $0.kind == "correction" && $0.input == i && $0.user == u } ?? false
            if !dup {
                s.feedback.append(FDAISkillFeedback(at: now(), kind: "correction",
                                                    input: i, ai: a, user: u, why: ""))
                if s.feedback.count > 30 { s.feedback.removeFirst(s.feedback.count - 30) }
                s.stats.corrections += 1
                s.stats.sinceOptimize += 1
            }
            due = store.autoOptimize && !s.locked && s.enabled && !optimizing.contains(id)
                && s.stats.sinceOptimize >= max(1, store.threshold)
            store.skills[id] = s
            saveLocked()
        }
        lock.unlock()
        post()
        if due { _ = optimize(id, manual: false) }
    }

    /// 模型这次答得不能用：只记下来，优化时当参考，不进提示词
    static func noteFailure(_ id: String, input: String, output: String, why: String) {
        guard spec(id) != nil else { return }
        lock.lock()
        ensureLocked()
        if var s = store.skills[id] {
            s.feedback.append(FDAISkillFeedback(at: now(), kind: "failure",
                                                input: clip(input, 160), ai: clip(output, 120),
                                                user: "", why: clip(why, 80)))
            if s.feedback.count > 30 { s.feedback.removeFirst(s.feedback.count - 30) }
            store.skills[id] = s
            saveLocked()
        }
        lock.unlock()
        post()
    }

    /// 调用次数只在内存里攒着，退出或下次写盘时一起落
    static func flush() {
        lock.lock()
        if loaded, dirty { saveLocked() }
        lock.unlock()
    }

    // MARK: 模型任务（整理生成 / 优化）

    static func busy() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return pending > 0
    }

    @discardableResult
    static func waitIdle(_ seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while busy() && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        return !busy()
    }

    private static func enqueue(_ body: @escaping () -> Void) {
        lock.lock(); pending += 1; lock.unlock()
        queue.async {
            body()
            lock.lock(); pending -= 1; lock.unlock()
        }
    }

    /// 缺哪个补哪个；有模型就让它把内置规则整理成一份规范。返回这次补上的 id
    @discardableResult
    static func bootstrap(wait: Bool = false) -> [String] {
        var missing: [String] = []
        for s in specs {
            lock.lock()
            ensureLocked()
            let has = !(store.skills[s.id]?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            lock.unlock()
            if !has { missing.append(s.id) }
        }
        guard !missing.isEmpty else { return [] }
        if wait {
            for id in missing { fill(id) }
        } else {
            for id in missing { enqueue { fill(id) } }
        }
        return missing
    }

    private static func fill(_ id: String) {
        guard let spec = spec(id) else { return }
        let auto = options().autoGenerate
        var text = spec.builtin
        var origin = "builtin"
        if auto, modelReady(), let raw = ask(generatePrompt(spec), 40), let t = valid(raw, for: spec), t != spec.builtin {
            text = t
            origin = "generated"
        }
        lock.lock()
        ensureLocked()
        let has = !(store.skills[id]?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        lock.unlock()
        guard !has else { return }     // 等模型的时候你已经自己填了：不覆盖
        save(id, text: text, origin: origin,
             why: origin == "generated" ? "自动整理生成" : "按内置规则建档")
    }

    /// 按记住的纠正把规范改得更准。手动优化不受锁定限制
    @discardableResult
    static func optimize(_ id: String, manual: Bool, wait: Bool = false) -> Bool {
        guard let spec = spec(id) else { return false }
        lock.lock()
        ensureLocked()
        let snap = store.skills[id]
        let auto = store.autoOptimize
        let already = optimizing.contains(id)
        if !already { optimizing.insert(id) }
        let empty = snap?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        let blocked = !manual && (snap?.locked ?? false || !auto)
        lock.unlock()
        func done() {
            lock.lock(); optimizing.remove(id); lock.unlock()
        }
        guard !already, !empty, !blocked else { done(); return false }
        if wait {
            let r = runOptimize(id, spec, snap!)
            done()
            return r
        }
        enqueue {
            _ = runOptimize(id, spec, snap!)
            done()
        }
        return true
    }

    private static func runOptimize(_ id: String, _ spec: FDAISkillSpec, _ snap: FDAISkill) -> Bool {
        let corrections = snap.feedback.filter { $0.kind == "correction" }
        let failures = snap.feedback.filter { $0.kind == "failure" }
        guard modelReady() else { return false }
        guard let raw = ask(optimizePrompt(spec, snap), 60), let t = valid(raw, for: spec) else {
            noteFailure(id, input: "（优化「\(spec.title)」的规范）", output: "（没通过校验或模型没返回）",
                        why: "优化结果不可用")
            return false
        }
        let cur = snap.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t == cur {
            markOptimized(id)
            return false
        }
        let why = corrections.isEmpty
            ? "手动优化"
            : "按 \(corrections.count) 条纠正优化"
        guard save(id, text: t, origin: "optimized", why: why, expect: snap.text) else { return false }
        markOptimized(id)
        _ = failures
        return true
    }

    private static func markOptimized(_ id: String) {
        lock.lock()
        ensureLocked()
        if var s = store.skills[id] {
            s.lastOptimizedAt = now()
            s.stats.sinceOptimize = 0
            store.skills[id] = s
            saveLocked()
        }
        lock.unlock()
    }

    /// 模型给的东西像不像一份规范：长度、形状、必留的硬性要求都对得上才算
    static func valid(_ raw: String, for spec: FDAISkillSpec) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            // 模型整段包了代码块：去掉开头那行 ```xxx，再去掉结尾的 ```
            guard let nl = t.firstIndex(of: "\n") else { return nil }
            t = String(t[t.index(after: nl)...])
            if let a = t.range(of: "```") { t = String(t[..<a.lowerBound]) }
        } else if let a = t.range(of: "```") {
            t = String(t[..<a.lowerBound])
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 20, t.count <= 1500 else { return nil }
        guard !t.contains("{"), !t.contains("}") else { return nil }
        for r in ["抱歉", "对不起", "我无法", "无法完成", "无法生成", "作为AI", "作为一个"] where t.contains(r) {
            return nil
        }
        var lines: [String] = []
        for rawLine in t.split(separator: "\n") {
            var x = rawLine.trimmingCharacters(in: .whitespaces)
            if let r = x.range(of: "^[0-9]{1,2}[.、)）]\\s*", options: .regularExpression) {
                x = String(x[r.upperBound...])
            }
            if x.hasPrefix("•") || x.hasPrefix("*") {
                x = "- " + x.dropFirst().trimmingCharacters(in: .whitespaces)
            }
            if !x.isEmpty { lines.append(x) }
        }
        guard !lines.isEmpty, lines.count <= 30 else { return nil }
        let out = lines.joined(separator: "\n")
        let low = out.lowercased()
        for group in spec.mustKeep {
            guard group.contains(where: { low.contains($0.lowercased()) }) else { return nil }
        }
        return out
    }

    static func generatePrompt(_ spec: FDAISkillSpec) -> String {
        """
        你是 AI 技能整理助手。下面是一个功能的说明和它现在写死的操作规则，请把它们整理成一份干净、可执行的「操作规范」。

        功能：\(spec.title)（\(spec.place)）
        用途：\(spec.purpose)
        模型看到：\(spec.input)
        要求输出：\(spec.output)

        现有规则（每一条的硬性要求都必须保留，不许删）：
        \(spec.builtin)

        要求：
        - 只输出规范正文：中文，每条一行，以「- 」开头，不超过 12 条
        - 保留上面每一条规则的意思；可以合并同类项、让措辞更明确
        - 最多补 3 条从「用途 / 输出」能直接推出来的注意事项，不要凭空加别的
        - 不要标题、编号、解释、代码块、引号
        """
    }

    static func optimizePrompt(_ spec: FDAISkillSpec, _ s: FDAISkill) -> String {
        let corrections = s.feedback.filter { $0.kind == "correction" }.suffix(8).map {
            "- 「\(clip($0.input, 80))」→ 模型给「\(clip($0.ai, 40))」→ 用户要「\(clip($0.user, 40))」"
        }.joined(separator: "\n")
        let failures = s.feedback.filter { $0.kind == "failure" }.suffix(4).map {
            "- 「\(clip($0.input, 60))」→ 模型答「\(clip($0.ai, 60))」（\(clip($0.why, 40))）"
        }.joined(separator: "\n")
        return """
        你是 AI 技能优化助手。下面是一个功能的操作规范，以及用户最近的纠正和模型出过的问题。请在保留现有每一条硬性要求的前提下，把规范改得更准。

        功能：\(spec.title)（\(spec.place)）
        用途：\(spec.purpose)
        要求输出：\(spec.output)

        现有规范：
        \(s.text)

        用户纠正（输入 → 模型给的 → 用户要的）：
        \(corrections.isEmpty ? "（暂时没有）" : corrections)

        模型出过的问题：
        \(failures.isEmpty ? "（暂时没有）" : failures)

        要求：
        - 只输出新的规范正文：中文，每条一行，以「- 」开头，不超过 14 条
        - 现有规范里的每一条硬性要求都要保留（可以改措辞、合并）
        - 针对纠正里反复出现的偏差，补上或改写对应的规则；只凭这些例子能推出来的才写
        - 纠正之间互相矛盾时，以最近的和出现次数多的为准
        - 不要标题、编号、解释、代码块、引号
        """
    }
}

// MARK: - 登记的技能（内置规则 = 代码里原来写死的那几条）

extension FDAISkills {
    static let specs: [FDAISkillSpec] = [
        FDAISkillSpec(
            id: FDAISkillID.filingClassify,
            title: "文件归宿复核",
            place: "拖文件归档 · 规则没把握时",
            purpose: "规则引擎拿不准时，让模型根据文件名和正文片段判断这个文件该归到哪个类别、哪个目录",
            input: "文件名、正文前 1200 字、类别清单、客户目录候选、规则引擎的初步判断（有时还有飞书里搜到的线索）",
            output: "一个 JSON：category / target / confidence（high|mid|low）/ reason",
            builtin: """
            - 只根据文件名和正文片段判断，不许凭常识补出文件里没有的客户或项目
            - 拿不准就填 high/mid/low 里最低的那个，不要把不确定装成确定
            - 规则引擎的初步判断只是参考，证据更硬时可以推翻它
            """,
            mustKeep: [["正文", "文件名"], ["拿不准", "不确定", "没把握"], ["low", "最低"]]
        ),
        FDAISkillSpec(
            id: FDAISkillID.filingTag,
            title: "文件标签",
            place: "文件归档后 · 打标签",
            purpose: "给文件起 2–5 个标签，方便以后靠标签找回它",
            input: "文件名、正文前 1200 字、规则引擎的候选标签、已有标签库、这个文件的人工标签",
            output: "一个 JSON：{\"tags\":[\"标签1\",\"标签2\"]}",
            builtin: """
            - 标签要短（2–8 个字），是主题 / 型号 / 场景 / 用途这类能区分文件的词
            - 优先复用「已有标签」里合适的；确实没有合适的才自创新标签
            - 不要输出「客户资料 / 公司资料 / 个人隐私资料 / 学习资料 / 紧急资料」这类归档类别
            - 不要输出「文件 / 资料 / 文档 / 报告 / 记录 / 附件」这类泛词，也不要照抄文件名
            - 人工标签里已经有的不要重复
            """,
            mustKeep: [["短", "2–8", "2-8"], ["已有标签", "复用"], ["归档类别", "客户资料"], ["泛词"]]
        ),
        FDAISkillSpec(
            id: FDAISkillID.threadNaming,
            title: "线索起名",
            place: "待办看板 / 线索页 · 每次聚合",
            purpose: "同一个人的同一件事上的几条消息或待办归到一起后，给这件事起一个名字，方便在看板上一眼认出来",
            input: "线索里的待办正文（最多 12 条）、你补的备注",
            output: "一行名字，不超过 12 个字",
            builtin: """
            - 只输出名字本身，一行，不超过 12 个字
            - 说清「什么东西 + 怎么了」，有型号或模块名就带上
            - 不要客套话，不要「待办」「事项」「问题」「事情」「处理」这类泛词
            - 不要引号、书名号、括号、句号、冒号
            """,
            mustKeep: [["12", "十二"], ["型号", "模块"], ["泛词", "待办"], ["引号"]]
        ),
        FDAISkillSpec(
            id: FDAISkillID.todoKeyPerson,
            title: "待办关键角色",
            place: "待办列表 / 看板 · 每张卡上",
            purpose: "给每条待办找出除我之外最关键的人（要联系的人 / 对方 / 责任人），一眼看出这件事该找谁",
            input: "待办正文、来源（飞书 / 剪藏）",
            output: "一行：那个人的名字；没有就输出「无」",
            builtin: """
            - 只输出名字本身，一行，不超过 12 个字；没有就输出「无」
            - 只认待办里明确出现的人（客户、同事、供应商、群里的联系人），不许凭常识编人名
            - 「我」「本人」「自己」不算关键角色
            - 拿不准就输出「无」，不要猜
            """,
            mustKeep: [["无"], ["明确出现", "不许"], ["我", "本人", "自己"]]
        ),
        FDAISkillSpec(
            id: FDAISkillID.todoTags,
            title: "待办标签",
            place: "待办列表 / 看板 · 每张卡上",
            purpose: "给每条待办认出它说的是哪个客户、哪个项目、哪个型号、讨论的是哪块 feature，卡上一眼能分类、能筛选",
            input: "待办正文、来源、已知客户 / 项目 / 型号清单",
            output: "一个 JSON 对象：customer / project / model / feature 四个字符串字段",
            builtin: """
            - 只输出一个 JSON 对象，customer / project / model / feature 四个字段都是字符串；认不出的填空字符串
            - 客户 / 项目 / 型号优先从「已知清单」里选；清单里没有、待办里也没出现过的，不许编
            - feature 用 2–8 个字写清讨论的是哪一块（如 PCB 改版、天线调试、功耗优化），不要写「待办」「问题」「沟通」这类泛词
            - 拿不准就留空，不要猜
            """,
            mustKeep: [["JSON", "json"], ["已知清单", "清单"], ["不许编", "不要编", "没出现"], ["泛词"]]
        ),
        FDAISkillSpec(
            id: FDAISkillID.kbAnswer,
            title: "知识库问答",
            place: "思维宫殿 · 知识库页的提问框",
            purpose: "用户问一个问题，只能根据命中的笔记片段拼出答案",
            input: "问题、命中的前几篇笔记的标题与片段、个人风格（可选）",
            output: "中文短答案，关键结论后用 [[笔记标题]] 标依据",
            builtin: """
            - 中文，先给结论，再给必要的展开；总共不超过 5 句
            - 每条关键结论后面用 [[笔记标题]] 标出依据
            - 片段不足以回答时，用一句话说清「笔记里没有覆盖 X」，不要重复声明，也不要用通用知识冒充笔记内容
            - 最多补一条「通用方向」的建议，并标明这是通用方法、不是你的笔记
            - 不要复述问题，不要寒暄
            """,
            mustKeep: [["结论"], ["[[", "笔记标题"], ["没有覆盖", "没写到", "不足以"], ["通用"]]
        ),
        FDAISkillSpec(
            id: FDAISkillID.larkAbsorb,
            title: "飞书消息吸收",
            place: "飞书面板 · 吸收页",
            purpose: "从所在飞书群里最近的消息里，挑出值得沉淀成知识库条目的那些",
            input: "候选消息（群名、发送人、时间、正文，最多 40 条）",
            output: "一个 JSON：picks 数组，每条含 i / title / summary / kind",
            builtin: """
            - 值得收的：技术结论、排查经验、流程规范、工具用法、客户或项目的关键信息、别人回答过的问题
            - 不值得收的：闲聊、通知、表情、纯催办、没有任何信息量的回复
            - title 不超过 14 字，说清主题；summary 不超过 80 字，说清结论或要点
            - 最多挑 8 条；一条都不值得就返回空数组
            """,
            mustKeep: [["技术结论"], ["闲聊"], ["title", "标题"], ["8 条", "8条", "八条"]]
        ),
        FDAISkillSpec(
            id: FDAISkillID.larkFAQ,
            title: "FAQ 反哺",
            place: "飞书面板 · FAQ 页 · 每周一期",
            purpose: "把个人知识库里的笔记和收进来的飞书内容整理成可以交给公司的 FAQ",
            input: "笔记标题与正文、收进来的飞书条目（标题 / 群名 / 摘要）",
            output: "一个 JSON：faqs 数组，每条含 q / a / source / tags",
            builtin: """
            - 每条问答只写素材里有的内容，不许编造；素材里没有依据的问题不要出
            - 问题写成同事会问的样子（一句完整的话），答案 2–4 句，直接给结论和做法
            - 涉及具体客户名、序列号、未公开项目的信息不要写进去，改成通用说法
            - 最多 12 条，按对同事的价值从高到低排
            """,
            mustKeep: [["编造"], ["同事"], ["客户名", "序列号"], ["12 条", "12条", "十二条"]]
        ),
        FDAISkillSpec(
            id: FDAISkillID.larkRole,
            title: "岗位识别与建议",
            place: "飞书登录后 · 识别岗位",
            purpose: "根据员工在飞书和本地知识库里的线索，推断部门、岗位和职业信息，并给出这只知识库猫接下来可以帮他做什么的建议",
            input: "姓名 / 邮箱 / 城市、所在飞书群名、本人最近的发言、知识库里的客户项目、部门与产品线候选、已有画像",
            output: "一个 JSON：confidence、各画像字段、evidence、recommendations",
            builtin: """
            - 岗位写具体一点（如「FAE 现场应用工程师」），依据是群名和本人发言里反复出现的工作内容
            - 拿不准的字段留空；confidence 表示整体把握：high = 群名和发言都指向同一岗位，mid = 只有一方面，low = 线索很少
            - evidence 写 2–4 条，每条一句话，说明是从哪条线索推出来的
            - recommendations 给 3–4 条，是「这只知识库猫接下来可以帮他做什么」的具体建议，分别围绕：知识库里该重点补哪块、该盯哪些飞书群、学习成长目标、待办与工作记录。每条 title 不超过 12 字，detail 不超过 60 字
            """,
            mustKeep: [["岗位"], ["留空"], ["confidence", "把握"], ["evidence", "依据"], ["recommendations", "建议"]]
        ),
    ]
}

// MARK: - 离线自检

enum FDAISkillsSelfTest {

    static func run() -> Bool {
        var ok = true
        func check(_ c: Bool, _ what: String) {
            print((c ? "PASS  " : "FAIL  ") + what)
            if !c { ok = false }
        }

        // 自检不碰真实数据：必须用 FILEDROP_SKILLS 指到临时文件
        guard ProcessInfo.processInfo.environment["FILEDROP_SKILLS"] != nil else {
            print("FAIL  自检要先设 FILEDROP_SKILLS 指到临时文件")
            return false
        }
        let fm = FileManager.default
        try? fm.removeItem(at: FDAISkills.file)
        FDAISkills.reload()
        let realAsk = FDAISkills.ask
        let realReady = FDAISkills.modelReady
        defer { FDAISkills.ask = realAsk; FDAISkills.modelReady = realReady }
        let naming = FDAISkills.spec(FDAISkillID.threadNaming)!

        // 登记
        // 豆包（办公模式）· 2026-12-17：不再写死个数 —— 以后再加用到模型的功能，这里加一个 id 就行
        let expected: Set<String> = [FDAISkillID.filingClassify, FDAISkillID.filingTag, FDAISkillID.threadNaming,
                                     FDAISkillID.kbAnswer, FDAISkillID.larkAbsorb, FDAISkillID.larkFAQ,
                                     FDAISkillID.larkRole, FDAISkillID.todoKeyPerson, FDAISkillID.todoTags]
        check(Set(FDAISkills.specs.map { $0.id }) == expected, "登记了 \(expected.count) 个用到模型的功能")
        check(Set(FDAISkills.specs.map { $0.id }).count == FDAISkills.specs.count, "技能 id 不重复")
        for s in FDAISkills.specs {
            check(!s.builtin.isEmpty && !s.mustKeep.isEmpty && !s.title.isEmpty, "「\(s.title)」登记齐全")
            check(FDAISkills.valid(s.builtin, for: s) == s.builtin, "「\(s.title)」的内置规则自己能过校验")
        }

        // 缺了自动补（没有模型）
        var asked: [String] = []
        FDAISkills.modelReady = { false }
        FDAISkills.ask = { p, _ in asked.append(p); return nil }
        let made = FDAISkills.bootstrap(wait: true)
        check(made.count == expected.count, "缺的 \(expected.count) 条一次补齐")
        check(asked.isEmpty, "没开模型就不问模型")
        check(FDAISkills.skill(FDAISkillID.threadNaming)?.origin == "builtin", "没模型时按内置规则建档")
        check(FDAISkills.bootstrap(wait: true).isEmpty, "已经有的不会重复生成")

        // 有模型：整理成一份规范；校验不过就退回内置
        try? fm.removeItem(at: FDAISkills.file)
        FDAISkills.reload()
        FDAISkills.modelReady = { true }
        FDAISkills.ask = { p, _ in
            if p.contains("线索起名") {
                return "- 只输出一行名字，不超过 12 个字\n- 有型号或模块名就带上，说清什么东西怎么了\n- 不要待办这类泛词\n- 不要引号和标点"
            }
            if p.contains("文件归宿复核") { return "抱歉，我无法完成" }
            return nil
        }
        FDAISkills.bootstrap(wait: true)
        let n2 = FDAISkills.skill(FDAISkillID.threadNaming)
        check(n2?.origin == "generated", "模型整理通过校验 → 记为「AI 整理」")
        check(n2?.history.first?.origin == "builtin", "整理前的内置版本留在历史里")
        check(n2?.history.count == 1 && n2?.version == 2, "版本号与历史对得上")
        check(FDAISkills.skill(FDAISkillID.filingClassify)?.origin == "builtin", "模型拒答 → 退回内置规则")

        // 校验
        check(FDAISkills.valid("- 只输出名字，不超过 12 个字\n- 带型号或模块名\n- 不要泛词\n- 不要引号和标点", for: naming) != nil,
              "校验：硬性要求都在就通过")
        check(FDAISkills.valid("- 随便起个名字就行，越短越好", for: naming) == nil, "校验：丢了硬性要求就作废")
        check(FDAISkills.valid("```\n- 不超过 12 个字，带型号或模块名，不要泛词，不要引号和标点\n```", for: naming) != nil,
              "校验：模型包了代码块也能抠出来")
        check(FDAISkills.valid("1. 不超过 12 个字，带型号或模块名，不要泛词，不要引号和标点", for: naming) != nil,
              "校验：带编号的条目也认")
        check(FDAISkills.valid("{\"a\":1}", for: naming) == nil, "校验：JSON 不算规范")
        check(FDAISkills.valid("太短", for: naming) == nil, "校验：太短作废")

        // 手动改 → 锁定
        FDAISkills.saveUser(FDAISkillID.threadNaming,
                            text: "- 名字不超过 12 个字，带型号，不要泛词，不要引号\n- 英文缩写保留原样")
        let n3 = FDAISkills.skill(FDAISkillID.threadNaming)!
        check(n3.origin == "user" && n3.locked && n3.version == n2!.version + 1, "手动改过 → 记为「你改过」并锁定")
        check(FDAISkills.rules(FDAISkillID.threadNaming).contains("英文缩写"), "提示词里用的是你写的规范")

        // 纠正进提示词
        FDAISkills.noteCorrection(FDAISkillID.threadNaming, input: "SC236 开机串口日志抓不到",
                                  ai: "日志抓取", user: "SC236串口日志")
        let b = FDAISkills.block(FDAISkillID.threadNaming)
        check(b.contains("用户纠正过的例子") && b.contains("SC236串口日志") && b.contains("英文缩写"),
              "纠正过的例子跟着规范一起进提示词")
        FDAISkills.noteCorrection(FDAISkillID.threadNaming, input: "SC236 开机串口日志抓不到",
                                  ai: "日志抓取", user: "SC236串口日志")
        check(FDAISkills.skill(FDAISkillID.threadNaming)!.stats.corrections == 1, "同一条纠正重复记只算一次")

        // 停用
        FDAISkills.setEnabled(FDAISkillID.threadNaming, false)
        check(FDAISkills.rules(FDAISkillID.threadNaming) == naming.builtin, "停用后回到内置规则")
        check(!FDAISkills.block(FDAISkillID.threadNaming).contains("用户纠正过的例子"), "停用后不塞例子")
        FDAISkills.setEnabled(FDAISkillID.threadNaming, true)

        // 攒够自动优化；锁定时不动
        var optCalls = 0
        FDAISkills.ask = { _, _ in
            optCalls += 1
            return "- 名字不超过 12 个字，带型号或模块名，不要泛词，不要引号\n- 型号里的字母数字保留原样（如 SC236）"
        }
        FDAISkills.noteCorrection(FDAISkillID.threadNaming, input: "NFC apk 打不开", ai: "apk问题", user: "NFC apk打不开")
        check(optCalls == 0, "纠正没攒够不优化")
        FDAISkills.noteCorrection(FDAISkillID.threadNaming, input: "光感日志", ai: "日志", user: "光感sensor日志抓取")
        check(optCalls == 0 && FDAISkills.skill(FDAISkillID.threadNaming)!.stats.sinceOptimize == 3,
              "你锁定时自动优化不动手")
        FDAISkills.setLocked(FDAISkillID.threadNaming, false)
        FDAISkills.noteCorrection(FDAISkillID.threadNaming, input: "照度计偏差", ai: "偏差", user: "照度计lux偏差")
        check(FDAISkills.waitIdle(10) && optCalls == 1, "攒够且没锁 → 自动优化一次")
        let n5 = FDAISkills.skill(FDAISkillID.threadNaming)!
        check(n5.origin == "optimized" && n5.stats.sinceOptimize == 0 && !n5.lastOptimizedAt.isEmpty,
              "优化后记为新版本并清零计数")
        check(n5.text.contains("SC236"), "优化后的规范用上了纠正里的经验")
        check(n5.history.last?.origin == "user", "优化前的版本留在历史里")

        // 优化结果没通过校验：不动现有规范
        FDAISkills.ask = { _, _ in "随便写" }
        check(!FDAISkills.optimize(FDAISkillID.threadNaming, manual: true, wait: true), "优化结果不合格就不动现有规范")
        check(FDAISkills.skill(FDAISkillID.threadNaming)!.text == n5.text, "现有规范原样保留")

        // 回退
        let before = FDAISkills.skill(FDAISkillID.threadNaming)!.text
        check(FDAISkills.rollback(FDAISkillID.threadNaming), "回退上一版")
        check(FDAISkills.skill(FDAISkillID.threadNaming)!.text != before, "回退后内容变了")
        check(FDAISkills.rollback(FDAISkillID.threadNaming), "再回退一次切回来")
        check(FDAISkills.skill(FDAISkillID.threadNaming)!.text == before, "回退可以来回切")

        // 失败样例
        FDAISkills.noteFailure(FDAISkillID.larkFAQ, input: "素材…", output: "对不起，我无法…", why: "模型拒答")
        let f = FDAISkills.skill(FDAISkillID.larkFAQ)!
        check(f.feedback.last?.kind == "failure", "失败也记下来")
        check(!FDAISkills.block(FDAISkillID.larkFAQ).contains("对不起"), "失败的例子不进提示词")

        // 调用次数
        FDAISkills.noteCall(FDAISkillID.larkRole, ok: true)
        FDAISkills.noteCall(FDAISkillID.larkRole, ok: false)
        let r = FDAISkills.skill(FDAISkillID.larkRole)!
        check(r.stats.calls == 2 && r.stats.fails == 1, "调用次数与失败次数")

        // 恢复内置
        FDAISkills.restoreBuiltin(FDAISkillID.threadNaming)
        check(FDAISkills.rules(FDAISkillID.threadNaming) == naming.builtin
              && FDAISkills.skill(FDAISkillID.threadNaming)!.locked == false, "恢复内置并解锁")

        // 存盘
        let v = FDAISkills.skill(FDAISkillID.threadNaming)!.version
        FDAISkills.flush()
        FDAISkills.reload()
        let again = FDAISkills.skill(FDAISkillID.threadNaming)!
        check(again.version == v && !again.history.isEmpty, "存盘后重新读得回来")
        check(FDAISkills.options().autoOptimize && FDAISkills.options().autoGenerate, "自动生成与自动优化默认开着")
        FDAISkills.setOptions(autoOptimize: false)
        check(!FDAISkills.options().autoOptimize, "自动优化可以关掉")

        // 纠正样例有上限（先关掉自动优化，免得后台任务往里塞失败样例）
        check(FDAISkills.waitIdle(5), "后台没有任务")
        for i in 0..<40 {
            FDAISkills.noteCorrection(FDAISkillID.larkAbsorb, input: "消息 \(i)", ai: "标题 \(i)", user: "不要 \(i)")
        }
        check(FDAISkills.skill(FDAISkillID.larkAbsorb)!.feedback.count == 30, "纠正样例最多留 30 条")
        FDAISkills.clearFeedback(FDAISkillID.larkAbsorb)
        check(FDAISkills.skill(FDAISkillID.larkAbsorb)!.feedback.isEmpty, "可以清空纠正样例")
        FDAISkills.setOptions(autoOptimize: true)

        // 老文件
        try? "{\"skills\":{\"thread.naming\":{\"text\":\"- 12 个字 型号 泛词 引号\"}}}".data(using: .utf8)?
            .write(to: FDAISkills.file)
        FDAISkills.reload()
        let old = FDAISkills.skill(FDAISkillID.threadNaming)
        check(old?.enabled == true && old?.version == 1 && old?.stats.calls == 0, "只有正文的旧文件也读得开")

        print(ok ? "AI 技能自检全部通过" : "AI 技能自检有失败项")
        return ok
    }
}
