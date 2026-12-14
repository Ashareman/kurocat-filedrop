//
//  FDLarkRole.swift
//  飞书登录后的岗位识别与推荐。
//  飞书通讯录读不到部门与职务，所以靠「群名 + 本人发言 + 本地知识库」这些能拿到的线索，
//  先交给模型推断，模型不可用时退回关键词规则。结果写进画像，并给出具体建议。
//
//  豆包（办公模式）· 2026-12-10 新增
//

import Foundation

enum FDLarkRole {

    // MARK: 结果

    struct Rec {
        var title = ""
        var detail = ""

        init() {}
        init(dict: [String: Any]) {
            title = FDLark.str(dict["title"]) ?? ""
            detail = FDLark.str(dict["detail"]) ?? ""
        }
        var dict: [String: Any] { ["title": title, "detail": detail] }
    }

    struct Report {
        var ok = false
        var message = ""
        var by = "rule"              // llm | rule
        var confidence = "mid"       // high | mid | low
        var fields: [String: String] = [:]
        var evidence: [String] = []
        var recommendations: [Rec] = []
        var kept: [String] = []      // 识别值与人手填的不一致时，保留了人手的
        var recognizedAt = ""

        init() {}

        init(dict: [String: Any]) {
            ok = true
            by = FDLark.str(dict["by"]) ?? "rule"
            confidence = FDLark.str(dict["confidence"]) ?? "mid"
            fields = (dict["fields"] as? [String: String]) ?? [:]
            evidence = (dict["evidence"] as? [String]) ?? []
            recommendations = ((dict["recommendations"] as? [[String: Any]]) ?? []).map { Rec(dict: $0) }
            kept = (dict["kept"] as? [String]) ?? []
            recognizedAt = FDLark.str(dict["recognized_at"]) ?? ""
        }

        var dict: [String: Any] {
            ["by": by, "confidence": confidence, "fields": fields, "evidence": evidence,
             "recommendations": recommendations.map { $0.dict },
             "kept": kept, "recognized_at": recognizedAt]
        }

        var confidenceText: String {
            ["high": "把握大", "mid": "有一定把握", "low": "线索少"][confidence] ?? confidence
        }
    }

    /// 上一次的识别结果（面板打开时先显示它）
    static func last() -> Report {
        let d = FDLark.section("recognition")
        return d.isEmpty ? Report() : Report(dict: d)
    }

    /// 面板里可以直接改的字段（基本信息由飞书账号带过来，不在这里）
    static let editableKeys = ["dept1", "dept2", "dept3", "jobTitle", "jobLevel", "manager",
                               "productLines", "customers", "techDomains", "tools", "focus",
                               "expect", "learnKind", "learnGoal", "learnDeadline"]

    // MARK: 线索

    struct Signals {
        var chatNames: [String] = []
        var myLines: [String] = []
        var activeChats: [String] = []
        var customers: [String] = []
    }

    static func gather(_ me: FDLarkIdentity) -> Signals {
        var s = Signals()
        let chats = FDLark.chats()
        s.chatNames = chats.map { $0.name }
        var counts: [String: Int] = [:]
        for c in chats.prefix(8) {
            let msgs = FDLark.messages(chatID: c.id, pages: 1, pageSize: 50)
            var n = 0
            for m in msgs {
                guard FDLark.senderID(m) == me.openID else { continue }
                let text = FDLark.cleanMessage(m["content"])
                guard text.count >= 6 else { continue }
                s.myLines.append("[\(c.name)] \(String(text.prefix(120)))")
                n += 1
                if n >= 6 { break }
            }
            counts[c.name] = n
        }
        s.activeChats = counts.sorted { $0.value > $1.value }.map { $0.key }
        s.customers = FDLark.knownCustomers()
        return s
    }

    // MARK: 识别

    /// 同步版（后台队列与命令行用）
    static func recognizeSync() -> Report {
        let me = FDLarkAccount.me()
        guard me.isLoggedIn else {
            var r = Report()
            r.message = "先登录飞书"
            return r
        }
        let s = gather(me)
        var r = llmInfer(s, me) ?? ruleInfer(s, me)
        r.recognizedAt = FDLark.isoNow()
        apply(r, me: me)
        FD.log("岗位识别：\(r.by) / \(r.confidence) / \(r.fields["jobTitle"] ?? "（没识别出岗位）")")
        return r
    }

    static func recognize(completion: @escaping (Report) -> Void) {
        FDLark.queue.async {
            let r = recognizeSync()
            DispatchQueue.main.async { completion(r) }
        }
    }

    private static func llmInfer(_ s: Signals, _ me: FDLarkIdentity) -> Report? {
        guard FDLLMConfig.load().enabled else { return nil }
        let p = FDProfile.load()
        let existing = p.fields.filter { !$0.value.lkTrim.isEmpty }
            .map { "\(FDProfileData.label($0.key))：\($0.value)" }.joined(separator: "；")
        let prompt = """
        你是企业知识库的岗位识别助手。下面是某位员工在飞书和本地知识库里的线索，请推断他的部门、岗位和职业信息，并给出建议。

        身份：姓名 \(me.name)；邮箱 \(me.email)；城市 \(me.city.isEmpty ? "未知" : me.city)；工位 \(me.workStation.isEmpty ? "未知" : me.workStation)
        所在飞书群（\(s.chatNames.count) 个）：\(s.chatNames.prefix(40).joined(separator: "、"))
        本人最近在群里说的话（\(s.myLines.count) 条）：
        \(s.myLines.prefix(40).joined(separator: "\n"))
        本地知识库的客户项目：\(s.customers.isEmpty ? "（没有）" : s.customers.joined(separator: "、"))
        公司部门候选（只能从这里选，没有合适的就留空，不要编造）：\(FDProfile.orgList("departments").joined(separator: "、"))
        公司产品线候选：\(FDProfile.orgList("product_lines").joined(separator: "、"))
        已有画像（可能为空）：\(existing.isEmpty ? "（空）" : existing)

        硬约束：customers 只能从上面的客户名单里挑；productLines 只能从产品线候选里挑

        操作规范（必须遵守）：
        \(FDAISkills.block(FDAISkillID.larkRole))

        只输出一个 JSON，不要任何解释：
        {"confidence":"high|mid|low","dept1":"","dept2":"","dept3":"","jobTitle":"","jobLevel":"","manager":"","productLines":"","customers":"","techDomains":"","tools":"","focus":"","expect":"","learnKind":"语言|编程|工具|其他","learnGoal":"","learnDeadline":"","evidence":[""],"recommendations":[{"title":"","detail":""}]}
        """
        guard let text = FDLLM.ask(prompt, timeout: 60) else {
            FDAISkills.noteCall(FDAISkillID.larkRole, ok: false)
            return nil
        }
        guard let d = FDLLM.extractJSON(text),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            FDAISkills.noteCall(FDAISkillID.larkRole, ok: false)
            FDAISkills.noteFailure(FDAISkillID.larkRole, input: s.chatNames.prefix(5).joined(separator: "、"),
                                   output: text, why: "不是 JSON")
            return nil
        }
        FDAISkills.noteCall(FDAISkillID.larkRole, ok: true)

        var r = Report()
        r.ok = true
        r.by = "llm"
        r.confidence = ["high", "mid", "low"].contains(FDLark.str(o["confidence"])) ? (FDLark.str(o["confidence"]) ?? "mid") : "mid"
        for key in ["dept1", "dept2", "dept3", "jobTitle", "jobLevel", "manager",
                    "productLines", "customers", "techDomains", "tools", "focus",
                    "expect", "learnKind", "learnGoal", "learnDeadline"] {
            let v = (FDLark.str(o[key]) ?? "").lkTrim
            if !v.isEmpty, v != "null" { r.fields[key] = String(v.prefix(200)) }
        }
        r.evidence = ((o["evidence"] as? [Any]) ?? []).compactMap { FDLark.str($0) }.map { String($0.prefix(120)) }
        r.recommendations = ((o["recommendations"] as? [[String: Any]]) ?? []).prefix(5).map {
            var rec = Rec(dict: $0)
            rec.title = String(rec.title.prefix(24))
            rec.detail = String(rec.detail.prefix(120))
            return rec
        }
        guard !r.fields.isEmpty else { return nil }
        r.message = "识别完成（模型）"
        return r
    }

    /// 模型不可用时的关键词规则
    static func ruleInfer(_ s: Signals, _ me: FDLarkIdentity) -> Report {
        var r = Report()
        r.ok = true
        r.by = "rule"
        let names = s.chatNames.joined(separator: "\n")
        let lines = s.myLines.joined(separator: "\n")
        let blob = names + "\n" + lines
        func hits(_ kws: [String]) -> Int {
            kws.reduce(0) { $0 + names.components(separatedBy: $1).count - 1
                              + lines.components(separatedBy: $1).count - 1 }
        }
        let rules: [(kws: [String], title: String, dept: String, tech: String, learn: (String, String))] = [
            (["FAE", "现场应用", "客户支持", "技术支持", "客户技术"], "FAE 现场应用工程师",
             "客户技术支持", "射频天线、认证合规、协议栈", ("语言", "能用英语独立开客户周会")),
            (["销售", "商务", "BD", "客户经理", "营销"], "销售 / 大客户经理",
             "营销中心", "客户关系、商务谈判", ("语言", "商务英语谈判")),
            (["研发", "驱动", "软件", "固件", "BSP", "内核"], "研发工程师",
             "", "驱动开发、协议栈", ("编程", "用 Python 处理日志与数据")),
            (["测试", "QA", "验证", "可靠性"], "测试工程师",
             "", "测试验证、自动化", ("编程", "写自动化测试脚本")),
            (["产品", "PM", "规划", "竞品"], "产品经理",
             "", "产品规划、竞品分析", ("工具", "用好数据分析工具")),
            (["HR", "人事", "行政", "财务", "法务"], "职能岗位",
             "", "", ("工具", "用好飞书自动化"))
        ]
        var best = rules[0], bestHits = 0
        for rule in rules {
            let h = hits(rule.kws)
            if h > bestHits { best = rule; bestHits = h }
        }
        var f: [String: String] = [:]
        if bestHits > 0 {
            f["jobTitle"] = best.title
            if let d = FDProfile.orgList("departments").first(where: { $0.contains(best.dept) }) {
                f["dept2"] = d
            }
            if !best.tech.isEmpty { f["techDomains"] = best.tech }
            if !best.learn.1.isEmpty { f["learnKind"] = best.learn.0; f["learnGoal"] = best.learn.1 }
            r.evidence.append("群名和本人发言里「\(best.kws[0])」一类词出现 \(bestHits) 次")
            r.confidence = bestHits >= 6 ? "high" : "mid"
        } else {
            r.confidence = "low"
            r.evidence.append("群名和发言里没找到明显的岗位关键词")
        }
        let lineHit = FDProfile.orgList("product_lines").filter { l in
            let short = l.components(separatedBy: " ").first ?? l
            return blob.contains(l) || (short.count >= 3 && blob.localizedCaseInsensitiveContains(short))
        }
        if !lineHit.isEmpty {
            f["productLines"] = lineHit.joined(separator: "、")
            r.evidence.append("产品线「\(lineHit.joined(separator: "、"))」出现在群名或发言里")
        }
        let custHit = s.customers.filter { blob.localizedCaseInsensitiveContains($0) }
        if !custHit.isEmpty {
            f["customers"] = custHit.joined(separator: "、")
            r.evidence.append("知识库客户「\(custHit.joined(separator: "、"))」在飞书里被提到")
        }
        let tools = ["adb", "QXDM", "示波器", "Python", "Obsidian", "逻辑分析仪", "频谱仪",
                     "串口", "Git", "JIRA", "Excel", "万用表", "Linux"]
            .filter { blob.localizedCaseInsensitiveContains($0) }
        if !tools.isEmpty { f["tools"] = tools.joined(separator: "、") }
        if let top = custHit.first { f["focus"] = "把 \(top) 的项目资料与待办理顺" }
        f["expect"] = "把飞书里的技术结论和客户信息自动收进知识库，生成待办和 FAQ"
        r.fields = f

        var recs: [Rec] = []
        if !s.activeChats.isEmpty {
            var rec = Rec()
            rec.title = "盯紧这几个群"
            rec.detail = "你在「\(s.activeChats.prefix(3).joined(separator: "」「"))」里说话最多，吸收消息时优先扫它们。"
            recs.append(rec)
        }
        if !custHit.isEmpty {
            var rec = Rec()
            rec.title = "补齐客户资料"
            rec.detail = "知识库里 \(custHit.prefix(3).joined(separator: "、")) 还有没勾的待办，先清掉再接新需求。"
            recs.append(rec)
        }
        var todo = Rec()
        todo.title = "待办进飞书"
        todo.detail = "把待办同步到「KuroCat 待办」多维表格，转办、勾选、周报都有记录。"
        recs.append(todo)
        r.recommendations = recs
        r.message = "识别完成（关键词规则，模型不可用）"
        return r
    }

    // MARK: 写进画像

    /// 识别结果合并进画像：空字段直接填；上次也是识别填的跟着更新；人手改过的不覆盖。
    @discardableResult
    static func apply(_ r: Report, me: FDLarkIdentity) -> (profile: FDProfileData, note: URL?) {
        var p = FDProfile.load()
        if !me.cnName.isEmpty { p.name = me.cnName }
        if !me.latinName.isEmpty { p.enName = me.latinName }
        if !me.email.isEmpty { p.email = me.email }
        if !me.city.isEmpty { p.city = me.city }

        var filled = Set(FDLark.section("recognition")["filled_keys"] as? [String] ?? [])
        var kept: [String] = []
        for (k, v) in r.fields where !v.lkTrim.isEmpty && FDProfileData.label(k) != k {
            let cur = p.value(k)
            if cur.isEmpty {
                p.set(k, v); filled.insert(k)
            } else if filled.contains(k) {
                p.set(k, v)
            } else if cur != v {
                kept.append("\(FDProfileData.label(k))：保留你改过的「\(cur)」，这次识别为「\(v)」")
                // 豆包（办公模式）· 2026-12-14：你手填的值和模型这次识别的不一样 = 一次纠正
                FDAISkills.noteCorrection(FDAISkillID.larkRole, input: "画像字段「\(FDProfileData.label(k))」",
                                          ai: v, user: cur)
            }
        }
        p.updatedAt = FDLark.isoNow()
        p.saved = true
        FDProfile.save(p)
        let note = FDProfile.writeNote(p, by: "飞书登录 · 岗位识别")

        var d = r.dict
        d["kept"] = kept
        d["filled_keys"] = Array(filled)
        FDLark.setSection("recognition", d)
        return (p, note)
    }

    /// 面板里手动修正：改过的字段以后不再被识别覆盖
    @discardableResult
    static func saveManual(_ fields: [String: String]) -> URL? {
        var p = FDProfile.load()
        var sec = FDLark.section("recognition")
        var filled = Set(sec["filled_keys"] as? [String] ?? [])
        var corrected: [(String, String, String)] = []
        for (k, v) in fields where FDProfileData.label(k) != k {
            let old = p.value(k)
            let nv = v.lkTrim
            // 豆包（办公模式）· 2026-12-14：模型填过的字段被你改掉 = 一次纠正
            if filled.contains(k), !nv.isEmpty, old != nv {
                corrected.append((FDProfileData.label(k), old, nv))
            }
            p.set(k, nv)
        }
        p.updatedAt = FDLark.isoNow()
        p.saved = true
        FDProfile.save(p)
        for k in fields.keys { filled.remove(k) }
        sec["filled_keys"] = Array(filled)
        FDLark.setSection("recognition", sec)
        for c in corrected {
            FDAISkills.noteCorrection(FDAISkillID.larkRole, input: "画像字段「\(c.0)」", ai: c.1, user: c.2)
        }
        return FDProfile.writeNote(p, by: "手动修正")
    }
}
