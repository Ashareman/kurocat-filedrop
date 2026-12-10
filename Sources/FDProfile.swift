//
//  FDProfile.swift
//  画像数据层：落两处 —— ~/.filedrop/profile.json（程序自己读）与知识库里的一篇笔记（固化成个人风格）。
//  画像不再由人填表：飞书登录后由 FDLarkRole 识别岗位并写入，这里只管存取与笔记。
//  空字段不进笔记，也不进模型提示词。
//
//  豆包（办公模式）· 2026-12-09 新增
//  豆包（办公模式）· 2026-12-10：去掉画像表单窗口，改为飞书登录识别后写入
//

import AppKit

// MARK: - 数据

struct FDProfileData {
    // 基本信息
    var name = ""            // 姓名
    var enName = ""          // 英文名 / 花名
    var employeeNo = ""      // 工号
    var email = ""           // 邮箱
    var city = ""            // 办公地点

    // 组织架构
    var dept1 = ""           // 一级部门
    var dept2 = ""           // 二级部门
    var dept3 = ""           // 三级部门
    var jobTitle = ""        // 岗位
    var jobLevel = ""        // 职级
    var manager = ""         // 直接上级

    // 职业信息（5 项）
    var productLines = ""    // ① 负责的产品线 / 模组
    var customers = ""       // ② 主要客户 / 行业
    var techDomains = ""     // ③ 核心技术域 / 专长
    var tools = ""           // ④ 常用工具
    var focus = ""           // ⑤ 当前工作重点

    // 期望与目标
    var expect = ""          // 希望工具帮到你什么
    var learnKind = ""       // 学习目标类型：语言 / 编程 / 工具 / 其他
    var learnGoal = ""       // 学习目标
    var learnDeadline = ""   // 期限

    var updatedAt = ""       // ISO8601
    var saved = false        // true = 点过保存；false = 点过「以后再说」

    /// 字段名 → 取值，存盘与读取都用它，省得手写两遍
    var fields: [(key: String, value: String)] {
        [
            ("name", name), ("enName", enName), ("employeeNo", employeeNo),
            ("email", email), ("city", city),
            ("dept1", dept1), ("dept2", dept2), ("dept3", dept3),
            ("jobTitle", jobTitle), ("jobLevel", jobLevel), ("manager", manager),
            ("productLines", productLines), ("customers", customers),
            ("techDomains", techDomains), ("tools", tools), ("focus", focus),
            ("expect", expect), ("learnKind", learnKind),
            ("learnGoal", learnGoal), ("learnDeadline", learnDeadline)
        ]
    }

    var isEmpty: Bool { fields.allSatisfy { $0.value.trimmed.isEmpty } }

    /// 按 key 读一个字段（识别结果往画像里合并时用）
    func value(_ key: String) -> String {
        switch key {
        case "name": return name
        case "enName": return enName
        case "employeeNo": return employeeNo
        case "email": return email
        case "city": return city
        case "dept1": return dept1
        case "dept2": return dept2
        case "dept3": return dept3
        case "jobTitle": return jobTitle
        case "jobLevel": return jobLevel
        case "manager": return manager
        case "productLines": return productLines
        case "customers": return customers
        case "techDomains": return techDomains
        case "tools": return tools
        case "focus": return focus
        case "expect": return expect
        case "learnKind": return learnKind
        case "learnGoal": return learnGoal
        case "learnDeadline": return learnDeadline
        default: return ""
        }
    }

    mutating func set(_ key: String, _ v: String) {
        switch key {
        case "name": name = v
        case "enName": enName = v
        case "employeeNo": employeeNo = v
        case "email": email = v
        case "city": city = v
        case "dept1": dept1 = v
        case "dept2": dept2 = v
        case "dept3": dept3 = v
        case "jobTitle": jobTitle = v
        case "jobLevel": jobLevel = v
        case "manager": manager = v
        case "productLines": productLines = v
        case "customers": customers = v
        case "techDomains": techDomains = v
        case "tools": tools = v
        case "focus": focus = v
        case "expect": expect = v
        case "learnKind": learnKind = v
        case "learnGoal": learnGoal = v
        case "learnDeadline": learnDeadline = v
        default: break
        }
    }

    /// 字段名 → 中文名（界面与日志里显示用）
    static func label(_ key: String) -> String {
        [
            "name": "姓名", "enName": "英文名 / 花名", "employeeNo": "工号", "email": "邮箱",
            "city": "办公地点", "dept1": "一级部门", "dept2": "二级部门", "dept3": "三级部门",
            "jobTitle": "岗位", "jobLevel": "职级", "manager": "直接上级",
            "productLines": "负责的产品线 / 模组", "customers": "主要客户 / 行业",
            "techDomains": "核心技术域 / 专长", "tools": "常用工具", "focus": "当前工作重点",
            "expect": "希望工具帮到我", "learnKind": "学习目标类型",
            "learnGoal": "学习目标", "learnDeadline": "学习期限"
        ][key] ?? key
    }

    init() {}

    /// 容错读取：缺哪个键就用空串，不因为少字段整个画像读不出来
    init(dict: [String: Any]) {
        func s(_ k: String) -> String { (dict[k] as? String)?.trimmed ?? "" }
        name = s("name"); enName = s("enName"); employeeNo = s("employeeNo")
        email = s("email"); city = s("city")
        dept1 = s("dept1"); dept2 = s("dept2"); dept3 = s("dept3")
        jobTitle = s("jobTitle"); jobLevel = s("jobLevel"); manager = s("manager")
        productLines = s("productLines"); customers = s("customers")
        techDomains = s("techDomains"); tools = s("tools"); focus = s("focus")
        expect = s("expect"); learnKind = s("learnKind")
        learnGoal = s("learnGoal"); learnDeadline = s("learnDeadline")
        updatedAt = s("updatedAt")
        saved = (dict["saved"] as? Bool) ?? false
    }

    func toDict() -> [String: Any] {
        var d: [String: Any] = [:]
        for f in fields { d[f.key] = f.value }
        d["updatedAt"] = updatedAt
        d["saved"] = saved
        return d
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// 表格单元格里不能有换行和竖线
    var cell: String {
        trimmed
            .replacingOccurrences(of: "|", with: "｜")
            .replacingOccurrences(of: "\n", with: " ")
    }
    /// 提示词里压成一行；每行末尾的标点去掉再用「；」接，避免出现「，；」
    var oneLine: String {
        trimmed
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { s -> String in
                var t = s
                while let l = t.last, "，、；,;。".contains(l) { t.removeLast() }
                return t
            }
            .filter { !$0.isEmpty }
            .joined(separator: "；")
    }
}

// MARK: - 存取

enum FDProfile {

    /// 画像落盘位置。`FILEDROP_PROFILE` 只给测试用，指向别处就不会动真实画像。
    static var file: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_PROFILE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FD.state.appendingPathComponent("profile.json")
    }

    /// 部门候选表；`~/.filedrop/org.json` 不存在时写一份默认的（可自己改）
    static var orgFile: URL { FD.state.appendingPathComponent("org.json") }

    /// 知识库里的画像笔记。文件名固定，换名字不会留下旧文件。
    static var noteURL: URL {
        FD.vault.appendingPathComponent("95_管理/用户画像/笔记-用户画像.md")
    }

    static func load() -> FDProfileData {
        guard let d = try? Data(contentsOf: file),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            return FDProfileData()
        }
        return FDProfileData(dict: o)
    }

    @discardableResult
    static func save(_ p: FDProfileData) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = try? JSONSerialization.data(withJSONObject: p.toDict(),
                                                  options: [.prettyPrinted, .sortedKeys]) else { return false }
        do {
            try d.write(to: file, options: .atomic)
            return true
        } catch {
            FD.log("画像保存失败：\(error.localizedDescription)")
            return false
        }
    }

    // MARK: 部门候选

    static let defaultOrg: [String: Any] = [
        "company": "深圳市广和通无线股份有限公司",
        "source": "2026-12-09 由飞书群名称确认；当前账号的通讯录权限读不到部门名称与层级，层级关系未核实。直接改本文件即可补充。",
        "updated": "2026-12-09",
        "departments": [
            "营销中心 Marketing & Sales Center",
            "客户技术支持部 Customer Technical Support Dept.",
            "中国区客户技术支持部 Domestic Customer Technical Support Dept.",
            "大客户支持部 Key Account Support Department"
        ],
        "product_lines": ["SOC 智能模组", "MTC", "MBB", "AIC AI 算力模组"],
        "product_lines_source": "知识库 95_管理/归档规范 第 1 节的四条产品线"
    ]

    static func org() -> [String: Any] {
        let fm = FileManager.default
        if let d = try? Data(contentsOf: orgFile),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            return o
        }
        try? fm.createDirectory(at: orgFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: defaultOrg,
                                              options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: orgFile, options: .atomic)
        }
        return defaultOrg
    }

    static func orgList(_ key: String) -> [String] {
        (org()[key] as? [String]) ?? []
    }

    // MARK: 个人风格（喂给模型的口径）

    /// 空画像返回空串，调用方直接拼进 prompt 即可
    static func stylePrompt(_ p: FDProfileData? = nil) -> String {
        let p = p ?? load()
        var lines: [String] = []
        func add(_ k: String, _ v: String) {
            let t = v.oneLine
            if !t.isEmpty { lines.append("- \(k)：\(t)") }
        }
        let n = p.name.trimmed, e = p.enName.trimmed
        add("姓名", n.isEmpty ? e : (e.isEmpty ? n : "\(n)（\(e)）"))
        add("部门", [p.dept1, p.dept2, p.dept3].filter { !$0.trimmed.isEmpty }.joined(separator: " / "))
        add("岗位", [p.jobTitle, p.jobLevel].filter { !$0.trimmed.isEmpty }.joined(separator: " · "))
        add("负责产品线", p.productLines)
        add("主要客户/行业", p.customers)
        add("技术专长", p.techDomains)
        add("常用工具", p.tools)
        add("当前重点", p.focus)
        add("希望工具帮忙", p.expect)
        add("学习目标", [p.learnKind, p.learnGoal,
                         p.learnDeadline.trimmed.isEmpty ? "" : "期限 \(p.learnDeadline.trimmed)"]
            .filter { !$0.trimmed.isEmpty }.joined(separator: " · "))
        guard !lines.isEmpty else { return "" }
        return "【用户画像】回答时据此调整口径、举例和详略，不要复述这一段：\n" + lines.joined(separator: "\n")
    }

    // MARK: 写进知识库

    static func today() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df.string(from: Date())
    }

    /// 把画像写成知识库笔记；返回写出的路径，失败返回 nil。
    /// 正文物案整体重写，「变更记录」只追加，不动别人留下的行。
    @discardableResult
    static func writeNote(_ p: FDProfileData, by: String = "用户画像") -> URL? {
        let fm = FileManager.default
        let url = noteURL
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let old = try? String(contentsOf: url, encoding: .utf8)
        var history: [String] = []
        if let old, let r = old.range(of: "## 变更记录") {
            for line in old[r.upperBound...].split(separator: "\n") {
                let s = line.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("- ") { history.append(s) }
            }
        }
        history.append("- \(today())｜KuroCat（\(by)）｜" + (old == nil ? "首次生成" : "更新画像"))

        let md = noteMarkdown(p, history: history, by: by)
        do {
            try md.write(to: url, atomically: true, encoding: .utf8)
            FD.log("画像已写进知识库：\(url.path)")
            return url
        } catch {
            FD.log("画像写知识库失败：\(error.localizedDescription)")
            return nil
        }
    }

    static func noteMarkdown(_ p: FDProfileData, history: [String], by: String = "用户画像") -> String {
        let who = p.name.trimmed.isEmpty ? "未填姓名" : p.name.trimmed
        var out = "---\n"
        out += "title: 用户画像 · \(who)\n"
        out += "type: 用户画像\n"
        out += "tags:\n  - 管理/用户画像\n"
        out += "status: 已确认\n"
        out += "author: KuroCat（飞书登录 · 岗位识别）\n"
        out += "updated_by: KuroCat（\(by)）\n"
        out += "updated: \(today())\n"
        out += "---\n\n"
        out += "# 用户画像 · \(who)\n\n"
        out += "> 本篇正文由 KuroCat 根据飞书登录信息与岗位识别结果自动生成，每次识别后整体重写；手写补充请另建笔记双链过来。\n"
        out += "> 识别结果不准时，在 KuroCat 的「飞书」面板里直接改字段并保存。「变更记录」只追加、不改写（规则见根目录 AGENTS.md）。空项不显示。\n\n"

        if p.isEmpty {
            out += "_还没有识别出内容。在 KuroCat 右键菜单里打开「飞书」，登录后点「识别岗位」。_\n\n"
        } else {
            var basic: [(String, String)] = []
            func put(_ list: inout [(String, String)], _ k: String, _ v: String) {
                if !v.trimmed.isEmpty { list.append((k, v.cell)) }
            }
            put(&basic, "姓名", p.name)
            put(&basic, "英文名 / 花名", p.enName)
            put(&basic, "工号", p.employeeNo)
            put(&basic, "邮箱", p.email)
            put(&basic, "办公地点", p.city)
            if !basic.isEmpty {
                out += "## 基本信息\n\n| 项 | 内容 |\n| --- | --- |\n"
                for r in basic { out += "| \(r.0) | \(r.1) |\n" }
                out += "\n"
            }

            var orgRows: [(String, String)] = []
            put(&orgRows, "一级部门", p.dept1)
            put(&orgRows, "二级部门", p.dept2)
            put(&orgRows, "三级部门", p.dept3)
            put(&orgRows, "岗位", p.jobTitle)
            put(&orgRows, "职级", p.jobLevel)
            put(&orgRows, "直接上级", p.manager)
            if !orgRows.isEmpty {
                out += "## 组织架构\n\n| 项 | 内容 |\n| --- | --- |\n"
                for r in orgRows { out += "| \(r.0) | \(r.1) |\n" }
                out += "\n"
            }

            let career: [(String, String)] = [
                ("负责的产品线 / 模组", p.productLines),
                ("主要客户 / 行业", p.customers),
                ("核心技术域 / 专长", p.techDomains),
                ("常用工具", p.tools),
                ("当前工作重点", p.focus)
            ].filter { !$0.1.trimmed.isEmpty }
            if !career.isEmpty {
                out += "## 职业信息\n\n"
                for (i, r) in career.enumerated() { out += "\(i + 1). \(r.0)：\(r.1.cell)\n" }
                out += "\n"
            }

            if !p.expect.trimmed.isEmpty {
                out += "## 希望工具帮到我\n\n\(p.expect.trimmed)\n\n"
            }

            let learn: [(String, String)] = [
                ("类型", p.learnKind), ("目标", p.learnGoal), ("期限", p.learnDeadline)
            ].filter { !$0.1.trimmed.isEmpty }
            if !learn.isEmpty {
                out += "## 学习目标\n\n"
                for r in learn { out += "- \(r.0)：\(r.1.cell)\n" }
                out += "\n"
            }

            let style = stylePrompt(p)
            if !style.isEmpty {
                out += "## 个人风格（喂给模型的口径）\n\n```\n\(style)\n```\n\n"
            }
        }

        out += "## 变更记录\n\n"
        out += history.joined(separator: "\n") + "\n"
        return out
    }
}
