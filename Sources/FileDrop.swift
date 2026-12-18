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
    /// 客户项目根目录。豆包（办公模式）· 2026-12-14：跟着归档根走（自检用 `FILEDROP_LAYOUT_ROOT` 换根）
    static var clientRoot: URL { FDLayout.root.appendingPathComponent("客户项目") }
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

    /// 状态文件：默认在 ~/.filedrop；`FILEDROP_STATE` 只给命令行测试用，指向临时目录，不动真实数据
    static func stateFile(_ name: String) -> URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_STATE"], !p.isEmpty {
            return URL(fileURLWithPath: p).appendingPathComponent(name)
        }
        return state.appendingPathComponent(name)
    }

    static let skipDirs: Set<String> = ["9-本地文件", "C", "高 频"]

    /// 别名表来自 `~/.filedrop/alias.json`（{ "型号或代号": "客户目录名" }），`FILEDROP_ALIAS_FILE` 可覆盖（自检用）。
    /// 仓库里不放真实客户名，开源版默认为空。
    /// 豆包（办公模式）· 2026-12-11：改成带锁缓存，归位页「加进别名表」写回后立刻生效。
    static var alias: [String: String] {
        aliasLock.lock(); defer { aliasLock.unlock() }
        if let c = aliasCache { return c }
        let m = loadAlias()
        aliasCache = m
        return m
    }
    private static let aliasLock = NSLock()
    private static var aliasCache: [String: String]?

    private static var aliasFile: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_ALIAS_FILE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/alias.json")
    }

    private static func loadAlias() -> [String: String] {
        guard let d = try? Data(contentsOf: aliasFile),
              let m = try? JSONSerialization.jsonObject(with: d) as? [String: String] else { return [:] }
        return m
    }

    /// 往别名表里加一条（代号 → 客户目录名）并写回 alias.json；已有了就不加。成功返回 true。
    @discardableResult
    static func addAlias(_ token: String, _ client: String) -> Bool {
        let k = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let v = client.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !v.isEmpty else { return false }
        aliasLock.lock(); defer { aliasLock.unlock() }
        var m = aliasCache ?? loadAlias()
        guard m[k] == nil else { return false }
        m[k] = v
        let sorted = m.keys.sorted().reduce(into: [String: String]()) { $0[$1] = m[$1] }
        guard let d = try? JSONSerialization.data(withJSONObject: sorted, options: [.prettyPrinted, .sortedKeys]) else { return false }
        do {
            try FileManager.default.createDirectory(at: aliasFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: aliasFile, options: .atomic)
        } catch {
            FD.log("写别名表失败：\(error.localizedDescription)")
            return false
        }
        aliasCache = m
        FD.log("别名表 +\(k) → \(v)")
        return true
    }

    /// 自检用：丢掉缓存，下次读文件
    static func resetAliasCacheForTest() {
        aliasLock.lock(); defer { aliasLock.unlock() }
        aliasCache = nil
    }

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
    /// 文件夹抽不出正文：把里面装的文件名当线索（最多 60 个）
    static func folderOutline(_ url: URL, maxNames: Int = 60) -> String {
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return "" }
        var out: [String] = []
        for case let u as URL in en {
            out.append(u.lastPathComponent)
            if out.count >= maxNames { break }
        }
        return out.joined(separator: "\n")
    }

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
        // 豆包（办公模式）· 2026-12-14：`FILEDROP_INDEX_FILE` 只给命令行自检用，不动真实索引
        if let p = ProcessInfo.processInfo.environment["FILEDROP_INDEX_FILE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FileManager.default.homeDirectoryForCurrentUser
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
        var d: [String: Int] = [:]
        for bag in c.values { for t in bag { d[t, default: 0] += 1 } }
        stateLock.lock()
        corpus = c
        df = d
        builtAt = Date().addingTimeInterval(-5000)   // 标记为旧，稍后仍会后台刷新
        stateLock.unlock()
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
                self.stateLock.lock()
                self.corpus = c
                self.df = d
                self.builtAt = Date()
                self.stateLock.unlock()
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

    // MARK: 索引快照（豆包（办公模式）· 2026-12-11）
    // 飞书线索在后台线程里给证据打分，用快照就不和主线程重建索引抢同一份数据。

    struct Snapshot {
        var corpus: [String: Set<String>] = [:]
        var df: [String: Int] = [:]
    }

    private let stateLock = NSLock()

    func snapshot() -> Snapshot {
        stateLock.lock(); defer { stateLock.unlock() }
        return Snapshot(corpus: corpus, df: df)
    }

    static func idf(_ t: String, in s: Snapshot) -> Double {
        let n = Double(max(s.corpus.count, 1))
        return log((n + 1) / (Double(s.df[t] ?? 0) + 1)) + 0.2
    }

    static func weight(_ t: String, in s: Snapshot) -> Double {
        let p = #"^[a-z]{2,4}\d{2,4}$|^\d{2,4}[a-z]{2,4}$"#
        return t.range(of: p, options: .regularExpression) != nil ? idf(t, in: s) * 3.0 : idf(t, in: s)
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
        // 豆包（办公模式）· 2026-12-18：日记是我们自己写进知识库的，别让监视目录把它当成新归档事件
        FDWatchFolder.shared.noteSelfMutation(FD.inbox)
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

// MARK: 归类推演导图（塔罗牌桌）

/// 导图上的一个节点
struct FDMapNode {
    enum Kind { case root, category, sub, doc, all }
    var kind: Kind
    /// 唯一路径：类别名 / 类别/二级 / 类别/客户/文档类型；根牌为空
    var key: String
    var title: String
    var caption: String
    var tint: NSColor
    var recommended: Bool
    var parent: Int?
    /// 豆包（办公模式）· 2026-12-11：多文件时，这张文件牌是批次里的第几个；徽记画什么（？待定 / ✓按推荐 / ✎手动）
    var fileIndex: Int?
    var emblem: String?
}

/// 一张完整的导图：节点、分列、连线、当前高亮路线、底部两行说明
struct FDMapModel {
    var nodes: [FDMapNode] = []
    var columns: [[Int]] = []
    var edges: [(Int, Int)] = []
    var route: [Int] = []
    var routeText = ""
    var reasonText = ""
    /// 豆包（办公模式）· 2026-12-11：一次拖了多个：左侧是一列文件牌，逐个定归宿
    var multi = false
    /// 正看的那个文件牌
    var focusRoot: Int?
    /// 批次里还有几个没定归宿
    var pending = 0
}

/// 猫下面的牌桌：把「文件 → 类别 → 二级 → 文档类型」的推演画成一张思维导图。
/// 拖动中可以顺着导图回到上游改走别的路线：拖到 / 点到哪张牌，就从那张牌继续往下。
final class FDMapView: NSView {
    var model = FDMapModel() { didSet { relayout() } }
    private(set) var hover: Int?
    var hot: Int? { didSet { needsDisplay = true } }
    var onHover: ((Int?, Bool) -> Void)?
    /// 豆包（办公模式）· 2026-12-11：第二个参数 = 按着 ⌥（剩下的都放这儿）
    var onPick: ((Int, Bool) -> Void)?
    var onDropPick: (([URL], Int) -> Void)?
    /// 多文件时滚轮翻页
    var onScroll: ((CGFloat) -> Void)?
    /// 豆包（办公模式）· 2026-12-11：右键整张牌桌 = 取消
    var onCancel: (() -> Void)?

    static let nodeW: CGFloat = 124
    static let nodeH: CGFloat = 30
    static let rowGap: CGFloat = 7
    static let rootW: CGFloat = 92
    static let rootH: CGFloat = 150
    /// 豆包（办公模式）· 2026-12-11：多文件时左侧文件牌更宽，一次看 6 张
    static let rootWMulti: CGFloat = 172
    static let rootRows = 6
    static let colGap: CGFloat = 46
    static let padX: CGFloat = 26
    static let headerH: CGFloat = 38
    static let bottomH: CGFloat = 42
    static let liftRoom: CGFloat = 6
    static let maxRows = 8
    /// 拖入时牌抬起来的高度
    static let lift: CGFloat = 4

    /// 牌桌大小固定：四列（文件 / 类别 / 二级 / 文档类型），拖动途中换了类别也不会跳
    static func panelSize(multi: Bool = false) -> NSSize {
        let rowsH = nodeH * CGFloat(maxRows) + rowGap * CGFloat(maxRows - 1)
        let contentH = max(rowsH, rootH)
        return NSSize(width: padX * 2 + (multi ? rootWMulti : rootW) + nodeW * 3 + colGap * 3,
                      height: headerH + liftRoom + contentH + bottomH)
    }

    private var frames: [NSRect] = []
    /// 每张牌此刻实际占的位置（按指针远近放大 / 缩小之后）：画图和命中都用它
    private var live: [NSRect] = []
    private var scales: [CGFloat] = []
    /// 水滴中心（指针被附近节点的中心吸过去之后的位置）；指针不在牌桌上时为空
    private var lens: NSPoint?
    private var tracking: NSTrackingArea?
    private var pointerInside = false
    private var lastPoint: NSPoint?
    private var tableCache: NSImage?
    private var tableCacheKey = ""
    private var relaying = false

    /// 水滴的半径：离水滴中心这么远的牌完全不受影响
    static let reach: CGFloat = 50
    /// 聚焦的那张牌放大到 1.5 倍
    static let grow: CGFloat = 0.5
    /// 远离水滴的牌缩小到 0.8 倍
    static let shrink: CGFloat = 0.2
    /// 根牌本来就大：只放大一点、缩小一点
    static let rootGrow: CGFloat = 0.12
    static let rootShrink: CGFloat = 0.1
    /// 水滴吸附到聚焦节点中心的范围：指针离最近的牌越远，吸得越松
    static let snap: CGFloat = 40
    /// 指针落在牌与牌之间时，算「附近节点」用的权重宽度上限（压在某张牌上时会收得很紧）
    static let drop: CGFloat = 24

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { onCancel?() }

    // MARK: 摆位

    func relayout() {
        let rowsH = Self.nodeH * CGFloat(Self.maxRows) + Self.rowGap * CGFloat(Self.maxRows - 1)
        let contentH = max(rowsH, Self.rootH)
        // 单个文件：左侧是一张竖牌；多个文件：左侧是一列横放的文件牌
        let rootW = model.multi ? Self.rootWMulti : Self.rootW
        frames = Array(repeating: .zero, count: model.nodes.count)
        for (c, col) in model.columns.enumerated() {
            let n = col.count
            guard n > 0 else { continue }
            let tall = c == 0 && !model.multi
            let h = tall ? Self.rootH : Self.nodeH
            let total = CGFloat(n) * h + CGFloat(n - 1) * Self.rowGap
            let top = Self.bottomH + (contentH + total) / 2
            let x = c == 0 ? Self.padX
                : Self.padX + rootW + Self.colGap + CGFloat(c - 1) * (Self.nodeW + Self.colGap)
            for (i, idx) in col.enumerated() where idx < frames.count {
                let y = top - h - CGFloat(i) * (h + Self.rowGap)
                frames[idx] = NSRect(x: x.rounded(), y: y.rounded(),
                                     width: c == 0 ? rootW : Self.nodeW,
                                     height: h)
            }
        }
        updateLive()
        // 牌换了之后，鼠标底下那张可能已经不是同一张：重算一次，换了就通知外面
        if !relaying, pointerInside, let p = lastPoint {
            let h = index(at: p)
            if h != hover {
                relaying = true
                hover = h
                onHover?(h, true)
                relaying = false
            }
        }
        needsDisplay = true
    }

    /// 指针到一张牌的距离（在牌上就是 0）
    private static func distance(from p: NSPoint, to r: NSRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// 水滴滑过牌桌：指针附近像有一滴水，聚焦的那张牌被吸到水滴正中并放大，
    /// 旁边的牌跟着鼓一点，远离水滴的牌缩小；指针一挪，水滴平滑地滑到下一张牌。
    /// 全部按指针位置直接算出来，不加定时器动画。放大的牌把同一列上下的牌挤开，不盖住旁边的字。
    private func updateLive() {
        let n = frames.count
        guard n == model.nodes.count else {
            live = frames
            scales = Array(repeating: 1, count: n)
            lens = nil
            return
        }
        var sc = [CGFloat](repeating: 1, count: n)
        var q: NSPoint?
        if pointerInside, let p = lastPoint {
            // 水滴中心：指针压在某张牌上时，吸到那张牌的正中（聚焦的牌尽量居中）；
            // 指针落在牌与牌之间时，平滑地滑到两边的中间；离所有牌都远时，跟着指针走
            var near = CGFloat.greatestFiniteMagnitude
            for i in 0..<n { near = min(near, Self.distance(from: p, to: frames[i])) }
            let tau = 2 + Self.drop * min(1, near / Self.rowGap)   // 压得越实，吸得越紧
            var sum = 0.0, sx = 0.0, sy = 0.0
            for i in 0..<n {
                let d = Self.distance(from: p, to: frames[i])
                let a = exp(-(d / tau) * (d / tau))
                sum += a
                sx += a * frames[i].midX
                sy += a * frames[i].midY
            }
            let pull = exp(-(near / Self.snap) * (near / Self.snap))
            let c = sum > 1e-9 ? NSPoint(x: sx / sum, y: sy / sum) : p
            let center = NSPoint(x: p.x + pull * (c.x - p.x), y: p.y + pull * (c.y - p.y))
            q = center
            for i in 0..<n {
                let u = Self.distance(from: center, to: frames[i]) / Self.reach
                let w = u < 1 ? (1 - u * u) * (1 - u * u) : 0     // 钟形：正中 1，边缘平滑归零
                sc[i] = model.nodes[i].kind == .root
                    ? 1 + Self.rootGrow * w - Self.rootShrink * (1 - w)
                    : 1 + Self.grow * w - Self.shrink * (1 - w)
            }
        }
        lens = q
        var rects = frames
        for i in 0..<n where model.nodes[i].kind == .root {
            let w = frames[i].width * sc[i], h = frames[i].height * sc[i]
            rects[i] = NSRect(x: frames[i].midX - w / 2, y: frames[i].midY - h / 2, width: w, height: h)
        }
        for col in model.columns where col.count == 1 {
            // 只有一张牌的列：原地按比例放大 / 缩小
            let i = col[0]
            let w = frames[i].width * sc[i], h = frames[i].height * sc[i]
            rects[i] = NSRect(x: frames[i].midX - w / 2, y: frames[i].midY - h / 2, width: w, height: h)
        }
        for col in model.columns where col.count > 1 {
            let hs = col.map { frames[$0].height * sc[$0] }
            let total = hs.reduce(0, +) + Self.rowGap * CGFloat(col.count - 1)
            let midY = (frames[col[0]].maxY + frames[col[col.count - 1]].minY) / 2
            var y = midY + total / 2
            for (k, i) in col.enumerated() {
                let h = hs[k], w = frames[i].width * sc[i]
                y -= h
                rects[i] = NSRect(x: frames[i].midX - w / 2, y: y, width: w, height: h)
                y -= Self.rowGap
            }
        }
        let lim = bounds.insetBy(dx: 14, dy: 8)
        for i in 0..<n {
            var r = rects[i]
            r.origin.x = r.origin.x.rounded(); r.origin.y = r.origin.y.rounded()
            r.size.width = r.size.width.rounded(); r.size.height = r.size.height.rounded()
            if i == hot { r.origin.y += Self.lift }
            // 放大后不出牌桌
            if r.maxX > lim.maxX { r.origin.x = lim.maxX - r.width }
            if r.minX < lim.minX { r.origin.x = lim.minX }
            if r.maxY > lim.maxY { r.origin.y = lim.maxY - r.height }
            if r.minY < lim.minY { r.origin.y = lim.minY }
            rects[i] = r
        }
        live = rects
        scales = sc
        needsDisplay = true
    }

    /// 命中：按放大后的位置算；两张都罩住指针时，取离得近的那张
    private func index(at p: NSPoint) -> Int? {
        var best: Int?
        var bestD = CGFloat.greatestFiniteMagnitude
        for i in live.indices where live[i].insetBy(dx: -3, dy: -3).contains(p) {
            let d = Self.distance(from: p, to: frames[i])
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    // MARK: 画

    override func draw(_ dirtyRect: NSRect) {
        let tableTitle = model.multi ? "逐个归类 · 每个文件 / 文件夹各走各的路"
                                      : "推演归类 · 顺着牌走，可以改走别的路"
        let tableHint = model.multi ? "拖到牌上定这一个 · 点文件牌换看 · 滚轮翻页 · 右键取消"
                                    : "拖到一张牌上 · 右键取消"
        let key = tableTitle + "@\(Int(bounds.width))x\(Int(bounds.height))"
        if tableCache == nil || tableCacheKey != key {
            tableCache = FDTarot.tableImage(size: bounds.size, title: tableTitle, hint: tableHint)
            tableCacheKey = key
        }
        tableCache?.draw(in: bounds)
        guard live.count == model.nodes.count, scales.count == model.nodes.count else { return }

        // 水滴：指针周围那一圈凸透镜
        if let c = lens { FDTarot.drawLens(at: c, radius: Self.reach) }

        // 连线：路线上的发亮，其余的压暗
        let route = Set(model.route)
        for (a, b) in model.edges where a < live.count && b < live.count {
            let state: FDTarot.BranchState = b == hot ? .hot
                : (route.contains(a) && route.contains(b) ? .route : .dim)
            FDTarot.drawBranch(from: NSPoint(x: live[a].maxX - 1, y: live[a].midY),
                               to: NSPoint(x: live[b].minX + 1, y: live[b].midY), state: state)
        }

        // 画牌顺序：普通 → 推荐 → 路线上 → 悬停 → 拖入；同一层里小的先画，大的压在上面
        func rank(_ i: Int) -> Int {
            if i == hot { return 4 }
            if i == hover { return 3 }
            if route.contains(i) { return 2 }
            if model.nodes[i].recommended { return 1 }
            return 0
        }
        for i in model.nodes.indices.sorted(by: {
            rank($0) != rank($1) ? rank($0) < rank($1) : scales[$0] < scales[$1]
        }) {
            let n = model.nodes[i]
            let f = live[i]
            let s = scales[i]
            // 按原尺寸画，再整体缩放：画出来的正好占满 f
            let base = NSRect(x: f.midX - frames[i].width / 2, y: f.midY - frames[i].height / 2,
                              width: frames[i].width, height: frames[i].height)
            let zoomed = abs(s - 1) > 0.002
            if zoomed {
                // 整张牌连同文字一起按比例缩放：以牌心为基准
                NSGraphicsContext.saveGraphicsState()
                let t = NSAffineTransform()
                t.translateX(by: f.midX, yBy: f.midY)
                t.scale(by: s)
                t.translateX(by: -f.midX, yBy: -f.midY)
                t.concat()
            }
            if n.kind == .root, !model.multi {
                let (t, sz) = FDTarot.fitted(n.title, sizes: [11.5, 10.5, 10, 9.5], bold: true,
                                             width: Self.rootW - 28, maxLines: 2)
                FDTarot.drawFace(in: base, index: 0, title: t,
                                 caption: i == hot ? "松手放这里" : n.caption,
                                 recommended: false, hot: i == hot, lifted: i == hover, tint: n.tint,
                                 titleSize: sz)
            } else if n.kind == .root {
                // 多文件：文件牌。徽记 = ？待定 / ✓按推荐 / ✎手动；正看的这张亮金边
                FDTarot.drawPlaque(in: base, title: n.title, recommended: false,
                                   hot: i == hot, onRoute: i == model.focusRoot, tint: n.tint,
                                   emblem: n.emblem)
            } else if n.kind == .all {
                FDTarot.drawPlaque(in: base, title: n.title, recommended: true,
                                   hot: i == hot, onRoute: false, tint: n.tint, emblem: "✓")
            } else {
                FDTarot.drawPlaque(in: base, title: n.title, recommended: n.recommended,
                                   hot: i == hot, onRoute: route.contains(i), tint: n.tint)
            }
            if zoomed { NSGraphicsContext.restoreGraphicsState() }
        }

        // 底部：当前路线 + 判断依据
        let ps = NSMutableParagraphStyle()
        ps.lineBreakMode = .byTruncatingTail
        let w = bounds.width - 60
        NSAttributedString(string: model.routeText, attributes: [
            .font: FDTarot.serif(11.5, bold: true), .foregroundColor: FDTarot.goldHi,
            .paragraphStyle: ps, .shadow: FDTarot.textShadow
        ]).draw(with: NSRect(x: bounds.minX + 30, y: bounds.minY + 24, width: w, height: 16),
                options: [.usesLineFragmentOrigin])
        NSAttributedString(string: model.reasonText, attributes: [
            .font: FDTarot.serif(10), .foregroundColor: FDTarot.goldHi.withAlphaComponent(0.9),
            .paragraphStyle: ps, .shadow: FDTarot.textShadow
        ]).draw(with: NSRect(x: bounds.minX + 30, y: bounds.minY + 11, width: w, height: 14),
                options: [.usesLineFragmentOrigin])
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

    private func track(_ p: NSPoint, dragging: Bool) {
        lastPoint = p
        pointerInside = bounds.contains(p)
        updateLive()                 // 指针挪了：牌的放大缩小跟着变
        let i = index(at: p)
        if dragging, hot != i {
            hot = i
            updateLive()             // 拖入的那张抬起来
        }
        guard i != hover else { return }
        hover = i
        onHover?(i, pointerInside)
    }

    override func mouseMoved(with event: NSEvent) {
        track(convert(event.locationInWindow, from: nil), dragging: false)
    }

    override func mouseDragged(with event: NSEvent) {
        track(convert(event.locationInWindow, from: nil), dragging: false)
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        hot = nil
        updateLive()
        guard hover != nil else { return }
        hover = nil
        onHover?(nil, false)
    }

    /// 重新摆桌：上一次留下的悬停 / 拖入状态作废
    func resetPointer() {
        pointerInside = false
        lastPoint = nil
        hover = nil
        hot = nil
        updateLive()
    }

    /// 牌桌换尺寸（单个文件 ↔ 多个文件）：重建桌布并重新摆牌
    func resize(multi: Bool) {
        let s = Self.panelSize(multi: multi)
        guard bounds.size != s else { return }
        frame = NSRect(origin: .zero, size: s)
        tableCache = nil
        relayout()
    }

    override func scrollWheel(with event: NSEvent) {
        guard model.multi else { return }
        onScroll?(event.scrollingDeltaY)
    }

    /// 自检截图用：直接指定悬停的节点（指针就压在这张牌上）
    func debugHover(_ i: Int?) {
        pointerInside = true
        if let i, i < frames.count { lastPoint = NSPoint(x: frames[i].midX, y: frames[i].midY) }
        updateLive()
        hover = i
        onHover?(i, true)
    }

    /// 自检截图用：把指针摆在牌桌上的某个位置（不触发悬停）
    func debugPointer(_ p: NSPoint) {
        pointerInside = bounds.contains(p)
        lastPoint = p
        updateLive()
    }

    // MARK: 拖放

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        track(convert(sender.draggingLocation, from: nil), dragging: true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        track(convert(sender.draggingLocation, from: nil), dragging: true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        pointerInside = false
        hot = nil
        updateLive()
        guard hover != nil else { return }
        hover = nil
        onHover?(nil, false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { hot = nil }
        guard let urls = sender.draggingPasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return false }
        // 落在空白处或文件牌上 = 不处理，让系统把文件弹回去
        guard let idx = index(at: convert(sender.draggingLocation, from: nil)),
              idx < model.nodes.count, model.nodes[idx].kind != .root else { return false }
        onDropPick?(urls, idx)
        return true
    }

    override func mouseUp(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)) {
            onPick?(i, event.modifierFlags.contains(.option))
        }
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
    private var mapView: FDMapView?
    private var mapModel = FDMapModel()
    private var pending: [URL] = []
    private var hideAt: Date?
    /// 豆包（办公模式）· 2026-12-11：拖拽还没松手。指针离开猫不代表拖拽结束，等鼠标真正松开再收牌
    private var dragInFlight = false
    private var releaseWatch: Timer?
    /// 豆包（办公模式）· 2026-12-11：归宿没把握、牌摆出来等用户补充；此时松手后的自动收牌要停住
    private var awaitingChoice = false
    private var awaitingAt: Date?
    private var lastKey = ""
    private var lastPresent = Date.distantPast
    private var lastTraceKey = ""
    private var dragged: [URL] = []
    private var lastVerdict: FDLLM.Verdict?
    private var lastPlanLabel: String = ""

    /// 豆包（办公模式）· 2026-12-11：批次 —— 一次拖进来的每个文件 / 文件夹各有一份推演，各定各的归宿
    private struct BatchItem {
        let url: URL
        var name: String
        var isFolder: Bool
        var content: String?
        var verdict: FDLLM.Verdict?
        var planLabel = ""
        var route = Route()
        /// 豆包（办公模式）· 2026-12-11：飞书里找到的相关文件与相似聊天记录
        var clues: FDLarkClues.Result?
        var assigned: String?      // 归宿「类别/二级[/文档类型]」；nil = 还没定
        var byUser = false         // 用户亲手选的（否则是按推荐自动定的）
    }
    private var batch: [BatchItem] = []
    /// 正看第几个
    private var focus = 0
    /// 左侧文件牌窗口的起点
    private var rootStart = 0
    private var batchStamp = 0
    private var lastBatchKey = ""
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

    private var lastFileName: String?
    private var lastContent: String?
    /// 导图上「改走哪条路」：点选 / 悬停记住的类别与客户
    private var chosenCat: String?
    private var chosenSub: String?
    private var hoverCat: String?
    private var hoverSub: String?
    private var hoverIdx: Int?

    func present(for fileName: String?, pending urls: [URL] = []) {
        let key = (fileName ?? "") + "|" + urls.map { $0.lastPathComponent }.joined()
        // draggingUpdated 每秒会调几十次，同一个文件不重复摆面板；
        // 拖拽还在进行中时更不能重摆，免得把用户刚选的路线冲掉
        if key == lastKey, let p = panel, p.isVisible,
           dragInFlight || Date().timeIntervalSince(lastPresent) < 20 { return }
        lastKey = key
        lastPresent = Date()
        pending = urls
        batch = []

        if panel == nil { buildPanel() }
        guard let panel else { return }
        lastFileName = fileName
        chosenCat = nil; chosenSub = nil
        hoverCat = nil; hoverSub = nil; hoverIdx = nil
        mapView?.resetPointer()
        refreshMap()
        placePanel()
        panel.orderFrontRegardless()
        hideAt = Date().addingTimeInterval(25)
        FD.log("展示归类导图：\(mapModel.routeText)")
    }

    func dismiss() {
        panel?.orderOut(nil)
        pending = []
        dragged = []
        batch = []
        focus = 0
        rootStart = 0
        batchStamp += 1
        lastBatchKey = ""
        hideAt = nil
        lastKey = ""
        chosenCat = nil; chosenSub = nil
        hoverCat = nil; hoverSub = nil; hoverIdx = nil
        awaitingChoice = false
        awaitingAt = nil
        dragInFlight = false
        releaseWatch?.invalidate()
        releaseWatch = nil
    }

    /// 豆包（办公模式）· 2026-12-11：右键牌桌 = 先不归了
    func cancelChoice() {
        guard awaitingChoice else { return }
        dismiss()
        toast?("先不归了，文件还在原处")
        FD.log("用户取消归位询问")
    }

    private func buildPanel() {
        let size = FDMapView.panelSize()
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.acceptsMouseMovedEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = FDMapView(frame: NSRect(origin: .zero, size: size))
        v.wantsLayer = true
        v.registerForDraggedTypes([.fileURL])
        v.onHover = { [weak self] i, inside in self?.mapHover(i, inside: inside) }
        v.onPick = { [weak self] i, opt in self?.choose(i, option: opt) }
        v.onScroll = { [weak self] dy in self?.scrollFiles(dy) }
        v.onDropPick = { [weak self] urls, i in self?.choose(i, urls: urls) }
        v.onCancel = { [weak self] in self?.cancelChoice() }
        p.contentView = v
        panel = p
        mapView = v
    }

    /// 牌桌摆在猫正下方，放不下就翻到猫上面
    private func placePanel() {
        guard let panel else { return }
        let size = mapView?.bounds.size ?? FDMapView.panelSize()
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
        mapView?.relayout()
    }

    private func refreshMap() {
        guard let v = mapView else { return }
        normalizeWindow()
        let m = buildMap()
        mapModel = m
        v.resize(multi: m.multi)
        v.model = m
    }

    // MARK: 推演

    /// 这次判断的推荐路线：规则 + 飞书线索 + AI 复核
    private struct Route {
        var category = ""
        var subFull = ""        // 完整二级（客户资料是「客户/文档类型」）
        var sub = ""            // 二级第一段（客户名 / 主题）
        var doc = ""            // 文档类型
        var planSub = ""        // 规则给的二级，学惯用
        var reason = ""
        var clear = false
        var viaAI = false
        var aliasKey: String?
        var nameHits: [String] = []
        var contentHits: [String] = []
        /// 豆包（办公模式）· 2026-12-11：靠飞书线索定的客户；larkNote 是线索的一句话
        var larkClient: String?
        var larkNote = ""
        /// 豆包（办公模式）· 2026-12-11：判断链条里「规则」这一步的一句话
        var ruleLine = ""
        /// 没把握的原因，一句话（没把握时才填）
        var doubt = ""
    }

    /// 给一个文件 / 文件夹算路线：规则 + 飞书线索 + AI 复核
    private func route(name: String, content: String?, verdict: FDLLM.Verdict?,
                       clues: FDLarkClues.Result? = nil) -> Route {
        let decision = FDMatcher.shared.decide(name, content: content)
        // 规则没认准客户（待定 / 弱 / 中）时，飞书线索够硬就替它定；规则已经认准（强）就以规则为准
        var clientMatched = decision.client
        var larkClient: String?
        if let c = clues, let t = c.top, c.strong, decision.confidence != "强" {
            clientMatched = t.client
            larkClient = t.client
        }
        let plan = FDOrganize.plan(fileName: name, content: content, clientMatched: clientMatched)
        let ai = verdict.flatMap { v -> FDLLM.Verdict? in
            (FDLayout.dir(for: v.category) != nil && !v.target.isEmpty && v.confidence != "low") ? v : nil
        }
        var r = Route()
        r.category = plan.category
        r.subFull = plan.sub
        r.planSub = plan.sub
        r.reason = plan.reason
        r.doc = FDOrganize.docType(name, content: content)
        r.aliasKey = decision.aliasKey
        r.nameHits = decision.nameHits
        r.contentHits = decision.contentHits
        if let v = ai {
            r.category = v.category
            r.subFull = v.category == "客户资料" ? "\(v.target)/\(r.doc)" : v.target
            r.viaAI = true
        }
        if FDLayout.dir(for: r.category) == nil {
            r.category = plan.category
            r.subFull = plan.sub
            r.viaAI = false
        }
        r.sub = (r.subFull as NSString).pathComponents.first ?? r.subFull
        if let c = clues, !c.queries.isEmpty { r.larkNote = c.note }
        // 线索定的客户真的被采纳（没被「隐私 / 紧急」这类类别词截走、也没被模型改掉）才算数
        var larkUsed = false
        if let lc = larkClient, r.category == "客户资料", r.sub == lc, !r.viaAI {
            r.larkClient = lc
            let why = clues?.top?.why.first ?? ""
            r.reason = "飞书线索：\(why)（\(clues?.top?.hits ?? 0) 条证据）"
            r.larkNote = ""            // 依据里已经写了，不重复
            larkUsed = true
        }
        // 规则认的是另一家（中等把握）而飞书线索指向这一家：有分歧，不自动定，摆出来让人拍板
        let larkConflict = larkUsed && decision.client != nil && decision.client != larkClient
        if larkConflict, let rc = decision.client, let lc = larkClient {
            r.larkNote = "规则认 \(FD.display(rc))，飞书线索指向 \(FD.display(lc))"
        }
        // 归宿明不明确？不明确就摆导图让用户补充，不无脑存放。
        // 明确 = 学过 / 命中关键词 / 客户认得很准 / 飞书线索够硬 / AI 很确定或与规则同向；「没匹配到客户」这种兜底一律算不明确。
        let explicit = plan.reason.hasPrefix("你以前这么归过")
            || plan.reason.hasPrefix("命中")
            || (plan.reason.hasPrefix("客户") && decision.confidence == "强")
            || (larkUsed && !larkConflict)
        r.clear = ai != nil ? (ai!.confidence == "high" || ai!.category == plan.category) : explicit
        // —— 判断链条：规则这一步一句话；没把握就记下为什么没把握 ——
        var rule = "规则：\(plan.reason)"
        if let k = decision.aliasKey { rule += "，别名「\(k)」" }
        if let c = decision.client { rule += "，认 \(FD.display(c))（\(decision.confidence)）" }
        else { rule += "，没认出客户" }
        r.ruleLine = rule
        if !r.clear {
            if larkConflict, let rc = decision.client, let lc = larkClient {
                r.doubt = "规则认 \(FD.display(rc))，飞书线索指向 \(FD.display(lc))"
            } else if let v = ai, r.viaAI {
                r.doubt = "AI 复核后还是没把握（\(v.confidence)）"
            } else if let c = clues, !c.queries.isEmpty {
                if let t = c.top { r.doubt = "飞书线索不够硬（\(t.hits) 条证据）" }
                else { r.doubt = c.ok ? "飞书里没找到相关文件与聊天记录" : "飞书没查成" }
            } else if decision.client == nil {
                r.doubt = "没认出是哪家客户"
            } else if decision.confidence != "强" {
                r.doubt = "客户认得不准（\(decision.confidence)）"
            } else {
                r.doubt = "证据不够，归宿不明确"
            }
        }
        return r
    }

    /// 把推演摆成一张导图：文件 → 类别 → 二级 →（客户资料）文档类型
    /// 多个文件时：左侧是一列文件牌（带状态），右边三列是「正看的那个」的路线
    private func buildMap() -> FDMapModel {
        var m = FDMapModel()
        let item = focusItem()
        let name = item?.name ?? lastFileName ?? ""
        let content = item?.content ?? lastContent
        let verdict = item?.verdict ?? lastVerdict
        let r = route(name: name, content: content, verdict: verdict, clues: item?.clues)
        let tints = FDTheme.folders
        func isClient(_ cat: String) -> Bool { cat == "客户资料" }
        let multi = batch.count > 1
        m.multi = multi
        m.pending = batch.filter { $0.assigned == nil }.count

        // 根：单个文件是一张竖牌；多个文件是一列文件牌（一次看 6 张，围绕正看的那个开窗）
        var rootCol: [Int] = []
        let rootIdx: Int
        if multi {
            let rows = FDMapView.rootRows
            let lo = min(rootStart, max(0, batch.count - rows))
            let hi = min(lo + rows, batch.count)
            var fileIdx: [Int: Int] = [:]
            for i in lo..<hi {
                let it = batch[i]
                fileIdx[i] = m.nodes.count
                rootCol.append(m.nodes.count)
                // 徽记底色 = 状态：朱红还没定 / 青绿按推荐定了 / 金色你亲手改过
                let statusTint: NSColor
                if it.assigned == nil { statusTint = NSColor(calibratedRed: 0.86, green: 0.33, blue: 0.20, alpha: 1) }
                else if it.byUser { statusTint = NSColor(calibratedRed: 0.93, green: 0.72, blue: 0.28, alpha: 1) }
                else { statusTint = NSColor(calibratedRed: 0.24, green: 0.64, blue: 0.47, alpha: 1) }
                m.nodes.append(FDMapNode(kind: .root, key: "file:\(i)", title: it.name,
                                         caption: it.assigned ?? "", tint: statusTint,
                                         recommended: false, parent: nil, fileIndex: i,
                                         emblem: it.assigned == nil ? "？" : (it.byUser ? "✎" : "✓")))
            }
            rootIdx = fileIdx[focus] ?? rootCol.first ?? 0
            if m.pending > 0 {
                // 还有没把握的：留一张「全部按推荐」，一次收掉
                rootCol.append(m.nodes.count)
                m.nodes.append(FDMapNode(kind: .all, key: "__all__", title: "全部按推荐", caption: "",
                                         tint: tints[1], recommended: true, parent: nil))
            }
        } else {
            // 根牌：文件本身，带上文件名里找到的线索
            let clue: String
            if r.larkClient != nil { clue = "飞书线索" }
            else if let k = r.aliasKey { clue = "别名「\(k)」" }
            else if let k = r.nameHits.first { clue = "命中「\(k)」" }
            else if let k = r.contentHits.first { clue = "正文「\(k)」" }
            else { clue = "没有线索" }
            let stem = (name as NSString).deletingPathExtension
            rootIdx = 0
            rootCol = [0]
            m.nodes.append(FDMapNode(kind: .root, key: "", title: name.isEmpty ? "文件" : (stem.isEmpty ? name : stem),
                                     caption: clue, tint: tints[0], recommended: false, parent: nil))
        }
        m.focusRoot = rootIdx

        // 第一层：五大类
        var catIdx: [String: Int] = [:]
        var catCol: [Int] = []
        for (i, c) in FDLayout.categories.enumerated() {
            catIdx[c.name] = m.nodes.count
            catCol.append(m.nodes.count)
            m.nodes.append(FDMapNode(kind: .category, key: c.name, title: c.name, caption: "",
                                     tint: tints[i % tints.count], recommended: c.name == r.category,
                                     parent: rootIdx))
        }

        // 第二层：只看「正聚焦」的那一类。悬停 / 点选别的类别，导图就从那一类继续往下长
        var focusCat = hoverCat ?? chosenCat ?? r.category
        if catIdx[focusCat] == nil { focusCat = r.category }
        if catIdx[focusCat] == nil { focusCat = FDLayout.categories.first?.name ?? "" }
        let fci = catIdx[focusCat] ?? 0
        let subs = Array(FDOrganize.subCandidates(category: focusCat, fileName: name,
                                                  content: content).prefix(FDMapView.maxRows))
        let recSub = (focusCat == r.category && subs.contains(r.sub)) ? r.sub : (subs.first ?? "")
        var subIdx: [String: Int] = [:]
        var subCol: [Int] = []
        for (i, s) in subs.enumerated() {
            subIdx[s] = m.nodes.count
            subCol.append(m.nodes.count)
            m.nodes.append(FDMapNode(kind: .sub, key: "\(focusCat)/\(s)",
                                     title: isClient(focusCat) ? FD.display(s) : s, caption: "",
                                     tint: tints[(i + 2) % tints.count], recommended: s == recSub,
                                     parent: fci))
        }

        // 第三层：客户资料再按文档类型分
        var docIdx: [String: Int] = [:]
        var docCol: [Int] = []
        if isClient(focusCat), !subs.isEmpty {
            let want = hoverSub ?? chosenSub ?? (focusCat == r.category ? r.sub : "")
            let focusSub = subIdx[want] != nil ? want : subs[0]
            for (i, t) in FDOrganize.docTypes.enumerated() {
                docIdx[t] = m.nodes.count
                docCol.append(m.nodes.count)
                m.nodes.append(FDMapNode(kind: .doc, key: "\(focusCat)/\(focusSub)/\(t)", title: t,
                                         caption: "", tint: tints[(i + 4) % tints.count],
                                         recommended: t == r.doc, parent: subIdx[focusSub]))
            }
        }

        m.columns = [rootCol, catCol, subCol, docCol]
        for (i, n) in m.nodes.enumerated() where n.parent != nil { m.edges.append((n.parent!, i)) }

        // 当前高亮路线：鼠标在哪张牌上就指到哪张；没悬停就按「已选 / 推荐」
        func path(_ i: Int) -> [Int] {
            var p = [i], j = i
            while let par = m.nodes[j].parent { p.insert(par, at: 0); j = par }
            return p
        }
        func label(_ p: [Int]) -> String {
            p.dropFirst().map { m.nodes[$0].title }.joined(separator: " → ")
        }
        var hi: Int?
        if let h = hoverIdx, h < m.nodes.count {
            hi = h
            m.route = path(h)
        } else if focusCat == r.category, let rs = subIdx[r.sub] {
            m.route = [rootIdx, fci, rs] + (docIdx[r.doc].map { [$0] } ?? [])
        } else {
            m.route = [rootIdx, fci] + (subCol.first.map { [$0] } ?? []) + (docIdx[r.doc].map { [$0] } ?? [])
        }

        let dragging = mapView?.hot != nil
        let who = multi ? "「\(short(name))」" : ""
        if let h = hi {
            let n = m.nodes[h]
            switch n.kind {
            case .root:
                if multi {
                    if dragging { m.routeText = "松手不处理 · 文件留在原处" }
                    else if n.fileIndex == focus { m.routeText = "正看这个 · 点别的文件牌换看" }
                    else { m.routeText = "点一下换看「\(short(n.title))」" }
                } else {
                    m.routeText = dragging ? "松手不处理 · 文件留在原处" : "推荐路线：" + label(m.route)
                }
            case .all:
                m.routeText = (dragging ? "松手" : "点一下") + "：剩下的 \(m.pending) 个都按各自的推荐归档"
            case .category:
                let verb = dragging ? "松手改走" : "改走"
                m.routeText = n.key == r.category
                    ? who + "推荐「\(n.title)」· 往右再选一层"
                    : who + "\(verb)「\(n.title)」· 往右再选一层"
            case .sub, .doc:
                let parts = n.key.split(separator: "/").map(String.init)
                var dest = parts.enumerated().map { i, s in
                    (i == 1 && isClient(parts[0])) ? FD.display(s) : s
                }
                if n.kind == .sub, parts.count == 2, isClient(parts[0]) { dest.append(r.doc) }
                m.routeText = who + (dragging ? "松手归档 → " : "归档到 → ") + dest.joined(separator: "/")
            }
        } else {
            m.routeText = who + (focusCat == r.category ? "推荐路线：" : "改走：") + label(m.route)
        }

        var why = "依据：\(r.reason)"
        if r.viaAI, let v = verdict {
            why += " · AI 复核 \(v.category)/\(v.target)（\(v.confidence)）"
        }
        if !r.larkNote.isEmpty { why += " · " + r.larkNote }
        if !r.clear { why += " · 没把握：落在猫身上会先问你" }
        if multi { why += " · 第 \(focus + 1)/\(batch.count) 个" }
        m.reasonText = why
        return m
    }

    /// 鼠标移到哪张牌上：导图跟着改路线（离开牌桌才回到「已选 / 推荐」）
    private func mapHover(_ i: Int?, inside: Bool) {
        hoverIdx = i
        if !inside {
            hoverCat = nil
            hoverSub = nil
        } else if let i, i < mapModel.nodes.count {
            let n = mapModel.nodes[i]
            if n.kind == .category { hoverCat = n.key; hoverSub = nil }
            else if n.kind == .sub { hoverSub = n.key.split(separator: "/").last.map(String.init) }
        }
        refreshMap()
    }

    /// 点一张牌 / 把文件拖到一张牌上。⌥ 点：剩下的都放这儿
    private func choose(_ i: Int, urls: [URL]? = nil, option: Bool = false) {
        guard i < mapModel.nodes.count else { return }
        if let urls {
            let dropped = urls.filter { !FD.isSkin($0) }
            if !dropped.isEmpty, batch.isEmpty || !sameFiles(dropped, dragged) {
                // 牌桌开着时又拖来另一批：按新的一批重新逐个识别
                if panel == nil { buildPanel() }
                startBatch(dropped)
                presentBatch()
                analyzeBatch()
            }
            if !dropped.isEmpty { dragged = dropped }
        }
        let files = dragged.isEmpty ? pending : dragged
        let n = mapModel.nodes[i]
        let multi = batch.count > 1

        if multi, n.kind == .root, let fi = n.fileIndex, fi < batch.count {
            // 点另一张文件牌：换看那一个
            focus = fi
            normalizeWindow()
            chosenCat = nil; chosenSub = nil
            hoverCat = nil; hoverSub = nil; hoverIdx = nil
            mapView?.resetPointer()
            refreshMap()
            toast?("换看第 \(fi + 1) 个：\(short(batch[fi].name))")
            FD.log("换看第 \(fi + 1) 个：\(batch[fi].name)")
            return
        }
        if n.kind == .all {
            // 剩下的都按各自的推荐归档。原本没把握的算你拍板（照推荐），链条里如实记下
            for k in batch.indices where batch[k].assigned == nil {
                batch[k].assigned = batchLabel(batch[k].route)
                if !batch[k].route.clear { batch[k].byUser = true }
            }
            FD.log("全部按推荐：\(batch.count) 个")
            commitBatch()
            return
        }
        switch n.kind {
        case .root, .all:
            return
        case .category:
            // 上游节点：整条路线改从这一类往下走，文件先不落盘
            chosenCat = n.key
            chosenSub = nil
            hoverCat = nil; hoverSub = nil; hoverIdx = nil
            if !files.isEmpty { beginAwait() }
            refreshMap()
            toast?(multi ? "第 \(focus + 1) 个改走「\(n.key)」· 往右再选一层" : "改走「\(n.key)」· 往右再选一层")
            FD.log("改走类别 \(n.key)")
        case .sub:
            let parts = n.key.split(separator: "/").map(String.init)
            guard parts.count == 2 else { return }
            // 客户牌：文档类型按推荐的那张走
            let it = focusItem()
            let doc = parts[0] == "客户资料"
                ? FDOrganize.docType(it?.name ?? lastFileName ?? "", content: it?.content ?? lastContent) : nil
            if multi { assign(cat: parts[0], sub: parts[1], doc: doc, all: option) }
            else { fileAlongRoute(files, cat: parts[0], sub: parts[1], doc: doc) }
        case .doc:
            let parts = n.key.split(separator: "/").map(String.init)
            guard parts.count == 3 else { return }
            if multi { assign(cat: parts[0], sub: parts[1], doc: parts[2], all: option) }
            else { fileAlongRoute(files, cat: parts[0], sub: parts[1], doc: parts[2]) }
        }
    }

    /// 多个文件：给正看的那个定下归宿，然后自动跳到下一个还没定的；都定完就按归宿分组归档
    private func assign(cat: String, sub: String, doc: String?, all: Bool) {
        guard FDLayout.dir(for: cat) != nil else { return }
        var label = "\(cat)/\(sub)"
        if let doc, !doc.isEmpty { label += "/\(doc)" }
        autoAssignClear()
        var targets: [Int] = []
        if all {
            targets = batch.indices.filter { batch[$0].assigned == nil }
        } else if focus < batch.count {
            // 正看的这个就算已经按推荐定过，再选一次就是改
            targets = [focus]
        }
        guard !targets.isEmpty else { return }
        for k in targets { batch[k].assigned = label; batch[k].byUser = true }
        let left = batch.indices.filter { batch[$0].assigned == nil }
        FD.log("第 \(targets.map { $0 + 1 }) 个 → \(label)（还剩 \(left.count) 个没定）")
        if left.isEmpty {
            commitBatch()
            return
        }
        if all {
            focus = left[0]
        } else {
            focus = left.first { $0 > focus } ?? left[0]
        }
        normalizeWindow()
        chosenCat = nil; chosenSub = nil
        hoverCat = nil; hoverSub = nil; hoverIdx = nil
        mapView?.resetPointer()
        beginAwait()
        refreshMap()
        let who = all ? "剩下的都放 \(label)" : "第 \(targets[0] + 1) 个 → \(label)"
        toast?("\(who) · 还剩 \(left.count) 个要选")
    }

    /// 路线走到底：归档
    private func fileAlongRoute(_ files: [URL], cat: String, sub: String, doc: String?) {
        guard !files.isEmpty, let base = FDLayout.dir(for: cat) else { return }
        var dir = base.appendingPathComponent(sub)
        var label = "\(cat)/\(sub)"
        if let doc, !doc.isEmpty {
            dir = dir.appendingPathComponent(doc)
            label += "/\(doc)"
        }
        var chains: [String: FDChain] = [:]
        if let f = files.first(where: { !FD.isSkin($0) }) {
            let it = focusItem()
            let suggested = it?.verdict.map { "\($0.category)/\($0.target)" }
                ?? (it?.planLabel.isEmpty == false ? it!.planLabel : lastPlanLabel)
            FDLearn.record(fileName: FDTags.plainName(f.lastPathComponent),
                           suggested: suggested, chosen: label, via: "manual")
            // 豆包（办公模式）· 2026-12-14：模型判的归宿被你改掉 = 一次纠正，记进「文件归宿复核」技能
            if let it, let v = it.verdict, !v.target.isEmpty {
                let ai = "\(v.category)/\(v.target)"
                if !label.hasPrefix(ai) {
                    FDAISkills.noteCorrection(FDAISkillID.filingClassify, input: it.name, ai: ai, user: label)
                }
            }
            // 豆包（办公模式）· 2026-12-11：判断链条跟着归档记录走
            if let it, it.url == f { chains[f.path] = chain(for: it, chosen: label) }
            else { chains[f.path] = manualChain(chosen: label) }
        }
        dismiss()
        commit(files, to: dir, label: label, source: "手动", chains: chains)
    }

    /// 正在等用户把路线走完：两分钟没动静就当没发生，文件留在原处（文件多时每个多给 15 秒）
    private func beginAwait() {
        awaitingChoice = true
        let stamp = Date()
        awaitingAt = stamp
        // 一次要逐个选好几个：每个多给 15 秒
        let wait: TimeInterval = batch.count > 1 ? 120 + 15 * Double(batch.count) : 120
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.awaitingChoice, self.awaitingAt == stamp else { return }
            self.dismiss()
            self.toast?("没选就先不归了，文件还在原处")
        }
    }

    /// 自检截图：把导图摆出来（不碰真实文件）
    func debugMap(to path: String, focus: String?, hoverKey: String?, hotKey: String?,
                  near: NSPoint? = nil, files: Int = 1) {
        if panel == nil { buildPanel() }
        guard let view = mapView, let panel else { return }
        lastFileName = "SC139_低温起振失败分析.pdf"
        lastContent = nil
        chosenCat = focus
        if files > 1 { debugBatch(files) } else { batch = [] }
        refreshMap()
        placePanel()
        panel.orderFrontRegardless()
        let find: (String) -> Int? = { k in
            self.mapModel.nodes.firstIndex(where: { $0.key == k || $0.title == k })
        }
        if let k = hoverKey, let i = find(k) {
            view.debugHover(i)
        }
        if let k = hotKey, let i = find(k) {
            view.debugHover(i)      // 拖到一张牌上时悬停也在它上面：路线文字跟着它走
            view.hot = find(k) ?? i
            refreshMap()
        }
        if let near { view.debugPointer(near) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        snapshotMap(to: path)
        print("导图：\(mapModel.nodes.count) 个节点，\(mapModel.edges.count) 条连线")
    }

    /// 自检：指针在牌桌上乱走，每次都重画整张牌桌，量一量一次重绘要多久
    func benchMap(iterations: Int) {
        if panel == nil { buildPanel() }
        guard let view = mapView, let panel else { return }
        lastFileName = "SC139_低温起振失败分析.pdf"
        refreshMap()
        placePanel()
        panel.orderFrontRegardless()
        var total = 0.0, worst = 0.0
        for k in 0..<max(1, iterations) {
            let p = NSPoint(x: 150 + CGFloat((k * 37) % 480), y: 90 + CGFloat((k * 53) % 240))
            let t0 = CFAbsoluteTimeGetCurrent()
            view.debugPointer(p)
            view.needsDisplay = true
            view.displayIfNeeded()
            let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            total += ms
            worst = max(worst, ms)
        }
        print(String(format: "重绘 %d 次：平均 %.2f ms，最慢 %.2f ms（%d 个节点）",
                     max(1, iterations), total / Double(max(1, iterations)), worst, mapModel.nodes.count))
    }

    func snapshotMap(to path: String) {
        guard let v = panel?.contentView, v.bounds.width > 0, v.bounds.height > 0 else { return }
        v.wantsLayer = true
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
            FD.log("导图快照 → \(path)")
        }
    }

    /// 归档管线正在忙：牌桌开着 / 正在拖拽 / 上一批还在识别。监视目录送新文件前先问一句
    /// 豆包（办公模式）· 2026-12-14
    var isBusy: Bool { !batch.isEmpty || awaitingChoice || dragInFlight || (panel?.isVisible ?? false) }

    /// 豆包（办公模式）· 2026-12-14：这批是怎么进来的（拖放为空；监视目录为「监视目录」）
    private var batchVia = ""

    /// 落在猫身上：每个文件 / 文件夹各按自己的推演走 —— 有把握的直接归档，没把握的摆牌桌逐个补充
    /// 豆包（办公模式）· 2026-12-14：`via` 记这批是怎么进来的（拖放为空，监视目录为「监视目录」）
    func commitToTop(_ urls: [URL], via: String = "") {
        let files = urls.filter { !FD.isSkin($0) }
        guard !files.isEmpty else { return }
        if batch.isEmpty || !sameFiles(files, dragged) {
            if panel == nil { buildPanel() }
            startBatch(files)
            batchVia = via
            presentBatch()
            analyzeBatch()
        }
        autoAssignClear()
        let left = batch.indices.filter { batch[$0].assigned == nil }
        guard !left.isEmpty else {
            commitBatch()
            return
        }
        // 有没把握的：不无脑存放，摆出牌桌逐个问
        focus = left[0]
        normalizeWindow()
        beginAwait()
        refreshMap()
        placePanel()
        panel?.orderFrontRegardless()
        let from = batchVia.isEmpty ? "" : "\(batchVia)里有 "
        thought.enqueue(["→ \(from)\(left.count) 个没把握，先不归档：顺着牌逐个选（右键取消）"])
        toast?("\(from)\(left.count) 个没把握 · 逐个帮我选一下放哪（右键取消）")
        FD.log("归宿不明确 \(left.count) 个，改为逐个询问：\(left.map { batch[$0].name })")
    }

    /// 有把握的（学过 / 命中关键词 / 客户认得很准 / AI 很确定）按推荐定下
    private func autoAssignClear() {
        for i in batch.indices where batch[i].assigned == nil && batch[i].route.clear {
            batch[i].assigned = batchLabel(batch[i].route)
        }
    }

    /// 都定完了：按归宿分组，一组一次归档
    private func commitBatch() {
        let groups = Dictionary(grouping: batch.indices.filter { batch[$0].assigned != nil },
                               by: { batch[$0].assigned! })
        guard !groups.isEmpty else { return }
        for i in batch.indices where batch[i].assigned != nil {
            let it = batch[i]
            FDLearn.record(fileName: it.name,
                           suggested: it.planLabel.isEmpty ? lastPlanLabel : it.planLabel,
                           chosen: it.assigned!,
                           via: it.byUser ? "manual" : (it.verdict == nil ? "rule" : "llm"))
            // 豆包（办公模式）· 2026-12-14：模型判的归宿被你改掉 = 一次纠正，记进「文件归宿复核」技能
            if it.byUser, let v = it.verdict, !v.target.isEmpty {
                let ai = "\(v.category)/\(v.target)"
                if !it.assigned!.hasPrefix(ai) {
                    FDAISkills.noteCorrection(FDAISkillID.filingClassify, input: it.name, ai: ai, user: it.assigned!)
                }
            }
        }
        let plan: [(String, [URL], String, [String: FDChain])] = groups.keys.sorted().map { label in
            let idxs = groups[label]!
            let source = idxs.allSatisfy { batch[$0].byUser } ? "手动"
                : (idxs.contains { batch[$0].verdict != nil } ? "AI" : "规则")
            // 豆包（办公模式）· 2026-12-11：每个文件一份判断链条，归档记录里「谁拍的板」按各自链条写
            var chains: [String: FDChain] = [:]
            for k in idxs { chains[batch[k].url.path] = chain(for: batch[k], chosen: label) }
            return (label, idxs.map { batch[$0].url }, source, chains)
        }
        FD.log("批次归档：\(plan.map { "\($0.1.count) 个 → \($0.0)" }.joined(separator: "；"))")
        dismiss()
        for (label, files, source, chains) in plan {
            let parts = label.split(separator: "/").map(String.init)
            guard let base = FDLayout.dir(for: parts.first ?? "") else { continue }
            var dir = base
            for c in parts.dropFirst() { dir = dir.appendingPathComponent(c) }
            commit(files, to: dir, label: label, source: source, chains: chains)
        }
    }

    /// 牌桌开着等补充时：看是不是都定完了
    private func maybeFinish() {
        guard awaitingChoice else { return }
        if batch.allSatisfy({ $0.assigned != nil }) { commitBatch() }
    }

    /// 跳到下一个还没定归宿的；都定完了返回 false
    @discardableResult
    private func advanceFocus() -> Bool {
        let left = batch.indices.filter { batch[$0].assigned == nil }
        guard !left.isEmpty else { return false }
        focus = left.first { $0 > focus } ?? left[0]
        normalizeWindow()
        chosenCat = nil; chosenSub = nil
        hoverCat = nil; hoverSub = nil; hoverIdx = nil
        mapView?.resetPointer()
        return true
    }

    /// 多文件时滚轮翻看文件牌
    private func scrollFiles(_ dy: CGFloat) {
        guard batch.count > 1, abs(dy) > 0.01 else { return }
        let next = min(max(focus + (dy > 0 ? -1 : 1), 0), batch.count - 1)
        guard next != focus else { return }
        focus = next
        normalizeWindow()
        chosenCat = nil; chosenSub = nil
        hoverCat = nil; hoverSub = nil; hoverIdx = nil
        mapView?.resetPointer()
        refreshMap()
    }

    // MARK: 批次：逐个识别（豆包（办公模式）· 2026-12-11）

    private static func isFolder(_ u: URL) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue
    }

    private func sameFiles(_ a: [URL], _ b: [URL]) -> Bool {
        guard a.count == b.count else { return false }
        return Set(a.map { $0.path }) == Set(b.map { $0.path })
    }

    private func focusItem() -> BatchItem? { focus < batch.count ? batch[focus] : nil }

    private func batchLabel(_ r: Route) -> String { "\(r.category)/\(r.subFull)" }

    /// 豆包（办公模式）· 2026-12-11：给一个文件写判断链条 —— 规则 → 飞书线索 → AI → 谁拍的板
    private func chain(for it: BatchItem, chosen: String) -> FDChain {
        let r = it.route
        var c = FDChain()
        c.via = batchVia
        if !r.ruleLine.isEmpty { c.steps.append(r.ruleLine) }
        if let cl = it.clues, !cl.queries.isEmpty {
            // 线索够硬并被采纳时，reason 本身就是「飞书线索：…」，不重复加前缀
            if r.larkClient != nil { c.steps.append(r.reason) }
            else { c.steps.append("飞书线索：" + cl.note) }
            if !r.larkNote.isEmpty, r.larkNote != cl.note { c.steps.append(r.larkNote) }
        }
        if let v = it.verdict, r.viaAI {
            c.steps.append("AI 复核：\(v.category)/\(v.target)（\(v.confidence)）")
        }
        c.suggested = batchLabel(r)
        c.doubt = r.doubt
        c.asked = it.byUser || !r.clear
        c.changed = chosen != c.suggested
        if it.byUser {
            c.decided = "手动"
            c.steps.append(c.changed ? "你改道到 \(chosen)" : "你拍板：照推荐 \(chosen)")
        } else if r.larkClient != nil, !r.viaAI {
            c.decided = "飞书"
            c.steps.append("飞书线索够硬，自动定 \(chosen)")
        } else if r.viaAI {
            c.decided = "AI"
            c.steps.append("AI 很确定，自动定 \(chosen)")
        } else {
            c.decided = "规则"
            c.steps.append("规则有把握，自动定 \(chosen)")
        }
        return c
    }

    /// 没走批次推演（牌桌只是悬停预览）时：链条里只有「你亲手选的」这一步
    private func manualChain(chosen: String) -> FDChain {
        var c = FDChain()
        c.steps = ["你亲手选到 \(chosen)"]
        c.asked = true
        c.doubt = "系统没给推荐，你直接选的"
        c.decided = "手动"
        return c
    }

    private func short(_ s: String, _ n: Int = 14) -> String {
        s.count > n ? String(s.prefix(n)) + "…" : s
    }

    /// 左侧文件牌一次只看 6 张：保证正看的那个在窗口里
    private func normalizeWindow() {
        let rows = FDMapView.rootRows
        let maxStart = max(0, batch.count - rows)
        if focus < rootStart { rootStart = focus }
        if focus >= rootStart + rows { rootStart = focus - rows + 1 }
        rootStart = min(max(rootStart, 0), maxStart)
    }

    /// 给这批文件各起一份推演（先按文件名），之后后台逐个读正文、逐个问 AI
    private func startBatch(_ files: [URL], tags: Bool = true) {
        batchVia = ""
        batchStamp += 1
        batch = files.map { u in
            var it = BatchItem(url: u, name: FDTags.plainName(u.lastPathComponent),
                               isFolder: FDController.isFolder(u))
            it.route = route(name: it.name, content: nil, verdict: nil)
            return it
        }
        focus = 0
        rootStart = 0
        chosenCat = nil; chosenSub = nil
        hoverCat = nil; hoverSub = nil; hoverIdx = nil
        lastFileName = batch.first?.name
        lastContent = nil
        lastVerdict = nil
        lastPlanLabel = ""
        dragged = files
        llmBudget = 6
        if tags { startTagJobs(files) }
    }

    private func presentBatch() {
        if panel == nil { buildPanel() }
        guard let panel else { return }
        mapView?.resetPointer()
        refreshMap()
        placePanel()
        panel.orderFrontRegardless()
        hideAt = Date().addingTimeInterval(25)
        lastPresent = Date()
        FD.log("展示归类导图（\(batch.count) 个）：\(mapModel.routeText)")
    }

    /// 后台逐个识别：文件夹看里面装了什么，文件读正文；
    /// 规则没把握的先去飞书找相关文件与相似聊天记录，还不够明确再各问一次 AI（飞书线索一并给它）
    private func analyzeBatch() {
        let stamp = batchStamp
        let items = batch
        guard let first = items.first else { return }
        var e = FDMatcher.shared.explain(first.name)
        if items.count > 1 {
            e.lines.insert("▸ 这次拖了 \(items.count) 个，每个文件 / 文件夹单独识别归宿", at: 1)
        }
        e.lines.append(items.count > 1 ? "▸ 先按文件名各判一遍，再逐个读正文"
                                       : "→ 先按文件名判一遍，正在读正文")
        if FDLarkClues.available {
            e.lines.append("▸ 规则没把握的，去飞书找相关文件与相似聊天记录")
        }
        let anchor = panel?.frame ?? (NSScreen.main?.visibleFrame ?? .zero)
        thought.reset(lines: e.lines, beside: anchor)
        ensureCatVisible?()
        let corpus = FDMatcher.shared.snapshot()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var budget = 6          // 每次拖拽最多问 6 次模型，别一次拖一堆就把模型打满
            var larkBudget = FDLarkClues.budgetPerDrop
            let larkEnd = Date().addingTimeInterval(FDLarkClues.dropDeadline)
            for (i, it) in items.enumerated() {
                guard let self, self.batchStamp == stamp else { return }
                let text = it.isFolder ? FDText.folderOutline(it.url) : (i < 20 ? FDText.extract(it.url) : "")
                let body = text.count > 20 ? text : nil
                let decision = FDMatcher.shared.decide(it.name, content: body)
                var planLabel = ""
                if body != nil {
                    let plan = FDOrganize.plan(fileName: it.name, content: text, clientMatched: decision.client)
                    planLabel = "\(plan.category)/\(plan.sub)"
                }
                // 规则没把握 → 去飞书找相关文件与相似聊天记录
                var clues: FDLarkClues.Result?
                let r0 = self.route(name: it.name, content: body, verdict: nil)
                if !r0.clear, larkBudget > 0, Date() < larkEnd {
                    larkBudget -= 1
                    clues = FDLarkClues.lookup(name: it.name, content: body, corpus: corpus)
                    if let c = clues {
                        FD.log("飞书线索 \(it.name)：\(c.note)（\(String(format: "%.1f", c.seconds))s）")
                    }
                }
                let r1 = clues == nil ? r0 : self.route(name: it.name, content: body, verdict: nil, clues: clues)
                let askAI = body != nil && !r1.clear && decision.confidence != "强"
                    && FDLLM.available && budget > 0
                // 先把「规则 + 飞书线索」落到牌桌上，别让人干等模型
                DispatchQueue.main.async { [weak self] in
                    self?.applyAnalysis(i, text: text, verdict: nil, planLabel: planLabel,
                                        stamp: stamp, clues: clues, announce: !askAI)
                }
                guard askAI else { continue }
                budget -= 1
                let clients = FDMatcher.shared.slots(for: it.name, content: text)
                let allowed = Array(Set(FDLayout.categories.flatMap {
                    FDOrganize.allowedTargets(category: $0.name)
                }))
                let verdict = FDLLM.classify(fileName: it.name, content: text, clients: clients,
                                             allowed: allowed, hint: planLabel,
                                             lark: clues?.prompt ?? "")
                DispatchQueue.main.async { [weak self] in
                    self?.applyAnalysis(i, text: text, verdict: verdict, planLabel: planLabel,
                                        stamp: stamp, clues: clues)
                }
            }
        }
    }

    private func applyAnalysis(_ i: Int, text: String, verdict: FDLLM.Verdict?, planLabel: String, stamp: Int,
                               clues: FDLarkClues.Result? = nil, announce: Bool = true) {
        guard batchStamp == stamp, i < batch.count else { return }
        batch[i].content = text.isEmpty ? nil : text
        batch[i].verdict = verdict
        batch[i].planLabel = planLabel
        if let clues { batch[i].clues = clues }
        batch[i].route = route(name: batch[i].name, content: batch[i].content, verdict: verdict,
                               clues: batch[i].clues)
        let r = batch[i].route
        if let v = verdict {
            FD.log("AI \(batch[i].name) | 规则 \(planLabel) | AI \(v.category)/\(v.target) [\(v.confidence)]")
        }
        if i < 12, announce {
            if let c = clues, !c.queries.isEmpty {
                thought.enqueue(batch.count > 1 ? Array(c.lines.suffix(1)) : c.lines)
            }
            // 线索够硬时依据写「飞书线索」就够，证据明细在上面的线索行里
            let why = r.larkClient != nil ? "飞书线索" : r.reason
            var line = "→ \(i + 1). \(short(batch[i].name)) → \(batchLabel(r))（\(why)）"
            if let v = verdict {
                line += " · AI：\(v.category)\(v.target.isEmpty ? "" : "/\(v.target)")（\(v.confidence)）"
            }
            thought.enqueue([line])
        }
        guard awaitingChoice, batch[i].assigned == nil, r.clear else {
            if i == focus { refreshMap() }
            return
        }
        // 牌桌已经摆出来等补充：这一条后来读清了，直接按推荐定下
        batch[i].assigned = batchLabel(r)
        if i == focus {
            if advanceFocus() {
                refreshMap()
                let left = batch.filter { $0.assigned == nil }.count
                toast?("第 \(i + 1) 个读清了，按推荐定了 · 还剩 \(left) 个要选")
            } else {
                commitBatch()
            }
        } else {
            refreshMap()
            maybeFinish()
        }
    }

    /// 自检截图用：摆一批假文件（不碰真实文件），看多文件时的牌桌
    private func debugBatch(_ n: Int) {
        let names = ["SC139_低温起振失败分析.pdf", "BBPOS_硬件原理图_v2.pdf", "2026-12-08_周会纪要.md",
                     "SX126_驱动移植笔记.md", "体检报告_2026.pdf", "Quectel_对比测试.xlsx",
                     "认证_射频测试报告.pdf", "合同_2026年度.pdf", "教程_射频入门.pdf", "会议纪要_12月.md",
                     "个人_身份证扫描.pdf", "加急_客户问题.txt"]
        batch = names.prefix(n).map { nm in
            var it = BatchItem(url: URL(fileURLWithPath: "/tmp/" + nm), name: nm, isFolder: false)
            it.route = route(name: nm, content: nil, verdict: nil)
            return it
        }
        focus = n > FDMapView.rootRows ? n - 1 : 0
        rootStart = 0
        // 模拟：有把握的已按推荐定下，第 3 个是手动改过的，第 1 个还没定
        for i in batch.indices where i != 0 && batch[i].route.clear {
            batch[i].assigned = batchLabel(batch[i].route)
        }
        if batch.count > 2 { batch[2].byUser = true }
        chosenCat = nil; chosenSub = nil
        hoverCat = nil; hoverSub = nil; hoverIdx = nil
    }

    /// 自检：给一批文件 / 文件夹各推一遍归宿并打印（只推演，不归档、不动文件）
    /// `lark: true` 时规则没把握的会真去飞书找相关文件与相似聊天记录（只读）
    func debugPlan(_ files: [URL], lark: Bool = false) {
        startBatch(files, tags: false)
        let corpus = FDMatcher.shared.snapshot()
        var larkBudget = FDLarkClues.budgetPerDrop
        for (i, it) in batch.enumerated() {
            let text = it.isFolder ? FDText.folderOutline(it.url) : FDText.extract(it.url)
            let body = text.isEmpty ? nil : text
            var clues: FDLarkClues.Result?
            if lark, larkBudget > 0, !route(name: it.name, content: body, verdict: nil).clear {
                larkBudget -= 1
                clues = FDLarkClues.lookup(name: it.name, content: body, corpus: corpus)
            }
            let r = route(name: it.name, content: body, verdict: nil, clues: clues)
            print(String(format: "%2d. %@%@ → %@｜%@｜%@",
                         i + 1, (it.isFolder ? "📁 " : "") as NSString, it.name as NSString,
                         batchLabel(r) as NSString, r.reason as NSString,
                         (r.clear ? "有把握" : "没把握") as NSString))
            if let c = clues { print("    飞书：\(c.note)") }
        }
        let dests = Set(batch.map { batchLabel($0.route) })
        print("共 \(batch.count) 个文件 / 文件夹，\(dests.count) 种归宿：\(dests.sorted().joined(separator: "；"))")
        batch = []
    }

    /// 自检：给一个文件名 + 一份飞书线索，看推演链会怎么走（不碰真实文件）
    func debugRoute(name: String, content: String?, clues: FDLarkClues.Result?) -> String {
        let d = FDMatcher.shared.decide(name, content: content)
        let r = route(name: name, content: content, verdict: nil, clues: clues)
        return "\(r.category)/\(r.subFull)|\(r.reason)|\(r.clear ? "有把握" : "没把握")"
            + "|规则 \(d.client ?? "无") \(d.confidence)|\(r.larkNote)"
    }

    /// 豆包（办公模式）· 2026-12-11 自检：给一批文件 / 文件夹各推一遍归宿，打印判断链条（只推演，不归档、不动文件）
    /// 没把握的按「你照推荐拍板」演示；`lark: true` 时规则没把握的真去飞书找线索（只读）
    func debugChain(_ files: [URL], lark: Bool = false) {
        startBatch(files, tags: false)
        let corpus = FDMatcher.shared.snapshot()
        var larkBudget = FDLarkClues.budgetPerDrop
        for (i, it) in batch.enumerated() {
            let text = it.isFolder ? FDText.folderOutline(it.url) : FDText.extract(it.url)
            let body = text.isEmpty ? nil : text
            var clues: FDLarkClues.Result?
            if lark, larkBudget > 0, !route(name: it.name, content: body, verdict: nil).clear {
                larkBudget -= 1
                clues = FDLarkClues.lookup(name: it.name, content: body, corpus: corpus)
            }
            var item = it
            item.content = body
            item.clues = clues
            item.route = route(name: it.name, content: body, verdict: nil, clues: clues)
            let chosen = batchLabel(item.route)
            if !item.route.clear { item.byUser = true }      // 没把握的：演示「你照推荐拍板」
            let c = chain(for: item, chosen: chosen)
            print("\(i + 1). \(it.name) → \(chosen)｜\(c.decided)｜\(c.asked ? "问过你" : "有把握")"
                  + (c.doubt.isEmpty ? "" : "｜\(c.doubt)"))
            for s in c.steps { print("    · \(s)") }
        }
        batch = []
    }

    /// 归档。`chains` 按原路径带上判断链条（豆包（办公模式）· 2026-12-11）；记录里的「谁拍的板」以链条为准
    func commit(_ urls: [URL], to dir: URL, label: String, source: String = "规则",
                chains: [String: FDChain] = [:]) {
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
                    // 豆包（办公模式）· 2026-12-14：落地点如果就在监视目录里，记一笔别再认
                    FDWatchFolder.shared.noteFiled(dest)
                    let chain = chains[u.path]
                    FDArchiveLog.append(FDArchiveRecord(file: dest.lastPathComponent,
                                                        from: u.lastPathComponent, to: label,
                                                        fullPath: dest.path,
                                                        source: chain?.decided ?? source,
                                                        confidence: "", time: Date(),
                                                        chain: chain))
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
        guard !files.isEmpty else { return }
        physics?.fdMouthHold = 1.0
        dragInFlight = true

        if panel == nil { buildPanel() }
        let key = files.map { $0.lastPathComponent }.joined(separator: "|")
        // draggingUpdated 每秒会调几十次：还是这一批就只重摆牌桌，不重新起推演（免得把用户刚选的路线冲掉）
        let fresh = key != lastBatchKey || batch.isEmpty
        if fresh {
            lastBatchKey = key
            lastTraceKey = key
            startBatch(files)
        } else {
            dragged = files
            chosenCat = nil; chosenSub = nil
            hoverCat = nil; hoverSub = nil; hoverIdx = nil
        }
        presentBatch()
        if fresh { analyzeBatch() }
    }

    /// 归档后在思考面板末尾补结果
    func traceResult(_ line: String) {
        thought.enqueue([line])
    }

    func draggingEnded(physics: CatPhysics?) {
        physics?.fdMouthHold = 0
        lastTraceKey = ""
        ensureCatVisible?()
        watchForRelease()
    }

    /// 指针离开猫 ≠ 拖拽结束（用户可能正把文件往牌桌上拖）。
    /// 盯着鼠标左键：还按着就等着，真正松开后再收牌；最多等 10 分钟兜底。
    private func watchForRelease() {
        if releaseWatch != nil { return }
        let stamp = lastPresent
        var waited: TimeInterval = 0
        var saidHolding = false
        FD.log("拖拽收尾：等鼠标真正松开再收牌")
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            waited += 0.15
            // 两路取或：NSEvent 的按键状态 + CoreGraphics 的硬件状态，拖拽会话里也能认
            let holding = (NSEvent.pressedMouseButtons & 1) != 0
                || CGEventSource.buttonState(.combinedSessionState, button: .left)
            guard !holding || waited >= 600 else {
                if !saidHolding {
                    saidHolding = true
                    FD.log("鼠标还按着：牌桌先不收")
                }
                return
            }
            timer.invalidate()
            self.releaseWatch = nil
            self.dragInFlight = false
            FD.log(waited >= 600 ? "等了 10 分钟还没松开：强制收牌" : "鼠标已松开：0.6 秒后收牌")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                // 正在等用户补充归宿时不收牌；期间又摆了新牌也不收
                guard let self, !self.awaitingChoice, self.lastPresent == stamp else { return }
                self.dismiss()
            }
        }
        releaseWatch = t
        RunLoop.main.add(t, forMode: .common)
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
        let files = urls.filter { !FD.isSkin($0) }
        guard !files.isEmpty else {
            toast?("剪贴板里没有文件")
            return
        }
        anchorProvider?()
        if panel == nil { buildPanel() }
        lastBatchKey = files.map { $0.lastPathComponent }.joined(separator: "|")
        startBatch(files)
        presentBatch()
        analyzeBatch()
        toast?(files.count > 1 ? "已读取 \(files.count) 个文件 · 逐个识别，顺着导图选牌"
                               : "已读取 1 个文件 · 顺着导图选一张牌")
    }

}
