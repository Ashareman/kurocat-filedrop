//
//  FDLarkAbsorb.swift
//  知识库主动吸收飞书消息 + 定期反哺 FAQ。
//
//  吸收：定时扫一遍所在飞书群的新消息，筛掉闲聊，挑出值得沉淀的，放进候选列表；
//        确认后写进知识库 00_收件箱/飞书吸收-<日期>.md。
//  反哺：把「问题排查」笔记和收进来的内容整理成问答，生成飞书云文档，每周一期。
//
//  豆包（办公模式）· 2026-12-10 新增
//

import Foundation

// MARK: - 吸收

enum FDLarkAbsorb {

    struct Item {
        var id = ""
        var chat = ""
        var chatID = ""
        var sender = ""
        var time = ""
        var link = ""
        var text = ""
        var title = ""
        var summary = ""
        var kind = ""
        var by = ""                   // llm | rule：这条是模型挑的，还是规则兜底挑的
        var status = "pending"        // pending | accepted | ignored
        var notePath = ""
        var addedAt = ""

        init() {}

        init(dict: [String: Any]) {
            id = FDLark.str(dict["id"]) ?? ""
            chat = FDLark.str(dict["chat"]) ?? ""
            chatID = FDLark.str(dict["chat_id"]) ?? ""
            sender = FDLark.str(dict["sender"]) ?? ""
            time = FDLark.str(dict["time"]) ?? ""
            link = FDLark.str(dict["link"]) ?? ""
            text = FDLark.str(dict["text"]) ?? ""
            title = FDLark.str(dict["title"]) ?? ""
            summary = FDLark.str(dict["summary"]) ?? ""
            kind = FDLark.str(dict["kind"]) ?? ""
            by = FDLark.str(dict["by"]) ?? ""
            status = FDLark.str(dict["status"]) ?? "pending"
            notePath = FDLark.str(dict["note_path"]) ?? ""
            addedAt = FDLark.str(dict["added_at"]) ?? ""
        }

        var dict: [String: Any] {
            ["id": id, "chat": chat, "chat_id": chatID, "sender": sender, "time": time,
             "link": link, "text": text, "title": title, "summary": summary, "kind": kind, "by": by,
             "status": status, "note_path": notePath, "added_at": addedAt]
        }
    }

    struct ScanResult {
        var ok = false
        var message = ""
        var added = 0
        var scanned = 0
        var chats = 0
    }

    /// 候选列表；`KUROCAT_LARK_ABSORB` 只给测试用
    static var file: URL {
        if let p = ProcessInfo.processInfo.environment["KUROCAT_LARK_ABSORB"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FD.state.appendingPathComponent("lark-absorb.json")
    }

    static func load() -> [Item] {
        guard let d = try? Data(contentsOf: file),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let arr = o["items"] as? [[String: Any]] else { return [] }
        return arr.map { Item(dict: $0) }
    }

    static func save(_ items: [Item]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let o: [String: Any] = ["items": items.map { $0.dict }]
        if let d = try? JSONSerialization.data(withJSONObject: o,
                                              options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: file, options: .atomic)
        }
    }

    static func pending() -> [Item] { load().filter { $0.status == "pending" } }

    // MARK: 配置

    private static var sec: [String: Any] { FDLark.section("absorb") }

    /// 自动扫描间隔（分钟）；0 = 关
    static var autoMinutes: Int {
        get { (sec["minutes"] as? Int) ?? 60 }
        set { FDLark.updateState { $0["absorb"] = FDLark.section("absorb").merging(["minutes": newValue]) { _, b in b } } }
    }

    static var lastRun: String { (sec["last_run"] as? String) ?? "" }

    /// 只扫选中的群；空 = 全部群
    static var selectedChats: [String] { (sec["chat_ids"] as? [String]) ?? [] }

    static func setSelectedChats(_ ids: [String]) {
        FDLark.updateState { $0["absorb"] = FDLark.section("absorb").merging(["chat_ids": ids]) { _, b in b } }
    }

    // MARK: 扫描

    static let signals = ["怎么", "如何", "为什么", "原因", "解决", "方案", "结论", "确认", "流程",
                          "步骤", "注意", "经验", "建议", "需要", "资料", "文档", "规范", "接口",
                          "版本", "报错", "失败", "异常", "定位", "排查", "测试", "认证", "客户",
                          "项目", "上线", "发布", "交付", "培训", "决定", "同步", "更新", "问题",
                          "方法", "原理", "差异", "对比", "选型", "风险"]

    private static let chatter = ["收到", "谢谢", "好的", "好", "ok", "OK", "辛苦了", "辛苦", "哈哈",
                                  "赞", "明白", "了解", "已发", "已确认", "在的", "可以", "没问题",
                                  "收到谢谢", "谢谢老板", "收到谢谢老板", "辛苦了谢谢", "图片"]

    static func score(_ text: String) -> Int {
        var n = 0
        for k in signals where text.contains(k) { n += 1 }
        if text.contains("？") || text.contains("?") { n += 2 }
        if text.count >= 60 { n += 1 }
        return n
    }

    private static func isChatter(_ text: String) -> Bool {
        let core = text.components(separatedBy: CharacterSet(charactersIn: " ，。！!？?、,.~～…—-"))
            .joined().lowercased()
        return chatter.contains(core)
    }

    static func scan(completion: @escaping (ScanResult) -> Void) {
        FDLark.queue.async {
            let res = scanNow()
            DispatchQueue.main.async { completion(res) }
        }
    }

    /// 同步版（后台队列与命令行用）
    static func scanNow() -> ScanResult {
        var res = ScanResult()
        guard FDLarkAccount.me().isLoggedIn else {
            res.message = "先登录飞书"
            return res
        }
        guard FDLark.cliInstalled else {
            res.message = "找不到 lark-cli"
            return res
        }
        var s = sec
        let selected = (s["chat_ids"] as? [String]) ?? []
        var chats = FDLark.chats()
        if !selected.isEmpty { chats = chats.filter { selected.contains($0.id) } }
        res.chats = chats.count
        let since = (s["since"] as? String)
            ?? ISO8601DateFormatter().string(from: Date().addingTimeInterval(-24 * 3600))

        var seen = Set(load().map { $0.id })
        var raw: [(chat: String, chatID: String, msg: [String: Any], text: String, score: Int)] = []
        for c in chats.prefix(25) {
            for m in FDLark.messages(chatID: c.id, since: since, pages: 2, pageSize: 50) {
                res.scanned += 1
                if (m["sender"] as? [String: Any])?["is_agent"] as? Bool == true { continue }
                let text = FDLark.cleanMessage(m["content"])
                guard text.count >= 12, text.count <= 600, !isChatter(text) else { continue }
                let id = FDLark.str(m["message_id"]) ?? FDLark.str(m["message_app_link"]) ?? ""
                guard !id.isEmpty, !seen.contains(id) else { continue }
                let sc = score(text)
                guard sc > 0 else { continue }
                seen.insert(id)
                raw.append((c.name, c.id, m, text, sc))
            }
        }
        raw.sort { (FDLark.str($0.msg["create_time"]) ?? "") > (FDLark.str($1.msg["create_time"]) ?? "") }
        let cand = Array(raw.prefix(40))
        let llm = llmPick(cand)
        let picks = llm ?? rulePick(cand)
        let by = llm != nil ? "llm" : "rule"

        var items = load()
        let now = FDLark.isoNow()
        for p in picks {
            guard p.i >= 0, p.i < cand.count else { continue }
            let c = cand[p.i]
            var it = Item()
            it.id = FDLark.str(c.msg["message_id"]) ?? FDLark.str(c.msg["message_app_link"]) ?? ""
            it.chat = c.chat
            it.chatID = c.chatID
            it.sender = FDLark.senderName(c.msg)
            it.time = FDLark.str(c.msg["create_time"]) ?? ""
            it.link = FDLark.str(c.msg["message_app_link"]) ?? ""
            it.text = c.text
            it.title = p.title
            it.summary = p.summary
            it.kind = p.kind
            it.by = by
            it.addedAt = now
            guard !it.id.isEmpty else { continue }
            items.append(it)
        }
        save(items)
        s["since"] = ISO8601DateFormatter().string(from: Date())
        s["last_run"] = now
        FDLark.setSection("absorb", s)

        res.added = picks.count
        res.ok = true
        res.message = "扫了 \(res.chats) 个群 \(res.scanned) 条消息，新发现 \(res.added) 条值得收的"
        FD.log("飞书吸收：\(res.message)")
        return res
    }

    /// 到点了就扫一次
    static func autoScanIfDue() {
        let m = autoMinutes
        guard m > 0, FDLarkAccount.me().isLoggedIn else { return }
        let last = ISO8601DateFormatter().date(from: lastRun) ?? .distantPast
        guard Date().timeIntervalSince(last) >= Double(m) * 60 else { return }
        scan { _ in }
    }

    private struct Pick {
        var i = 0
        var title = ""
        var summary = ""
        var kind = "其他"
    }

    private static func llmPick(_ cand: [(chat: String, chatID: String, msg: [String: Any], text: String, score: Int)]) -> [Pick]? {
        guard !cand.isEmpty, FDLLMConfig.load().enabled else { return nil }
        let lines = cand.enumerated().map { e in
            let c = e.element
            return "[\(e.offset)] 群：\(c.chat) | 发：\(FDLark.senderName(c.msg)) | \(FDLark.prettyTime(FDLark.str(c.msg["create_time"]))) | \(String(c.text.prefix(200)))"
        }.joined(separator: "\n")
        let prompt = """
        你在帮一位工程师维护个人知识库。下面是他所在飞书群里最近的消息，挑出值得沉淀成知识库条目的那些。

        操作规范（必须遵守）：
        \(FDAISkills.block(FDAISkillID.larkAbsorb))

        消息：
        \(lines)

        只输出 JSON，不要解释：
        {"picks":[{"i":编号,"title":"不超过14字的主题","summary":"不超过80字，说清结论或要点","kind":"问题排查|技术结论|流程规范|客户信息|项目进展|其他"}]}
        """
        guard let text = FDLLM.ask(prompt, timeout: 60) else {
            FDAISkills.noteCall(FDAISkillID.larkAbsorb, ok: false)
            return nil
        }
        guard let d = FDLLM.extractJSON(text),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let arr = o["picks"] as? [[String: Any]] else {
            FDAISkills.noteCall(FDAISkillID.larkAbsorb, ok: false)
            FDAISkills.noteFailure(FDAISkillID.larkAbsorb,
                                   input: cand.prefix(3).map { $0.text }.joined(separator: " / "),
                                   output: text, why: "不是 JSON")
            return nil
        }
        FDAISkills.noteCall(FDAISkillID.larkAbsorb, ok: true)
        let out: [Pick] = arr.prefix(8).compactMap { x in
            guard let i = (x["i"] as? NSNumber)?.intValue ?? Int(FDLark.str(x["i"]) ?? "") else { return nil }
            var p = Pick()
            p.i = i
            p.title = String((FDLark.str(x["title"]) ?? "").lkTrim.prefix(24))
            p.summary = String((FDLark.str(x["summary"]) ?? "").lkTrim.prefix(160))
            p.kind = FDLark.str(x["kind"]) ?? "其他"
            guard !p.title.isEmpty else { return nil }
            return p
        }
        return out
    }

    /// 模型不可用：按信号强度取前 8 条，标题取第一句
    private static func rulePick(_ cand: [(chat: String, chatID: String, msg: [String: Any], text: String, score: Int)]) -> [Pick] {
        cand.enumerated()
            .sorted { $0.element.score > $1.element.score }
            .prefix(8)
            .map { e in
                var p = Pick()
                p.i = e.offset
                let first = e.element.text.components(separatedBy: CharacterSet(charactersIn: "。！？!?\n")).first ?? e.element.text
                p.title = String(first.lkTrim.prefix(14))
                if p.title.isEmpty { p.title = String(e.element.text.prefix(14)) }
                p.summary = String(e.element.text.prefix(80))
                p.kind = "其他"
                return p
            }
    }

    // MARK: 收进知识库

    @discardableResult
    static func accept(_ item: Item) -> URL? {
        var items = load()
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return nil }
        guard let url = writeNote(items[i]) else { return nil }
        items[i].status = "accepted"
        items[i].notePath = url.path
        save(items)
        return url
    }

    static func ignore(_ item: Item) {
        var items = load()
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].status = "ignored"
        save(items)
        // 豆包（办公模式）· 2026-12-14：模型挑的条目被你忽略 = 一次纠正，记进「飞书消息吸收」技能
        if items[i].by == "llm" {
            FDAISkills.noteCorrection(FDAISkillID.larkAbsorb, input: items[i].text,
                                      ai: "\(items[i].title)｜\(items[i].summary)",
                                      user: "（你忽略了这条：不值得收）")
        }
    }

    @discardableResult
    static func acceptAll() -> Int {
        var n = 0
        for it in pending() where accept(it) != nil { n += 1 }
        return n
    }

    /// 每天一篇：00_收件箱/飞书吸收-<日期>.md，已存在就往里追加
    static func writeNote(_ it: Item) -> URL? {
        let fm = FileManager.default
        let dir = MPIndex.vault.appendingPathComponent("00_收件箱")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let today = FDProfile.today()
        let url = dir.appendingPathComponent("飞书吸收-\(today).md")

        let quote = it.text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> \($0)" }.joined(separator: "\n")
        var section = "\n## \(it.title)\n\n"
        section += "- 来源：\(it.chat) · \(it.sender) · \(FDLark.prettyTime(it.time))"
        if !it.link.isEmpty { section += " · [原消息](\(it.link))" }
        section += "\n- 类型：\(it.kind)\n- 摘要：\(it.summary)\n\n\(quote)\n"
        let record = "- \(today)｜KuroCat（飞书吸收）｜收进「\(it.title)」"

        var body: String
        if let old = try? String(contentsOf: url, encoding: .utf8), !old.isEmpty {
            body = old
            if let r = body.range(of: "## 变更记录") {
                body = String(body[..<r.lowerBound]) + section + "\n" + String(body[r.lowerBound...])
            } else {
                body = body.trimmingCharacters(in: .newlines) + "\n" + section + "\n## 变更记录\n\n"
            }
            body = body.trimmingCharacters(in: .newlines) + "\n" + record + "\n"
        } else {
            body = """
            ---
            title: 飞书吸收 · \(today)
            type: 飞书吸收
            tags:
              - 收件箱/飞书吸收
            status: 待整理
            author: KuroCat（飞书吸收）
            updated_by: KuroCat（飞书吸收）
            updated: \(today)
            ---

            # 飞书吸收 · \(today)

            > KuroCat 从飞书群里收进来的内容，每天一篇。原消息在每条的「来源」里；整理完可以挪到对应目录。
            \(section)
            ## 变更记录

            \(record)

            """
        }
        body = body.replacingOccurrences(of: #"(?m)^updated: .*$"#,
                                         with: "updated: \(today)", options: .regularExpression)
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
            FD.log("飞书吸收写进知识库：\(url.path)")
            return url
        } catch {
            FD.log("飞书吸收写知识库失败：\(error.localizedDescription)")
            return nil
        }
    }
}

// MARK: - FAQ 反哺

enum FDLarkFAQ {

    struct Entry {
        var q = ""
        var a = ""
        var source = ""
        var tags: [String] = []
    }

    struct Result {
        var ok = false
        var message = ""
        var url = ""
        var count = 0
        var week = ""
    }

    private static var sec: [String: Any] { FDLark.section("faq") }

    static var enabled: Bool {
        get { (sec["enabled"] as? Bool) ?? true }
        set { FDLark.updateState { $0["faq"] = FDLark.section("faq").merging(["enabled": newValue]) { _, b in b } } }
    }

    /// 星期（1 = 周日 … 6 = 周五 … 7 = 周六）
    static var weekday: Int {
        get { (sec["weekday"] as? Int) ?? 6 }
        set { FDLark.updateState { $0["faq"] = FDLark.section("faq").merging(["weekday": newValue]) { _, b in b } } }
    }

    static var hour: Int {
        get { (sec["hour"] as? Int) ?? 17 }
        set { FDLark.updateState { $0["faq"] = FDLark.section("faq").merging(["hour": newValue]) { _, b in b } } }
    }

    /// 生成后给自己发一条飞书消息
    static var notifySelf: Bool {
        get { (sec["notify_self"] as? Bool) ?? true }
        set { FDLark.updateState { $0["faq"] = FDLark.section("faq").merging(["notify_self": newValue]) { _, b in b } } }
    }

    /// 额外通知的群（chat_id）；空 = 不发群
    static var notifyChatID: String {
        get { (sec["notify_chat_id"] as? String) ?? "" }
        set { FDLark.updateState { $0["faq"] = FDLark.section("faq").merging(["notify_chat_id": newValue]) { _, b in b } } }
    }

    static func history() -> [[String: Any]] { (sec["history"] as? [[String: Any]]) ?? [] }

    static func currentWeek(_ d: Date = Date()) -> String {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone.current
        let y = cal.component(.yearForWeekOfYear, from: d)
        let w = cal.component(.weekOfYear, from: d)
        return String(format: "%04d-W%02d", y, w)
    }

    static func generate(completion: @escaping (Result) -> Void) {
        FDLark.queue.async {
            let res = generateNow()
            DispatchQueue.main.async { completion(res) }
        }
    }

    /// 到点了就生成一期
    static func autoGenerateIfDue() {
        guard enabled, FDLarkAccount.me().isLoggedIn else { return }
        let cal = Calendar.current
        let now = Date()
        let wd = cal.component(.weekday, from: now)
        let h = cal.component(.hour, from: now)
        let week = currentWeek(now)
        let lastWeek = (sec["last_week"] as? String) ?? ""
        guard lastWeek != week else { return }
        guard wd >= weekday, (wd > weekday || h >= hour) else { return }
        generate { r in
            FD.log("FAQ 自动生成：\(r.message)")
        }
    }

    /// 同步版（后台队列与命令行用）
    static func generateNow() -> Result {
        var res = Result()
        guard FDLarkAccount.me().isLoggedIn else {
            res.message = "先登录飞书"
            return res
        }
        guard FDLark.cliInstalled else {
            res.message = "找不到 lark-cli"
            return res
        }
        let week = currentWeek()
        res.week = week

        // 素材：问题排查笔记 + 最近 7 天收进来的飞书内容
        var notes: [(title: String, body: String)] = []
        let dir = MPIndex.vault.appendingPathComponent("03_问题排查")
        if let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let md = files.filter { $0.pathExtension.lowercased() == "md" }
                .sorted { a, b in
                    let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return da > db
                }
            for u in md.prefix(30) {
                guard let t = try? String(contentsOf: u, encoding: .utf8) else { continue }
                var body = t
                if body.hasPrefix("---"), let r = body.range(of: "\n---", range: body.index(body.startIndex, offsetBy: 3)..<body.endIndex) {
                    body = String(body[r.upperBound...])
                }
                notes.append((u.deletingPathExtension().lastPathComponent,
                              String(body.lkTrim.prefix(500))))
            }
        }
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        let absorbed = FDLarkAbsorb.load().filter {
            $0.status == "accepted" && (ISO8601DateFormatter().date(from: $0.addedAt) ?? .distantPast) >= cutoff
        }

        var entries = llmEntries(notes: notes, absorbed: absorbed) ?? ruleEntries(absorbed)
        entries = Array(entries.prefix(12))
        guard !entries.isEmpty else {
            res.message = "没有可整理的素材（问题排查笔记和最近收进来的内容都是空的）"
            return res
        }

        let today = FDProfile.today()
        var md = "---\n"
        md += "title: KuroCat FAQ · \(week)\n"
        md += "type: FAQ\n"
        md += "tags:\n  - FAQ\n  - 知识库\n"
        md += "status: 待确认\n"
        md += "author: KuroCat（FAQ 反哺）\n"
        md += "updated_by: KuroCat（FAQ 反哺）\n"
        md += "updated: \(today)\n"
        md += "---\n\n"
        md += "# KuroCat FAQ · \(week)\n\n"
        md += "> 由 KuroCat 从个人知识库整理，\(today) 生成。交付前请人工过一遍：删掉涉及客户名、序列号、未公开信息的条目，再转到公司知识库。\n\n"
        for (i, e) in entries.enumerated() {
            md += "## Q\(i + 1). \(e.q)\n\n"
            md += "**A.** \(e.a)\n\n"
            if !e.source.isEmpty { md += "- 依据：\(e.source)\n" }
            if !e.tags.isEmpty { md += "- 标签：" + e.tags.map { "#\($0)" }.joined(separator: " ") + "\n" }
            md += "\n"
        }
        md += "## 变更记录\n\n"
        md += "- \(today)｜KuroCat（FAQ 反哺）｜生成 \(entries.count) 条\n"

        let dirOut = FD.state.appendingPathComponent("faq")
        try? FileManager.default.createDirectory(at: dirOut, withIntermediateDirectories: true)
        let local = dirOut.appendingPathComponent("FAQ-\(week).md")
        try? md.write(to: local, atomically: true, encoding: .utf8)

        let title = "KuroCat FAQ · \(week)"
        // 正文走 stdin（lark-cli 的 @文件 / --file 只认白名单目录，~/.filedrop 不在里面）
        var r = FDLark.runStdin(["markdown", "+create", "--content", "-", "--name", "\(title).md"],
                                input: Data(md.utf8), timeout: 120)
        if !r.ok {
            let tmp = URL(fileURLWithPath: "/tmp/kurocat-faq-\(UUID().uuidString).md")
            try? md.write(to: tmp, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: tmp) }
            r = FDLark.run(["markdown", "+create", "--file", tmp.path, "--name", "\(title).md"], timeout: 120)
        }
        guard r.ok, let url = FDLark.str(r.data["url"]), !url.isEmpty else {
            res.message = "生成飞书文档失败：\(r.error.isEmpty ? "没有返回链接" : r.error)（本地已存 \(local.path)）"
            return res
        }

        // 通知：给自己 / 指定的群
        let me = FDLarkAccount.me()
        let note = "📚 \(title) 已生成（\(entries.count) 条）\n\(url)\n发布前请人工过一遍。"
        if notifySelf, !me.openID.isEmpty {
            _ = FDLark.run(["im", "+messages-send", "--user-id", me.openID, "--markdown", note], timeout: 60)
        }
        let chat = notifyChatID
        if !chat.isEmpty {
            _ = FDLark.run(["im", "+messages-send", "--chat-id", chat, "--markdown", note], timeout: 60)
        }

        var s = sec
        var hist = (s["history"] as? [[String: Any]]) ?? []
        hist.append(["week": week, "url": url, "title": title, "count": entries.count, "at": FDLark.isoNow()])
        s["history"] = Array(hist.suffix(20))
        s["last_week"] = week
        FDLark.setSection("faq", s)

        res.ok = true
        res.url = url
        res.count = entries.count
        res.message = "\(title) 已生成（\(entries.count) 条）"
        FD.log("FAQ 反哺：\(res.message) \(url)")
        return res
    }

    private static func llmEntries(notes: [(title: String, body: String)],
                                   absorbed: [FDLarkAbsorb.Item]) -> [Entry]? {
        guard FDLLMConfig.load().enabled else { return nil }
        var mat = ""
        for n in notes.prefix(30) { mat += "【笔记】\(n.title)\n\(n.body)\n\n" }
        for a in absorbed.prefix(20) { mat += "【飞书】\(a.title)（\(a.chat)）\n\(a.summary)\n\n" }
        guard !mat.isEmpty else { return nil }
        let prompt = """
        你在帮一位工程师把个人知识库整理成可以交给公司的 FAQ。

        操作规范（必须遵守）：
        \(FDAISkills.block(FDAISkillID.larkFAQ))

        素材：
        \(String(mat.prefix(12000)))

        只输出 JSON，不要解释：
        {"faqs":[{"q":"问题","a":"答案","source":"依据的笔记标题或群名","tags":["标签1","标签2"]}]}
        """
        guard let text = FDLLM.ask(prompt, timeout: 90) else {
            FDAISkills.noteCall(FDAISkillID.larkFAQ, ok: false)
            return nil
        }
        guard let d = FDLLM.extractJSON(text),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let arr = o["faqs"] as? [[String: Any]] else {
            FDAISkills.noteCall(FDAISkillID.larkFAQ, ok: false)
            FDAISkills.noteFailure(FDAISkillID.larkFAQ, input: notes.first?.title ?? "",
                                   output: text, why: "不是 JSON")
            return nil
        }
        FDAISkills.noteCall(FDAISkillID.larkFAQ, ok: true)
        let out: [Entry] = arr.compactMap { x in
            var e = Entry()
            e.q = (FDLark.str(x["q"]) ?? "").lkTrim
            e.a = (FDLark.str(x["a"]) ?? "").lkTrim
            e.source = (FDLark.str(x["source"]) ?? "").lkTrim
            e.tags = ((x["tags"] as? [Any]) ?? []).compactMap { FDLark.str($0) }
            return (e.q.isEmpty || e.a.isEmpty) ? nil : e
        }
        return out.isEmpty ? nil : out
    }

    /// 模型不可用：只用最近收进来的飞书内容凑一期
    private static func ruleEntries(_ absorbed: [FDLarkAbsorb.Item]) -> [Entry] {
        absorbed.prefix(12).map { a in
            var e = Entry()
            e.q = a.title.hasSuffix("？") || a.title.hasSuffix("?") ? a.title : a.title + "？"
            e.a = a.summary
            e.source = "飞书群「\(a.chat)」"
            if !a.kind.isEmpty { e.tags = [a.kind] }
            return e
        }
    }
}
