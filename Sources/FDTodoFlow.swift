//
//  FDTodoFlow.swift
//  待办流程：把 Multica（github.com/multica-ai/multica）「人和编程智能体共用一块看板」的任务模型搬到本地待办上。
//
//  移植过来的口径（来自 Multica 文档 Issues / Core concepts / Runs）：
//  · 一条待办 = 一个 Issue：状态、优先级、指派（我 / 智能体）、活动流、执行记录都挂在它上面
//  · 七个内置状态、四段生命周期：待排期 / 待办（未开始）· 进行中 / 待评审 / 阻塞（已开始）· 已完成 · 已取消
//  · 指派给智能体 → 立刻入队（待排期除外）；运行时离线 → 排队等待
//  · 智能体开工 → 进行中；交付 → 待评审（评审门：只有人能拍板完成）
//  · 运行失败、没有别的运行、也没触发重试 → 进行中回滚到待办
//  · 失败自动重试、超时终止；需要人拍板的事进「收件箱」
//  · Autopilot：定时把排队中的运行派出去；把跑过智能体、但运行早没了的「进行中」收回待办（人工自己排的不动）
//  · 已收尾的可以归档：归档后页面上再也看不到它（数据还留在文件里）
//
//  豆包（办公模式）· 2026-12-14：修了「已完成的待办又弹出来」—— 归档字段向后兼容、人工排的进行中不再被自动收回
//
//  只用 Foundation / Dispatch，状态在 ~/.filedrop/todo-flow.json，不依赖 macOS 专有机制
//  （Windows 客户端可照搬同一份 JSON 口径与状态机）。
//
//  豆包（办公模式）· 2026-12-14 新增
//

import Foundation

// MARK: - 状态

enum FDFlowCategory: String, Codable {
    case unstarted, started, done, closed
}

/// 七个内置状态（名字与 Multica 一致）
enum FDFlowStatus: String, Codable, CaseIterable {
    case backlog, todo
    case inProgress = "in_progress"
    case inReview = "in_review"
    case blocked, done, cancelled

    var category: FDFlowCategory {
        switch self {
        case .backlog, .todo: return .unstarted
        case .inProgress, .inReview, .blocked: return .started
        case .done: return .done
        case .cancelled: return .closed
        }
    }

    var label: String {
        switch self {
        case .backlog: return "待排期"
        case .todo: return "待办"
        case .inProgress: return "进行中"
        case .inReview: return "待评审"
        case .blocked: return "阻塞"
        case .done: return "已完成"
        case .cancelled: return "已取消"
        }
    }

    var isTerminal: Bool { self == .done || self == .cancelled }

    /// 看板五列：待办（待排期 + 待办）/ 进行中 / 待评审 / 阻塞 / 已完成（已完成 + 已取消）
    static let boardColumns: [(title: String, statuses: [FDFlowStatus])] = [
        ("待办", [.backlog, .todo]),
        ("进行中", [.inProgress]),
        ("待评审", [.inReview]),
        ("阻塞", [.blocked]),
        ("已完成", [.done, .cancelled])
    ]

    static func columnIndex(of s: FDFlowStatus) -> Int {
        boardColumns.firstIndex { $0.statuses.contains(s) } ?? 0
    }
}

// MARK: - 指派

enum FDFlowAssignee: Equatable {
    case none            // 没指派
    case me              // 我自己
    case agent(String)   // 智能体（agent id）

    var agentID: String? { if case .agent(let id) = self { return id }; return nil }
    var isAgent: Bool { agentID != nil }
}

extension FDFlowAssignee: Codable {
    private enum K: String, CodingKey { case kind, id }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "me": self = .me
        case "agent": self = .agent(try c.decode(String.self, forKey: .id))
        default: self = .none
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case .none: try c.encode("none", forKey: .kind)
        case .me: try c.encode("me", forKey: .kind)
        case .agent(let id):
            try c.encode("agent", forKey: .kind)
            try c.encode(id, forKey: .id)
        }
    }
}

// MARK: - 记录

struct FDFlowLogLine: Codable {
    var at: Date
    var stream: String      // out / err / sys
    var text: String
}

/// 一次运行（Multica 的 Run）：一个 Issue 可以有多次运行；运行结束 ≠ 这件事做完
struct FDFlowRun: Codable {
    var id: String
    var agent: String
    var trigger: String     // assign / manual / retry
    var state: String       // queued / running / succeeded / failed / cancelled / timeout
    var queuedAt: Date
    var startedAt: Date?
    var endedAt: Date?
    var attempt: Int
    var command: [String]
    var workdir: String
    var exitCode: Int?
    var summary: String?
    var reason: String?
    var log: [FDFlowLogLine]

    var isActive: Bool { state == "queued" || state == "running" }

    var stateLabel: String {
        switch state {
        case "queued": return "排队中"
        case "running": return "运行中"
        case "succeeded": return "成功"
        case "failed": return "失败"
        case "cancelled": return "已取消"
        case "timeout": return "超时"
        default: return state
        }
    }

    var triggerLabel: String {
        switch trigger {
        case "assign": return "指派即开工"
        case "manual": return "手动开工"
        case "retry": return "自动重试"
        default: return trigger
        }
    }

    var duration: TimeInterval? {
        guard let s = startedAt else { return nil }
        return (endedAt ?? Date()).timeIntervalSince(s)
    }

    var durationText: String {
        guard let d = duration else { return "—" }
        let sec = max(0, Int(d.rounded()))
        if sec < 60 { return "\(sec) 秒" }
        if sec < 3600 { return "\(sec / 60) 分 \(sec % 60) 秒" }
        return "\(sec / 3600) 小时 \((sec % 3600) / 60) 分"
    }
}

/// 活动流里的一条（状态变更 / 指派 / 评论 / 运行 / 评审）
struct FDFlowEvent: Codable {
    var at: Date
    var kind: String        // status / assign / comment / run / review / system
    var who: String
    var text: String
    var from: String?
    var to: String?
}

/// 收件箱里的一条：需要人拍板才进
struct FDFlowNotice: Codable {
    var id: String
    var at: Date
    var key: String
    var kind: String        // review / failed / blocked
    var text: String
    var read: Bool
}

struct FDFlowIssue: Codable {
    var key: String
    var text: String
    var noteRel: String
    var noteTitle: String
    var source: String
    var link: String?
    var status: FDFlowStatus
    var assignee: FDFlowAssignee
    var createdAt: Date
    var updatedAt: Date
    var blockedReason: String?
    var runs: [FDFlowRun]
    var events: [FDFlowEvent]
    /// 豆包（办公模式）· 2026-12-14：图片待办对应的图片文件（绝对路径）；老记录没有这个字段就是 nil
    var image: String? = nil
    /// 豆包（办公模式）· 2026-12-14：已收尾后归档 —— 页面上再也看不到它（看板 / 列表 / 线索页），数据还留在文件里
    var archived: Bool = false
    var archivedAt: Date? = nil

    var activeRuns: [FDFlowRun] { runs.filter { $0.isActive } }
    var lastRun: FDFlowRun? { runs.last }
    var runningRun: FDFlowRun? { runs.last { $0.state == "running" } }
    var queuedRun: FDFlowRun? { runs.last { $0.state == "queued" } }

    /// 用快照还原成一条待办（给「完成 / 重新打开」这类要动源头的动作用）
    var todo: FDTodo {
        var t = FDTodo(text: text, noteRel: noteRel, noteTitle: noteTitle, modified: updatedAt)
        t.link = link
        t.source = source
        t.image = image
        return t
    }
}

extension FDFlowIssue {
    private enum CodingKeys: String, CodingKey {
        case key, text, noteRel, noteTitle, source, link, status, assignee
        case createdAt, updatedAt, blockedReason, runs, events, image, archived, archivedAt
    }

    /// 豆包（办公模式）· 2026-12-14：老文件里没有 archived / archivedAt，缺了就当没归档 ——
    /// 不能因为少了新字段整份 todo-flow.json 读不出来
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        text = try c.decode(String.self, forKey: .text)
        noteRel = try c.decodeIfPresent(String.self, forKey: .noteRel) ?? ""
        noteTitle = try c.decodeIfPresent(String.self, forKey: .noteTitle) ?? ""
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        link = try c.decodeIfPresent(String.self, forKey: .link)
        status = try c.decode(FDFlowStatus.self, forKey: .status)
        assignee = try c.decode(FDFlowAssignee.self, forKey: .assignee)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        blockedReason = try c.decodeIfPresent(String.self, forKey: .blockedReason)
        runs = try c.decodeIfPresent([FDFlowRun].self, forKey: .runs) ?? []
        events = try c.decodeIfPresent([FDFlowEvent].self, forKey: .events) ?? []
        image = try c.decodeIfPresent(String.self, forKey: .image)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
    }
}

// MARK: - 智能体与运行时

struct FDFlowAgentSpec: Codable, Equatable {
    var id: String
    var name: String
    var bins: [String]       // 可执行文件名（按顺序找）
    var args: [String]       // 无头模式的参数；"{prompt}" 会被待办内容替换

    var displayCommand: String {
        ([bins.first ?? id] + args.map { $0 == "{prompt}" ? "「待办内容」" : $0 }).joined(separator: " ")
    }
}

enum FDFlowAgents {
    /// Multica 支持的 agent CLI 里挑常见的几个；参数按各家常见的无头模式填，可在设置里改
    static let defaults: [FDFlowAgentSpec] = [
        FDFlowAgentSpec(id: "claude", name: "Claude Code", bins: ["claude"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "codex", name: "OpenAI Codex", bins: ["codex"], args: ["exec", "{prompt}"]),
        FDFlowAgentSpec(id: "cursor-agent", name: "Cursor Agent", bins: ["cursor-agent"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "copilot", name: "GitHub Copilot CLI", bins: ["copilot"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "opencode", name: "OpenCode", bins: ["opencode"], args: ["run", "{prompt}"]),
        FDFlowAgentSpec(id: "qwen", name: "Qwen Code", bins: ["qwen"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "kimi", name: "Kimi", bins: ["kimi"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "mcode", name: "MiniMax Code", bins: ["mcode"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "droid", name: "Factory Droid", bins: ["droid"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "amp", name: "Amp", bins: ["amp"], args: ["-x", "{prompt}"]),
        FDFlowAgentSpec(id: "grok", name: "Grok", bins: ["grok"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "agy", name: "Antigravity", bins: ["agy"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "traecli", name: "Trae CLI", bins: ["traecli"], args: ["-p", "{prompt}"]),
        FDFlowAgentSpec(id: "codebuddy", name: "CodeBuddy", bins: ["codebuddy"], args: ["-p", "{prompt}"])
    ]

    /// 找可执行文件：PATH + 常见安装目录（GUI 程序拿到的 PATH 往往很短）
    static func searchDirs() -> [String] {
        var dirs: [String] = []
        let env = ProcessInfo.processInfo.environment
        if let p = env["KUROCAT_FLOW_PATH"], !p.isEmpty { dirs += p.split(separator: ":").map(String.init) }
        if let p = env["PATH"], !p.isEmpty { dirs += p.split(separator: ":").map(String.init) }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        dirs += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/opt/local/bin",
                 home + "/.local/bin", home + "/bin", home + "/.bun/bin",
                 home + "/.npm-global/bin", home + "/.volta/bin"]
        var seen = Set<String>()
        var out: [String] = []
        for d in dirs where !d.isEmpty && !seen.contains(d) {
            seen.insert(d)
            out.append(d)
        }
        return out
    }

    static func find(_ bins: [String]) -> String? {
        let fm = FileManager.default
        for b in bins where b.hasPrefix("/") {
            if fm.isExecutableFile(atPath: b) { return b }
        }
        for d in searchDirs() {
            for b in bins where !b.isEmpty && !b.hasPrefix("/") {
                let p = d + "/" + b
                if fm.isExecutableFile(atPath: p) { return p }
            }
        }
        return nil
    }

    private static let verLock = NSLock()
    private static var verCache: [String: (at: Date, text: String?)] = [:]

    /// 跑一次 `--version`（最多等 4 秒），结果缓存 10 分钟
    static func version(_ path: String) -> String? {
        verLock.lock()
        if let c = verCache[path], Date().timeIntervalSince(c.at) < 600 {
            verLock.unlock()
            return c.text
        }
        verLock.unlock()

        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["--version"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        var out = Data()
        let holder = NSLock()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            holder.lock(); out.append(d); holder.unlock()
        }
        do { try p.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(4)
        while p.isRunning && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        if p.isRunning { p.terminate() }
        holder.lock()
        let text = String(data: out, encoding: .utf8)?
            .split(separator: "\n").first.map { String($0).trimmingCharacters(in: .whitespaces) }
        holder.unlock()
        verLock.lock()
        verCache[path] = (Date(), text)
        verLock.unlock()
        return text
    }
}

struct FDFlowRuntime {
    var id: String
    var name: String
    var path: String?
    var version: String?
    var enabled: Bool
    var online: Bool { path != nil && enabled }
}

/// 运行时快照：路径同步找（几次 stat），版本号后台补
final class FDFlowRuntimes {
    static let shared = FDFlowRuntimes()

    private let lock = NSLock()
    private var versions: [String: String?] = [:]
    private var probing = false

    func snapshot(_ specs: [FDFlowAgentSpec], off: [String]) -> [FDFlowRuntime] {
        var out: [FDFlowRuntime] = []
        var needProbe: [String] = []
        for s in specs {
            let path = FDFlowAgents.find(s.bins)
            lock.lock()
            let v = versions[path ?? ""]
            lock.unlock()
            if let path, v == nil { needProbe.append(path) }
            out.append(FDFlowRuntime(id: s.id, name: s.name, path: path, version: v ?? nil,
                                     enabled: !off.contains(s.id)))
        }
        if !needProbe.isEmpty { probe(needProbe) }
        return out
    }

    private func probe(_ paths: [String]) {
        lock.lock()
        if probing { lock.unlock(); return }
        probing = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var got: [String: String?] = [:]
            for p in paths { got[p] = FDFlowAgents.version(p) }
            guard let self else { return }
            self.lock.lock()
            for (k, v) in got { self.versions[k] = v }
            self.probing = false
            self.lock.unlock()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: FDTodoFlow.changed, object: nil)
            }
        }
    }
}

// MARK: - 设置

struct FDFlowSettings: Codable {
    var autoStart = true          // 排队中的运行自动开工（Autopilot）
    var autoRetry = true          // 失败自动重试
    var maxRetries = 1            // 最多重试几次（不含首次）
    var timeoutMinutes = 20       // 单次运行超时
    var timeoutSeconds = 0        // 自检用：>0 时按秒算超时
    var workdir = ""              // 智能体在哪个目录里干活；空 = 知识库
    var agentOff: [String] = []   // 停用的智能体
    var agentArgs: [String: [String]] = [:]   // 改过的命令参数
    var customAgents: [FDFlowAgentSpec] = []  // 自定义 / 自检注入的智能体
}

// MARK: - 流程存储与规则

final class FDTodoFlow {
    static let shared = FDTodoFlow()
    static var file: URL { FD.stateFile("todo-flow.json") }
    static let changed = Notification.Name("FDTodoFlowChanged")

    /// 收件箱新来一条（主线程）：给猫提示用
    var onNotice: ((FDFlowNotice) -> Void)?

    private struct File: Codable {
        var issues: [String: FDFlowIssue]
        var notices: [FDFlowNotice]
        var settings: FDFlowSettings
    }

    private let lock = NSLock()
    private var issues: [String: FDFlowIssue] = [:]
    private var notices: [FDFlowNotice] = []
    private var settings = FDFlowSettings()
    private var loaded = false
    private var timer: Timer?

    private init() {}

    // MARK: 读写

    private func ensureLocked() {
        guard !loaded else { return }
        loaded = true
        guard let d = try? Data(contentsOf: FDTodoFlow.file) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let f = try? dec.decode(File.self, from: d) else {
            FD.log("待办流程：todo-flow.json 读不出来，按空处理")
            return
        }
        issues = f.issues
        notices = f.notices
        settings = f.settings
    }

    private func saveLocked() {
        let f = File(issues: issues, notices: notices, settings: settings)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(f) else { return }
        let url = FDTodoFlow.file
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: url, options: .atomic)
    }

    private func post() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: FDTodoFlow.changed, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: FDTodoFlow.changed, object: nil)
            }
        }
    }

    /// 自检用：丢掉内存里的状态，下次读文件
    func resetForTest() {
        lock.lock()
        issues = [:]; notices = []; settings = FDFlowSettings(); loaded = false
        lock.unlock()
    }

    // MARK: 查

    func issue(_ key: String) -> FDFlowIssue? {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return issues[key]
    }

    /// 豆包（办公模式）· 2026-12-14：默认不含已归档的（页面上再也看不到它们）
    func allIssues(includeArchived: Bool = false) -> [FDFlowIssue] {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return issues.values
            .filter { includeArchived || !$0.archived }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// 归档 / 取消归档。归档后页面上再也看不到它；只有已收尾（已完成 / 已取消）的能归档
    func setArchived(_ on: Bool, key: String) {
        lock.lock()
        ensureLocked()
        guard var it = issues[key], it.archived != on else { lock.unlock(); return }
        if on, !it.status.isTerminal { lock.unlock(); return }
        it.archived = on
        it.archivedAt = on ? Date() : nil
        it.updatedAt = Date()
        addEventLocked(&it, kind: "system", who: "我",
                       text: on ? "已归档：页面上不再显示" : "取消归档", from: nil, to: nil)
        issues[key] = it
        saveLocked()
        lock.unlock()
        post()
    }

    func isArchived(_ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return issues[key]?.archived ?? false
    }

    /// 把所有已收尾（已完成 / 已取消）的一次性归档，返回归档了几条
    @discardableResult
    func archiveAllFinished() -> Int {
        lock.lock()
        ensureLocked()
        var n = 0
        let now = Date()
        for (k, var it) in issues where it.status.isTerminal && !it.archived {
            it.archived = true
            it.archivedAt = now
            it.updatedAt = now
            addEventLocked(&it, kind: "system", who: "我", text: "已归档：页面上不再显示", from: nil, to: nil)
            issues[k] = it
            n += 1
        }
        if n > 0 { saveLocked() }
        lock.unlock()
        if n > 0 { post() }
        return n
    }

    /// 自检用：把某条的最后更新时间往回拨（模拟「早就排进进行中、一直没动静」）
    func debugBackdate(key: String, seconds: TimeInterval) {
        lock.lock()
        ensureLocked()
        if var it = issues[key] {
            it.updatedAt = Date().addingTimeInterval(-seconds)
            issues[key] = it
            saveLocked()
        }
        lock.unlock()
    }

    /// 这条待办有没有流程记录；没有就现建一条（默认：待办 · 指派给我）
    @discardableResult
    func touch(_ t: FDTodo) -> FDFlowIssue {
        let k = FDDone.key(t)
        lock.lock()
        ensureLocked()
        if var it = issues[k] {
            var dirty = false
            if it.text != t.text { it.text = t.text; dirty = true }
            if it.noteTitle != t.noteTitle { it.noteTitle = t.noteTitle; dirty = true }
            if it.link != t.link { it.link = t.link; dirty = true }
            if it.image != t.image { it.image = t.image; dirty = true }
            if dirty { it.updatedAt = Date(); issues[k] = it; saveLocked() }
            lock.unlock()
            return it
        }
        let now = Date()
        let it = FDFlowIssue(key: k, text: t.text, noteRel: t.noteRel, noteTitle: t.noteTitle,
                             source: t.source, link: t.link, status: .todo, assignee: .me,
                             createdAt: now, updatedAt: now, blockedReason: nil, runs: [], events: [
                                FDFlowEvent(at: now, kind: "system", who: "系统", text: "进入流程：待办 · 指派给我",
                                            from: nil, to: nil)
                             ], image: t.image)
        issues[k] = it
        saveLocked()
        lock.unlock()
        return it
    }

    func isCancelled(_ t: FDTodo) -> Bool {
        let k = FDDone.key(t)
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return issues[k]?.status == .cancelled
    }

    /// 豆包（办公模式）· 2026-12-15：改标题 —— 这张卡搬到新主键下，
    /// 状态 / 指派 / 运行记录 / 活动流 / 归档都带着走（没有卡就什么都不做）
    func rekey(from old: String, to new: String, text: String) {
        guard old != new else { return }
        lock.lock()
        ensureLocked()
        guard var it = issues[old] else { lock.unlock(); return }
        issues.removeValue(forKey: old)
        let before = it.text
        it.key = new
        it.text = text
        it.updatedAt = Date()
        addEventLocked(&it, kind: "system", who: "我",
                       text: "改标题：「\(before.prefix(18))」→「\(text.prefix(18))」")
        issues[new] = it
        for i in notices.indices where notices[i].key == old { notices[i].key = new }
        saveLocked()
        lock.unlock()
        post()
    }

    func settingsSnapshot() -> FDFlowSettings {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return settings
    }

    func updateSettings(_ body: (inout FDFlowSettings) -> Void) {
        lock.lock()
        ensureLocked()
        body(&settings)
        saveLocked()
        lock.unlock()
        post()
        pump()
    }

    func specs() -> [FDFlowAgentSpec] {
        let s = settingsSnapshot()
        return FDFlowAgents.defaults + s.customAgents
    }

    func spec(_ id: String) -> FDFlowAgentSpec {
        let s = settingsSnapshot()
        return FDTodoFlow.spec(id, settings: s)
    }

    static func spec(_ id: String, settings: FDFlowSettings) -> FDFlowAgentSpec {
        var base = (FDFlowAgents.defaults + settings.customAgents).first { $0.id == id }
            ?? FDFlowAgentSpec(id: id, name: id, bins: [id], args: ["-p", "{prompt}"])
        if let a = settings.agentArgs[id], !a.isEmpty { base.args = a }
        return base
    }

    func runtimes() -> [FDFlowRuntime] {
        let s = settingsSnapshot()
        return FDFlowRuntimes.shared.snapshot(FDTodoFlow.specs(settings: s), off: s.agentOff)
    }

    static func specs(settings: FDFlowSettings) -> [FDFlowAgentSpec] {
        FDFlowAgents.defaults + settings.customAgents
    }

    // MARK: 收件箱

    func allNotices() -> [FDFlowNotice] {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return notices.sorted { $0.at > $1.at }
    }

    func unreadNotices() -> [FDFlowNotice] {
        allNotices().filter { !$0.read }
    }

    func markRead(_ id: String) {
        lock.lock()
        ensureLocked()
        if let i = notices.firstIndex(where: { $0.id == id }) {
            notices[i].read = true
            saveLocked()
        }
        lock.unlock()
        post()
    }

    func markAllRead() {
        lock.lock()
        ensureLocked()
        for i in notices.indices { notices[i].read = true }
        saveLocked()
        lock.unlock()
        post()
    }

    /// 自检用：直接塞一条未读提醒（真实的提醒由智能体交付 / 失败时产生）
    func debugPushNotice(key: String, kind: String = "review", text: String = "自检") {
        lock.lock()
        ensureLocked()
        _ = pushNoticeLocked(key: key, kind: kind, text: text)
        saveLocked()
        lock.unlock()
        post()
    }

    private func pushNoticeLocked(key: String, kind: String, text: String) -> FDFlowNotice {
        // 同一件事、同一类提醒只留一条未读的，免得刷屏
        if let i = notices.firstIndex(where: { $0.key == key && $0.kind == kind && !$0.read }) {
            notices[i].text = text
            notices[i].at = Date()
            return notices[i]
        }
        let n = FDFlowNotice(id: "n-" + FDTodoFlow.newID(), at: Date(), key: key, kind: kind,
                             text: text, read: false)
        notices.insert(n, at: 0)
        if notices.count > 200 { notices = Array(notices.prefix(200)) }
        return n
    }

    // MARK: 活动流

    private func addEventLocked(_ it: inout FDFlowIssue, kind: String, who: String, text: String,
                                from: FDFlowStatus? = nil, to: FDFlowStatus? = nil) {
        it.events.append(FDFlowEvent(at: Date(), kind: kind, who: who, text: text,
                                     from: from?.rawValue, to: to?.rawValue))
        if it.events.count > 200 { it.events = Array(it.events.suffix(200)) }
    }

    func comment(key: String, who: String, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lock.lock()
        ensureLocked()
        guard var it = issues[key] else { lock.unlock(); return }
        addEventLocked(&it, kind: "comment", who: who, text: t)
        it.updatedAt = Date()
        issues[key] = it
        saveLocked()
        lock.unlock()
        post()
    }

    // MARK: 状态流转

    /// 改状态。人可以直接改任何状态（评审通过 / 打回也是它）
    func setStatus(_ s: FDFlowStatus, key: String, who: String = "我", note: String? = nil) {
        lock.lock()
        ensureLocked()
        guard var it = issues[key] else { lock.unlock(); return }
        let from = it.status
        guard from != s else { lock.unlock(); return }
        it.status = s
        it.updatedAt = Date()
        it.blockedReason = (s == .blocked) ? note : nil
        var killed: [String] = []
        if s == .backlog || s == .cancelled {
            for i in it.runs.indices where it.runs[i].state == "queued" {
                it.runs[i].state = "cancelled"
                it.runs[i].endedAt = Date()
                it.runs[i].reason = s == .backlog ? "移到待排期，撤掉排队" : "这条已取消"
                killed.append(it.runs[i].id)
            }
        }
        var text = "\(from.label) → \(s.label)"
        if from == .inReview && s == .done { text = "评审通过：待评审 → 已完成" }
        else if from == .inReview && who == "我" && (s == .todo || s == .inProgress) {
            text = "打回：待评审 → \(s.label)"
        }
        if let note, !note.isEmpty { text += "（\(note)）" }
        addEventLocked(&it, kind: from == .inReview || s == .inReview ? "review" : "status",
                       who: who, text: text, from: from, to: s)
        let running = it.runs.filter { $0.state == "running" }.map { $0.id }
        if s == .backlog || s == .cancelled { killed += running }
        let todo = it.todo
        issues[key] = it
        saveLocked()
        lock.unlock()

        for id in killed { FDFlowRunner.shared.cancel(runID: id, key: key) }
        // 源头跟着走
        if s == .done {
            FDDone.mark(todo)
            FDDone.closeSource(todo)
        } else if from == .done {
            FDDone.unmark(todo)
        }
        if s == .cancelled {
            FDTodoClock.shared.cancel(key: key)
            FDTodoCleaner.shared.cancel(key: key)
            FDLarkTodos.noteCleaned(todo)
        }
        FDIdle.shared.invalidateCaches()
        post()
        pump()
    }

    /// 指派。指派给智能体 → 立刻入队（待排期除外）
    func assign(_ a: FDFlowAssignee, key: String, who: String = "我") {
        lock.lock()
        ensureLocked()
        guard var it = issues[key] else { lock.unlock(); return }
        let from = it.assignee
        guard from != a else { lock.unlock(); return }
        it.assignee = a
        it.updatedAt = Date()
        var killed: [String] = []
        if !a.isAgent {
            for i in it.runs.indices where it.runs[i].state == "queued" {
                it.runs[i].state = "cancelled"
                it.runs[i].endedAt = Date()
                it.runs[i].reason = "已改派"
                killed.append(it.runs[i].id)
            }
            killed += it.runs.filter { $0.state == "running" }.map { $0.id }
        }
        addEventLocked(&it, kind: "assign", who: who, text: "指派：\(FDTodoFlow.assigneeLabel(from, settings)) → \(FDTodoFlow.assigneeLabel(a, settings))")
        let inBacklog = it.status == .backlog
        if a.isAgent && inBacklog {
            addEventLocked(&it, kind: "system", who: "系统", text: "在待排期：先不入队，移到待办才开工")
        }
        issues[key] = it
        saveLocked()
        lock.unlock()

        for id in killed { FDFlowRunner.shared.cancel(runID: id, key: key) }
        post()
        guard let id = a.agentID else { return }
        if inBacklog { return }
        enqueue(key: key, agent: id, trigger: "assign")
    }

    static func assigneeLabel(_ a: FDFlowAssignee, _ settings: FDFlowSettings) -> String {
        switch a {
        case .none: return "未指派"
        case .me: return "我"
        case .agent(let id): return spec(id, settings: settings).name
        }
    }

    // MARK: 运行

    private func makeRunLocked(_ it: inout FDFlowIssue, agent: String, trigger: String,
                               attempt: Int, settings s: FDFlowSettings) -> FDFlowRun {
        let spec = FDTodoFlow.spec(agent, settings: s)
        let dir = s.workdir.isEmpty ? FD.vault.path : s.workdir
        let run = FDFlowRun(id: "run-" + FDTodoFlow.newID(), agent: agent, trigger: trigger,
                            state: "queued", queuedAt: Date(), startedAt: nil, endedAt: nil,
                            attempt: attempt, command: [spec.bins.first ?? agent] + spec.args,
                            workdir: dir, exitCode: nil, summary: nil, reason: nil, log: [])
        it.runs.append(run)
        if it.runs.count > 20 { it.runs = Array(it.runs.suffix(20)) }
        return run
    }

    /// 入队一次运行
    @discardableResult
    func enqueue(key: String, agent: String, trigger: String, attempt: Int = 1) -> FDFlowRun? {
        lock.lock()
        ensureLocked()
        guard var it = issues[key] else { lock.unlock(); return nil }
        guard !it.status.isTerminal else { lock.unlock(); return nil }
        guard !it.activeRuns.contains(where: { $0.agent == agent }) else { lock.unlock(); return nil }
        let run = makeRunLocked(&it, agent: agent, trigger: trigger, attempt: attempt, settings: settings)
        let name = FDTodoFlow.spec(agent, settings: settings).name
        addEventLocked(&it, kind: "run", who: "系统",
                       text: "入队：\(name) · 第 \(attempt) 次（\(run.triggerLabel)）")
        it.updatedAt = Date()
        issues[key] = it
        saveLocked()
        lock.unlock()
        post()
        pump()
        return run
    }

    /// 排队中的原因（比如运行时离线）：只写原因，留在队列里等
    private func noteQueueReason(key: String, runID: String, reason: String) {
        lock.lock()
        ensureLocked()
        guard var it = issues[key], let i = it.runs.firstIndex(where: { $0.id == runID }) else {
            lock.unlock(); return
        }
        guard it.runs[i].state == "queued", it.runs[i].reason != reason else { lock.unlock(); return }
        it.runs[i].reason = reason
        issues[key] = it
        saveLocked()
        lock.unlock()
        post()
    }

    /// 把排队中的运行派出去（自动开工 / 手动开工都走这里）
    func pump(manualKey: String? = nil, manualRunID: String? = nil) {
        let s = settingsSnapshot()
        guard s.autoStart || manualKey != nil else { return }
        lock.lock()
        ensureLocked()
        var queue: [(key: String, run: FDFlowRun)] = []
        for (k, it) in issues {
            for r in it.runs where r.state == "queued" { queue.append((k, r)) }
        }
        queue.sort { $0.run.queuedAt < $1.run.queuedAt }
        lock.unlock()

        for (k, r) in queue {
            if let mk = manualKey, let mr = manualRunID, (mk != k || mr != r.id) { continue }
            if manualKey == nil, FDFlowRunner.shared.liveCount() >= 2 { break }
            if s.agentOff.contains(r.agent) {
                noteQueueReason(key: k, runID: r.id, reason: "已停用这个智能体")
                continue
            }
            let spec = FDTodoFlow.spec(r.agent, settings: s)
            guard let path = FDFlowAgents.find(spec.bins) else {
                noteQueueReason(key: k, runID: r.id,
                                reason: "运行时离线：没检测到 \(spec.bins.first ?? r.agent)")
                continue
            }
            launch(key: k, runID: r.id, spec: spec, path: path, settings: s)
        }
    }

    /// 手动「开工」：不管自动开工开没开
    func startRun(key: String, runID: String) {
        pump(manualKey: key, manualRunID: runID)
    }

    private func launch(key: String, runID: String, spec: FDFlowAgentSpec, path: String, settings s: FDFlowSettings) {
        lock.lock()
        ensureLocked()
        guard var it = issues[key], let i = it.runs.firstIndex(where: { $0.id == runID }),
              it.runs[i].state == "queued" else { lock.unlock(); return }
        let prompt = FDTodoFlow.prompt(for: it)
        let dir = it.runs[i].workdir
        let timeout = s.timeoutSeconds > 0 ? s.timeoutSeconds : max(1, s.timeoutMinutes) * 60
        // 先把状态落成「运行中」再拉进程：进程可能一眨眼就跑完
        it.runs[i].state = "running"
        it.runs[i].startedAt = Date()
        it.runs[i].reason = nil
        it.runs[i].log.append(FDFlowLogLine(at: Date(), stream: "sys",
                                            text: "$ \(path) \(spec.args.map { $0 == "{prompt}" ? "「待办内容」" : $0 }.joined(separator: " "))"))
        it.runs[i].log.append(FDFlowLogLine(at: Date(), stream: "sys", text: "目录：\(dir)"))
        addEventLocked(&it, kind: "run", who: "系统", text: "开工：\(spec.name) · 第 \(it.runs[i].attempt) 次")
        if it.status == .todo || it.status == .backlog {
            let from = it.status
            it.status = .inProgress
            addEventLocked(&it, kind: "status", who: spec.id, text: "\(from.label) → 进行中（智能体开工）",
                           from: from, to: .inProgress)
        }
        it.updatedAt = Date()
        issues[key] = it
        saveLocked()
        lock.unlock()
        post()

        if !FileManager.default.fileExists(atPath: dir) {
            finishRun(key: key, runID: runID, state: "failed", exit: nil,
                      summary: nil, reason: "执行目录不存在：\(dir)", allowRetry: false)
            return
        }
        // 拉不起来时 runner 里已经按失败收尾
        _ = FDFlowRunner.shared.start(key: key, runID: runID, spec: spec, path: path,
                                      prompt: prompt, workdir: dir, timeoutSeconds: timeout)
    }

    /// 交给智能体的话
    static func prompt(for it: FDFlowIssue) -> String {
        var lines: [String] = []
        lines.append("你正在 KuroCat 的待办看板上处理一条待办。请把它做完。")
        lines.append("做完之后，最后一行输出以 RESULT: 开头的处理结论摘要（不超过 100 字）。")
        lines.append("")
        lines.append("待办：\(it.text)")
        if !it.noteTitle.isEmpty { lines.append("来源：\(it.source) · \(it.noteTitle)") }
        if let l = it.link, !l.isEmpty { lines.append("链接：\(l)") }
        if let b = it.blockedReason, !b.isEmpty { lines.append("之前卡在：\(b)") }
        return lines.joined(separator: "\n")
    }

    func appendLog(key: String, runID: String, stream: String, text: String) {
        lock.lock()
        ensureLocked()
        guard var it = issues[key], let i = it.runs.firstIndex(where: { $0.id == runID }) else {
            lock.unlock(); return
        }
        guard it.runs[i].state == "running" else { lock.unlock(); return }
        var line = text
        if line.count > 1000 { line = String(line.prefix(1000)) + "…" }
        it.runs[i].log.append(FDFlowLogLine(at: Date(), stream: stream, text: line))
        if it.runs[i].log.count > 400 { it.runs[i].log = Array(it.runs[i].log.suffix(400)) }
        issues[key] = it
        lock.unlock()
    }

    /// 取消一次运行（排队中或正在跑）
    func cancelRun(key: String, runID: String, why: String = "手动取消") {
        lock.lock()
        ensureLocked()
        guard var it = issues[key], let i = it.runs.firstIndex(where: { $0.id == runID }) else {
            lock.unlock(); return
        }
        if it.runs[i].state == "queued" {
            it.runs[i].state = "cancelled"
            it.runs[i].endedAt = Date()
            it.runs[i].reason = why
            addEventLocked(&it, kind: "run", who: "我", text: "撤掉排队：第 \(it.runs[i].attempt) 次（\(why)）")
            it.updatedAt = Date()
            issues[key] = it
            saveLocked()
            lock.unlock()
            post()
            return
        }
        lock.unlock()
        FDFlowRunner.shared.cancel(runID: runID, key: key)
    }

    /// 手动重试：给最近一次失败的运行再排一次
    @discardableResult
    func retry(key: String) -> FDFlowRun? {
        lock.lock()
        ensureLocked()
        guard let it = issues[key], let last = it.runs.last, !last.isActive else { lock.unlock(); return nil }
        lock.unlock()
        return enqueue(key: key, agent: last.agent, trigger: "manual", attempt: last.attempt + 1)
    }

    /// 一次运行结束：记结果 → 交付进待评审 / 失败重试或回滚
    func finishRun(key: String, runID: String, state: String, exit: Int?, summary: String?, reason: String?,
                   allowRetry: Bool = true) {
        var notice: FDFlowNotice?
        lock.lock()
        ensureLocked()
        guard var it = issues[key], let i = it.runs.firstIndex(where: { $0.id == runID }) else {
            lock.unlock(); return
        }
        it.runs[i].state = state
        it.runs[i].endedAt = Date()
        it.runs[i].exitCode = exit
        it.runs[i].summary = summary
        it.runs[i].reason = reason
        it.updatedAt = Date()
        let agent = it.runs[i].agent
        let attempt = it.runs[i].attempt
        let name = FDTodoFlow.spec(agent, settings: settings).name
        let others = it.runs.filter { $0.id != runID && $0.isActive }
        let dur = it.runs[i].durationText

        switch state {
        case "succeeded":
            var text = "交付：\(name) · 第 \(attempt) 次成功（\(dur)）"
            if let s = summary, !s.isEmpty { text += " · \(s)" }
            addEventLocked(&it, kind: "run", who: agent, text: text)
            if !it.status.isTerminal && it.status != .inReview {
                let from = it.status
                it.status = .inReview
                addEventLocked(&it, kind: "review", who: agent,
                               text: "\(from.label) → 待评审（智能体交付，等人拍板）", from: from, to: .inReview)
            }
            notice = pushNoticeLocked(key: key, kind: "review",
                                      text: "\(name) 交付了「\(it.text.prefix(18))」，等你评审")
        case "cancelled":
            addEventLocked(&it, kind: "run", who: "我",
                           text: "取消：\(name) · 第 \(attempt) 次（\(reason ?? "手动取消")）")
            if others.isEmpty && it.status == .inProgress {
                it.status = .todo
                addEventLocked(&it, kind: "status", who: "系统", text: "没有在跑的运行：进行中 → 待办",
                               from: .inProgress, to: .todo)
            }
        default:
            let why = reason ?? exit.map { "退出码 \($0)" } ?? "运行失败"
            addEventLocked(&it, kind: "run", who: agent, text: "失败：\(name) · 第 \(attempt) 次（\(why)）")
            var retried = false
            if allowRetry, settings.autoRetry, attempt <= settings.maxRetries, !it.status.isTerminal {
                _ = makeRunLocked(&it, agent: agent, trigger: "retry", attempt: attempt + 1, settings: settings)
                addEventLocked(&it, kind: "run", who: "系统",
                               text: "自动重试：第 \(attempt + 1) 次（最多重试 \(settings.maxRetries) 次）")
                retried = true
            } else if others.isEmpty && it.status == .inProgress {
                it.status = .todo
                addEventLocked(&it, kind: "status", who: "系统", text: "失败回滚：进行中 → 待办",
                               from: .inProgress, to: .todo)
            }
            notice = pushNoticeLocked(key: key, kind: "failed",
                                      text: "\(name) 的第 \(attempt) 次运行失败（\(why)）"
                                      + (retried ? "，已自动重试" : "，等你决定"))
        }
        issues[key] = it
        saveLocked()
        lock.unlock()
        post()
        if let notice {
            if Thread.isMainThread { onNotice?(notice) }
            else { DispatchQueue.main.async { [weak self] in self?.onNotice?(notice) } }
        }
        pump()
    }

    // MARK: 对账（清单 ↔ 流程记录）

    /// 清单里已经不在的、在别处勾掉的、或者又回来的，按实际情况把记录对齐
    func reconcile(open: [FDTodo]) {
        let openKeys = Set(open.map { FDDone.key($0) })
        let done = FDDone.all()
        var dirty = false
        lock.lock()
        ensureLocked()
        for (k, var it) in issues {
            // 豆包（办公模式）· 2026-12-14：已归档的不再对账 —— 归档就是「再也别在页面上看到它」，
            // 哪怕它的源头又出现在清单里也不复活
            if it.archived { continue }
            if it.status.isTerminal {
                if openKeys.contains(k), !done.contains(k) {
                    let from = it.status
                    it.status = .todo
                    it.updatedAt = Date()
                    addEventLocked(&it, kind: "status", who: "系统", text: "又回到清单：\(from.label) → 待办",
                                   from: from, to: .todo)
                    issues[k] = it
                    dirty = true
                }
                continue
            }
            if done.contains(k) {
                let from = it.status
                it.status = .done
                it.updatedAt = Date()
                for i in it.runs.indices where it.runs[i].state == "queued" {
                    it.runs[i].state = "cancelled"
                    it.runs[i].endedAt = Date()
                    it.runs[i].reason = "这条已完成"
                }
                addEventLocked(&it, kind: "status", who: "系统", text: "在别处勾掉了：\(from.label) → 已完成",
                               from: from, to: .done)
                issues[k] = it
                dirty = true
            } else if !openKeys.contains(k) {
                let from = it.status
                it.status = .cancelled
                it.updatedAt = Date()
                for i in it.runs.indices where it.runs[i].state == "queued" {
                    it.runs[i].state = "cancelled"
                    it.runs[i].endedAt = Date()
                    it.runs[i].reason = "这条已不在清单里"
                }
                addEventLocked(&it, kind: "status", who: "系统", text: "源头已不在清单里：\(from.label) → 已取消",
                               from: from, to: .cancelled)
                issues[k] = it
                dirty = true
            }
        }
        if dirty { saveLocked() }
        lock.unlock()
        if dirty { post() }
    }

    // MARK: Autopilot

    /// 启动：把上次没跑完的运行收尾，然后每分钟巡检一次
    func start() {
        recoverStale()
        pump()
        guard timer == nil else { return }
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        recoverStale()
        pump()
    }

    /// 应用重启 / 运行异常消失：没有进程在跑的「运行中」按失败收尾；
    /// 长时间没运行的「进行中」收回待办 —— 只动确实派给智能体跑过的（有过运行记录）。
    /// 豆包（办公模式）· 2026-12-14：人工自己排进「进行中」的卡不再被自动收回（原来 5 分钟后会被打回待办，排好的看板被搅乱）
    func recoverStale() {
        var stale: [(key: String, runID: String)] = []
        var idle: [String] = []
        lock.lock()
        ensureLocked()
        for (k, it) in issues {
            for r in it.runs where r.state == "running" && !FDFlowRunner.shared.isLive(r.id) {
                stale.append((k, r.id))
            }
            if it.status == .inProgress, it.activeRuns.isEmpty, !it.runs.isEmpty,
               Date().timeIntervalSince(it.updatedAt) > 300 {
                idle.append(k)
            }
        }
        lock.unlock()
        for s in stale {
            finishRun(key: s.key, runID: s.runID, state: "failed", exit: nil, summary: nil,
                      reason: "运行中断（应用重启或进程已不在）", allowRetry: false)
        }
        for k in idle {
            lock.lock()
            ensureLocked()
            guard var it = issues[k], it.status == .inProgress, it.activeRuns.isEmpty,
                  !it.runs.isEmpty else {
                lock.unlock(); continue
            }
            it.status = .todo
            it.updatedAt = Date()
            addEventLocked(&it, kind: "status", who: "系统", text: "没有运行在跑：进行中 → 待办",
                           from: .inProgress, to: .todo)
            issues[k] = it
            saveLocked()
            lock.unlock()
            post()
        }
    }

    // MARK: 小工具

    static func newID() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        let r = String(format: "%04x", Int.random(in: 0...0xFFFF))
        return f.string(from: Date()) + "-" + r
    }

    static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: d)
    }

    /// 自检用：把某次运行硬改成某个状态（模拟「应用重启时它还在跑」）
    func debugForceRunState(key: String, runID: String, state: String) {
        lock.lock()
        ensureLocked()
        guard var it = issues[key], let i = it.runs.firstIndex(where: { $0.id == runID }) else {
            lock.unlock(); return
        }
        it.runs[i].state = state
        issues[key] = it
        saveLocked()
        lock.unlock()
    }
}

// MARK: - 真正拉起智能体 CLI

final class FDFlowRunner {
    static let shared = FDFlowRunner()

    private final class Live {
        let key: String
        let runID: String
        let proc: Process
        let out: Pipe
        let err: Pipe
        var outBuf = Data()
        var errBuf = Data()
        var outDone = false
        var errDone = false
        var exited = false
        var timedOut = false
        var cancelled = false
        var tail = ""            // 最后一行有内容的输出
        var result = ""          // RESULT: 那一行
        var timeoutItem: DispatchWorkItem?
        let timeoutSeconds: Int

        init(key: String, runID: String, proc: Process, out: Pipe, err: Pipe, timeoutSeconds: Int) {
            self.key = key; self.runID = runID; self.proc = proc
            self.out = out; self.err = err; self.timeoutSeconds = timeoutSeconds
        }
    }

    private let lock = NSLock()
    private var live: [String: Live] = [:]

    private init() {}

    func isLive(_ runID: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return live[runID] != nil
    }

    func liveCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return live.count
    }

    func start(key: String, runID: String, spec: FDFlowAgentSpec, path: String,
               prompt: String, workdir: String, timeoutSeconds: Int) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = spec.args.map { $0 == "{prompt}" ? prompt : $0 }
        p.currentDirectoryURL = URL(fileURLWithPath: workdir)
        var env = ProcessInfo.processInfo.environment
        env["KUROCAT_FLOW_RUN"] = runID
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice

        let l = Live(key: key, runID: runID, proc: p, out: out, err: err, timeoutSeconds: timeoutSeconds)
        // 先登记再拉进程：进程可能一眨眼就跑完
        lock.lock()
        if live[runID] != nil { lock.unlock(); return false }
        live[runID] = l
        lock.unlock()

        out.fileHandleForReading.readabilityHandler = { [weak l] h in
            guard let l else { return }
            FDFlowRunner.feed(l, stream: "out", data: h.availableData, handle: h)
        }
        err.fileHandleForReading.readabilityHandler = { [weak l] h in
            guard let l else { return }
            FDFlowRunner.feed(l, stream: "err", data: h.availableData, handle: h)
        }
        p.terminationHandler = { [weak l] _ in
            guard let l else { return }
            FDFlowRunner.shared.lock.lock()
            l.exited = true
            FDFlowRunner.shared.lock.unlock()
            FDFlowRunner.maybeFinish(l)
            // 子进程还攥着管道没关：1.5 秒后强行收尾
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
                FDFlowRunner.maybeFinish(l, force: true)
            }
        }
        do {
            try p.run()
        } catch {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            lock.lock()
            live.removeValue(forKey: runID)
            lock.unlock()
            FDTodoFlow.shared.finishRun(key: key, runID: runID, state: "failed", exit: nil,
                                        summary: nil, reason: "拉起失败：\(error.localizedDescription)",
                                        allowRetry: false)
            return false
        }

        let item = DispatchWorkItem { [weak l] in
            guard let l else { return }
            FDFlowRunner.shared.lock.lock()
            let still = FDFlowRunner.shared.live[l.runID] != nil && l.proc.isRunning
            if still { l.timedOut = true }
            FDFlowRunner.shared.lock.unlock()
            if still { l.proc.terminate() }
        }
        l.timeoutItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + Double(max(1, timeoutSeconds)), execute: item)
        return true
    }

    func cancel(runID: String, key: String) {
        lock.lock()
        guard let l = live[runID] else { lock.unlock(); return }
        l.cancelled = true
        let running = l.proc.isRunning
        lock.unlock()
        if running { l.proc.terminate() }
    }

    // MARK: 输出

    private static func feed(_ l: Live, stream: String, data: Data, handle: FileHandle) {
        if data.isEmpty {
            handle.readabilityHandler = nil
            FDFlowRunner.shared.lock.lock()
            if stream == "out" { l.outDone = true } else { l.errDone = true }
            FDFlowRunner.shared.lock.unlock()
            maybeFinish(l)
            return
        }
        var lines: [String] = []
        FDFlowRunner.shared.lock.lock()
        if stream == "out" { l.outBuf.append(data) } else { l.errBuf.append(data) }
        var buf = stream == "out" ? l.outBuf : l.errBuf
        while let idx = buf.firstIndex(of: 0x0A) {
            let lineData = buf.subdata(in: buf.startIndex..<idx)
            buf.removeSubrange(buf.startIndex...idx)
            lines.append(String(data: lineData, encoding: .utf8) ?? "")
        }
        if stream == "out" { l.outBuf = buf } else { l.errBuf = buf }
        FDFlowRunner.shared.lock.unlock()

        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            FDFlowRunner.shared.lock.lock()
            if !t.isEmpty {
                if stream == "out" {
                    l.tail = t
                    if t.uppercased().hasPrefix("RESULT:") { l.result = t }
                }
            }
            FDFlowRunner.shared.lock.unlock()
            if !t.isEmpty {
                FDTodoFlow.shared.appendLog(key: l.key, runID: l.runID, stream: stream, text: t)
            }
        }
    }

    private static func maybeFinish(_ l: Live, force: Bool = false) {
        FDFlowRunner.shared.lock.lock()
        let ready = force || (l.exited && l.outDone && l.errDone)
        let already = FDFlowRunner.shared.live[l.runID] == nil
        if force, !already {
            l.out.fileHandleForReading.readabilityHandler = nil
            l.err.fileHandleForReading.readabilityHandler = nil
        }
        FDFlowRunner.shared.lock.unlock()
        guard ready, !already else { return }

        // 管道里最后没换行的残余
        FDFlowRunner.shared.lock.lock()
        var rest: [(String, String)] = []
        if !l.outBuf.isEmpty, let s = String(data: l.outBuf, encoding: .utf8), !s.isEmpty {
            rest.append(("out", s))
        }
        if !l.errBuf.isEmpty, let s = String(data: l.errBuf, encoding: .utf8), !s.isEmpty {
            rest.append(("err", s))
        }
        l.outBuf = Data(); l.errBuf = Data()
        let code = l.proc.terminationStatus
        let timedOut = l.timedOut, cancelled = l.cancelled
        var summary = l.result
        if summary.isEmpty { summary = l.tail }
        if summary.count > 240 { summary = String(summary.prefix(240)) + "…" }
        FDFlowRunner.shared.live.removeValue(forKey: l.runID)
        FDFlowRunner.shared.lock.unlock()

        l.timeoutItem?.cancel()
        for (stream, text) in rest {
            FDTodoFlow.shared.appendLog(key: l.key, runID: l.runID, stream: stream, text: text)
        }
        let state: String
        var reason: String?
        if timedOut {
            state = "timeout"
            reason = l.timeoutSeconds >= 60
                ? "超过 \(l.timeoutSeconds / 60) 分钟没结束，已终止"
                : "超过 \(l.timeoutSeconds) 秒没结束，已终止"
        } else if cancelled {
            state = "cancelled"
            reason = "手动取消"
        } else if code == 0 {
            state = "succeeded"
        } else {
            state = "failed"
            reason = "退出码 \(code)"
        }
        FDTodoFlow.shared.finishRun(key: l.key, runID: l.runID, state: state, exit: Int(code),
                                    summary: summary.isEmpty ? nil : summary, reason: reason)
    }
}

// MARK: - 命令行自检

/// 豆包（办公模式）· 2026-12-14：跑一遍待办流程 —— 状态机、入队 / 回滚 / 重试 / 超时 / 取消、评审门、收件箱、对账、持久化。
/// 全在临时知识库 + 临时状态目录里；智能体用一个假的脚本顶替，不动真实数据。
enum FDTodoFlowSelfTest {
    static func run(prefix: String) -> Bool {
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print((cond ? "PASS  " : "FAIL  ") + what)
            if !cond { ok = false }
        }
        func wait(_ sec: TimeInterval, until cond: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(sec)
            while Date() < end {
                if cond() { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            return cond()
        }

        let fm = FileManager.default
        let flow = FDTodoFlow.shared

        // 假智能体：按待办正文里的暗号决定行为
        let bin = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("kc-fake-agent-\(ProcessInfo.processInfo.processIdentifier)")
        try? fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let script = bin.appendingPathComponent("kc-fake-agent")
        let sh = """
        #!/bin/sh
        case "$*" in
          *FAIL*)  echo "boom" >&2; exit 1 ;;
          *HANG*)  echo "working"; sleep 30; exit 0 ;;
          *NOISY*) i=0; while [ $i -lt 600 ]; do echo "line $i"; i=$((i+1)); done; echo "RESULT: noisy done"; exit 0 ;;
          *)       echo "working"; echo "RESULT: 已处理完成"; exit 0 ;;
        esac
        """
        try? sh.write(to: script, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let inbox = FDClip.vaultInbox
        try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        let note = inbox.appendingPathComponent("剪藏待办.md")
        let lines = [
            "写周报：本周客户反馈",
            "回复客户邮件，确认 IMEI 规则",
            "FAIL 联调脚本",
            "HANG 压测脚本",
            "NOISY 批量导出",
            "BACKLOG 先放放",
            "REASSIGN 改派",
            "OUTSIDE 在别处勾掉",
            "GONE 源头删掉"
        ]
        try? ("# 剪藏待办\n\n" + lines.map { "- [ ] \($0)" }.joined(separator: "\n") + "\n")
            .write(to: note, atomically: true, encoding: .utf8)
        FDIdle.shared.invalidateCaches()
        let todos = FDIdle.scanClips()
        check(todos.count == lines.count, "扫到 \(lines.count) 条剪藏待办")
        guard todos.count == lines.count else { return false }
        func todo(_ head: String) -> FDTodo { todos.first { $0.text.hasPrefix(head) }! }
        func key(_ head: String) -> String { FDDone.key(todo(head)) }
        func noteText() -> String { (try? String(contentsOf: note, encoding: .utf8)) ?? "" }

        flow.resetForTest()
        flow.updateSettings {
            $0.customAgents = [FDFlowAgentSpec(id: "fake", name: "假智能体",
                                                bins: [script.path], args: ["-p", "{prompt}"])]
            $0.timeoutSeconds = 3
            $0.maxRetries = 1
            $0.workdir = FD.vault.path
        }

        // 1. 默认
        let a = todo("写周报")
        let ia = flow.touch(a)
        check(ia.status == .todo && ia.assignee == .me, "第一次进流程：待办 · 指派给我")
        check(ia.events.count == 1, "活动流里有「进入流程」")

        // 2. 状态流转
        flow.setStatus(.blocked, key: ia.key, note: "等客户回")
        let ib = flow.issue(ia.key)!
        check(ib.status == .blocked && ib.blockedReason == "等客户回", "阻塞时记下原因")
        flow.setStatus(.todo, key: ia.key)
        check(flow.issue(ia.key)!.events.count == 3, "每次改状态都记进活动流")

        // 3. 离线智能体：入队但不启动
        flow.touch(todo("回复客户邮件"))
        flow.assign(.agent("claude"), key: key("回复客户邮件"))
        let io = flow.issue(key("回复客户邮件"))!
        check(io.runs.count == 1 && io.runs[0].state == "queued", "指派给智能体 → 立刻入队")
        check(io.status == .todo, "运行时离线：状态不动")
        check((io.runs[0].reason ?? "").contains("运行时离线"), "离线原因写在运行上")
        check(!FDFlowRunner.shared.isLive(io.runs[0].id), "离线时没有真的拉起进程")

        // 4. 待排期不入队
        flow.touch(todo("BACKLOG"))
        flow.setStatus(.backlog, key: key("BACKLOG"))
        flow.assign(.agent("fake"), key: key("BACKLOG"))
        check(flow.issue(key("BACKLOG"))!.runs.isEmpty, "待排期：只记指派，不入队")
        flow.setStatus(.todo, key: key("BACKLOG"))
        check(flow.issue(key("BACKLOG"))!.runs.isEmpty, "从待排期挪回待办：也不会自己开工")

        // 5. 成功 → 待评审
        flow.assign(.agent("fake"), key: ia.key)
        let reviewed = wait(8) { flow.issue(ia.key)?.status == .inReview }
        check(reviewed, "智能体跑完：进行中 → 待评审")
        let ic = flow.issue(ia.key)!
        check(ic.runs.count == 1 && ic.runs[0].state == "succeeded", "运行记录：成功")
        check((ic.runs[0].summary ?? "").contains("RESULT"), "结论摘要取自 RESULT 行")
        check(ic.runs[0].log.contains { $0.text.contains("working") }, "运行日志逐行落盘")
        check(ic.events.contains { $0.text.contains("交付") }, "活动流里有「交付」")
        check(flow.unreadNotices().contains { $0.kind == "review" && $0.key == ia.key }, "收件箱：有一条待评审")
        check(FDTodoFlow.prompt(for: ic).contains(ic.text), "交给智能体的话里带着待办正文")

        // 6. 评审门：打回 / 通过
        flow.setStatus(.todo, key: ia.key)
        check(!FDDone.isDone(a), "打回：不会标成完成")
        check(flow.issue(ia.key)!.events.contains { $0.text.contains("打回") }, "打回记进活动流")
        flow.setStatus(.inReview, key: ia.key)
        flow.setStatus(.done, key: ia.key)
        check(FDDone.isDone(a), "评审通过 → 完成记录")
        check(noteText().contains("- [x] 写周报：本周客户反馈 ✅"), "评审通过 → 源头那一行被勾掉")
        check(flow.issue(ia.key)!.events.contains { $0.text.contains("评审通过") }, "评审通过记进活动流")

        // 7. 重新打开
        flow.setStatus(.todo, key: ia.key)
        check(!FDDone.isDone(a), "重新打开：完成记录撤掉")
        check(noteText().contains("- [ ] 写周报：本周客户反馈") && !noteText().contains("- [x] 写周报"),
              "重新打开：源头那一行还原成未勾")
        FDIdle.shared.invalidateCaches()
        check(FDIdle.scanClips().contains { $0.text.hasPrefix("写周报") }, "重新打开后它又回到清单里")

        // 8. 失败 → 自动重试 → 回滚
        flow.touch(todo("FAIL"))
        flow.assign(.agent("fake"), key: key("FAIL"))
        let rolled = wait(12) {
            let i = flow.issue(key("FAIL"))
            return i?.status == .todo && (i?.runs.count ?? 0) >= 2 && i?.runs.allSatisfy { !$0.isActive } == true
        }
        let iff = flow.issue(key("FAIL"))!
        check(rolled && iff.runs.count == 2, "失败后自动重试了一次")
        check(iff.runs[0].state == "failed" && iff.runs[1].state == "failed", "两次都失败")
        check(iff.runs[1].trigger == "retry" && iff.runs[1].attempt == 2, "第二次是自动重试")
        check(iff.status == .todo, "没有别的运行、也不重试了：进行中回滚到待办")
        check(flow.unreadNotices().contains { $0.kind == "failed" && $0.key == key("FAIL") }, "收件箱：有一条失败")

        // 9. 超时
        flow.touch(todo("HANG"))
        flow.assign(.agent("fake"), key: key("HANG"))
        let timed = wait(14) {
            let i = flow.issue(key("HANG"))
            return i?.runs.count ?? 0 >= 2 && i?.runs.allSatisfy { !$0.isActive } == true
        }
        let ih = flow.issue(key("HANG"))!
        check(timed && ih.runs[0].state == "timeout", "超时的运行被终止")
        check((ih.runs[0].reason ?? "").contains("没结束"), "超时原因写得出来")
        check(ih.status == .todo, "超时按失败处理：重试一次后回滚到待办")

        // 10. 手动重试 + 取消
        let r = flow.retry(key: key("HANG"))
        check(r != nil && r?.trigger == "manual", "手动重试：再排一次")
        _ = wait(4) { flow.issue(key("HANG"))?.runs.last?.state == "running" }
        if let rid = r?.id {
            flow.cancelRun(key: key("HANG"), runID: rid)
            let cancelled = wait(6) { flow.issue(key("HANG"))?.runs.last?.state == "cancelled" }
            check(cancelled, "运行中点取消：进程被终止")
            check(flow.issue(key("HANG"))!.status == .todo, "取消后没有运行在跑：回到待办")
        } else {
            check(false, "手动重试拿到运行编号")
        }

        // 11. 日志上限
        flow.touch(todo("NOISY"))
        flow.assign(.agent("fake"), key: key("NOISY"))
        _ = wait(20) { flow.issue(key("NOISY"))?.status == .inReview }
        let iz = flow.issue(key("NOISY"))!
        check(iz.runs.first?.log.count ?? 0 <= 400, "运行日志最多留 400 行（实际 \(iz.runs.first?.log.count ?? 0)）")
        check((iz.runs.first?.summary ?? "").contains("noisy done"), "刷屏时也能取到 RESULT 行")

        // 12. 取消：不再出现在清单里
        flow.touch(todo("REASSIGN"))
        flow.setStatus(.cancelled, key: key("REASSIGN"))
        FDIdle.shared.invalidateCaches()
        check(!FDIdle.scanClips().contains { $0.text.hasPrefix("REASSIGN") }, "已取消的不再出现在待办清单里")

        // 13. 关掉自动开工 / 改派 / 移到待排期
        flow.updateSettings { $0.autoStart = false }
        flow.assign(.me, key: key("BACKLOG"))                 // 先归给我，清掉之前的指派
        flow.assign(.agent("fake"), key: key("BACKLOG"))
        check(flow.issue(key("BACKLOG"))!.runs.last?.state == "queued", "关掉自动开工：只排队不启动")
        flow.assign(.me, key: key("BACKLOG"))
        check(flow.issue(key("BACKLOG"))!.runs.last?.state == "cancelled", "改派给我：排队中的运行撤掉")
        flow.assign(.agent("fake"), key: key("BACKLOG"))
        check(flow.issue(key("BACKLOG"))!.runs.last?.state == "queued", "再指派给智能体：重新入队")
        flow.setStatus(.backlog, key: key("BACKLOG"))
        check(flow.issue(key("BACKLOG"))!.runs.last?.state == "cancelled", "移到待排期：排队中的运行撤掉")

        // 14. 对账
        let o = todo("OUTSIDE")
        flow.touch(o)
        FDDone.mark(o)
        FDIdle.shared.invalidateCaches()
        flow.reconcile(open: FDIdle.scanClips())
        check(flow.issue(key("OUTSIDE"))?.status == .done, "在别处勾掉的：对账后记成已完成")
        FDDone.unmark(o)
        FDIdle.shared.invalidateCaches()
        flow.reconcile(open: FDIdle.scanClips())
        check(flow.issue(key("OUTSIDE"))?.status == .todo, "又回到清单的：对账后回到待办")
        let gone = noteText().replacingOccurrences(of: "- [ ] GONE 源头删掉\n", with: "")
        try? gone.write(to: note, atomically: true, encoding: .utf8)
        FDIdle.shared.invalidateCaches()
        flow.touch(todo("GONE"))
        flow.reconcile(open: FDIdle.scanClips())
        check(flow.issue(key("GONE"))?.status == .cancelled, "源头删掉的：对账后记成已取消")

        // 15. 收件箱
        let unread = flow.unreadNotices().count
        check(unread >= 2, "收件箱里有未读（\(unread) 条）")
        if let first = flow.unreadNotices().first {
            flow.markRead(first.id)
            check(flow.unreadNotices().count == unread - 1, "标为已读")
        }
        flow.markAllRead()
        check(flow.unreadNotices().isEmpty, "全部已读")

        // 16. 评论
        flow.comment(key: ia.key, who: "我", text: "先按上周的口径写")
        check(flow.issue(ia.key)!.events.last?.kind == "comment", "评论进活动流")

        // 17. 持久化
        let before = flow.issue(key("FAIL"))!
        flow.resetForTest()
        let after = flow.issue(key("FAIL"))!
        check(after.status == before.status && after.runs.count == before.runs.count
              && after.events.count == before.events.count, "关掉再开：状态、运行、活动流都还在")
        check(flow.settingsSnapshot().customAgents.contains { $0.id == "fake" }, "自定义智能体也存下来了")

        // 18. 运行时探测
        let rts = flow.runtimes()
        check(rts.contains { $0.id == "fake" && $0.online }, "探测得到假智能体")
        check(rts.contains { $0.id == "claude" && !$0.online }, "没装的 claude 标成离线")

        // 19. 重启恢复
        let rr = flow.enqueue(key: key("FAIL"), agent: "fake", trigger: "manual", attempt: 9)
        if let rid = rr?.id {
            flow.debugForceRunState(key: key("FAIL"), runID: rid, state: "running")
            flow.recoverStale()
            check(flow.issue(key("FAIL"))?.runs.last?.state == "failed", "应用重启时还在「运行中」的运行按失败收尾")
            check((flow.issue(key("FAIL"))?.runs.last?.reason ?? "").contains("中断"), "中断原因写得出来")
        } else {
            check(false, "模拟重启前先排一次运行")
        }
        flow.updateSettings { $0.autoStart = true }

        try? fm.removeItem(at: bin)
        print(ok ? "TODO-FLOW-TEST OK" : "TODO-FLOW-TEST FAILED")
        return ok
    }
}
