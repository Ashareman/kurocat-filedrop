//
//  MPCustomer.swift
//  客户项目维度的归纳：把「客户档案」页当枢纽，把散落的相关笔记归到同一个客户项目下。
//  点击图谱里的客户节点后，宫殿左侧罗列已收集到的信息；信息范围参考广和通三份
//  《客户项目导入需求评估表》（MCS / MTC / MBB）。
//  豆包（办公模式）· 2026-12-09：新建
//

import AppKit

// MARK: - 产品线归一

enum MPCustomerLine {
    /// 展示顺序：MCS / MTC / MBB / AIC 四条产品线（豆包（办公模式）· 2026-12-09：用户确认 AIC 是单独一条产品线）
    static let order = ["MCS", "MTC", "MBB", "AIC", "通用"]

    /// 库内 product_line → 展示用产品线。
    /// 库内把智能模组记作 SOC，对外按 MCS 归口（BBPOS 的工程前缀即 MCS0839，评估表也在 MCS 模板里）。
    /// 映射可用 ~/.filedrop/product-lines.json 覆盖，例如 {"SOC":"MCS"}
    static func normalize(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return "通用" }
        let up = t.uppercased()
        if let m = overrides()[up] { return m }
        switch up {
        case "SOC", "MCS": return "MCS"
        case "MTC": return "MTC"
        case "MBB": return "MBB"
        case "AIC": return "AIC"
        default: return t
        }
    }

    private static var cachedOverrides: [String: String]?
    private static func overrides() -> [String: String] {
        if let o = cachedOverrides { return o }
        var o: [String: String] = [:]
        let u = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/product-lines.json")
        if let d = try? Data(contentsOf: u),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: String] {
            for (k, v) in j { o[k.uppercased()] = v }
        }
        cachedOverrides = o
        return o
    }

    static func color(_ line: String) -> NSColor {
        switch line {
        case "MCS": return NSColor(srgbRed: 0.353, green: 0.663, blue: 1.0, alpha: 1)   // #5AA9FF
        case "MTC": return FDTheme.ok
        case "MBB": return FDTheme.accent
        case "AIC": return NSColor(srgbRed: 0.710, green: 0.549, blue: 1.0, alpha: 1)   // #B58CFF
        default:    return NSColor(white: 0.62, alpha: 1)
        }
    }

    static func sortIndex(_ line: String) -> Int {
        order.firstIndex(of: line) ?? (order.count + 1)
    }
}

// MARK: - 极简 Markdown 解析（frontmatter / 章节 / 表格 / 列表 / 复选框，够用就行）

struct MPDoc {
    var front: [String: String] = [:]
    var frontList: [String: [String]] = [:]
    /// (章节标题, 正文行)；标题为 "" 表示第一个 ## 之前的内容
    var sections: [(title: String, body: [String])] = []
    let raw: String

    init(_ text: String) {
        raw = text
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        // frontmatter
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var i = 1
            var lastKey: String?
            var closed = false
            while i < lines.count {
                let l = lines[i]
                let t = l.trimmingCharacters(in: .whitespaces)
                if t == "---" { i += 1; closed = true; break }
                if t.hasPrefix("- "), let k = lastKey {
                    frontList[k, default: []].append(MPDoc.unquote(String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)))
                } else if !l.hasPrefix(" "), !l.hasPrefix("\t"), let c = l.firstIndex(of: ":") {
                    let k = String(l[l.startIndex..<c]).trimmingCharacters(in: .whitespaces).lowercased()
                    let v = String(l[l.index(after: c)...]).trimmingCharacters(in: .whitespaces)
                    lastKey = k
                    if v.hasPrefix("["), v.hasSuffix("]") {
                        let items = v.dropFirst().dropLast().split(separator: ",")
                            .map { MPDoc.unquote($0.trimmingCharacters(in: .whitespaces)) }
                            .filter { !$0.isEmpty }
                        frontList[k] = items
                        front[k] = items.joined(separator: " / ")
                    } else if v.isEmpty {
                        front[k] = ""
                    } else {
                        front[k] = MPDoc.unquote(v)
                    }
                }
                i += 1
            }
            if closed { lines = Array(lines[i...]) }
        }

        // 章节（只认二级标题）
        var cur = ""
        var buf: [String] = []
        for l in lines {
            if l.hasPrefix("## ") {
                sections.append((cur, buf))
                cur = MPDoc.stripNumbering(String(l.dropFirst(3)).trimmingCharacters(in: .whitespaces))
                buf = []
            } else {
                buf.append(l)
            }
        }
        sections.append((cur, buf))
    }

    private static func unquote(_ s: String) -> String {
        if s.count >= 2, (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    static func stripNumbering(_ s: String) -> String {
        if let r = s.range(of: #"^\d+[\.、]\s*"#, options: .regularExpression) {
            return String(s[r.upperBound...])
        }
        return s
    }

    func sectionBody(_ keyword: String) -> [String]? {
        for s in sections where s.title.contains(keyword) { return s.body }
        return nil
    }

    /// 表格数据行（丢掉表头与分隔行）
    static func tableRows(_ body: [String]) -> [[String]] {
        var out: [[String]] = []
        var inTable = false
        for l in body {
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("|") else { inTable = false; continue }
            var cells = t.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if cells.first?.isEmpty == true { cells.removeFirst() }
            if cells.last?.isEmpty == true { cells.removeLast() }
            if cells.isEmpty { continue }
            let isSep = cells.allSatisfy { c in !c.isEmpty && c.allSatisfy { $0 == "-" || $0 == ":" } }
            if isSep { continue }
            if !inTable { inTable = true; continue }   // 表头
            out.append(cells)
        }
        return out
    }

    func rows(in keyword: String) -> [[String]] {
        guard let body = sectionBody(keyword) else { return [] }
        return MPDoc.tableRows(body)
    }

    static let missingWords: Set<String> = ["待确认", "未知", "-", "—", "n/a", "na", "无", "暂无", "？", "?"]

    static func isMissing(_ v: String?) -> Bool {
        guard let v else { return true }
        let t = v.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || missingWords.contains(t.lowercased())
    }

    /// 按候选键名找值：frontmatter → 各章节表格里「首列含键名」的行
    /// tableFirst：表格里的说法通常比 frontmatter 更细（比如「客户代号」一行带内部简称）
    /// skipProjects：客户层字段不认「## 项目 · X」小节里的行（那是项目层的信息）
    func value(_ keys: [String], tableFirst: Bool = false, skipProjects: Bool = false) -> String? {
        if tableFirst, let v = tableValue(keys, skipProjects: skipProjects) { return v }
        for k in keys {
            if let v = front[k.lowercased()], !MPDoc.isMissing(v) { return MPDoc.clean(v) }
        }
        return tableValue(keys, skipProjects: skipProjects) ?? labelValue(keys, skipProjects: skipProjects)
    }

    /// 规范项目小节的标题：「## 项目 · 名称」→ 名称
    static func projectName(inSection title: String) -> String? {
        let t = stripNumbering(title).trimmingCharacters(in: .whitespaces)
        for p in ["项目 · ", "项目·", "项目 - ", "项目-"] where t.hasPrefix(p) {
            let n = String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            return n.isEmpty ? nil : n
        }
        return nil
    }

    /// 豆包（办公模式）· 2026-12-09：补录卡片能改「- **键名**：值」这种列表项，读取也要认它，
    /// 否则写进去之后抽屉还是显示未收集。规则与 MPCustomerWriter.labelLineIndex 一致。
    func labelValue(_ keys: [String], skipProjects: Bool = false) -> String? {
        for k in keys where k.count >= 2 {
            let p = "^\\s*(?:[-*+]\\s+|\\d+[.、)]\\s+)?\\**\\s*"
                + NSRegularExpression.escapedPattern(for: k) + "\\s*\\**\\s*[：:]"
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { continue }
            for s in sections {
                if skipProjects, MPDoc.projectName(inSection: s.title) != nil { continue }
                for l in s.body where !l.trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    let ns = l as NSString
                    guard let m = re.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) else { continue }
                    let v = ns.substring(from: m.range.upperBound).trimmingCharacters(in: .whitespaces)
                    if !MPDoc.isMissing(v) { return MPDoc.clean(v) }
                }
            }
        }
        return nil
    }

    /// 豆包（办公模式）· 2026-12-09：与补录卡片的写回规则保持一致——
    /// 两列表按「首列含键名」（忽略大小写）；三列及以上（项目 / 任务表）只认首列与键名完全相等，
    /// 否则「SQ806-W 二供 PCB 导入」这类项目名行会被当成「二供」字段读进来，补录后抽屉也不变。
    func tableValue(_ keys: [String], skipProjects: Bool = false) -> String? {
        let lowered = keys.map { $0.lowercased() }
        for s in sections {
            if skipProjects, MPDoc.projectName(inSection: s.title) != nil { continue }
            for row in MPDoc.tableRows(s.body) where row.count >= 2 {
                let head = MPDoc.clean(row[0]).lowercased()
                let hit = row.count == 2
                    ? lowered.contains(where: { !$0.isEmpty && head.contains($0) })
                    : lowered.contains(head)
                if hit, !MPDoc.isMissing(row[1]) { return MPDoc.clean(row[1]) }
            }
        }
        return nil
    }

    /// 一段正文里的所有表格：(表头, 数据行)；分隔行已丢掉
    static func tables(_ body: [String]) -> [(header: [String], rows: [[String]])] {
        var out: [(header: [String], rows: [[String]])] = []
        var i = 0
        while i < body.count {
            guard body[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") else { i += 1; continue }
            var block: [[String]] = []
            var j = i
            while j < body.count, body[j].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                var cells = body[j].trimmingCharacters(in: .whitespaces)
                    .split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.first?.isEmpty == true { cells.removeFirst() }
                if cells.last?.isEmpty == true { cells.removeLast() }
                if !cells.isEmpty, !cells.allSatisfy({ c in !c.isEmpty && c.allSatisfy { $0 == "-" || $0 == ":" } }) {
                    block.append(cells)
                }
                j += 1
            }
            if let h = block.first { out.append((header: h, rows: Array(block.dropFirst()))) }
            i = j
        }
        return out
    }

    /// 章节里的列表项（- / 数字. / > 引用），去掉标记
    func bullets(in keyword: String, limit: Int = 20) -> [String] {
        guard let body = sectionBody(keyword) else { return [] }
        var out: [String] = []
        for l in body {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("|") { continue }
            if t.hasPrefix("- ") {
                out.append(MPDoc.clean(String(t.dropFirst(2))))
            } else if let r = t.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                out.append(MPDoc.clean(String(t[r.upperBound...])))
            } else if t.hasPrefix("> ") {
                out.append(MPDoc.clean(String(t.dropFirst(2))))
            }
        }
        return Array(out.prefix(limit))
    }

    /// 全文所有复选框行
    func checkboxes() -> [(done: Bool, text: String, section: String)] {
        var out: [(Bool, String, String)] = []
        for s in sections {
            for l in s.body {
                let t = l.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("- [ ] ") {
                    out.append((false, MPDoc.clean(String(t.dropFirst(6))), s.title))
                } else if t.lowercased().hasPrefix("- [x] ") {
                    out.append((true, MPDoc.clean(String(t.dropFirst(6))), s.title))
                }
            }
        }
        return out
    }

    /// 文本里的 [[双链]] 目标（只留最后一段路径）
    static func links(in s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: #"\[\[([^\]\|]+)(\|[^\]]+)?\]\]"#)
        let ns = s as NSString
        var out: [String] = []
        re.enumerateMatches(in: s, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            let target = ns.substring(with: m.range(at: 1))
            let t = target.split(separator: "/").last.map(String.init) ?? target
            if !t.isEmpty, !out.contains(t) { out.append(t) }
        }
        return out
    }

    /// 去掉 **、`、<br>，把 [[a|b]] 换成 b、[[a/b]] 换成 b
    static func clean(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        let re = try! NSRegularExpression(pattern: #"\[\[([^\]\|]+)(\|([^\]]+))?\]\]"#)
        let ns = t as NSString
        var out = ""
        var last = 0
        re.enumerateMatches(in: t, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let target = ns.substring(with: m.range(at: 1))
            let alias = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : nil
            out += alias ?? (target.split(separator: "/").last.map(String.init) ?? target)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out.replacingOccurrences(of: "<br>", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 待办与信息项

struct MPTodo {
    let text: String
    let source: String
    let note: Int?
}

struct MPInfoField {
    let label: String
    let keys: [String]
    let tableFirst: Bool
    let value: String?
    var isMissing: Bool { MPDoc.isMissing(value) }
}

struct MPInfoGroup {
    let title: String
    let hint: String?
    var fields: [MPInfoField]
}

// MARK: - 客户项目（并行）

/// 一个客户项目：客户 → 客户项目（并行）→ 广和通产品型号（一个或多个）。
/// 豆包（办公模式）· 2026-12-09：按用户给的结构「客户 ⇒ 客户项目 A — 广和通产品型号 A；客户项目 B — 型号 B 或 A 或 C」新建。
struct MPProject {
    enum Origin {
        case section   // 有自己的「## 项目 · 名称」小节（补录卡片写出来的规范结构）
        case ledger    // 来自「当前项目 / 台账」多列表里的一行，还没有自己的小节
        case legacy    // 客户只有一个项目，信息散在 frontmatter + 各 2 列表（旧结构，沿用全局读写）
    }

    var name: String
    var origin: Origin
    var isNew = false                 // 本次在卡片里新建、还没写进笔记
    var sectionBody: [String]? = nil  // 规范小节的正文行
    var ledgerHeader: [String] = []   // 台账表头
    var ledgerCells: [String] = []    // 台账这一行的各格（已 clean）
    var models: Set<String> = []      // 这一行认出来的型号（用来把同型号的台账行并成一个项目）
    var merged: [String] = []         // 同型号、被并进来的其它台账行名
    var groups: [MPInfoGroup] = []    // 项目层字段（按分组）
    var fields: [MPInfoField] = []    // 项目层字段（平铺，顺序同 groups）
    var missingCount: Int { fields.filter { $0.isMissing }.count }

    init(name: String, origin: Origin) {
        self.name = name
        self.origin = origin
    }

    /// 台账小节：「当前项目」「台账」
    static func isLedgerTitle(_ t: String) -> Bool {
        t.contains("当前项目") || t.contains("台账")
    }

    /// 「A / B」「A 或 B」「A、B」→ [A, B]
    static func splitModels(_ s: String?) -> [String] {
        guard let s else { return [] }
        var parts: [String] = []
        for chunk in s.components(separatedBy: CharacterSet(charactersIn: "/、,，;；")) {
            for p in chunk.components(separatedBy: "或") where !p.trimmingCharacters(in: .whitespaces).isEmpty {
                parts.append(p)
            }
        }
        var out: [String] = []
        for p in parts {
            let t = MPDoc.clean(p).trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, !MPDoc.isMissing(t), t.count <= 40 else { continue }
            if !out.contains(where: { $0.lowercased() == t.lowercased() }) { out.append(t) }
        }
        return out
    }

    /// 整格就是一个型号：字母数字 + - _ . 空格
    static func isModelish(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2, t.count <= 24 else { return false }
        guard t.range(of: "^[A-Za-z0-9][A-Za-z0-9\\-_. ]*$", options: .regularExpression) != nil else { return false }
        return !["MCS", "MTC", "MBB", "AIC", "SOC", "通用"].contains(t.uppercased())
    }

    /// 台账一行里认出来的型号：先看「平台 / 型号」列，没有这种列就看项目名那一格
    static func modelTokens(header: [String], cells: [String]) -> Set<String> {
        var text = ""
        for (i, h) in header.enumerated() where i > 0 && i < cells.count {
            let low = h.lowercased()
            if low.contains("型号") || low.contains("平台") || low.contains("模组") { text += " " + cells[i] }
        }
        let pool: [String] = text.isEmpty ? (cells.first.map { [$0] } ?? []) : [text]
        var out: Set<String> = []
        for m in MPModelCatalog.names().sorted(by: { $0.count > $1.count })
        where pool.joined().lowercased().contains(m.lowercased()) {
            out.insert(m)
        }
        if out.isEmpty {
            for c in pool where isModelish(c) { out.insert(c.trimmingCharacters(in: .whitespaces)) }
        }
        return out
    }

    /// 解析出一个客户的全部项目：台账行（按台账顺序）+ 规范小节；都没有就是旧结构的单个项目
    static func parse(doc: MPDoc, customer c: MPCustomer) -> [MPProject] {
        var canon: [String: MPProject] = [:]
        var canonOrder: [String] = []
        for s in doc.sections {
            guard let n = MPDoc.projectName(inSection: s.title) else { continue }
            let key = n.lowercased()
            if canon[key] == nil { canonOrder.append(n) }
            var p = MPProject(name: n, origin: .section)
            p.sectionBody = s.body
            canon[key] = p
        }

        var list: [MPProject] = []
        var ledgerRowCount = 0
        for s in doc.sections where isLedgerTitle(s.title) {
            for t in MPDoc.tables(s.body) where t.header.count >= 3 {
                for r in t.rows where r.count >= 2 {
                    let name = MPDoc.clean(r[0]).trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { continue }
                    ledgerRowCount += 1
                    let cells = r.map { MPDoc.clean($0) }
                    let models = modelTokens(header: t.header, cells: cells)
                    let key = name.lowercased()
                    if var p = canon[key] {
                        p.ledgerHeader = t.header
                        p.ledgerCells = cells
                        p.models.formUnion(models)
                        if let i = list.firstIndex(where: { $0.name.lowercased() == key }) {
                            list[i].ledgerHeader = t.header
                            list[i].ledgerCells = cells
                            list[i].models.formUnion(models)
                        } else {
                            list.append(p)
                        }
                        continue
                    }
                    if !models.isEmpty, let i = list.firstIndex(where: { !$0.models.isDisjoint(with: models) }) {
                        list[i].merged.append(name)
                        continue
                    }
                    var p = MPProject(name: name, origin: .ledger)
                    p.ledgerHeader = t.header
                    p.ledgerCells = cells
                    p.models = models
                    list.append(p)
                }
            }
        }
        for n in canonOrder where !list.contains(where: { $0.name.lowercased() == n.lowercased() }) {
            list.append(canon[n.lowercased()]!)
        }

        // 旧结构：客户只有一个项目，信息散在 frontmatter + 各 2 列表。
        // 没有台账行时它要一直留着（哪怕已经另外新建了项目小节），否则原来的项目会从卡片里消失。
        if ledgerRowCount == 0 {
            var name = "（未命名项目）"
            for s in doc.sections where isLedgerTitle(s.title) {
                for row in MPDoc.tableRows(s.body) where row.count >= 2 {
                    if MPDoc.clean(row[0]).contains("项目名称"), !MPDoc.isMissing(row[1]) {
                        name = MPDoc.clean(row[1])
                    }
                }
            }
            let hasInfo = name != "（未命名项目）"
                || !MPDoc.isMissing(doc.value(["stage", "阶段"], skipProjects: true))
                || !MPDoc.isMissing(doc.value(["主用产品线", "产品线"], skipProjects: true))
                || !MPDoc.isMissing(doc.value(["立项背景"], skipProjects: true))
                || !MPDoc.isMissing(doc.value(["竞品", "一供", "二供"], skipProjects: true))
                || !MPDoc.isMissing(doc.value(["annual_volume", "年用量", "年均出货量"], skipProjects: true))
            if list.isEmpty || hasInfo {
                list.insert(MPProject(name: name, origin: .legacy), at: 0)
            }
        }

        for i in list.indices {
            let p = list[i]
            list[i].groups = MPCustomer.projectSchema.map { title, hint, fields in
                MPInfoGroup(title: title, hint: hint, fields: fields.map { f in
                    MPInfoField(label: f.0, keys: f.1, tableFirst: f.2,
                                value: c.projectValue(label: f.0, keys: f.1, tableFirst: f.2, in: p))
                })
            }
            list[i].fields = list[i].groups.flatMap { $0.fields }
            if let m = list[i].fields.first(where: { $0.label == "广和通产品型号" }), let v = m.value {
                list[i].models.formUnion(splitModels(v))
            }
        }
        return list
    }
}

/// 型号卡里的型号（给「广和通产品型号」当下拉候选，也用来从台账行里认出型号）
enum MPModelCatalog {
    static func names() -> [String] {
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
}

// MARK: - 客户

final class MPCustomer {
    let hub: Int                 // 客户档案页在 MPIndex.notes 里的下标
    let key: String              // 客户代号
    var names: [String] = []     // 本名 + aliases，用来在库里认亲
    var rawLine = ""             // 库内 product_line 原值
    var line = "通用"            // 归一后的产品线
    var stage = ""
    var risk = ""
    var status = ""
    var updated = ""
    var source = ""
    var strong: [Int] = []       // 强相关：双链 / related / 路径 / 标题 / frontmatter
    var mentions: [Int] = []     // 弱相关：正文里提到过
    let doc: MPDoc

    private var prepared = false
    var todos: [MPTodo] = []
    var riskNotes: [String] = []
    var groups: [MPInfoGroup] = []        // 客户层字段
    var projects: [MPProject] = []        // 客户项目（并行）
    var ledger: [(String, String)] = []
    var reqBuckets: [(title: String, rows: [(topic: String, detail: String, note: Int?)])] = []
    var comms: [(date: String, form: String, point: String)] = []

    init(hub: Int, key: String, doc: MPDoc) {
        self.hub = hub
        self.key = key
        self.doc = doc
    }

    /// 项目层字段怎么读：只认这个项目自己的信息，互不相通——
    ///   规范小节「## 项目 · 名称」里的 2 列表 / 标签行 → 台账里对应的那一列；
    ///   旧结构（客户只有一个项目）沿用全局读法（frontmatter + 各 2 列表），但不看其它项目的小节。
    func projectValue(label: String, keys: [String], tableFirst: Bool, in p: MPProject) -> String? {
        if p.origin == .legacy {
            return doc.value(keys, tableFirst: tableFirst, skipProjects: true)
        }
        if let body = p.sectionBody {
            let d = MPDoc(body.joined(separator: "\n"))
            if let v = d.tableValue(keys) ?? d.labelValue(keys), !MPDoc.isMissing(v) { return v }
        }
        let kws = MPCustomer.ledgerColumnKeywords(label)
        for (i, h) in p.ledgerHeader.enumerated() where i > 0 && i < p.ledgerCells.count {
            guard kws.contains(where: { h.lowercased().contains($0) }) else { continue }
            let v = p.ledgerCells[i]
            if !MPDoc.isMissing(v) { return v }
        }
        // 型号：台账这一行里已经写着型号（型号列或项目名那一格），就算这个项目的型号
        if label == "广和通产品型号", !p.models.isEmpty {
            return p.models.sorted().joined(separator: " / ")
        }
        return nil
    }

    /// 信息范围：MCS「客户项目评估 / 分工与责任 / 硬件·软件·测试·生产需求」、MTC「基本信息 / 客户目标产品信息 / OpenCPU / 客户应用场景」、MBB「项目计划 / 软件·硬件·文档·测试·中试需求」
    /// 每项 = (标签, 候选键名, 表格优先)
    /// 豆包（办公模式）· 2026-12-09：按用户给的结构拆成两层——客户层（一个客户一份）+ 项目层（每个客户项目各一份，互不相通）
    static let customerSchema: [(String, String?, [(String, [String], Bool)])] = [
        ("客户信息", "评估表「基本信息 · 客户信息」· 一个客户一份", [
            ("客户代号 / 全称", ["客户代号", "customer"], true),
            ("行业 / 产品形态", ["industry", "行业 / 产品形态", "行业"], false),
            ("国家 / 地区（目标市场）", ["目标市场", "国家", "地区"], false),
            ("关键联系人 / 联系方式", ["关键联系人", "联系方式", "联系人"], false),
            ("决策链", ["决策链"], false),
            ("技术能力", ["技术能力"], false),
            ("成立时间", ["成立时间"], false),
            ("公司地址", ["公司地址", "地址"], false),
            ("官网", ["官网"], false),
            ("年营业额", ["年营业额", "营业额"], false),
            ("经营模式", ["经营模式"], false),
            ("主营产品", ["主营产品"], false),
            ("主力市场", ["主力市场"], false),
            ("研发人力", ["研发人力"], false),
            ("安卓开发经验", ["安卓开发经验"], false)
        ]),
        ("档案信息", "frontmatter：信息来源 / 置信度 / 档案状态", [
            ("信息来源", ["source"], false),
            ("置信度", ["confidence"], false),
            ("档案状态", ["status"], false)
        ])
    ]

    /// 项目层：每个客户项目各填各的（并行，互不相通）
    static let projectSchema: [(String, String?, [(String, [String], Bool)])] = [
        ("客户项目机会", "评估表「客户项目机会」· 每个项目各填各的", [
            ("立项背景", ["立项背景"], false),
            ("年均出货量 / 年用量", ["annual_volume", "年用量", "年均出货量", "出货量"], false),
            ("生命周期", ["生命周期"], false),
            ("市场区域", ["市场区域"], false),
            ("市场容量", ["市场容量"], false),
            ("终端产品形态", ["终端产品形态"], false),
            ("产品关键特性", ["产品关键特性", "关键特性"], false),
            ("关键技术难点", ["关键技术难点", "技术难点"], false),
            ("一供 / 二供与竞品", ["竞品", "一供", "二供"], false)
        ]),
        ("项目选型 / 目标产品", "评估表「项目选型」「客户目标产品信息」", [
            ("广和通产品型号", ["广和通型号", "推荐型号", "目标型号", "型号"], false),
            ("主用产品线（库内）", ["主用产品线", "产品线"], false),
            ("芯片平台 / 主用平台", ["主用平台", "芯片平台", "平台"], false),
            ("频段 / 区域", ["频段"], false),
            ("存储配置", ["存储配置", "存储"], false),
            ("天线", ["天线"], false),
            ("操作系统", ["操作系统"], false),
            ("接口 / 封装 / 供电", ["接口", "封装", "供电"], false),
            ("SIM / eSIM", ["sim", "esim"], false),
            ("其它特殊要求", ["其它特殊要求", "特殊要求"], false)
        ]),
        ("项目计划与交付", "评估表「项目计划」「交付产品」", [
            ("当前阶段", ["stage", "阶段"], false),
            ("ROM 版本线 / 交付产品", ["rom 版本线", "交付产品", "rom"], false),
            ("试产 / 量产节点", ["试产", "量产", "项目计划"], false)
        ])
    ]

    /// 台账表头里哪些列对应项目层的哪个字段（同步台账用，也是项目层字段的读取来源之一）
    static func ledgerColumnKeywords(_ label: String) -> [String] {
        switch label {
        case "广和通产品型号": return ["型号", "平台", "模组"]
        case "当前阶段": return ["状态", "阶段"]
        case "主用产品线（库内）": return ["产品线"]
        case "ROM 版本线 / 交付产品": return ["版本", "rom"]
        default: return []
        }
    }

    static let bucketOrder = ["认证需求", "软件需求", "硬件需求", "文档需求", "测试需求", "中试 / 生产需求", "其它需求与交互"]

    private static let bucketKeywords: [(String, [String])] = [
        ("认证需求", ["认证", "bqb", "srrc", "fcc", "ptcrb", "gcf", "cta", "入网", "型号核准", "qdid", "qd id"]),
        ("软件需求", ["软件", "sdk", "固件", "firmware", "版本", "编译", "驱动", "协议", "opencpu", "api", "rom", "升级", "ota", "dfota", "adb", "解锁", "pdp", "apn", "dns", "ipv6", "蓝牙", "ble", "音频", "audio", "usb"]),
        ("硬件需求", ["硬件", "天线", "接口", "电源", "功耗", "pcb", "结构", "散热", "热设计", "触摸", "tp", "屏", "lcd", "电池", "充电", "esd", "原理图", "传感器", "imu", "地磁", "气压"]),
        ("文档需求", ["文档", "手册", "规格书", "说明书", "报告", "bom", "清单"]),
        ("测试需求", ["测试", "验证", "用例", "压测", "可靠性", "调试", "日志", "log"]),
        ("中试 / 生产需求", ["中试", "试产", "产线", "生产", "工厂", "贴片", "量产", "备料", "校准"])
    ]

    static func bucket(for text: String) -> String {
        let low = text.lowercased()
        for (name, keys) in bucketKeywords {
            if keys.contains(where: { low.contains($0) }) { return name }
        }
        return "其它需求与交互"
    }

    /// 把客户页解析成面板要用的结构（只做一次）
    func prepare(docs: [MPDoc]) {
        guard !prepared else { return }
        prepared = true
        let idx = MPIndex.shared
        let notes = idx.notes

        // ── 重要事项：待办 ──
        var td: [MPTodo] = []
        for cb in doc.checkboxes() where !cb.done {
            td.append(MPTodo(text: cb.text,
                             source: cb.section.isEmpty ? "客户页" : "客户页 · " + cb.section,
                             note: hub))
        }
        for row in doc.rows(in: "承诺与待办") where row.count >= 2 {
            let st = (row.count >= 4 ? row[3] : "").trimmingCharacters(in: .whitespaces)
            // 只有「已…」/「完成」/✅ 才算完成；「待确认是否已交付」这类仍算待办
            if st.hasPrefix("已") || st.hasPrefix("完成") || st.contains("✅") { continue }
            var src = "承诺与待办"
            if !row[0].isEmpty { src += " · " + row[0] }
            if row.count >= 3, !row[2].isEmpty { src += " · " + row[2] }
            td.append(MPTodo(text: MPDoc.clean(row[1]), source: src, note: hub))
        }
        for i in strong + mentions where i < docs.count {
            for cb in docs[i].checkboxes() where !cb.done {
                let low = cb.text.lowercased()
                guard names.contains(where: { low.contains($0.lowercased()) }) else { continue }
                td.append(MPTodo(text: cb.text, source: notes[i].title, note: i))
            }
        }
        todos = td

        // ── 重要事项：风险 ──
        riskNotes = doc.bullets(in: "风险", limit: 6)

        // ── 已收集的信息：客户层（按评估表范围）──
        groups = MPCustomer.customerSchema.map { title, hint, fields in
            MPInfoGroup(title: title, hint: hint,
                        fields: fields.map {
                            MPInfoField(label: $0.0, keys: $0.1, tableFirst: $0.2,
                                        value: doc.value($0.1, tableFirst: $0.2, skipProjects: true))
                        })
        }

        // ── 客户项目（并行）：项目层字段各归各的项目 ──
        projects = MPProject.parse(doc: doc, customer: self)

        // ── 项目与型号台账 ──
        var led: [(String, String)] = []
        for s in doc.sections where s.title.contains("当前项目") || s.title.contains("台账") {
            for row in MPDoc.tableRows(s.body) where row.count >= 2 {
                let label = MPDoc.clean(row[0])
                let value = row.dropFirst().map { MPDoc.clean($0) }
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                if !label.isEmpty, !value.isEmpty { led.append((label: label, value: value)) }
            }
        }
        ledger = led

        // ── 需求评估（按评估表的分册归类）──
        var map: [String: [(String, String, Int?)]] = [:]
        for s in doc.sections where s.title.contains("需求") || s.title.contains("交互") || s.title.contains("结论") {
            for row in MPDoc.tableRows(s.body) where row.count >= 2 {
                let topic = MPDoc.clean(row[0])
                let detail = row.dropFirst().map { MPDoc.clean($0) }.filter { !$0.isEmpty }.joined(separator: "：")
                if topic.isEmpty, detail.isEmpty { continue }
                let card = row.count >= 3 ? row[row.count - 1] : ""
                let note = MPDoc.links(in: card).compactMap { idx.byTitle[$0] }.first
                map[MPCustomer.bucket(for: topic + " " + detail), default: []].append((topic: topic, detail: detail, note: note))
            }
            let bullets = MPDoc.bullets(of: s.body, limit: 8)
            for b in bullets where !b.isEmpty {
                map[MPCustomer.bucket(for: s.title + " " + b), default: []].append((topic: s.title, detail: b, note: nil))
            }
        }
        reqBuckets = MPCustomer.bucketOrder.compactMap { t in
            map[t].map { (title: t, rows: $0) }
        }

        // ── 沟通记录 ──
        comms = doc.rows(in: "沟通").compactMap { row in
            guard row.count >= 3 else { return nil }
            return (date: MPDoc.clean(row[0]), form: MPDoc.clean(row[1]), point: MPDoc.clean(row[2]))
        }
    }
}

extension MPDoc {
    /// 直接从正文行里取列表项（- / 数字.），不按章节名找
    static func bullets(of body: [String], limit: Int = 20) -> [String] {
        var out: [String] = []
        for l in body {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("|") || t.hasPrefix("#") { continue }
            if t.hasPrefix("- ") {
                out.append(MPDoc.clean(String(t.dropFirst(2))))
            } else if let r = t.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                out.append(MPDoc.clean(String(t[r.upperBound...])))
            }
        }
        return Array(out.prefix(limit))
    }
}

// MARK: - 客户索引

final class MPCustomerIndex {
    static let shared = MPCustomerIndex()

    private(set) var customers: [MPCustomer] = []
    private(set) var hubOf: [Int: MPCustomer] = [:]
    /// 笔记 → 它属于哪些客户项目（强相关 / 仅提及）
    private(set) var memberOf: [Int: [(hub: Int, strong: Bool)]] = [:]
    private(set) var docs: [MPDoc] = []
    private(set) var isBuilt = false

    /// 库重读后把旧归集结果作废
    func reset() {
        customers = []
        hubOf = [:]
        memberOf = [:]
        docs = []
        isBuilt = false
    }

    func buildIfNeeded() {
        guard !isBuilt else { return }
        let idx = MPIndex.shared
        idx.buildIfNeeded()
        let notes = idx.notes
        guard !notes.isEmpty else { isBuilt = true; return }

        var parsed: [MPDoc] = []
        parsed.reserveCapacity(notes.count)
        for n in notes {
            parsed.append(MPDoc((try? String(contentsOf: n.url, encoding: .utf8)) ?? ""))
        }
        docs = parsed

        // 1) 客户档案页
        var list: [MPCustomer] = []
        var hubs: [Int: MPCustomer] = [:]
        for (i, n) in notes.enumerated() {
            guard n.rel.contains("客户项目") else { continue }
            let d = parsed[i]
            let isHub = n.title.hasPrefix("客户-") || d.front["type"] == "客户档案"
            guard isHub else { continue }
            var key = d.front["customer"]?.trimmingCharacters(in: .whitespaces) ?? ""
            if key.isEmpty, n.title.hasPrefix("客户-") { key = String(n.title.dropFirst(3)) }
            if key.isEmpty { continue }

            let c = MPCustomer(hub: i, key: key, doc: d)
            c.rawLine = d.front["product_line"] ?? ""
            c.line = MPCustomerLine.normalize(c.rawLine)
            c.stage = d.front["stage"] ?? ""
            c.risk = d.front["risk"] ?? ""
            c.status = d.front["status"] ?? ""
            c.updated = d.front["updated"] ?? ""
            c.source = d.front["source"] ?? ""

            var names = [key]
            if n.title.hasPrefix("客户-") { names.append(String(n.title.dropFirst(3))) }
            names += d.frontList["aliases"] ?? []
            names = names.flatMap { $0.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) } }
            var seen = Set<String>()
            c.names = names.filter { $0.count >= 2 && seen.insert($0.lowercased()).inserted }

            list.append(c)
            hubs[i] = c
        }

        // 2) 归集相关笔记
        var members: [Int: [(hub: Int, strong: Bool)]] = [:]
        for (i, n) in notes.enumerated() {
            if hubs[i] != nil { continue }
            let t = n.title.lowercased()
            let r = n.rel.lowercased()
            let d = parsed[i]
            // 总览 / 索引 / 首页会链到所有客户，不算任何客户项目的成员
            let isIndexNote = n.title.hasPrefix("_") || n.title == "首页"
                || d.front["type"] == "索引" || d.front["type"] == "总览"
            if isIndexNote { continue }
            let body = d.raw.lowercased()
            let cust = (d.front["customer"] ?? "").lowercased()
            for c in list {
                var strongHit = false
                var mentionHit = false
                if n.out.contains(notes[c.hub].title) { strongHit = true }
                if notes[c.hub].out.contains(n.title) { strongHit = true }
                for rel in parsed[c.hub].frontList["related"] ?? [] where rel.contains(n.title) { strongHit = true }
                if !strongHit, !cust.isEmpty, cust == c.key.lowercased() { strongHit = true }
                if !strongHit {
                    for nm in c.names {
                        let low = nm.lowercased()
                        if t.contains(low) || r.contains(low) { strongHit = true; break }
                    }
                }
                if !strongHit {
                    for nm in c.names where body.contains(nm.lowercased()) { mentionHit = true; break }
                }
                if strongHit {
                    c.strong.append(i)
                    members[i, default: []].append((c.hub, true))
                } else if mentionHit {
                    c.mentions.append(i)
                    members[i, default: []].append((c.hub, false))
                }
            }
        }

        customers = list.sorted {
            let a = MPCustomerLine.sortIndex($0.line), b = MPCustomerLine.sortIndex($1.line)
            return a == b ? $0.key < $1.key : a < b
        }
        hubOf = hubs
        memberOf = members
        isBuilt = true
    }

    func prepareAll() {
        for c in customers { c.prepare(docs: docs) }
    }

    func customer(at hub: Int) -> MPCustomer? { hubOf[hub] }

    /// 一个客户项目的全部节点（枢纽 + 强相关 + 提及）
    func cluster(of hub: Int) -> Set<Int> {
        guard let c = hubOf[hub] else { return [] }
        return Set([hub] + c.strong + c.mentions)
    }

    /// 供力学布局用：客户枢纽 ↔ 成员。强相关拉得紧（1.8），正文提及拉得松（0.45）
    var projectEdges: [(Int, Int, Double)] {
        var out: [(Int, Int, Double)] = []
        for c in customers {
            for m in c.strong where m != c.hub { out.append((c.hub, m, 1.8)) }
            for m in c.mentions where m != c.hub { out.append((c.hub, m, 0.45)) }
        }
        return out
    }

    /// 命令行自检用
    func report() -> String {
        let idx = MPIndex.shared
        var lines: [String] = ["客户 \(customers.count) 个"]
        for c in customers {
            c.prepare(docs: docs)
            lines.append("· \(c.key) [\(c.line)（库内 \(c.rawLine)）] 阶段=\(c.stage) 强相关 \(c.strong.count) / 提及 \(c.mentions.count) / 待办 \(c.todos.count)")
            for t in c.todos { lines.append("    待办：\(t.text)  ← \(t.source)") }
            for i in c.strong.prefix(20) { lines.append("    强：\(idx.notes[i].rel)") }
            for i in c.mentions.prefix(20) { lines.append("    提：\(idx.notes[i].rel)") }
            for g in c.groups {
                let have = g.fields.filter { !$0.isMissing }
                lines.append("    客户层 · \(g.title)：已收集 \(have.count)/\(g.fields.count)")
            }
            for p in c.projects {
                let have = p.fields.filter { !$0.isMissing }
                let src = p.origin == .section ? "小节" : (p.origin == .ledger ? "台账" : "旧结构")
                let merged = p.merged.isEmpty ? "" : "，并入：" + p.merged.joined(separator: "、")
                lines.append("    项目「\(p.name)」[\(src)]：已收集 \(have.count)/\(p.fields.count)\(merged)")
                for f in have { lines.append("        \(f.label) = \(f.value ?? "")") }
            }
            for b in c.reqBuckets { lines.append("    \(b.title)：\(b.rows.count) 条") }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 左侧客户信息面板

final class MPCustomerPanel: NSView {
    enum Item {
        case head(String, String)                      // 客户名, 副标题
        case actions                                   // ‹ 全部客户 / 在 Obsidian 打开
        case alertHead(String, Int, NSColor)           // 标题, 条数, 颜色
        case alertRow(String, String, NSColor, Int?)   // 正文, 来源, 颜色, 关联笔记
        case alertEmpty(String)
        case alertEnd
        case group(String, String?)                    // 分组标题, 提示
        case field(String, String)                     // 标签, 值
        case missing(String)                           // 未收集的字段名
        case req(String, String, Int?)                 // 主题, 内容, 关联笔记
        case comm(String, String, String)              // 日期, 形式, 要点
        case note(Int, String, String, Bool)           // 下标, 标题, 目录, 是否强相关
        case lineGroup(String, Int)                    // 产品线, 客户数
        case customer(Int, String, String, Int, Int)   // 枢纽, 名称, 阶段, 相关数, 待办数
        case hint(String)
        case gap(CGFloat)
    }

    static let pad: CGFloat = 16

    var items: [Item] = [] { didSet { relayout(); needsDisplay = true } }
    private(set) var contentHeight: CGFloat = 0

    var onPickCustomer: ((Int) -> Void)?
    var onPickNote: ((Int) -> Void)?
    var onBack: (() -> Void)?
    var onOpenHub: (() -> Void)?

    private var frames: [(y: CGFloat, h: CGFloat)] = []
    private var cards: [(NSRect, NSColor)] = []
    private var hits: [(k: Int, rect: NSRect, action: () -> Void)] = []
    private var hoverItem: Int?
    private var adjusting = false

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    private func th(_ s: String, _ font: NSFont, _ width: CGFloat) -> CGFloat {
        let a = NSAttributedString(string: s, attributes: [.font: font])
        return ceil(a.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                   options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }

    private func drawText(_ s: String, _ font: NSFont, _ color: NSColor,
                          _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
            .draw(with: NSRect(x: x, y: y, width: width, height: .greatestFiniteMagnitude),
                  options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private func addHit(_ k: Int, _ y: CGFloat, _ h: CGFloat, _ action: @escaping () -> Void) {
        hits.append((k, NSRect(x: 6, y: y, width: bounds.width - 12, height: h), action))
    }

    private func relayout() {
        frames.removeAll(); cards.removeAll(); hits.removeAll()
        let w = max(bounds.width - MPCustomerPanel.pad * 2, 60)
        var y: CGFloat = 10
        var cardStart: (CGFloat, NSColor)?
        for (k, it) in items.enumerated() {
            var h: CGFloat = 0
            switch it {
            case .head(_, let sub):
                h = 26 + th(sub, FDTheme.font(11), w) + 8
            case .actions:
                h = 30
                hits.append((k, NSRect(x: 6, y: y, width: bounds.width / 2 - 8, height: h),
                             { [weak self] in self?.onBack?() }))
                hits.append((k, NSRect(x: bounds.width / 2, y: y, width: bounds.width / 2 - 6, height: h),
                             { [weak self] in self?.onOpenHub?() }))
            case .alertHead(_, _, let color):
                h = 28
                cardStart = (y, color)
            case .alertRow(let text, let source, _, let note):
                h = th(text, FDTheme.font(12.5, .medium), w - 12)
                  + (source.isEmpty ? 0 : th(source, FDTheme.font(10.5), w - 12) + 2) + 8
                if let note { addHit(k, y, h) { [weak self] in self?.onPickNote?(note) } }
            case .alertEmpty(let s):
                h = th(s, FDTheme.font(11.5), w - 12) + 8
            case .alertEnd:
                if let st = cardStart {
                    cards.append((NSRect(x: 6, y: st.0, width: bounds.width - 12, height: y + 8 - st.0), st.1))
                }
                cardStart = nil
                h = 8
            case .group(_, let hint):
                h = 24 + (hint.map { th($0, FDTheme.font(10.5), w) + 2 } ?? 0)
            case .field(_, let v):
                h = 15 + th(v, FDTheme.font(12), w) + 7
            case .missing(let s):
                h = th(s, FDTheme.font(11), w) + 6
            case .req(let topic, let detail, let note):
                h = th(topic, FDTheme.font(12, .medium), w) + th(detail, FDTheme.font(11.5), w) + 7
                if let note { addHit(k, y, h) { [weak self] in self?.onPickNote?(note) } }
            case .comm(_, _, let p):
                h = 15 + th(p, FDTheme.font(11.5), w) + 7
            case .note(let i, let title, _, _):
                h = max(18, th(title, FDTheme.font(12), w - 70)) + 7
                addHit(k, y, h) { [weak self] in self?.onPickNote?(i) }
            case .lineGroup:
                h = 26
            case .customer(let hub, _, let stage, _, _):
                h = 20 + (stage.isEmpty ? 0 : 15) + 9
                addHit(k, y, h) { [weak self] in self?.onPickCustomer?(hub) }
            case .hint(let s):
                h = th(s, FDTheme.font(11), w) + 8
            case .gap(let g):
                h = g
            }
            frames.append((y, h))
            y += h
        }
        contentHeight = y + 12
        // 作为滚动视图的文档视图时，高度跟着内容走
        if !adjusting, enclosingScrollView != nil, abs(frame.height - contentHeight) > 0.5 {
            adjusting = true
            setFrameSize(NSSize(width: frame.width, height: contentHeight))
            adjusting = false
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        for (r, c) in cards {
            c.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: r, xRadius: FDTheme.rCard, yRadius: FDTheme.rCard).fill()
            c.withAlphaComponent(0.5).setStroke()
            let p = NSBezierPath(roundedRect: r, xRadius: FDTheme.rCard, yRadius: FDTheme.rCard)
            p.lineWidth = 1
            p.stroke()
        }

        let x = MPCustomerPanel.pad
        let w = max(bounds.width - x * 2, 60)
        for (k, it) in items.enumerated() {
            guard k < frames.count else { break }
            let (y, h) = frames[k]
            guard y < dirtyRect.maxY, y + h > dirtyRect.minY else { continue }
            if hoverItem == k, hits.contains(where: { $0.k == k }) {
                NSColor(white: 1, alpha: 0.06).setFill()
                NSBezierPath(roundedRect: NSRect(x: 6, y: y, width: bounds.width - 12, height: h),
                             xRadius: 6, yRadius: 6).fill()
            }

            switch it {
            case .head(let name, let sub):
                drawText(name, FDTheme.font(17, .semibold), .white, x, y + 2, w)
                drawText(sub, FDTheme.font(11), FDTheme.text2, x, y + 26, w)

            case .actions:
                drawText("‹ 全部客户", FDTheme.font(12, .medium), FDTheme.accent, x, y + 7, w)
                let right = "在 Obsidian 打开 ↗"
                let sz = NSAttributedString(string: right, attributes: [.font: FDTheme.font(12, .medium)]).size()
                drawText(right, FDTheme.font(12, .medium), FDTheme.text2,
                         bounds.width - x - sz.width, y + 7, sz.width + 4)

            case .alertHead(let title, let count, let color):
                drawText(count > 0 ? "\(title)  \(count) 项" : title,
                         FDTheme.font(12.5, .semibold), color, x + 6, y + 7, w - 12)

            case .alertRow(let text, let source, _, _):
                let h1 = th(text, FDTheme.font(12.5, .medium), w - 12)
                drawText(text, FDTheme.font(12.5, .medium), FDTheme.text, x + 6, y, w - 12)
                if !source.isEmpty {
                    drawText(source, FDTheme.font(10.5), FDTheme.text3, x + 6, y + h1 + 2, w - 12)
                }

            case .alertEmpty(let s):
                drawText(s, FDTheme.font(11.5), FDTheme.text2, x + 6, y, w - 12)

            case .alertEnd:
                break

            case .group(let title, let hint):
                if k > 0 {
                    FDTheme.stroke.setStroke()
                    let line = NSBezierPath()
                    line.move(to: NSPoint(x: x, y: y + 1))
                    line.line(to: NSPoint(x: x + w, y: y + 1))
                    line.lineWidth = 1
                    line.stroke()
                }
                drawText(title, FDTheme.font(12, .semibold), FDTheme.accent, x, y + 7, w)
                if let hint { drawText(hint, FDTheme.font(10.5), FDTheme.text3, x, y + 25, w) }

            case .field(let label, let value):
                drawText(label, FDTheme.font(10.5), FDTheme.text3, x, y, w)
                drawText(value, FDTheme.font(12), FDTheme.text, x, y + 15, w)

            case .missing(let s):
                drawText(s, FDTheme.font(11), FDTheme.text3, x, y, w)

            case .req(let topic, let detail, let note):
                let h1 = th(topic, FDTheme.font(12, .medium), w)
                drawText(topic, FDTheme.font(12, .medium), note != nil ? FDTheme.accent : FDTheme.text, x, y, w)
                drawText(detail, FDTheme.font(11.5), FDTheme.text2, x, y + h1, w)

            case .comm(let date, let form, let point):
                drawText(date + (form.isEmpty ? "" : " · " + form), FDTheme.font(10.5), FDTheme.accent, x, y, w)
                drawText(point, FDTheme.font(11.5), FDTheme.text2, x, y + 15, w)

            case .note(_, let title, let folder, let strong):
                drawText(title, FDTheme.font(12), strong ? FDTheme.text : FDTheme.text2, x, y + 2, w - 70)
                let tag = strong ? folder : "提及 · " + folder
                let sz = NSAttributedString(string: tag, attributes: [.font: FDTheme.font(10)]).size()
                drawText(tag, FDTheme.font(10), FDTheme.text3, bounds.width - x - sz.width, y + 3, sz.width + 4)

            case .lineGroup(let line, let count):
                let col = MPCustomerLine.color(line)
                col.setFill()
                NSBezierPath(ovalIn: NSRect(x: x, y: y + 9, width: 9, height: 9)).fill()
                drawText(line, FDTheme.font(13, .semibold), col, x + 15, y + 5, w - 15)
                let sz = NSAttributedString(string: line, attributes: [.font: FDTheme.font(13, .semibold)]).size()
                drawText("\(count) 个客户", FDTheme.font(11), FDTheme.text3, x + 15 + sz.width + 8, y + 7, w)

            case .customer(_, let name, let stage, let noteCount, let todoCount):
                drawText(name, FDTheme.font(13, .medium), FDTheme.text, x, y + 3, w - 120)
                if !stage.isEmpty { drawText(stage, FDTheme.font(11), FDTheme.text2, x, y + 21, w - 120) }
                let cnt = "\(noteCount) 篇"
                let csz = NSAttributedString(string: cnt, attributes: [.font: FDTheme.font(11)]).size()
                let rightX = bounds.width - x - csz.width
                drawText(cnt, FDTheme.font(11), FDTheme.text3, rightX, y + 4, csz.width + 4)
                if todoCount > 0 {
                    let b = "待办 \(todoCount)"
                    let bsz = NSAttributedString(string: b, attributes: [.font: FDTheme.font(10.5, .semibold)]).size()
                    let bw = bsz.width + 14
                    let r = NSRect(x: rightX - bw - 8, y: y + 2, width: bw, height: 18)
                    FDTheme.warn.setFill()
                    NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill()
                    drawText(b, FDTheme.font(10.5, .semibold), NSColor(white: 0.08, alpha: 1),
                             r.minX + 7, r.minY + 2.5, bw)
                }

            case .hint(let s):
                drawText(s, FDTheme.font(11), FDTheme.text3, x, y, w)

            case .gap:
                break
            }
        }
    }

    // MARK: 交互

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for hit in hits where hit.rect.contains(p) { hit.action(); return }
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let k = hits.first(where: { $0.rect.contains(p) })?.k
        if k != hoverItem { hoverItem = k; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverItem != nil { hoverItem = nil; needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
}
