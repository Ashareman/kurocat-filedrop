//
//  FDTodoRename.swift
//  改一条待办自己的标题。
//
//  待办的主键里带着标题（来源 | 标题 | 笔记 | 笔记名），改标题就是换主键：
//  先把源头改掉（剪藏待办那一行 / 飞书收件箱那一条），再把按主键存的那些状态一起搬到新主键上
//  （流程卡、线索成员、关键角色、完成记录、倒计时、自动清理、处理结论、多维表格对照表）。
//  不搬的话，下一次对账会把旧卡判成「源头已不在清单里」取消掉，再按新标题新建一张卡，状态全丢。
//
//  只用 Foundation；状态文件口径和 Windows 客户端一致，不依赖 macOS 专有机制。
//
//  豆包（办公模式）· 2026-12-15 新增
//

import Foundation

enum FDTodoRename {

    struct Result {
        let ok: Bool
        let changed: Bool
        let newKey: String
        let newText: String
        let message: String
    }

    // MARK: - 改标题

    /// 把这条待办的标题改成 raw（换行压成空格、首尾空白去掉）
    static func rename(_ t: FDTodo, to raw: String) -> Result {
        let oldKey = FDDone.key(t)
        func fail(_ m: String) -> Result {
            Result(ok: false, changed: false, newKey: oldKey, newText: t.text, message: m)
        }

        // 标题写进源头之后还会被再解析一遍：`[[a|b]]` 规整成 a、`**` 去掉 —— 先按同样的规矩规整，
        // 免得「存进源头的」和「再解析出来的」不是一回事、主键对不上
        var text = normalize(FDTodoConclusion.oneLine(raw))
        guard !text.isEmpty else { return fail("标题不能为空") }
        guard text.count >= 5 else { return fail("标题太短了（至少 5 个字）") }
        // 图片待办：行首的「🖼」是图片的记号，标题里没有就补上，免得改名后图丢了
        if t.text.hasPrefix("🖼"), !text.hasPrefix("🖼") { text = "🖼 " + text }
        guard text != t.text else {
            return Result(ok: true, changed: false, newKey: oldKey, newText: t.text, message: "标题没变")
        }

        var nt = FDTodo(text: text, noteRel: t.noteRel, noteTitle: t.noteTitle, modified: t.modified)
        nt.link = t.link
        nt.source = t.source
        nt.urgency = t.urgency
        nt.image = t.image
        let newKey = FDDone.key(nt)

        // 有排队 / 运行中的任务：执行器按主键写回结果，搬主键会丢结果 —— 先让它跑完或撤掉
        let flow = FDTodoFlow.shared
        if let it = flow.issue(oldKey), !it.activeRuns.isEmpty {
            return fail("这条还有排队或运行中的任务，先撤掉或等它结束再改标题")
        }
        // 新标题和别的待办撞上：两个主键会并成一条
        if flow.issue(newKey) != nil || FDIdle.openTodos().contains(where: { FDDone.key($0) == newKey }) {
            return fail("已经有一条同名的待办了，换个标题")
        }

        // 1) 源头
        if FDLarkInbox.isInbox(t) {
            guard FDLarkInbox.rename(t, to: text) else { return fail("没在飞书收件箱里找到这条消息，没改") }
        } else {
            guard let p = FDTodoSource.path(t) else { return fail("这条待办没有可改的源头，没改") }
            guard rewriteLine(at: p, todo: t, newText: text) else { return fail("没在源头笔记里找到这一行，没改") }
        }

        // 2) 按主键存的状态
        flow.rekey(from: oldKey, to: newKey, text: text)
        FDTodoThreads.shared.rekey(from: oldKey, to: newKey, text: text)
        // 豆包（办公模式）· 2026-12-15：这条要是线索在清单 / 看板上的代表，线索名同步成新标题
        // （卡上显示的是线索名，不同步的话改完卡上还是旧名）
        FDIdle.shared.invalidateCaches()
        let openKeys = Set(FDIdle.openTodos().map { FDDone.key($0) })
        let doneKeys = Set(flow.allIssues().filter { $0.status.isTerminal }.map { $0.key })
        let synced = FDTodoThreads.shared.syncTitleOnRename(key: newKey, newTitle: text,
                                                            openKeys: openKeys, doneKeys: doneKeys)
        FDKeyPerson.rekey(from: oldKey, to: newKey)
        FDTodoTags.rekey(from: oldKey, to: newKey)
        FDDone.rekey(from: oldKey, to: newKey)
        FDTodoClock.shared.rekey(from: oldKey, to: newKey, text: text)
        FDTodoCleaner.shared.rekey(from: oldKey, to: newKey, text: text)
        FDTodoConclusion.rekey(from: oldKey, to: newKey, text: text)
        FDLarkTodos.rekey(from: FDLark.stableKey(source: t.source, text: t.text, noteRel: t.noteRel),
                          to: FDLark.stableKey(source: t.source, text: text, noteRel: t.noteRel),
                          text: text)
        FDIdle.shared.invalidateCaches()
        FD.log("改标题：「\(t.text.prefix(18))」→「\(text.prefix(18))」")
        return Result(ok: true, changed: true, newKey: newKey, newText: text,
                      message: synced ? "已改标题，线索名也同步了" : "已改标题")
    }

    /// 和扫待办时同一套规整（`[[a|b]]` → a、去掉 `**`、去掉首尾空白）
    static func normalize(_ s: String) -> String {
        s.replacingOccurrences(of: #"\[\[([^\]\|]+)(\|[^\]]+)?\]\]"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: - 源头那一行

    private static let openRe = try! NSRegularExpression(pattern: #"^[ \t]*[-*][ \t]+\[[ ]\][ \t]+(\S.{2,})"#,
                                                        options: [.anchorsMatchLines])
    private static let closedRe = try! NSRegularExpression(pattern: #"^[ \t]*[-*][ \t]+\[[xX]\][ \t]+(\S.{2,})"#,
                                                          options: [.anchorsMatchLines])
    /// 勾完追加的尾巴：完成日期、处理结论
    private static let tailRe = try! NSRegularExpression(pattern: #" ✅\d{4}-\d{2}-\d{2}| · 结论："#)

    /// 找到这一行，只换掉标题那一段（勾选日期、结论这些尾巴原样留着）
    private static func rewriteLine(at path: String, todo t: FDTodo, newText: String) -> Bool {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var found: (line: NSRange, body: NSRange, tail: String)?

        func scan(_ re: NSRegularExpression) {
            re.enumerateMatches(in: text, range: full) { m, _, stop in
                guard let m, m.numberOfRanges > 1, found == nil else { return }
                let body = m.range(at: 1)
                let raw = ns.substring(with: body) as NSString
                let cut = tailRe.firstMatch(in: raw as String,
                                            range: NSRange(location: 0, length: raw.length))?.range.location
                    ?? raw.length
                var title = normalize(raw.substring(to: cut))
                var tail = raw.substring(from: cut)
                // 标题里本来就带着「 · 结论：」这类字样：整行都对得上就整行当标题
                if title != t.text, normalize(raw as String) == t.text {
                    title = t.text
                    tail = ""
                }
                guard title == t.text else { return }
                found = (m.range, body, tail)
                stop.pointee = true
            }
        }
        scan(openRe)
        if found == nil { scan(closedRe) }
        guard let f = found else { return false }

        let head = ns.substring(with: NSRange(location: f.line.location,
                                              length: f.body.location - f.line.location))
        let out = ns.replacingCharacters(in: f.line, with: head + newText + f.tail)
        do {
            try out.write(toFile: path, atomically: true, encoding: .utf8)
        } catch {
            return false
        }
        return true
    }
}

// MARK: - 离线自检（不联网、不碰真实数据）

/// 豆包（办公模式）· 2026-12-15：`KuroCat --rename-test`
/// 配合 FILEDROP_VAULT / FILEDROP_STATE / KUROCAT_LARK_STATE 指向临时目录。
enum FDTodoRenameSelfTest {

    static func run() -> Bool {
        var ok = true
        func check(_ c: Bool, _ what: String) {
            print((c ? "PASS  " : "FAIL  ") + what)
            if !c { ok = false }
        }

        let fm = FileManager.default
        let flow = FDTodoFlow.shared
        let th = FDTodoThreads.shared
        let modelWas = FDThreadNaming.useModel
        FDThreadNaming.useModel = false            // 自检不联网：线索只用本地起名
        defer { FDThreadNaming.useModel = modelWas }

        for f in ["todo-flow.json", "todo-threads.json", "done.jsonl", "key-person.json",
                  "todo-tags.json", "todo-timers.json", "todo-cleanup.json", "todo-conclusions.jsonl"] {
            try? fm.removeItem(at: FD.stateFile(f))
        }
        flow.resetForTest()
        th.resetForTest()
        FDKeyPerson.resetForTest()
        FDTodoTags.resetForTest()
        FDLarkInbox.wipe()

        // 假智能体：可执行文件不存在，排上的运行只会一直排队（自检不真跑任何东西）
        flow.updateSettings {
            $0.customAgents = [FDFlowAgentSpec(id: "fake-rename", name: "假智能体",
                                               bins: ["kc-no-such-agent-rename"], args: ["{prompt}"])]
            $0.autoStart = false
        }

        // 临时知识库里的剪藏待办
        let inbox = FDClip.vaultInbox
        try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        try? fm.createDirectory(at: FDClip.imageDir, withIntermediateDirectories: true)
        let shot = FDClip.imageDir.appendingPathComponent("shot-rename.png")
        try? Data([0x89, 0x50, 0x4E, 0x47]).write(to: shot)
        let note = inbox.appendingPathComponent("剪藏待办.md")
        let lines = ["联调脚本要走一遍", "BBPOS Gitlab 上库", "写周报：本周客户反馈",
                     "🖼 图片 12-15 09:53（640×400）"]
        try? ("# 剪藏待办\n\n" + lines.map { "- [ ] \($0)" }.joined(separator: "\n")
              + "\n  ![[shot-rename.png]]\n").write(to: note, atomically: true, encoding: .utf8)
        FDIdle.shared.invalidateCaches()
        let todos = FDIdle.scanClips()
        check(todos.count == lines.count, "扫到 \(lines.count) 条剪藏待办")
        guard todos.count == lines.count else { return false }
        func todo(_ head: String) -> FDTodo { todos.first { $0.text.hasPrefix(head) }! }
        func copy(_ t: FDTodo, _ text: String) -> FDTodo {
            var n = FDTodo(text: text, noteRel: t.noteRel, noteTitle: t.noteTitle, modified: t.modified)
            n.link = t.link; n.source = t.source; n.urgency = t.urgency; n.image = t.image
            return n
        }
        func noteText() -> String { (try? String(contentsOf: note, encoding: .utf8)) ?? "" }

        let a = todo("联调脚本"), b = todo("BBPOS"), c = todo("写周报"), d = todo("🖼")
        let ka = FDDone.key(a), kb = FDDone.key(b), kc = FDDone.key(c), kd = FDDone.key(d)
        for t in [a, b, c, d] { flow.touch(t) }

        // 一条「进行中 + 指派给我 + 在线索里 + 有关键角色 + 在倒计时 + 排了自动清理」
        flow.setStatus(.inProgress, key: ka)
        flow.assign(.me, key: ka)
        _ = th.create(title: "", members: [FDThreadMember(todo: a), FDThreadMember(todo: b)])
        FDKeyPerson.setManual("李工", for: a)
        FDTodoClock.shared.start(a, minutes: 25)
        FDTodoCleaner.shared.schedule(a, dueAt: Date().addingTimeInterval(600), graceMinutes: 10)
        // 一条已完成 + 写了处理结论
        flow.setStatus(.done, key: kc)
        FDTodoConclusion.save(c, "已经处理完了")
        check(noteText().contains("- [x] 写周报：本周客户反馈 ✅") && noteText().contains(" · 结论：已经处理完了"),
              "准备：已完成那条的源头已勾掉并带上结论")
        check(FDIdle.scanClips().count == lines.count - 1, "准备：清单里少了已完成那条")

        // 守卫
        check(!FDTodoRename.rename(a, to: "   \n ").ok, "空标题：不改")
        check(!FDTodoRename.rename(a, to: "好的").ok, "太短的标题：不改")
        check(noteText().contains("- [ ] 联调脚本要走一遍"), "守卫拦下时源头没动")

        // 改一条进行中的
        let r = FDTodoRename.rename(a, to: "  联调脚本已跑通，\n等客户确认 ")
        check(r.ok && r.changed, "改标题成功（\(r.message)）")
        let na = copy(a, r.newText)
        check(r.newText == "联调脚本已跑通， 等客户确认", "换行压成空格、首尾空白去掉")
        check(r.newKey == FDDone.key(na), "新主键按新标题算")
        check(noteText().contains("- [ ] 联调脚本已跑通， 等客户确认"), "源头那一行换成了新标题")
        FDIdle.shared.invalidateCaches()
        let after = FDIdle.scanClips()
        check(after.contains { FDDone.key($0) == r.newKey } && !after.contains { FDDone.key($0) == ka },
              "清单里是新标题，没有旧标题")
        check(flow.issue(ka) == nil, "旧主键的卡没了")
        let it = flow.issue(r.newKey)
        check(it?.status == .inProgress && it?.assignee == .me && it?.text == r.newText,
              "状态 / 指派 / 标题都带过来了")
        check(it?.events.contains { $0.text.contains("改标题") } == true, "活动流里记了一条")
        check(th.thread(ofKey: r.newKey) != nil && th.thread(ofKey: ka) == nil, "线索成员换成新主键")
        check(th.thread(ofKey: r.newKey)?.members.first { $0.key == r.newKey }?.text == r.newText,
              "线索里这条的标题也换了")
        check(th.thread(ofKey: r.newKey)?.title == r.newText, "改的是线索的代表：线索名同步成新标题")
        check(th.thread(ofKey: r.newKey)?.titleManual == true, "线索名算你起的：在途的模型名字不会盖掉")
        check(th.thread(ofKey: r.newKey)?.notes.contains { $0.text.contains("线索名跟着改成") } == true,
              "旧线索名记进备注")
        check(FDKeyPerson.person(for: na)?.name == "李工", "关键角色还在")
        check(FDTodoClock.shared.entry(r.newKey) != nil && FDTodoClock.shared.entry(ka) == nil, "倒计时跟着走")
        check(FDTodoCleaner.shared.remaining(r.newKey) != nil && FDTodoCleaner.shared.remaining(ka) == nil,
              "自动清理跟着走")
        flow.reconcile(open: after)
        check(flow.issue(r.newKey)?.status == .inProgress, "对账不会把它取消")

        // 已完成 + 带结论的也能改
        let rc = FDTodoRename.rename(c, to: "周报已经发给客户")
        check(rc.ok && rc.changed, "已完成的也能改（\(rc.message)）")
        check(noteText().contains("- [x] 周报已经发给客户 ✅") && noteText().contains(" · 结论：已经处理完了"),
              "勾选日期和结论原样留着")
        check(FDDone.isDone(copy(c, rc.newText)), "完成记录跟着走（旧主键那一行留作流水）")
        check(FDTodoConclusion.all().contains { $0.key == rc.newKey && $0.text == rc.newText
            && $0.conclusion == "已经处理完了" }, "结论流水跟着走")
        check(flow.issue(rc.newKey)?.status == .done, "卡还在已完成")

        // 图片待办：改名后图还在
        let rd = FDTodoRename.rename(d, to: "客户发来的报错截图")
        check(rd.ok && rd.newText.hasPrefix("🖼 "), "图片待办改名后还带着图片记号")
        FDIdle.shared.invalidateCaches()
        check(FDIdle.scanClips().first { FDDone.key($0) == rd.newKey }?.image == shot.path, "图还在")
        check(flow.issue(kd) == nil && flow.issue(rd.newKey) != nil, "图片待办的卡搬到新主键")

        // 撞车
        let rb = FDTodoRename.rename(b, to: r.newText)
        check(!rb.ok, "改成和别的待办一样：拒绝")
        check(noteText().contains("- [ ] BBPOS Gitlab 上库"), "撞车时源头没动")

        // 有排队 / 运行中的任务
        let run = flow.enqueue(key: kb, agent: "fake-rename", trigger: "manual")
        check(run != nil, "排上了一个运行（假智能体，排队中）")
        check(flow.issue(kb)?.queuedRun != nil, "这条确实在排队")
        check(!FDTodoRename.rename(b, to: "排队中先别改").ok, "有排队 / 运行中的任务：拒绝")
        if let run {
            flow.cancelRun(key: kb, runID: run.id, why: "自检")
        }
        let rb2 = FDTodoRename.rename(b, to: "BBPOS Gitlab 上库（已建分支）")
        check(rb2.ok && rb2.changed, "撤掉排队后可以改")
        check(th.thread(ofKey: r.newKey)?.title == r.newText, "改的是被合并藏起来的成员：线索名不动")

        // 飞书来源
        let me = "ou_me"
        let m: [String: Any] = [
            "message_id": "om_rename_1", "msg_type": "text", "create_time": "2026-12-15 10:00",
            "content": "@钟创桂 帮忙看一下日志", "chat_name": "SC236 研发群", "chat_id": "oc_1",
            "chat_type": "group",
            "sender": ["id": "ou_古兆强", "name": "古兆强", "sender_type": "user"],
            "mentions": [["id": me, "key": "@_user_1", "name": "钟创桂"]],
            "message_app_link": "https://applink.feishu.cn/client/chat/open?openChatId=oc_1",
        ]
        let added = FDLarkInbox.ingest(at: [m], dm: [], me: me)
        check(added.count == 1, "收进 1 条飞书消息")
        guard let first = added.first else { return false }
        let lt = FDLarkInbox.todo(first)
        flow.touch(lt)
        let rl = FDTodoRename.rename(lt, to: "帮古兆强看日志")
        check(rl.ok && rl.changed, "飞书来源也能改")
        check(FDLarkInbox.items().first { $0.id == first.id }?.text == rl.newText, "收件箱那条的正文换了")
        check(FDLarkInbox.todos().contains { FDDone.key($0) == rl.newKey }, "清单里是新标题")
        check(flow.issue(rl.newKey) != nil && flow.issue(FDDone.key(lt)) == nil, "卡搬到新主键")
        check(FDKeyPerson.person(for: copy(lt, rl.newText))?.name == "古兆强", "关键角色还是发送人")

        // 线索名同步：手动起的线索名也以代表这次改的为准；已收尾那组的代表也算
        let c2 = copy(c, rc.newText), l2 = copy(lt, rl.newText)
        let tid = th.create(title: "手动起的线索名",
                            members: [FDThreadMember(todo: c2), FDThreadMember(todo: l2)])?.id
        check(tid != nil, "再聚一条线索（名字是手动起的）：一条已完成、一条还在进行中")
        if let tid {
            check(th.thread(id: tid)?.titleManual == true, "准备：线索名是手动起的")
            let r3 = FDTodoRename.rename(l2, to: "帮古兆强看日志（已回复）")
            check(r3.ok && r3.changed, "改进行中那组的代表")
            check(th.thread(id: tid)?.title == r3.newText, "手动起的线索名也以这次改的为准")
            check(th.thread(id: tid)?.notes.contains { $0.text.contains("原「手动起的线索名」") } == true,
                  "旧线索名记进备注")
            let r4 = FDTodoRename.rename(c2, to: "周报已发，客户确认收到")
            check(r4.ok && r4.changed, "改已收尾那组的代表")
            check(th.thread(id: tid)?.title == r4.newText, "已收尾那组的代表改了，线索名也同步")
            // 补同步入口（--threads-sync-renamed）：把线索名改回旧的再跑一次，按卡上的新标题补回来
            th.rename(id: tid, title: "旧名字")
            check(th.thread(id: tid)?.title == "旧名字", "准备：线索名先改回旧的")
            let n = FDTodoThreads.syncRenamedTitles()
            check(n == 1 && th.thread(id: tid)?.title == r4.newText,
                  "补同步：线索名按最近一次改的标题补回来（\(n) 条）")
        }

        // 没改动的返回
        let same = FDTodoRename.rename(copy(b, rb2.newText), to: rb2.newText)
        check(same.ok && !same.changed, "标题没变：不动")
        return ok
    }
}
