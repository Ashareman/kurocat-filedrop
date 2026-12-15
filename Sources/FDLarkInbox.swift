//
//  FDLarkInbox.swift
//  飞书「群里 @我」和「私聊我的」消息 → 自动存成待办。
//
//  只存本地（~/.filedrop/lark.json 的 inbox 段），不进「KuroCat 待办」多维表格：
//  多维表格按约定只保留剪藏出来的待办。
//  只用 Foundation / Dispatch，不依赖 macOS 专有机制（Windows 客户端同样能用）。
//
//  豆包（办公模式）· 2026-12-11 新增
//

import Foundation

enum FDLarkInbox {

    // MARK: - 一条收进来的消息

    struct Item {
        var id: String        // 飞书 message_id，去重靠它
        var kind: String      // "at" = 群里 @我；"dm" = 私聊我
        var text: String      // 正文（已去掉 @ 与富文本标签）
        var from: String      // 发送人
        var chat: String      // 群名（at）/ 对方名（dm）
        var link: String      // 在飞书里打开这条消息的链接
        var at: String        // 消息时间（ISO8601）
        var seen: String      // 收进来的时间（ISO8601）
        var state: String     // open / dismissed
        // 豆包（办公模式）· 2026-12-14：归类成线索时用（老条目没有就为空）
        var chatID: String    // 会话 id
        var threadID: String  // 飞书话题 id（有回复的消息才有）
        var senderID: String  // 发送人 open_id

        init(id: String, kind: String, text: String, from: String, chat: String,
             link: String, at: String, seen: String, state: String = "open",
             chatID: String = "", threadID: String = "", senderID: String = "") {
            self.id = id; self.kind = kind; self.text = text; self.from = from
            self.chat = chat; self.link = link; self.at = at; self.seen = seen
            self.state = state
            self.chatID = chatID; self.threadID = threadID; self.senderID = senderID
        }

        init?(dict: [String: Any]) {
            guard let id = FDLark.str(dict["id"]), !id.isEmpty,
                  let text = FDLark.str(dict["text"]), !text.isEmpty else { return nil }
            self.id = id
            kind = FDLark.str(dict["kind"]) ?? "at"
            self.text = text
            from = FDLark.str(dict["from"]) ?? ""
            chat = FDLark.str(dict["chat"]) ?? ""
            link = FDLark.str(dict["link"]) ?? ""
            at = FDLark.str(dict["at"]) ?? ""
            seen = FDLark.str(dict["seen"]) ?? ""
            state = FDLark.str(dict["state"]) ?? "open"
            chatID = FDLark.str(dict["chat_id"]) ?? ""
            threadID = FDLark.str(dict["thread_id"]) ?? ""
            senderID = FDLark.str(dict["sender_id"]) ?? ""
        }

        var dict: [String: Any] {
            ["id": id, "kind": kind, "text": text, "from": from, "chat": chat,
             "link": link, "at": at, "seen": seen, "state": state,
             "chat_id": chatID, "thread_id": threadID, "sender_id": senderID]
        }
    }

    /// 待办的「来源」角标：群里 @我 / 私聊我
    static let sourceAt = "群@"
    static let sourceDM = "私聊"

    static func isInbox(_ t: FDTodo) -> Bool { t.source == sourceAt || t.source == sourceDM }

    /// 收进来之后有新增（主线程回调：新增条数, 一句人话）
    static var onNew: ((Int, String) -> Void)?

    // MARK: - 设置与存储

    private static func section() -> [String: Any] { FDLark.section("inbox") }

    private static func set(_ key: String, _ v: Any) {
        FDLark.updateState { st in
            var s = (st["inbox"] as? [String: Any]) ?? [:]
            s[key] = v
            st["inbox"] = s
        }
    }

    /// 自动检查开关（默认开）
    static var enabled: Bool {
        get { (section()["enabled"] as? Bool) ?? true }
        set { set("enabled", newValue) }
    }

    /// 每隔几分钟查一次飞书（默认 5 分钟）
    static var minutes: Int {
        get {
            let v = (section()["minutes"] as? Int) ?? 5
            return v < 1 ? 5 : v
        }
        set { set("minutes", max(1, newValue)) }
    }

    /// 第一次开启时回看几小时内的消息（默认 6 小时）
    static var lookbackHours: Int {
        get {
            let v = (section()["lookback_hours"] as? Int) ?? 6
            return v < 0 ? 6 : v
        }
        set { set("lookback_hours", max(0, newValue)) }
    }

    static func items() -> [Item] {
        ((section()["items"] as? [[String: Any]]) ?? []).compactMap { Item(dict: $0) }
    }

    /// 读出来 → 改 → 写回，全程持锁
    private static func mutate(_ body: (inout [String: Any], inout [Item]) -> Void) {
        FDLark.updateState { st in
            var sec = (st["inbox"] as? [String: Any]) ?? [:]
            var list = ((sec["items"] as? [[String: Any]]) ?? []).compactMap { Item(dict: $0) }
            body(&sec, &list)
            sec["items"] = list.map { $0.dict }
            st["inbox"] = sec
        }
    }

    // MARK: - 变成待办

    static func title(_ it: Item) -> String {
        it.kind == "dm" ? "私聊 · \(it.from)" : "\(it.chat) · \(it.from)"
    }

    static func todo(_ it: Item) -> FDTodo {
        var t = FDTodo(text: it.text, noteRel: "", noteTitle: title(it),
                       modified: date(it.at) ?? Date())
        t.link = it.link.isEmpty ? nil : it.link
        t.source = it.kind == "dm" ? sourceDM : sourceAt
        return t
    }

    /// 还没做完的飞书待办（猫身卡片 / 宫殿待办页用），新的在前
    static func todos() -> [FDTodo] {
        items().filter { $0.state == "open" }
            .map(todo)
            .filter { !FDDone.isDone($0) && !FDTodoFlow.shared.isCancelled($0) && FDIdle.filterOut?($0) != true }
            .sorted { $0.modified > $1.modified }
    }

    /// 不要这一条了（到点没处理被清理 / 手动清掉）：以后不再收
    static func dismiss(_ t: FDTodo) {
        let k = FDDone.key(t)
        mutate { _, items in
            for i in items.indices where FDDone.key(todo(items[i])) == k { items[i].state = "dismissed" }
        }
    }

    /// 重新打开：被清理掉 / 手动清掉的又放回清单（豆包（办公模式）· 2026-12-14）
    static func restore(_ t: FDTodo) {
        let k = FDDone.key(t)
        mutate { _, items in
            for i in items.indices where FDDone.key(todo(items[i])) == k { items[i].state = "open" }
        }
        FDIdle.shared.invalidateCaches()
    }

    /// 豆包（办公模式）· 2026-12-15：改标题 —— 把这条消息的正文换成新的（只改本地这一条，飞书里的原消息不动）
    @discardableResult
    static func rename(_ t: FDTodo, to newText: String) -> Bool {
        let k = FDDone.key(t)
        var hit = false
        mutate { _, items in
            for i in items.indices where FDDone.key(todo(items[i])) == k {
                items[i].text = newText
                hit = true
            }
        }
        return hit
    }

    /// 把还没做的全部清掉
    static func dismissAll() {
        mutate { _, items in
            for i in items.indices where items[i].state == "open" { items[i].state = "dismissed" }
        }
        FDIdle.shared.invalidateCaches()
    }

    /// 清空本地清单与水位（只给自检用）
    static func wipe() {
        mutate { s, items in
            items.removeAll()
            s["last"] = ""
        }
        FDIdle.shared.invalidateCaches()
    }

    // MARK: - 时间

    static func date(_ s: String) -> Date? {
        if s.isEmpty { return nil }
        if let d = ISO8601DateFormatter().date(from: s) { return d }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        for f in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            df.dateFormat = f
            if let d = df.date(from: s) { return d }
        }
        // 飞书原始的秒 / 毫秒时间戳
        if let n = Double(s) {
            if n > 1_000_000_000_000 { return Date(timeIntervalSince1970: n / 1000) }
            if n > 1_000_000_000 { return Date(timeIntervalSince1970: n) }
        }
        return nil
    }

    /// 搜索起点：带本地时区偏移的 ISO8601（lark-cli 的 --start 要求）
    static func startArg(_ d: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        df.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXX"
        return df.string(from: d)
    }

    // MARK: - 筛消息（纯函数，自检用）

    /// 消息正文：去掉 @、富文本标签、图片占位；纯图片 / 纯表情 / 纯文件的不算待办
    static func body(_ m: [String: Any]) -> String {
        var t = FDLark.str(m["content"]) ?? ""
        for men in ((m["mentions"] as? [[String: Any]]) ?? []) {
            if let n = FDLark.str(men["name"]), !n.isEmpty {
                t = t.replacingOccurrences(of: "@" + n, with: "")
            }
        }
        t = t.replacingOccurrences(of: "@所有人", with: "")
            .replacingOccurrences(of: "@_all", with: "")
        t = t.replacingOccurrences(of: #"\[Image:[^\]]*\]"#, with: "[图片]", options: .regularExpression)
        t = FDLark.cleanMessage(t)      // 去掉 <...> 标签、@_user_N，![Image](...) → [图片]
        // 去掉占位后还剩不剩字
        let rest = t.replacingOccurrences(of: #"\[(图片|表情|语音|文件|视频|贴纸|Sticker)\]"#, with: "",
                                          options: .regularExpression)
        guard rest.range(of: #"[\p{L}\p{N}]"#, options: .regularExpression) != nil else { return "" }
        // 多行压成一段
        t = t.components(separatedBy: .newlines).map { $0.lkTrim }.filter { !$0.isEmpty }
            .joined(separator: " / ")
        if t.count > 300 { t = String(t.prefix(300)) + "…" }
        return t
    }

    private static let trivial: Set<String> = [
        "ok", "好的", "好", "收到", "谢谢", "感谢", "嗯", "嗯嗯", "行", "可以", "没问题", "辛苦了", "辛苦",
        "哈哈", "哈哈哈", "明白", "了解", "已收到", "已处理", "已回复", "已同步", "已反馈", "已确认", "已安排",
        "是的", "对", "对的", "不是", "不用", "没事", "好滴", "好嘞", "收到谢谢", "好的谢谢", "ok谢谢",
        "thx", "thanks", "thankyou", "3q", "赞", "牛", "666", "同问", "+1", "1", "111", "无", "没有",
    ]

    /// 私聊里的纯应答（收到 / 好的 / 谢谢 …）不打断你
    static func isTrivial(_ s: String) -> Bool {
        let t = s.lowercased()
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .joined()
        if t.isEmpty { return true }
        if trivial.contains(t) { return true }
        // 只有一两个字、又没问号
        return t.count <= 2 && !s.contains("?") && !s.contains("？")
    }

    /// 把一批搜索结果筛成待办条目：去掉自己发的、已撤回的、重复的、没营养的
    static func pick(messages: [[String: Any]], kind: String, me: String,
                     known: Set<String>, now: Date = Date()) -> [Item] {
        var out: [Item] = []
        for m in messages {
            guard let id = FDLark.str(m["message_id"]), !id.isEmpty, !known.contains(id) else { continue }
            if (m["deleted"] as? Bool) == true { continue }
            guard !me.isEmpty, FDLark.senderID(m) != me else { continue }
            if kind == "at" {
                // --is-at-me 也会带回「@所有人」的消息，这里只认真正 @ 到我的
                let hit = ((m["mentions"] as? [[String: Any]]) ?? []).contains { FDLark.str($0["id"]) == me }
                guard hit else { continue }
            } else {
                let partner = FDLark.str((m["chat_partner"] as? [String: Any])?["open_id"]) ?? ""
                if partner == me { continue }          // 自己和自己
            }
            let text = body(m)
            guard !text.isEmpty else { continue }
            if kind == "dm", isTrivial(text) { continue }
            let from = FDLark.senderName(m)
            // 单聊的会话名是「我和某某的会话」，直接用对方名字
            let chat = kind == "dm" ? from : (FDLark.str(m["chat_name"]) ?? "")
            let when = date(FDLark.str(m["create_time"]) ?? "") ?? now
            out.append(Item(id: id, kind: kind, text: text, from: from, chat: chat,
                            link: FDLark.str(m["message_app_link"]) ?? "",
                            at: ISO8601DateFormatter().string(from: when),
                            seen: ISO8601DateFormatter().string(from: now),
                            chatID: FDLark.str(m["chat_id"]) ?? "",
                            threadID: FDLark.str(m["thread_id"]) ?? "",
                            senderID: FDLark.senderID(m)))
        }
        return out
    }

    /// 太久以前的、已经不要的，丢掉；总数封顶
    private static func prune(_ items: [Item], now: Date) -> [Item] {
        var out = items.filter { it in
            let age = now.timeIntervalSince(date(it.at) ?? now)
            return it.state == "open" || age < 30 * 86400
        }
        if out.count > 400 { out = Array(out.suffix(400)) }
        return out
    }

    // MARK: - 查飞书

    private static var running = false
    private static let runLock = NSLock()

    /// 后台查一次飞书；结果回主线程（新增条数, 一句人话）
    static func check(completion: ((Int, String) -> Void)? = nil) {
        runLock.lock()
        if running {
            runLock.unlock()
            completion?(0, "正在查飞书…")
            return
        }
        running = true
        runLock.unlock()
        FDLark.queue.async {
            let (n, msg) = pollOnce()
            DispatchQueue.main.async {
                runLock.lock(); running = false; runLock.unlock()
                completion?(n, msg)
            }
        }
    }

    /// 每分钟调一次：到点了才真查
    static func autoCheckIfDue() {
        guard enabled, FDLarkAccount.me().isLoggedIn else { return }
        let last = date(FDLark.str(section()["last"]) ?? "") ?? .distantPast
        guard Date().timeIntervalSince(last) >= Double(minutes) * 60 else { return }
        check { n, msg in
            if n > 0 { onNew?(n, msg) } else { FD.log("飞书待办：\(msg)") }
        }
    }

    /// 同步查一次（只在后台队列 / 命令行里调）
    static func pollOnce() -> (Int, String) {
        guard FDLark.cliInstalled else { return (0, "找不到 lark-cli") }
        let me = FDLarkAccount.me()
        guard me.isLoggedIn, !me.openID.isEmpty else { return (0, "先登录飞书") }

        let now = Date()
        // 第一次只回看几小时；之后从上次检查前 5 分钟起（留重叠，免得漏掉卡在边界上的消息）
        let last = date(FDLark.str(section()["last"]) ?? "")
        var start = last.map { $0.addingTimeInterval(-300) }
            ?? now.addingTimeInterval(-Double(lookbackHours) * 3600)
        start = max(start, now.addingTimeInterval(-24 * 3600))      // 窗口最多一天

        let common = ["im", "+messages-search", "--query=", "--exclude-sender-type=bot",
                      "--start=\(startArg(start))", "--page-limit=2"]
        let r1 = FDLark.run(common + ["--is-at-me", "--chat-type=group"], timeout: 90)
        let r2 = FDLark.run(common + ["--chat-type=p2p"], timeout: 90)
        guard r1.ok || r2.ok else {
            let e = r1.error.isEmpty ? r2.error : r1.error
            return (0, e.isEmpty ? "飞书消息搜索失败" : e)
        }
        let at = r1.ok ? ((r1.data["messages"] as? [[String: Any]]) ?? []) : []
        let dm = r2.ok ? ((r2.data["messages"] as? [[String: Any]]) ?? []) : []

        var added: [Item] = []
        mutate { s, items in
            var known = Set(items.map { $0.id })
            let a = pick(messages: at, kind: "at", me: me.openID, known: known, now: now)
            known.formUnion(a.map { $0.id })
            let d = pick(messages: dm, kind: "dm", me: me.openID, known: known, now: now)
            added = a + d
            items += added
            items = prune(items, now: now)
            // 两路都查到了才把水位推到「现在」；有一路失败就停在起点，下次重查（重复的靠 message_id 去掉）
            s["last"] = ISO8601DateFormatter().string(from: (r1.ok && r2.ok) ? now : start)
        }

        guard !added.isEmpty else {
            backfillThreads()
            return (0, "没有新的 @我 / 私聊消息")
        }
        // 豆包（办公模式）· 2026-12-14：收进来的消息先归类成线索
        let (joined, created) = FDTodoThreads.shared.absorb(added, now: now)
        backfillThreads()
        let nAt = added.filter { $0.kind == "at" }.count
        var msg = "新收 \(added.count) 条（群@ \(nAt) · 私聊 \(added.count - nAt)）"
        if joined > 0 || created > 0 { msg += "，归入线索 \(created) 条、并入 \(joined) 条" }
        FD.log("飞书待办：\(msg)")
        return (added.count, msg)
    }

    /// 以前收进来、还没归过类的消息补归一次（只动还没 dismiss 的）
    static func backfillThreads() {
        let open = items().filter { $0.state == "open" }
        guard !open.isEmpty else { return }
        let r = FDTodoThreads.shared.backfill(items: open)
        if r.created > 0 || r.joined > 0 { FD.log("线索：补归 新 \(r.created) 条 / 并入 \(r.joined) 条") }
    }

    /// 把两路搜索结果并进本地清单（去重、裁剪）。返回新收的条目；水位由调用方推进
    @discardableResult
    static func ingest(at: [[String: Any]], dm: [[String: Any]], me: String,
                       now: Date = Date()) -> [Item] {
        var added: [Item] = []
        mutate { _, items in
            var known = Set(items.map { $0.id })
            let a = pick(messages: at, kind: "at", me: me, known: known, now: now)
            known.formUnion(a.map { $0.id })
            let d = pick(messages: dm, kind: "dm", me: me, known: known, now: now)
            added = a + d
            items += added
            items = prune(items, now: now)
        }
        // 豆包（办公模式）· 2026-12-14：收进来的消息先归类成线索
        if !added.isEmpty { FDTodoThreads.shared.absorb(added, now: now) }
        return added
    }
}

// MARK: - 离线自检（不联网）

/// 豆包（办公模式）· 2026-12-11：`KuroCat --lark-inbox-test`
/// 配合 KUROCAT_LARK_STATE / FILEDROP_STATE 指向临时目录，不碰真实状态。
enum FDLarkInboxSelfTest {

    static func run() -> Bool {
        FDLarkInbox.wipe()
        let me = "ou_me"
        func msg(_ id: String, _ sender: String, _ sid: String, _ text: String,
                 mentions: [[String: String]] = [], time: String = "2026-12-11 18:39",
                 deleted: Bool = false, chat: String = "SC236 研发群",
                 partner: String? = nil) -> [String: Any] {
            var m: [String: Any] = [
                "message_id": id, "msg_type": "text", "create_time": time, "deleted": deleted,
                "content": text, "chat_name": chat, "chat_type": partner == nil ? "group" : "p2p",
                "sender": ["id": sid, "name": sender, "sender_type": "user"],
                "message_app_link": "https://applink.feishu.cn/client/chat/open?openChatId=oc_x"
            ]
            if !mentions.isEmpty { m["mentions"] = mentions }
            if let partner { m["chat_partner"] = ["open_id": partner] }
            return m
        }
        let mine = ["id": me, "key": "@_user_1", "name": "钟创桂 Horace zhong"]
        let other = ["id": "ou_other", "key": "@_user_2", "name": "古兆强 Zhaoqiang Gu"]

        let at: [[String: Any]] = [
            msg("om_a1", "古兆强", "ou_g", "@钟创桂 Horace zhong 让他们抓紧把PCB改一版", mentions: [mine]),
            msg("om_a2", "闫彤", "ou_y", "@_all 大家自测有问题就自提单"),                      // @所有人，不收
            msg("om_a3", "钟创桂", me, "@_all 今天的会议有人要鸽吗？"),                         // 自己发的，不收
            msg("om_a4", "陈泗园", "ou_c", "@古兆强 Zhaoqiang Gu @钟创桂 Horace zhong emmc中间走线过去\n有的地方参考地被隔断了",
                mentions: [other, mine], time: "2026-12-11 18:30"),
            msg("om_a5", "张三", "ou_z", "@钟创桂 Horace zhong 这条撤回了", mentions: [mine], deleted: true),
            msg("om_a6", "李四", "ou_l", "@钟创桂 Horace zhong ![Image](img_v3_x)", mentions: [mine]),
            msg("om_a7", "王五", "ou_w", "@钟创桂 Horace zhong <file key=\"f\" name=\"a.zip\"/>", mentions: [mine]),
        ]
        let dm: [[String: Any]] = [
            msg("om_d1", "汪鹏", "ou_wp", "收件人: 林烁\n手机号码: 19925568301", partner: "ou_wp"),
            msg("om_d2", "Vincent", "ou_v", "ok", partner: "ou_v"),
            msg("om_d3", "钟创桂", me, "你的收件方式提供一下", partner: "ou_wp"),
            msg("om_d4", "钟创桂", me, "自言自语", partner: me),
            msg("om_d5", "陈锦浩", "ou_cj", "cpl是啥,Qsensortest apk读到的数据就是底层给的原始数据吧",
                time: "2026-12-11 18:22", partner: "ou_cj"),
            msg("om_d6", "林武璋", "ou_lw", "好，流程到了，我找领导", time: "2026-12-11 17:00", partner: "ou_lw"),
        ]

        var ok = true
        func check(_ c: Bool, _ what: String) {
            print((c ? "✓ " : "✗ ") + what)
            if !c { ok = false }
        }

        // 纯函数
        check(FDLarkInbox.body(at[3]) == "emmc中间走线过去 / 有的地方参考地被隔断了", "多行压成一段、@ 名字都去掉")
        check(FDLarkInbox.body(at[5]).isEmpty && FDLarkInbox.body(at[6]).isEmpty, "纯图片 / 纯文件不算待办")
        check(FDLarkInbox.isTrivial("收到！") && FDLarkInbox.isTrivial("OK") && !FDLarkInbox.isTrivial("验证呢"),
              "纯应答（收到 / OK）不收，问句照收")
        check(FDLarkInbox.startArg(Date()).range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$"#,
                                                options: .regularExpression) != nil, "搜索起点带时区偏移")

        // 入库
        let now = Date()
        let added = FDLarkInbox.ingest(at: at, dm: dm, me: me, now: now)
        check(added.count == 5, "收进 5 条（群@ 2 · 私聊 3），实际 \(added.count)")
        check(added.filter { $0.kind == "at" }.count == 2, "群里真正 @ 到我的才收")
        check(FDLarkInbox.items().count == 5 && FDLarkInbox.todos().count == 5, "本地清单 5 条")
        let list = FDLarkInbox.todos()
        check(list.first?.text == "让他们抓紧把PCB改一版", "新的排前面")
        check(list.first?.source == FDLarkInbox.sourceAt && list.first?.noteTitle == "SC236 研发群 · 古兆强",
              "群@ 的来源与「群名 · 发送人」")
        check(list.contains { $0.source == FDLarkInbox.sourceDM && $0.noteTitle == "私聊 · 汪鹏" }, "私聊的来源与标题")
        check(list.allSatisfy { !($0.link ?? "").isEmpty }, "每条都带飞书原文链接")
        check(FDIdle.openTodos().count >= 5, "猫身卡片 / 宫殿待办页能看到（openTodos）")

        // 去重
        check(FDLarkInbox.ingest(at: at, dm: dm, me: me, now: now).isEmpty, "同一批消息再查一遍不重复收")
        check(FDLarkInbox.items().count == 5, "清单还是 5 条")

        // 做完了 / 不要了
        if let t = list.first {
            FDDone.mark(t)
            check(FDLarkInbox.todos().count == 4, "勾掉一条 → 4 条")
            FDLarkInbox.dismiss(t)
            check(FDLarkInbox.items().count == 5, "勾掉的那条还留在清单里（防重复）")
        }
        if let t = FDLarkInbox.todos().first {
            FDLarkInbox.dismiss(t)
            check(FDLarkInbox.todos().count == 3, "清掉一条 → 3 条")
        }
        FDLarkInbox.ingest(at: at, dm: dm, me: me, now: now)
        check(FDLarkInbox.todos().count == 3, "清掉的不会再收回来")

        print(ok ? "飞书收件箱自检通过" : "飞书收件箱自检有失败项")
        return ok
    }
}
