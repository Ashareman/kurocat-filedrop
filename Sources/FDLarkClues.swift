//
//  FDLarkClues.swift
//  归位推演的第三路依据：到飞书里找「相关的文件」和「相似的聊天记录」。
//
//  规则（文件名 / 正文）拿不准时，用文件名里的关键词搜一遍飞书：
//    · 相似的聊天记录   im +messages-search
//    · 相关的文件       drive +search（云文档 / 表格 / 多维表格 / 云盘文件）
//  再把命中的群名、文档名、消息正文映射回本地客户目录打分：
//  够硬（多条独立证据、分数过线、明显领先）就替规则定客户；不够硬只当参考，写进推演链让人自己拍板。
//  只读飞书，不写任何远端数据；结果缓存 10 分钟，同一批里同关键词的文件不重复查。
//
//  豆包（办公模式）· 2026-12-11 新增
//

import Foundation

enum FDLarkClues {

    // MARK: - 线索

    /// 一条证据：一条聊天记录，或一份飞书里的文件
    struct Hit {
        var kind = ""        // 群聊 / 单聊 / 聊天文件 / 云文档
        var title = ""       // 群名 / 文件名 / 文档标题
        var snippet = ""     // 消息正文片段；云文档是文档类型
        var who = ""         // 发送人 / 归属人
        var when = ""        // 时间
        var link = ""        // 飞书链接（点开就能看原文）
        var query = ""       // 命中它的关键词

        /// 参与打分的文字
        var text: String { title + " " + snippet }

        /// 推演链里的短说法
        var short: String {
            switch kind {
            case "群聊", "单聊": return "\(kind)「\(clip(title, 12))」"
            case "聊天文件": return "聊天文件「\(clip(title, 12))」"
            default: return "文件「\(clip(title, 12))」"
            }
        }

        /// 同一件事只算一次
        var key: String { kind + "|" + title + "|" + link + "|" + String(snippet.prefix(40)) }
    }

    /// 一个候选归宿（客户目录）及其证据
    struct Candidate {
        var client = ""          // 客户目录名（归档用的原名）
        var score = 0.0
        var hits = 0             // 有几条独立证据指向它
        var anchors = 0          // 其中几条是硬锚：证据里直接出现代号 / 客户名 / 足够多特别词
        var why: [String] = []   // 证据摘要
    }

    struct Result {
        var ok = false           // 至少一路搜成功（没命中也算）
        var error = ""
        var queries: [String] = []
        var chats: [Hit] = []
        var files: [Hit] = []
        var candidates: [Candidate] = []
        var uncached = 0         // 这次真正发出去的查询数（命中缓存的不算）
        var seconds = 0.0

        var top: Candidate? { candidates.first }
        var hasEvidence: Bool { !chats.isEmpty || !files.isEmpty }

        /// 够不够硬：至少两条独立证据、至少一条硬锚、分数过线、明显领先第二名
        var strong: Bool {
            guard let t = top, t.score >= 10, t.hits >= 2, t.anchors >= 1 else { return false }
            let second = candidates.count > 1 ? candidates[1].score : 0
            return t.score >= second * 1.6
        }

        /// 推演链上的一句话
        var note: String {
            guard let t = top else {
                if queries.isEmpty { return "没抽到可搜的关键词，没查飞书" }
                if !ok { return error.isEmpty ? "飞书没查成" : "飞书没查成（\(clip(error, 20))）" }
                return "飞书里没找到相关文件或聊天记录"
            }
            let name = FD.display(t.client)
            if strong { return "飞书线索够硬 → \(name)（\(t.hits) 条证据）" }
            return "飞书里有线索指向 \(name)（\(t.hits) 条），不够确定"
        }

        /// 思维面板逐行（最多 3 行：结论 + 两条证据）
        var lines: [String] {
            var out: [String] = []
            if let t = top {
                out.append(strong ? "▸ 飞书线索够硬 → \(FD.display(t.client))（\(t.hits) 条证据）"
                                  : "▸ 飞书线索指向 \(FD.display(t.client))，不够确定")
            } else if !ok, !error.isEmpty {
                out.append("▸ 飞书没查成：\(clip(error, 22))")
            } else if ok, !queries.isEmpty {
                out.append("▸ 飞书里没找到相关文件或聊天记录")
            }
            for h in chats.prefix(1) {
                out.append("▸ 飞书\(h.kind)「\(clip(h.title, 14))」聊过「\(h.query)」")
            }
            for h in files.prefix(1) {
                out.append("▸ 飞书文件「\(clip(h.title, 16))」")
            }
            return Array(out.prefix(3))
        }

        /// 给模型的线索块（没有证据就空）
        var prompt: String {
            guard hasEvidence else { return "" }
            var out = ["飞书里搜到的相关线索（关键词：\(queries.joined(separator: "、"))）："]
            for h in (chats.prefix(4) + files.prefix(4)) {
                var line = "- \(h.short)"
                if h.kind != "云文档", !h.snippet.isEmpty { line += "：\(clip(h.snippet, 60))" }
                let tail = [h.who, h.when].filter { !$0.isEmpty }.joined(separator: "，")
                if !tail.isEmpty { line += "（\(tail)）" }
                out.append(line)
            }
            return out.joined(separator: "\n")
        }

        /// 命令行用的完整报告
        var report: String {
            var out: [String] = []
            out.append("关键词：\(queries.isEmpty ? "（没抽出来）" : queries.joined(separator: "、"))")
            out.append("状态：\(ok ? "查到了" : "没查成")\(error.isEmpty ? "" : "（\(error)）")"
                       + String(format: " · %.1fs · 新查 %d 个关键词", seconds, uncached))
            out.append("相似聊天记录 \(chats.count) 条：")
            for h in chats {
                out.append("  · \(h.kind)「\(h.title)」｜\(h.who)｜\(h.when)")
                if !h.snippet.isEmpty { out.append("    \(clip(h.snippet, 90))") }
                if !h.link.isEmpty { out.append("    \(h.link)") }
            }
            out.append("相关文件 \(files.count) 份：")
            for h in files {
                out.append("  · 「\(h.title)」\(h.snippet.isEmpty ? "" : "（\(h.snippet)）")｜\(h.who)｜\(h.when)")
                if !h.link.isEmpty { out.append("    \(h.link)") }
            }
            out.append("候选归宿：")
            if candidates.isEmpty { out.append("  （没有证据指向任何客户目录）") }
            for c in candidates.prefix(5) {
                out.append(String(format: "  · %@  %.1f 分 / %d 条证据：%@",
                                  FD.display(c.client), c.score, c.hits, c.why.joined(separator: "、")))
            }
            out.append("结论：\(note)")
            return out.joined(separator: "\n")
        }
    }

    static func clip(_ s: String, _ n: Int) -> String {
        let t = s.replacingOccurrences(of: "\n", with: " ").lkTrim
        return t.count > n ? String(t.prefix(n)) + "…" : t
    }

    // MARK: - 关键词

    /// 文件名里常见的泛词：搜出去全是噪音，不当关键词
    static let genericCJK = ["报告", "测试", "分析", "记录", "资料", "文档", "说明", "方案", "总结", "纪要",
                             "会议", "周报", "月报", "清单", "列表", "问题", "处理", "情况", "通知", "附件",
                             "最终", "版本", "更新", "发布", "确认", "回复", "文件", "项目", "客户", "硬件",
                             "软件", "设计", "原理图", "笔记", "教程", "培训", "合同", "报价", "订单", "发票",
                             "截图", "照片", "扫描件", "副本", "新建", "未命名", "临时", "归档", "备份",
                             "安装包", "驱动", "程序", "工具", "补丁", "固件", "升级包", "压缩包", "软件包",
                             "手册", "指南", "介绍", "汇总", "明细", "台账", "报价单", "需求", "变更", "评审",
                             "沟通", "讨论", "安排", "计划", "进度", "结果", "结论", "反馈", "跟进", "支持",
                             "联调", "调试", "验证", "复现", "排查", "定位", "修复", "优化", "升级", "上线",
                             "交付", "验收", "交流", "分享", "材料", "表格", "图片", "视频", "音频", "邮件",
                             "消息", "申请", "审批", "报销", "出差", "招聘", "面试", "代码", "源码", "日志"]
    static let genericASCII: Set<String> = ["final", "draft", "copy", "file", "files", "test", "tests", "report",
                                            "data", "doc", "docs", "sheet", "scan", "image", "photo", "video",
                                            "note", "notes", "new", "old", "temp", "backup", "version", "update",
                                            "updated", "screenshot", "untitled", "document", "presentation",
                                            "worksheet", "book", "page", "form", "letter", "memo", "list"]
    /// 长得像型号、其实只是通用后缀的：搜出去全是噪音
    static let genericCode: Set<String> = ["win7", "win8", "win10", "win11", "x64", "x86", "x32", "arm64",
                                           "arm32", "h264", "h265", "utf8", "utf16", "mp3", "mp4", "a3", "a4",
                                           "b5", "ios17", "ios18", "macos", "pdf24", "ac1015", "dwg2018",
                                           "v10", "v11", "v12", "v15", "v20", "v30"]
    /// 型号样式：SC236 / Q390 / 8910NA（前后不能再粘着字母数字）。
    /// 豆包（办公模式）· 2026-12-11：抽出来给归位统计的「别名建议」复用同一套判断
    static let codePattern = #"(?<![A-Za-z0-9])[A-Za-z]{1,5}\d{2,5}[A-Za-z]{0,2}(?![A-Za-z0-9])"#
        + #"|(?<![A-Za-z0-9])\d{2,5}[A-Za-z]{2,5}(?![A-Za-z0-9])"#

    static func matches(_ s: String, _ pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
    }

    /// 从文件名（必要时加正文开头）里挑最多两个关键词：
    /// 已知代号 > 型号样式代号 > 英文词 > 中文短语。抽不出来就空数组（不查飞书）。
    static func keywords(_ fileName: String, content: String? = nil,
                         alias: [String: String] = FD.alias) -> [String] {
        let stem = (FDRename.stripped(FDTags.plainName(fileName)) as NSString).deletingPathExtension
        let lower = stem.lowercased()
        let head = String((content ?? "").prefix(800)).lowercased()
        var out: [String] = []
        func push(_ s: String) {
            let t = s.lkTrim
            guard t.count >= 2, t.count <= 24 else { return }
            guard !out.contains(where: { $0.lowercased() == t.lowercased() }) else { return }
            out.append(t)
        }

        // 1) 别名表里的代号：型号 / 项目代号，最准
        for k in alias.keys.sorted(by: { $0.count > $1.count }) where k.count >= 2 {
            let kl = k.lowercased()
            if lower.contains(kl) {
                push(stem.range(of: k, options: [.caseInsensitive]).map { String(stem[$0]) } ?? k)
            } else if head.contains(kl) {
                push(k)
            }
            if out.count >= 2 { return out }
        }
        // 2) 型号样式：SC236 / Q390 / 8910NA（前后不能再粘着字母数字）
        if out.isEmpty {
            for m in matches(stem, codePattern) where !genericCode.contains(m.lowercased()) {
                push(m)
                if out.count >= 2 { return out }
            }
        }
        // 3) 英文词（≥4 个字母）
        for w in matches(stem, #"(?<![A-Za-z0-9])[A-Za-z]{4,}(?![A-Za-z0-9])"#)
        where !genericASCII.contains(w.lowercased()) {
            push(w)
            if out.count >= 2 { return out }
        }
        // 4) 中文短语：最长的一段，去掉两头的泛词；整段都是泛词就不算
        for run in matches(stem, #"[\u4e00-\u9fff]{2,}"#).sorted(by: { $0.count > $1.count }) {
            var t = run
            var changed = true
            while changed {
                changed = false
                for g in genericCJK where t.hasPrefix(g) {
                    t = String(t.dropFirst(g.count)); changed = true
                }
                for g in genericCJK where t.hasSuffix(g) {
                    t = String(t.dropLast(g.count)); changed = true
                }
            }
            if t.count >= 2, !genericCJK.contains(t) { push(t) }
            if out.count >= 2 { return out }
        }
        return out
    }

    // MARK: - 取数

    struct Fetch {
        var ok = false
        var chats: [Hit] = []
        var files: [Hit] = []
        var error = ""
    }

    /// 取数入口：线上走 lark-cli；自检时换成桩（不联网）
    static var fetch: (String) -> Fetch = { liveFetch($0) }

    private final class Box<T> {
        var v: T
        init(_ v: T) { self.v = v }
    }

    /// 真查一次飞书：聊天记录与云空间文件各搜一路，两路并行
    static func liveFetch(_ q: String) -> Fetch {
        var f = Fetch()
        let a = Box<FDLark.Result?>(nil)
        let b = Box<FDLark.Result?>(nil)
        let g = DispatchGroup()
        g.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            a.v = FDLark.run(["im", "+messages-search", "--query", q, "--page-size", "8",
                              "--format", "json"], timeout: 20)
            g.leave()
        }
        g.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            b.v = FDLark.run(["drive", "+search", "--query", q, "--no-summary", "--page-size", "8",
                              "--format", "json"], timeout: 20)
            g.leave()
        }
        g.wait()
        if let m = a.v, m.ok {
            f.chats = parseMessages(m.data, query: q)
        } else if let m = a.v, !m.error.isEmpty {
            f.error = m.error
        }
        if let d = b.v, d.ok {
            f.files = parseFiles(d.data, query: q)
        } else if let d = b.v, f.error.isEmpty {
            f.error = d.error
        }
        f.ok = (a.v?.ok ?? false) || (b.v?.ok ?? false)
        return f
    }

    static func stripTags(_ s: String) -> String {
        s.replacingOccurrences(of: #"</?h[b]?>"#, with: "", options: .regularExpression).lkTrim
    }

    static func docTypeName(_ raw: String) -> String {
        let map = ["DOCX": "文档", "DOC": "文档", "SHEET": "表格", "BITABLE": "多维表格", "WIKI": "知识库",
                   "FILE": "云盘文件", "SLIDES": "幻灯片", "FOLDER": "文件夹", "MINDNOTE": "思维笔记",
                   "CATALOG": "目录", "SHORTCUT": "快捷方式"]
        let up = raw.uppercased()
        if let v = map[up] { return v }
        if up.contains(",") {
            return up.split(separator: ",").compactMap { map[String($0).lkTrim] }.joined(separator: "/")
        }
        return raw
    }

    /// im +messages-search 的 data → 线索（撤回的、闲聊群的不算）
    static func parseMessages(_ data: [String: Any], query: String) -> [Hit] {
        guard let arr = data["messages"] as? [[String: Any]] else { return [] }
        var out: [Hit] = []
        for m in arr {
            if (m["deleted"] as? Bool) == true { continue }
            let chat = FDLark.str(m["chat_name"]) ?? ""
            if FDLark.noiseWords.contains(where: { chat.contains($0) }) { continue }
            let body = FDLark.cleanMessage(m["content"])
            var h = Hit()
            h.query = query
            h.who = FDLark.senderName(m)
            h.when = FDLark.str(m["create_time"]) ?? ""
            h.link = FDLark.str(m["message_app_link"]) ?? ""
            let type = FDLark.str(m["msg_type"]) ?? ""
            if type == "file" || type == "folder" {
                h.kind = "聊天文件"
                h.title = body.isEmpty ? chat : body
                h.snippet = chat
            } else {
                h.kind = (FDLark.str(m["chat_type"]) == "p2p") ? "单聊" : "群聊"
                h.title = chat
                h.snippet = body
            }
            if h.title.isEmpty && h.snippet.isEmpty { continue }
            out.append(h)
            if out.count >= 6 { break }
        }
        return out
    }

    /// drive +search 的 data → 线索
    static func parseFiles(_ data: [String: Any], query: String) -> [Hit] {
        guard let arr = data["results"] as? [[String: Any]] else { return [] }
        var out: [Hit] = []
        for x in arr {
            let meta = (x["result_meta"] as? [String: Any]) ?? [:]
            var h = Hit()
            h.kind = "云文档"
            h.query = query
            h.title = stripTags(FDLark.str(x["title_highlighted"]) ?? FDLark.str(x["title"]) ?? "")
            h.who = FDLark.str(meta["owner_name"]) ?? ""
            h.when = FDLark.prettyTime(FDLark.str(meta["update_time_iso"]))
            h.link = FDLark.str(meta["url"]) ?? ""
            h.snippet = docTypeName(FDLark.str(meta["doc_types"]) ?? "")
            guard !h.title.isEmpty else { continue }
            out.append(h)
            if out.count >= 6 { break }
        }
        return out
    }

    // MARK: - 缓存

    private static let lock = NSLock()
    private static var cache: [String: (at: Date, f: Fetch)] = [:]
    static let ttl: TimeInterval = 600

    static func clearCache() {
        lock.lock(); cache.removeAll(); lock.unlock()
    }

    private static func cached(_ q: String) -> Fetch? {
        lock.lock(); defer { lock.unlock() }
        guard let c = cache[q.lowercased()], Date().timeIntervalSince(c.at) < ttl else { return nil }
        return c.f
    }

    private static func store(_ q: String, _ f: Fetch) {
        guard f.ok else { return }            // 没查成的下次重试
        lock.lock(); cache[q.lowercased()] = (Date(), f); lock.unlock()
    }

    // MARK: - 查一次

    /// 每次拖拽最多查这么多次飞书（同关键词命中缓存的不占额度）
    static let budgetPerDrop = 6
    /// 每次拖拽给飞书的时间上限，超过就不再发起新查询
    static let dropDeadline: TimeInterval = 40

    private static var avail: Bool?
    /// 飞书能不能查（装了 lark-cli 且已登录）；结果记下来，不每次扫盘
    static var available: Bool {
        // 豆包（办公模式）· 2026-12-14：`KUROCAT_LARK_CLUES=off` 只给离线自检用，不查飞书
        if ProcessInfo.processInfo.environment["KUROCAT_LARK_CLUES"] == "off" { return false }
        if let a = avail { return a }
        let a = FDLark.cliInstalled && FDLarkAccount.me().isLoggedIn
        avail = a
        return a
    }

    static func resetAvailable() { avail = nil }

    /// 给一个文件 / 文件夹找飞书线索。同步，只在后台队列里调。
    /// `online: false` 时不检查登录与 lark-cli（自检用桩取数）。
    static func lookup(name: String, content: String?, corpus: FDMatcher.Snapshot,
                       alias: [String: String] = FD.alias, deadline: TimeInterval = 25,
                       online: Bool = true) -> Result {
        let t0 = Date()
        var r = Result()
        let qs = keywords(name, content: content, alias: alias)
        r.queries = qs
        guard !qs.isEmpty else {
            r.error = "文件名里没有可搜的关键词"
            return r
        }
        if online {
            guard available else {
                r.error = "没装 lark-cli 或还没登录飞书"
                return r
            }
        }
        let end = Date().addingTimeInterval(deadline)
        var seen = Set<String>()
        for q in qs {
            if Date() >= end { break }
            let f: Fetch
            if let c = cached(q) {
                f = c
            } else {
                f = fetch(q)
                r.uncached += 1
                store(q, f)
            }
            if f.ok { r.ok = true }
            else if r.error.isEmpty, !f.error.isEmpty { r.error = f.error }
            for h in f.chats + f.files where !seen.contains(h.key) {
                seen.insert(h.key)
                if h.kind == "云文档" { r.files.append(h) } else { r.chats.append(h) }
            }
        }
        r.candidates = score(hits: r.chats + r.files, corpus: corpus, alias: alias)
        r.seconds = Date().timeIntervalSince(t0)
        return r
    }

    // MARK: - 打分（纯函数）

    /// 目录语料里「够特别」的词才算数：出现过的客户目录不超过四分之一（至少 2 家）。
    /// 「软件 / 研发 / 项目」这种满大街都是的词不指向任何一家，算了只会把分数摊给所有客户。
    static func distinctive(_ t: String, in corpus: FDMatcher.Snapshot) -> Bool {
        let cap = max(2, corpus.corpus.count / 4)
        return (corpus.df[t] ?? 0) <= cap
    }

    /// 一条证据对某个客户目录的力度：别名 +12、目录名直接出现 +8、目录里文件名的特别词命中（封顶 8）
    static func hitScore(_ h: Hit, client: String, bag: Set<String>,
                         corpus: FDMatcher.Snapshot, alias: [String: String]) -> Double {
        let lower = h.text.lowercased()
        var s = 0.0
        for (k, v) in alias where v == client && lower.contains(k.lowercased()) { s += 12 }
        let d = FD.display(client).replacingOccurrences(of: " ", with: "").lowercased()
        if d.count >= 2, lower.replacingOccurrences(of: " ", with: "").contains(d) { s += 8 }
        var sum = 0.0
        for t in FDMatcher.shared.tokens(lower)
        where bag.contains(t) && distinctive(t, in: corpus) {
            sum += FDMatcher.weight(t, in: corpus)
        }
        return s + min(sum, 8)
    }

    /// 一堆证据 → 候选客户目录（按力度排序）。
    /// 同一客户的多条证据按 1、1/2、1/3… 递减累加：独立证据越多越硬，同一条消息被重复搜到不会虚增。
    /// 硬锚（≥8）指证据里直接出现了代号 / 客户名；只有词面重合的不算，光靠它不自动定归宿。
    static func score(hits: [Hit], corpus: FDMatcher.Snapshot,
                      alias: [String: String] = FD.alias) -> [Candidate] {
        var per: [String: [(Double, Hit)]] = [:]
        var seen = Set<String>()
        for h in hits {
            guard !seen.contains(h.key) else { continue }
            seen.insert(h.key)
            for (client, bag) in corpus.corpus {
                let s = hitScore(h, client: client, bag: bag, corpus: corpus, alias: alias)
                if s >= 4 { per[client, default: []].append((s, h)) }
            }
        }
        var out: [Candidate] = []
        for (client, list) in per {
            let sorted = list.sorted { $0.0 > $1.0 }
            var c = Candidate()
            c.client = client
            c.hits = sorted.count
            c.anchors = sorted.filter { $0.0 >= 8 }.count
            var whySeen = Set<String>()
            for (i, x) in sorted.enumerated() {
                c.score += x.0 / Double(i + 1)
                let w = x.1.short
                if !whySeen.contains(w), c.why.count < 3 { whySeen.insert(w); c.why.append(w) }
            }
            c.score = (c.score * 10).rounded() / 10
            out.append(c)
        }
        return out.sorted { $0.score > $1.score }
    }
}

// MARK: - 离线自检

enum FDLarkCluesSelfTest {

    static func run() -> Bool {
        var pass = 0, fail = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if ok { pass += 1; print("  ✓ \(name)") }
            else { fail += 1; print("  ✗ \(name)\(detail.isEmpty ? "" : " → \(detail)")") }
        }

        let alias = ["sc236": "2-BBPOS", "bbpos": "2-BBPOS", "sn208": "23-辰松"]
        var corpus = FDMatcher.Snapshot()
        corpus.corpus = ["2-BBPOS": ["sc236", "poseidon", "低温", "起振", "眼图"],
                         "23-辰松": ["sn208", "辰松", "低温"]]
        corpus.df = ["sc236": 1, "poseidon": 1, "低温": 2, "起振": 1, "眼图": 1, "sn208": 1, "辰松": 1]

        // 1 关键词
        var kw = FDLarkClues.keywords("SC236_低温起振失败分析.pdf", alias: alias)
        check("关键词：代号优先，中文短语去掉泛词", kw == ["SC236", "低温起振失败"], kw.joined(separator: "、"))
        kw = FDLarkClues.keywords("【硬件资料】BBPOS_Poseidon_原理图_v2.pdf", alias: alias)
        check("关键词：标签段不参与，代号 + 英文词", kw == ["BBPOS", "Poseidon"], kw.joined(separator: "、"))
        kw = FDLarkClues.keywords("会议纪要_12月.md", alias: alias)
        check("关键词：只有泛词就不查", kw.isEmpty, kw.joined(separator: "、"))
        kw = FDLarkClues.keywords("IMG_20261211.jpg", alias: alias)
        check("关键词：纯编号图片不查", kw.isEmpty, kw.joined(separator: "、"))
        kw = FDLarkClues.keywords("问题分析.pdf", content: "SC236 项目周会纪要……", alias: alias)
        check("关键词：文件名没有代号时看正文开头", kw.first == "sc236", kw.joined(separator: "、"))
        kw = FDLarkClues.keywords("Q390_原理图.pdf", alias: alias)
        check("关键词：没见过的型号样式也认", kw.first == "Q390", kw.joined(separator: "、"))
        kw = FDLarkClues.keywords("驱动_x64_win10_安装包.zip", alias: alias)
        check("关键词：通用后缀不当型号", kw.isEmpty, kw.joined(separator: "、"))

        // 2 解析
        let msgJSON: [String: Any] = ["messages": [
            ["chat_name": "BBPOS-SC236-NA-24-00_VP.W2.31.01", "chat_type": "group", "msg_type": "text",
             "content": "刚确认了下USB的要在群里沟通要改硬件", "create_time": "2026-12-11 19:16",
             "sender": ["name": "闫彤"], "message_app_link": "https://x/1", "deleted": false],
            ["chat_name": "羽毛球协会", "chat_type": "group", "msg_type": "text",
             "content": "SC236 打球", "sender": ["name": "a"]],
            ["chat_name": "大客户支持部", "chat_type": "group", "msg_type": "text",
             "content": "已撤回", "deleted": true, "sender": ["name": "b"]],
            ["chat_name": "张三", "chat_type": "p2p", "msg_type": "file",
             "content": "SC236_原理图.pdf", "sender": ["name": "张三"]]
        ]]
        let chats = FDLarkClues.parseMessages(msgJSON, query: "SC236")
        check("解析聊天：闲聊群与撤回被过滤", chats.count == 2)
        check("解析聊天：群聊 / 聊天文件分清",
              chats.first?.kind == "群聊" && chats.last?.kind == "聊天文件"
              && chats.last?.title == "SC236_原理图.pdf")

        let driveJSON: [String: Any] = ["results": [
            ["title_highlighted": "<h>SC236</h>-NA-24-00软件研发沟通群新基线代码已经下载", "entity_type": "DOC",
             "result_meta": ["doc_types": "BITABLE", "url": "https://x/base/1", "owner_name": "多维表格助手",
                             "update_time_iso": "2026-10-29T14:41:55+08:00"]],
            ["title_highlighted": "BBPOS项目管理记录2026年8月 V3.2", "entity_type": "DOC",
             "result_meta": ["doc_types": "BITABLE", "url": "https://x/base/2", "owner_name": "x"]]
        ]]
        let files = FDLarkClues.parseFiles(driveJSON, query: "SC236")
        check("解析文件：去掉高亮标签", files.count == 2 && files[0].title.hasPrefix("SC236-NA")
              && !files[0].title.contains("<"))
        check("解析文件：类型与时间", files[0].snippet == "多维表格" && files[0].when == "2026-10-29 14:41")

        // 3 打分
        let cands = FDLarkClues.score(hits: chats + files, corpus: corpus, alias: alias)
        check("打分：BBPOS 排第一", cands.first?.client == "2-BBPOS")
        check("打分：多条独立证据", (cands.first?.hits ?? 0) >= 2)
        var one = FDLarkClues.Result()
        one.ok = true
        one.queries = ["SC236"]
        one.chats = chats
        one.files = files
        one.candidates = cands
        check("判定：够硬", one.strong)
        check("推演链一句话", one.note.hasPrefix("飞书线索够硬") && one.note.hasSuffix("2 条证据）")
              || one.note.hasSuffix("3 条证据）") || one.note.hasSuffix("4 条证据）"))
        check("思维面板：结论在前", one.lines.count == 3 && one.lines[0].hasPrefix("▸ 飞书线索够硬"))
        check("模型线索块", one.prompt.contains("飞书里搜到的相关线索") && one.prompt.contains("BBPOS"))

        var lone = FDLarkClues.Hit()
        lone.kind = "群聊"; lone.title = "辰松-SN208 项目群"; lone.snippet = "低温起振又复现了"
        let loneCands = FDLarkClues.score(hits: [lone], corpus: corpus, alias: alias)
        var loneRes = FDLarkClues.Result()
        loneRes.ok = true; loneRes.queries = ["SN208"]; loneRes.chats = [lone]; loneRes.candidates = loneCands
        check("判定：只有一条证据不够硬", loneCands.first?.client == "23-辰松" && !loneRes.strong)

        var rival = FDLarkClues.Hit()
        rival.kind = "群聊"; rival.title = "辰松-SN208 项目群"; rival.snippet = "低温起振又复现了"
        var rival2 = FDLarkClues.Hit()
        rival2.kind = "云文档"; rival2.title = "辰松 SN208 硬件评审纪要"; rival2.snippet = "文档"
        let tie = FDLarkClues.score(hits: [chats[0], files[0], rival, rival2], corpus: corpus, alias: alias)
        var tieRes = FDLarkClues.Result()
        tieRes.ok = true; tieRes.candidates = tie
        check("判定：两家差不多不算硬", !tieRes.strong,
              tie.map { "\(FD.display($0.client)) \(String(format: "%.1f", $0.score))" }.joined(separator: " / "))

        // 泛词不算证据；只有词面重合、没有硬锚，再多也不自动定
        var wide = FDMatcher.Snapshot()
        for i in 0..<10 { wide.corpus["\(i)-客户\(i)"] = ["项目", "软件"] }
        wide.corpus["7-客户7"] = ["项目", "软件", "sc236"]
        wide.df = ["项目": 10, "软件": 10, "sc236": 1]
        var generic = FDLarkClues.Hit()
        generic.kind = "群聊"; generic.title = "软件项目沟通群"; generic.snippet = "今天聊一下"
        check("打分：满大街都是的泛词不算证据",
              FDLarkClues.score(hits: [generic], corpus: wide, alias: [:]).isEmpty)
        var soft: [FDLarkClues.Hit] = []
        for i in 0..<5 {
            var h = FDLarkClues.Hit()
            h.kind = "群聊"; h.title = "第 \(i) 个项目群"; h.snippet = "sc236 项目进度同步"
            soft.append(h)
        }
        let softCands = FDLarkClues.score(hits: soft, corpus: wide, alias: [:])
        var softRes = FDLarkClues.Result()
        softRes.ok = true; softRes.candidates = softCands
        check("判定：只有词面重合、没有硬锚，不自动定",
              softCands.first?.client == "7-客户7" && (softCands.first?.score ?? 0) >= 10
              && (softCands.first?.anchors ?? 1) == 0 && !softRes.strong,
              softCands.first.map { "\(String(format: "%.1f", $0.score)) 分 / 硬锚 \($0.anchors)" } ?? "无候选")

        // 4 查一次（桩取数，不联网）：缓存、失败重试、没关键词不查
        FDLarkClues.clearCache()
        var calls: [String] = []
        let callLock = NSLock()
        let savedFetch = FDLarkClues.fetch
        FDLarkClues.fetch = { q in
            callLock.lock(); calls.append(q); callLock.unlock()
            var f = FDLarkClues.Fetch()
            f.ok = true
            f.chats = chats
            f.files = files
            return f
        }
        defer {
            FDLarkClues.fetch = savedFetch
            FDLarkClues.clearCache()
        }
        let r1 = FDLarkClues.lookup(name: "SC236_低温起振失败分析.pdf", content: nil,
                                    corpus: corpus, alias: alias, online: false)
        check("查一次：两个关键词各搜一轮", calls.count == 2 && r1.uncached == 2)
        check("查一次：拿到证据并定客户", r1.strong && r1.top?.client == "2-BBPOS")
        let n = calls.count
        let r2 = FDLarkClues.lookup(name: "SC236_低温起振失败分析.pdf", content: nil,
                                    corpus: corpus, alias: alias, online: false)
        check("缓存：同关键词不重复查", calls.count == n && r2.uncached == 0 && r2.strong,
              "调用 \(calls.count) 次（原来 \(n) 次）")

        FDLarkClues.fetch = { _ in
            callLock.lock(); calls.append("失败"); callLock.unlock()
            var f = FDLarkClues.Fetch()
            f.error = "没登录"
            return f
        }
        let r3 = FDLarkClues.lookup(name: "ZQXJ_7781.pdf", content: nil,
                                    corpus: corpus, alias: alias, online: false)
        check("失败：如实报没查成", !r3.ok && r3.candidates.isEmpty && r3.note.contains("飞书没查成"))
        let r4 = FDLarkClues.lookup(name: "ZQXJ_7781.pdf", content: nil,
                                    corpus: corpus, alias: alias, online: false)
        check("失败：不进缓存，下次重试", calls.count == n + 2 && r4.uncached == 1)
        let r5 = FDLarkClues.lookup(name: "IMG_20261211.jpg", content: nil,
                                    corpus: corpus, alias: alias, online: false)
        check("没关键词：不发请求", r5.queries.isEmpty && calls.count == n + 2)

        // 5 推演链接入（不碰真实文件）
        var c = FDLarkClues.Candidate()
        c.client = "99-自检客户"; c.score = 20; c.hits = 3; c.anchors = 2; c.why = ["群聊「自检群」"]
        var res = FDLarkClues.Result()
        res.ok = true; res.queries = ["ZQXJ"]; res.candidates = [c]
        let strongLine = FDController.shared.debugRoute(name: "ZQXJ_7781.pdf", content: nil, clues: res)
        check("推演链：线索够硬 → 归到该客户且有把握",
              strongLine.hasPrefix("客户资料/99-自检客户/") && strongLine.contains("飞书线索")
              && strongLine.contains("有把握"))
        res.candidates[0].hits = 1
        res.candidates[0].score = 8
        let weakLine = FDController.shared.debugRoute(name: "ZQXJ_7781.pdf", content: nil, clues: res)
        check("推演链：线索不够硬 → 不替规则做主",
              !weakLine.contains("有把握") && weakLine.contains("不够确定"))

        print("飞书线索自检：\(pass) 项通过，\(fail) 项失败")
        return fail == 0
    }
}
