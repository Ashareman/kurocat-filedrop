//
//  FDThreadNaming.swift
//  KuroCat
//
//  线索的名字：每次聚合（飞书消息并进来、手动并入、看板上拖到一起）都按成员待办的内容重新起一个。
//
//  · 先落一个本地名（型号 / 英文词 + 最有信息量的一句中文），界面马上有东西看
//  · 再让模型（~/.filedrop/llm.json 里配的那个）起一个更准的，回来后替换
//  · 模型不可用、超时、答非所问：保留本地名，不阻塞任何东西
//  · 只用 Foundation，Windows 客户端同样能用
//
//  豆包（办公模式）· 2026-12-14 新增
//

import Foundation

enum FDThreadNaming {

    /// 模型起名总开关（自检里关掉，保证离线可跑；也可用环境变量 KUROCAT_THREAD_NAME=local 关掉）
    static var useModel = true

    /// 一次起名任务：给哪条线索起、起完对不对得上号
    struct Job {
        let id: String
        let seq: Int
        let members: [FDThreadMember]
        let notes: [FDThreadNote]
        let urgent: Bool
    }

    // MARK: - 本地兜底名

    /// 句首的客套话（长的在前）：剥掉之后剩下的才是这件事本身
    private static let leadFillers = [
        "麻烦你", "麻烦", "辛苦你", "辛苦", "帮忙", "请你", "请", "抓紧", "尽快", "赶紧", "立马", "马上",
        "立刻", "现在", "今天", "明天", "昨天", "刚才", "我们", "你们", "他们", "大家", "各位", "同事",
        "老师", "领导", "老板", "你好", "您好", "收到", "好的", "明白", "了解", "知道", "谢谢", "感谢",
        "那个", "这个", "就是", "然后", "另外", "还有", "以及", "关于", "对于", "目前", "暂时", "稍后",
        "回头", "晚点", "一下", "一些", "一个", "一条", "一起", "一直", "一样", "需要", "应该", "已经",
        "正在", "可以", "可能", "如果", "因为", "所以", "但是",
    ]

    /// 句首单个的虚字（代词 / 语气词 / 连词 / 把被给让请）。
    /// 「不 / 没 / 无」不在里面：否定词剥掉意思就反了
    private static let leadChars: Set<Character> = Set("的了是在我你他她它这那和就都也还又把被给让请吗呢吧啊哦嗯个位条次但而且或及于们再先已".map { $0 })

    /// 句尾的语气词
    private static let tailParticles: Set<Character> = Set("了呢吧吗啊哦嗯的呀啦嘛哈喔".map { $0 })

    /// 太长的片段按这些字再切一刀
    private static let midBreaks: Set<Character> = Set("的了是在和就都也还又把被给让请但而且或及于".map { $0 })

    /// 去掉句首客套话与句尾语气词
    static func trim(_ s: String) -> String {
        var t = s
        var changed = true
        while changed {
            changed = false
            for f in leadFillers where t.hasPrefix(f) && t.count > f.count + 1 {
                t = String(t.dropFirst(f.count))
                changed = true
            }
            if let f = t.first, leadChars.contains(f), t.count > 2 {
                t = String(t.dropFirst())
                changed = true
            }
            if let l = t.last, tailParticles.contains(l), t.count > 2 {
                t = String(t.dropLast())
                changed = true
            }
        }
        return t
    }

    /// 一段话里的中文片段：型号 / 英文 / 标点都当分隔
    static func phrases(_ text: String) -> [String] {
        var out: [String] = []
        var run = ""
        func flush() {
            let s = trim(run)
            run = ""
            guard s.count >= 2 else { return }
            if s.count <= 10 { out.append(s); return }
            var cur = ""
            for ch in s {
                if midBreaks.contains(ch), cur.count >= 2 {
                    let t = trim(cur)
                    if t.count >= 2 { out.append(t) }
                    cur = ""
                } else {
                    cur.append(ch)
                }
            }
            let t = trim(cur)
            if t.count >= 2 { out.append(t) }
        }
        for ch in text {
            if let v = ch.unicodeScalars.first?.value, v >= 0x4E00, v <= 0x9FFF {
                run.append(ch)
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    /// 本地名：型号 / 出现多次的英文词 + 最有信息量的一句中文
    static func local(_ members: [FDThreadMember]) -> String {
        guard !members.isEmpty else { return "" }
        // 型号（sc236 这种）分量最重；普通英文词要在两条以上待办里都出现过才算数
        // （只在一个成员里出现一次的 adb、etc 多半是噪音）
        var freq: [String: (w: Double, n: Int)] = [:]
        for m in members {
            for (k, w) in FDThreadKeys.tokens(m.text) where w >= 2.0 {
                var e = freq[k] ?? (w, 0)
                e.w = max(e.w, w)
                e.n += 1
                freq[k] = e
            }
        }
        let terms = freq
            .filter { $0.value.w >= 3.0 || $0.value.n >= 2 }
            .sorted { a, b in
                let sa = a.value.w * Double(a.value.n), sb = b.value.w * Double(b.value.n)
                return sa == sb ? a.key < b.key : sa > sb
            }
            .prefix(2)
            .map { $0.key.uppercased() }

        var phrase = ""
        var best = 0
        for m in members {
            for p in phrases(m.text) {
                let s = FDThreadKeys.tokens(p).count
                if s > best { best = s; phrase = p }
            }
        }

        var parts = terms
        if !phrase.isEmpty { parts.append(phrase) }
        var title = parts.joined(separator: " · ")
        if title.isEmpty { title = FDThreadKeys.autoTitle(members[0].text) }
        if title.count > 22 { title = String(title.prefix(21)) + "…" }
        return title
    }

    // MARK: - 模型起名

    /// 排队：urgent 的插到队首（看板上拖到一起，马上要看到名字）；同一时间最多两个在飞
    private static let lock = NSLock()
    private static var jobs: [Job] = []
    private static var running = 0
    private static var downUntil = Date.distantPast
    private static let maxRunning = 2

    static func request(id: String, seq: Int, members: [FDThreadMember], notes: [FDThreadNote], urgent: Bool) {
        guard useModel, members.count >= 2 else { return }
        guard ProcessInfo.processInfo.environment["KUROCAT_THREAD_NAME"] != "local" else { return }
        guard FDLLMConfig.load().enabled else { return }
        let job = Job(id: id, seq: seq, members: members, notes: notes, urgent: urgent)
        lock.lock()
        jobs.removeAll { $0.id == id }            // 同一条线索只留最新的一次
        if urgent { jobs.insert(job, at: 0) } else { jobs.append(job) }
        pumpLocked()
        lock.unlock()
    }

    private static func pumpLocked() {
        while running < maxRunning, !jobs.isEmpty {
            let j = jobs.removeFirst()
            running += 1
            DispatchQueue.global(qos: .utility).async { run(j) }
        }
    }

    /// 队列里还有活吗（命令行等它跑完）
    static func busy() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return running > 0 || !jobs.isEmpty
    }

    private static func run(_ j: Job) {
        var result: String?
        var failed = false
        lock.lock()
        let down = Date() < downUntil
        lock.unlock()
        if !down, FDLLM.available {
            let raw = FDLLM.ask(prompt(j.members, notes: j.notes), timeout: 14)
            result = raw.flatMap { clean($0) }
            failed = result == nil
            FDAISkills.noteCall(FDAISkillID.threadNaming, ok: result != nil)
            if failed, let raw {
                FDAISkills.noteFailure(FDAISkillID.threadNaming,
                                       input: j.members.prefix(3).map { $0.text }.joined(separator: " / "),
                                       output: raw, why: "不像名字")
            }
        }
        lock.lock()
        running -= 1
        if failed {
            // 失败一次歇 5 分钟、清掉排队，别让一堆注定超时的请求把队列堵死
            downUntil = Date().addingTimeInterval(300)
            jobs.removeAll()
        }
        pumpLocked()
        lock.unlock()
        if let name = result {
            FDTodoThreads.shared.applyModelName(id: j.id, seq: j.seq, name: name)
        }
    }

    /// 提示词
    static func prompt(_ members: [FDThreadMember], notes: [FDThreadNote]) -> String {
        var lines: [String] = []
        for (i, m) in members.prefix(12).enumerated() {
            let who = m.who.isEmpty ? m.source : m.who
            lines.append("\(i + 1). [\(who)] \(body(m.text))")
        }
        var extra: [String] = []
        for n in notes.filter({ $0.kind == "note" }).suffix(4) {
            extra.append("补充：" + body(n.text))
        }
        let more = members.count > 12 ? "（另有 \(members.count - 12) 条没列出来）\n" : ""
        return """
        你是待办整理助手。下面是同一个人的同一件事上的几条消息或待办，请给这件事起一个名字，方便在看板上一眼认出来。

        操作规范（必须遵守）：
        \(FDAISkills.block(FDAISkillID.threadNaming))

        内容：
        \(lines.joined(separator: "\n"))
        \(more)\(extra.joined(separator: "\n"))

        名字：
        """
    }

    /// 给模型看的正文：去掉开头的 @某某、压掉换行、太长截断
    private static func body(_ s: String) -> String {
        var t = s
        while t.hasPrefix("@") {
            guard let sp = t.firstIndex(where: { $0 == " " || $0 == "\n" || $0 == "\t" }) else { break }
            t = String(t[t.index(after: sp)...])
        }
        t = t.replacingOccurrences(of: "\n", with: " ")
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 90 ? String(t.prefix(90)) + "…" : t
    }

    /// 清洗模型输出：只留第一行，去掉「名字：」前缀、引号、编号和句尾标点；不像名字的作废
    static func clean(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let nl = t.firstIndex(of: "\n") { t = String(t[..<nl]) }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["名字：", "名字:", "名称：", "名称:", "标题：", "标题:", "答：", "答:"] where t.hasPrefix(p) {
            t = String(t.dropFirst(p.count))
        }
        // 模型有时会给编号或项目符号
        if let r = t.range(of: "^[0-9]{1,2}[.、)）]\\s*", options: .regularExpression) {
            t = String(t[r.upperBound...])
        }
        for p in ["- ", "• ", "* ", "· "] where t.hasPrefix(p) {
            t = String(t.dropFirst(p.count))
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "「」『』“”\"'《》【】()（）[]<> \t"))
        while let l = t.last, "。.！!？?：:，,、；;…~".contains(l) { t = String(t.dropLast()) }
        t = t.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2, t.count <= 30 else { return nil }
        // 泛词不算名字（「无法开机」这种是正经名字，不在拒绝列表里）
        for j in ["待办", "事项", "问题", "事情", "任务"] where t == j || (t.hasPrefix(j) && t.count <= j.count + 1) {
            return nil
        }
        // 模型在道歉 / 拒答
        for r in ["抱歉", "对不起", "我无法", "无法完成", "无法生成", "无法确定", "无法判断",
                  "我不知道", "不清楚", "请提供", "需要更多", "作为AI", "作为一个"] where t.contains(r) {
            return nil
        }
        return softCut(t)
    }

    /// 模型话多了：最多留 18 个字，尽量断在虚词 / 空格处，别把词劈成两半
    static func softCut(_ s: String, limit: Int = 18) -> String {
        guard s.count > limit else { return s }
        let head = String(s.prefix(limit))
        for mark in ["与", "和", "的", "、", " ", "及", "或"] {
            if let r = head.range(of: mark, options: .backwards),
               head.distance(from: head.startIndex, to: r.lowerBound) >= 6 {
                return String(head[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        return head
    }
}
