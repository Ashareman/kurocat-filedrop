//
//  MPCustomerEdit.swift
//  客户信息补录：抽屉里点「未收集」（或已收集的字段）→ 弹卡片 → 保存后直接写回客户档案笔记。
//
//  卡片按「客户 → 客户项目（并行）→ 广和通产品型号」两层组织（豆包（办公模式）· 2026-12-09，用户给的结构）：
//    · 客户层（客户信息 / 档案信息）：一个客户一份
//    · 项目层（项目机会 / 选型·目标产品 / 计划与交付）：每个客户项目各一份，互不相通
//  共性信息（别的客户、别的项目里已经填过的值 + 少量内置枚举 + 型号卡里的型号）用下拉候选给出，也可以手打。
//
//  写回规则：
//    客户层 / 旧结构（客户只有一个项目）：
//      1. frontmatter 里有这个键 → 改 frontmatter
//      2. 表格里首列含键名的那一行 → 改第二列
//      3. 「键名：值」的列表项 / 标签行 → 改冒号后面的值
//      4. 都没有 → 在分组对应的小节里加一行；没有合适的小节就新建一节
//    项目层（规范项目）：
//      1. 「## 项目 · 名称」小节里的 2 列表 → 改第二列；没有这一行就往表里加；没有表就建表
//      2. 没有这个小节就新建（放在「相关」「变更记录」前面）
//      3. 台账里同名的行有对应列（型号 / 状态 / 产品线 / 版本）就同步那一格；没有这一行就补一行
//  最后更新 frontmatter 的 updated / updated_by，并在「变更记录」小节追加一行（署名 KuroCat（客户信息补录））。
//
//  豆包（办公模式）· 2026-12-09：新建；同日按「客户 → 客户项目 → 广和通产品型号」改成两层
//

import AppKit

// MARK: - 字段定义

enum MPEditKind { case combo, long }

struct MPEditMeta {
    var writeLabel: String? = nil      // 写回时用的行标签（缺省取第一个中文键名）
    var kind: MPEditKind = .combo
    var options: [String] = []         // 内置候选（枚举值）
    var placeholder: String = ""
    var noCandidates = false           // 不拿别的客户 / 别的项目的值当候选（每家都不一样）
    var multi = false                  // 多值字段（广和通产品型号：一个项目可以有好几个型号）
}

struct MPEditField {
    let group: String
    let hint: String?
    let label: String
    let keys: [String]
    let tableFirst: Bool
    let writeLabel: String
    let kind: MPEditKind
    let options: [String]
    let placeholder: String
    let noCandidates: Bool
    let multi: Bool
    let value: String?
    var isMissing: Bool { MPDoc.isMissing(value) }
}

/// 这个字段属于哪一层
enum MPEditScope: Equatable {
    case customer            // 客户层：一个客户一份
    case legacy              // 旧结构：客户只有一个项目，沿用全局读写
    case project(String)     // 项目层：写进「## 项目 · 名称」
}

extension MPCustomer {
    /// 补录用的附加信息，键 = schema 里的字段标签
    static let editMeta: [String: MPEditMeta] = [
        "客户代号 / 全称": MPEditMeta(writeLabel: "客户代号"),
        "行业 / 产品形态": MPEditMeta(writeLabel: "行业 / 产品形态", placeholder: "如：支付终端 / POS"),
        "国家 / 地区（目标市场）": MPEditMeta(writeLabel: "目标市场",
                                     options: ["国内", "海外", "国内 + 海外", "欧洲", "北美", "印度", "东南亚", "拉美", "中东非"]),
        "关键联系人 / 联系方式": MPEditMeta(writeLabel: "关键联系人", placeholder: "角色 + 称呼，不写敏感信息"),
        "决策链": MPEditMeta(writeLabel: "决策链", placeholder: "谁定技术、谁定价格"),
        "技术能力": MPEditMeta(writeLabel: "技术能力", options: ["强", "中上", "中", "中下", "弱"]),
        "成立时间": MPEditMeta(writeLabel: "成立时间"),
        "公司地址": MPEditMeta(writeLabel: "公司地址"),
        "官网": MPEditMeta(writeLabel: "官网"),
        "年营业额": MPEditMeta(writeLabel: "年营业额"),
        "经营模式": MPEditMeta(writeLabel: "经营模式", placeholder: "如：ODM / OEM / 自研自产"),
        "主营产品": MPEditMeta(writeLabel: "主营产品"),
        "主力市场": MPEditMeta(writeLabel: "主力市场"),
        "研发人力": MPEditMeta(writeLabel: "研发人力"),
        "安卓开发经验": MPEditMeta(writeLabel: "安卓开发经验", options: ["有", "无"]),
        "立项背景": MPEditMeta(writeLabel: "立项背景", kind: .long),
        "年均出货量 / 年用量": MPEditMeta(writeLabel: "年用量", placeholder: "如：50 万台 / 年"),
        "生命周期": MPEditMeta(writeLabel: "生命周期", options: ["1 年以内", "1–2 年", "2–3 年", "3 年以上"]),
        "市场区域": MPEditMeta(writeLabel: "市场区域"),
        "市场容量": MPEditMeta(writeLabel: "市场容量"),
        "终端产品形态": MPEditMeta(writeLabel: "终端产品形态"),
        "产品关键特性": MPEditMeta(writeLabel: "产品关键特性", kind: .long),
        "关键技术难点": MPEditMeta(writeLabel: "关键技术难点", kind: .long),
        "一供 / 二供与竞品": MPEditMeta(writeLabel: "竞品", placeholder: "如：一供广和通；二供 XX"),
        "广和通产品型号": MPEditMeta(writeLabel: "广和通型号",
                                placeholder: "从下拉里选型号，或手打后点「添加」", multi: true),
        "主用产品线（库内）": MPEditMeta(writeLabel: "主用产品线", options: ["MCS", "MTC", "MBB", "AIC", "通用"]),
        "芯片平台 / 主用平台": MPEditMeta(writeLabel: "主用平台", placeholder: "如：SC139 / QCM6125"),
        "频段 / 区域": MPEditMeta(writeLabel: "频段"),
        "存储配置": MPEditMeta(writeLabel: "存储配置"),
        "天线": MPEditMeta(writeLabel: "天线"),
        "操作系统": MPEditMeta(writeLabel: "操作系统", options: ["Android", "Linux", "OpenCPU", "RTOS", "Windows", "鸿蒙"]),
        "接口 / 封装 / 供电": MPEditMeta(writeLabel: "接口"),
        "SIM / eSIM": MPEditMeta(writeLabel: "SIM / eSIM", options: ["SIM", "eSIM", "SIM + eSIM", "无"]),
        "其它特殊要求": MPEditMeta(writeLabel: "其它特殊要求", kind: .long),
        "当前阶段": MPEditMeta(writeLabel: "阶段",
                         options: ["需求评估", "选型", "送样", "设计评审", "调试", "认证", "试产", "量产", "版本迭代", "结案"]),
        "ROM 版本线 / 交付产品": MPEditMeta(writeLabel: "ROM 版本线"),
        "试产 / 量产节点": MPEditMeta(writeLabel: "试产 / 量产节点", placeholder: "如：2026-12 试产；2027-03 量产"),
        "信息来源": MPEditMeta(writeLabel: "信息来源", noCandidates: true),
        "置信度": MPEditMeta(writeLabel: "置信度", options: ["高", "中", "低"], noCandidates: true),
        "档案状态": MPEditMeta(writeLabel: "档案状态", options: ["草稿", "待验证", "生效"], noCandidates: true)
    ]

    /// 把抽屉用的字段分组转成补录卡片用的字段（顺序、分组一致）
    static func editFields(_ groups: [MPInfoGroup]) -> [MPEditField] {
        var out: [MPEditField] = []
        let zh = try? NSRegularExpression(pattern: "[\\u4e00-\\u9fff]")
        for g in groups {
            for f in g.fields {
                let m = MPCustomer.editMeta[f.label] ?? MPEditMeta()
                let wl = m.writeLabel
                    ?? f.keys.first(where: { k in
                        zh?.firstMatch(in: k, range: NSRange(location: 0, length: (k as NSString).length)) != nil
                    })
                    ?? f.keys.first
                    ?? f.label
                out.append(MPEditField(group: g.title, hint: g.hint, label: f.label, keys: f.keys, tableFirst: f.tableFirst,
                                       writeLabel: wl, kind: m.kind, options: m.options, placeholder: m.placeholder,
                                       noCandidates: m.noCandidates, multi: m.multi, value: f.value))
            }
        }
        return out
    }

    /// 客户层字段
    func customerEditFields() -> [MPEditField] { MPCustomer.editFields(groups) }

    /// 某个项目的项目层字段（只认这个项目自己的信息）
    func projectEditFields(_ p: MPProject) -> [MPEditField] { MPCustomer.editFields(p.groups) }
}

// MARK: - 下拉候选（共性信息）

/// 我在补录卡片里输入过的值：按字段标签记一份，最近的在前，存在 ~/.filedrop/kb-edit-history.json。
/// 写进笔记以后又改掉 / 删掉的值也还留着，别的客户、别的项目、别的字段都能直接选，不用再敲一遍。
/// 豆包（办公模式）· 2026-12-09：用户要求「我已经输入的信息可以变成下拉菜单的选项」
enum MPInputHistory {
    private static var cache: [String: [String]]?

    private static var url: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_KB_EDIT_HISTORY"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/kb-edit-history.json")
    }

    static func all() -> [String: [String]] {
        if let c = cache { return c }
        var d: [String: [String]] = [:]
        if let data = try? Data(contentsOf: url),
           let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in j {
                if let arr = v as? [String] { d[k] = arr }
            }
        }
        cache = d
        return d
    }

    /// 某个字段我输入过的值（最近的在前）
    static func values(for label: String) -> [String] { all()[label] ?? [] }

    /// 保存成功后记一笔
    static func record(_ items: [(label: String, value: String)]) {
        guard !items.isEmpty else { return }
        var d = all()
        var touched = false
        for it in items {
            let v = it.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !v.isEmpty, v.count <= 300, !MPDoc.isMissing(v) else { continue }
            var list = d[it.label] ?? []
            list.removeAll { $0 == v }
            list.insert(v, at: 0)
            d[it.label] = Array(list.prefix(40))
            touched = true
        }
        guard touched else { return }
        cache = d
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted]) {
            try? data.write(to: url)
        }
    }
}

enum MPCustomerOptions {
    /// 别的客户（客户层）/ 别的项目（项目层）这个字段已经填过的值，出现次数多的排前面
    static func fromOthers(_ f: MPEditField, scope: MPEditScope, hub: Int) -> [String] {
        guard !f.noCandidates else { return [] }
        let ci = MPCustomerIndex.shared
        var count: [String: Int] = [:]
        var order: [String] = []
        func add(_ v: String?) {
            guard let v else { return }
            let t = v.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, t.count <= 120, !MPDoc.isMissing(t) else { return }
            if count[t] == nil { order.append(t) }
            count[t, default: 0] += 1
        }
        switch scope {
        case .customer:
            for c in ci.customers where c.hub != hub {
                add(c.doc.value(f.keys, tableFirst: f.tableFirst, skipProjects: true))
            }
        case .legacy, .project:
            for c in ci.customers {
                c.prepare(docs: ci.docs)
                for p in c.projects {
                    if c.hub == hub {
                        if case .legacy = scope, p.origin == .legacy { continue }
                        if case .project(let n) = scope, n.lowercased() == p.name.lowercased() { continue }
                    }
                    add(c.projectValue(label: f.label, keys: f.keys, tableFirst: f.tableFirst, in: p))
                }
            }
        }
        return order.sorted { count[$0]! > count[$1]! }
    }

    /// 型号卡里的型号（给「广和通产品型号」当候选）
    static func modelNames() -> [String] { MPModelCatalog.names() }

    /// 下拉候选，按这个顺序：① 我输入过的（最近的在前）② 别的客户 / 别的项目同字段已填的值 ③ 内置枚举 ④ 型号卡型号
    static func candidates(for f: MPEditField, scope: MPEditScope, hub: Int) -> [String] {
        var out: [String] = []
        func push(_ s: String?) {
            guard let s else { return }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !MPDoc.isMissing(t) else { return }
            if f.multi {
                // 多值字段：写的是「A / B」，拆开当候选
                for m in MPProject.splitModels(t) where !out.contains(where: { $0.lowercased() == m.lowercased() }) {
                    out.append(m)
                }
            } else if !out.contains(where: { $0.lowercased() == t.lowercased() }) {
                out.append(t)
            }
        }
        for v in MPInputHistory.values(for: f.label) { push(v) }
        if !f.noCandidates {
            for v in fromOthers(f, scope: scope, hub: hub) { push(v) }
        }
        for o in f.options { push(o) }
        if f.label == "广和通产品型号" {
            for m in modelNames() { push(m) }
        }
        return Array(out.prefix(24))
    }
}

// MARK: - 写回知识库

enum MPCustomerWriter {
    struct Change {
        let field: MPEditField
        let value: String
        let scope: MPEditScope
    }

    struct Rename {
        let from: String
        let to: String
        let legacy: Bool
    }

    struct Result {
        let ok: Bool
        let message: String
        let written: [String]
        var newSections: [String] = []
        var newProjects: [String] = []
    }

    static let signer = "KuroCat（客户信息补录）"

    static func today() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// 表格单元格里不能有竖线和换行
    static func sanitize(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "<br>")
        t = t.replacingOccurrences(of: "|", with: "｜")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func yamlValue(_ s: String) -> String {
        let bad = s.contains(": ") || s.contains(" #") || s.hasSuffix(":")
            || s.first.map { "[]{}&*!|>%@`\"'#,-?".contains($0) } == true
        guard bad else { return s }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func cells(_ line: String) -> [String] {
        var c = line.trimmingCharacters(in: .whitespaces)
            .split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if c.first?.isEmpty == true { c.removeFirst() }
        if c.last?.isEmpty == true { c.removeLast() }
        return c
    }

    private static func isSepRow(_ c: [String]) -> Bool {
        !c.isEmpty && c.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0 == "-" || $0 == ":" } }
    }

    private static func rowLine(_ c: [String], indent: String = "") -> String {
        indent + "| " + c.joined(separator: " | ") + " |"
    }

    private static func indent(_ line: String) -> String {
        String(line.prefix { $0 == " " || $0 == "\t" })
    }

    /// 二级标题的标题文字（去掉编号）；不是二级标题返回 nil
    private static func headingTitle(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("## ") else { return nil }
        return MPDoc.stripNumbering(String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces))
    }

    /// 所有规范项目小节的范围 (标题行, 下一个二级标题)
    private static func projectRanges(_ lines: [String]) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        var i = 0
        while i < lines.count {
            guard let t = headingTitle(lines[i]) else { i += 1; continue }
            var j = i + 1
            while j < lines.count, headingTitle(lines[j]) == nil { j += 1 }
            if MPDoc.projectName(inSection: t) != nil { out.append((i, j)) }
            i = j
        }
        return out
    }

    private static func inRanges(_ i: Int, _ ranges: [(Int, Int)]) -> Bool {
        for r in ranges where i > r.0 && i < r.1 { return true }
        return false
    }

    /// 「## 项目 · 名称」小节的范围
    private static func projectRange(_ name: String, lines: [String]) -> (start: Int, end: Int)? {
        let want = name.lowercased()
        for r in projectRanges(lines) {
            if let t = headingTitle(lines[r.0]), let n = MPDoc.projectName(inSection: t), n.lowercased() == want {
                return (start: r.0, end: r.1)
            }
        }
        return nil
    }

    private static func frontmatterIndex(_ keys: [String], lines: [String], from: Int, to: Int) -> Int? {
        guard from < to else { return nil }
        for i in from..<to {
            let l = lines[i]
            guard let c = l.firstIndex(of: ":") else { continue }
            let k = String(l[l.startIndex..<c]).trimmingCharacters(in: .whitespaces).lowercased()
            if keys.contains(where: { $0.lowercased() == k }) { return i }
        }
        return nil
    }

    /// 表格行定位。两列表按「首列包含键名」宽松匹配；三列及以上（项目 / 任务表）只认首列与键名完全相等，
    /// 否则会把「SQ806-W 二供 PCB 导入」这类项目名行误当成「二供」字段改掉。
    private static func tableRowIndex(_ keys: [String], lines: [String], from: Int, to: Int,
                                      blocked: [(Int, Int)] = []) -> Int? {
        guard from < to, to <= lines.count else { return nil }
        let lowered = keys.map { $0.lowercased() }
        for i in from..<to {
            if inRanges(i, blocked) { continue }
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("|") else { continue }
            let c = cells(t)
            guard c.count >= 2, !isSepRow(c) else { continue }
            let head = MPDoc.clean(c[0]).lowercased()
            if c.count == 2 {
                if lowered.contains(where: { !$0.isEmpty && head.contains($0) }) { return i }
            } else if lowered.contains(head) {
                return i
            }
        }
        return nil
    }

    /// frontmatter 一行里冒号后面的值（去掉引号）
    private static func frontmatterValue(_ line: String) -> String {
        guard let c = line.firstIndex(of: ":") else { return "" }
        var v = String(line[line.index(after: c)...]).trimmingCharacters(in: .whitespaces)
        if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") { v = String(v.dropFirst().dropLast()) }
        return v
    }

    /// 这个字段该写在哪：规则与 MPDoc.value（抽屉怎么读）一一对应
    private enum Target {
        case frontmatter(Int)
        case tableRow(Int)
        case labelLine(Int)
        case append
    }

    private static func resolve(_ f: MPEditField, lines: [String], fmStart: Int, fmEnd: Int) -> Target {
        let bodyStart = fmEnd >= 0 ? fmEnd + 1 : 0
        let blocked = projectRanges(lines)   // 客户层 / 旧结构不碰项目小节里的行
        if f.tableFirst, let i = tableRowIndex(f.keys, lines: lines, from: bodyStart, to: lines.count, blocked: blocked) {
            return .tableRow(i)
        }
        if fmEnd > fmStart, let fi = frontmatterIndex(f.keys, lines: lines, from: fmStart + 1, to: fmEnd) {
            // frontmatter 里是占位值、表格里有实值时，读取规则显示的是表格那一行，所以也改那一行
            if MPDoc.isMissing(frontmatterValue(lines[fi])),
               let i = tableRowIndex(f.keys, lines: lines, from: bodyStart, to: lines.count, blocked: blocked) {
                return .tableRow(i)
            }
            return .frontmatter(fi)
        }
        if let i = tableRowIndex(f.keys, lines: lines, from: bodyStart, to: lines.count, blocked: blocked) {
            return .tableRow(i)
        }
        if let i = labelLineIndex(f.keys, lines: lines, from: bodyStart, to: lines.count, blocked: blocked) {
            return .labelLine(i)
        }
        return .append
    }

    /// 只算落点、不改文件：返回 (落点类型, 目标行原文)。给人工核对「会不会改错行」用
    static func audit(file: URL, field f: MPEditField, scope: MPEditScope) -> (kind: String, line: String) {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return ("读不到", "") }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var fmStart = -1, fmEnd = -1
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            fmStart = 0
            for i in 1..<lines.count where lines[i].trimmingCharacters(in: .whitespaces) == "---" {
                fmEnd = i
                break
            }
        }
        if case .project(let name) = scope {
            let row = "| \(f.writeLabel) | … |"
            if let r = projectRange(name, lines: lines) {
                if let i = tableRowIndex(f.keys, lines: lines, from: r.start + 1, to: r.end) {
                    return ("项目小节改值", lines[i].trimmingCharacters(in: .whitespaces))
                }
                return ("项目小节加行", row)
            }
            return ("新建项目小节", "## 项目 · \(name) ← \(row)")
        }
        switch resolve(f, lines: lines, fmStart: fmStart, fmEnd: fmEnd) {
        case .frontmatter(let i): return ("frontmatter", lines[i].trimmingCharacters(in: .whitespaces))
        case .tableRow(let i): return ("表格改值", lines[i].trimmingCharacters(in: .whitespaces))
        case .labelLine(let i): return ("列表项改值", lines[i].trimmingCharacters(in: .whitespaces))
        case .append:
            var probe = lines
            let row = "| \(f.writeLabel) | … |"
            guard let sec = appendRow(f, value: "…", lines: &probe, from: fmEnd >= 0 ? fmEnd + 1 : 0) else {
                return ("主表加行", row)
            }
            return ("新建章节", "## \(sec) ← \(row)")
        }
    }

    private static func labelLineIndex(_ keys: [String], lines: [String], from: Int, to: Int,
                                       blocked: [(Int, Int)] = []) -> Int? {
        guard from < to, to <= lines.count else { return nil }
        for k in keys where k.count >= 2 {
            let p = "^\\s*(?:[-*+]\\s+|\\d+[.、)]\\s+)?\\**\\s*"
                + NSRegularExpression.escapedPattern(for: k) + "\\s*\\**\\s*[：:]"
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { continue }
            for i in from..<to {
                if inRanges(i, blocked) { continue }
                let l = lines[i]
                if l.trimmingCharacters(in: .whitespaces).hasPrefix("|") { continue }
                if re.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) != nil { return i }
            }
        }
        return nil
    }

    private static func frontmatterLine(_ line: String, value: String) -> String {
        guard let c = line.firstIndex(of: ":") else { return line }
        return String(line[...c]) + " " + yamlValue(value)
    }

    private static func replaceSecondCell(_ line: String, value: String) -> String {
        let ind = indent(line)
        var c = cells(line)
        guard c.count >= 2 else { return line }
        c[1] = value
        return rowLine(c, indent: ind)
    }

    private static func replaceAfterColon(_ line: String, value: String) -> String {
        guard let r = line.range(of: "[：:]", options: .regularExpression) else { return line }
        return String(line[..<r.upperBound]) + " " + value
    }

    /// 找分组的主表：章节标题含关键词，且这一节里第一张表
    private static func homeTable(_ keywords: [String], lines: [String], from: Int) -> (end: Int, cols: Int)? {
        guard from < lines.count else { return nil }
        var i = from
        while i < lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("## ") {
                let title = MPDoc.stripNumbering(String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces))
                if keywords.contains(where: { title.contains($0) }) {
                    var j = i + 1
                    while j < lines.count {
                        let u = lines[j].trimmingCharacters(in: .whitespaces)
                        if u.hasPrefix("## ") { break }
                        if u.hasPrefix("|") {
                            let cols = cells(u).count
                            var k = j + 1
                            while k < lines.count, lines[k].trimmingCharacters(in: .whitespaces).hasPrefix("|") { k += 1 }
                            return (k, cols)
                        }
                        j += 1
                    }
                }
            }
            i += 1
        }
        return nil
    }

    /// 新建一节时插在哪：末尾的「相关」「变更记录」前面
    private static func insertIndex(lines: [String], from: Int) -> Int {
        var idx = lines.count
        var i = lines.count - 1
        while i >= from {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("## ") {
                let title = MPDoc.stripNumbering(String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces))
                if title.hasPrefix("相关") || title.hasPrefix("变更记录") { idx = i } else { break }
            }
            i -= 1
        }
        return idx
    }

    private static func homeKeywords(_ group: String) -> [String] {
        switch group {
        case "客户信息": return ["客户画像", "客户信息"]
        case "档案信息": return ["客户画像", "客户信息"]
        case "客户项目机会": return ["客户项目机会", "项目机会"]
        case "项目选型 / 目标产品": return ["项目选型", "目标产品", "选型"]
        default: return ["项目计划", "交付", "当前项目"]
        }
    }

    /// 往分组表里加一行；实在没有合适的表就新建一节。返回新建的章节名（只是加行时返回 nil）
    @discardableResult
    private static func appendRow(_ f: MPEditField, value: String, lines: inout [String], from: Int) -> String? {
        let row = "| \(f.writeLabel) | \(value) |"
        if let t = homeTable([f.group], lines: lines, from: from), t.cols == 2 {
            lines.insert(row, at: t.end)
            return nil
        }
        if let t = homeTable(homeKeywords(f.group), lines: lines, from: from), t.cols == 2 {
            lines.insert(row, at: t.end)
            return nil
        }
        let at = insertIndex(lines: lines, from: from)
        var block: [String] = []
        if at > 0, !lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty { block.append("") }
        block += ["## \(f.group)", "", "| 项目 | 内容 |", "| --- | --- |", row, ""]
        lines.insert(contentsOf: block, at: at)
        return f.group
    }

    private static func writeField(_ f: MPEditField, value: String, lines: inout [String],
                                   fmStart: Int, fmEnd: Int) -> (ok: Bool, newSection: String?) {
        switch resolve(f, lines: lines, fmStart: fmStart, fmEnd: fmEnd) {
        case .frontmatter(let i):
            lines[i] = frontmatterLine(lines[i], value: value)
            return (true, nil)
        case .tableRow(let i):
            lines[i] = replaceSecondCell(lines[i], value: value)
            return (true, nil)
        case .labelLine(let i):
            lines[i] = replaceAfterColon(lines[i], value: value)
            return (true, nil)
        case .append:
            return (true, appendRow(f, value: value, lines: &lines, from: fmEnd >= 0 ? fmEnd + 1 : 0))
        }
    }

    // MARK: 项目小节 / 台账

    /// 小节里第一张 2 列表的末尾（下一行可以插新行）；没有 2 列表返回 nil
    private static func sectionTableEnd(lines: [String], from: Int, to: Int) -> Int? {
        var i = from
        while i < to {
            guard lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") else { i += 1; continue }
            var j = i
            while j < to, lines[j].trimmingCharacters(in: .whitespaces).hasPrefix("|") { j += 1 }
            if cells(lines[i]).count == 2 { return j }
            i = j
        }
        return nil
    }

    /// 新建「## 项目 · 名称」小节（先只有标题，写字段时再补 2 列表），放在「相关」「变更记录」前面
    @discardableResult
    private static func createProjectSection(_ name: String, lines: inout [String], from: Int) -> (start: Int, end: Int) {
        let at = insertIndex(lines: lines, from: from)
        var block: [String] = []
        if at > 0, !lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty { block.append("") }
        block += ["## 项目 · \(name)", ""]
        lines.insert(contentsOf: block, at: at)
        let start = at + (block.first == "" ? 1 : 0)
        return (start: start, end: at + block.count)
    }

    /// 写一个项目层字段：只动这个项目自己的小节。返回是否新建了小节
    private static func writeProjectField(_ f: MPEditField, value: String, project: String,
                                          lines: inout [String], from: Int) -> Bool {
        var created = false
        var range = projectRange(project, lines: lines)
        if range == nil {
            range = createProjectSection(project, lines: &lines, from: from)
            created = true
        }
        let s = range!.start, e = range!.end
        if let i = tableRowIndex(f.keys, lines: lines, from: s + 1, to: e) {
            lines[i] = replaceSecondCell(lines[i], value: value)
            return created
        }
        let row = "| \(f.writeLabel) | \(value) |"
        if let t = sectionTableEnd(lines: lines, from: s + 1, to: e) {
            lines.insert(row, at: t)
        } else {
            lines.insert(contentsOf: ["", "| 项目 | 内容 |", "| --- | --- |", row], at: e)
        }
        return created
    }

    private struct LedgerTable {
        let header: [String]
        let headerLine: Int
        let end: Int
    }

    /// 台账表：「当前项目 / 台账」小节里 ≥3 列的表
    private static func ledgerTables(_ lines: [String], from: Int) -> [LedgerTable] {
        var out: [LedgerTable] = []
        var i = from
        var title = ""
        while i < lines.count {
            if let t = headingTitle(lines[i]) { title = t; i += 1; continue }
            guard lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") else { i += 1; continue }
            var j = i
            while j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).hasPrefix("|") { j += 1 }
            let head = cells(lines[i])
            if head.count >= 3, MPProject.isLedgerTitle(title) {
                out.append(LedgerTable(header: head, headerLine: i, end: j))
            }
            i = j
        }
        return out
    }

    private static func ledgerRow(_ name: String, lines: [String], from: Int) -> (line: Int, header: [String])? {
        let want = MPDoc.clean(name).lowercased()
        for t in ledgerTables(lines, from: from) {
            var i = t.headerLine + 1
            while i < t.end {
                let c = cells(lines[i])
                if c.count >= 2, !isSepRow(c), MPDoc.clean(c[0]).lowercased() == want { return (i, t.header) }
                i += 1
            }
        }
        return nil
    }

    /// 台账同步：同名的行有对应列就改那一格；没有这一行就补一行
    private static func syncLedger(_ f: MPEditField, value: String, project: String,
                                   lines: inout [String], from: Int) {
        let kws = MPCustomer.ledgerColumnKeywords(f.label)
        guard !kws.isEmpty else { return }
        func matches(_ h: String) -> Bool { kws.contains { h.lowercased().contains($0) } }
        if let r = ledgerRow(project, lines: lines, from: from) {
            var c = cells(lines[r.line])
            var hit = false
            for (i, h) in r.header.enumerated() where i > 0 && i < c.count && matches(h) {
                c[i] = value
                hit = true
            }
            if hit { lines[r.line] = rowLine(c, indent: indent(lines[r.line])) }
            return
        }
        guard let t = ledgerTables(lines, from: from).first else { return }
        var c = [project] + Array(repeating: "", count: max(t.header.count - 1, 0))
        for (i, h) in t.header.enumerated() where i > 0 && i < c.count && matches(h) { c[i] = value }
        lines.insert(rowLine(c), at: t.end)
    }

    private static func renameProject(_ from: String, _ to: String, lines: inout [String], from bodyStart: Int) {
        if let r = projectRange(from, lines: lines) {
            lines[r.start] = "## 项目 · \(to)"
        }
        if let r = ledgerRow(from, lines: lines, from: bodyStart) {
            var c = cells(lines[r.line])
            c[0] = to
            lines[r.line] = rowLine(c, indent: indent(lines[r.line]))
        }
    }

    /// 旧结构（客户只有一个项目）改名：写「项目名称」行
    private static func writeLegacyName(_ value: String, lines: inout [String], from: Int) {
        let blocked = projectRanges(lines)
        if let i = tableRowIndex(["项目名称"], lines: lines, from: from, to: lines.count, blocked: blocked) {
            lines[i] = replaceSecondCell(lines[i], value: value)
            return
        }
        let row = "| 项目名称 | \(value) |"
        if let t = homeTable(["当前项目", "台账"], lines: lines, from: from), t.cols == 2 {
            lines.insert(row, at: t.end)
            return
        }
        let at = insertIndex(lines: lines, from: from)
        var block: [String] = []
        if at > 0, !lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty { block.append("") }
        block += ["## 当前项目", "", "| 项目 | 内容 |", "| --- | --- |", row, ""]
        lines.insert(contentsOf: block, at: at)
    }

    private static func stampFrontmatter(_ lines: inout [String], fmStart: Int, fmEnd: Int, date: String) {
        guard fmEnd > fmStart else {
            lines.insert(contentsOf: ["---", "updated: \(date)", "updated_by: \(signer)", "---", ""], at: 0)
            return
        }
        var sawUpdated = false, sawBy = false
        for i in (fmStart + 1)..<fmEnd {
            let t = lines[i]
            if let r = t.range(of: #"^\s*updated\s*:"#, options: [.regularExpression, .caseInsensitive]) {
                lines[i] = String(t[..<r.upperBound]) + " " + date
                sawUpdated = true
            } else if let r = t.range(of: #"^\s*updated_by\s*:"#, options: [.regularExpression, .caseInsensitive]) {
                lines[i] = String(t[..<r.upperBound]) + " " + signer
                sawBy = true
            }
        }
        var add: [String] = []
        if !sawUpdated { add.append("updated: \(date)") }
        if !sawBy { add.append("updated_by: \(signer)") }
        if !add.isEmpty { lines.insert(contentsOf: add, at: fmEnd) }
    }

    private static func appendChangelog(_ lines: inout [String], date: String, summary: String) {
        let entry = "- \(date)｜\(signer)｜\(summary)"
        var sec = -1
        for i in 0..<lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("## ") else { continue }
            if MPDoc.stripNumbering(String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)).hasPrefix("变更记录") {
                sec = i
                break
            }
        }
        if sec < 0 {
            if let last = lines.last, !last.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
            lines += ["## 变更记录", "", entry, ""]
            return
        }
        var lastItem = sec
        var j = sec + 1
        while j < lines.count {
            let t = lines[j].trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("## ") { break }
            if t.hasPrefix("- ") { lastItem = j }
            j += 1
        }
        lines.insert(entry, at: lastItem + 1)
    }

    /// 把若干字段写回客户档案。file 可以是真实笔记，也可以是自检用的副本
    @discardableResult
    static func apply(file: URL, changes: [Change], renames: [Rename] = [], splits: [String] = [],
                      creates: [String] = [], date: String = today()) -> Result {
        guard !changes.isEmpty || !renames.isEmpty || !splits.isEmpty || !creates.isEmpty else {
            return Result(ok: false, message: "没有要写入的内容", written: [])
        }
        guard var text = try? String(contentsOf: file, encoding: .utf8) else {
            return Result(ok: false, message: "读不到 \(file.lastPathComponent)", written: [])
        }
        let hadCRLF = text.contains("\r\n")
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = text.components(separatedBy: "\n")

        var fmStart = -1, fmEnd = -1
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            fmStart = 0
            for i in 1..<lines.count where lines[i].trimmingCharacters(in: .whitespaces) == "---" {
                fmEnd = i
                break
            }
        }
        let bodyStart = fmEnd >= 0 ? fmEnd + 1 : 0

        var written: [String] = []
        var parts: [String] = []
        var newSections: [String] = []
        var newProjects: [String] = []

        // 改名先做：后面写项目层字段时用新名字定位（否则会多出一个旧名字的小节和一行重复的台账）
        var renameMap: [String: String] = [:]
        for r in renames {
            guard !r.to.isEmpty, r.to != r.from else { continue }
            if r.legacy {
                writeLegacyName(r.to, lines: &lines, from: bodyStart)
            } else {
                renameProject(r.from, r.to, lines: &lines, from: bodyStart)
                renameMap[r.from.lowercased()] = r.to
            }
            parts.append("项目改名：\(r.from) → \(r.to)")
        }
        for s in splits {
            guard projectRange(s, lines: lines) == nil else { continue }
            _ = createProjectSection(s, lines: &lines, from: bodyStart)
            parts.append("拆成独立项目：\(s)")
            if !newProjects.contains(s) { newProjects.append(s) }
        }
        for n in creates {
            guard !n.isEmpty, projectRange(n, lines: lines) == nil else { continue }
            _ = createProjectSection(n, lines: &lines, from: bodyStart)
            if !newProjects.contains(n) { newProjects.append(n) }
        }

        for ch in changes {
            let v = sanitize(ch.value)
            guard !v.isEmpty else { continue }
            switch ch.scope {
            case .customer, .legacy:
                let r = writeField(ch.field, value: v, lines: &lines, fmStart: fmStart, fmEnd: fmEnd)
                if r.ok {
                    let tag = ch.scope == .legacy ? "项目·" : ""
                    written.append(tag + ch.field.writeLabel)
                    parts.append("\(tag)\(ch.field.writeLabel) = " + (v.count > 20 ? String(v.prefix(20)) + "…" : v))
                    if let s = r.newSection, !newSections.contains(s) { newSections.append(s) }
                }
            case .project(let rawName):
                let name = renameMap[rawName.lowercased()] ?? rawName
                let had = projectRange(name, lines: lines) != nil
                _ = writeProjectField(ch.field, value: v, project: name, lines: &lines, from: bodyStart)
                syncLedger(ch.field, value: v, project: name, lines: &lines, from: bodyStart)
                if !had, !newProjects.contains(name) { newProjects.append(name) }
                written.append("\(name)·\(ch.field.writeLabel)")
                parts.append("\(name)·\(ch.field.writeLabel) = " + (v.count > 20 ? String(v.prefix(20)) + "…" : v))
            }
        }
        guard !written.isEmpty || !parts.isEmpty else {
            return Result(ok: false, message: "没有可写入的字段", written: [])
        }

        stampFrontmatter(&lines, fmStart: fmStart, fmEnd: fmEnd, date: date)
        appendChangelog(&lines, date: date, summary: "补充：" + parts.joined(separator: "；"))

        var out = lines.joined(separator: "\n")
        if hadCRLF { out = out.replacingOccurrences(of: "\n", with: "\r\n") }
        do {
            try out.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            return Result(ok: false, message: "写入失败：\(error.localizedDescription)", written: [])
        }
        let sec = newSections.isEmpty ? "" : "（新建章节：" + newSections.joined(separator: "、") + "）"
        let proj = newProjects.isEmpty ? "" : "（新建项目：" + newProjects.joined(separator: "、") + "）"
        return Result(ok: true,
                      message: "已写入 \(file.lastPathComponent)：\(written.joined(separator: "、"))\(proj)\(sec)",
                      written: written, newSections: newSections, newProjects: newProjects)
    }

    /// 写之前留一份副本
    static func backup(_ file: URL) {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/KuroCat/backup/notes")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let dst = dir.appendingPathComponent("\(file.deletingPathExtension().lastPathComponent)-\(f.string(from: Date())).md")
        try? FileManager.default.copyItem(at: file, to: dst)
    }
}

// MARK: - 卡片

private final class MPFlipView: NSView {
    override var isFlipped: Bool { true }
}

/// 长文本字段下面的「从已输入里选」下拉：选了以后把值交给 onPick
private final class MPHistoryPopup: NSPopUpButton {
    var onPick: ((String) -> Void)?
}

final class MPCustomerEditCard: NSObject, NSWindowDelegate {
    private static var current: MPCustomerEditCard?

    private struct Row {
        let field: MPEditField
        let scope: MPEditScope
        let key: String
        let read: () -> String
        let focusView: NSView
        var y: CGFloat = 0
    }

    private let win: NSWindow
    private let customer: MPCustomer
    private let file: URL
    private let focusLabel: String?
    private var onSaved: ((String) -> Void)?

    private let scroll = NSScrollView()
    private let doc = MPFlipView()
    private let msg = NSTextField(labelWithString: "")
    private let sub = NSTextField(labelWithString: "")
    private let showAllBox: NSButton

    private var customerFields: [MPEditField] = []
    private var projects: [MPProject] = []
    private var selected = 0
    private var rows: [Row] = []
    private var values: [String: String] = [:]
    private var nameEdits: [String: String] = [:]
    private var pendingSplits: Set<String> = []
    private var showAll = false
    private var tokens: [String] = []          // 当前项目的「广和通产品型号」
    private var nameField: NSTextField?
    private var modelCombo: NSComboBox?

    init(customer: MPCustomer, file: URL, focus: String?, project: String? = nil,
         newProject: Bool = false, onSaved: ((String) -> Void)?) {
        self.customer = customer
        self.file = file
        self.focusLabel = focus
        self.onSaved = onSaved
        self.customerFields = MPCustomer.editFields(customer.groups)
        self.projects = customer.projects
        if let p = project, let i = projects.firstIndex(where: { $0.name.lowercased() == p.lowercased() }) {
            selected = i
        } else if let f = focus, let i = projects.firstIndex(where: { p in p.fields.contains { $0.label == f } }) {
            selected = i
        }
        if newProject {
            var p = MPProject(name: "新项目 \(projects.count + 1)", origin: .section)
            p.isNew = true
            p.groups = MPCustomer.projectSchema.map { g in
                MPInfoGroup(title: g.0, hint: g.1,
                            fields: g.2.map { MPInfoField(label: $0.0, keys: $0.1, tableFirst: $0.2, value: nil) })
            }
            p.fields = p.groups.flatMap { $0.fields }
            projects.append(p)
            selected = projects.count - 1
        }
        self.win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 600),
                            styleMask: [.titled, .closable, .resizable],
                            backing: .buffered, defer: false)
        self.showAllBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        super.init()
        win.title = "完善客户信息 · \(customer.key)"
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .aqua)      // 液态玻璃：固定浅色
        win.delegate = self
        win.minSize = NSSize(width: 600, height: 360)
        build()
    }

    // MARK: 作用域与取值

    private func scopeOf(_ p: MPProject) -> MPEditScope {
        p.origin == .legacy ? .legacy : .project(p.name)
    }

    private func key(_ s: MPEditScope, _ label: String) -> String {
        switch s {
        case .customer: return "C|" + label
        case .legacy: return "L|" + label
        case .project(let n): return "P|" + n + "|" + label
        }
    }

    private func displayName(_ p: MPProject) -> String {
        let n = (nameEdits[p.name] ?? p.name).trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? p.name : n
    }

    private var modelField: MPEditField? {
        guard selected < projects.count else { return nil }
        return MPCustomer.editFields(projects[selected].groups).first { $0.label == "广和通产品型号" }
    }

    private func loadTokens() {
        guard selected < projects.count else { tokens = []; return }
        let p = projects[selected]
        let f = p.fields.first { $0.label == "广和通产品型号" }
        tokens = MPProject.splitModels(values[key(scopeOf(p), "广和通产品型号")] ?? f?.value)
    }

    private func refreshHeader() {
        let rel = file.path.replacingOccurrences(of: MPIndex.vault.path + "/", with: "")
        sub.stringValue = "\(rel) · 保存后直接写入这篇笔记"
        showAllBox.title = "显示已收集的项（可改）"
    }

    // MARK: 搭界面

    private func build() {
        let W: CGFloat = 720, H: CGFloat = 600
        let content = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(white: 0.965, alpha: 1).cgColor
        win.contentView = content

        let title = NSTextField(labelWithString: "完善客户信息 · \(customer.key)")
        title.font = EHT.mono(15, .bold)
        title.textColor = EHT.bright
        title.frame = NSRect(x: 20, y: H - 34, width: W - 260, height: 22)
        title.autoresizingMask = [.width, .minYMargin]
        content.addSubview(title)

        sub.font = EHT.mono(10.5)
        sub.textColor = EHT.text3
        sub.lineBreakMode = .byTruncatingTail
        sub.frame = NSRect(x: 20, y: H - 54, width: W - 40, height: 16)
        sub.autoresizingMask = [.width, .minYMargin]
        content.addSubview(sub)

        showAllBox.target = self
        showAllBox.action = #selector(toggleAll)
        showAllBox.font = EHT.mono(11)
        showAllBox.frame = NSRect(x: W - 236, y: H - 36, width: 216, height: 20)
        showAllBox.autoresizingMask = [.minXMargin, .minYMargin]
        content.addSubview(showAllBox)

        let sep = NSView(frame: NSRect(x: 0, y: H - 66, width: W, height: 1))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = EHT.line.cgColor
        sep.autoresizingMask = [.width, .minYMargin]
        content.addSubview(sep)

        scroll.frame = NSRect(x: 0, y: 56, width: W, height: H - 66 - 56)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        doc.frame = NSRect(x: 0, y: 0, width: W, height: scroll.frame.height)
        doc.autoresizingMask = [.width]
        scroll.documentView = doc
        content.addSubview(scroll)

        msg.font = EHT.mono(10.5)
        msg.textColor = EHT.text3
        msg.lineBreakMode = .byTruncatingTail
        msg.frame = NSRect(x: 20, y: 20, width: W - 330, height: 16)
        msg.autoresizingMask = [.width]
        msg.stringValue = "留空的不写入；下拉里是我输入过的值和别处填过的值，也可以手打"
        content.addSubview(msg)

        let save = NSButton(title: "保存并写入知识库", target: self, action: #selector(save))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        save.frame = NSRect(x: W - 176, y: 12, width: 156, height: 32)
        save.autoresizingMask = [.minXMargin]
        content.addSubview(save)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancel))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: W - 266, y: 12, width: 80, height: 32)
        cancel.autoresizingMask = [.minXMargin]
        content.addSubview(cancel)

        loadTokens()
        refreshHeader()
        layoutRows()
        let h = min(max(360, 66 + 56 + doc.frame.height + 6), 780)
        win.setContentSize(NSSize(width: W, height: h))
        layoutRows()
    }

    private func collect() {
        for r in rows { values[r.key] = r.read() }
        guard selected < projects.count else { return }
        let p = projects[selected]
        // 输入框里还没点「添加」的型号也算进去
        if let cb = modelCombo {
            let t = cb.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, !tokens.contains(where: { $0.lowercased() == t.lowercased() }) { tokens.append(t) }
            cb.stringValue = ""
        }
        values[key(scopeOf(p), "广和通产品型号")] = tokens.joined(separator: " / ")
        if let nf = nameField {
            let n = nf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if n == p.name { nameEdits[p.name] = nil } else { nameEdits[p.name] = n }
        }
    }

    private func makeCombo(_ f: MPEditField, key k: String, candidates: [String], rect: NSRect) -> NSComboBox {
        let cb = NSComboBox(frame: rect)
        cb.isEditable = true
        cb.completes = true
        cb.usesDataSource = false
        cb.font = EHT.mono(12)
        cb.textColor = EHT.text
        cb.addItems(withObjectValues: candidates)
        cb.stringValue = values[k] ?? f.value ?? ""
        cb.placeholderString = f.placeholder.isEmpty ? "填写，或从下拉里选" : f.placeholder
        return cb
    }

    private func makeLong(_ f: MPEditField, key k: String, rect: NSRect) -> (NSScrollView, NSTextView) {
        let sv = NSScrollView(frame: rect)
        sv.hasVerticalScroller = true
        sv.borderType = .noBorder
        sv.drawsBackground = false
        sv.wantsLayer = true
        sv.layer?.borderColor = EHT.line2.cgColor
        sv.layer?.borderWidth = 1
        sv.layer?.cornerRadius = 3
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: rect.width, height: rect.height))
        tv.isRichText = false
        tv.font = EHT.mono(12)
        tv.textColor = EHT.text
        tv.backgroundColor = EHT.bg2
        tv.insertionPointColor = EHT.green
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.string = values[k] ?? f.value ?? ""
        sv.documentView = tv
        return (sv, tv)
    }

    private func addLabel(_ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat,
                          _ color: NSColor = EHT.text3, _ size: CGFloat = 10.5, bold: Bool = false) {
        let l = NSTextField(labelWithString: s)
        l.font = EHT.mono(size, bold ? .bold : .regular)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        l.frame = NSRect(x: x, y: y, width: w, height: 16)
        doc.addSubview(l)
    }

    private func layoutFields(_ fields: [MPEditField], scope: MPEditScope, y: inout CGFloat,
                              x0: CGFloat, labelW: CGFloat, cx: CGFloat, cw: CGFloat, W: CGFloat) {
        var lastGroup = ""
        for f in fields where !f.multi {
            let focused = f.label == focusLabel
            if !f.isMissing && !showAll && !focused { continue }
            if f.group != lastGroup {
                lastGroup = f.group
                if y > 14 { y += 6 }
                addLabel(f.group, x0, y, W - 40, EHT.green, 11, bold: true)
                y += 24
            }
            let isLong = f.kind == .long
            let list = MPCustomerOptions.candidates(for: f, scope: scope, hub: customer.hub)
            let textH: CGFloat = isLong ? 58 : 26
            // 长文本：下面多一行「从已输入里选」，把以前敲过的内容直接插进来
            let h: CGFloat = isLong && !list.isEmpty ? textH + 24 : textH
            if focused {
                let hl = NSView(frame: NSRect(x: x0 - 8, y: y - 5, width: W - 24, height: h + 10))
                hl.wantsLayer = true
                hl.layer?.backgroundColor = EHT.green.withAlphaComponent(0.07).cgColor
                hl.layer?.borderColor = EHT.green.withAlphaComponent(0.55).cgColor
                hl.layer?.borderWidth = 1
                hl.layer?.cornerRadius = 3
                doc.addSubview(hl)
            }
            addLabel(f.label, x0, y + (textH - 16) / 2, labelW,
                     focused ? EHT.bright : (f.isMissing ? EHT.text2 : EHT.text3), 11.5, bold: focused)

            let k = key(scope, f.label)
            let rect = NSRect(x: cx, y: y, width: cw, height: textH)
            if isLong {
                let (sv, tv) = makeLong(f, key: k, rect: rect)
                doc.addSubview(sv)
                rows.append(Row(field: f, scope: scope, key: k, read: { tv.string }, focusView: tv, y: y))
                if !list.isEmpty {
                    let pw: CGFloat = 210
                    let p = MPHistoryPopup(frame: NSRect(x: cx + cw - pw, y: y + textH + 4, width: pw, height: 20),
                                           pullsDown: true)
                    p.font = EHT.mono(10.5)
                    p.addItem(withTitle: "从已输入里选（\(min(list.count, 20))）")
                    for v in list.prefix(20) {
                        p.addItem(withTitle: EHDraw.fit(v.replacingOccurrences(of: "\n", with: " "), EHT.mono(10.5), 250))
                        p.lastItem?.representedObject = v
                    }
                    p.target = self
                    p.action = #selector(historyPicked(_:))
                    p.onPick = { [weak tv] v in
                        guard let tv else { return }
                        let cur = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
                        tv.string = cur.isEmpty ? v : cur + "\n" + v
                        tv.needsDisplay = true
                    }
                    p.toolTip = "以前在这个字段敲过的内容；选了以后追加到文本框里（可再改）"
                    doc.addSubview(p)
                }
            } else {
                let cb = makeCombo(f, key: k, candidates: list, rect: rect)
                doc.addSubview(cb)
                rows.append(Row(field: f, scope: scope, key: k, read: { cb.stringValue }, focusView: cb, y: y))
            }
            y += h + 12
        }
    }

    /// 项目层：页签（并行）+ 项目框（项目名称 / 广和通产品型号 / 并进来的台账行）
    private func layoutProjectLayer(y: inout CGFloat, W: CGFloat, x0: CGFloat, labelW: CGFloat,
                                    cx: CGFloat, cw: CGFloat) {
        guard selected < projects.count else { return }
        let p = projects[selected]

        addLabel("客户项目（并行）", x0, y, 160, EHT.green, 11, bold: true)
        addLabel("每个项目的信息各填各的，不会串", x0 + 150, y, W - 40 - 150, EHT.text3, 10.5)
        y += 24

        var x = x0
        let addTitle = "＋ 新建项目"
        let addW = EHDraw.size(addTitle, EHT.mono(11.5)).width + 20
        for (i, q) in projects.enumerated() {
            let name = EHDraw.fit(displayName(q), EHT.mono(11.5), 170)
            let w = EHDraw.size(name, EHT.mono(11.5)).width + 20
            if x + w > W - 20 - addW - 6, x > x0 { x = x0; y += 26 }
            let b = NSButton(title: name, target: self, action: #selector(pickProject(_:)))
            b.tag = i
            b.isBordered = false
            b.font = EHT.mono(11.5)
            b.contentTintColor = i == selected ? EHT.bright : EHT.text2
            b.frame = NSRect(x: x, y: y, width: w, height: 22)
            b.wantsLayer = true
            b.layer?.backgroundColor = (i == selected ? EHT.green.withAlphaComponent(0.16) : EHT.bg2).cgColor
            b.layer?.borderColor = (i == selected ? EHT.green : EHT.line2).cgColor
            b.layer?.borderWidth = 1
            b.layer?.cornerRadius = 3
            b.toolTip = "\(displayName(q)) · 未收集 \(q.missingCount)/\(q.fields.count) 项"
            doc.addSubview(b)
            x += w + 6
        }
        if x + addW > W - 20 { x = x0; y += 26 }
        let add = NSButton(title: addTitle, target: self, action: #selector(addProject))
        add.isBordered = false
        add.font = EHT.mono(11.5)
        add.contentTintColor = EHT.cyan
        add.frame = NSRect(x: x, y: y, width: addW, height: 22)
        add.wantsLayer = true
        add.layer?.borderColor = EHT.cyan.withAlphaComponent(0.6).cgColor
        add.layer?.borderWidth = 1
        add.layer?.cornerRadius = 3
        doc.addSubview(add)
        y += 32

        // ── 项目框 ──
        let boxTop = y - 6
        var by = y
        addLabel("项目名称", x0, by + 4, labelW, EHT.text2, 11.5)
        let nf = NSTextField(frame: NSRect(x: cx, y: by, width: max(cw - 170, 120), height: 24))
        nf.stringValue = displayName(p)
        nf.font = EHT.mono(12)
        nf.textColor = EHT.text
        nf.backgroundColor = EHT.bg2
        nf.isBezeled = true
        nf.bezelStyle = .roundedBezel
        nf.placeholderString = p.origin == .legacy ? "给这个项目起个名字" : "项目名称"
        doc.addSubview(nf)
        nameField = nf
        let lackText = "未收集 \(p.missingCount)/\(p.fields.count)"
        let lackW = EHDraw.size(lackText, EHT.mono(10.5)).width
        addLabel(lackText, W - 24 - lackW, by + 4, lackW + 4, EHT.amber, 10.5)
        by += 34

        addLabel("广和通产品型号", x0, by + 4, labelW, EHT.text2, 11.5)
        var tx = cx
        for (ti, t) in tokens.enumerated() {
            let title = t + "  ×"
            let w = EHDraw.size(title, EHT.mono(11.5)).width + 14
            if tx + w > W - 24, tx > cx { tx = cx; by += 26 }
            let b = NSButton(title: title, target: self, action: #selector(removeToken(_:)))
            b.tag = ti
            b.isBordered = false
            b.font = EHT.mono(11.5)
            b.contentTintColor = EHT.cyan
            b.frame = NSRect(x: tx, y: by, width: w, height: 22)
            b.wantsLayer = true
            b.layer?.backgroundColor = EHT.cyan.withAlphaComponent(0.08).cgColor
            b.layer?.borderColor = EHT.cyan.withAlphaComponent(0.6).cgColor
            b.layer?.borderWidth = 1
            b.layer?.cornerRadius = 3
            b.toolTip = "点一下去掉这个型号"
            doc.addSubview(b)
            tx += w + 6
        }
        if !tokens.isEmpty { by += 28 }
        let addW2: CGFloat = 56
        let cb = NSComboBox(frame: NSRect(x: cx, y: by, width: max(cw - addW2 - 8, 120), height: 26))
        cb.isEditable = true
        cb.completes = true
        cb.usesDataSource = false
        cb.font = EHT.mono(12)
        cb.textColor = EHT.text
        if let mf = modelField {
            cb.addItems(withObjectValues: MPCustomerOptions.candidates(for: mf, scope: scopeOf(p), hub: customer.hub))
        }
        cb.placeholderString = "从下拉里选型号，或手打后点「添加」（可加多个）"
        cb.target = self
        cb.action = #selector(addTokenFromCombo)
        doc.addSubview(cb)
        modelCombo = cb
        let ab = NSButton(title: "添加", target: self, action: #selector(addTokenFromCombo))
        ab.bezelStyle = .rounded
        ab.font = EHT.mono(11.5)
        ab.frame = NSRect(x: cx + cb.frame.width + 8, y: by, width: addW2, height: 26)
        doc.addSubview(ab)
        by += 34

        if !p.merged.isEmpty {
            addLabel("台账里同型号的其它行已并进这个项目：", x0, by, W - 40, EHT.text3, 10.5)
            by += 20
            var mx = x0
            for m in p.merged {
                let on = pendingSplits.contains(m)
                let title = (on ? "取消拆出「" : "拆出「") + EHDraw.fit(m, EHT.mono(11), 120) + "」"
                let w = EHDraw.size(title, EHT.mono(11)).width + 16
                if mx + w > W - 24, mx > x0 { mx = x0; by += 24 }
                let b = NSButton(title: title, target: self, action: #selector(toggleSplit(_:)))
                b.isBordered = false
                b.font = EHT.mono(11)
                b.contentTintColor = on ? EHT.amber : EHT.text2
                b.frame = NSRect(x: mx, y: by, width: w, height: 20)
                b.wantsLayer = true
                b.layer?.borderColor = (on ? EHT.amber : EHT.line2).cgColor
                b.layer?.borderWidth = 1
                b.layer?.cornerRadius = 3
                b.toolTip = on ? "保存时不会拆" : "保存时给这一行单独建一个项目小节"
                doc.addSubview(b)
                mx += w + 6
            }
            by += 26
        }

        let box = NSView(frame: NSRect(x: x0 - 8, y: boxTop, width: W - 24, height: by - boxTop - 2))
        box.wantsLayer = true
        box.layer?.backgroundColor = EHT.bg2.withAlphaComponent(0.6).cgColor
        box.layer?.borderColor = EHT.line2.cgColor
        box.layer?.borderWidth = 1
        box.layer?.cornerRadius = 4
        doc.addSubview(box, positioned: .below, relativeTo: nil)
        y = by + 8
    }

    private func layoutRows() {
        for v in doc.subviews { v.removeFromSuperview() }
        rows.removeAll()
        nameField = nil
        modelCombo = nil
        let W = max(doc.frame.width, 360)
        let x0: CGFloat = 20, labelW: CGFloat = 178
        let cx = x0 + labelW + 12
        let cw = max(W - cx - 24, 120)
        var y: CGFloat = 14

        // 结构一览：客户 → 客户项目（并行）→ 广和通产品型号
        var modelList: [String] = []
        for p in projects {
            let f = p.fields.first { $0.label == "广和通产品型号" }
            for m in MPProject.splitModels(values[key(scopeOf(p), "广和通产品型号")] ?? f?.value)
            where !modelList.contains(where: { $0.lowercased() == m.lowercased() }) {
                modelList.append(m)
            }
        }
        let tree = "客户 \(customer.key)  ▸  客户项目 \(projects.count) 个（并行）  ▸  广和通产品型号："
            + (modelList.isEmpty ? "待填" : modelList.joined(separator: " ／ "))
        addLabel(tree, x0, y, W - 40, EHT.cyan, 11.5, bold: true)
        y += 28

        addLabel("客户层 · 一个客户一份", x0, y, W - 200, EHT.green, 11, bold: true)
        let custLack = customerFields.filter { $0.isMissing }.count
        let custLackText = "未收集 \(custLack)/\(customerFields.count)"
        let custLackW = EHDraw.size(custLackText, EHT.mono(10.5)).width
        addLabel(custLackText, W - 24 - custLackW, y, custLackW + 4, EHT.amber, 10.5)
        y += 24
        layoutFields(customerFields, scope: .customer, y: &y, x0: x0, labelW: labelW, cx: cx, cw: cw, W: W)

        y += 8
        let sep = NSView(frame: NSRect(x: x0 - 8, y: y, width: W - 24, height: 1))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = EHT.line.cgColor
        doc.addSubview(sep)
        y += 12

        layoutProjectLayer(y: &y, W: W, x0: x0, labelW: labelW, cx: cx, cw: cw)
        if selected < projects.count {
            layoutFields(MPCustomer.editFields(projects[selected].groups), scope: scopeOf(projects[selected]), y: &y,
                         x0: x0, labelW: labelW, cx: cx, cw: cw, W: W)
        }

        if rows.isEmpty {
            let none = NSTextField(labelWithString: "这个客户没有未收集的字段。勾上右上角可以改已收集的内容。")
            none.font = EHT.mono(11.5)
            none.textColor = EHT.text2
            none.frame = NSRect(x: x0, y: y, width: W - 40, height: 18)
            doc.addSubview(none)
            y += 30
        }
        doc.frame = NSRect(x: 0, y: 0, width: W, height: max(y + 10, scroll.contentSize.height))
    }

    // MARK: 动作

    @objc private func toggleAll() {
        collect()
        showAll = showAllBox.state == .on
        layoutRows()
    }

    @objc private func pickProject(_ sender: NSButton) {
        collect()
        selected = max(0, min(sender.tag, projects.count - 1))
        loadTokens()
        refreshHeader()
        layoutRows()
    }

    @objc private func addProject() {
        collect()
        var p = MPProject(name: "新项目 \(projects.count + 1)", origin: .section)
        p.isNew = true
        p.groups = MPCustomer.projectSchema.map { g in
            MPInfoGroup(title: g.0, hint: g.1,
                        fields: g.2.map { MPInfoField(label: $0.0, keys: $0.1, tableFirst: $0.2, value: nil) })
        }
        p.fields = p.groups.flatMap { $0.fields }
        projects.append(p)
        selected = projects.count - 1
        tokens = []
        refreshHeader()
        layoutRows()
        if let nf = nameField { win.makeFirstResponder(nf) }
    }

    @objc private func addTokenFromCombo() {
        collect()
        refreshHeader()
        layoutRows()
    }

    @objc private func removeToken(_ sender: NSButton) {
        collect()
        if sender.tag >= 0, sender.tag < tokens.count { tokens.remove(at: sender.tag) }
        if selected < projects.count {
            values[key(scopeOf(projects[selected]), "广和通产品型号")] = tokens.joined(separator: " / ")
        }
        layoutRows()
    }

    @objc private func toggleSplit(_ sender: NSButton) {
        collect()
        guard selected < projects.count else { return }
        for m in projects[selected].merged where sender.title.contains(EHDraw.fit(m, EHT.mono(11), 120)) {
            if pendingSplits.contains(m) { pendingSplits.remove(m) } else { pendingSplits.insert(m) }
        }
        layoutRows()
    }

    @objc private func historyPicked(_ sender: MPHistoryPopup) {
        if let item = sender.selectedItem, let v = item.representedObject as? String {
            sender.onPick?(v)
        }
        sender.selectItem(at: 0)
    }

    @objc private func cancel() { close() }

    @objc private func save() {
        collect()
        var changes: [MPCustomerWriter.Change] = []
        var renames: [MPCustomerWriter.Rename] = []
        var creates: [String] = []

        func diff(_ f: MPEditField, _ scope: MPEditScope, _ k: String) {
            let new = (values[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let old = (f.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !new.isEmpty, new != old else { return }
            changes.append(MPCustomerWriter.Change(field: f, value: new, scope: scope))
        }

        for f in customerFields { diff(f, .customer, key(.customer, f.label)) }

        for p in projects {
            let final = displayName(p)
            let projName = final.isEmpty ? "未命名项目" : final
            let writeScope: MPEditScope = p.origin == .legacy ? .legacy : .project(p.isNew ? projName : p.name)
            var touched = false
            for f in MPCustomer.editFields(p.groups) {
                let before = changes.count
                diff(f, writeScope, key(scopeOf(p), f.label))
                if changes.count > before { touched = true }
            }
            if p.isNew {
                if !final.isEmpty || touched { creates.append(projName) }
            } else if !final.isEmpty, final != p.name {
                renames.append(MPCustomerWriter.Rename(from: p.name, to: final, legacy: p.origin == .legacy))
            }
        }
        let splits = Array(pendingSplits)

        guard !changes.isEmpty || !renames.isEmpty || !creates.isEmpty || !splits.isEmpty else {
            msg.stringValue = "没有改动：填了新内容或改了已有值才会写入"
            msg.textColor = EHT.amber
            NSSound.beep()
            return
        }
        MPCustomerWriter.backup(file)
        let res = MPCustomerWriter.apply(file: file, changes: changes, renames: renames, splits: splits, creates: creates)
        guard res.ok else {
            msg.stringValue = res.message
            msg.textColor = EHT.red
            NSSound.beep()
            return
        }
        FD.log("客户信息补录：\(res.message)")
        // 记一笔：以后在别的客户 / 别的项目里，这个字段可以直接从下拉里选
        MPInputHistory.record(changes.map { ($0.field.label, $0.value) })
        let text = res.message
        close()
        onSaved?(text)
    }

    func show(host: NSWindow?) {
        if let old = MPCustomerEditCard.current, old !== self { old.close() }
        MPCustomerEditCard.current = self
        if let host {
            host.beginSheet(win, completionHandler: nil)
        } else {
            win.center()
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        DispatchQueue.main.async { [weak self] in self?.focusField() }
    }

    func focusField() {
        guard let r = rows.first(where: { $0.field.label == focusLabel }) else { return }
        // 目标行放在窗口中间偏上：上面的项目框（项目名称 / 型号）也留在视野里
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, r.y - scroll.contentSize.height * 0.45)))
        win.makeFirstResponder(r.focusView)
    }

    func close() {
        if let p = win.sheetParent { p.endSheet(win) } else { win.orderOut(nil) }
        if MPCustomerEditCard.current === self { MPCustomerEditCard.current = nil }
    }

    func windowWillClose(_ notification: Notification) {
        if MPCustomerEditCard.current === self { MPCustomerEditCard.current = nil }
    }

    func windowDidResize(_ notification: Notification) {
        collect()
        layoutRows()
    }

    /// 自检用：把卡片内容渲染成 PNG
    func snapshot(to path: String) {
        guard let v = win.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
        }
    }

    /// 列出当前可见的字段（自检输出用）
    func visibleLabels() -> [String] { rows.map { $0.field.label } }

    /// 当前选中的项目名（自检输出用）
    func currentProject() -> String { selected < projects.count ? displayName(projects[selected]) : "" }
}

// MARK: - 自检（不动真实知识库）

enum MPCustomerEditSelfTest {
    /// 用一份文本临时造一个客户（走和抽屉一样的解析路径）
    static func temp(_ c: MPCustomer, _ text: String) -> MPCustomer {
        let t = MPCustomer(hub: c.hub, key: c.key, doc: MPDoc(text))
        t.rawLine = c.rawLine
        t.line = c.line
        t.stage = c.stage
        t.risk = c.risk
        t.status = c.status
        t.updated = c.updated
        t.source = c.source
        t.names = c.names
        t.prepare(docs: [])
        return t
    }

    /// all = true：每个作用域的每个字段都写一遍，并且只认「按抽屉的规则能原样读回来」
    static func run(all: Bool = false) -> Int32 {
        let ci = MPCustomerIndex.shared
        ci.buildIfNeeded()
        ci.prepareAll()
        guard !ci.customers.isEmpty else {
            print("FAIL: 没有客户档案")
            return 1
        }
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("kb-edit-selftest", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        var fail = 0, total = 0
        for c in ci.customers {
            let src = MPIndex.shared.notes[c.hub].url
            let dst = tmp.appendingPathComponent(src.lastPathComponent)
            try? FileManager.default.removeItem(at: dst)
            try? FileManager.default.copyItem(at: src, to: dst)
            let t = temp(c, (try? String(contentsOf: dst, encoding: .utf8)) ?? "")

            var changes: [MPCustomerWriter.Change] = []
            // (写回作用域, 读回时按哪个项目名找, 字段标签, 期望值)
            var expect: [(MPEditScope, String?, String, String)] = []
            func add(_ f: MPEditField, _ scope: MPEditScope, _ lookup: String?) {
                let v = f.multi ? "自检-型号甲 / 自检-型号乙" : "自检-" + f.writeLabel
                changes.append(MPCustomerWriter.Change(field: f, value: v, scope: scope))
                expect.append((scope, lookup, f.label, v))
            }
            func pick(_ fields: [MPEditField], _ scope: MPEditScope, _ lookup: String?) {
                var seen = Set<String>()
                for f in fields {
                    guard all || (!seen.contains(f.group) && f.isMissing) else { continue }
                    seen.insert(f.group)
                    add(f, scope, lookup)
                }
                if !all {
                    seen.removeAll()
                    for f in fields where !f.isMissing {
                        guard !seen.contains(f.group) else { continue }
                        seen.insert(f.group)
                        add(f, scope, lookup)
                    }
                }
            }

            pick(t.customerEditFields(), .customer, nil)
            var renames: [MPCustomerWriter.Rename] = []
            var renamedTo: [String: String] = [:]
            for p in t.projects {
                pick(t.projectEditFields(p), p.origin == .legacy ? .legacy : .project(p.name), p.name)
            }
            // 另测：改名第一个项目
            if let p = t.projects.first {
                let to = "自检改名-" + p.name
                renames.append(MPCustomerWriter.Rename(from: p.name, to: to, legacy: p.origin == .legacy))
                renamedTo[p.name] = to
            }
            // 另测：新建一个项目并写一个字段
            let creates: [String] = ["自检新项目"]
            if let mf = MPCustomer.editFields(t.projects.first?.groups ?? []).first(where: { $0.label == "广和通产品型号" }) {
                changes.append(MPCustomerWriter.Change(field: mf, value: "自检-型号丙 / 自检-型号丁", scope: .project("自检新项目")))
                expect.append((.project("自检新项目"), "自检新项目", mf.label, "自检-型号丙 / 自检-型号丁"))
            }
            // 另测：把并进来的第一行拆成独立项目
            var splits: [String] = []
            if let m = t.projects.flatMap({ $0.merged }).first { splits.append(m) }

            let res = MPCustomerWriter.apply(file: dst, changes: changes, renames: renames,
                                             splits: splits, creates: creates, date: "2000-01-01")
            let d = MPDoc((try? String(contentsOf: dst, encoding: .utf8)) ?? "")
            let t2 = temp(c, d.raw)
            var bad: [String] = []
            for e in expect {
                let got: String?
                switch e.0 {
                case .customer:
                    got = t2.customerEditFields().first { $0.label == e.2 }?.value
                case .legacy:
                    got = t2.projects.first { $0.origin == .legacy }?.fields.first { $0.label == e.2 }?.value
                case .project:
                    let name = e.1.map { renamedTo[$0] ?? $0 } ?? ""
                    got = t2.projects.first { $0.name == name }?.fields.first { $0.label == e.2 }?.value
                }
                if got != e.3 { bad.append("\(e.1.map { "项目「\($0)」" } ?? "客户层")·\(e.2)") }
            }
            total += expect.count
            fail += bad.count

            // 改名 / 新建 / 拆分 是否生效
            for (from, to) in renamedTo where !t2.projects.contains(where: { $0.name == to }) {
                fail += 1
                bad.append("改名没生效：\(from) → \(to)")
            }
            if !t2.projects.contains(where: { $0.name == "自检新项目" }) {
                fail += 1
                bad.append("新建项目没生效")
            }
            for s in splits where !t2.projects.contains(where: { $0.name == s }) {
                fail += 1
                bad.append("拆分没生效：\(s)")
            }
            let stamp = d.front["updated_by"] == MPCustomerWriter.signer && d.front["updated"] == "2000-01-01"
                && d.raw.contains("## 变更记录") && d.raw.contains("2000-01-01｜\(MPCustomerWriter.signer)")
            if !stamp { fail += 1; bad.append("署名/变更记录") }
            let sec = res.newSections.isEmpty ? "" : "，新建章节：" + res.newSections.joined(separator: "、")
            print("\(bad.isEmpty ? "PASS" : "FAIL") \(c.key)：项目 \(t.projects.count) → \(t2.projects.count) 个，写入 \(res.written.count)/\(changes.count) 项\(sec)"
                  + (bad.isEmpty ? "" : "，读不回来：\(bad.joined(separator: "、"))"))
        }
        print(fail == 0 ? "PASS: 客户信息补录写回 \(ci.customers.count) 个客户档案、\(total) 项"
              : "FAIL: \(fail) 处")
        return fail == 0 ? 0 : 1
    }

    /// 写回后按抽屉的规则读回来（宽松版：整篇里能找到这个键和值）
    static func verify(doc: MPDoc, field: MPEditField, value: String) -> Bool {
        for l in doc.raw.components(separatedBy: "\n") {
            let low = l.lowercased()
            if field.keys.contains(where: { low.contains($0.lowercased()) }), l.contains(value) { return true }
        }
        return false
    }
}
