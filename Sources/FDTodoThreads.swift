//
//  FDTodoThreads.swift
//  KuroCat
//
//  线索：把本质上是同一件事的几条待办归到一起，并给这件事补上说明。
//
//  · 飞书收进来的消息（群里 @我 / 私聊我）先归类，三种情况算同一件事：
//      同一个飞书话题；同一会话里关键词对得上；同一个人连着发的一串消息
//  · 一条线索 = 标题 + 补充说明 + 归进来的待办 + 手动补的备注
//  · 手动聚合：把别的待办并进同一条线索；随时可以拆出来
//  · 只用 Foundation，状态在 ~/.filedrop/todo-threads.json（Windows 客户端同样能用）
//
//  豆包（办公模式）· 2026-12-14 新增
//

import Foundation

// MARK: - 关键词

/// 归类用的关键词：拉丁 / 数字串按词取，中文按相邻两个字取
enum FDThreadKeys {

    /// 两个字都是它就不算的虚词 / 客套字
    static let stopChars: Set<Character> = Set(
        "的了是在我你他她它这那和就都也还又把被给让请吗呢吧啊哦嗯个位条次要会能可于及或但而且先再已正们什怎哪几多少很太更最好大小上下里中内外前后时今明昨现刚才马立赶紧抓紧处理问题帮忙麻烦谢收到看说想觉得认为一不有没无发去来过到该各每某本左右东西南北"
            .map { $0 })

    /// 不带信息量的泛词
    static let stopBigrams: Set<String> = [
        "我们", "你们", "他们", "她们", "这个", "那个", "这些", "那些", "什么", "怎么", "怎样",
        "可以", "可能", "需要", "应该", "已经", "正在", "一下", "一些", "一个", "一条", "一起",
        "一直", "一样", "时候", "时间", "今天", "明天", "昨天", "现在", "刚才", "马上", "立刻",
        "赶紧", "抓紧", "帮忙", "麻烦", "谢谢", "感谢", "收到", "好的", "知道", "明白", "了解",
        "大家", "各位", "同事", "老师", "领导", "老板", "客户", "请问", "确认", "核实", "跟进",
        "处理", "解决", "反馈", "同步", "通知", "安排", "准备", "讨论", "开会", "会议", "邮件",
        "电话", "微信", "飞书", "群聊", "消息", "如果", "因为", "所以", "但是", "然后", "还有",
        "另外", "以及", "关于", "对于", "根据", "按照", "目前", "暂时", "辛苦", "尽快", "稍后",
        "回头", "晚点", "没事", "客气", "问题",
    ]

    static let stopLatin: Set<String> = [
        "the", "an", "and", "or", "of", "to", "in", "on", "for", "with", "is", "are", "was", "were",
        "be", "at", "by", "from", "as", "it", "this", "that", "we", "you", "they", "me", "my",
        "our", "your", "ok", "okay", "yes", "no", "hi", "hello", "thanks", "thx", "please", "pls",
        "fyi", "btw", "asap", "re", "fw", "ok的",
    ]

    /// 一段话里有哪些关键词、各占多少分量
    static func tokens(_ s: String) -> [String: Double] {
        var out: [String: Double] = [:]
        let lower = s.lowercased()
        var latin = ""
        var cjk = ""

        func flushLatin() {
            guard !latin.isEmpty else { return }
            let raw = latin
            latin = ""
            let t = raw.trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
            guard t.count >= 2, !stopLatin.contains(t) else { return }
            if t.allSatisfy(\.isNumber) {
                guard t.count >= 4 else { return }            // 一两位数字没信息量
                out[t] = max(out[t] ?? 0, 1.0)
                return
            }
            // 带型号味的（sc236 / q390）分量最重，其次是三个字母以上的词
            let model = t.range(of: "^[a-z]{1,5}[0-9]{2,5}[a-z]?$", options: .regularExpression) != nil
            let w = model ? 3.0 : (t.count >= 3 ? 2.0 : 1.0)
            out[t] = max(out[t] ?? 0, w)
        }

        func flushCJK() {
            guard cjk.count >= 2 else { cjk = ""; return }
            let chars = Array(cjk)
            cjk = ""
            for i in 0..<(chars.count - 1) {
                let a = chars[i], b = chars[i + 1]
                if stopChars.contains(a) && stopChars.contains(b) { continue }
                let bg = String([a, b])
                if stopBigrams.contains(bg) { continue }
                out[bg] = max(out[bg] ?? 0, 1.0)
            }
        }

        for ch in lower {
            if ch.isASCII, ch.isLetter || ch.isNumber || ch == "." || ch == "_" || ch == "-" {
                flushCJK()
                latin.append(ch)
            } else if let v = ch.unicodeScalars.first?.value, v >= 0x4E00, v <= 0x9FFF {
                flushLatin()
                cjk.append(ch)
            } else {
                flushLatin()
                flushCJK()
            }
        }
        flushLatin()
        flushCJK()
        return out
    }

    /// 重合度（相对分量少的那一方）+ 重合的分量
    static func similarity(_ a: [String: Double], _ b: [String: Double]) -> (score: Double, shared: Double) {
        guard !a.isEmpty, !b.isEmpty else { return (0, 0) }
        var shared = 0.0
        for (k, w) in a {
            if let w2 = b[k] { shared += min(w, w2) }
        }
        let sa = a.values.reduce(0, +)
        let sb = b.values.reduce(0, +)
        return (shared / max(0.001, min(sa, sb)), shared)
    }

    /// 是不是在说同一件事
    /// · 一半以上的分量都对得上（且至少有一个像样的词）
    /// · 或者对上了 4 分以上（两个词 / 一个型号加一个词），不至于只靠一个型号就并到一起
    static func sameMatter(_ a: [String: Double], _ b: [String: Double]) -> Bool {
        let (score, shared) = similarity(a, b)
        return sameMatter(score: score, shared: shared)
    }

    static func sameMatter(score: Double, shared: Double) -> Bool {
        if shared >= 2.0, score >= 0.5 { return true }
        if shared >= 4.0, score >= 0.25 { return true }
        return false
    }

    /// 线索关键词封顶：分量重的先留
    static func capped(_ t: [String: Double], _ n: Int = 60) -> [String: Double] {
        guard t.count > n else { return t }
        let keep = t.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(n)
        return Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }

    /// 给人看的关键词：只挑型号 / 英文词（中文两字串连着看没意义）
    static func words(_ t: [String: Double], _ n: Int = 4) -> [String] {
        t.filter { $0.value >= 2.0 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(n).map { $0.key.uppercased() }
    }

    /// 自动标题：取第一句，太长就截
    static func autoTitle(_ text: String) -> String {
        let segs = text.components(separatedBy: CharacterSet(charactersIn: "/。！？；!?;\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var first = segs.first { $0.count >= 4 } ?? (segs.first ?? text)
        if first.count > 24 {
            let clauses = first.components(separatedBy: CharacterSet(charactersIn: "，,"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if let c = clauses.first, c.count >= 4 { first = c }
        }
        return first.count > 24 ? String(first.prefix(24)) + "…" : first
    }
}

// MARK: - 数据

/// 线索里的一条待办（快照：源头清掉了也还看得见）
struct FDThreadMember: Codable {
    var key: String        // FDDone.key(todo)
    var text: String
    var source: String     // 群@ / 私聊 / 剪藏 …
    var title: String      // 「群名 · 发送人」/ 笔记名
    var link: String
    var at: Date
    var msgID: String      // 飞书 message_id（剪藏待办为空）

    init(key: String, text: String, source: String, title: String,
         link: String, at: Date, msgID: String = "") {
        self.key = key; self.text = text; self.source = source; self.title = title
        self.link = link; self.at = at; self.msgID = msgID
    }

    init(todo t: FDTodo) {
        key = FDDone.key(t); text = t.text; source = t.source; title = t.noteTitle
        link = t.link ?? ""; at = t.modified; msgID = ""
    }

    init(item: FDLarkInbox.Item) {
        let t = FDLarkInbox.todo(item)
        key = FDDone.key(t); text = t.text; source = t.source; title = t.noteTitle
        link = t.link ?? ""; at = t.modified; msgID = item.id
    }

    /// 发送人（「群名 · 发送人」的后半段）
    var who: String {
        let parts = title.components(separatedBy: " · ")
        return parts.count >= 2 ? (parts.last ?? title) : title
    }

    /// 会话名（「群名 · 发送人」的前半段）
    var chat: String {
        let parts = title.components(separatedBy: " · ")
        return parts.count >= 2 ? parts[0] : ""
    }
}

/// 线索里的一条备注
struct FDThreadNote: Codable {
    var id: String
    var at: Date
    var who: String
    var text: String
    var link: String
    var kind: String       // note = 手动补充；sys = 系统记录

    init(id: String, at: Date, who: String, text: String, link: String = "", kind: String = "note") {
        self.id = id; self.at = at; self.who = who; self.text = text
        self.link = link; self.kind = kind
    }
}

/// 一条线索
struct FDThread: Codable {
    var id: String
    var title: String
    var summary: String          // 补充说明：自动生成；手动改过就不再覆盖
    var summaryManual: Bool
    var origin: String           // auto = 飞书消息自动归类；manual = 手动聚合
    var chatKey: String          // 会话标识；跨会话的线索为空
    var chatName: String
    var feishuThread: String     // 飞书话题 id
    var members: [FDThreadMember]
    var notes: [FDThreadNote]
    var keywords: [String: Double]
    var createdAt: Date
    var updatedAt: Date
    var lastAt: Date             // 最近一条消息的时间
    /// 豆包（办公模式）· 2026-12-14：标题是谁起的
    /// first = 第一条消息的第一句；local = 本地按内容起的；ai = 模型起的；manual = 你自己改的
    var titleBy: String = "first"
    /// 标题被手动改过（下次聚合仍按内容重新起名，旧名记在备注里）
    var titleManual: Bool = false
    /// 聚合次数：每次并入都 +1，模型起名回来时靠它对号（期间又并了别的就不采用）
    var nameSeq: Int = 0

    var isAuto: Bool { origin == "auto" }
}

extension FDThread {
    /// 老文件里没有后三个字段，按默认值读
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        summaryManual = try c.decodeIfPresent(Bool.self, forKey: .summaryManual) ?? false
        origin = try c.decodeIfPresent(String.self, forKey: .origin) ?? "auto"
        chatKey = try c.decodeIfPresent(String.self, forKey: .chatKey) ?? ""
        chatName = try c.decodeIfPresent(String.self, forKey: .chatName) ?? ""
        feishuThread = try c.decodeIfPresent(String.self, forKey: .feishuThread) ?? ""
        members = try c.decodeIfPresent([FDThreadMember].self, forKey: .members) ?? []
        notes = try c.decodeIfPresent([FDThreadNote].self, forKey: .notes) ?? []
        keywords = try c.decodeIfPresent([String: Double].self, forKey: .keywords) ?? [:]
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        lastAt = try c.decodeIfPresent(Date.self, forKey: .lastAt) ?? Date()
        titleBy = try c.decodeIfPresent(String.self, forKey: .titleBy) ?? "first"
        titleManual = try c.decodeIfPresent(Bool.self, forKey: .titleManual) ?? false
        nameSeq = try c.decodeIfPresent(Int.self, forKey: .nameSeq) ?? 0
    }
}

// MARK: - 存储与操作

final class FDTodoThreads {
    static let shared = FDTodoThreads()
    static var file: URL { FD.stateFile("todo-threads.json") }
    static let changed = Notification.Name("FDTodoThreadsChanged")

    /// 归在同一件事上的待办，在清单 / 看板里合并成一条（默认开）
    static var collapsed: Bool {
        get { UserDefaults.standard.object(forKey: "FD.threadsCollapse") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "FD.threadsCollapse")
            shared.post()
        }
    }

    private struct File: Codable { var threads: [FDThread] }

    private let lock = NSLock()
    private var threads: [FDThread] = []
    private var loaded = false
    /// 豆包（办公模式）· 2026-12-14：聚合后要交给模型起名的活（解锁之后再派出去）
    private var nameJobs: [FDThreadNaming.Job] = []

    private init() {}

    // MARK: 读写

    private func ensureLocked() {
        guard !loaded else { return }
        loaded = true
        guard let d = try? Data(contentsOf: FDTodoThreads.file) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let f = try? dec.decode(File.self, from: d) else {
            FD.log("线索：todo-threads.json 读不出来，按空处理")
            return
        }
        threads = f.threads
    }

    private func saveLocked() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(File(threads: threads)) else { return }
        let url = FDTodoThreads.file
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? d.write(to: url, options: .atomic)
    }

    func post() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: FDTodoThreads.changed, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: FDTodoThreads.changed, object: nil)
            }
        }
    }

    /// 自检用：丢掉内存里的状态，下次读文件
    func resetForTest() {
        lock.lock()
        threads = []
        loaded = false
        lock.unlock()
    }

    private static func newID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    private static func stamp(_ d: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: d)
    }

    private func indexLocked(ofKey key: String) -> Int? {
        threads.firstIndex { $0.members.contains { $0.key == key } }
    }

    // MARK: 查

    func all() -> [FDThread] {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return threads.sorted { $0.updatedAt > $1.updatedAt }
    }

    func count() -> Int {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return threads.count
    }

    func thread(id: String) -> FDThread? {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return threads.first { $0.id == id }
    }

    func thread(ofKey key: String) -> FDThread? {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        guard let i = indexLocked(ofKey: key) else { return nil }
        return threads[i]
    }

    /// 卡片上的角标：归了两条以上才叫线索
    func badge(forKey key: String) -> String? {
        guard let t = thread(ofKey: key), t.members.count >= 2 else { return nil }
        return "线索 · \(t.members.count) 条"
    }

    /// 豆包（办公模式）· 2026-12-15：改标题 —— 线索里这条成员的主键和文字跟着换。
    /// 线索名动不动看这条是不是线索在清单 / 看板上的代表：是就跟着走（见 syncTitleOnRename）
    func rekey(from old: String, to new: String, text: String) {
        guard old != new else { return }
        lock.lock()
        ensureLocked()
        var hit = false
        for i in threads.indices {
            for j in threads[i].members.indices where threads[i].members[j].key == old {
                threads[i].members[j].key = new
                threads[i].members[j].text = text
                threads[i].updatedAt = Date()
                hit = true
            }
        }
        if hit { saveLocked() }
        lock.unlock()
        if hit { post() }
    }

    /// 豆包（办公模式）· 2026-12-15：改标题时线索名跟着走。
    /// 清单 / 看板上这张卡显示的是线索名，而「✏️ 改标题」改的是这张卡代表的这条待办 ——
    /// 不同步的话卡上还是旧名（用户反馈「我改了标题没有同步过来」）。
    /// 只在这条是线索的代表时同步（进行中那组的第一条、已收尾那组的第一条，和 memberKeys / hiddenKeys 一个口径）；
    /// 改的是被合并藏起来的成员，线索名不动。
    /// 线索名原来不管是模型起的还是手动起的，都以这次改的为准；旧名记进备注，模型起的还会记一次纠正。
    @discardableResult
    func syncTitleOnRename(key: String, newTitle: String, openKeys: Set<String>, doneKeys: Set<String>) -> Bool {
        let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        lock.lock()
        ensureLocked()
        guard let i = indexLocked(ofKey: key), threads[i].members.count >= 2 else { lock.unlock(); return false }
        let reps: [String?] = [threads[i].members.first { openKeys.contains($0.key) }?.key,
                               threads[i].members.first { doneKeys.contains($0.key) }?.key]
        let id = threads[i].id
        let old = threads[i].title
        lock.unlock()
        guard reps.contains(key), old != t else { return false }
        rename(id: id, title: t)
        addNote(id: id, who: "系统", text: "线索名跟着改成「\(t)」（原「\(old)」）", kind: "sys")
        return true
    }

    /// 豆包（办公模式）· 2026-12-15：补同步 —— 以前改代表待办的标题时线索名不跟着走，
    /// 这里把带「改标题」活动记录的卡找出来按新规矩补一次（只补本来该同步的，不动别的）。
    /// 会写真实状态；跑之前先退出猫。
    @discardableResult
    static func syncRenamedTitles() -> Int {
        let flow = FDTodoFlow.shared
        let openKeys = Set(FDIdle.openTodos().map { FDDone.key($0) })
        let doneKeys = Set(flow.allIssues().filter { $0.status.isTerminal }.map { $0.key })
        let issues = Dictionary(flow.allIssues().map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        // 每条线索：代表里最近一次改过标题的那条说了算（和「每次改标题都同步」一个结果）
        var latest: [String: (at: Date, key: String, text: String)] = [:]
        for t in shared.all() where t.members.count >= 2 {
            let reps = [t.members.first { openKeys.contains($0.key) }?.key,
                        t.members.first { doneKeys.contains($0.key) }?.key].compactMap { $0 }
            for k in reps {
                guard let it = issues[k],
                      let ev = it.events.last(where: { $0.text.hasPrefix("改标题：") }) else { continue }
                if let cur = latest[t.id], cur.at >= ev.at { continue }
                latest[t.id] = (ev.at, k, it.text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        var n = 0
        for (_, v) in latest.sorted(by: { $0.key < $1.key }) {
            if shared.syncTitleOnRename(key: v.key, newTitle: v.text, openKeys: openKeys, doneKeys: doneKeys) {
                n += 1
                print("线索名同步：「\(v.text.prefix(18))」")
            }
        }
        print(n == 0 ? "没有需要补同步的线索名" : "补同步了 \(n) 条线索名")
        return n
    }

    // MARK: 起名（豆包（办公模式）· 2026-12-14）

    /// 每次聚合之后重新起名：先落一个本地名，再排一个模型起名的活
    /// · 手动改过的标题也会被重新起（你要的是每次聚合都重新生成），旧名记进备注里
    private func renameLocked(_ i: Int, now: Date, urgent: Bool) {
        guard threads[i].members.count >= 2 else { return }
        let old = threads[i].title
        let wasManual = threads[i].titleManual
        let name = FDThreadNaming.local(threads[i].members)
        guard !name.isEmpty else { return }
        threads[i].title = name
        threads[i].titleBy = "local"
        threads[i].titleManual = false
        threads[i].nameSeq += 1
        if wasManual, old != name {
            threads[i].notes.append(FDThreadNote(id: "tn-" + FDTodoThreads.newID(), at: now, who: "系统",
                                                 text: "原标题「\(old)」已按内容重新起名", kind: "sys"))
        }
        if threads[i].notes.count > 100 { threads[i].notes = Array(threads[i].notes.suffix(100)) }
        nameJobs.append(FDThreadNaming.Job(id: threads[i].id, seq: threads[i].nameSeq,
                                           members: threads[i].members, notes: threads[i].notes,
                                           urgent: urgent))
    }

    /// 把攒着的起名活派出去（必须在放掉锁之后调）
    private func flushNames() {
        lock.lock()
        let jobs = nameJobs
        nameJobs = []
        lock.unlock()
        for j in jobs {
            FDThreadNaming.request(id: j.id, seq: j.seq, members: j.members, notes: j.notes, urgent: j.urgent)
        }
    }

    /// 模型起的名字回来了：期间这条线索又并过别的、或者你手动改过标题，就不采用
    func applyModelName(id: String, seq: Int, name: String) {
        lock.lock()
        ensureLocked()
        guard let i = threads.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
        guard threads[i].nameSeq == seq, !threads[i].titleManual, threads[i].members.count >= 2 else {
            lock.unlock()
            return
        }
        threads[i].title = name
        threads[i].titleBy = "ai"
        saveLocked()
        lock.unlock()
        post()
    }

    /// 手动让它重新起一次名
    func regenerate(id: String, now: Date = Date()) {
        lock.lock()
        ensureLocked()
        guard let i = threads.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
        renameLocked(i, now: now, urgent: true)
        threads[i].updatedAt = now
        saveLocked()
        lock.unlock()
        flushNames()
        post()
    }

    /// 给所有归了两条以上的线索重新起名（命令行 --threads-rename 用）
    @discardableResult
    func renameAll(now: Date = Date()) -> Int {
        lock.lock()
        ensureLocked()
        var n = 0
        for i in threads.indices where threads[i].members.count >= 2 {
            renameLocked(i, now: now, urgent: false)
            n += 1
        }
        if n > 0 { saveLocked() }
        lock.unlock()
        flushNames()
        if n > 0 { post() }
        return n
    }

    /// 这条线索在清单 / 看板里由谁代表：第一条还看得见的成员；都看不见就是第一条
    func memberKeys(of id: String, visible: Set<String>) -> [String] {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        guard let t = threads.first(where: { $0.id == id }) else { return [] }
        let vis = t.members.filter { visible.contains($0.key) }.map { $0.key }
        if let first = t.members.first?.key, !vis.contains(first) { return [first] + vis }
        return vis
    }

    /// 合并显示时该藏起来的成员（非代表）
    func hiddenKeys(visible: Set<String>) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        var out: Set<String> = []
        for t in threads {
            let vis = t.members.filter { visible.contains($0.key) }
            guard vis.count >= 2 else { continue }
            for m in vis.dropFirst() { out.insert(m.key) }
        }
        return out
    }

    /// 聚合后的清单：同一条线索只留一条（第一条还看得见的成员），非代表的不列 —— 清单 / 看板 / 猫身卡片一个口径。
    /// 「合并」关掉时原样返回。
    /// 豆包（办公模式）· 2026-12-15：猫空闲时弹出的待办卡片也用聚合后的
    func representatives(_ todos: [FDTodo]) -> [FDTodo] {
        guard FDTodoThreads.collapsed else { return todos }
        let visible = Set(todos.map { FDDone.key($0) })
        let hidden = hiddenKeys(visible: visible)
        guard !hidden.isEmpty else { return todos }
        return todos.filter { !hidden.contains(FDDone.key($0)) }
    }

    // MARK: 自动归类

    /// 会话标识：群用 chat_id，私聊用对方的 open_id，都没有就用会话名兜底
    private static func convKey(_ it: FDLarkInbox.Item) -> String {
        if !it.chatID.isEmpty { return (it.kind == "dm" ? "d:" : "g:") + it.chatID }
        if it.kind == "dm", !it.senderID.isEmpty { return "d:" + it.senderID }
        return "n:" + it.chat
    }

    /// 同一个会话吗：先比 id；老条目没有 id（或者一个有一个没有），就比会话名
    private static func sameConv(_ t: FDThread, item: FDLarkInbox.Item, conv: String) -> Bool {
        if !t.chatKey.isEmpty, t.chatKey == conv { return true }
        if item.kind == "dm" {
            return !item.from.isEmpty && t.members.contains { $0.who == item.from }
        }
        return !item.chat.isEmpty && !t.chatName.isEmpty && t.chatName == item.chat
    }

    /// 同一个人连着发的一串消息算同一件事：私聊 60 分钟内，群里 30 分钟内
    private static func burstWindow(_ kind: String) -> TimeInterval {
        (kind == "dm" ? 60.0 : 30.0) * 60
    }

    private func bestThreadLocked(item: FDLarkInbox.Item, tokens: [String: Double], at: Date) -> Int? {
        let conv = FDTodoThreads.convKey(item)
        let burst = FDTodoThreads.burstWindow(item.kind)
        var best: Int?
        var bestScore = 0.0
        var burstIdx: Int?
        var burstGap = Double.greatestFiniteMagnitude
        for (i, t) in threads.enumerated() {
            // 手动聚合的线索是你自己整理的，自动归类不往里塞
            guard t.isAuto else { continue }
            if !item.threadID.isEmpty, item.threadID == t.feishuThread { return i }   // 同一个飞书话题
            guard FDTodoThreads.sameConv(t, item: item, conv: conv) else { continue }
            let gap = abs(at.timeIntervalSince(t.lastAt))
            guard gap <= 72 * 3600 else { continue }
            let (score, shared) = FDThreadKeys.similarity(tokens, t.keywords)
            if FDThreadKeys.sameMatter(score: score, shared: shared) {
                if score > bestScore {
                    best = i
                    bestScore = score
                }
            } else if gap <= burst, gap < burstGap, !item.from.isEmpty,
                      t.members.contains(where: { $0.who == item.from }) {
                // 关键词对不上，但同一个人紧接着又发了一条
                burstIdx = i
                burstGap = gap
            }
        }
        return best ?? burstIdx
    }

    private func joinLocked(_ i: Int, member: FDThreadMember, tokens: [String: Double],
                            at: Date, feishuThread: String, now: Date) {
        guard !threads[i].members.contains(where: { $0.key == member.key }) else { return }
        threads[i].members.append(member)
        for (k, w) in tokens { threads[i].keywords[k] = max(threads[i].keywords[k] ?? 0, w) }
        threads[i].keywords = FDThreadKeys.capped(threads[i].keywords)
        if !feishuThread.isEmpty { threads[i].feishuThread = feishuThread }
        threads[i].lastAt = max(threads[i].lastAt, at)
        threads[i].updatedAt = now
        refreshSummaryLocked(i)
        renameLocked(i, now: now, urgent: false)      // 又并进来一条：按内容重新起名
    }

    private func makeAutoLocked(item: FDLarkInbox.Item, member: FDThreadMember,
                                tokens: [String: Double], at: Date, now: Date) {
        let t = FDThread(id: "th-" + FDTodoThreads.newID(),
                         title: FDThreadKeys.autoTitle(item.text),
                         summary: "", summaryManual: false, origin: "auto",
                         chatKey: FDTodoThreads.convKey(item), chatName: member.chat,
                         feishuThread: item.threadID, members: [member], notes: [],
                         keywords: FDThreadKeys.capped(tokens),
                         createdAt: now, updatedAt: now, lastAt: at)
        threads.append(t)
        refreshSummaryLocked(threads.count - 1)
    }

    /// 把新收进来的飞书消息归类：能并进已有线索就并，并不上就自己开一条
    /// 返回（并进已有线索的条数, 新开线索的条数）
    @discardableResult
    func absorb(_ items: [FDLarkInbox.Item], now: Date = Date()) -> (joined: Int, created: Int) {
        guard !items.isEmpty else { return (0, 0) }
        lock.lock()
        ensureLocked()
        var joined = 0
        var created = 0
        let sorted = items.sorted { (FDLarkInbox.date($0.at) ?? now) < (FDLarkInbox.date($1.at) ?? now) }
        for it in sorted {
            let m = FDThreadMember(item: it)
            if indexLocked(ofKey: m.key) != nil { continue }          // 已经在某条线索里了
            let tk = FDThreadKeys.tokens(it.text)
            let at = FDLarkInbox.date(it.at) ?? now
            if let i = bestThreadLocked(item: it, tokens: tk, at: at) {
                joinLocked(i, member: m, tokens: tk, at: at, feishuThread: it.threadID, now: now)
                joined += 1
            } else {
                makeAutoLocked(item: it, member: m, tokens: tk, at: at, now: now)
                created += 1
            }
        }
        pruneLocked()
        saveLocked()
        lock.unlock()
        flushNames()
        post()
        return (joined, created)
    }

    /// 以前收进来、还没归过类的消息补归一次
    @discardableResult
    func backfill(items: [FDLarkInbox.Item], now: Date = Date()) -> (joined: Int, created: Int) {
        let known = Set(threadsAllKeys())
        let todo = items.filter { !known.contains(FDDone.key(FDLarkInbox.todo($0))) }
        return absorb(todo, now: now)
    }

    private func threadsAllKeys() -> [String] {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return threads.flatMap { $0.members.map { $0.key } }
    }

    // MARK: 手动聚合

    /// 把几条待办归成一条新线索（它们原来所在的线索里会被摘出来）
    @discardableResult
    func create(title: String, members: [FDThreadMember], now: Date = Date()) -> FDThread? {
        guard !members.isEmpty else { return nil }
        lock.lock()
        ensureLocked()
        for m in members { detachLocked(key: m.key) }
        let t = FDThread(id: "th-" + FDTodoThreads.newID(),
                         title: title.isEmpty ? FDThreadKeys.autoTitle(members[0].text) : title,
                         summary: "", summaryManual: false, origin: "manual",
                         chatKey: "", chatName: "", feishuThread: "",
                         members: members, notes: [
                            FDThreadNote(id: "tn-" + FDTodoThreads.newID(), at: now, who: "系统",
                                         text: "手动聚合成一条线索（\(members.count) 条待办）", kind: "sys")
                         ],
                         keywords: [:], createdAt: now, updatedAt: now, lastAt: now,
                         // 给了标题就是你起的；没给就先放第一句，聚合起来后再按内容重新起
                         titleBy: title.isEmpty ? "first" : "manual", titleManual: !title.isEmpty)
        threads.append(t)
        refreshSummaryLocked(threads.count - 1)
        if title.isEmpty { renameLocked(threads.count - 1, now: now, urgent: true) }
        pruneLocked()
        saveLocked()
        let out = threads.last
        lock.unlock()
        flushNames()
        post()
        return out
    }

    /// 把几条待办并进已有的线索
    func merge(_ members: [FDThreadMember], into id: String, now: Date = Date()) {
        guard !members.isEmpty else { return }
        lock.lock()
        ensureLocked()
        guard var i = threads.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
        var moved: [String] = []
        for m in members where !threads[i].members.contains(where: { $0.key == m.key }) {
            detachLocked(key: m.key)
            i = threads.firstIndex(where: { $0.id == id }) ?? i
            threads[i].members.append(m)
            moved.append(FDThreadKeys.autoTitle(m.text))
        }
        guard !moved.isEmpty else { lock.unlock(); return }
        for t in moved {
            threads[i].notes.append(FDThreadNote(id: "tn-" + FDTodoThreads.newID(), at: now, who: "系统",
                                                 text: "并入：\(t)", kind: "sys"))
        }
        if threads[i].notes.count > 100 { threads[i].notes = Array(threads[i].notes.suffix(100)) }
        // 手动并过的东西是你自己整理的：以后自动归类不再往里塞，也不再带会话标识
        threads[i].origin = "manual"
        threads[i].chatKey = ""
        threads[i].chatName = ""
        threads[i].feishuThread = ""
        threads[i].updatedAt = now
        refreshSummaryLocked(i)
        renameLocked(i, now: now, urgent: true)      // 每次聚合都重新起名
        pruneLocked()
        saveLocked()
        lock.unlock()
        flushNames()
        post()
    }

    /// 把一条待办从线索里摘出来（线索空了就没了）
    @discardableResult
    func remove(key: String, now: Date = Date()) -> Bool {
        lock.lock()
        ensureLocked()
        let hit = detachLocked(key: key)
        guard hit else { lock.unlock(); return false }
        pruneLocked()
        saveLocked()
        lock.unlock()
        post()
        return true
    }

    @discardableResult
    private func detachLocked(key: String) -> Bool {
        guard let i = indexLocked(ofKey: key) else { return false }
        threads[i].members.removeAll { $0.key == key }
        threads[i].updatedAt = Date()
        if threads[i].members.isEmpty {
            threads.remove(at: i)
        } else {
            refreshSummaryLocked(i)
        }
        return true
    }

    /// 拆散整条线索（待办都还在，只是不再归一起）
    func dissolve(id: String) {
        lock.lock()
        ensureLocked()
        threads.removeAll { $0.id == id }
        saveLocked()
        lock.unlock()
        post()
    }

    func rename(id: String, title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var fb: (String, String, String)?
        lock.lock()
        ensureLocked()
        if let i = threads.firstIndex(where: { $0.id == id }) {
            let old = threads[i].title
            let by = threads[i].titleBy
            threads[i].title = t
            threads[i].titleBy = "manual"
            threads[i].titleManual = true
            threads[i].nameSeq += 1          // 模型那边在途的名字作废
            threads[i].updatedAt = Date()
            saveLocked()
            // 豆包（办公模式）· 2026-12-14：模型起的名字被你改掉 = 一次纠正，记进「线索起名」技能
            if by == "ai", old != t, threads[i].members.count >= 2 {
                let input = threads[i].members.prefix(3).map { String($0.text.prefix(60)) }.joined(separator: " / ")
                fb = (input, old, t)
            }
        }
        lock.unlock()
        post()
        if let fb { FDAISkills.noteCorrection(FDAISkillID.threadNaming, input: fb.0, ai: fb.1, user: fb.2) }
    }

    /// 手动改补充说明：改过之后不再被自动生成的覆盖
    func setSummary(id: String, summary: String) {
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        ensureLocked()
        if let i = threads.firstIndex(where: { $0.id == id }) {
            threads[i].summary = s
            threads[i].summaryManual = true
            threads[i].updatedAt = Date()
            saveLocked()
        }
        lock.unlock()
        post()
    }

    @discardableResult
    func addNote(id: String, who: String, text: String, kind: String = "note",
                 link: String = "", now: Date = Date()) -> FDThreadNote? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        lock.lock()
        ensureLocked()
        guard let i = threads.firstIndex(where: { $0.id == id }) else { lock.unlock(); return nil }
        let n = FDThreadNote(id: "tn-" + FDTodoThreads.newID(), at: now, who: who, text: t,
                             link: link, kind: kind)
        threads[i].notes.append(n)
        if threads[i].notes.count > 100 { threads[i].notes = Array(threads[i].notes.suffix(100)) }
        threads[i].updatedAt = now
        saveLocked()
        let out = threads[i].notes.last
        lock.unlock()
        post()
        return out
    }

    func removeNote(id: String, noteID: String) {
        lock.lock()
        ensureLocked()
        if let i = threads.firstIndex(where: { $0.id == id }) {
            threads[i].notes.removeAll { $0.id == noteID }
            threads[i].updatedAt = Date()
            saveLocked()
        }
        lock.unlock()
        post()
    }

    // MARK: 补充说明

    private func refreshSummaryLocked(_ i: Int) {
        guard !threads[i].summaryManual else { return }
        let t = threads[i]
        let n = t.members.count
        if t.isAuto {
            let chat = t.chatName.isEmpty ? (t.members.first?.chat ?? "") : t.chatName
            let where_ = chat.isEmpty ? "" : "「\(chat)」"
            var who: [String] = []
            for m in t.members where !who.contains(m.who) { who.append(m.who) }
            let names = who.prefix(4).joined(separator: "、")
            var s: String
            if n <= 1 {
                s = "来自\(where_)\(names) 的一条消息（\(FDTodoThreads.stamp(t.lastAt))）。"
            } else {
                let first = t.members.map { $0.at }.min() ?? t.lastAt
                s = "来自\(where_)的 \(n) 条消息（\(names)），"
                    + "\(FDTodoThreads.stamp(first)) – \(FDTodoThreads.stamp(t.lastAt))。"
            }
            let words = FDThreadKeys.words(t.keywords, 4)
            if !words.isEmpty { s += "关键词：" + words.joined(separator: "、") + "。" }
            threads[i].summary = s
        } else {
            var srcs: [String] = []
            for m in t.members where !srcs.contains(m.source) { srcs.append(m.source) }
            threads[i].summary = "手动聚合的 \(n) 条待办（\(srcs.joined(separator: "、"))）。"
        }
    }

    /// 太多太久：只留最近动过的
    private func pruneLocked() {
        threads.removeAll { $0.members.isEmpty }
        if threads.count > 300 {
            threads = Array(threads.sorted { $0.updatedAt > $1.updatedAt }.prefix(300))
        }
    }
}

// MARK: - 命令行自检（不联网）

/// 豆包（办公模式）· 2026-12-14：`KuroCat --threads-test`
/// 配合 KUROCAT_LARK_STATE / FILEDROP_STATE 指向临时目录，不碰真实状态。
enum FDTodoThreadsSelfTest {

    static func run() -> Bool {
        var ok = true
        func check(_ c: Bool, _ what: String) {
            print((c ? "PASS  " : "FAIL  ") + what)
            if !c { ok = false }
        }

        let th = FDTodoThreads.shared
        let modelWas = FDThreadNaming.useModel
        FDThreadNaming.useModel = false          // 自检不联网：只用本地起名
        th.resetForTest()
        for f in ["todo-threads.json", "done.jsonl", "todo-flow.json"] {
            try? FileManager.default.removeItem(at: FD.stateFile(f))
        }
        th.resetForTest()

        // 关键词
        let a = FDThreadKeys.tokens("让他们抓紧把PCB改一版")
        check(a["pcb"] == 2.0, "英文词按词取（pcb）")
        check(a["抓紧"] == nil && a["他们"] == nil, "客套 / 泛词不算")
        let m = FDThreadKeys.tokens("SC236的PCB改好了吗")
        check(m["sc236"] == 3.0, "型号分量最重（sc236）")
        check(FDThreadKeys.tokens("收到，谢谢！").isEmpty, "纯应答没有关键词")
        check(FDThreadKeys.sameMatter(a, FDThreadKeys.tokens("@钟创桂 PCB改完发我一下")),
              "同一件事的追问能对上（PCB）")
        check(!FDThreadKeys.sameMatter(FDThreadKeys.tokens("让他们抓紧把SC236的PCB改一版"),
                                       FDThreadKeys.tokens("SC236的emmc走线有问题")),
              "同型号不同问题不并（PCB vs emmc）")
        check(!FDThreadKeys.sameMatter(FDThreadKeys.tokens("低温起振失败，麻烦分析"),
                                       FDThreadKeys.tokens("天线驻波超标")),
              "不相干的不并")
        check(FDThreadKeys.autoTitle("emmc中间走线过去 / 有的地方参考地被隔断了") == "emmc中间走线过去",
              "自动标题取第一句")

        // 自动归类：飞书收进来就归
        FDLarkInbox.wipe()
        let me = "ou_me"
        func msg(_ id: String, _ sender: String, _ text: String, time: String,
                 chat: String = "SC236 研发群", chatID: String = "oc_1",
                 thread: String = "") -> [String: Any] {
            var d: [String: Any] = [
                "message_id": id, "msg_type": "text", "create_time": time, "content": text,
                "chat_name": chat, "chat_id": chatID, "chat_type": "group",
                "sender": ["id": "ou_" + sender, "name": sender, "sender_type": "user"],
                "mentions": [["id": me, "key": "@_user_1", "name": "钟创桂"]],
                "message_app_link": "https://applink.feishu.cn/client/chat/open?openChatId=" + chatID,
            ]
            if !thread.isEmpty { d["thread_id"] = thread }
            return d
        }
        let batch1 = [
            msg("om_1", "古兆强", "@钟创桂 让他们抓紧把PCB改一版", time: "2026-12-11 18:39"),
            msg("om_2", "陈泗园", "@钟创桂 emmc中间走线过去 / 有的地方参考地被隔断了", time: "2026-12-11 18:30"),
            msg("om_3", "古兆强", "@钟创桂 PCB改完发我一下", time: "2026-12-11 18:50"),
            msg("om_4", "张三", "@钟创桂 低温起振失败，麻烦分析一下", time: "2026-12-11 19:10"),
        ]
        let added1 = FDLarkInbox.ingest(at: batch1, dm: [], me: me)
        check(added1.count == 4, "收进 4 条，实际 \(added1.count)")
        check(th.count() == 3, "4 条消息归成 3 条线索（PCB 两条并一起），实际 \(th.count())")
        let pcbKey = FDDone.key(FDLarkInbox.todo(added1[0]))
        let pcb = th.thread(ofKey: pcbKey)
        check(pcb?.members.count == 2, "PCB 线索里有 2 条待办")
        check(pcb?.origin == "auto" && pcb?.isAuto == true, "来源是自动归类")
        check(pcb?.title == "PCB · 改一版", "聚合后按内容重新起名：" + (pcb?.title ?? ""))
        check(pcb?.titleBy == "local" && pcb?.nameSeq == 1, "先落本地名，等模型来润色")
        let emmcThread = th.thread(ofKey: FDDone.key(FDLarkInbox.todo(added1[1])))
        check(emmcThread?.title == "emmc中间走线过去" && emmcThread?.titleBy == "first",
              "只有一条消息的线索还用原文第一句")
        check((pcb?.summary ?? "").contains("2 条消息") && (pcb?.summary ?? "").contains("PCB"),
              "补充说明写了来源与关键词：" + (pcb?.summary ?? ""))
        check(th.badge(forKey: pcbKey) == "线索 · 2 条", "卡片角标：线索 · 2 条")
        check(th.badge(forKey: FDDone.key(FDLarkInbox.todo(added1[1]))) == nil, "单条不成线索，不挂角标")

        // 别的会话 / 超时间窗 / 同一话题
        let batch2 = [
            msg("om_5", "李四", "@钟创桂 PCB改一版的事确认了吗", time: "2026-12-11 19:20", chat: "别的群", chatID: "oc_2"),
            msg("om_6", "王五", "@钟创桂 PCB改版好了", time: "2026-12-20 10:00"),
            msg("om_7", "赵六", "@钟创桂 原理图评审记得参加", time: "2026-12-11 20:00", thread: "omt_x"),
            msg("om_8", "赵六", "@钟创桂 原理图评审改到明天", time: "2026-12-11 20:10", thread: "omt_x"),
        ]
        let added2 = FDLarkInbox.ingest(at: batch2, dm: [], me: me)
        check(th.thread(ofKey: FDDone.key(FDLarkInbox.todo(added2[0])))?.members.count == 1,
              "别的群里的同关键词不并")
        check(th.thread(ofKey: FDDone.key(FDLarkInbox.todo(added2[1])))?.members.count == 1,
              "隔了 9 天的不并")
        check(th.thread(ofKey: FDDone.key(FDLarkInbox.todo(added2[2])))?.members.count == 2,
              "同一个飞书话题的并到一起（文字完全不同也并）")
        check(th.count() == 6, "现在共 6 条线索，实际 \(th.count())")

        // 合并显示
        let allKeys = Set(FDLarkInbox.todos().map { FDDone.key($0) })
        check(FDLarkInbox.items().count == 8 && FDLarkInbox.todos().count == 8 && allKeys.count == 8,
              "8 条消息都在（items \(FDLarkInbox.items().count) / todos \(FDLarkInbox.todos().count) / keys \(allKeys.count)）")
        check(th.hiddenKeys(visible: allKeys).count == 2,
              "合并显示时藏起 2 条非代表（PCB 1 + 话题 1），实际 \(th.hiddenKeys(visible: allKeys).count)；可见 \(allKeys.count)")
        check(th.memberKeys(of: pcb?.id ?? "", visible: allKeys) == [pcbKey, FDDone.key(FDLarkInbox.todo(added1[2]))],
              "代表是第一条，后面的是成员")

        // 手动聚合
        let emmcKey = FDDone.key(FDLarkInbox.todo(added1[1]))
        let lowKey = FDDone.key(FDLarkInbox.todo(added1[3]))
        let merged = th.create(title: "SC236 硬件问题", members: [
            FDThreadMember(item: added1[1]), FDThreadMember(item: added1[3]),
        ])
        check(merged?.origin == "manual" && merged?.members.count == 2, "手动聚合成一条线索（2 条）")
        check(th.thread(ofKey: emmcKey)?.id == merged?.id && th.thread(ofKey: lowKey)?.id == merged?.id,
              "两条都归到新线索里")
        check(th.count() == 5, "原来的两条线索空了就删掉，实际 \(th.count())")
        check((merged?.summary ?? "").contains("手动聚合"), "手动线索的说明：" + (merged?.summary ?? ""))
        check(th.hiddenKeys(visible: allKeys).count == 3,
              "手动线索里的第二条也藏起来，实际 \(th.hiddenKeys(visible: allKeys).count)")

        // 手动线索不会被自动归类塞东西
        let batch3 = [msg("om_9", "陈泗园", "@钟创桂 emmc走线的问题还要改", time: "2026-12-11 21:00")]
        let added3 = FDLarkInbox.ingest(at: batch3, dm: [], me: me)
        check(th.thread(ofKey: FDDone.key(FDLarkInbox.todo(added3[0])))?.origin == "auto",
              "新消息不往手动线索里塞，自己开一条")

        // 备注 / 改说明 / 拆出 / 拆散
        let mid = merged?.id ?? ""
        let note = th.addNote(id: mid, who: "我", text: "客户周一要结论")
        check(note != nil && th.thread(id: mid)?.notes.count == 2, "补一句备注（1 条系统 + 1 条手动）")
        th.setSummary(id: mid, summary: "硬件两处改动，周一前给结论")
        check(th.thread(id: mid)?.summary == "硬件两处改动，周一前给结论", "手动改说明")
        th.remove(key: lowKey)
        check(th.thread(id: mid)?.members.count == 1, "拆出一条 → 线索剩 1 条")
        check(th.thread(id: mid)?.summary == "硬件两处改动，周一前给结论", "手动改过的说明不会被自动覆盖")
        check(th.badge(forKey: emmcKey) == nil, "只剩一条就不挂角标了")
        th.merge([FDThreadMember(item: added1[3])], into: mid)
        check(th.thread(id: mid)?.members.count == 2, "又并回来 → 2 条")
        th.dissolve(id: mid)
        check(th.thread(ofKey: emmcKey) == nil && th.thread(ofKey: lowKey) == nil, "拆散：待办还在，只是不再归一起")
        check(th.count() == 5, "拆散后剩 5 条线索，实际 \(th.count())")

        // 持久化
        th.resetForTest()
        check(th.count() == 5, "重读文件后还是 5 条")

        // 补归：以前收进来、没归过类的
        th.resetForTest()
        try? FileManager.default.removeItem(at: FDTodoThreads.file)
        th.resetForTest()
        let (j, c) = th.backfill(items: FDLarkInbox.items())
        check(j == 3 && c == 6, "补归：9 条消息归成 6 条线索，实际 并 \(j) / 新 \(c)")
        check(th.thread(ofKey: pcbKey)?.members.count == 2, "补归后 PCB 还是两条一起")

        // 同一个人连着发的一串消息（豆包（办公模式）· 2026-12-14）
        th.resetForTest()
        try? FileManager.default.removeItem(at: FDTodoThreads.file)
        th.resetForTest()
        FDLarkInbox.wipe()
        func dm(_ id: String, _ sender: String, _ text: String, time: String,
                chatID: String = "oc_d1") -> [String: Any] {
            [
                "message_id": id, "msg_type": "text", "create_time": time, "content": text,
                "chat_name": "钟创桂和\(sender)的会话", "chat_id": chatID, "chat_type": "p2p",
                "sender": ["id": "ou_" + sender, "name": sender, "sender_type": "user"],
                "chat_partner": ["open_id": "ou_" + sender, "name": sender],
                "message_app_link": "https://applink.feishu.cn/client/chat/open?openChatId=" + chatID,
            ]
        }
        let s1 = FDLarkInbox.ingest(at: [
            msg("om_b1", "朱彤彤", "@钟创桂 设备打不开", time: "2026-12-14 11:35", chat: "SC236 群", chatID: "oc_a"),
            msg("om_b2", "朱彤彤", "@钟创桂 进 adb 看下 vendor/etc", time: "2026-12-14 11:36", chat: "SC236 群", chatID: "oc_a"),
            msg("om_b3", "朱彤彤", "@钟创桂 再抓一份开机日志", time: "2026-12-14 11:42", chat: "SC236 群", chatID: "oc_a"),
        ], dm: [], me: me)
        check(s1.count == 3 && th.count() == 1,
              "同一个人 7 分钟内连发 3 条（关键词对不上）也归一条，实际 \(th.count())")
        let s2 = FDLarkInbox.ingest(at: [
            msg("om_b4", "马兴", "@钟创桂 原理图评审记得参加", time: "2026-12-14 11:45", chat: "SC236 群", chatID: "oc_a"),
        ], dm: [], me: me)
        check(th.count() == 2 && th.thread(ofKey: FDDone.key(FDLarkInbox.todo(s2[0])))?.members.count == 1,
              "群里换个人说别的事，不并（实际 \(th.count()) 条线索）")
        let s3 = FDLarkInbox.ingest(at: [
            msg("om_b5", "朱彤彤", "@钟创桂 客户那边催了", time: "2026-12-14 12:27", chat: "SC236 群", chatID: "oc_a"),
        ], dm: [], me: me)
        check(th.count() == 3 && th.thread(ofKey: FDDone.key(FDLarkInbox.todo(s3[0])))?.members.count == 1,
              "群里隔了 45 分钟的另一个人话题，不并（实际 \(th.count()) 条线索）")
        let s4 = FDLarkInbox.ingest(at: [
            msg("om_b6", "朱彤彤", "@钟创桂 供应商也在看", time: "2026-12-14 11:38", chat: "SC236 群", chatID: ""),
        ], dm: [], me: me)
        check(th.count() == 3 && th.thread(ofKey: FDDone.key(FDLarkInbox.todo(s4[0])))?.members.count == 4,
              "老条目（没有会话 id）按会话名对号，也能并进同一条")
        let d1 = FDLarkInbox.ingest(at: [], dm: [
            dm("om_d1", "樊航", "这个问题你在跟进吧", time: "2026-12-14 12:00"),
            dm("om_d2", "樊航", "我们得提供建议啊", time: "2026-12-14 12:45"),
        ], me: me)
        check(d1.count == 2 && th.thread(ofKey: FDDone.key(FDLarkInbox.todo(d1[0])))?.members.count == 2,
              "私聊里同一个人隔 45 分钟的两条也并")
        let d2 = FDLarkInbox.ingest(at: [], dm: [
            dm("om_d3", "樊航", "下午的会议改到三点", time: "2026-12-14 14:00"),
            dm("om_d4", "樊航", "评审纪要发我一份", time: "2026-12-14 15:30"),
        ], me: me)
        check(th.thread(ofKey: FDDone.key(FDLarkInbox.todo(d2[0])))?.members.count == 1
              && th.thread(ofKey: FDDone.key(FDLarkInbox.todo(d2[1])))?.members.count == 1,
              "私聊里隔了 90 分钟的两条不并")

        // 起名（豆包（办公模式）· 2026-12-14）：每次聚合都按内容重新起
        check(FDThreadNaming.phrases("让他们抓紧把PCB改一版") == ["抓紧把", "改一版"],
              "切出中文片段并剥掉句首客套话")
        check(FDThreadNaming.phrases("设备打不开") == ["设备打不开"], "否定词不会被剥掉")
        let burst = th.thread(ofKey: FDDone.key(FDLarkInbox.todo(s1[0])))
        check(burst?.title == "抓一份开机日志", "连发归到一起后按内容起名：" + (burst?.title ?? ""))
        check(FDThreadNaming.clean("「SC236 NFC 偶发失败」") == "SC236 NFC 偶发失败", "清洗：去引号")
        check(FDThreadNaming.clean("名字：抓开机日志。") == "抓开机日志", "清洗：去前缀和句号")
        check(FDThreadNaming.clean("1. 设备打不开\n2. 抓日志") == "设备打不开", "清洗：只取第一行、去编号")
        check(FDThreadNaming.clean("抱歉，我无法完成") == nil && FDThreadNaming.clean("待办") == nil
              && FDThreadNaming.clean("") == nil, "清洗：不像名字的作废")
        check(FDThreadNaming.clean("SC236 无法开机") == "SC236 无法开机", "清洗：带「无法」的正经名字保留")
        check(FDThreadNaming.clean("光感sensor日志抓取与QXDM确认中") == "光感sensor日志抓取",
              "清洗：太长的名字断在虚词处，不把词劈开")

        // 手动改过的标题，下次聚合还是会被重新起（旧名记进备注）
        let bid = burst?.id ?? ""
        let seq0 = th.thread(id: bid)?.nameSeq ?? 0
        th.rename(id: bid, title: "设备打不开")
        check(th.thread(id: bid)?.titleBy == "manual" && th.thread(id: bid)?.titleManual == true, "手动改标题")
        let extra = FDLarkInbox.ingest(at: [], dm: [
            dm("om_d5", "樊航", "下午的会议改到三点半", time: "2026-12-14 15:40"),
        ], me: me)
        th.merge([FDThreadMember(item: extra[0])], into: bid)
        let after = th.thread(id: bid)
        check(after?.members.count == 5, "并进第 5 条，实际 \(after?.members.count ?? 0)")
        check(after?.title == FDThreadNaming.local(after?.members ?? []) && after?.title != "设备打不开",
              "聚合后重新起名：" + (after?.title ?? ""))
        check(after?.titleManual == false && after?.titleBy == "local", "手动标题被重新起掉")
        check((after?.notes ?? []).contains { $0.text.contains("原标题「设备打不开」") }, "旧标题记进备注")
        check(after?.nameSeq == seq0 + 2, "聚合次数对得上（手动改 1 + 并入 1）")
        check(after?.origin == "manual", "手动并过的线索不再被自动归类塞东西")

        // 模型起的名字回来：期间没再动过才采用
        let seqNow = th.thread(id: bid)?.nameSeq ?? 0
        th.applyModelName(id: bid, seq: seqNow, name: "SC236 设备打不开抓日志")
        check(th.thread(id: bid)?.title == "SC236 设备打不开抓日志" && th.thread(id: bid)?.titleBy == "ai",
              "模型起的名字替换本地名")
        th.applyModelName(id: bid, seq: seqNow - 1, name: "过期的名字")
        check(th.thread(id: bid)?.title == "SC236 设备打不开抓日志", "对不上号的模型名不采用")
        th.rename(id: bid, title: "我自己起的")
        th.applyModelName(id: bid, seq: th.thread(id: bid)?.nameSeq ?? 0, name: "模型又来了")
        check(th.thread(id: bid)?.title == "我自己起的", "手动改过的标题不会被模型覆盖")
        th.resetForTest()
        check(th.thread(id: bid)?.titleBy == "manual", "新字段写进文件并能读回来")

        // 老文件（没有新字段）照读
        let oldJSON = """
        {"id":"th-old","title":"老线索","origin":"auto","chatName":"某群","members":[{"key":"k1","text":"PCB 改一版","source":"群@","title":"某群 · 人","link":"","at":"2026-12-11T10:00:00Z","msgID":""}],"createdAt":"2026-12-11T10:00:00Z","updatedAt":"2026-12-11T10:00:00Z","lastAt":"2026-12-11T10:00:00Z"}
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let t = try? dec.decode(FDThread.self, from: Data(oldJSON.utf8)) {
            check(t.titleBy == "first" && t.nameSeq == 0 && !t.titleManual && t.members.count == 1,
                  "老文件没有新字段也能读")
        } else {
            check(false, "老文件解码失败")
        }

        FDThreadNaming.useModel = modelWas
        print(ok ? "线索自检通过" : "线索自检有失败项")
        return ok
    }
}
