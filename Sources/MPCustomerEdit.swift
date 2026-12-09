//
//  MPCustomerEdit.swift
//  客户信息补录：抽屉里点「未收集」（或已收集的字段）→ 弹卡片 → 保存后直接写回客户档案笔记。
//  共性信息（别的客户档案里已经填过的值 + 少量内置枚举 + 型号卡里的型号）用下拉候选给出，也可以手打。
//
//  写回规则（按顺序，命中就停）：
//    1. frontmatter 里有这个键 → 改 frontmatter
//    2. 表格里首列含键名的那一行 → 改第二列
//    3. 「键名：值」的列表项 / 标签行 → 改冒号后面的值
//    4. 都没有 → 在分组对应的小节里加一行；没有合适的小节就新建一节
//  最后更新 frontmatter 的 updated / updated_by，并在「变更记录」小节追加一行（署名 KuroCat（客户信息补录））。
//
//  豆包（办公模式）· 2026-12-09：新建
//

import AppKit

// MARK: - 字段定义

enum MPEditKind { case combo, long }

struct MPEditMeta {
    var writeLabel: String? = nil      // 写回时用的行标签（缺省取第一个中文键名）
    var kind: MPEditKind = .combo
    var options: [String] = []         // 内置候选（枚举值）
    var placeholder: String = ""
    var noCandidates = false           // 不拿别的客户的值当候选（每家都不一样）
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
    let value: String?
    var isMissing: Bool { MPDoc.isMissing(value) }
}

extension MPCustomer {
    /// 补录用的附加信息，键 = MPCustomer.schema 里的字段标签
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

    /// 补录卡片要用的字段清单（顺序、分组与抽屉一致）
    func editFields() -> [MPEditField] {
        var out: [MPEditField] = []
        let zh = try? NSRegularExpression(pattern: "[\\u4e00-\\u9fff]")
        for (title, hint, fields) in MPCustomer.schema {
            for f in fields {
                let m = MPCustomer.editMeta[f.0] ?? MPEditMeta()
                let wl = m.writeLabel
                    ?? f.1.first(where: { k in
                        zh?.firstMatch(in: k, range: NSRange(location: 0, length: (k as NSString).length)) != nil
                    })
                    ?? f.1.first
                    ?? f.0
                out.append(MPEditField(group: title, hint: hint, label: f.0, keys: f.1, tableFirst: f.2,
                                       writeLabel: wl, kind: m.kind, options: m.options,
                                       placeholder: m.placeholder, noCandidates: m.noCandidates,
                                       value: doc.value(f.1, tableFirst: f.2)))
            }
        }
        return out
    }
}

// MARK: - 下拉候选（共性信息）

enum MPCustomerOptions {
    /// 别的客户档案里这个字段已经填过的值，出现次数多的排前面
    static func fromOthers(_ f: MPEditField, excluding hub: Int) -> [String] {
        guard !f.noCandidates else { return [] }
        var count: [String: Int] = [:]
        var order: [String] = []
        for c in MPCustomerIndex.shared.customers where c.hub != hub {
            guard let v = c.doc.value(f.keys, tableFirst: f.tableFirst), !MPDoc.isMissing(v) else { continue }
            let t = v.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, t.count <= 40 else { continue }
            if count[t] == nil { order.append(t) }
            count[t, default: 0] += 1
        }
        return order.sorted { count[$0]! > count[$1]! }
    }

    /// 型号卡里的型号（给「主用平台」这类字段当候选）
    static func modelNames() -> [String] {
        var out: [String] = []
        for n in MPIndex.shared.notes {
            guard n.title.hasPrefix("型号-") || n.title.hasPrefix("型号卡-") || n.rel.contains("/型号卡/") else { continue }
            var name = n.title
            for p in ["型号卡-", "型号-"] where name.hasPrefix(p) { name = String(name.dropFirst(p.count)) }
            let parts = name.split(separator: "-").map(String.init)
            for cand in [parts.first, parts.count > 1 ? parts[1] : nil, name].compactMap({ $0 }) {
                let t = cand.trimmingCharacters(in: .whitespaces)
                if t.count >= 2, !out.contains(t) { out.append(t) }
            }
        }
        return out
    }

    static func candidates(for f: MPEditField, excluding hub: Int) -> [String] {
        var out = fromOthers(f, excluding: hub)
        for o in f.options where !out.contains(o) { out.append(o) }
        if f.label == "芯片平台 / 主用平台" {
            for m in modelNames() where !out.contains(m) { out.append(m) }
        }
        return Array(out.prefix(16))
    }
}

// MARK: - 写回知识库

enum MPCustomerWriter {
    struct Change {
        let field: MPEditField
        let value: String
    }

    struct Result {
        let ok: Bool
        let message: String
        let written: [String]
        var newSections: [String] = []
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
    private static func tableRowIndex(_ keys: [String], lines: [String], from: Int) -> Int? {
        guard from < lines.count else { return nil }
        let lowered = keys.map { $0.lowercased() }
        for i in from..<lines.count {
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
        if f.tableFirst, let i = tableRowIndex(f.keys, lines: lines, from: bodyStart) { return .tableRow(i) }
        if fmEnd > fmStart, let fi = frontmatterIndex(f.keys, lines: lines, from: fmStart + 1, to: fmEnd) {
            // frontmatter 里是占位值、表格里有实值时，读取规则显示的是表格那一行，所以也改那一行
            if MPDoc.isMissing(frontmatterValue(lines[fi])),
               let i = tableRowIndex(f.keys, lines: lines, from: bodyStart) { return .tableRow(i) }
            return .frontmatter(fi)
        }
        if let i = tableRowIndex(f.keys, lines: lines, from: bodyStart) { return .tableRow(i) }
        if let i = labelLineIndex(f.keys, lines: lines, from: bodyStart) { return .labelLine(i) }
        return .append
    }

    /// 只算落点、不改文件：返回 (落点类型, 目标行原文)。给人工核对「会不会改错行」用
    static func audit(file: URL, field f: MPEditField) -> (kind: String, line: String) {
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
        switch resolve(f, lines: lines, fmStart: fmStart, fmEnd: fmEnd) {
        case .frontmatter(let i): return ("frontmatter", lines[i].trimmingCharacters(in: .whitespaces))
        case .tableRow(let i): return ("表格改值", lines[i].trimmingCharacters(in: .whitespaces))
        case .labelLine(let i): return ("列表项改值", lines[i].trimmingCharacters(in: .whitespaces))
        case .append:
            var probe = lines
            let sec = appendRow(f, value: "…", lines: &probe, from: fmEnd >= 0 ? fmEnd + 1 : 0)
            let row = "| \(f.writeLabel) | … |"
            return sec == nil ? ("主表加行", row) : ("新建章节", "## \(sec) ← \(row)")
        }
    }

    private static func labelLineIndex(_ keys: [String], lines: [String], from: Int) -> Int? {
        guard from < lines.count else { return nil }
        for k in keys where k.count >= 2 {
            let p = "^\\s*(?:[-*+]\\s+|\\d+[.、)]\\s+)?\\**\\s*"
                + NSRegularExpression.escapedPattern(for: k) + "\\s*\\**\\s*[：:]"
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { continue }
            for i in from..<lines.count {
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
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        var c = cells(line)
        guard c.count >= 2 else { return line }
        c[1] = value
        return indent + "| " + c.joined(separator: " | ") + " |"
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
    static func apply(file: URL, changes: [Change], date: String = today()) -> Result {
        guard !changes.isEmpty else { return Result(ok: false, message: "没有要写入的内容", written: []) }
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

        var written: [String] = []
        var parts: [String] = []
        var newSections: [String] = []
        for ch in changes {
            let v = sanitize(ch.value)
            guard !v.isEmpty else { continue }
            let r = writeField(ch.field, value: v, lines: &lines, fmStart: fmStart, fmEnd: fmEnd)
            if r.ok {
                written.append(ch.field.writeLabel)
                parts.append("\(ch.field.writeLabel) = " + (v.count > 20 ? String(v.prefix(20)) + "…" : v))
                if let s = r.newSection, !newSections.contains(s) { newSections.append(s) }
            }
        }
        guard !written.isEmpty else { return Result(ok: false, message: "没有可写入的字段", written: []) }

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
        return Result(ok: true,
                      message: "已写入 \(file.lastPathComponent)：\(written.joined(separator: "、"))\(sec)",
                      written: written, newSections: newSections)
    }

    /// 自检：写回后这个字段能不能按原来的规则读出来
    static func verify(doc: MPDoc, field: MPEditField, value: String) -> Bool {
        if doc.value(field.keys, tableFirst: field.tableFirst) == value { return true }
        for l in doc.raw.components(separatedBy: "\n") {
            let low = l.lowercased()
            if field.keys.contains(where: { low.contains($0.lowercased()) }), l.contains(value) { return true }
        }
        return false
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

final class MPCustomerEditCard: NSObject, NSWindowDelegate {
    private static var current: MPCustomerEditCard?

    private struct Row {
        let field: MPEditField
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
    private let showAllBox: NSButton
    private var rows: [Row] = []
    private var fields: [MPEditField] = []
    private var values: [String: String] = [:]
    private var showAll = false

    init(customer: MPCustomer, file: URL, focus: String?, onSaved: ((String) -> Void)?) {
        self.customer = customer
        self.file = file
        self.focusLabel = focus
        self.onSaved = onSaved
        self.fields = customer.editFields()
        self.win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 600),
                            styleMask: [.titled, .closable, .resizable],
                            backing: .buffered, defer: false)
        self.showAllBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        super.init()
        win.title = "完善客户信息 · \(customer.key)"
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.delegate = self
        win.minSize = NSSize(width: 560, height: 360)
        build()
    }

    // MARK: 搭界面

    private func build() {
        let W: CGFloat = 660, H: CGFloat = 600
        let content = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        content.wantsLayer = true
        content.layer?.backgroundColor = EHT.bg.cgColor
        win.contentView = content

        let lack = fields.filter { $0.isMissing }.count
        let title = NSTextField(labelWithString: "完善客户信息 · \(customer.key)")
        title.font = EHT.mono(15, .bold)
        title.textColor = EHT.bright
        title.frame = NSRect(x: 20, y: H - 34, width: W - 260, height: 22)
        title.autoresizingMask = [.width, .minYMargin]
        content.addSubview(title)

        let rel = file.path.replacingOccurrences(of: MPIndex.vault.path + "/", with: "")
        let sub = NSTextField(labelWithString: "\(rel) · 未收集 \(lack) 项 / 共 \(fields.count) 项 · 保存后直接写入这篇笔记")
        sub.font = EHT.mono(10.5)
        sub.textColor = EHT.text3
        sub.lineBreakMode = .byTruncatingTail
        sub.frame = NSRect(x: 20, y: H - 54, width: W - 40, height: 16)
        sub.autoresizingMask = [.width, .minYMargin]
        content.addSubview(sub)

        showAllBox.title = "显示已收集的 \(fields.count - lack) 项（可改）"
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
        msg.stringValue = "留空的不写入；下拉里是别的客户已经填过的值，也可以手打"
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

        layoutRows()
        let h = min(max(360, 66 + 56 + doc.frame.height + 6), 780)
        win.setContentSize(NSSize(width: W, height: h))
        layoutRows()
    }

    private func collect() {
        for r in rows { values[r.field.label] = r.read() }
    }

    private func makeCombo(_ f: MPEditField, candidates: [String], rect: NSRect) -> NSComboBox {
        let cb = NSComboBox(frame: rect)
        cb.isEditable = true
        cb.completes = true
        cb.usesDataSource = false
        cb.font = EHT.mono(12)
        cb.textColor = EHT.text
        cb.addItems(withObjectValues: candidates)
        cb.stringValue = values[f.label] ?? f.value ?? ""
        cb.placeholderString = f.placeholder.isEmpty ? "填写，或从下拉里选" : f.placeholder
        return cb
    }

    private func makeLong(_ f: MPEditField, rect: NSRect) -> (NSScrollView, NSTextView) {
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
        tv.string = values[f.label] ?? f.value ?? ""
        sv.documentView = tv
        return (sv, tv)
    }

    private func layoutRows() {
        for v in doc.subviews { v.removeFromSuperview() }
        rows.removeAll()
        let W = max(doc.frame.width, 320)
        let x0: CGFloat = 20, labelW: CGFloat = 178
        let cx = x0 + labelW + 12
        let cw = max(W - cx - 24, 120)
        var y: CGFloat = 14
        var lastGroup = ""
        for f in fields {
            let focused = f.label == focusLabel
            if !f.isMissing && !showAll && !focused { continue }
            if f.group != lastGroup {
                lastGroup = f.group
                if y > 14 { y += 6 }
                let g = NSTextField(labelWithString: f.group)
                g.font = EHT.mono(11, .bold)
                g.textColor = EHT.green
                g.frame = NSRect(x: x0, y: y, width: W - 40, height: 16)
                doc.addSubview(g)
                y += 24
            }
            let h: CGFloat = f.kind == .long ? 58 : 26
            if focused {
                let hl = NSView(frame: NSRect(x: x0 - 8, y: y - 5, width: W - 24, height: h + 10))
                hl.wantsLayer = true
                hl.layer?.backgroundColor = EHT.green.withAlphaComponent(0.07).cgColor
                hl.layer?.borderColor = EHT.green.withAlphaComponent(0.55).cgColor
                hl.layer?.borderWidth = 1
                hl.layer?.cornerRadius = 3
                doc.addSubview(hl)
            }
            let lb = NSTextField(labelWithString: f.label)
            lb.font = EHT.mono(11.5, focused ? .bold : .regular)
            lb.textColor = focused ? EHT.bright : (f.isMissing ? EHT.text2 : EHT.text3)
            lb.lineBreakMode = .byTruncatingTail
            lb.frame = NSRect(x: x0, y: y + (h - 16) / 2, width: labelW, height: 16)
            doc.addSubview(lb)

            let rect = NSRect(x: cx, y: y, width: cw, height: h)
            if f.kind == .long {
                let (sv, tv) = makeLong(f, rect: rect)
                doc.addSubview(sv)
                rows.append(Row(field: f, read: { tv.string }, focusView: tv, y: y))
            } else {
                let cb = makeCombo(f, candidates: MPCustomerOptions.candidates(for: f, excluding: customer.hub), rect: rect)
                doc.addSubview(cb)
                rows.append(Row(field: f, read: { cb.stringValue }, focusView: cb, y: y))
            }
            y += h + 12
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

    @objc private func cancel() { close() }

    @objc private func save() {
        var changes: [MPCustomerWriter.Change] = []
        for r in rows {
            let v = r.read().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !v.isEmpty else { continue }
            let old = (r.field.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if v == old { continue }
            changes.append(MPCustomerWriter.Change(field: r.field, value: v))
        }
        guard !changes.isEmpty else {
            msg.stringValue = "没有改动：填了新内容或改了已有值才会写入"
            msg.textColor = EHT.amber
            NSSound.beep()
            return
        }
        MPCustomerWriter.backup(file)
        let res = MPCustomerWriter.apply(file: file, changes: changes)
        guard res.ok else {
            msg.stringValue = res.message
            msg.textColor = EHT.red
            NSSound.beep()
            return
        }
        FD.log("客户信息补录：\(res.message)")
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
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, r.y - 30)))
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
}

// MARK: - 自检（不动真实知识库）

enum MPCustomerEditSelfTest {
    /// all = true：每个字段都写一遍，并且只认「按抽屉的规则能原样读回来」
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

            // 默认：每组挑第一个未收集字段 + 第一个已收集字段（改成新值）；all：全部字段
            var changes: [MPCustomerWriter.Change] = []
            var seen = Set<String>()
            for f in c.editFields() {
                guard all || !seen.contains(f.group) else { continue }
                if all || f.isMissing {
                    seen.insert(f.group)
                    changes.append(MPCustomerWriter.Change(field: f, value: "自检-" + f.writeLabel))
                }
            }
            if !all {
                seen.removeAll()
                for f in c.editFields() {
                    guard !seen.contains(f.group) else { continue }
                    if !f.isMissing {
                        seen.insert(f.group)
                        changes.append(MPCustomerWriter.Change(field: f, value: "自检-" + f.writeLabel))
                    }
                }
            }
            let res = MPCustomerWriter.apply(file: dst, changes: changes, date: "2000-01-01")
            let d = MPDoc((try? String(contentsOf: dst, encoding: .utf8)) ?? "")
            var bad: [String] = []
            for ch in changes {
                let strict = d.value(ch.field.keys, tableFirst: ch.field.tableFirst) == ch.value
                if strict { continue }
                if all || !MPCustomerWriter.verify(doc: d, field: ch.field, value: ch.value) {
                    bad.append(ch.field.label)
                }
            }
            total += changes.count
            fail += bad.count
            let stamp = d.front["updated_by"] == MPCustomerWriter.signer && d.front["updated"] == "2000-01-01"
                && d.raw.contains("## 变更记录") && d.raw.contains("2000-01-01｜\(MPCustomerWriter.signer)")
            if !stamp { fail += 1; bad.append("署名/变更记录") }
            let sec = res.newSections.isEmpty ? "" : "，新建章节：" + res.newSections.joined(separator: "、")
            print("\(bad.isEmpty ? "PASS" : "FAIL") \(c.key)：写入 \(res.written.count)/\(changes.count) 项\(sec)"
                  + (bad.isEmpty ? "" : "，读不回来：\(bad.joined(separator: "、"))"))
        }
        print(fail == 0 ? "PASS: 客户信息补录写回 \(ci.customers.count) 个客户档案、\(total) 项"
              : "FAIL: \(fail) 处")
        return fail == 0 ? 0 : 1
    }
}
