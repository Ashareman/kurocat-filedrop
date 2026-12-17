//
//  FDTodoTags.swift
//  KuroCat
//
//  每条待办的标签：客户 / 项目 / 型号 / 讨论的 feature。
//
//  · 规则（本地、马上出）：拿待办正文 + 来源名去撞知识库里的客户档案索引 —— 客户名（含别名）、
//    客户项目名、广和通产品型号；认出型号就能顺着「型号 → 项目 → 客户」补上项目与客户
//  · feature：代码判不了，先用关键词兜一个；模型配好了就交给模型（设置里登记的 AI 技能 todo.tags）
//  · 手动改过：那个槽位被钉住，以后规则 / AI 都不再覆盖；AI 答得和你填的不一样会记成一条纠正
//  · 只用 Foundation；状态在 ~/.filedrop/todo-tags.json，按 FDDone.key 存，不依赖 macOS 专有机制
//    （Windows 客户端可照搬同一份 JSON 口径）
//
//  豆包（办公模式）· 2026-12-17 新增
//

import Foundation
import AppKit

// MARK: - 数据

enum FDTodoTagKind: String, Codable, CaseIterable {
    case customer, project, model, feature

    var label: String {
        switch self {
        case .customer: return "客户"
        case .project: return "项目"
        case .model: return "型号"
        case .feature: return "feature"
        }
    }

    /// 豆包（办公模式）· 2026-12-17：卡片 / 列表上的小片不再带单字前缀（「客」「项」「型」「功」），
    /// 只显示值；是哪一类靠颜色分（见 MPBoardCard.tagColor），筛选按钮和菜单里仍然写种类名
}

/// 界面上的一个标签小片（颜色由界面按种类定）
struct FDTodoTagChip: Equatable {
    let kind: FDTodoTagKind
    let text: String

    var label: String { text }

    func sameAs(_ o: FDTodoTagChip) -> Bool {
        kind == o.kind && text.caseInsensitiveCompare(o.text) == .orderedSame
    }
}

struct FDTodoTagSet: Codable, Equatable {
    var customer = ""
    var project = ""
    var model = ""
    var feature = ""
    /// rule | ai | manual | mixed
    var by = ""
    /// 手动钉住的槽位（这些槽位以后不再被规则 / AI 覆盖）
    var manual: [String] = []
    var at = ""

    init() {}

    init(customer: String = "", project: String = "", model: String = "", feature: String = "",
         by: String = "", manual: [String] = [], at: String = "") {
        self.customer = customer
        self.project = project
        self.model = model
        self.feature = feature
        self.by = by
        self.manual = manual
        self.at = at
    }

    /// 豆包（办公模式）· 2026-12-17：任何一个槽位的值都不许超长（换行、tab 压成空格）——
    /// 卡上要按宽度截断，超长的值会让量字宽的循环变成平方级，页面直接卡死
    static let maxValue = 40
    static func clean(_ v: String) -> String {
        let one = v.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        let s = one.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return s.count > maxValue ? String(s.prefix(maxValue)) : s
    }

    private enum CodingKeys: String, CodingKey { case customer, project, model, feature, by, manual, at }

    /// 老文件缺字段也读得开
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        customer = FDTodoTagSet.clean(try c.decodeIfPresent(String.self, forKey: .customer) ?? "")
        project = FDTodoTagSet.clean(try c.decodeIfPresent(String.self, forKey: .project) ?? "")
        model = FDTodoTagSet.clean(try c.decodeIfPresent(String.self, forKey: .model) ?? "")
        feature = FDTodoTagSet.clean(try c.decodeIfPresent(String.self, forKey: .feature) ?? "")
        by = try c.decodeIfPresent(String.self, forKey: .by) ?? ""
        manual = try c.decodeIfPresent([String].self, forKey: .manual) ?? []
        at = try c.decodeIfPresent(String.self, forKey: .at) ?? ""
    }

    func value(_ k: FDTodoTagKind) -> String {
        switch k {
        case .customer: return customer
        case .project: return project
        case .model: return model
        case .feature: return feature
        }
    }

    mutating func set(_ k: FDTodoTagKind, _ v: String) {
        let v = FDTodoTagSet.clean(v)
        switch k {
        case .customer: customer = v
        case .project: project = v
        case .model: model = v
        case .feature: feature = v
        }
    }

    /// 四个槽位一起过一遍清洗（直接赋值的地方用）
    mutating func sanitize() {
        for k in FDTodoTagKind.allCases { set(k, value(k)) }
    }

    var isEmpty: Bool { FDTodoTagKind.allCases.allSatisfy { value($0).isEmpty } }

    /// 非空槽位，按固定顺序
    var slots: [(FDTodoTagKind, String)] {
        FDTodoTagKind.allCases.compactMap { k in
            let v = value(k).trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : (k, v)
        }
    }
}

/// 知识库里认亲用的候选（主线程上取一份快照交给后台用）
struct FDTodoTagCandidates {
    /// 小写名 → 正式名
    var customerNames: [String: String] = [:]
    var projectNames: [String: String] = [:]
    var modelNames: [String: String] = [:]
    /// 正式型号 → 它属于哪些项目
    var modelProjects: [String: [String]] = [:]
    /// 正式项目名 → 它的客户
    var projectCustomer: [String: String] = [:]

    static let empty = FDTodoTagCandidates()
    var isEmpty: Bool { customerNames.isEmpty && projectNames.isEmpty && modelNames.isEmpty }
}

// MARK: - 标签

enum FDTodoTags {

    private struct Store: Codable {
        var tags: [String: FDTodoTagSet] = [:]
    }

    static let changed = Notification.Name("FDTodoTagsChanged")
    static var file: URL { FD.stateFile("todo-tags.json") }

    /// 自检注入：模型与候选清单
    static let defaultAsk: (String, TimeInterval) -> String? = { p, t in FDLLM.ask(p, timeout: t) }
    static let defaultModelReady: () -> Bool = { FDLLM.available }
    static let defaultCandidates: () -> FDTodoTagCandidates = { FDTodoTags.vaultCandidates() }
    static var ask = defaultAsk
    static var modelReady = defaultModelReady
    static var candidatesProvider = defaultCandidates

    private static let lock = NSLock()
    private static var store: Store?
    private static var loadedPath = ""

    private struct Job {
        let key: String
        let todo: FDTodo
        let cands: FDTodoTagCandidates
        let refresh: Bool
    }
    private static var jobs: [Job] = []
    private static var running = 0
    /// 豆包（办公模式）· 2026-12-17：已经排队 / 正在跑的待办主键 —— 页面每刷新一次就会把没认过的全问一遍，
    /// 以前每次都重新排队并重取一遍候选清单，259 条待办一起刷就是几万次；现在同一条只排一次
    private static var queued: Set<String> = []
    private static var downUntil = Date.distantPast
    private static let maxRunning = 2
    private static let queue = DispatchQueue(label: "kurocat.todotags", qos: .utility)
    /// 通知界面「有标签变了」的最短间隔：后台是两条两条地认的，每认完一条就重排重画整页，
    /// 主线程连轴转，页面看起来像卡死 —— 合并成最多 1.5 秒一次（最后一次一定会发）
    private static let notifyGap: TimeInterval = 1.5
    private static var lastNotify = Date.distantPast
    private static var notifyPending = false
    /// 候选清单缓存：同一轮识别用同一份（知识库索引不常变）
    private static var candCache: (at: Date, value: FDTodoTagCandidates)?
    private static let candTTL: TimeInterval = 120

    private static func now() -> String { ISO8601DateFormatter().string(from: Date()) }

    private static func ensureLocked() {
        let p = file.path
        if store == nil || loadedPath != p {
            loadedPath = p
            store = read()
        }
    }

    private static func read() -> Store {
        guard let d = try? Data(contentsOf: file),
              let s = try? JSONDecoder().decode(Store.self, from: d) else { return Store() }
        return s
    }

    private static func saveLocked() {
        guard let store else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let d = try? enc.encode(store) { try? d.write(to: file, options: .atomic) }
    }

    private static func post(urgent: Bool = false) {
        lock.lock()
        // 已经有一个待发的通知了：它会把这次的变化一起带上（手动编辑除外 —— 那个要立刻到）
        if notifyPending, !urgent { lock.unlock(); return }
        let now = Date()
        let wait = urgent ? 0 : notifyGap - now.timeIntervalSince(lastNotify)
        if wait <= 0 {
            lastNotify = now
            lock.unlock()
            fire()
        } else {
            notifyPending = true
            lock.unlock()
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                lock.lock()
                notifyPending = false
                lastNotify = Date()
                lock.unlock()
                fire()
            }
        }
    }

    private static func fire() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// 丢掉内存里的缓存重新读文件（自检换文件时用）
    static func reload() {
        lock.lock(); store = nil; loadedPath = ""; jobs = []; queued = []; lock.unlock()
    }

    /// 自检收尾：连退避也清掉
    static func resetForTest() {
        lock.lock(); store = nil; loadedPath = ""; jobs = []; queued = []
        downUntil = Date.distantPast
        lastNotify = Date.distantPast
        notifyPending = false
        candCache = nil
        lock.unlock()
    }

    // MARK: - 读

    private static func cached(_ key: String) -> FDTodoTagSet? {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return store?.tags[key]
    }

    /// 界面上读：这条待办认出来的标签（还没认过就是 nil）
    static func tags(for t: FDTodo) -> FDTodoTagSet? { cached(FDDone.key(t)) }

    /// 一条待办（或一组，比如一条线索里的几条）画在卡上的标签：每类最多 perKind 个，不重复
    static func chips(for list: [FDTodoTagSet], perKind: Int = 2) -> [FDTodoTagChip] {
        var out: [FDTodoTagChip] = []
        for k in FDTodoTagKind.allCases {
            var seen: [String] = []
            for s in list {
                let v = s.value(k).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !v.isEmpty, !seen.contains(where: { $0.caseInsensitiveCompare(v) == .orderedSame })
                else { continue }
                seen.append(v)
            }
            for v in seen.prefix(perKind) { out.append(FDTodoTagChip(kind: k, text: v)) }
        }
        return out
    }

    static func chips(for t: FDTodo) -> [FDTodoTagChip] {
        chips(for: [tags(for: t)].compactMap { $0 })
    }

    static func byLabel(_ by: String) -> String {
        switch by {
        case "rule": return "规则匹配"
        case "ai": return "AI 识别"
        case "manual": return "手动"
        case "mixed": return "部分手动"
        default: return by
        }
    }

    // MARK: - 写

    /// 手动填（四个槽位一起钉住；空串 = 这个槽位明确没有）
    static func setManual(_ values: [FDTodoTagKind: String], for t: FDTodo) {
        let k = FDDone.key(t)
        lock.lock()
        ensureLocked()
        let old = store?.tags[k]
        var next = FDTodoTagSet()
        for kind in FDTodoTagKind.allCases {
            next.set(kind, (values[kind] ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        next.manual = FDTodoTagKind.allCases.map { $0.rawValue }
        next.by = "manual"
        next.at = now()
        store?.tags[k] = next
        saveLocked()
        lock.unlock()
        // AI / 规则认的和你填的不一样：记一条纠正，技能下次照着改
        if let old, old.by == "ai" || old.by == "rule" || old.by == "mixed" {
            let ai = old.slots.map { "\($0.0.label)=\($0.1)" }.joined(separator: "，")
            let user = next.slots.map { "\($0.0.label)=\($0.1)" }.joined(separator: "，")
            if ai != user {
                FDAISkills.noteCorrection(FDAISkillID.todoTags, input: t.text,
                                          ai: ai.isEmpty ? "无" : ai, user: user.isEmpty ? "无" : user)
            }
        }
        post(urgent: true)
    }

    /// 改标题 —— 标签跟着新主键走
    static func rekey(from old: String, to new: String) {
        guard old != new else { return }
        lock.lock()
        ensureLocked()
        var hit = false
        if let s = store?.tags[old] {
            store?.tags.removeValue(forKey: old)
            store?.tags[new] = s
            hit = true
        }
        if hit { saveLocked() }
        lock.unlock()
        if hit { post(urgent: true) }
    }

    /// 后台补一条待办的标签：认过的不重复问；refresh = 重新认一遍（你点「AI 识别」时）
    static func request(_ t: FDTodo, refresh: Bool = false) {
        let k = FDDone.key(t)
        if !refresh {
            lock.lock()
            let busy = queued.contains(k)
            lock.unlock()
            if busy { return }
        }
        if let cur = cached(k), !refresh {
            // 之前只靠规则认过：模型现在配好了就再补一次（补完 by 变成 ai，不再反复）
            if cur.by == "rule", modelReady(), Date() >= downUntil {
                enqueue(Job(key: k, todo: t, cands: candidatesProvider(), refresh: false))
            }
            return
        }
        enqueue(Job(key: k, todo: t, cands: candidatesProvider(), refresh: refresh))
    }

    private static func enqueue(_ j: Job) {
        lock.lock()
        jobs.removeAll { $0.key == j.key }
        jobs.append(j)
        queued.insert(j.key)
        pumpLocked()
        lock.unlock()
    }

    private static func pumpLocked() {
        while running < maxRunning, !jobs.isEmpty {
            let j = jobs.removeFirst()
            running += 1
            queue.async {
                run(j)
                lock.lock()
                running -= 1
                queued.remove(j.key)
                pumpLocked()
                lock.unlock()
            }
        }
    }

    private static func backoff() {
        lock.lock()
        downUntil = Date().addingTimeInterval(300)
        lock.unlock()
    }

    private static func run(_ j: Job) {
        let id = FDAISkillID.todoTags
        let text = j.todo.text + " " + j.todo.noteTitle
        // 规则先落一份（离线也有东西看），模型认得更好再盖上去
        var merged = rules(j.todo, j.cands)

        lock.lock()
        let down = Date() < downUntil
        lock.unlock()
        if !down, modelReady() {
            let raw = ask(prompt(j.todo, j.cands), 16)
            if let raw, let ai = parse(raw) {
                FDAISkills.noteCall(id, ok: true)
                for kind in [FDTodoTagKind.customer, .project, .model]
                where merged.value(kind).isEmpty {
                    if let v = grounded(ai.value(kind), kind, text, j.cands) { merged.set(kind, v) }
                }
                if let f = cleanFeature(ai.feature) { merged.set(.feature, f) }
                merged.by = "ai"
            } else {
                // 模型答不上来：先留规则的，5 分钟内不再问它
                backoff()
                FDAISkills.noteCall(id, ok: false)
                if let raw, !raw.isEmpty {
                    FDAISkills.noteFailure(id, input: j.todo.text, output: raw, why: "输出不是可解析的 JSON")
                }
            }
        }

        lock.lock()
        ensureLocked()
        let cur = store?.tags[j.key]
        // 手动钉住的槽位：平时不动；你点名重新识别（refresh）时，认得出就换、认不出就留着
        var kept: [String] = []
        var corrections: [(String, String)] = []
        if let cur {
            for slot in cur.manual {
                guard let kind = FDTodoTagKind(rawValue: slot) else { continue }
                let mine = cur.value(kind)
                if !j.refresh || merged.value(kind).isEmpty {
                    merged.set(kind, mine)
                    kept.append(slot)
                } else if mine != merged.value(kind) {
                    corrections.append((mine, merged.value(kind)))
                }
            }
            merged.manual = kept
            if !kept.isEmpty {
                merged.by = kept.count >= FDTodoTagKind.allCases.count ? "manual" : "mixed"
            }
        }
        merged.at = now()
        merged.sanitize()
        store?.tags[j.key] = merged
        saveLocked()
        lock.unlock()
        for (mine, ai) in corrections {
            FDAISkills.noteCorrection(id, input: j.todo.text, ai: ai, user: mine)
        }
        post()
    }

    // MARK: - 规则

    /// 知识库里的候选：客户（名 + 别名）、客户项目、型号；只在主线程上调（读的是宫殿的索引）
    /// 豆包（办公模式）· 2026-12-17：结果缓存两分钟 —— 以前每问一条待办就把整个索引扫一遍
    static func vaultCandidates() -> FDTodoTagCandidates {
        if let c = candCache, Date().timeIntervalSince(c.at) < candTTL { return c.value }
        let out = buildVaultCandidates()
        candCache = (Date(), out)
        return out
    }

    /// 索引变了 / 自检要重新取：丢掉缓存
    static func dropCandidatesCache() {
        lock.lock(); candCache = nil; lock.unlock()
    }

    private static func buildVaultCandidates() -> FDTodoTagCandidates {
        var out = FDTodoTagCandidates()
        let idx = MPCustomerIndex.shared
        idx.buildIfNeeded()
        func add(_ names: [String], into dict: inout [String: String]) {
            for n in names {
                let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
                guard t.count >= 2, !t.contains("型号卡"), !t.contains("型号-") else { continue }
                let low = t.lowercased()
                // 同名保留更长的那个（正式名一般比别名长）
                if let old = dict[low], old.count >= t.count { continue }
                dict[low] = t
            }
        }
        for c in idx.customers {
            // 豆包（办公模式）· 2026-12-17：别名（DH）也归一成正式名（大华）—— 以前别名映射成它自己，
            // 正文里同时出现「大华 DH」时命中哪个全看字典顺序，同一条待办每次认出来的客户可能不一样
            for n in c.names {
                let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
                guard t.count >= 2 else { continue }
                let low = t.lowercased()
                if out.customerNames[low] == nil || low == c.key.lowercased() { out.customerNames[low] = c.key }
            }
            var projects: [String] = []
            var models: Set<String> = []
            for s in c.doc.sections {
                if let n = MPDoc.projectName(inSection: s.title) { projects.append(n) }
                if MPProject.isLedgerTitle(s.title) {
                    for t in MPDoc.tables(s.body) where t.header.count >= 2 {
                        for r in t.rows where r.count >= 2 {
                            let cells = r.map { MPDoc.clean($0) }
                            let name = cells[0].trimmingCharacters(in: .whitespaces)
                            if !name.isEmpty { projects.append(name) }
                            models.formUnion(MPProject.modelTokens(header: t.header, cells: cells))
                        }
                    }
                }
                for r in MPDoc.tableRows(s.body) where r.count >= 2 && r[0].contains("广和通产品型号") {
                    models.formUnion(MPProject.splitModels(MPDoc.clean(r[1])))
                }
                for l in s.body where l.contains("广和通产品型号") && !l.hasPrefix("|") {
                    let parts = l.components(separatedBy: CharacterSet(charactersIn: "：:"))
                    if parts.count >= 2 {
                        models.formUnion(MPProject.splitModels(parts.dropFirst().joined(separator: ":")))
                    }
                }
            }
            for p in projects {
                add([p], into: &out.projectNames)
                out.projectCustomer[p] = c.key
                // 短名：「SC236 项目」→「SC236」，正文里常常只说短名
                for suffix in ["项目", "案", "Project", "project"] where p.hasSuffix(suffix) && p.count > suffix.count + 2 {
                    let short = String(p.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
                    add([short], into: &out.projectNames)
                    if out.projectCustomer[short] == nil { out.projectCustomer[short] = c.key }
                }
            }
            for m in models {
                let low = m.lowercased()
                if out.modelNames[low] == nil { out.modelNames[low] = m }
                var owned = out.modelProjects[m] ?? []
                for p in projects where !owned.contains(p) { owned.append(p) }
                out.modelProjects[m] = owned
            }
        }
        add(MPModelCatalog.names(), into: &out.modelNames)
        // 型号 → 项目：同一个型号在多个项目里就不做推断
        for (m, ps) in out.modelProjects where ps.count > 1 { out.modelProjects[m] = [] }
        return out
    }

    private static var regexCache: [String: NSRegularExpression] = [:]
    private static let regexLock = NSLock()

    /// 名字是不是出现在这段文字里。纯英文 / 数字的按整词算（FM350 不算命中 FM350X），中文按包含算
    static func hit(_ text: String, _ low: String, _ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return false }
        guard n.allSatisfy({ $0.isASCII }) else { return low.contains(n.lowercased()) }
        regexLock.lock()
        var re = regexCache[n]
        if re == nil {
            re = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: n)
                                          + "(?![A-Za-z0-9])", options: [.caseInsensitive])
            regexCache[n] = re
        }
        regexLock.unlock()
        guard let re else { return false }
        let ns = text as NSString
        return re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// 候选里命中的最长的那个名字（越具体越准）。
    /// 豆包（办公模式）· 2026-12-17：按 key 排好序再比，结果固定 —— 字典顺序每次启动都不同，
    /// 一样长的两个候选（「大华」和别名「DH」）以前谁先遍历到就取谁
    private static func best(in text: String, _ low: String, _ names: [String: String]) -> String? {
        var hitName: String?
        var hitKey = ""
        for key in names.keys.sorted() {
            guard let canon = names[key], hit(text, low, key) || hit(text, low, canon) else { continue }
            guard let h = hitName else { hitName = canon; hitKey = key; continue }
            if canon.count > h.count { hitName = canon; hitKey = key; continue }
            if canon.count < h.count { continue }
            // 一样长：正式名（key 就是它自己）优先；再一样就取 key 小的
            let hReal = hitKey == h.lowercased(), cReal = key == canon.lowercased()
            if cReal != hReal ? cReal : (key < hitKey) { hitName = canon; hitKey = key }
        }
        return hitName
    }

    /// 关键词兜底的 feature（模型没配好 / 答不上来时用）
    static let featureKeywords: [(String, String)] = [
        ("PCB", "PCB"), ("改版", "改版"), ("改板", "改版"), ("天线", "天线"), ("射频", "射频"),
        ("功耗", "功耗"), ("发热", "发热"), ("散热", "散热"), ("认证", "认证"), ("测试", "测试"),
        ("联调", "联调"), ("调试", "调试"), ("样机", "样机"), ("样品", "样品"), ("报价", "报价"),
        ("交期", "交期"), ("交付", "交付"), ("量产", "量产"), ("试产", "试产"), ("良率", "良率"),
        ("驱动", "驱动"), ("固件", "固件"), ("升级", "升级"), ("移植", "移植"), ("适配", "适配"),
        ("兼容", "兼容"), ("接口", "接口"), ("规格", "规格"), ("需求", "需求"), ("立项", "立项"),
        ("合同", "合同"), ("订单", "订单"), ("客诉", "客诉"), ("故障", "故障"), ("异常", "异常"),
        ("断网", "断网"), ("掉线", "掉线"), ("驻网", "驻网"), ("搜网", "搜网"), ("弱网", "弱网"),
        ("灵敏度", "灵敏度"), ("杂散", "杂散"), ("传导", "传导"), ("辐射", "辐射"), ("静电", "静电"),
        ("ESD", "ESD"), ("高低温", "高低温"), ("结构", "结构"), ("电池", "电池"), ("充电", "充电"),
        ("续航", "续航"), ("定位", "定位"), ("GPS", "GPS"), ("蓝牙", "蓝牙"), ("Wi-Fi", "Wi-Fi"),
        ("WiFi", "Wi-Fi"), ("5G", "5G"), ("4G", "4G"), ("Cat.1", "Cat.1"), ("NB", "NB"),
        ("速率", "速率"), ("吞吐", "吞吐"), ("丢包", "丢包"), ("切换", "切换"), ("漫游", "漫游"),
        ("SIM", "SIM 卡"), ("eSIM", "eSIM"), ("贴片", "贴片"), ("焊接", "焊接"), ("回流焊", "回流焊"),
        ("治具", "治具"), ("夹具", "夹具"), ("产线", "产线"), ("返修", "返修"), ("停线", "停线"),
        ("备料", "备料"), ("排产", "排产"), ("预测", "预测"), ("培训", "培训"), ("出差", "出差"),
        ("AT", "AT 指令"), ("SDK", "SDK"), ("资料", "资料"), ("文档", "文档")
    ]

    static func featureKeyword(in text: String) -> String {
        var bestKey = ""
        var bestLabel = ""
        for (k, l) in featureKeywords where hit(text, text.lowercased(), k) {
            if k.count > bestKey.count { bestKey = k; bestLabel = l }
        }
        return bestLabel
    }

    /// 规则认一遍（本地、马上出）
    static func rules(_ t: FDTodo, _ c: FDTodoTagCandidates) -> FDTodoTagSet {
        let text = t.text + " " + t.noteTitle
        let low = text.lowercased()
        var out = FDTodoTagSet()
        out.customer = best(in: text, low, c.customerNames) ?? ""
        out.project = best(in: text, low, c.projectNames) ?? ""
        out.model = best(in: text, low, c.modelNames) ?? ""
        // 型号 → 项目 → 客户：只在这一条线索唯一时才顺着推；正文里只说了短名（SC236）就补成正式项目名
        if !out.model.isEmpty, let ps = c.modelProjects[out.model] {
            if out.project.isEmpty, ps.count == 1 {
                out.project = ps[0]
            } else if let full = ps.first(where: { $0 != out.project && $0.hasPrefix(out.project) }) {
                out.project = full
            }
        }
        if out.customer.isEmpty, !out.project.isEmpty, let cu = c.projectCustomer[out.project] {
            out.customer = cu
        }
        out.feature = featureKeyword(in: text)
        out.by = "rule"
        return out
    }

    // MARK: - 模型

    static func prompt(_ t: FDTodo, _ c: FDTodoTagCandidates) -> String {
        let from = FDLarkInbox.isInbox(t) ? "飞书" : "剪藏"
        let where_ = t.noteTitle.isEmpty ? "" : "（\(t.noteTitle)）"
        func list(_ names: [String: String], _ n: Int) -> String {
            let vals = Array(Set(names.values)).sorted()
            if vals.isEmpty { return "（暂无）" }
            return vals.prefix(n).joined(separator: "、") + (vals.count > n ? " 等" : "")
        }
        return """
        你是待办整理助手。下面是一条待办，请给它打标签：客户、项目、型号、讨论的 feature。

        操作规范（必须遵守）：
        \(FDAISkills.block(FDAISkillID.todoTags))

        已知客户：\(list(c.customerNames, 60))
        已知项目：\(list(c.projectNames, 80))
        已知型号：\(list(c.modelNames, 60))

        待办：\(t.text)
        来源：\(from)\(where_)

        只输出一个 JSON，不要解释：
        {"customer":"","project":"","model":"","feature":""}
        """
    }

    /// 模型输出 → 标签。nil = 答得不能用
    static func parse(_ raw: String) -> FDTodoTagSet? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let a = t.range(of: "{"), let b = t.range(of: "}", options: .backwards),
              a.lowerBound <= b.lowerBound else { return nil }
        t = String(t[a.lowerBound...b.lowerBound])
        guard let d = t.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        func str(_ v: Any?) -> String {
            switch v {
            case let s as String: return s
            case let n as NSNumber: return n.stringValue
            default: return ""
            }
        }
        var out = FDTodoTagSet()
        out.customer = str(o["customer"])
        out.project = str(o["project"])
        out.model = str(o["model"])
        out.feature = str(o["feature"])
        return out
    }

    /// 客户 / 项目 / 型号：候选里有就归一成正式名；候选里没有，只在待办原文里真的出现过才收
    static func grounded(_ v: String, _ k: FDTodoTagKind, _ text: String, _ c: FDTodoTagCandidates) -> String? {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2, t.count <= 24 else { return nil }
        for none in ["无", "未知", "不详", "不确定", "null", "none", "N/A", "-", "—"] where t == none {
            return nil
        }
        let names = k == .customer ? c.customerNames : (k == .project ? c.projectNames : c.modelNames)
        if let canon = names[t.lowercased()] { return canon }
        if hit(text, text.lowercased(), t) { return t }
        return nil
    }

    /// feature：2–14 个字，不是泛词
    static func cleanFeature(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 引号和句末标点可能叠着（「PCB 改版」。）：剥到不再变为止
        var changed = true
        while changed {
            changed = false
            let a = t.trimmingCharacters(in: CharacterSet(charactersIn: "「」『』“”\"'《》【】()（）[]<> \t"))
            if a != t { t = a; changed = true }
            while let l = t.last, "。.！!？?：:，,、；;…~".contains(l) {
                t = String(t.dropLast())
                changed = true
            }
            let b = t.trimmingCharacters(in: .whitespaces)
            if b != t { t = b; changed = true }
        }
        for none in ["无", "未知", "不详", "不确定", "null", "none", "N/A", "-", "—"] where t == none {
            return nil
        }
        for vague in ["待办", "事项", "问题", "事情", "处理", "沟通", "跟进", "其他", "日常", "工作",
                      "任务", "讨论", "交流", "确认"] where t == vague { return nil }
        guard t.count >= 2, t.count <= 14 else { return nil }
        return t
    }

    // MARK: - 自检

    static func busy() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return running > 0 || !jobs.isEmpty
    }

    static func waitIdle(_ seconds: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if !busy() { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return !busy()
    }
}

// MARK: - 命令行自检（--tags-test）

enum FDTodoTagsSelfTest {
    static func run() -> Bool {
        var ok = true
        func check(_ c: Bool, _ what: String) {
            print((c ? "PASS  " : "FAIL  ") + what)
            if !c { ok = false }
        }
        try? FileManager.default.removeItem(at: FDTodoTags.file)
        FDTodoTags.resetForTest()

        // 假的知识库候选：大华（别名 DH）→ 项目「SC236 项目」（型号 SC236）、项目「天线案」（型号 FM350）
        var cands = FDTodoTagCandidates()
        cands.customerNames = ["大华": "大华", "dh": "大华"]   // 别名 DH 也归一成正式名
        cands.projectNames = ["sc236 项目": "SC236 项目", "sc236": "SC236", "天线案": "天线案"]
        cands.modelNames = ["sc236": "SC236", "fm350": "FM350"]
        cands.modelProjects = ["SC236": ["SC236 项目"], "FM350": ["天线案"]]
        cands.projectCustomer = ["SC236 项目": "大华", "SC236": "大华", "天线案": "大华"]
        FDTodoTags.candidatesProvider = { cands }
        FDTodoTags.modelReady = { true }
        defer {
            FDTodoTags.ask = FDTodoTags.defaultAsk
            FDTodoTags.modelReady = FDTodoTags.defaultModelReady
            FDTodoTags.candidatesProvider = FDTodoTags.defaultCandidates
        }
        func clip(_ text: String, _ title: String = "剪藏待办") -> FDTodo {
            FDTodo(text: text, noteRel: "", noteTitle: title, modified: Date())
        }

        // 整词匹配：英文 / 数字不吃前后缀
        check(FDTodoTags.hit("FM350X 坏了", "fm350x 坏了", "FM350") == false, "整词：FM350 不算命中 FM350X")
        check(FDTodoTags.hit("用 FM350 的板子", "用 fm350 的板子", "FM350"), "整词：FM350 命中")
        check(FDTodoTags.hit("大华的项目", "大华的项目", "大华"), "中文：包含就算")
        check(FDTodoTags.hit("今天开会", "今天开会", "大华") == false, "没出现：不算")

        // 规则：客户 / 项目 / 型号 / 顺着型号推项目和客户
        let r1 = FDTodoTags.rules(clip("SC236 这版功耗偏高，要改一版"), cands)
        check(r1.model == "SC236", "规则：认出型号 SC236")
        check(r1.project == "SC236 项目", "规则：型号 → 项目")
        check(r1.customer == "大华", "规则：项目 → 客户")
        check(r1.feature == "功耗", "规则：关键词兜底 feature = 功耗")
        let r2 = FDTodoTags.rules(clip("大华 DH 的天线案要重调"), cands)
        check(r2.customer == "大华", "规则：别名 DH 也认成大华")
        check(r2.project == "天线案", "规则：项目名命中")
        check(r2.feature == "天线", "规则：feature = 天线")
        let r3 = FDTodoTags.rules(clip("整理本周反馈"), cands)
        check(r3.isEmpty, "规则：什么都没有就全空")

        // 模型输出解析
        let p1 = FDTodoTags.parse("```json\n{\"customer\":\"大华\",\"project\":\"\",\"model\":\"SC236\",\"feature\":\"PCB 改版\"}\n```")
        check(p1?.customer == "大华" && p1?.feature == "PCB 改版", "解析：带代码块围栏的 JSON")
        check(FDTodoTags.parse("客户是大华") == nil, "解析：不是 JSON 就不能用")
        check(FDTodoTags.parse("") == nil, "解析：空回答不能用")
        check(FDTodoTags.cleanFeature("待办") == nil && FDTodoTags.cleanFeature("无") == nil, "feature：泛词 / 无 不要")
        check(FDTodoTags.cleanFeature("「PCB 改版」。") == "PCB 改版", "feature：剥掉引号和句号")

        // 候选里没有、又没在原文里出现过的客户：AI 说的也不收
        check(FDTodoTags.grounded("大华", .customer, "SC236 要改版", cands) == "大华", "候选里有：收，并归一成正式名")
        check(FDTodoTags.grounded("华为", .customer, "SC236 要改版", cands) == nil, "候选里没有、原文也没有：不收")
        check(FDTodoTags.grounded("SC236", .model, "SC236 要改版", cands) == "SC236", "原文里出现过：收")
        check(FDTodoTags.grounded("DH", .customer, "SC236 要改版", cands) == "大华", "候选里的别名也归一成正式名")
        // 同一条待办认两次，结果必须一样（顺序固定，不看字典遍历顺序）
        let r2b = FDTodoTags.rules(clip("大华 DH 的天线案要重调"), cands)
        check(r2b.customer == r2.customer && r2b.project == r2.project, "规则：同一条待办认两次结果一样")

        // 提示词带着待办、候选清单和技能规范
        let c1 = clip("大华 SC236 的 PCB 要改一版")
        let pr = FDTodoTags.prompt(c1, cands)
        check(pr.contains(c1.text) && pr.contains("大华") && pr.contains("SC236 项目") && pr.contains("feature"),
              "提问里带着待办、候选清单和输出格式")

        // 模型没配好：只靠规则也落盘（离线可用）
        FDTodoTags.modelReady = { false }
        FDTodoTags.request(c1)
        check(FDTodoTags.waitIdle(5), "后台识别跑完（只有规则）")
        var t1 = FDTodoTags.tags(for: c1)
        check(t1?.customer == "大华" && t1?.project == "SC236 项目" && t1?.model == "SC236"
              && t1?.feature == "PCB" && t1?.by == "rule", "只靠规则：客户 / 项目 / 型号 / 关键词 feature 都在")
        check(FileManager.default.fileExists(atPath: FDTodoTags.file.path), "结果写进 todo-tags.json")
        check(FDTodoTags.chips(for: c1).map { $0.label } == ["大华", "SC236 项目", "SC236", "PCB"],
              "卡上的标签：只有值，没有「客 / 项 / 型 / 功」前缀")
        check(FDTodoTagChip(kind: .customer, text: "大华").label == "大华", "小片：前缀去掉了")
        // 超长的值一律截断（量字宽的循环是平方级的，超长会直接把页面卡死）
        var longSet = FDTodoTagSet()
        longSet.set(.feature, String(repeating: "长", count: 5000) + "\n第二行")
        check(longSet.feature.count == FDTodoTagSet.maxValue && !longSet.feature.contains("\n"),
              "超长的值：截到 \(FDTodoTagSet.maxValue) 个字，换行压成空格")

        // 模型配好了：之前只靠规则认过的，feature 补一次
        FDTodoTags.modelReady = { true }
        FDTodoTags.ask = { _, _ in
            "{\"customer\":\"\",\"project\":\"\",\"model\":\"\",\"feature\":\"PCB 改版\"}"
        }
        FDTodoTags.request(c1)
        check(FDTodoTags.waitIdle(5), "后台识别跑完（模型）")
        t1 = FDTodoTags.tags(for: c1)
        check(t1?.feature == "PCB 改版" && t1?.by == "ai", "模型补上 feature：PCB 改版")
        check(t1?.customer == "大华" && t1?.project == "SC236 项目", "规则认出的客户 / 项目不被模型覆盖")

        // 模型瞎编客户：不收
        let c2 = clip("SC236 的板子要重测")
        FDTodoTags.ask = { _, _ in
            "{\"customer\":\"华为\",\"project\":\"\",\"model\":\"\",\"feature\":\"测试\"}"
        }
        FDTodoTags.request(c2)
        _ = FDTodoTags.waitIdle(5)
        let t2 = FDTodoTags.tags(for: c2)
        check(t2?.customer == "大华" && t2?.feature == "测试", "模型编的客户不收；feature 照收（规则已认出大华）")

        // 手动填：四个槽位都钉住，平时再识别也不覆盖
        FDTodoTags.setManual([.customer: "大华", .project: "SC236 项目", .model: "SC236", .feature: "PCB 改版 v2"],
                             for: c2)
        check(FDTodoTags.tags(for: c2)?.feature == "PCB 改版 v2"
              && FDTodoTags.tags(for: c2)?.by == "manual", "手动填：盖过规则和模型")
        FDTodoTags.ask = { _, _ in "{\"customer\":\"\",\"project\":\"\",\"model\":\"\",\"feature\":\"测试\"}" }
        FDTodoTags.request(c2)
        _ = FDTodoTags.waitIdle(5)
        check(FDTodoTags.tags(for: c2)?.feature == "PCB 改版 v2", "平时再识别：手填的不被覆盖")
        // 你点名重新识别：认得出的换掉
        FDTodoTags.request(c2, refresh: true)
        _ = FDTodoTags.waitIdle(5)
        check(FDTodoTags.tags(for: c2)?.feature == "测试", "点名重新识别：认得出的 feature 换掉")
        // 点名重新识别，但模型这回什么都没认出来：手填的还留着
        let c4 = clip("大华的板子")
        FDTodoTags.setManual([.customer: "大华", .project: "", .model: "", .feature: "手工 feature"], for: c4)
        FDTodoTags.ask = { _, _ in "{}" }
        FDTodoTags.request(c4, refresh: true)
        _ = FDTodoTags.waitIdle(5)
        check(FDTodoTags.tags(for: c4)?.feature == "手工 feature"
              && FDTodoTags.tags(for: c4)?.by == "mixed", "重新识别没认出来：手填的 feature 还在")

        // 改标题：标签跟着新主键走
        let oldKey = FDDone.key(c2)
        let c2b = clip("SC236 的板子要重测一遍")
        FDTodoTags.rekey(from: oldKey, to: FDDone.key(c2b))
        check(FDTodoTags.tags(for: c2) == nil, "改标题后：旧主键上没有标签了")
        check(FDTodoTags.tags(for: c2b)?.feature == "测试", "改标题后：标签跟到新主键上")

        // 一组（线索）里的标签合并：每类最多两个，不重复
        let a = FDTodoTagSet(customer: "大华", project: "SC236 项目", model: "SC236", feature: "PCB 改版",
                           by: "rule", manual: [], at: "")
        let b = FDTodoTagSet(customer: "大华", project: "天线案", model: "FM350", feature: "天线调试",
                           by: "rule", manual: [], at: "")
        let chips = FDTodoTags.chips(for: [a, b])
        check(chips.filter { $0.kind == .customer }.count == 1, "合并：同一个客户只出一个标签")
        check(chips.filter { $0.kind == .project }.count == 2, "合并：两个项目各一个标签")

        // 模型答不上来：先留规则的，5 分钟内不再问它
        FDTodoTags.ask = { _, _ in "抱歉，我无法确定" }
        let c3 = clip("FM350 的天线要重调")
        FDTodoTags.request(c3)
        _ = FDTodoTags.waitIdle(5)
        check(FDTodoTags.tags(for: c3)?.by == "rule" && FDTodoTags.tags(for: c3)?.model == "FM350"
              && FDTodoTags.tags(for: c3)?.feature == "天线", "模型答不上来：先留规则认的（型号 / 关键词 feature）")

        // 页面每刷新一次就会把没认过的全问一遍：同一条只许排一次（也不许重取候选清单）
        // （上一步「模型答不上来」把模型打进 5 分钟退避了，这里先清掉退避；标签本身留在文件里）
        FDTodoTags.resetForTest()
        var candCalls = 0
        var askCalls = 0
        FDTodoTags.candidatesProvider = { candCalls += 1; return cands }
        FDTodoTags.ask = { _, _ in
            askCalls += 1
            Thread.sleep(forTimeInterval: 0.15)
            return "{\"customer\":\"\",\"project\":\"\",\"model\":\"\",\"feature\":\"测试\"}"
        }
        // （这条要跟前面几条的正文不一样 —— 主键一样的话已经有标签了，根本不会去排队）
        let c5 = clip("SC236 的板子要重测第三遍")
        for _ in 0..<5 { FDTodoTags.request(c5) }
        check(FDTodoTags.waitIdle(8), "重复请求：后台跑完")
        check(candCalls == 1 && askCalls == 1, "重复请求 5 次：只排队 1 次、只问模型 1 次（候选清单也只取 1 次）")
        check(FDTodoTags.tags(for: c5)?.feature == "测试", "重复请求：结果一样")
        // 认完之后页面再刷新多少次都不会重新排队
        for _ in 0..<5 { FDTodoTags.request(c5) }
        _ = FDTodoTags.waitIdle(2)
        check(candCalls == 1 && askCalls == 1, "认过之后再刷新页面：不再排队、不再问模型")
        FDTodoTags.candidatesProvider = { cands }

        FDTodoTags.resetForTest()
        return ok
    }
}

// MARK: 命令行实测（--todo-tags-perf-test）· 豆包（办公模式）· 2026-12-17
//
// 用真实规模的待办清单量一遍「打开待办页 + 后台标签陆续认出来」时主线程最长停顿多久 ——
// 2026-12-17 那次「打开待办页直接卡死」就是这条路径：约 150 条标签陆续认完，每认完一条
// 列表页和看板都整页重建重画一次，主线程连轴转了 3 分钟。
//
// 状态必须是临时目录（会写 todo-tags.json / todo-flow.json）；知识库只读，可以直接用真实库：
//   D=$(mktemp -d "$HOME/.kc_test.XXXXXX"); mkdir -p "$D/state"; cp ~/.filedrop/*.json ~/.filedrop/*.jsonl "$D/state/" 2>/dev/null
//   FILEDROP_STATE="$D/state" KUROCAT_LARK_STATE="$D/state/lark.json" FILEDROP_CLIP_HISTORY="$D/state/clip-history.jsonl" \
//   KuroCat --todo-tags-perf-test
//
// 量法：后台线程每 20ms 往主队列丢一个空任务，等它回来 —— 主线程忙（重排 / 重画）多久，
// 这个空任务就等多久。
enum FDTodoTagsPerfTest {
    static func run() -> Bool {
        var ok = true
        func check(_ c: Bool, _ what: String) {
            print((c ? "PASS  " : "FAIL  ") + what)
            if !c { ok = false }
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let todos = FDIdle.openTodos()   // 剪藏 + 飞书收进来的（待办页上显示的就是这一份）
        check(todos.count >= 20, "读到待办清单：\(todos.count) 条（真实规模才量得准）")
        let untagged = todos.filter { FDTodoTags.tags(for: $0) == nil }.count
        print("      其中还没认过标签的：\(untagged) 条")

        // 页面要真的挂在窗口上，观察者才会动（离屏自检里没有窗口，它们直接返回）
        let size = NSSize(width: 1400, height: 860)
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        let page = MPTodoPage(frame: NSRect(origin: .zero, size: size))
        win.contentView = page
        win.makeKeyAndOrderFront(nil)

        // 主线程卡了多久
        let lk = NSLock()
        var maxStall: TimeInterval = 0
        var slow = 0
        var finished = false
        let dog = Thread {
            while true {
                lk.lock(); let stop = finished; lk.unlock()
                if stop { break }
                let t0 = Date()
                DispatchQueue.main.sync {}
                let d = Date().timeIntervalSince(t0)
                lk.lock()
                if d > maxStall { maxStall = d }
                if d > 0.25 { slow += 1 }
                lk.unlock()
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        dog.start()

        var notes = 0
        let noteObs = NotificationCenter.default.addObserver(forName: FDTodoTags.changed, object: nil,
                                                             queue: .main) { _ in notes += 1 }
        func reset() { lk.lock(); maxStall = 0; slow = 0; lk.unlock(); notes = 0 }
        func stall() -> TimeInterval { lk.lock(); defer { lk.unlock() }; return maxStall }
        func slowCount() -> Int { lk.lock(); defer { lk.unlock() }; return slow }
        func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

        // ① 列表页：打开 + 规则把没认过的全认一遍（一口气认完，通知最密）
        reset()
        page.start()
        pump(5)
        let s1 = stall()
        print("      ① 列表页 5 秒：标签通知 \(notes) 次，主线程最长停顿 \(Int(s1 * 1000)) ms，超过 250ms 的 \(slowCount()) 次")
        check(s1 < 1.2, "① 打开列表页 + 规则批量认标签：主线程最长停顿 < 1.2 秒（实测 \(Int(s1 * 1000)) ms）")

        // ② 看板：切过去（真实操作里也是这次最重）
        reset()
        page.setMode(1)
        pump(4)
        let s2 = stall()
        print("      ② 看板 4 秒：标签通知 \(notes) 次，主线程最长停顿 \(Int(s2 * 1000)) ms，超过 250ms 的 \(slowCount()) 次")
        check(s2 < 0.6, "② 切到看板：主线程最长停顿 < 0.6 秒（实测 \(Int(s2 * 1000)) ms）")

        // ③ 模型开始一条条补 feature（卡死那次的真实场景：150 条陆续回来）
        reset()
        FDTodoTags.modelReady = { true }
        FDTodoTags.ask = { _, _ in
            Thread.sleep(forTimeInterval: 0.12)
            return "{\"customer\":\"\",\"project\":\"\",\"model\":\"\",\"feature\":\"测试\"}"
        }
        for t in todos where FDTodoTags.tags(for: t)?.by == "rule" { FDTodoTags.request(t) }
        let queued = todos.filter { FDTodoTags.tags(for: $0)?.by == "rule" }.count
        pump(16)
        let s3 = stall()
        print("      ③ 模型补 \(queued) 条 · 16 秒：标签通知 \(notes) 次，主线程最长停顿 \(Int(s3 * 1000)) ms，超过 250ms 的 \(slowCount()) 次")
        // 合并后平均间隔不小于 1.2 秒（不合并的话这里会是 147 次）
        check(Double(notes) <= 16 / 1.2, "③ 模型陆续回标签：通知合并成每秒不到一次（实测 \(notes) 次 / 16 秒）")
        check(s3 < 0.4, "③ 模型陆续回标签：主线程最长停顿 < 0.4 秒（实测 \(Int(s3 * 1000)) ms）")

        lk.lock(); finished = true; lk.unlock()
        NotificationCenter.default.removeObserver(noteObs)
        FDTodoTags.ask = FDTodoTags.defaultAsk
        FDTodoTags.modelReady = FDTodoTags.defaultModelReady
        page.stop()
        win.orderOut(nil)
        // 候选清单（客户 / 项目 / 型号索引）建一次要多久 —— 打开待办页时只建一次，缓存两分钟
        FDTodoTags.dropCandidatesCache()
        let tc = Date()
        _ = FDTodoTags.vaultCandidates()
        print("      建候选清单一次：\(Int(Date().timeIntervalSince(tc) * 1000)) ms（打开待办页时只建这一次，缓存两分钟）")
        _ = app
        return ok
    }
}
