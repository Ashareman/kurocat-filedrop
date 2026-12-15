//
//  FDKeyPerson.swift
//  KuroCat
//
//  每条待办的「关键角色」：除了我之外，这件事最该找谁。
//
//  · 飞书收进来的（群 @我 / 私聊）：就是和我交流的那个人 —— 发送人；那条要是我自己发的，私聊里就是对方
//    拿到 open_id 再查一次飞书通讯录，把能读到的信息（职务 / 城市 / 工位 / 邮箱）补上
//  · 剪藏出来的：代码判不出来，交给模型抽（设置里登记的 AI 技能 todo.keyperson），答不上来就留空
//  · 手动改过：记成一条纠正，技能会照着改
//
//  只用 Foundation；状态在 ~/.filedrop/key-person.json，不依赖 macOS 专有机制
//  （Windows 客户端可照搬同一份 JSON 口径）。
//
//  豆包（办公模式）· 2026-12-14 新增
//

import Foundation

enum FDKeyPerson {

    struct Person: Codable {
        var name: String        // 空 = 查过了，没有关键角色
        var by: String          // lark | ai | manual
        var detail: String?     // 飞书通讯录补到的信息
        var openID: String?
        var at: String
    }

    private struct Contact: Codable {
        var detail: String
        var at: String
    }

    private struct Store: Codable {
        var people: [String: Person] = [:]
        var contacts: [String: Contact] = [:]
    }

    static let changed = Notification.Name("FDKeyPersonChanged")
    static var file: URL { FD.stateFile("key-person.json") }

    /// 自检注入：模型与通讯录
    static let defaultAsk: (String, TimeInterval) -> String? = { p, t in FDLLM.ask(p, timeout: t) }
    static let defaultModelReady: () -> Bool = { FDLLM.available }
    static let defaultContact: (String) -> [String: Any]? = { openID in
        let r = FDLark.run(["api", "GET", "/open-apis/contact/v3/users/\(openID)"], timeout: 25)
        guard r.ok, let u = r.data["user"] as? [String: Any] else { return nil }
        return u
    }
    static var ask = defaultAsk
    static var modelReady = defaultModelReady
    static var contact = defaultContact

    private static let lock = NSLock()
    private static var store: Store?
    private static var loadedPath = ""

    private struct Job {
        let key: String
        let todo: FDTodo
        let refresh: Bool
    }
    private static var jobs: [Job] = []
    private static var running = 0
    private static var downUntil = Date.distantPast
    private static let maxRunning = 2
    private static let queue = DispatchQueue(label: "kurocat.keyperson", qos: .utility)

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

    private static func post() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// 丢掉内存里的缓存重新读文件（自检换文件时用）
    static func reload() {
        lock.lock(); store = nil; loadedPath = ""; jobs = []; inboxCache = nil; lock.unlock()
    }

    /// 自检收尾：连退避也清掉
    static func resetForTest() {
        lock.lock(); store = nil; loadedPath = ""; jobs = []; inboxCache = nil
        downUntil = Date.distantPast
        lock.unlock()
    }

    // MARK: - 读

    /// 收件箱里每条消息的关键角色（只读一遍飞书状态文件，2 秒内复用）
    private static var inboxCache: (at: Date, map: [String: (name: String, openID: String?)])?

    private static func inboxMap() -> [String: (name: String, openID: String?)] {
        lock.lock()
        if let c = inboxCache, Date().timeIntervalSince(c.at) < 2 {
            lock.unlock()
            return c.map
        }
        lock.unlock()
        let me = FDLarkAccount.me()
        var map: [String: (name: String, openID: String?)] = [:]
        for it in FDLarkInbox.items() {
            let k = FDDone.key(FDLarkInbox.todo(it))
            guard map[k] == nil else { continue }
            let mine = (!me.openID.isEmpty && it.senderID == me.openID) || (!me.name.isEmpty && it.from == me.name)
            if mine {
                // 我自己发的：私聊里关键的是对方
                if it.kind == "dm", !it.chat.isEmpty, it.chat != me.name { map[k] = (it.chat, nil) }
            } else if !it.from.isEmpty {
                map[k] = (it.from, it.senderID.isEmpty ? nil : it.senderID)
            }
        }
        lock.lock()
        inboxCache = (Date(), map)
        lock.unlock()
        return map
    }

    /// 这条待办在本地就能定出来的关键角色（飞书来源）；剪藏的返回 nil
    static func local(_ t: FDTodo) -> (name: String, openID: String?)? {
        guard FDLarkInbox.isInbox(t) else { return nil }
        return inboxMap()[FDDone.key(t)]
    }

    private static func cached(_ key: String) -> Person? {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return store?.people[key]
    }

    private static func contactDetail(_ openID: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        guard let d = store?.contacts[openID]?.detail, !d.isEmpty else { return nil }
        return d
    }

    private static func contactTried(_ openID: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        ensureLocked()
        return store?.contacts[openID] != nil
    }

    /// 界面上读：已有的直接给；还没有但飞书来源能定出来的，先临时算一个（不落盘）
    static func person(for t: FDTodo) -> Person? {
        if let p = cached(FDDone.key(t)) { return p }
        if let l = local(t) {
            return Person(name: l.name, by: "lark", detail: l.openID.flatMap { contactDetail($0) },
                          openID: l.openID, at: "")
        }
        return nil
    }

    /// 卡片 / 列表行上的短标签
    static func label(_ p: Person?) -> String? {
        guard let p, !p.name.isEmpty else { return nil }
        return "👤 " + p.name
    }

    static func byLabel(_ by: String) -> String {
        switch by {
        case "lark": return "飞书联系人"
        case "ai": return "AI 识别"
        case "manual": return "手动"
        default: return by
        }
    }

    // MARK: - 写

    /// 手动指定（空串 = 取消）
    static func setManual(_ name: String, for t: FDTodo) {
        let k = FDDone.key(t)
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        ensureLocked()
        let old = store?.people[k]
        store?.people[k] = Person(name: n, by: "manual", detail: old?.detail, openID: old?.openID, at: now())
        saveLocked()
        lock.unlock()
        if let old, old.by == "ai", old.name != n {
            FDAISkills.noteCorrection(FDAISkillID.todoKeyPerson, input: t.text,
                                      ai: old.name.isEmpty ? "无" : old.name, user: n.isEmpty ? "无" : n)
        }
        post()
    }

    /// 豆包（办公模式）· 2026-12-15：改标题 —— 关键角色跟着新主键走
    static func rekey(from old: String, to new: String) {
        guard old != new else { return }
        lock.lock()
        ensureLocked()
        var hit = false
        if let p = store?.people[old] {
            store?.people.removeValue(forKey: old)
            store?.people[new] = p
            hit = true
        }
        inboxCache = nil
        if hit { saveLocked() }
        lock.unlock()
        if hit { post() }
    }

    /// 后台补一条待办的关键角色：已有的不重复问；refresh = 重新查一遍
    static func request(_ t: FDTodo, refresh: Bool = false) {
        let k = FDDone.key(t)
        if let cur = cached(k), !refresh {
            if cur.by == "lark", let id = cur.openID, contactDetail(id) == nil, !contactTried(id) {
                enrich(id)
            }
            return
        }
        // 豆包（办公模式）· 2026-12-14：本地认不出来、模型又没配好的，不排队（省得每次刷新都白跑一遍）
        if !refresh, local(t) == nil, !modelReady() { return }
        lock.lock()
        jobs.removeAll { $0.key == k }
        jobs.append(Job(key: k, todo: t, refresh: refresh))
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
        let id = FDAISkillID.todoKeyPerson
        if let l = local(j.todo) {
            lock.lock()
            ensureLocked()
            let cur = store?.people[j.key]
            // 手动填过的不覆盖
            if !(cur?.by == "manual" && !j.refresh) {
                var detail: String?
                if let oid = l.openID, let d = store?.contacts[oid]?.detail, !d.isEmpty { detail = d }
                store?.people[j.key] = Person(name: l.name, by: "lark", detail: detail,
                                              openID: l.openID, at: now())
                saveLocked()
            }
            lock.unlock()
            post()
            if let oid = l.openID, !contactTried(oid) { enrich(oid) }
            return
        }

        // 剪藏的：让模型抽
        lock.lock()
        let down = Date() < downUntil
        lock.unlock()
        guard !down, modelReady() else { return }
        guard let raw = ask(prompt(j.todo), 14) else {
            backoff()
            FDAISkills.noteCall(id, ok: false)
            return
        }
        guard let name = clean(raw) else {
            backoff()
            FDAISkills.noteCall(id, ok: false)
            FDAISkills.noteFailure(id, input: j.todo.text, output: raw, why: "输出不是人名，也不是「无」")
            return
        }
        FDAISkills.noteCall(id, ok: true)
        lock.lock()
        ensureLocked()
        let cur = store?.people[j.key]
        let manual = (cur?.by == "manual" && !j.refresh) ? cur : nil
        if let manual {
            // 你手填的为准；模型答得不一样就记一条纠正，技能下次照着改
            if manual.name != name {
                FDAISkills.noteCorrection(id, input: j.todo.text, ai: name.isEmpty ? "无" : name,
                                          user: manual.name.isEmpty ? "无" : manual.name)
            }
        } else {
            store?.people[j.key] = Person(name: name, by: "ai", detail: nil, openID: nil, at: now())
            saveLocked()
        }
        lock.unlock()
        post()
    }

    /// 查一次飞书通讯录，把能读到的信息补到这个人身上（读不到也记一笔，不再反复查；force = 你点名再查）
    static func enrich(_ openID: String, force: Bool = false) {
        if !force, contactTried(openID) { return }
        queue.async {
            let u = contact(openID)
            let d = u.map { detail(from: $0) } ?? ""
            lock.lock()
            ensureLocked()
            store?.contacts[openID] = Contact(detail: d, at: now())
            if let people = store?.people {
                for (k, var p) in people where p.openID == openID {
                    p.detail = d.isEmpty ? nil : d
                    store?.people[k] = p
                }
            }
            saveLocked()
            lock.unlock()
            post()
        }
    }

    /// 通讯录能读到的信息拼成一行
    static func detail(from u: [String: Any]) -> String {
        var parts: [String] = []
        for k in ["job_title", "city", "work_station", "email"] {
            if let v = FDLark.str(u[k]), !v.isEmpty, !parts.contains(v) { parts.append(v) }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 模型

    static func prompt(_ t: FDTodo) -> String {
        let from = FDLarkInbox.isInbox(t) ? "飞书" : "剪藏"
        let where_ = t.noteTitle.isEmpty ? "" : "（\(t.noteTitle)）"
        return """
        你是待办整理助手。下面是一条待办，请找出这条待办里「除了我之外」最关键的人。

        操作规范（必须遵守）：
        \(FDAISkills.block(FDAISkillID.todoKeyPerson))

        待办：\(t.text)
        来源：\(from)\(where_)

        名字：
        """
    }

    /// 模型输出 → 人名。nil = 答得不能用；"" = 明确没有关键角色
    static func clean(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let nl = t.firstIndex(of: "\n") { t = String(t[..<nl]) }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["关键角色：", "关键角色:", "名字：", "名字:", "人：", "人:", "答：", "答:"] where t.hasPrefix(p) {
            t = String(t.dropFirst(p.count))
        }
        if let r = t.range(of: "^[0-9]{1,2}[.、)）]\\s*", options: .regularExpression) {
            t = String(t[r.upperBound...])
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "「」『』“”\"'《》【】()（）[]<> \t"))
        while let l = t.last, "。.！!？?：:，,、；;…~".contains(l) { t = String(t.dropLast()) }
        t = t.trimmingCharacters(in: .whitespaces)
        for none in ["无", "没有", "没有关键角色", "无关键角色", "未识别", "不知道", "不清楚", "空",
                     "none", "None", "N/A", "null"] where t == none {
            return ""
        }
        for r in ["抱歉", "对不起", "我无法", "无法确定", "无法判断", "我不知道", "请提供", "需要更多",
                  "作为AI", "作为一个"] where t.contains(r) {
            return nil
        }
        for me in ["我", "本人", "自己", "我自己"] where t == me { return "" }
        guard t.count >= 2, t.count <= 24 else { return nil }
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

// MARK: - 命令行自检（--keyperson-test）

enum FDKeyPersonSelfTest {
    static func run() -> Bool {
        var ok = true
        func check(_ c: Bool, _ what: String) {
            print((c ? "PASS  " : "FAIL  ") + what)
            if !c { ok = false }
        }
        try? FileManager.default.removeItem(at: FDKeyPerson.file)
        FDKeyPerson.resetForTest()
        FDKeyPerson.ask = { _, _ in "张工" }
        FDKeyPerson.modelReady = { true }
        FDKeyPerson.contact = { id in
            id == "ou_g" ? ["job_title": "硬件工程师", "city": "深圳", "email": "gu@example.com"] : nil
        }
        FDLark.setSection("identity", ["name": "钟创桂 Horace zhong", "open_id": "ou_me"])
        defer {
            FDKeyPerson.ask = FDKeyPerson.defaultAsk
            FDKeyPerson.modelReady = FDKeyPerson.defaultModelReady
            FDKeyPerson.contact = FDKeyPerson.defaultContact
        }
        func clip(_ text: String) -> FDTodo {
            FDTodo(text: text, noteRel: "", noteTitle: "剪藏待办", modified: Date())
        }

        // 模型输出清洗
        check(FDKeyPerson.clean("张工") == "张工", "直接答名字：照收")
        check(FDKeyPerson.clean("关键角色：李雷。") == "李雷", "带前缀和句号：剥掉")
        check(FDKeyPerson.clean("1. 王五") == "王五", "带序号：剥掉")
        check(FDKeyPerson.clean("无") == "" && FDKeyPerson.clean("没有关键角色") == "", "答「无」：记成没有")
        check(FDKeyPerson.clean("我") == "", "答「我」：记成没有")
        check(FDKeyPerson.clean("抱歉，我无法确定") == nil, "模型答不上来：不能用")
        check(FDKeyPerson.clean("") == nil, "空回答：不能用")
        check(FDKeyPerson.clean(String(repeating: "长", count: 30)) == nil, "超长回答：不能用")

        let c1 = clip("找张工确认 PCB 改版时间")
        let c2 = clip("整理本周客户反馈")
        check(FDKeyPerson.person(for: c1) == nil, "剪藏的待办：还没有关键角色")
        check(FDKeyPerson.prompt(c1).contains(c1.text) && FDKeyPerson.prompt(c1).contains("除了我"),
              "提问里带着待办和技能规范")

        // 剪藏的：模型抽
        FDKeyPerson.request(c1)
        check(FDKeyPerson.waitIdle(5), "后台识别跑完")
        check(FDKeyPerson.person(for: c1)?.name == "张工" && FDKeyPerson.person(for: c1)?.by == "ai",
              "剪藏的待办：模型抽出关键角色")
        check(FDKeyPerson.label(FDKeyPerson.person(for: c1)) == "👤 张工", "卡片标签：👤 张工")
        check(FileManager.default.fileExists(atPath: FDKeyPerson.file.path), "结果写进 key-person.json")

        // 手动纠正
        FDKeyPerson.setManual("李工", for: c1)
        check(FDKeyPerson.person(for: c1)?.name == "李工" && FDKeyPerson.person(for: c1)?.by == "manual",
              "手动指定：盖过模型的")
        FDKeyPerson.ask = { _, _ in "赵工" }
        FDKeyPerson.request(c1)
        _ = FDKeyPerson.waitIdle(5)
        check(FDKeyPerson.person(for: c1)?.name == "李工", "再识别一次：手填的不被覆盖")

        // 模型答「无」
        FDKeyPerson.ask = { _, _ in "无" }
        FDKeyPerson.request(c2)
        _ = FDKeyPerson.waitIdle(5)
        check(FDKeyPerson.person(for: c2)?.name == "" && FDKeyPerson.label(FDKeyPerson.person(for: c2)) == nil,
              "模型答「无」：记成没有，标签不显示")

        // 飞书来源：群里 @我 的，关键角色就是发消息的人
        FDLarkInbox.wipe()
        let mine = ["id": "ou_me", "key": "@_user_1", "name": "钟创桂 Horace zhong"]
        let m: [String: Any] = [
            "message_id": "om_k1", "msg_type": "text", "create_time": "2026-12-14 18:39",
            "deleted": false, "content": "@钟创桂 Horace zhong 让他们抓紧把PCB改一版",
            "chat_name": "SC236 研发群", "chat_type": "group",
            "sender": ["id": "ou_g", "name": "古兆强", "sender_type": "user"],
            "message_app_link": "https://applink.feishu.cn/client/chat/open?openChatId=oc_x",
            "mentions": [mine]
        ]
        let added = FDLarkInbox.ingest(at: [m], dm: [], me: "ou_me", now: Date())
        FDKeyPerson.reload()
        check(added.count == 1, "收进 1 条飞书消息")
        if let a = FDLarkInbox.todos().first(where: { $0.text.contains("PCB") }) {
            check(FDKeyPerson.person(for: a)?.name == "古兆强" && FDKeyPerson.person(for: a)?.by == "lark",
                  "群里 @我 的：关键角色是发消息的人")
            FDKeyPerson.request(a)
            _ = FDKeyPerson.waitIdle(5)
            var detail = ""
            let end = Date().addingTimeInterval(4)
            while Date() < end {
                detail = FDKeyPerson.person(for: a)?.detail ?? ""
                if !detail.isEmpty { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
            check(detail.contains("硬件工程师") && detail.contains("深圳"),
                  "查通讯录补上职务 / 城市：「\(detail)」")
        } else {
            check(false, "找得到群里 @我 的那条")
        }

        // 模型答不上来：不落盘
        FDKeyPerson.ask = { _, _ in "抱歉，我无法确定" }
        let c3 = clip("看下这条")
        FDKeyPerson.request(c3)
        _ = FDKeyPerson.waitIdle(5)
        check(FDKeyPerson.person(for: c3) == nil, "模型答不上来：不记，等下次")

        FDKeyPerson.resetForTest()
        return ok
    }
}
