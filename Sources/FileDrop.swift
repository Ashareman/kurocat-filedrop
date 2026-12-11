//
//  FileDrop.swift
//  在 KuroCat 之上加的一层：把文件拖到猫身上，猫张嘴，选客户，自动归档。
//  不改 KuroCat 原有任何行为：皮肤拖放、打字动画、皮肤工坊照旧。
//

import AppKit
import Carbon
import CryptoKit
import PDFKit

// MARK: - 配置

enum FD {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static var desktop: URL { home.appendingPathComponent("Desktop") }
    static var clientRoot: URL { desktop.appendingPathComponent("客户项目") }
    /// 知识库路径来自 `~/.filedrop/vault.json` 的 path；没有就退回桌面的「知识库」
    /// 豆包（办公模式）· 2026-12-09：`FILEDROP_VAULT` 只给命令行测试用，指向临时库，不动真实知识库
    static var vault: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_VAULT"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        let cfg = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/vault.json")
        if let d = try? Data(contentsOf: cfg),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let p = o["path"] as? String, !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return desktop.appendingPathComponent("知识库")
    }
    static var inbox: URL { vault.appendingPathComponent("00_收件箱") }
    static var state: URL { home.appendingPathComponent(".filedrop") }

    static let skipDirs: Set<String> = ["9-本地文件", "C", "高 频"]

    /// 别名表来自 `~/.filedrop/alias.json`（{ "型号或代号": "客户目录名" }）。
    /// 仓库里不放真实客户名，开源版默认为空。
    static let alias: [String: String] = {
        let p = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/alias.json")
        guard let d = try? Data(contentsOf: p),
              let m = try? JSONSerialization.jsonObject(with: d) as? [String: String] else { return [:] }
        return m
    }()

    static let stop: Set<String> = Set("""
    pdf doc docx xlsx xls ppt pptx pptm zip rar tar gz 7z png jpg jpeg html md txt patch diff dtsi
    v1 v2 v3 v4 v5 v10 ver version rev draft final copy the and for with from inc ltd
    项目 指南 手册 说明 文档 文件 资料 测试 报告 记录 列表 更新 需求 版本 客户 硬件 设计
    使用 兼容 原理图 位号图 提交 问题 分析 发布 正式 海外 国内 微信 图片 截图 屏幕
    试结 测试结论 fibocom
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    /// KuroCat 自己的皮肤格式，交给原有逻辑，不要抢
    static func isSkin(_ u: URL) -> Bool {
        let e = u.pathExtension.lowercased()
        return e == "kurocat" || e == "kurokb"
    }

    private static let logQueue = DispatchQueue(label: "fd.log", qos: .utility)
    private static var logHandle: FileHandle?
    private static let tsFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); return f
    }()

    static func log(_ msg: String) {
        let line = "[\(tsFormatter.string(from: Date()))] \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        logQueue.async {
            if logHandle == nil {
                if !FileManager.default.fileExists(atPath: state.path) {
                    try? FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
                }
                let f = state.appendingPathComponent("filedrop.log")
                if !FileManager.default.fileExists(atPath: f.path) {
                    FileManager.default.createFile(atPath: f.path, contents: nil)
                }
                logHandle = try? FileHandle(forWritingTo: f)
                logHandle?.seekToEndOfFile()
            }
            logHandle?.write(data)
        }
    }

    static func display(_ client: String) -> String {
        if let r = client.range(of: #"^\d+-"#, options: .regularExpression) {
            return String(client[r.upperBound...])
        }
        return client
    }
}

// MARK: - 正文抽取

enum FDText {
    /// 抽前 maxChars 个字符。抽不到就返回空，不报错。
    static func extract(_ url: URL, maxChars: Int = 4000) -> String {
        let ext = url.pathExtension.lowercased()

        switch ext {
        case "txt", "md", "csv", "json", "xml", "log", "html", "htm", "plist", "diff", "patch":
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { return "" }
            return ext == "html" || ext == "htm" ? stripTags(s, maxChars) : String(s.prefix(maxChars))

        case "pdf":
            guard let doc = PDFDocument(url: url) else { return "" }
            var out = ""
            for i in 0..<min(doc.pageCount, 3) {
                if let t = doc.page(at: i)?.string { out += t + "\n" }
                if out.count >= maxChars { break }
            }
            return String(out.prefix(maxChars))

        case "docx":
            let xml = unzipEntry(url, "word/document.xml", limit: 400_000)
            return stripTags(xml.replacingOccurrences(of: "</w:p>", with: "\n"), maxChars)

        case "xlsx":
            var xml = unzipEntry(url, "xl/sharedStrings.xml", limit: 400_000)
            if xml.isEmpty { xml = unzipEntry(url, "xl/worksheets/sheet1.xml", limit: 400_000) }
            return stripTags(xml.replacingOccurrences(of: "</si>", with: "\n"), maxChars)

        case "zip":
            return extractZipText(url, maxChars)

        case "pptx":
            var out = ""
            for i in 1...min(4, 4) {
                let xml = unzipEntry(url, "ppt/slides/slide\(i).xml", limit: 300_000)
                if xml.isEmpty { continue }
                out += stripTags(xml.replacingOccurrences(of: "</a:p>", with: "\n"), maxChars)
                if out.count >= maxChars { break }
            }
            return String(out.prefix(maxChars))

        default:
            return ""
        }
    }

    /// zip：列条目，挑第一个文本类文件读
    private static func extractZipText(_ url: URL, _ maxChars: Int) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-l", url.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let listing = String(data: data, encoding: .utf8) else { return "" }

        let wanted = ["log", "txt", "md", "csv", "json", "xml", "ini", "cfg", "dtsi", "dts", "diff", "patch"]
        var pick: String?
        for line in listing.components(separatedBy: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 4 else { continue }
            let name = parts.last.map(String.init) ?? ""
            let ext = (name as NSString).pathExtension.lowercased()
            if wanted.contains(ext) { pick = name; break }
        }
        guard let entry = pick else { return "" }
        return stripTags(unzipEntry(url, entry, limit: 200_000), maxChars)
    }

    /// 用 /usr/bin/unzip 读 zip 里的单个条目（docx/xlsx/pptx 都是 zip）
    private static func unzipEntry(_ url: URL, _ entry: String, limit: Int) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-p", url.path, entry]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        var data = Data()
        let h = pipe.fileHandleForReading
        while true {
            let chunk = h.availableData
            if chunk.isEmpty { break }
            data.append(chunk)
            if data.count >= limit { break }
        }
        p.waitUntilExit()
        return String(data: data.prefix(limit), encoding: .utf8) ?? ""
    }

    private static func stripTags(_ s: String, _ maxChars: Int) -> String {
        var t = s
        t = t.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "&amp;", with: "&")
        t = t.replacingOccurrences(of: "&lt;", with: "<")
        t = t.replacingOccurrences(of: "&gt;", with: ">")
        t = t.replacingOccurrences(of: "&quot;", with: "\"")
        t = t.replacingOccurrences(of: "&#39;", with: "'")
        t = t.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return String(t.prefix(maxChars))
    }
}

// MARK: - 分词与打分

final class FDMatcher {
    static let shared = FDMatcher()

    private var corpus: [String: Set<String>] = [:]
    private var df: [String: Int] = [:]
    private var builtAt = Date.distantPast

    private func addToken(_ t: String, _ out: inout Set<String>) {
        guard t.count >= 2 else { return }
        if t.allSatisfy({ $0.isNumber }) { return }
        if t.count >= 8, t.allSatisfy({ $0.isHexDigit }) { return }
        out.insert(t)
    }

    func tokens(_ s: String) -> Set<String> {
        var out = Set<String>()
        let lower = s.lowercased()
        var cur = ""
        for ch in lower {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { cur.append(ch) }
            else { addToken(cur, &out); cur = "" }
        }
        addToken(cur, &out)

        var run: [Unicode.Scalar] = []
        func flush() {
            if run.count >= 2 {
                for i in 0..<(run.count - 1) {
                    out.insert(String(String.UnicodeScalarView([run[i], run[i + 1]])))
                }
            }
            run.removeAll()
        }
        for sc in lower.unicodeScalars {
            if sc.value >= 0x4E00 && sc.value <= 0x9FFF { run.append(sc) } else { flush() }
        }
        flush()
        return out.subtracting(FD.stop)
    }

    private var building = false
    private let buildQueue = DispatchQueue(label: "fd.index.build", qos: .utility)

    private static var cacheFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/index.json")
    }

    /// 启动时秒读上次的索引，避免最开始几秒判定退化
    @discardableResult
    private func loadCachedIndex() -> Bool {
        guard corpus.isEmpty,
              let data = try? Data(contentsOf: FDMatcher.cacheFile),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else { return false }
        var c: [String: Set<String>] = [:]
        for (k, v) in o { c[k] = Set(v) }
        guard !c.isEmpty else { return false }
        corpus = c
        var d: [String: Int] = [:]
        for bag in c.values { for t in bag { d[t, default: 0] += 1 } }
        df = d
        builtAt = Date().addingTimeInterval(-5000)   // 标记为旧，稍后仍会后台刷新
        FD.log("索引：从缓存载入 \(c.count) 个目录")
        return true
    }

    private func saveIndex() {
        var o: [String: [String]] = [:]
        for (k, v) in corpus { o[k] = Array(v) }
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return }
        try? d.write(to: FDMatcher.cacheFile)
    }

    /// 永不阻塞主线程：过期就丢到后台重建，本次先用旧索引
    func buildIfNeeded() {
        if corpus.isEmpty { loadCachedIndex() }
        if Date().timeIntervalSince(builtAt) < 600 && !corpus.isEmpty { return }
        guard !building else { return }
        building = true
        buildQueue.async { [weak self] in
            guard let self else { return }
            let t0 = Date()
            let (c, d) = self.scanCorpus()
            DispatchQueue.main.async {
                self.corpus = c
                self.df = d
                self.builtAt = Date()
                self.building = false
                self.saveIndex()
                let total = c.values.reduce(0) { $0 + $1.count }
                FD.log(String(format: "索引重建：%d 个目录 / %d 词条，%.2fs",
                              c.count, total, Date().timeIntervalSince(t0)))
            }
        }
    }

    /// 纯扫描，不碰实例状态，可在后台跑
    private func scanCorpus() -> ([String: Set<String>], [String: Int]) {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: FD.clientRoot.path)) ?? []
        var c: [String: Set<String>] = [:]
        for name in names where !FD.skipDirs.contains(name) {
            let dir = FD.clientRoot.appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            var bag = Set<String>()
            var budget = 6000
            guard let en = fm.enumerator(at: dir, includingPropertiesForKeys: nil,
                                         options: [.skipsHiddenFiles]) else { continue }
            for case let u as URL in en {
                if u.pathComponents.count - dir.pathComponents.count > 3 { en.skipDescendants(); continue }
                bag.formUnion(tokens(FDTags.plainName(u.lastPathComponent)))      // 名字里的标签段不进索引
                budget -= 1
                if budget <= 0 { break }
            }
            c[name] = bag.subtracting(FD.stop)
        }
        var d: [String: Int] = [:]
        for bag in c.values { for t in bag { d[t, default: 0] += 1 } }
        return (c, d)
    }

    private func idf(_ t: String) -> Double {
        let n = Double(max(corpus.count, 1))
        return log((n + 1) / (Double(df[t] ?? 0) + 1)) + 0.2
    }

    private func weight(_ t: String) -> Double {
        let p = #"^[a-z]{2,4}\d{2,4}$|^\d{2,4}[a-z]{2,4}$"#
        return t.range(of: p, options: .regularExpression) != nil ? idf(t) * 3.0 : idf(t)
    }

    struct Ranked { let client: String; let score: Double }
    typealias Scored = (String, Double, [(String, Double)])

    /// 只按文件名打分
    private func nameScores(_ fileName: String) -> (aliasToken: String?, list: [Scored]) {
        // 已带 [分类] 前缀的先剥掉，否则前缀本身会污染匹配
        let clean = FDRename.stripped(fileName)
        let ts = tokens(clean)
        let lower = clean.lowercased()
        var aliasClient: String?
        var aliasToken: String?
        for (k, v) in FD.alias where lower.contains(k) && corpus[v] != nil { aliasToken = k; aliasClient = v; break }

        var out: [Scored] = []
        for (client, bag) in corpus {
            var hits: [(String, Double)] = []
            var sum = 0.0
            for t in ts where bag.contains(t) {
                let w = weight(t); hits.append((t, w)); sum += w
            }
            if let a = aliasClient, a == client { sum += 12 }
            let learned = FDLearn.bonus(fileName: fileName, candidate: client)
            if learned > 0 { sum += learned }
            if sum > 0 { out.append((client, sum, hits.sorted { $0.1 > $1.1 })) }
        }
        out.sort { $0.1 > $1.1 }
        return (aliasToken, out)
    }

    /// 只按正文打分（稀有词，上限 26）
    private func contentScores(_ text: String) -> [Scored] {
        guard text.count > 20 else { return [] }
        var rare = Set<String>()
        for t in tokens(text) where t.count >= 3 && idf(t) >= 2.2 { rare.insert(t) }
        guard !rare.isEmpty else { return [] }

        var out: [Scored] = []
        for (client, bag) in corpus {
            var hits: [(String, Double)] = []
            var sum = 0.0
            for t in rare where bag.contains(t) {
                let w = idf(t); sum += w; hits.append((t, w))
            }
            if sum > 0 { out.append((client, min(sum, 26) * 0.7, hits.sorted { $0.1 > $1.1 })) }
        }
        out.sort { $0.1 > $1.1 }
        return out
    }

    struct Explain {
        var aliasKey: String?
        var aliasClient: String?
        var candidates: [(String, Double)] = []
        var confidence: String = "待定"
        var lines: [String] = []
        var contentChars: Int = 0
        var contentHits: [String] = []
    }

    struct Decision {
        var client: String?
        var score: Double = 0
        var source: String = "无"        // 文件名 / 正文 / 文件名+正文
        var confidence: String = "待定"
        var candidates: [(String, Double)] = []
        var nameHits: [String] = []
        var contentHits: [String] = []
        var aliasKey: String?
        var nameIsFormat = false
    }

    /// 决策：文件名格式优先，正文只在文件名看不出时参与
    func decide(_ fileName: String, content: String?) -> Decision {
        buildIfNeeded()
        var d = Decision()

        let (aliasToken, nList) = nameScores(fileName)
        let aliasClient = aliasToken.flatMap { FD.alias[$0] }
        d.aliasKey = aliasToken
        let cList = content == nil ? [] : contentScores(content!)

        let nTop = nList.first
        let nSecond = nList.count > 1 ? nList[1].1 : 0

        // 文件名「格式特征」：命中某个只在单一家客户目录里出现过的词
        var nameIsFormat = false
        if let t = nTop {
            let strongToken = t.2.contains { idf($0.0) >= 2.44 }   // df ≤ 1
            let leading = nSecond == 0 || t.1 > nSecond * 1.5
            nameIsFormat = strongToken && leading && t.1 >= 4
            d.nameIsFormat = nameIsFormat
        }
        let nameDecisive = (aliasClient != nil) || nameIsFormat

        var merged: [String: Double] = [:]
        var nameMap: [String: [(String, Double)]] = [:]
        var contentMap: [String: [(String, Double)]] = [:]
        for x in nList { merged[x.0, default: 0] += x.1; nameMap[x.0] = x.2 }
        for x in cList { merged[x.0, default: 0] += x.1; contentMap[x.0] = x.2 }

        if nameDecisive, let t = nTop {
            d.client = t.0
            d.score = t.1
            d.source = "文件名"
            d.candidates = nList.prefix(3).map { ($0.0, ($0.1 * 100).rounded() / 100) }
            d.nameHits = t.2.prefix(4).map { $0.0 }
            d.confidence = (aliasClient != nil || t.1 >= 12) ? "强" : "中"
        } else {
            let list = merged.sorted { $0.value > $1.value }
            if let top = list.first {
                d.client = top.key
                d.score = top.value
                let hasName = (nameMap[top.key]?.isEmpty == false)
                let hasContent = (contentMap[top.key]?.isEmpty == false)
                d.source = hasName && hasContent ? "文件名+正文" : (hasName ? "文件名" : "正文")
                d.candidates = list.prefix(3).map { ($0.key, ($0.value * 100).rounded() / 100) }
                d.nameHits = (nameMap[top.key] ?? []).prefix(4).map { $0.0 }
                d.contentHits = (contentMap[top.key] ?? []).prefix(3).map { $0.0 }
                let second = list.count > 1 ? list[1].value : 0
                if top.value >= 12 && top.value > second * 1.8 { d.confidence = "强" }
                else if top.value >= 6 { d.confidence = "中" }
                else { d.confidence = "弱" }
            }
        }

        let gate: Double = d.nameIsFormat ? 4 : 6
        if (d.client == nil) || d.score < gate {
            d.client = nil
            d.confidence = "待定"
            d.source = "无"
        }
        return d
    }

    // 兼容：给卡牌排序用
    func scoreAll(_ fileName: String, content: String?) -> [Scored] {
        let d = decide(fileName, content: content)
        guard let c = d.client else { return [] }
        var out: [Scored] = [(c, d.score, d.nameHits.map { ($0, 1.0) })]
        for x in d.candidates.dropFirst() { out.append((x.0, x.1, [])) }
        return out
    }

    /// 把判断过程摊开，供屏幕上逐行打印
    func explain(_ fileName: String, content: String? = nil) -> Explain {
        var e = Explain()
        let d = decide(fileName, content: content)
        e.candidates = d.candidates
        e.confidence = d.confidence
        e.aliasKey = d.aliasKey
        e.contentChars = content?.count ?? 0

        e.lines.append("▸ 收到 \(fileName)")
        if !d.nameHits.isEmpty {
            e.lines.append("▸ 文件名命中 \(d.nameHits.joined(separator: " · "))")
        } else {
            e.lines.append("▸ 文件名里没有可用线索")
        }
        if let k = d.aliasKey, let c = FD.alias[k] {
            e.lines.append("▸ 别名「\(k)」→ \(FD.display(c))")
        }
        if e.contentChars > 0 {
            e.lines.append("▸ 读了正文 \(e.contentChars) 字")
            if !d.contentHits.isEmpty {
                e.lines.append("▸ 正文线索 \(d.contentHits.joined(separator: " · "))")
            }
        }

        if let c = d.client {
            let rivals = d.candidates.prefix(3).enumerated()
                .map { i, x in "\(i + 1).\(FD.display(x.0)) \(Int(x.1))" }
                .joined(separator: "   ")
            e.lines.append("▸ \(d.source)定案 \(rivals)")
            let second = d.candidates.count > 1 ? d.candidates[1].1 : 0
            if second > 0 {
                e.lines.append("▸ 领先 \(String(format: "%.0f", d.score / max(second, 0.01))) 倍 → 置信\(d.confidence)")
            } else {
                e.lines.append("▸ 没有竞争者 → 置信\(d.confidence)")
            }
            if d.source == "文件名" && e.contentChars > 0 {
                e.lines.append("▸ 文件名格式已经够明确，正文不改判")
            }
            _ = c
        } else {
            e.lines.append("▸ 证据不够，待定")
        }
        return e
    }

    /// 卡牌候选：最近的 5 个客户目录，AI 有把握就把首选顶到第一位
    private static var dirCache: [(String, Date)] = []
    private static var dirCachedAt = Date.distantPast

    /// 客户目录列表缓存 60 秒，别每次拖拽都扫盘
    private static func clientDirs() -> [(String, Date)] {
        if Date().timeIntervalSince(dirCachedAt) < 60, !dirCache.isEmpty { return dirCache }
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: FD.clientRoot.path)) ?? []
        var cands: [(String, Date)] = []
        for n in names where !FD.skipDirs.contains(n) {
            let u = FD.clientRoot.appendingPathComponent(n)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            cands.append((n, m))
        }
        cands.sort { $0.1 > $1.1 }
        dirCache = cands
        dirCachedAt = Date()
        return cands
    }

    func slots(for fileName: String?, content: String? = nil) -> [String] {
        let cands = FDMatcher.clientDirs()
        var slots = cands.prefix(5).map { $0.0 }

        if let f = fileName, let best = scoreAll(f, content: content).first {
            slots.removeAll { $0 == best.0 }
            slots.insert(best.0, at: 0)
            if slots.count > 5 { slots.removeLast() }
        }
        return slots
    }
}

// MARK: - 改名

enum FDRename {
    /// 已有的 `[xxx] ` 前缀，重复归档时先剥掉，避免 [硬件] [硬件] 套娃
    static func stripped(_ name: String) -> String {
        var n = name
        while let r = n.range(of: #"^\[[^\]]{1,12}\]\s*"#, options: .regularExpression) {
            n.removeSubrange(r)
        }
        return n.trimmingCharacters(in: .whitespaces)
    }

    static func prefixed(_ name: String, with label: String) -> String {
        let base = stripped(name)
        guard !label.isEmpty else { return base }
        return "[\(label)] \(base)"
    }
}

// MARK: - 归档

enum FDArchiver {
    static func sha256(_ u: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: u) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            let d = h.readData(ofLength: 1 << 20)
            if d.isEmpty { break }
            hasher.update(data: d)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func cleanName(_ raw: String) -> String {
        let ext = (raw as NSString).pathExtension
        var base = ext.isEmpty ? raw : (raw as NSString).deletingPathExtension
        let junk = [#"\s*\(\d+\)\s*$"#, #"\s*（\d+）\s*$"#, #"\s*副本\s*$"#, #"\s+copy\s*$"#]
        for _ in 0..<3 {
            for p in junk {
                base = base.replacingOccurrences(of: p, with: "",
                                                 options: [.regularExpression, .caseInsensitive])
            }
        }
        base = base.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        base = base.trimmingCharacters(in: .whitespaces)
        return ext.isEmpty ? base : base + "." + ext
    }

    static func uniqueName(_ name: String, in dir: URL) -> String {
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var i = 2
        while i < 500 {
            let c = ext.isEmpty ? "\(base)-\(i)" : "\(base)-\(i).\(ext)"
            if !FileManager.default.fileExists(atPath: dir.appendingPathComponent(c).path) { return c }
            i += 1
        }
        return ext.isEmpty ? "\(base)-\(Int(Date().timeIntervalSince1970))"
                           : "\(base)-\(Int(Date().timeIntervalSince1970)).\(ext)"
    }

    enum Result {
        case moved(URL)
        case duplicate(URL)
        case failed(String)
    }

    static func archive(_ src: URL, into dir: URL, prefix: String? = nil, force: Bool = false) -> Result {
        let fm = FileManager.default
        guard FDLayout.ensure(dir) != nil else { return .failed("建不了目录：\(dir.lastPathComponent)") }

        var cleaned = cleanName(src.lastPathComponent)
        if let p = prefix, !p.isEmpty { cleaned = FDRename.prefixed(cleaned, with: p) }
        var name = cleaned
        var dest = dir.appendingPathComponent(name)

        if fm.fileExists(atPath: dest.path) {
            let a = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
            let b = (try? src.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -2
            if a == b, sha256(dest) == sha256(src) {
                if !force { return .duplicate(dest) }
            }
            name = uniqueName(name, in: dir)
            dest = dir.appendingPathComponent(name)
        }

        do {
            try fm.moveItem(at: src, to: dest)
        } catch {
            do {
                try fm.copyItem(at: src, to: dest)
                try fm.removeItem(at: src)
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        appendNote(file: name, path: dir.path.replacingOccurrences(of: FDLayout.root.path + "/", with: ""))
        return .moved(dest)
    }

    static func appendNote(file: String, path: String) {
        let fm = FileManager.default
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        let day = df.string(from: Date())
        let md = FD.inbox.appendingPathComponent("\(day).md")
        let line = "- \(tf.string(from: Date())) [[\(file)]] → \(path)\n"
        if fm.fileExists(atPath: md.path) {
            if let h = try? FileHandle(forWritingTo: md) {
                h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
            }
        } else {
            try? fm.createDirectory(at: FD.inbox, withIntermediateDirectories: true)
            try? ("# \(day)\n\n" + line).write(to: md, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - 剪贴板

enum FDClipboard {
    static func read() -> [URL] {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls
        }
        if let s = pb.string(forType: .string) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("file://"), let u = URL(string: t),
               FileManager.default.fileExists(atPath: u.path) { return [u] }
            let lines = t.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let hit = lines.filter { !$0.isEmpty && FileManager.default.fileExists(atPath: $0) }
            if !hit.isEmpty { return hit.map { URL(fileURLWithPath: $0) } }
        }
        if pb.canReadObject(forClasses: [NSImage.self], options: nil),
           let imgs = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let img = imgs.first, let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let df = DateFormatter(); df.dateFormat = "yyyyMMdd-HHmmss"
            let u = FileManager.default.temporaryDirectory
                .appendingPathComponent("剪贴板-\(df.string(from: Date())).png")
            if (try? png.write(to: u)) != nil { return [u] }
        }
        return []
    }
}

// MARK: - 落位卡牌（塔罗牌）

/// 一张牌 = 一个选项。牌面是塔罗牌：午夜蓝底、金边、罗马数字、太阳纹章 + 首字
final class FDCardView: NSView {
    var index = 0 { didSet { needsDisplay = true } }
    var title = "" { didSet { needsDisplay = true } }
    var caption = "" { didSet { needsDisplay = true } }
    var recommended = false { didSet { needsDisplay = true } }
    var lifted = false { didSet { needsDisplay = true } }
    var hot = false { didSet { needsDisplay = true } }
    var tint = FDTheme.folders[0] { didSet { needsDisplay = true } }
    /// false = 牌背朝上（发牌翻面时）
    var faceUp = true { didSet { needsDisplay = true } }

    static let w: CGFloat = 92
    static let h: CGFloat = 150
    /// 视图比牌面四周多出的留白：放光晕与顶部缎带
    static let margin: CGFloat = 14

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        if faceUp {
            FDTarot.drawFace(in: r, index: index, title: title, caption: caption,
                             recommended: recommended, hot: hot, lifted: lifted, tint: tint)
        } else {
            FDTarot.drawBack(in: r)
        }
    }
}

/// 猫下面的牌桌：几个选项就摆几张塔罗牌。点一张牌、或把文件拖到牌上 = 选它。
final class FDSlotView: NSView {
    var slots: [String] = []                    // 原始选项名（点选时用）
    var stageTitle: String = "" { didSet { needsDisplay = true } }
    var highlight: Int? { didSet { updateLift() } }
    var onPick: ((Int) -> Void)?
    var onDropPick: (([URL], Int) -> Void)?
    /// 豆包（办公模式）· 2026-12-11：右键整张牌桌 = 取消
    var onCancel: (() -> Void)?

    override func rightMouseDown(with event: NSEvent) { onCancel?() }

    private var cards: [FDCardView] = []
    private var shadows: [CALayer] = []
    private var captions: [String] = []
    private var recommended: Int?
    private var hover: Int?
    private var tracking: NSTrackingArea?
    private var timer: Timer?
    private var floatTimer: Timer?
    private var floatEpoch = Date()
    /// 浮动的时钟（秒）。自检截图时固定成一个值，画面可复现
    var floatTime: TimeInterval = 0

    private struct Pose {
        var rect: NSRect
        var angle: CGFloat
        var scale: CGFloat
        var alpha: CGFloat
        var flip: CGFloat      // 0 = 牌背朝上，1 = 牌面朝上
        var lift: CGFloat      // 0 落桌 / 1 悬停 / 2 拖入
    }
    private var poses: [Pose] = []
    private var from: [Pose] = []
    private var to: [Pose] = []
    private var delays: [TimeInterval] = []
    private var tweenStart = Date.distantPast
    private var tweenDur: TimeInterval = 0.14
    private var tableCache: NSImage?
    private var tableCacheKey = ""

    static let gap: CGFloat = 12
    static let pad: CGFloat = 20
    static let bottomPad: CGFloat = 32
    static let headerH: CGFloat = 36
    static let liftRoom: CGFloat = 24          // 牌抬起来要占的位置
    static let maxCols = 6
    static let maxCards = 12

    static func panelSize(for n: Int) -> NSSize {
        let c = max(1, min(n, maxCards))
        let cols = min(c, maxCols)
        let rows = (c + cols - 1) / cols
        return NSSize(width: pad * 2 + CGFloat(cols) * FDCardView.w + CGFloat(cols - 1) * gap,
                      height: headerH + liftRoom + CGFloat(rows) * FDCardView.h
                            + CGFloat(rows - 1) * gap + bottomPad)
    }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            timer?.invalidate(); timer = nil
            floatTimer?.invalidate(); floatTimer = nil
        }
    }

    // MARK: 摆牌

    /// 换选项。返回 true = 牌变了（要重新发牌）。
    @discardableResult
    func configure(slots: [String], titles: [String] = [], captions: [String] = [],
                   recommended: Int? = nil, stageTitle: String) -> Bool {
        self.slots = Array(slots.prefix(Self.maxCards))
        hover = nil
        highlight = nil
        self.captions = captions
        self.recommended = recommended
        self.stageTitle = stageTitle

        let names = (0..<self.slots.count).map { i in i < titles.count ? titles[i] : self.slots[i] }
        let changed = cards.count != names.count || zip(cards, names).contains { pair in pair.0.title != pair.1 }
        if changed {
            timer?.invalidate(); timer = nil
            floatTimer?.invalidate(); floatTimer = nil
            cards.forEach { $0.removeFromSuperview() }
            shadows.forEach { $0.removeFromSuperlayer() }
            wantsLayer = true
            cards = (0..<names.count).map { i in
                let c = FDCardView(frame: .zero)
                c.index = i
                c.title = names[i]
                c.wantsLayer = true
                c.alphaValue = 0
                addSubview(c)
                return c
            }
            shadows = (0..<names.count).map { _ in
                let s = CALayer()
                s.contents = FDTarot.shadowImage
                s.contentsGravity = .resize
                s.bounds = CGRect(x: 0, y: 0,
                                  width: FDCardView.w + FDTarot.shadowMargin * 2,
                                  height: FDCardView.h + FDTarot.shadowMargin * 2)
                s.opacity = 0
                layer?.insertSublayer(s, at: 0)
                return s
            }
            poses = []
        }
        for (i, c) in cards.enumerated() {
            c.caption = i < captions.count ? captions[i] : ""
            c.recommended = (i == recommended)
            c.tint = FDTheme.folders[i % FDTheme.folders.count]
        }
        needsDisplay = true
        return changed
    }

    /// 面板尺寸定好之后调用：牌变了就重新发牌，没变就原地浮动
    func layout(animated: Bool) {
        guard !cards.isEmpty else { return }
        if animated || poses.count != cards.count { deal() } else { startFloat() }
    }

    /// 自检截图用：直接跳到动画终点
    func finishAnimations() {
        timer?.invalidate(); timer = nil
        floatTimer?.invalidate(); floatTimer = nil
        floatTime = 0.9
        guard poses.count == cards.count else { return }
        for i in cards.indices {
            poses[i] = to[i]
            apply(i)
        }
    }

    func setHover(_ i: Int?) {
        hover = i
        updateLift()
    }

    private func baseFrame(_ i: Int) -> NSRect {
        let n = max(cards.count, 1)
        let cols = min(n, Self.maxCols)
        let rows = (n + cols - 1) / cols
        let row = i / cols, col = i % cols
        let inRow = min(cols, n - row * cols)
        let rowW = CGFloat(inRow) * FDCardView.w + CGFloat(inRow - 1) * Self.gap
        let x = (bounds.width - rowW) / 2 + CGFloat(col) * (FDCardView.w + Self.gap)
        let y = Self.bottomPad + CGFloat(rows - 1 - row) * (FDCardView.h + Self.gap)
        return NSRect(x: x, y: y, width: FDCardView.w, height: FDCardView.h)
    }

    /// 扇形：外侧的牌往外歪一点、坐低一点
    private func fan(_ i: Int) -> (angle: CGFloat, dy: CGFloat) {
        let n = cards.count
        guard n > 1 else { return (0, 0) }
        let d = CGFloat(i) - CGFloat(n - 1) / 2
        return (-d * 0.035, -(d * d) * 1.3)
    }

    private func target(_ i: Int, lifted: Bool, hot: Bool) -> Pose {
        var f = baseFrame(i)
        let fn = fan(i)
        f.origin.y += fn.dy
        if lifted { f.origin.y += hot ? 14 : 9 }
        return Pose(rect: f,
                    angle: lifted ? 0 : fn.angle,
                    scale: hot ? 1.08 : (lifted ? 1.045 : 1),
                    alpha: 1, flip: 1,
                    lift: hot ? 2 : (lifted ? 1 : 0))
    }

    /// 发牌：从猫那边一张张飞下来，途中由牌背翻成牌面
    private func deal() {
        let origin = NSPoint(x: bounds.midX, y: bounds.maxY + 26)
        to = cards.indices.map { target($0, lifted: false, hot: false) }
        from = to.map { p in
            Pose(rect: NSRect(x: origin.x - p.rect.width / 2, y: origin.y - p.rect.height / 2,
                              width: p.rect.width, height: p.rect.height),
                 angle: p.angle * 3 + (p.rect.midX < bounds.midX ? 0.35 : -0.35),
                 scale: 0.6, alpha: 0, flip: 0, lift: 0)
        }
        delays = cards.indices.map { Double($0) * 0.05 }
        poses = from
        tweenDur = 0.46
        floatEpoch = Date()
        startTween()
    }

    private func updateLift() {
        guard !cards.isEmpty else { return }
        let focus = highlight ?? hover
        for (i, c) in cards.enumerated() {
            c.lifted = (i == focus)
            c.hot = (i == highlight)
        }
        to = cards.indices.map { target($0, lifted: $0 == focus, hot: $0 == highlight) }
        from = poses.count == cards.count ? poses : to
        delays = Array(repeating: 0, count: cards.count)
        tweenDur = 0.14
        startTween()
    }

    private func startTween() {
        tweenStart = Date()
        timer?.invalidate()
        floatTimer?.invalidate(); floatTimer = nil
        tick()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] tt in
            guard let self else { tt.invalidate(); return }
            if self.tick() {
                tt.invalidate(); self.timer = nil
                self.startFloat()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 落桌之后持续浮动（30 帧足够，牌桌不可见就停）
    private func startFloat() {
        guard floatTimer == nil, poses.count == cards.count else { return }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] tt in
            guard let self else { tt.invalidate(); return }
            guard self.window?.isVisible == true, self.poses.count == self.cards.count else {
                tt.invalidate(); self.floatTimer = nil
                return
            }
            self.floatTime = Date().timeIntervalSince(self.floatEpoch)
            for i in self.cards.indices { self.apply(i) }
        }
        RunLoop.main.add(t, forMode: .common)
        floatTimer = t
    }

    @discardableResult
    private func tick() -> Bool {
        guard poses.count == cards.count else { return true }
        let now = Date().timeIntervalSince(tweenStart)
        floatTime = Date().timeIntervalSince(floatEpoch)
        var done = true
        for i in cards.indices {
            let t = max(0, min(1, (now - delays[i]) / tweenDur))
            if t < 1 { done = false }
            let e = 1 - pow(1 - t, 3)
            // 翻面：发牌途中段完成
            let ft = max(0, min(1, (t - 0.2) / 0.65))
            let fe = ft * ft * (3 - 2 * ft)
            let a = from[i], b = to[i]
            poses[i] = Pose(
                rect: NSRect(x: a.rect.minX + (b.rect.minX - a.rect.minX) * e,
                             y: a.rect.minY + (b.rect.minY - a.rect.minY) * e,
                             width: a.rect.width + (b.rect.width - a.rect.width) * e,
                             height: a.rect.height + (b.rect.height - a.rect.height) * e),
                angle: a.angle + (b.angle - a.angle) * e,
                scale: a.scale + (b.scale - a.scale) * e,
                alpha: a.alpha + (b.alpha - a.alpha) * e,
                flip: a.flip + (b.flip - a.flip) * fe,
                lift: a.lift + (b.lift - a.lift) * e)
            apply(i)
        }
        return done
    }

    private func apply(_ i: Int) {
        let p = poses[i], c = cards[i]
        let m = FDCardView.margin
        c.frame = p.rect.insetBy(dx: -m, dy: -m)

        // 浮动：上下浮动 + 轻微摇摆 + 三维倾斜（悬停时收敛，保证字看得清）
        let t = floatTime
        let ph = Double(i) * 0.83
        let lift = min(max(p.lift, 0), 2)
        let amp = 3.0 + 1.5 * lift
        let bob = CGFloat(sin(t * 2 * .pi / 3.4 + ph)) * amp
        let wob = CGFloat(sin(t * 2 * .pi / 4.7 + ph * 1.7)) * 0.013
        let k = 1 - 0.6 * min(lift, 1)
        let ry = CGFloat(sin(t * 2 * .pi / 5.3 + ph * 2.3)) * 0.20 * k
        let rx = CGFloat(cos(t * 2 * .pi / 4.1 + ph)) * 0.12 * k
        let flipX = max(abs(cos(Double(p.flip) * Double.pi)), 0.03)

        var m3 = CATransform3DIdentity
        m3.m34 = -1 / 320
        m3 = CATransform3DTranslate(m3, 0, bob, 0)
        m3 = CATransform3DRotate(m3, p.angle + wob, 0, 0, 1)
        m3 = CATransform3DRotate(m3, rx, 1, 0, 0)
        m3 = CATransform3DRotate(m3, ry, 0, 1, 0)
        m3 = CATransform3DScale(m3, p.scale * flipX, p.scale, 1)
        c.layer?.transform = m3
        c.alphaValue = p.alpha
        let up = p.flip >= 0.5
        if c.faceUp != up { c.faceUp = up }

        // 落在桌布上的影子：不跟着牌上下浮动；牌离得越高，影子越远、越淡
        if i < shadows.count {
            let rest = baseFrame(i).minY + fan(i).dy
            let hh = min(max(0, 5 + (p.rect.minY - rest) + bob), 60)
            let shrink = 0.95 + hh * 0.003
            let s = shadows[i]
            s.position = CGPoint(x: p.rect.midX, y: p.rect.midY - 4 - hh * 0.55)
            s.transform = CATransform3DMakeAffineTransform(
                CGAffineTransform(rotationAngle: p.angle)
                    .scaledBy(x: p.scale * flipX * shrink, y: p.scale * shrink * 0.93))
            s.opacity = Float(p.alpha * max(0.2, 0.75 - hh * 0.009))
        }
    }

    // MARK: 画牌桌

    override func draw(_ dirtyRect: NSRect) {
        let key = "\(Int(bounds.width))x\(Int(bounds.height))|\(stageTitle)"
        if tableCache == nil || key != tableCacheKey {
            tableCache = FDTarot.tableImage(size: bounds.size, title: stageTitle,
                                            hint: "点一张牌，或把文件拖到牌上")
            tableCacheKey = key
        }
        tableCache?.draw(in: bounds)
    }

    private func index(at p: NSPoint) -> Int? {
        for i in cards.indices where baseFrame(i).contains(p) { return i }
        return nil
    }

    // MARK: 悬停

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let ta = NSTrackingArea(rect: .zero,
                                options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                owner: self, userInfo: nil)
        addTrackingArea(ta)
        tracking = ta
    }

    override func mouseMoved(with event: NSEvent) {
        let i = index(at: convert(event.locationInWindow, from: nil))
        if i != hover { hover = i; updateLift() }
    }

    override func mouseExited(with event: NSEvent) {
        if hover != nil { hover = nil; updateLift() }
    }

    // MARK: 拖放

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let i = index(at: convert(sender.draggingLocation, from: nil))
        if i != highlight { highlight = i }
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        highlight = nil
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { highlight = nil }
        guard let urls = sender.draggingPasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return false }
        let idx = index(at: convert(sender.draggingLocation, from: nil)) ?? 0
        guard idx < slots.count else { return false }
        onDropPick?(urls, idx)
        return true
    }
    override func mouseUp(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)) { onPick?(i) }
    }
}

// MARK: - 思考过程面板

final class FDThoughtPanel {
    private var panel: NSPanel?
    private var text: NSTextView?
    private var pending: [String] = []
    private var timer: Timer?
    private var hideWork: DispatchWorkItem?

    static let w: CGFloat = 430
    static let maxH: CGFloat = 330

    func build() {
        guard panel == nil else { return }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: FDThoughtPanel.w, height: 120),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let host = NSView(frame: NSRect(x: 0, y: 0, width: FDThoughtPanel.w, height: 120))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(srgbRed: 0.07, green: 0.08, blue: 0.10, alpha: 0.96).cgColor
        host.layer?.cornerRadius = 12
        host.layer?.borderWidth = 1
        host.layer?.borderColor = NSColor(white: 1, alpha: 0.08).cgColor

        let tv = NSTextView(frame: NSRect(x: 14, y: 12, width: FDThoughtPanel.w - 28, height: 96))
        tv.isEditable = false
        tv.drawsBackground = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        tv.textColor = NSColor(srgbRed: 0.82, green: 0.85, blue: 0.90, alpha: 1)
        tv.textContainerInset = .zero
        host.addSubview(tv)
        p.contentView = host
        panel = p
        text = tv
    }

    func position(beside anchor: NSRect) {
        guard let panel else { return }
        var x = anchor.minX - FDThoughtPanel.w - 12
        var y = anchor.midY - panel.frame.height / 2
        if let sc = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) {
            let vf = sc.visibleFrame
            if x < vf.minX + 8 { x = anchor.maxX + 12 }
            y = min(max(y, vf.minY + 8), vf.maxY - panel.frame.height - 8)
        }
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func reset(lines: [String], beside anchor: NSRect) {
        build()
        hideWork?.cancel()
        timer?.invalidate()
        pending = lines
        text?.string = ""
        resize()
        position(beside: anchor)
        panel?.orderFrontRegardless()
        panel?.alphaValue = 1
        startTicker()
    }

    /// 后到的内容（比如正文读完）也排队，不要插到前面
    func enqueue(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        hideWork?.cancel()
        pending.append(contentsOf: lines)
        if timer == nil || !(timer?.isValid ?? false) { startTicker() }
    }

    private func startTicker() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.16, repeats: true) { [weak self] tt in
            guard let self else { tt.invalidate(); return }
            guard !self.pending.isEmpty else { tt.invalidate(); self.scheduleHide(); return }
            self.append(self.pending.removeFirst())
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func append(_ line: String) {
        guard let tv = text, let store = tv.textStorage else { return }
        let attr = NSAttributedString(string: line + "\n", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: line.hasPrefix("✓") ? NSColor.systemGreen
                             : (line.hasPrefix("→") ? NSColor.systemTeal : NSColor(srgbRed: 0.82, green: 0.85, blue: 0.90, alpha: 1))
        ])
        store.append(attr)
        tv.scrollToEndOfDocument(nil)
        resize()
        if var f = panel?.frame {
            f.size.height = measuredHeight()
            panel?.setFrame(f, display: true)
        }
    }

    private func measuredHeight() -> CGFloat {
        guard let tv = text else { return 120 }
        let n = max(1, tv.string.components(separatedBy: "\n").count - 1)
        return min(max(CGFloat(n) * 16.5 + 26, 90), FDThoughtPanel.maxH)
    }

    private func resize() {
        let h = measuredHeight()
        if let tv = text {
            tv.frame.size = NSSize(width: FDThoughtPanel.w - 28, height: max(40, h - 24))
        }
        guard let p = panel, abs(p.frame.height - h) > 0.5 else { return }
        var f = p.frame
        f.origin.y += f.height - h
        f.size.height = h
        p.setFrame(f, display: true)
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.fadeOut() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.0, execute: w)
    }

    private func fadeOut() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.45
            panel?.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.panel?.orderOut(nil)
        })
    }

    func snapshot(to path: String) {
        guard let v = panel?.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
            FD.log("思考快照 → \(path)")
        }
    }

    func cancel() {
        timer?.invalidate(); timer = nil
        pending = []
        hideWork?.cancel()
        panel?.orderOut(nil)
    }
}

// MARK: - 控制器

final class FDController {
    static let shared = FDController()

    private var panel: NSPanel?
    private var slotView: FDSlotView?
    private var pending: [URL] = []
    private var hideAt: Date?
    /// 豆包（办公模式）· 2026-12-11：归宿没把握、牌摆出来等用户补充；此时松手后的自动收牌要停住
    private var awaitingChoice = false
    private var awaitingAt: Date?
    private var lastKey = ""
    private var lastPresent = Date.distantPast
    private var lastTraceKey = ""
    private var dragged: [URL] = []
    private var lastVerdict: FDLLM.Verdict?
    private var lastPlanLabel: String = ""
    let thought = FDThoughtPanel()

    /// 豆包（办公模式）· 2026-12-10：开放标签层。每个文件一个打标签过程，归档后才落盘
    private var tagJobs: [String: FDTagJob] = [:]
    /// 只给 `--tag-e2e` 查进度用
    var debugJobs: [String: FDTagJob] { tagJobs }
    private var llmBudget = 0
    private let tagLLMQueue = DispatchQueue(label: "fd.tags.llm", qos: .utility)

    /// KuroCat 提供的两个能力，直接沿用
    var toast: ((String) -> Void)?
    /// 拖放后确保猫还看得见（防止某些状态下被隐藏）
    var ensureCatVisible: (() -> Void)?
    var catFrame: (() -> NSRect)?
    var revealCat: (() -> Void)?
    private var pressWatch: Timer?
    var anchorProvider: (() -> NSRect)?

    // MARK: 面板

    private enum Stage { case category, detail(String) }
    private var stage: Stage = .category
    private var lastFileName: String?
    private var lastContent: String?

    func present(for fileName: String?, pending urls: [URL] = []) {
        let key = (fileName ?? "") + "|" + urls.map { $0.lastPathComponent }.joined()
        // draggingUpdated 每秒会调几十次，同一个文件不重复摆面板
        if key == lastKey, let p = panel, p.isVisible,
           Date().timeIntervalSince(lastPresent) < 20 { return }
        lastKey = key
        lastPresent = Date()
        pending = urls

        if panel == nil { buildPanel() }
        guard let panel, let view = slotView else { return }
        lastFileName = fileName
        let changed = applyStage(to: view)
        placePanel()
        view.layout(animated: changed)
        panel.orderFrontRegardless()
        hideAt = Date().addingTimeInterval(25)
        FD.log("展示卡牌：\(view.slots.joined(separator: ", "))")
    }

    func dismiss() {
        panel?.orderOut(nil)
        pending = []
        dragged = []
        hideAt = nil
        lastKey = ""
        stage = .category
        awaitingChoice = false
        awaitingAt = nil
    }

    /// 豆包（办公模式）· 2026-12-11：右键牌桌 = 先不归了
    func cancelChoice() {
        guard awaitingChoice else { return }
        dismiss()
        toast?("先不归了，文件还在原处")
        FD.log("用户取消归位询问")
    }

    private func buildPanel() {
        let size = FDSlotView.panelSize(for: FDLayout.categories.count)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.acceptsMouseMovedEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = FDSlotView(frame: NSRect(origin: .zero, size: size))
        v.wantsLayer = true
        v.registerForDraggedTypes([.fileURL])
        v.onPick = { [weak self] i in self?.pick(i) }
        v.onDropPick = { [weak self] urls, i in
            self?.dragged = urls
            self?.pick(i)
        }
        v.onCancel = { [weak self] in self?.cancelChoice() }
        p.contentView = v
        panel = p
        slotView = v
    }

    /// 按当前阶段摆牌。返回 true = 牌换了（要重新发牌）。
    @discardableResult
    private func applyStage(to v: FDSlotView) -> Bool {
        let name = lastFileName ?? ""
        let matched = FDMatcher.shared.decide(name, content: lastContent).client
        let plan = FDOrganize.plan(fileName: name, content: lastContent, clientMatched: matched)
        // AI 有结论且类别合法就以它为准
        let ai = lastVerdict.flatMap { FDLayout.dir(for: $0.category) != nil ? $0 : nil }
        let planCat = ai?.category ?? plan.category
        let planSub = ai.map { $0.target } ?? plan.sub

        var slots: [String] = []
        var titles: [String] = []
        var caps: [String] = []
        var rec: Int?
        var title = ""
        switch stage {
        case .category:
            slots = FDLayout.categories.map { $0.name }
            titles = slots
            caps = FDLayout.categories.map { $0.dir.lastPathComponent }
            rec = slots.firstIndex(of: planCat)
            if let r = rec, !planSub.isEmpty {
                caps[r] = "→ " + FD.display((planSub as NSString).pathComponents.first ?? planSub)
            }
            title = "这一步：放哪一类"
        case .detail(let cat):
            slots = FDOrganize.subCandidates(category: cat, fileName: lastFileName, content: lastContent)
            if cat == "客户资料" {
                let dt = FDOrganize.docType(name, content: lastContent)
                titles = slots.map { FD.display($0) }
                caps = slots.map { _ in "→ \(dt)" }
                let best = planCat == cat ? ((planSub as NSString).pathComponents.first ?? planSub) : nil
                rec = best.flatMap { slots.firstIndex(of: $0) } ?? (slots.isEmpty ? nil : 0)
            } else {
                titles = slots
                rec = slots.isEmpty ? nil : 0
            }
            title = "\(cat) · 再选一层"
        }
        return v.configure(slots: slots, titles: titles, captions: caps,
                           recommended: rec, stageTitle: title)
    }

    /// 牌桌摆在猫正下方，放不下就翻到猫上面
    private func placePanel() {
        guard let panel, let view = slotView else { return }
        let size = FDSlotView.panelSize(for: view.slots.count)
        let anchor = anchorProvider?() ?? NSRect(x: 400, y: 400, width: 200, height: 200)
        var x = anchor.midX - size.width / 2
        var y = anchor.minY - size.height - 12
        if let sc = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) {
            let vf = sc.visibleFrame
            if y < vf.minY + 8 { y = anchor.maxY + 12 }
            x = min(max(x, vf.minX + 8), vf.maxX - size.width - 8)
            y = min(y, vf.maxY - size.height - 8)
        }
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    private func showStage() {
        guard let v = slotView else { return }
        let changed = applyStage(to: v)
        placePanel()
        v.layout(animated: changed)
    }

    /// 自检截图：把牌摆出来（不碰真实文件）。stage 0 = 类别，1 = 客户那一层
    // 豆包（办公模式）· 2026-12-11：wait 用来截发牌途中的画面（默认 0.4 秒 / 动画 1 秒）
    func debugCards(to path: String, stage want: Int, hover: Int? = nil,
                    drag: Int? = nil, animated: Bool = false, wait: TimeInterval? = nil) {
        if panel == nil { buildPanel() }
        guard let view = slotView, let panel else { return }
        lastFileName = "SC139_低温起振失败分析.pdf"
        stage = want == 1 ? .detail("客户资料") : .category
        let changed = applyStage(to: view)
        placePanel()
        view.layout(animated: changed)
        if !animated { view.finishAnimations() }
        if let h = hover {
            view.setHover(h)
            if !animated { view.finishAnimations() }
        }
        if let d = drag {
            view.highlight = d
            if !animated { view.finishAnimations() }
        }
        panel.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(wait ?? (animated ? 1.0 : 0.4)))
        snapshotSlots(to: path)
        print("卡牌：\(view.slots.count) 张")
    }

    /// 点一张牌
    func pick(_ i: Int) {
        guard let v = slotView, i < v.slots.count else { return }
        let name = v.slots[i]
        switch stage {
        case .category:
            stage = .detail(name)
            showStage()
            FD.log("选了类别 \(name)")
        case .detail(let cat):
            guard let base = FDLayout.dir(for: cat) else { return }
            // 客户资料再往下按文档类型归纳一层
            let dir = cat == "客户资料"
                ? base.appendingPathComponent(name)
                      .appendingPathComponent(FDOrganize.docType(lastFileName ?? "", content: lastContent))
                : base.appendingPathComponent(name)
            let urls = dragged.isEmpty ? pending : dragged
            guard !urls.isEmpty else { return }
            if let f = urls.first(where: { !FD.isSkin($0) }) {
                FDLearn.record(fileName: FDTags.plainName(f.lastPathComponent),
                               suggested: lastVerdict.map { "\($0.category)/\($0.target)" } ?? lastPlanLabel,
                               chosen: "\(cat)/\(name)",
                               via: "manual")
            }
            dismiss()
            commit(urls, to: dir, label: "\(cat)/\(name)", source: "手动")
        }
    }

    func snapshotSlots(to path: String) {
        guard let v = panel?.contentView, v.bounds.width > 0, v.bounds.height > 0 else { return }
        v.wantsLayer = true
        // 连着图层的旋转 / 缩放一起画出来（cacheDisplay 画不出变换）
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(v.bounds.width * scale),
                                         pixelsHigh: Int(v.bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        cg.scaleBy(x: scale, y: scale)
        v.layer?.render(in: cg)
        NSGraphicsContext.restoreGraphicsState()
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
            FD.log("卡牌快照 → \(path)")
        }
    }

    /// 落在猫身上：直接用 AI 给的完整方案
    func commitToTop(_ urls: [URL]) {
        let files = urls.filter { !FD.isSkin($0) }
        guard let first = files.first else { return }
        let content = lastContent
        let firstName = FDTags.plainName(first.lastPathComponent)
        let decision = FDMatcher.shared.decide(firstName, content: content)
        let matched = decision.client
        let plan = FDOrganize.plan(fileName: firstName, content: content,
                                   clientMatched: matched)
        var category = plan.category
        var sub = plan.sub

        // AI 有结论且类别合法，就以它为准
        let ai = lastVerdict.flatMap { v -> FDLLM.Verdict? in
            (FDLayout.dir(for: v.category) != nil && !v.target.isEmpty && v.confidence != "low") ? v : nil
        }
        if let v = ai {
            category = v.category
            sub = v.target
            if v.category == "客户资料" {
                sub = "\(v.target)/\(FDOrganize.docType(firstName, content: content))"
            }
        }
        guard let base = FDLayout.dir(for: category) else { return }

        // 豆包（办公模式）· 2026-12-11：归宿明不明确？不明确就摆牌让用户补充，不无脑存放。
        // 明确 = 学过 / 命中关键词 / 客户认得很准 / AI 很确定或与规则同向；「没匹配到客户」这种兜底一律算不明确。
        let explicit = plan.reason.hasPrefix("你以前这么归过")
            || plan.reason.hasPrefix("命中")
            || (plan.reason.hasPrefix("客户") && decision.confidence == "强")
        let clear: Bool
        if let v = ai {
            clear = v.confidence == "high" || v.category == plan.category
        } else {
            clear = explicit
        }
        guard clear else {
            askWhere(files, name: firstName, guess: "\(category)/\(sub)", reason: plan.reason)
            return
        }

        let dir = base.appendingPathComponent(sub)
        FDLearn.record(fileName: firstName,
                       suggested: lastPlanLabel.isEmpty ? plan.sub : lastPlanLabel,
                       chosen: "\(category)/\(sub)",
                       via: lastVerdict == nil ? "rule" : "llm")
        dismiss()
        commit(files, to: dir, label: "\(category)/\(sub)",
               source: lastVerdict == nil ? "规则" : "AI")
    }

    /// 归宿没把握：把牌摆出来，等用户点一张；两分钟没点就当没发生，文件留在原处
    private func askWhere(_ files: [URL], name: String, guess: String, reason: String) {
        stage = .category
        dragged = files
        awaitingChoice = true
        let stamp = Date()
        awaitingAt = stamp
        present(for: name, pending: files)
        thought.enqueue(["→ 没把握（\(reason)），先不归档，点一张牌告诉我放哪"])
        toast?("没把握 · 帮我选一下放哪（右键取消）")
        FD.log("归宿不明确，改为询问：\(name) → 候选 \(guess)｜\(reason)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            guard let self, self.awaitingChoice, self.awaitingAt == stamp else { return }
            self.dismiss()
            self.toast?("没选就先不归了，文件还在原处")
        }
    }

    func commit(_ urls: [URL], to dir: URL, label: String, source: String = "规则") {
        let files = urls.filter { !FD.isSkin($0) }
        guard !files.isEmpty else { return }
        FD.log("归档 \(files.count) 个 → \(dir.path)")
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = 0, dup = 0
            var err: String?
            var moved: [(URL, URL)] = []
            for u in files {
                switch FDArchiver.archive(u, into: dir,
                                          prefix: (label as NSString).lastPathComponent) {
                case .moved(let dest):
                    ok += 1
                    moved.append((u, dest))
                    FDArchiveLog.append(FDArchiveRecord(file: dest.lastPathComponent,
                                                        from: u.lastPathComponent, to: label,
                                                        fullPath: dest.path,
                                                        source: source,
                                                        confidence: "", time: Date()))
                case .duplicate: dup += 1
                case .failed(let m): err = m
                }
            }
            DispatchQueue.main.async {
                // 标签跟着归档后的文件走：本地候选立刻落，模型标签到了再补
                var firstDest: URL?
                for (u, dest) in moved {
                    let job = self.tagJobs[u.path] ?? self.ensureJob(u, isFirst: false)
                    job.dest = dest
                    self.applyTags(job)
                    if firstDest == nil { firstDest = job.dest ?? dest }      // 加标签可能把文件改了名
                }
                var msg = ""
                if ok > 0 {
                    msg = "已归档 \(ok) 个 → \(label)"
                    UserDefaults.standard.set(dir.path, forKey: "FD.lastDest")
                }
                if dup > 0 { msg += (msg.isEmpty ? "" : "，") + "\(dup) 个已存在" }
                if let e = err, ok == 0 {
                    msg = "归档失败：\(e)"
                    if e.contains("许可") || e.lowercased().contains("permission") {
                        msg = "没权限写目标文件夹，去系统设置给 KuroCat 完全磁盘访问权限"
                        FD.log("提示：归档被 TCC 拦，需要给 com.chanke.kurocat 完全磁盘访问权限")
                    }
                }
                self.ensureCatVisible?()
                self.toast?(msg.isEmpty ? "没有可归档的文件" : msg)
                FD.log(msg)
                if ok > 0 { self.traceResult("✓ 已移动 \(ok) 个进 \(label)") }
                if dup > 0 { self.traceResult("= \(dup) 个内容相同，没重复放") }
                if let e = err, ok == 0 { self.traceResult("✗ \(e)") }
                if let d = firstDest {
                    // 标题只留最后两级目录，太长会被截断
                    let short = label.split(separator: "/").suffix(2).joined(separator: "/")
                    FDTagPanel.shared.show(for: d, note: "已归档 → \(short)")
                }
            }
        }
    }

    // MARK: 标签（豆包（办公模式）· 2026-12-10）

    private func startTagJobs(_ files: [URL]) {
        for (i, f) in files.prefix(12).enumerated() { ensureJob(f, isFirst: i == 0) }
        trimJobs()
    }

    @discardableResult
    private func ensureJob(_ f: URL, isFirst: Bool) -> FDTagJob {
        if let j = tagJobs[f.path] { return j }
        let job = FDTagJob(src: f)
        tagJobs[f.path] = job
        let name = FDTags.plainName(f.lastPathComponent)
        let learned = FDTags.learned(FDTagger.nameTokens(name))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let text = FDText.extract(f)
            let client = FDMatcher.shared.decide(name, content: text).client
            let local = FDTagger.local(.init(fileName: name, content: text, client: client, learned: learned))
            DispatchQueue.main.async {
                guard let self, let job = self.tagJobs[f.path] else { return }
                job.content = text
                job.local = local
                self.applyTags(job)
                if isFirst {
                    self.traceResult("▸ 标签候选 " + (local.isEmpty ? "（没抽到）" : local.joined(separator: " · ")))
                }
                self.refineWithLLM(job)
            }
        }
        return job
    }

    /// 规则之外再问一次模型：可以自创标签。每次拖拽最多问 6 个文件，别一次拖一堆就把模型打满
    private func refineWithLLM(_ job: FDTagJob) {
        guard !job.llmTried else { return }
        job.llmTried = true
        guard llmBudget > 0, FDLLM.available else { return }
        llmBudget -= 1
        let name = FDTags.plainName(job.src.lastPathComponent)
        let content = job.content
        let local = job.local
        let vocab = FDTags.vocabTop(40)
        let user = FDTags.cached(job.dest ?? job.src).map { Array($0.user) } ?? []
        tagLLMQueue.async { [weak self] in
            let llm = FDLLM.tag(fileName: name, content: content, candidates: local,
                                 vocab: vocab, userTags: user)
            DispatchQueue.main.async {
                guard let self, let job = self.tagJobs[job.src.path] else { return }
                job.llmTags = llm ?? []
                job.llmDone = true
                self.applyTags(job)
                if let l = llm, !l.isEmpty {
                    self.traceResult("▸ AI 标签 " + l.joined(separator: " · "))
                }
            }
        }
    }

    /// 归档之后才落盘：本地候选 + 模型标签都并进标签库（被你删过的不加回）
    private func applyTags(_ job: FDTagJob) {
        guard var dest = job.dest else { return }
        let a = FDTags.addAuto(job.local, to: dest)
        dest = a.url
        if !a.added.isEmpty { FD.log("标签 \(dest.lastPathComponent)：\(a.added.joined(separator: " · "))") }
        let b = FDTags.addAuto(job.llmTags, to: dest)
        dest = b.url
        if !b.added.isEmpty { FD.log("标签 \(dest.lastPathComponent)：\(b.added.joined(separator: " · "))") }
        job.dest = dest
    }

    private func trimJobs() {
        guard tagJobs.count > 40 else { return }
        let done = tagJobs.filter { $0.value.dest != nil && ($0.value.llmDone || !$0.value.llmTried) }
            .keys.sorted()
        for k in done {
            tagJobs.removeValue(forKey: k)
            if tagJobs.count <= 24 { break }
        }
    }

    // MARK: 拖入钩子（由 CatCanvasView 调用）

    func draggingChanged(_ urls: [URL], physics: CatPhysics?) {
        let files = urls.filter { !FD.isSkin($0) }
        guard let first = files.first else { return }
        physics?.fdMouthHold = 1.0

        let key = files.map { $0.lastPathComponent }.joined(separator: "|")
        stage = .category
        lastContent = nil
        lastVerdict = nil
        dragged = files
        llmBudget = 6
        startTagJobs(files)
        present(for: FDTags.plainName(first.lastPathComponent))
        guard key != lastTraceKey else { return }
        lastTraceKey = key

        // 先按文件名给一版结论
        var e = FDMatcher.shared.explain(FDTags.plainName(first.lastPathComponent))
        if files.count > 1 {
            e.lines.insert("▸ 这次拖了 \(files.count) 个，按第一个判断", at: 1)
        }
        let anchor = panel?.frame ?? (NSScreen.main?.visibleFrame ?? .zero)
        let firstName = e.candidates.first?.0
        e.lines.append(firstName.map { "→ 先按文件名放进 \(FD.display($0))" } ?? "→ 文件名看不出，正在读正文")
        thought.reset(lines: e.lines, beside: anchor)
        ensureCatVisible?()

        // 后台读正文，读完再修正结论
        let name = FDTags.plainName(first.lastPathComponent)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let text = FDText.extract(first)
            guard let self, text.count > 20 else { return }
            let e2 = FDMatcher.shared.explain(name, content: text)
            DispatchQueue.main.async {
                guard self.lastTraceKey == key else { return }
                self.lastContent = text
                var add: [String] = ["▸ 扫了正文 \(text.count) 字"]
                if !e2.contentHits.isEmpty {
                    add.append("▸ 正文线索 \(e2.contentHits.prefix(3).joined(separator: " · "))")
                }
                if let newTop = e2.candidates.first?.0 {
                    if let old = firstName, old != newTop {
                        add.append("→ 正文改判 → \(FD.display(newTop))")
                    } else if firstName == nil {
                        add.append("→ 正文定案 → \(FD.display(newTop))")
                    } else {
                        add.append("→ 正文确认 \(FD.display(newTop))")
                    }
                }
                let matched = FDMatcher.shared.decide(name, content: text).client
                let plan = FDOrganize.plan(fileName: name, content: text, clientMatched: matched)
                self.lastPlanLabel = "\(plan.category)/\(plan.sub)"
                add.append("→ 规则方案：\(plan.category)/\(plan.sub)（\(plan.reason)）")
                self.thought.enqueue(add)

                // 只在规则没把握、且本地模型可用时问第二次
                let conf = FDMatcher.shared.decide(name, content: text).confidence
                guard conf != "强", FDLLM.available else {
                    self.thought.enqueue(["▸ AI 复核：\(conf == "强" ? "规则已很确定，不需要" : "本地没有可用模型，跳过")"])
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    let clients = FDMatcher.shared.slots(for: name, content: text)
                    let allowed = Array(Set(FDLayout.categories.flatMap {
                        FDOrganize.allowedTargets(category: $0.name)
                    }))
                    let v = FDLLM.classify(fileName: name, content: text,
                                           clients: clients, allowed: allowed,
                                           hint: "\(plan.category)/\(plan.sub)")
                    DispatchQueue.main.async {
                        guard let v else {
                            self.thought.enqueue(["▸ AI 复核：调用失败，按规则走"])
                            return
                        }
                        self.lastVerdict = v
                        FD.log("AI \(name) | 规则 \(plan.category)/\(plan.sub) | AI \(v.category)/\(v.target) [\(v.confidence)]")
                        var line = "▸ AI 复核：\(v.category)"
                        if !v.target.isEmpty { line += "/\(v.target)" }
                        line += "（\(v.confidence)）"
                        if !v.reason.isEmpty { line += " · \(v.reason)" }
                        var out = [line]
                        let aiLabel = v.category + (v.target.isEmpty ? "" : "/\(v.target)")
                        if aiLabel != "\(plan.category)/\(plan.sub)" {
                            out.append("→ AI 与规则不一致，松手时按 AI 走")
                        } else {
                            out.append("→ AI 与规则一致")
                        }
                        self.thought.enqueue(out)
                    }
                }
                self.showStage()   // 按当前阶段重摆，别把类别牌冲掉
            }
        }
    }

    /// 归档后在思考面板末尾补结果
    func traceResult(_ line: String) {
        thought.enqueue([line])
    }

    func draggingEnded(physics: CatPhysics?) {
        physics?.fdMouthHold = 0
        lastTraceKey = ""
        ensureCatVisible?()
        let stamp = lastPresent
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            // 豆包（办公模式）· 2026-12-11：正在等用户补充归宿时不收牌；期间又摆了新牌也不收
            guard let self, !self.awaitingChoice, self.lastPresent == stamp else { return }
            self.dismiss()
        }
    }

    // MARK: 拖拽靠近时强制现身

    func startPressWatch() {
        pressWatch?.invalidate()
        let t = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            guard let self else { return }
            // 只要有鼠标键按着（很可能正在拖东西），且靠近猫，就把猫亮出来
            guard NSEvent.pressedMouseButtons != 0 else { return }
            guard let f = self.catFrame?() else { return }
            let m = NSEvent.mouseLocation
            if f.insetBy(dx: -220, dy: -220).contains(m) { self.revealCat?() }
        }
        RunLoop.main.add(t, forMode: .common)
        pressWatch = t
    }

    // MARK: 剪贴板里的文件（⌥⌘V，交给 FDHotkeys 统一注册）

    func pasteFromClipboard() {
        let urls = FDClipboard.read()
        guard !urls.isEmpty else {
            toast?("剪贴板里没有文件")
            return
        }
        anchorProvider?()
        llmBudget = 6
        present(for: FDTags.plainName(urls[0].lastPathComponent), pending: urls)
        toast?("已读取 \(urls.count) 个文件，点一张牌")
    }
}
