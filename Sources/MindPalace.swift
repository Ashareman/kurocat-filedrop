//
//  MindPalace.swift
//  双击猫头 → 思维宫殿：左侧双链星系图，右侧阅读窗。
//  首次打开做一次力学布局并存盘，以后位置固定。
//

import AppKit
import WebKit

// MARK: - 笔记

final class MPNote {
    let url: URL
    let rel: String
    let title: String
    let folder: String
    var out: [String] = []
    var inCount: Int = 0
    var pos: CGPoint = .zero
    var deg: Int { out.count + inCount }

    init(url: URL, rel: String, title: String, folder: String) {
        self.url = url; self.rel = rel; self.title = title; self.folder = folder
    }
}

// MARK: - 索引

final class MPIndex {
    static let shared = MPIndex()

    private(set) var notes: [MPNote] = []
    private(set) var byTitle: [String: Int] = [:]
    private(set) var folders: [String] = []
    private var built = false
    /// 读库那一刻的库内容指纹；库里加了 / 改了笔记，指纹就变
    private(set) var signature = ""

    /// 统一走 FD.vault（读 ~/.filedrop/vault.json），不要在这里另写死路径
    static var vault: URL { FD.vault }

    static var cacheFile: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/KuroCat")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("mindpalace.json")
    }

    func colorFor(folder: String) -> NSColor {
        let i = folders.firstIndex(of: folder) ?? 0
        return MPG.folderColor(folder)
    }

    func buildIfNeeded() {
        guard !built else { return }
        let fm = FileManager.default
        guard let en = fm.enumerator(at: MPIndex.vault,
                                     includingPropertiesForKeys: [.isRegularFileKey],
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return }
        var list: [MPNote] = []
        for case let u as URL in en {
            guard u.pathExtension.lowercased() == "md" else { continue }
            let path = u.path
            guard !path.contains("/.workbuddy/"), !path.contains("/filedrop/"),
                  !path.contains("/kurocat/"), !path.contains("/.obsidian/") else { continue }
            let rel = path.replacingOccurrences(of: MPIndex.vault.path + "/", with: "")
            let comps = rel.split(separator: "/").map(String.init)
            let folder = comps.count > 1 ? comps[0] : "(根)"
            let title = u.deletingPathExtension().lastPathComponent
            list.append(MPNote(url: u, rel: rel, title: title, folder: folder))
        }
        list.sort { $0.rel < $1.rel }

        var map: [String: Int] = [:]
        for (i, n) in list.enumerated() { map[n.title] = i }

        let linkRe = try! NSRegularExpression(pattern: #"\[\[([^\]\|#]+)"#)
        for n in list {
            guard let text = try? String(contentsOf: n.url, encoding: .utf8) else { continue }
            let ns = text as NSString
            var seen = Set<String>()
            linkRe.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
                guard let m else { return }
                var t = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if let slash = t.lastIndex(of: "/") { t = String(t[t.index(after: slash)...]) }
                if !t.isEmpty, t != n.title, !seen.contains(t) { seen.insert(t); n.out.append(t) }
            }
        }
        for n in list {
            for t in n.out { if let i = map[t] { list[i].inCount += 1 } }
        }

        notes = list
        byTitle = map
        var seenF = Set<String>()
        folders = list.compactMap { seenF.insert($0.folder).inserted ? $0.folder : nil }
        built = true
        signature = vaultSignature()
    }

    /// 库内容指纹：每篇笔记的路径 + 修改时间 + 大小，折叠成一个 64 位哈希
    func vaultSignature() -> String {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: MPIndex.vault,
                                     includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return "" }
        var h: UInt64 = 0xcbf29ce484222325
        func feed(_ s: String) { for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 } }
        for case let u as URL in en {
            guard u.pathExtension.lowercased() == "md" else { continue }
            let path = u.path
            guard !path.contains("/.workbuddy/"), !path.contains("/filedrop/"),
                  !path.contains("/kurocat/"), !path.contains("/.obsidian/") else { continue }
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let m = Int(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)
            feed("\(path)|\(m)|\(v?.fileSize ?? 0)\n")
        }
        return String(h, radix: 16)
    }

    /// 重新读库（库里加了 / 改了笔记时）。位置尽量沿用缓存，只给新笔记补布局
    func rebuild() {
        built = false
        notes = []
        byTitle = [:]
        folders = []
        MPCustomerIndex.shared.reset()
        buildIfNeeded()
        ensureLayout()
    }

    // MARK: 布局

    /// 首次：力学布局并存盘；之后直接读回
    /// 检索：标题 12 分、路径 4 分、正文 1 分；标题命中不足时再扫正文
    func search(_ q: String, limit: Int = 60) -> [Int] {
        let needle = q.lowercased().trimmingCharacters(in: .whitespaces)
        guard needle.count >= 1 else { return [] }
        var scored: [(i: Int, s: Int)] = []
        for (i, n) in notes.enumerated() {
            var sc = 0
            let t = n.title.lowercased()
            if t == needle { sc += 20 }
            else if t.contains(needle) { sc += 12 }
            if n.rel.lowercased().contains(needle) { sc += 4 }
            if sc > 0 { scored.append((i, sc)) }
        }
        if scored.count < 5 {
            // 正文兜底：只扫有潜力的，单文件 300KB 以内，最多 900 篇
            let cap = 300_000
            for (i, n) in notes.enumerated().prefix(900) {
                if scored.contains(where: { $0.i == i }) { continue }
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: n.url.path),
                      let size = attrs[.size] as? Int, size <= cap,
                      let text = try? String(contentsOf: n.url, encoding: .utf8) else { continue }
                let low = text.lowercased()
                if low.contains(needle) {
                    let hits = low.components(separatedBy: needle).count - 1
                    scored.append((i, min(9, 1 + hits / 2)))
                }
            }
        }
        return scored.sorted { $0.s > $1.s }.prefix(limit).map { $0.i }
    }

    /// 提问式检索：把整句拆成关键词，按命中词数排序（整句直接搜是搜不到东西的）
    func ask(_ q: String, limit: Int = 40) -> [Int] {
        let tokens = MPIndex.keywords(q)
        guard !tokens.isEmpty else { return search(q, limit: limit) }

        var scored: [(i: Int, s: Int)] = []
        for (i, n) in notes.enumerated() {
            var sc = 0
            let t = n.title.lowercased()
            let r = n.rel.lowercased()
            for k in tokens {
                if t.contains(k) { sc += 10 }
                if r.contains(k) { sc += 3 }
            }
            if sc > 0 { scored.append((i, sc)) }
        }

        // 标题没命中或结果太少时，补一轮正文
        if scored.count < 6 {
            for (i, n) in notes.enumerated().prefix(900) {
                if scored.contains(where: { $0.i == i }) { continue }
                guard let text = try? String(contentsOf: n.url, encoding: .utf8) else { continue }
                let low = text.lowercased()
                var hits = 0
                for k in tokens where low.contains(k) { hits += 1 }
                if hits >= max(1, tokens.count / 3) {
                    scored.append((i, hits * 2))
                }
            }
        }
        return scored.sorted { $0.s > $1.s }.prefix(limit).map { $0.i }
    }

    /// 拆词：英文按词，中文按 2 字滑窗 + 整段短词
    static func keywords(_ q: String) -> [String] {
        var out: Set<String> = []
        let low = q.lowercased()
        // 英文/数字
        for w in low.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let s = String(w)
            if s.count >= 2 { out.insert(s) }
        }
        // 中文：按非中文字符切开，取 2 字滑窗
        var run = ""
        func flush() {
            let chars = Array(run)
            if chars.count >= 2 {
                for i in 0..<(chars.count - 1) {
                    out.insert(String(chars[i...i + 1]))
                }
                if chars.count <= 6 { out.insert(run) }
            }
            run = ""
        }
        for ch in q {
            if ch.unicodeScalars.allSatisfy({ $0.value >= 0x4E00 && $0.value <= 0x9FFF }) {
                run.append(ch)
            } else {
                flush()
            }
        }
        flush()
        // 停用词
        let stop: Set<String> = ["怎么", "什么", "如何", "可以", "一个", "这个", "那个", "为什", "什么", "需要", "应该"]
        return out.filter { !stop.contains($0) }.map { $0 }
    }

    /// 命中片段：正文里 needle 周围 40 字
    /// 去掉 YAML frontmatter 和标题行，只留正文
    private func bodyOnly(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            if let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
                lines = Array(lines[(end + 1)...])
            }
        }
        lines.removeAll { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            return t.isEmpty || t.hasPrefix("#") || t.hasPrefix("tags:") || t.hasPrefix("title:")
        }
        return lines.joined(separator: "\n")
    }

    func snippet(_ n: MPNote, _ q: String, width: Int = 46) -> String {
        let needle = q.lowercased()
        guard let raw = try? String(contentsOf: n.url, encoding: .utf8) else { return "" }
        let text = bodyOnly(raw)
        guard !text.isEmpty else { return "" }
        let low = text.lowercased()
        guard let r = low.range(of: needle) else {
            return text.split(separator: "\n").first.map(String.init) ?? ""
        }
        let start = text.index(r.lowerBound, offsetBy: -width / 2, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(r.upperBound, offsetBy: width / 2, limitedBy: text.endIndex) ?? text.endIndex
        var out = String(text[start..<end]).replacingOccurrences(of: "\n", with: " ")
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return (start > text.startIndex ? "…" : "") + out + (end < text.endIndex ? "…" : "")
    }

    /// 布局版本：2 = 力学布局里加入「客户项目」边（客户枢纽 ↔ 相关笔记）
    ///             3 = 孤岛笔记（没有任何连线）改摆在外圈，不再被斥力推到天边
    ///             4 = 所有不与主网络相连的分量（孤岛、小对子、独立客户项目簇）统一摆到外圈
    /// 豆包（办公模式）· 2026-12-09：客户项目归纳
    static let layoutVersion = 4

    func index(of note: MPNote) -> Int? {
        notes.firstIndex { $0 === note }
    }

    func ensureLayout() {
        buildIfNeeded()
        MPCustomerIndex.shared.buildIfNeeded()
        guard !notes.isEmpty else { return }
        if let data = try? Data(contentsOf: MPIndex.cacheFile),
           let cached = try? JSONDecoder().decode([String: [Double]].self, from: data) {
            let ver = cached["__version__"]?.first ?? 1
            if ver < Double(MPIndex.layoutVersion) {
                FD.log("宫殿：布局版本 \(Int(ver)) → \(MPIndex.layoutVersion)，按客户项目重新布局")
                for n in notes { n.pos = randomOnCircle(for: n) }
                relax(iterations: 900)
                save()
                return
            }
            var missing = 0
            for n in notes {
                if let p = cached[n.rel], p.count == 2 {
                    n.pos = CGPoint(x: p[0], y: p[1])
                } else {
                    n.pos = randomOnCircle(for: n); missing += 1
                }
            }
            if missing == 0 {
                FD.log("宫殿：读到缓存 \(notes.count) 篇")
                return
            }
            FD.log("宫殿：缓存缺 \(missing) 篇，补布局")
            relax(iterations: 260)
            save()
            return
        }
        for n in notes { n.pos = randomOnCircle(for: n) }
        let t0 = Date()
        relax(iterations: 900)
        save()
        let e = notes.reduce(0) { $0 + $1.out.count }
        FD.log("宫殿：首次布局 \(notes.count) 篇 / \(e) 条边，耗时 \(String(format: "%.2f", Date().timeIntervalSince(t0)))s，已存盘")
    }

    private func randomOnCircle(for n: MPNote) -> CGPoint {
        let idx = folders.firstIndex(of: n.folder) ?? 0
        let base = Double(idx) / Double(max(folders.count, 1)) * 2 * .pi
        let jitter = Double.random(in: -0.25...0.25)
        let r = Double.random(in: 180...340)
        return CGPoint(x: cos(base + jitter) * r, y: sin(base + jitter) * r)
    }

    private func relax(iterations: Int) {
        let n = notes.count
        guard n > 1 else { return }
        var idx: [String: Int] = [:]
        for (i, x) in notes.enumerated() { idx[x.title] = i }
        var edges: [(Int, Int, Double)] = []
        for (i, x) in notes.enumerated() {
            for t in x.out { if let j = idx[t], j != i { edges.append((i, j, 1)) } }
        }
        // 客户项目边：枢纽 ↔ 成员，让同一个客户项目的笔记挨在一起
        if MPCustomerIndex.shared.isBuilt {
            for (a, b, w) in MPCustomerIndex.shared.projectEdges where a != b { edges.append((a, b, w)) }
        }

        let area = 1_600_000.0
        let k = sqrt(area / Double(n))
        var temp = k * 1.6
        let cool = pow(0.002, 1.0 / Double(iterations))

        for _ in 0..<iterations {
            var disp = [CGPoint](repeating: .zero, count: n)
            for i in 0..<n {
                for j in (i + 1)..<n {
                    var dx = notes[i].pos.x - notes[j].pos.x
                    var dy = notes[i].pos.y - notes[j].pos.y
                    var d2 = dx * dx + dy * dy
                    if d2 < 0.01 { dx = .random(in: -1...1); dy = .random(in: -1...1); d2 = 0.01 }
                    let d = sqrt(Double(d2))
                    let f = (k * k) / d
                    let ux = Double(dx) / d, uy = Double(dy) / d
                    disp[i].x += CGFloat(ux * f); disp[i].y += CGFloat(uy * f)
                    disp[j].x -= CGFloat(ux * f); disp[j].y -= CGFloat(uy * f)
                }
            }
            for (a, b, w) in edges {
                let dx = Double(notes[a].pos.x - notes[b].pos.x)
                let dy = Double(notes[a].pos.y - notes[b].pos.y)
                let d = max(sqrt(dx * dx + dy * dy), 0.01)
                let f = (d * d) / k * w
                let ux = dx / d, uy = dy / d
                disp[a].x -= CGFloat(ux * f); disp[a].y -= CGFloat(uy * f)
                disp[b].x += CGFloat(ux * f); disp[b].y += CGFloat(uy * f)
            }
            for i in 0..<n {
                // 同目录轻微聚拢，让七种颜色成团
                let fi = folders.firstIndex(of: notes[i].folder) ?? 0
                let base = Double(fi) / Double(max(folders.count, 1)) * 2 * .pi
                disp[i].x += CGFloat(cos(base) * 0.9)
                disp[i].y += CGFloat(sin(base) * 0.9)

                let len = hypot(disp[i].x, disp[i].y)
                if len > 0.001 {
                    let step = min(len, CGFloat(temp))
                    notes[i].pos.x += disp[i].x / len * step
                    notes[i].pos.y += disp[i].y / len * step
                }
            }
            temp *= CGFloat(cool)
        }
        packComponents(edges: edges)
    }

    /// 力学布局只能把「连成一片」的笔记收紧；其余连通分量（孤岛、小对子、独立的客户项目簇）
    /// 会被斥力一路推到天边（实测漂到 2 万单位外）。这里在 relax 之后：
    /// 最大的一片留在中心并居中，其余分量保持内部相对位置，按目录顺序摆到外圈（一圈放不下再绕一圈）。
    private func packComponents(edges: [(Int, Int, Double)]) {
        let n = notes.count
        var parent = Array(0..<n)
        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r { r = parent[r] }
            var c = x
            while parent[c] != r { let nx = parent[c]; parent[c] = r; c = nx }
            return r
        }
        for (a, b, _) in edges {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[ra] = rb }
        }
        var groups: [Int: [Int]] = [:]
        for i in 0..<n { groups[find(i), default: []].append(i) }
        let ordered = groups.values.sorted { $0.count > $1.count }
        guard let main = ordered.first else { return }

        func centroid(_ g: [Int]) -> CGPoint {
            var sx: CGFloat = 0, sy: CGFloat = 0
            for i in g { sx += notes[i].pos.x; sy += notes[i].pos.y }
            return CGPoint(x: sx / CGFloat(g.count), y: sy / CGFloat(g.count))
        }
        func radius(_ g: [Int], _ c: CGPoint) -> CGFloat {
            var r: CGFloat = 0
            for i in g { r = max(r, hypot(notes[i].pos.x - c.x, notes[i].pos.y - c.y)) }
            return r
        }

        let mc = centroid(main)
        for i in main { notes[i].pos.x -= mc.x; notes[i].pos.y -= mc.y }
        let base = max(radius(main, .zero), 400) + 160

        struct Part { let g: [Int]; let c: CGPoint; let r: CGFloat; let f: Int }
        let rest: [Part] = ordered.dropFirst().map { g in
            let c = centroid(g)
            let f = g.reduce(0) { $0 + (folders.firstIndex(of: notes[$1].folder) ?? 0) } / max(g.count, 1)
            return Part(g: g, c: c, r: radius(g, c), f: f)
        }.sorted { $0.f != $1.f ? $0.f < $1.f : $0.r > $1.r }

        let maxR = rest.map { $0.r }.max() ?? 0
        let gap: CGFloat = 46
        var ring = 0
        var angle: CGFloat = 0
        for part in rest {
            let ringBase = base + CGFloat(ring) * (2 * maxR + gap + 60)
            let need = (2 * part.r + gap) / (ringBase + part.r)
            if angle + need > 2 * .pi { ring += 1; angle = 0 }
            let R = base + CGFloat(ring) * (2 * maxR + gap + 60) + part.r
            let a = angle + need / 2
            angle += need
            let tx = cos(a) * R, ty = sin(a) * R
            for i in part.g {
                notes[i].pos.x += tx - part.c.x
                notes[i].pos.y += ty - part.c.y
            }
        }
    }

    func save() {
        var d: [String: [Double]] = [:]
        for n in notes { d[n.rel] = [Double(n.pos.x), Double(n.pos.y)] }
        d["__version__"] = [Double(MPIndex.layoutVersion)]
        if let data = try? JSONEncoder().encode(d) { try? data.write(to: MPIndex.cacheFile) }
    }

    func resetLayout() {
        try? FileManager.default.removeItem(at: MPIndex.cacheFile)
        MPCustomerIndex.shared.buildIfNeeded()
        for n in notes { n.pos = randomOnCircle(for: n) }
        let t0 = Date()
        relax(iterations: 900)
        save()
        let e = notes.reduce(0) { $0 + $1.out.count }
        FD.log("宫殿：首次布局 \(notes.count) 篇 / \(e) 条边，耗时 \(String(format: "%.2f", Date().timeIntervalSince(t0)))s，已存盘")
    }
}

// MARK: - 星系图

final class MPGraphView: NSView {
    var onSelect: ((MPNote?) -> Void)?
    var onOpenInObsidian: ((MPNote) -> Void)?
    var onHover: ((MPNote?) -> Void)?

    private var zoom: CGFloat = 0.55
    private var pan: CGPoint = .zero
    private var dragging = false
    private var lastPoint: CGPoint = .zero
    private var selected: Int?
    private var hovered: Int?
    private var query = ""

    /// 左边被客户信息面板盖住的宽度：聚焦客户项目时别把节点放到面板底下
    var leftInset: CGFloat = 0
    /// 当前聚焦的客户枢纽，以及它的项目成员
    private var focusHub: Int?
    private var cluster: Set<Int> = []

    private func isHub(_ i: Int) -> Bool {
        MPCustomerIndex.shared.isBuilt && MPCustomerIndex.shared.hubOf[i] != nil
    }

    private func hubLine(_ i: Int) -> String {
        MPCustomerIndex.shared.hubOf[i]?.line ?? "通用"
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func setZoomForDebug(_ z: CGFloat) {
        zoom = z
        needsDisplay = true
    }

    func setQuery(_ q: String) {
        query = q.lowercased()
        needsDisplay = true
    }

    /// 检索页：命中的节点 + 每条光线落到的位置（视图坐标，与 hits 一一对应）
    private var hits: [Int] = []
    private var anchors: [CGPoint] = []
    private var beamPhase: CGFloat = 0
    private var beamTimer: Timer?

    deinit { beamTimer?.invalidate() }

    func setHits(_ h: [Int], anchors a: [CGPoint]) {
        hits = h
        anchors = a
        if h.isEmpty {
            beamTimer?.invalidate(); beamTimer = nil
        } else if beamTimer == nil {
            beamTimer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.beamPhase += 0.06
                self.needsDisplay = true
            }
            RunLoop.main.add(beamTimer!, forMode: .common)
        }
        needsDisplay = true
    }

    /// 从若干起点到若干落点画线（聚合层复用）
    private func drawFan(_ segs: [(CGPoint, CGPoint, NSColor)]) {
        let pulse = 0.34 + 0.18 * (sin(beamPhase) * 0.5 + 0.5)
        for (from, to, col) in segs {
            let beam = NSBezierPath()
            beam.move(to: from)
            let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            beam.curve(to: to, controlPoint1: CGPoint(x: mid.x, y: from.y),
                       controlPoint2: CGPoint(x: mid.x, y: to.y))
            col.withAlphaComponent(pulse * 0.5).setStroke()
            beam.lineWidth = 1.4
            beam.stroke()
        }
    }

    /// 光线：从命中节点流向它的来源标签，带呼吸
    private func drawBeams(_ notes: [MPNote]) {
        guard !hits.isEmpty, !anchors.isEmpty else { return }
        let pulse = 0.34 + 0.18 * (sin(beamPhase) * 0.5 + 0.5)
        for (k, i) in hits.enumerated() {
            guard k < anchors.count, i < notes.count else { continue }
            let n = notes[i]
            let from = viewPoint(n.pos)
            let to = anchors[k]
            let base = color(for: n.folder)

            // 外层柔光
            let beam = NSBezierPath()
            beam.move(to: from)
            let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            beam.curve(to: to, controlPoint1: CGPoint(x: mid.x, y: from.y), controlPoint2: CGPoint(x: mid.x, y: to.y))
            base.withAlphaComponent(pulse * 0.55).setStroke()
            beam.lineWidth = 1.6
            beam.stroke()

            // 起点亮点
            base.withAlphaComponent(0.85).setFill()
            let r: CGFloat = 3.2
            NSBezierPath(ovalIn: NSRect(x: from.x - r, y: from.y - r, width: r * 2, height: r * 2)).fill()
        }
    }

    // MARK: 三级缩放（LOD）
    //
    //  zoom < 0.50  → 只看目录：按目录聚成球，球里写笔记数
    //  0.50–0.95    → 目录球打底 + 重点笔记（被引用多的）
    //  >= 0.95      → 全部笔记

    private struct Cluster {
        let folder: String
        let members: [Int]
        let center: CGPoint
        let count: Int
    }

    private func clusters() -> [Cluster] {
        let notes = MPIndex.shared.notes
        var bag: [String: [Int]] = [:]
        for (i, n) in notes.enumerated() { bag[n.folder, default: []].append(i) }
        return bag.map { folder, idxs -> Cluster in
            var cx: CGFloat = 0, cy: CGFloat = 0
            for i in idxs { cx += notes[i].pos.x; cy += notes[i].pos.y }
            let n = CGFloat(max(idxs.count, 1))
            return Cluster(folder: folder, members: idxs,
                           center: CGPoint(x: cx / n, y: cy / n), count: idxs.count)
        }
        .sorted { $0.count > $1.count }
    }

    private func clusterRadius(_ c: Cluster) -> CGFloat {
        (14 + 4.4 * sqrt(CGFloat(c.count))) * zoom
    }

    private func color(for folder: String) -> NSColor {
        let i = MPIndex.shared.folders.firstIndex(of: folder) ?? 0
        return MPG.folderColor(folder)
    }

    private func nodeRadius(_ i: Int) -> CGFloat {
        let n = MPIndex.shared.notes[i]
        let base = min(4 + CGFloat(n.deg) * 0.9, 15)
        return isHub(i) ? base + 5 : base   // 客户枢纽画大一圈
    }

    private func viewPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: bounds.midX + (p.x + pan.x) * zoom,
                y: bounds.midY + (p.y + pan.y) * zoom)
    }

    private func worldPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - bounds.midX) / zoom - pan.x,
                y: (p.y - bounds.midY) / zoom - pan.y)
    }

    private func noteAt(_ p: CGPoint) -> Int? {
        let w = worldPoint(p)
        var best: (Int, CGFloat)?
        for (i, n) in MPIndex.shared.notes.enumerated() {
            let d = hypot(n.pos.x - w.x, n.pos.y - w.y)
            let r = max(nodeRadius(i) / zoom, 14 / zoom)
            if d < r, best == nil || d < best!.1 { best = (i, d) }
        }
        return best?.0
    }

    override func draw(_ dirtyRect: NSRect) {
        // 液态玻璃：画布透明，直接透出玻璃底板
        let notes = MPIndex.shared.notes
        guard !notes.isEmpty else { return }

        // 网格底
        MPK.text3.withAlphaComponent(0.16).setStroke()
        let step: CGFloat = 60 * zoom
        if step > 8 {
            let grid = NSBezierPath()
            var x = bounds.minX + fmod(pan.x * zoom, step)
            while x < bounds.maxX { grid.move(to: CGPoint(x: x, y: 0)); grid.line(to: CGPoint(x: x, y: bounds.maxY)); x += step }
            var y = bounds.minY + fmod(pan.y * zoom, step)
            while y < bounds.maxY { grid.move(to: CGPoint(x: 0, y: y)); grid.line(to: CGPoint(x: bounds.maxX, y: y)); y += step }
            grid.lineWidth = 0.5
            grid.stroke()
        }

        let cl = clusters()

        // ── LOD 0：目录视图（按屏幕环形排布，不跟随缩放） ──
        // 聚焦某个客户项目时不走目录视图：要把这个项目的笔记和连线摆出来
        if zoom < 0.50, cluster.isEmpty {
            let cx = bounds.midX, cy = bounds.midY
            let ring = min(bounds.width, bounds.height) * 0.36
            // 按球的半径分配角度，大的占更多弧，避免互相压
            let radii = cl.map { 20 + 5.2 * sqrt(CGFloat($0.count)) }
            let totalR = max(radii.reduce(0, +), 1)
            var acc: CGFloat = 0
            for (k, c) in cl.enumerated() {
                let share = radii[k] / totalR
                let a = -CGFloat.pi / 2 + (acc + share / 2) * 2 * .pi
                acc += share
                let p = CGPoint(x: cx + cos(a) * ring, y: cy + sin(a) * ring * 0.86)
                let r = radii[k]
                let col = color(for: c.folder)

                col.withAlphaComponent(0.17).setFill()
                NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()
                col.withAlphaComponent(0.45).setStroke()
                let ringPath = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                ringPath.lineWidth = 1
                ringPath.stroke()

                // 命中该目录时点亮
                let hitFolders = Set(hits.compactMap { i -> String? in
                    i < MPIndex.shared.notes.count ? MPIndex.shared.notes[i].folder : nil
                })
                if hitFolders.contains(c.folder) {
                    MPK.accent.withAlphaComponent(0.9).setStroke()
                    let hi = NSBezierPath(ovalIn: NSRect(x: p.x - r - 3, y: p.y - r - 3,
                                                         width: r * 2 + 6, height: r * 2 + 6))
                    hi.lineWidth = 1.6
                    hi.stroke()
                }

                let cnt = NSAttributedString(string: "\(c.count)", attributes: [
                    .font: MPK.font(13, .medium),
                    .foregroundColor: MPK.text
                ])
                let cb = cnt.size()
                cnt.draw(at: NSPoint(x: p.x - cb.width / 2, y: p.y - cb.height / 2 + 1))

                let name = c.folder.replacingOccurrences(of: "_", with: " ")
                let nm = NSAttributedString(string: name, attributes: [
                    .font: MPK.font(11.5, .medium),
                    .foregroundColor: MPK.text2
                ])
                let nb = nm.size()
                nm.draw(at: NSPoint(x: p.x - nb.width / 2, y: p.y + r + 6))
            }

            // 标题：告诉用户现在是目录视图
            let tip = NSAttributedString(string: "目录视图 · \(cl.count) 个目录 / \(MPIndex.shared.notes.count) 篇 —— 滚轮放大看具体笔记", attributes: [
                .font: MPK.font(11),
                .foregroundColor: MPK.text3
            ])
            tip.draw(at: NSPoint(x: 20, y: bounds.maxY - 28))
            return
        }

        // 边（高倍率才画，低倍率画了也是糊的）
        var idx: [String: Int] = [:]
        for (i, n) in notes.enumerated() { idx[n.title] = i }
        let edges = NSBezierPath()
        for (i, n) in notes.enumerated() {
            let a = viewPoint(n.pos)
            for t in n.out {
                guard let j = idx[t] else { continue }
                let b = viewPoint(notes[j].pos)
                edges.move(to: a); edges.line(to: b)
            }
        }
        MPK.text3.withAlphaComponent(0.30).setStroke()
        edges.lineWidth = 0.7
        edges.stroke()

        drawBeams(notes)

        // LOD 1：目录球打底（淡淡的，提示分组）
        if zoom < 0.95 {
            for c in cl {
                let p = viewPoint(c.center)
                let r = clusterRadius(c)
                color(for: c.folder).withAlphaComponent(0.06).setFill()
                NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()
            }
        }

        // ── 客户项目：枢纽 ↔ 成员连线，聚焦时把这个项目圈出来 ──
        // 豆包（办公模式）· 2026-12-09
        if MPCustomerIndex.shared.isBuilt {
            if let hub = focusHub, let c = MPCustomerIndex.shared.hubOf[hub] {
                let col = MPCustomerLine.color(c.line)
                for m in c.strong + c.mentions + [hub] where m < notes.count {
                    let p = viewPoint(notes[m].pos)
                    let r = 46 * zoom
                    col.withAlphaComponent(0.06).setFill()
                    NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()
                }
            }
            for c in MPCustomerIndex.shared.customers {
                let focused = c.hub == focusHub
                guard focused || zoom >= 0.50 else { continue }   // 目录视图（<0.50）不画，放大到重点笔记这一档就画
                let a = viewPoint(notes[c.hub].pos)
                let col = MPCustomerLine.color(c.line)
                let strongPath = NSBezierPath()
                for m in c.strong where m < notes.count {
                    strongPath.move(to: a); strongPath.line(to: viewPoint(notes[m].pos))
                }
                col.withAlphaComponent(focused ? 0.85 : 0.30).setStroke()
                strongPath.lineWidth = focused ? 1.6 : 1.0
                strongPath.setLineDash([4, 4], count: 2, phase: 0)
                strongPath.stroke()
                if focused, !c.mentions.isEmpty {
                    let weakPath = NSBezierPath()
                    for m in c.mentions where m < notes.count {
                        weakPath.move(to: a); weakPath.line(to: viewPoint(notes[m].pos))
                    }
                    col.withAlphaComponent(0.35).setStroke()
                    weakPath.lineWidth = 1.0
                    weakPath.setLineDash([2, 5], count: 2, phase: 0)
                    weakPath.stroke()
                }
            }
        }

        // 节点
        for (i, n) in notes.enumerated() {
            let inCluster = cluster.contains(i)
            // LOD 1 只画重点笔记，其余留到放大后（客户枢纽与客户项目的成员例外）
            if zoom < 0.95, n.deg < 4, !isHub(i), i != selected, i != hovered, !hits.contains(i), !inCluster { continue }
            let p = viewPoint(n.pos)
            guard p.x > -60, p.x < bounds.maxX + 60, p.y > -60, p.y < bounds.maxY + 60 else { continue }
            let r = nodeRadius(i) * zoom
            let hit = !hits.isEmpty ? hits.contains(i) : (query.isEmpty ? true : n.title.lowercased().contains(query))
            var c = isHub(i) ? MPCustomerLine.color(hubLine(i)) : color(for: n.folder)
            if !hit { c = c.withAlphaComponent(hits.isEmpty ? 0.18 : 0.10) }
            if !cluster.isEmpty, !inCluster { c = c.withAlphaComponent(0.12) }
            if i == hovered { c = c.blended(withFraction: 0.35, of: .white) ?? c }
            c.setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()

            if isHub(i) {
                // 客户枢纽：外圈按产品线描边
                MPCustomerLine.color(hubLine(i))
                    .withAlphaComponent(cluster.isEmpty || inCluster ? 0.95 : 0.30).setStroke()
                let hubRing = NSBezierPath(ovalIn: NSRect(x: p.x - r - 4, y: p.y - r - 4,
                                                          width: r * 2 + 8, height: r * 2 + 8))
                hubRing.lineWidth = 1.6; hubRing.stroke()
            }

            if i == selected {
                MPK.text.setStroke()
                let ring = NSBezierPath(ovalIn: NSRect(x: p.x - r - 3.5, y: p.y - r - 3.5,
                                                       width: r * 2 + 7, height: r * 2 + 7))
                ring.lineWidth = 1.5; ring.stroke()
            }

        }

        // 标签单独一轮：客户枢纽先占位，再按被引用次数；互相重叠的直接不画
        var placed: [NSRect] = []
        let order = notes.enumerated()
            .filter { i, n in
                if i == selected || i == hovered || isHub(i) || cluster.contains(i) { return true }
                return zoom > 0.62 || n.deg >= 6
            }
            .sorted { lhs, rhs in
                let lh = isHub(lhs.offset), rh = isHub(rhs.offset)
                if lh != rh { return lh }
                return lhs.element.deg > rhs.element.deg
            }
        for (i, n) in order {
            let p = viewPoint(n.pos)
            guard p.x > -80, p.x < bounds.maxX + 80, p.y > -80, p.y < bounds.maxY + 80 else { continue }
            let r = nodeRadius(i) * zoom
            let hit = !hits.isEmpty ? hits.contains(i) : (query.isEmpty ? true : n.title.lowercased().contains(query))
            var text = n.title
            var font = NSFont.systemFont(ofSize: max(9, min(12.5, 11 * zoom)))
            var fg = MPK.text.withAlphaComponent(hit ? (i == selected ? 1.0 : 0.85) : 0.30)
            if isHub(i) {
                text = n.title.replacingOccurrences(of: "客户-", with: "") + " · " + hubLine(i)
                font = NSFont.systemFont(ofSize: max(10, min(13.5, 12 * zoom)), weight: .semibold)
                fg = MPCustomerLine.color(hubLine(i))
                    .withAlphaComponent(cluster.isEmpty || cluster.contains(i) ? 1.0 : 0.35)
            } else if text.count > 16 {
                text = String(text.prefix(15)) + "…"
            }
            let a: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: fg
            ]
            let str = NSAttributedString(string: text, attributes: a)
            let bb = str.boundingRect(with: NSSize(width: 240, height: 40),
                                      options: .usesLineFragmentOrigin)
            let box = NSRect(x: p.x - bb.width / 2 - 2, y: p.y + r + 2,
                             width: bb.width + 4, height: bb.height + 2)
            if i != selected && i != hovered {
                if placed.contains(where: { $0.intersects(box) }) { continue }
            }
            // 底板：让字从连线里脱出来
            let plate = box.insetBy(dx: -3, dy: -2)
            (hit ? MPK.pill : MPK.card).setFill()
            NSBezierPath(roundedRect: plate, xRadius: 7, yRadius: 7).fill()
            placed.append(box)
            str.draw(at: CGPoint(x: box.minX + 2, y: box.minY + 1))
        }

        drawLegend()
    }

    /// 图例：带圈大点 = 客户枢纽，颜色 = 产品线；虚线 = 同一客户项目
    private func drawLegend() {
        var x = leftInset + 14
        let y = bounds.maxY - 24
        for name in ["MCS", "MTC", "MBB", "AIC"] {
            let col = MPCustomerLine.color(name)
            col.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: x, y: y + 3, width: 9, height: 9))
            ring.lineWidth = 1.6
            ring.stroke()
            let s = NSAttributedString(string: name, attributes: [
                .font: MPK.font(10.5),
                .foregroundColor: MPK.text3
            ])
            s.draw(at: NSPoint(x: x + 13, y: y))
            x += 13 + s.size().width + 14
        }
        let tip = NSAttributedString(string: "带圈 = 客户枢纽 · 虚线 = 同一客户项目", attributes: [
            .font: MPK.font(10.5),
            .foregroundColor: MPK.text3
        ])
        tip.draw(at: NSPoint(x: x, y: y))
    }

    // MARK: 交互

    override func mouseDown(with event: NSEvent) {
        lastPoint = convert(event.locationInWindow, from: nil)
        dragging = false
        if event.clickCount == 2, let i = noteAt(lastPoint) {
            onOpenInObsidian?(MPIndex.shared.notes[i])
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !dragging, hypot(p.x - lastPoint.x, p.y - lastPoint.y) > 3 { dragging = true }
        if dragging {
            pan.x += (p.x - lastPoint.x) / zoom
            pan.y += (p.y - lastPoint.y) / zoom
            lastPoint = p
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !dragging {
            if let i = noteAt(p) {
                selected = i
                onSelect?(MPIndex.shared.notes[i])
            } else {
                selected = nil
                onSelect?(nil)
            }
            needsDisplay = true
        }
        dragging = false
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = noteAt(p)
        if i != hovered {
            hovered = i
            onHover?(i.map { MPIndex.shared.notes[$0] })
            needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let before = worldPoint(p)
        let f = event.hasPreciseScrollingDeltas ? 1 + event.scrollingDeltaY * 0.01
                                                : 1 + event.scrollingDeltaY * 0.06
        zoom = min(2.6, max(0.18, zoom * f))
        let after = worldPoint(p)
        pan.x += after.x - before.x
        pan.y += after.y - before.y
        needsDisplay = true
    }

    func focus(_ n: MPNote) {
        pan.x = -n.pos.x
        pan.y = -n.pos.y
        needsDisplay = true
    }

    // MARK: 客户项目（豆包（办公模式）· 2026-12-09）

    /// 面板或外部调用：选中一篇笔记；选中客户枢纽时顺带点亮它的项目
    func selectNote(_ i: Int, focusCluster: Bool) {
        guard i >= 0, i < MPIndex.shared.notes.count else { return }
        selected = i
        if MPCustomerIndex.shared.isBuilt, MPCustomerIndex.shared.hubOf[i] != nil {
            focusHub = i
            cluster = MPCustomerIndex.shared.cluster(of: i)
        } else {
            focusHub = nil
            cluster = []
        }
        if focusCluster, !cluster.isEmpty { fitCluster(Array(cluster)) }
        needsDisplay = true
    }

    /// 取消客户聚焦（面板回到总览时用）
    /// 库重读后，旧的下标全部作废
    func resetAfterRebuild() {
        selected = nil
        hovered = nil
        focusHub = nil
        cluster = []
        hits = []
        needsDisplay = true
    }
    func setFocusHub(_ hub: Int?) {
        if let hub {
            selectNote(hub, focusCluster: false)
        } else {
            focusHub = nil
            cluster = []
            needsDisplay = true
        }
    }

    /// 把一个客户项目的全部节点框进可视区（左边让出信息面板的宽度）
    func fitCluster(_ idxs: [Int]) {
        let notes = MPIndex.shared.notes
        // 核心 = 客户枢纽 + 强相关；正文提及的笔记离得远，只在不太离谱时才纳入取景
        var core = idxs
        var weak: [Int] = []
        if let hub = focusHub, let c = MPCustomerIndex.shared.hubOf[hub] {
            core = ([hub] + c.strong).filter { $0 < notes.count }
            weak = c.mentions.filter { $0 < notes.count }
        }
        func bbox(_ list: [Int]) -> (CGFloat, CGFloat, CGFloat, CGFloat)? {
            var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
            var minY = minX, maxY = maxX
            for i in list {
                let p = notes[i].pos
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            return minX <= maxX ? (minX, minY, maxX, maxY) : nil
        }
        guard var (minX, minY, maxX, maxY) = bbox(core) ?? bbox(idxs) else { return }
        let cw = max(maxX - minX, 160), ch = max(maxY - minY, 160)
        for i in weak {
            let p = notes[i].pos
            let nx0 = min(minX, p.x), nx1 = max(maxX, p.x), ny0 = min(minY, p.y), ny1 = max(maxY, p.y)
            if nx1 - nx0 <= cw * 1.5, ny1 - ny0 <= ch * 1.5 { minX = nx0; maxX = nx1; minY = ny0; maxY = ny1 }
        }
        let w = max(maxX - minX, 160), h = max(maxY - minY, 160)
        let availW = max(bounds.width - leftInset - 48, 120)
        let availH = max(bounds.height - 70, 120)
        zoom = min(2.0, max(0.36, min(availW / w, availH / h)))
        pan.x = (leftInset + availW / 2 - bounds.midX) / zoom - (minX + maxX) / 2
        pan.y = -(minY + maxY) / 2
        FD.log("宫殿：聚焦客户项目 \(idxs.count) 个节点（核心 \(core.count)）bbox=(\(Int(minX)),\(Int(minY)))–(\(Int(maxX)),\(Int(maxY))) zoom=\(String(format: "%.2f", zoom))")
        needsDisplay = true
    }
}

// MARK: - Markdown 渲染

enum MDRender {
    static func inline(_ s: String, size: CGFloat, color: NSColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var i = s.startIndex
        let base = NSFont.systemFont(ofSize: size)
        while i < s.endIndex {
            let rest = s[i...]
            if rest.hasPrefix("**"), let end = rest.dropFirst(2).range(of: "**") {
                let t = String(rest.dropFirst(2)[..<end.lowerBound])
                out.append(NSAttributedString(string: t, attributes: [
                    .font: NSFont.boldSystemFont(ofSize: size), .foregroundColor: color]))
                i = end.upperBound
            } else if rest.hasPrefix("`"), let end = rest.dropFirst().firstIndex(of: "`") {
                let t = String(rest.dropFirst()[..<end])
                out.append(NSAttributedString(string: t, attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: size - 0.5, weight: .regular),
                    .foregroundColor: MPK.cyan,
                    .backgroundColor: NSColor(white: 0, alpha: 0.06)]))
                i = s.index(after: end)
            } else if rest.hasPrefix("[["), let end = rest.range(of: "]]") {
                var t = String(rest.dropFirst(2)[..<end.lowerBound])
                if let bar = t.firstIndex(of: "|") { t = String(t[t.index(after: bar)...]) }
                out.append(NSAttributedString(string: t, attributes: [
                    .font: base, .foregroundColor: MPK.accent,
                    .underlineStyle: NSUnderlineStyle.single.rawValue]))
                i = end.upperBound
            } else {
                out.append(NSAttributedString(string: String(s[i]), attributes: [
                    .font: base, .foregroundColor: color]))
                i = s.index(after: i)
            }
        }
        return out
    }

    static func render(_ text: String, width: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let body = MPK.text
        let dim = MPK.text2
        let faint = MPK.text3

        var lines = text.components(separatedBy: "\n")

        // ---- YAML frontmatter：抽成一行元信息 ----
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---",
           let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            var meta: [String] = []
            for l in lines[1..<close] {
                let t = l.trimmingCharacters(in: .whitespaces)
                guard let c = t.firstIndex(of: ":") else { continue }
                let k = String(t[..<c]).trimmingCharacters(in: .whitespaces)
                let v = String(t[t.index(after: c)...]).trimmingCharacters(in: .whitespaces)
                if v.isEmpty { continue }
                if ["type", "status", "updated", "product_line", "title"].contains(k) {
                    meta.append("\(k)  \(v)")
                }
            }
            if !meta.isEmpty {
                out.append(NSAttributedString(string: meta.joined(separator: "   ·   ") + "\n", attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular),
                    .foregroundColor: faint]))
                out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 8)]))
            }
            lines = Array(lines[(close + 1)...])
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            i += 1

            if line.hasPrefix("```") {
                var code: [String] = []
                while i < lines.count, !lines[i].hasPrefix("```") { code.append(lines[i]); i += 1 }
                if i < lines.count { i += 1 }
                for c in code {
                    out.append(NSAttributedString(string: c + "\n", attributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                        .foregroundColor: MPK.cyan,
                        .backgroundColor: NSColor(white: 0, alpha: 0.05)]))
                }
                out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 6)]))
                continue
            }

            // ---- 表格：对齐成列，去掉分隔行 ----
            if line.hasPrefix("|") {
                var rows: [[String]] = []
                var j = i - 1
                while j < lines.count, lines[j].hasPrefix("|") {
                    let cells = lines[j].split(separator: "|", omittingEmptySubsequences: false)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !($0.isEmpty && false) }
                    let raw = Array(cells.dropFirst().dropLast())
                    let isSep = raw.allSatisfy { $0.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " } && !$0.isEmpty }
                    if !isSep, !raw.isEmpty { rows.append(raw) }
                    j += 1
                }
                i = j
                if !rows.isEmpty {
                    let cols = rows.map { $0.count }.max() ?? 0
                    var widths = [Int](repeating: 0, count: cols)
                    for r in rows { for (c, v) in r.enumerated() where c < cols { widths[c] = max(widths[c], min(v.count, 22)) } }
                    for (ri, r) in rows.enumerated() {
                        var line = ""
                        for c in 0..<cols {
                            var v = c < r.count ? r[c] : ""
                            if v.count > 22 { v = String(v.prefix(21)) + "…" }
                            let pad = widths[c] - v.count
                            line += v + String(repeating: " ", count: max(0, pad)) + "  "
                        }
                        let isHead = ri == 0
                        out.append(NSAttributedString(string: line.trimmingCharacters(in: .whitespaces) + "\n", attributes: [
                            .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: isHead ? .semibold : .regular),
                            .foregroundColor: isHead ? body : dim]))
                    }
                    out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 6)]))
                }
                continue
            }

            if line.isEmpty {
                out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 7)]))
                continue
            }
            if let m = line.range(of: #"^#{1,6} "#, options: .regularExpression) {
                let level = line.prefix(while: { $0 == "#" }).count
                let t = String(line[m.upperBound...])
                let size: CGFloat = [21, 17.5, 15, 13.8, 13, 12.5][min(level, 6) - 1]
                out.append(inline(t, size: size, color: MPK.text))
                out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 6)]))
                continue
            }
            if line.hasPrefix("> ") {
                out.append(NSAttributedString(string: "│ " + String(line.dropFirst(2)) + "\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: dim]))
                continue
            }
            if line.range(of: #"^\s*[-*+] "#, options: .regularExpression) != nil {
                let t = line.replacingOccurrences(of: #"^\s*[-*+] "#, with: "", options: .regularExpression)
                let indent = line.prefix(while: { $0 == " " }).count / 2
                out.append(NSAttributedString(string: String(repeating: "    ", count: indent) + "•  ", attributes: [
                    .font: NSFont.systemFont(ofSize: 13), .foregroundColor: dim]))
                out.append(inline(t, size: 13, color: body))
                out.append(NSAttributedString(string: "\n"))
                continue
            }
            if line.range(of: #"^---+$"#, options: .regularExpression) != nil {
                out.append(NSAttributedString(string: "─" .padding(toLength: 40, withPad: "─", startingAt: 0) + "\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 9), .foregroundColor: MPK.line2]))
                continue
            }
            out.append(inline(line, size: 13, color: body))
            out.append(NSAttributedString(string: "\n"))
        }

        let ps = NSMutableParagraphStyle()
        ps.lineSpacing = 3.5
        ps.paragraphSpacing = 1.5
        out.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: out.length))
        return out
    }
}

// MARK: - 窗口

/// 豆包（办公模式）· 2026-12-14：思维宫殿是一个单独的普通窗口。
/// 原来是 NSPanel —— NSPanel 默认 hidesOnDeactivate = true，一切到别的应用就自动隐藏（用户反馈「总是会自动消失」）。
final class MPWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    var onEsc: (() -> Void)?
    /// 点红色关闭按钮：走和 Esc 一样的收尾（停掉计时器等）
    var onClose: (() -> Void)?

    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        // 切到别的应用不自动隐藏；关掉后窗口对象留在手里、不被系统释放（NSWindow 默认会释放，点红色按钮就崩）
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEsc?(); return }
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) { onEsc?() }
    override func close() {
        onClose?()
        super.close()
    }
}

/// 豆包（办公模式）· 2026-12-14：窗口自检（只建一个空窗口，不碰任何状态）
enum MPWindowSelfTest {
    static func run() -> Bool {
        var ok = 0, bad = 0
        func check(_ c: Bool, _ what: String) {
            if c { ok += 1; print("PASS  \(what)") } else { bad += 1; print("FAIL  \(what)") }
        }
        let w = MPWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                         styleMask: [.titled, .fullSizeContentView, .closable, .resizable],
                         backing: .buffered, defer: false)
        check(!w.isKind(of: NSPanel.self), "思维宫殿是普通窗口（不是 NSPanel）")
        check(!w.hidesOnDeactivate, "切到别的应用不会自动隐藏")
        check(!w.isReleasedWhenClosed, "关掉后窗口对象不会被系统释放")
        check(w.canBecomeKey, "能拿到键盘焦点")
        check(w.styleMask.contains(.closable) && w.styleMask.contains(.resizable), "可关闭、可缩放")
        var closed = 0
        w.onClose = { closed += 1 }
        w.close()
        check(closed == 1, "点关闭按钮走统一的收尾")
        // 豆包（办公模式）· 2026-12-14：三个浮窗也必须不透明（快速存待办面板 / 处理结论弹窗 / 剪藏气泡）
        FDQuickTodoPanel.shared.debugBuild()
        check(FDQuickTodoPanel.shared.debugFillAlpha >= 0.999, "快速存待办面板的底板不透明")
        FDConclusionPanel.shared.debugBuild()
        check(FDConclusionPanel.shared.debugFillAlpha >= 0.999, "处理结论弹窗的底板不透明")
        let bubble = FDClipBubble()
        bubble.build()
        check(bubble.debugFillAlpha >= 0.999, "剪藏气泡的底板不透明")
        print("窗口自检：\(ok) 项通过，\(bad) 项失败")
        return bad == 0
    }
}

// MARK: - 控制器

final class MindPalace: NSObject, NSTextViewDelegate, WKNavigationDelegate {
    static let shared = MindPalace()

    private var panel: MPWindow?
    private var tagsObserver: NSObjectProtocol?
    private var skinObserver: NSObjectProtocol?
    /// 豆包（办公模式）· 2026-12-14：应用是不是刚刚才被激活（点猫 / 按快捷键）—— 用来区分双击猫头是「收起」还是「拿到前面」
    private var justActivated = false
    private var activationSeq = 0

    override init() {
        super.init()
        // 豆包（办公模式）· 2026-12-11：皮肤模板换了 → 宫殿整个重搭一遍（token 都是搭建时读的）
        skinObserver = NotificationCenter.default.addObserver(forName: .mpSkinChanged, object: nil, queue: .main) { [weak self] _ in
            self?.applySkinChange()
        }
        // 豆包（办公模式）· 2026-12-14：宫殿现在是单独窗口，切到别的应用也不再消失。
        // 刚被激活后的 2 秒内双击猫头 = 把已经开着的宫殿拿到前面，而不是关掉它。
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.activationSeq += 1
            let seq = self.activationSeq
            self.justActivated = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.activationSeq == seq else { return }
                self.justActivated = false
            }
        }
    }

    /// 换皮肤模板：拆掉旧窗口重搭，停在原来那一页、原来的位置
    func applySkinChange() { rebuildPalace() }

    /// 拆掉旧窗口重搭，停在原来那一页、原来的位置、原来的选中项。
    /// 换皮肤、看板风切深浅 / 切风格都走这里 —— token 都是搭建时读的，改了必须重搭。
    /// 豆包（办公模式）· 2026-12-17：原来只带页签与搜索框；现在把知识库页的状态（视图 / 选中 / 筛选）一起带走，
    /// 并且重搭后让图谱重新读一遍数据（否则新图谱是空的）。
    private func rebuildPalace() {
        let wasOpen = isOpen
        let tab = modeControl?.selectedSegment ?? 1
        let frame = panel?.frame
        let q = search?.stringValue ?? ""
        let ask = askInput?.string ?? ""
        let view = kbView, sideMode = kbSideMode, hub = customerHub, note = kbSelectedNote, day = kbDaySelected
        let folder = kbFolder, type = kbType, cluster = kbCluster, tag = kbTag
        close()
        if let o = tagsObserver { NotificationCenter.default.removeObserver(o); tagsObserver = nil }
        searchGraph?.setHits([], anchors: [])
        panel?.contentView = nil
        panel = nil
        guard wasOpen else { return }
        kbLoaded = false
        build()
        if let frame { panel?.setFrame(frame, display: true) }
        kbView = view; kbSideMode = sideMode; customerHub = hub; kbSelectedNote = note; kbDaySelected = day
        kbFolder = folder; kbType = type; kbCluster = cluster; kbTag = tag
        if !q.isEmpty { search?.stringValue = q }
        selectTab(tab, animated: false)
        if tab == 0 {
            kbGraph?.restoreSelection(hub ?? note)
            kbRefreshDash()
        }
        if tab == 0, view == "search" {
            askInput?.string = ask
            askPlaceholder?.isHidden = !ask.isEmpty
        }
        panel?.makeKeyAndOrderFront(nil)
    }

    /// 系统控件（搜索框 / 输入框）按当前页的外观画：知识库页开着看板风就跟看板风的深浅，别的页跟皮肤
    private func applyPanelAppearance() {
        let onKB = (modeControl?.selectedSegment ?? 0) == 0
        let dark = (MPDash.on && onKB) ? MPDash.dark : MPSkin.active.isDark
        panel?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        kbTopShade?.isHidden = !(MPDash.on && onKB && MPDash.dark)
    }
    private var search: NSSearchField?
    private var searchBox: NSView?
    private var searchGraph: MPGraphView?
    private var hitList: MPHitList?
    private var tutorBox: NSView?
    private var tutorWeb: WKWebView?
    private var tutorStatus: NSTextField?
    private var tutorGate: NSView?
    private var askInput: NSTextView?
    private var askScroll: NSScrollView?
    private var askPlaceholder: NSTextField?
    private var answerText: NSTextView?
    private var answerScroll: NSScrollView?
    private var answerSeq = 0
    private var lastAnswerQuery = ""
    private var meta: NSTextField?
    private var noteLink: NSTextField?

    var isOpen: Bool { panel?.isVisible ?? false }

    /// 双击猫头 / 快捷键：没开就打开；开着但在后面（比如刚切去过别的应用）就拿到前面来；已经在最前面再点一次才收起
    func toggle() {
        let wasJustActivated = justActivated
        justActivated = false
        guard let panel, panel.isVisible else { open(); return }
        let front = NSApp.isActive && (panel.isKeyWindow || panel.isMainWindow)
        if front && !wasJustActivated { close() } else { raise() }
    }

    /// 已经开着：只拿到前面，不动当前页签
    private func raise() {
        guard let panel else { return }
        NSApp.activate(ignoringOtherApps: true)
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.makeKeyAndOrderFront(nil)
    }

    func open() {
        if panel == nil { build() }
        guard let panel else { return }
        NSApp.activate(ignoringOtherApps: true)
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.makeKeyAndOrderFront(nil)
        // 双击猫头就是要归类，默认落在「归位」这一页
        selectFiling()
    }

    func close() {
        stopKnowledgeWatch()
        kbGraph?.stopTimers()
        kbStopDemo()
        (todoBox as? MPTodoPage)?.stop()
        panel?.orderOut(nil)
    }

    /// 自检用：把整窗渲染成 PNG
    func snapshot(to path: String) {
        guard let v = panel?.contentView else { return }
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
            FD.log("宫殿快照 → \(path)")
        }
    }

    private var modeControl: MPModeTabs?
    private var searchWell: MPGlassWell?
    /// 豆包（办公模式）· 2026-12-16：知识库页里检索视图的外框（页签栏和状态条之间），buildKnowledgePage 里算
    private var kbMidH: CGFloat = 0
    private var kbStatusH: CGFloat = 0
    /// 知识库页开着、且停在检索视图里
    private var searchViewActive: Bool { (modeControl?.selectedSegment ?? 0) == 0 && kbView == "search" }
    /// 自检用：只算命中、摆来源，不去问模型拼答案
    private var suppressAnswer = false
    private var relayoutButton: NSButton?
    private var customerButton: NSButton?
    private var notesBox: NSView?
    /// 豆包（办公模式）· 2026-12-17：看板风切到深色时压在顶栏上的一层深色（只在知识库页出现，切到别的页签自动让开）
    private var kbTopShade: NSView?
    /// 当前选中的客户枢纽（知识库页左栏 / 抽屉 / 图谱共用）
    private var customerHub: Int?
    private var filingBox: NSView?
    /// 豆包（办公模式）· 2026-12-11：「待办」页（时钟 + 倒计时 + 剪藏待办清单）
    private var todoBox: NSView?
    /// 豆包（办公模式）· 2026-12-16：归位页左边的目录浏览器（目录栏 + 当前目录内容 + 信息条）
    private var filingBrowser: MPFilingBrowserView?
    /// 豆包（办公模式）· 2026-12-16：归位流水顶上的筛选条（正在只看哪个目录 / 哪种来源）
    private var filingFilterBar: MPFilingFilterBar?
    private var filingList: MPFilingList?
    private var filingScroll: NSScrollView?
    private var filingRecords: [FDArchiveRecord] = []
    /// 豆包（办公模式）· 2026-12-11：归位页右上角的判断链条统计（手动比例 / 谁拍的板 / 优化建议）
    private var filingStats: MPFilingStatsView?
    /// 豆包（办公模式）· 2026-12-17：归位页顶上的监视目录设置（指定目录存进去就自动归位）
    private var filingWatch: MPFilingWatchView?

    private func build() {
        let w: CGFloat = 1320, h: CGFloat = 820
        let p = MPWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                         styleMask: [.titled, .fullSizeContentView, .closable, .resizable],
                         backing: .buffered, defer: false)
        p.title = "思维宫殿"
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isMovableByWindowBackground = true
        // 豆包（办公模式）· 2026-12-11：液态玻璃皮肤 —— 窗口本身透明，圆角与玻璃底板交给 MPGlassBackdrop
        p.backgroundColor = .clear
        p.isOpaque = false
        p.onEsc = { [weak self] in self?.close() }
        p.minSize = NSSize(width: 980, height: 620)
        // 豆包（办公模式）· 2026-12-11：外观跟着皮肤模板走（浅色玻璃 / 深色玻璃），系统控件按对应外观画
        p.appearance = NSAppearance(named: MPSkin.active.isDark ? .darkAqua : .aqua)
        p.onClose = { [weak self] in self?.close() }
        // 豆包（办公模式）· 2026-12-14：单独的窗口 —— 记住上次的位置和大小；第一次打开才居中
        if !p.setFrameUsingName("KuroCat.MindPalace") { p.center() }
        _ = p.setFrameAutosaveName("KuroCat.MindPalace")

        let root = MPGlassBackdrop(frame: NSRect(x: 0, y: 0, width: w, height: h))
        root.autoresizingMask = [.width, .height]

        // 顶栏
        let top = NSView(frame: NSRect(x: 0, y: h - 52, width: w, height: 52))
        top.autoresizingMask = [.width, .minYMargin]

        let title = NSTextField(labelWithString: "思维宫殿")
        title.font = EHT.mono(15, .semibold)
        title.textColor = EHT.bright
        title.frame = NSRect(x: 86, y: 16, width: 100, height: 20)
        top.addSubview(title)

        // 豆包（办公模式）· 2026-12-11：页签换成 LiquidGlass-Vue 的胶囊槽 + 白色滑块（弹簧滑动）
        // 豆包（办公模式）· 2026-12-16：检索不再单独开一页，并进知识库页当一个视图；顶栏剩四个页签
        let tabs = MPModeTabs(labels: ["知识库", "归位", "导师", "待办"])
        tabs.frame = NSRect(x: 186, y: 10, width: tabs.frame.width, height: 32)
        tabs.onChange = { [weak self] i in self?.applyMode(i) }
        top.addSubview(tabs)
        modeControl = tabs

        let sBox = MPGlassWell(frame: NSRect(x: 520, y: 10, width: 206, height: 32))
        let sf = NSSearchField(frame: .zero)
        sBox.embed(sf)
        sf.font = MPG.font(12.5)
        sf.placeholderString = "搜笔记名"
        sf.target = self
        sf.action = #selector(searchChanged)
        sf.sendsSearchStringImmediately = true
        top.addSubview(sBox)
        search = sf
        searchWell = sBox

        let count = NSTextField(labelWithString: "")
        count.font = NSFont.systemFont(ofSize: 11)
        count.textColor = MPG.text3
        count.frame = NSRect(x: 736, y: 17, width: 232, height: 18)
        count.autoresizingMask = [.width]
        top.addSubview(count)
        meta = count

        let relayout = NSButton(title: "重新布局", target: self, action: #selector(relayout))
        relayout.bezelStyle = .inline
        relayout.controlSize = .small
        relayout.frame = NSRect(x: w - 110, y: 14, width: 90, height: 24)
        relayout.autoresizingMask = [.minXMargin]
        MPGlass.pillButton(relayout, height: 24)
        top.addSubview(relayout)
        relayoutButton = relayout

        // 豆包（办公模式）· 2026-12-09：顶栏「客户项目」按钮已去掉，
        // 客户信息改由知识库页右侧抽屉承载（旧的 toggleCustomerPanel 一并删除）

        // 豆包（办公模式）· 2026-12-17：看板风切到深色时顶栏也跟着压暗 —— 浅色渐变顶栏配深色页很跳。
        // 垫在顶栏控件下面（背景板之上），默认藏着，由 applyPanelAppearance() 按「知识库页 + 深色」决定显不显。
        let kbShade = NSView(frame: NSRect(x: 0, y: h - 52, width: w, height: 52))
        kbShade.autoresizingMask = [.width, .minYMargin]
        kbShade.wantsLayer = true
        kbShade.layer?.backgroundColor = MPDash.base.cgColor
        kbShade.isHidden = true
        root.addSubview(kbShade)
        kbTopShade = kbShade

        root.addSubview(top)

        let bodyH = h - 52

        // ── 知识库模式（Event Horizon 风格重画 · 豆包（办公模式）· 2026-12-09）──
        let gw = w * 0.575
        let nb = NSView(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
        nb.autoresizingMask = [.width, .height]
        buildKnowledgePage(nb, w: w, h: h, bodyH: bodyH)
        root.addSubview(nb)
        notesBox = nb

        // ── 归位模式 ──
        // 豆包（办公模式）· 2026-12-16：三栏按比例摆（MPFilingColumns），不靠 autoresizingMask ——
        // 宫殿会记住上次的大小，窗口比建的时候宽时浏览器会压到右栏上。
        let fb = MPFilingColumns(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
        fb.autoresizingMask = [.width, .height]
        fb.isHidden = true

        // 豆包（办公模式）· 2026-12-16：左边是「目录浏览器」—— 左边目录栏、中间当前目录的内容（卡片 / 列表、
        // 面包屑、搜索、排序、选中目录的信息），点哪个目录右边的流水就只看它的归位记录。
        // 2026-12-16 早些时候做的「档案室」（滑动档案盒）和更早的目录星系放射图都已移除。
        let rw = (w * 0.63).rounded()
        // 豆包（办公模式）· 2026-12-17：监视目录（选一个目录，存进去就自动归位）的设置放在归位页顶上，
        // 从设置页挪过来的；浏览器让出这一条的高度。
        let watchH = MPFilingWatchView.height
        let watchView = MPFilingWatchView(frame: NSRect(x: 0, y: bodyH - watchH, width: rw, height: watchH))
        watchView.autoresizingMask = []
        watchView.onChanged = { [weak self] in self?.reloadFiling() }
        fb.addSubview(watchView)
        fb.watch = watchView
        fb.watchHeight = watchH
        filingWatch = watchView

        let browser = MPFilingBrowserView(frame: NSRect(x: 0, y: 0, width: rw, height: bodyH - watchH))
        browser.autoresizingMask = []
        browser.registerForDraggedTypes([.string])
        browser.onDrop = { [weak self] name, label in self?.moveTo(name, label) }
        browser.onReveal = { url in NSWorkspace.shared.activateFileViewerSelecting([url]) }
        browser.onOpenFile = { url in NSWorkspace.shared.open(url) }
        browser.onCreate = { [weak self] name in
            guard let dir = FDLayout.dir(for: name) else { return }
            _ = FDLayout.ensure(dir)
            self?.reloadFiling()
        }
        browser.onFilter = { [weak self] _, _ in self?.applyFilingFilter() }
        fb.addSubview(browser)
        fb.browser = browser
        filingBrowser = browser

        // 豆包（办公模式）· 2026-12-11：右上角先放判断链条统计（手动比例 / 谁拍的板 / 优化建议），下面才是流水
        let statsH = MPFilingStatsView.height
        let statsView = MPFilingStatsView(frame: NSRect(x: rw, y: bodyH - statsH, width: w - rw, height: statsH))
        statsView.autoresizingMask = []
        statsView.onAddAlias = { [weak self] g in
            guard FD.addAlias(g.token, g.client) else { return }
            self?.reloadFiling()
        }
        fb.addSubview(statsView)
        fb.stats = statsView
        fb.statsHeight = statsH
        filingStats = statsView

        // 豆包（办公模式）· 2026-12-16：统计头和流水之间加一条筛选条 —— 现在只看哪个目录 / 哪种来源
        let barH: CGFloat = 30
        let filterBar = MPFilingFilterBar(frame: NSRect(x: rw, y: bodyH - statsH - barH, width: w - rw, height: barH))
        filterBar.autoresizingMask = []
        filterBar.onClear = { [weak self] in self?.filingBrowser?.resetFilter() }
        fb.addSubview(filterBar)
        fb.bar = filterBar
        fb.barHeight = barH
        filingFilterBar = filterBar

        let fs = NSScrollView(frame: NSRect(x: rw, y: 0, width: w - rw, height: bodyH - statsH - barH))
        fs.autoresizingMask = []
        fs.hasVerticalScroller = true
        fs.drawsBackground = false
        fs.backgroundColor = MPG.card
        let list = MPFilingList(frame: NSRect(x: 0, y: 0, width: w - rw, height: bodyH - statsH))
        list.autoresizingMask = [.width]          // 窗口变宽时行宽跟着变
        fs.documentView = list
        fb.addSubview(fs)
        fb.scroll = fs
        filingList = list
        filingScroll = fs
        // 豆包（办公模式）· 2026-12-10：点记录开标签条；标签变了就重画
        list.onClick = { rec in
            FDTagPanel.shared.show(for: URL(fileURLWithPath: rec.fullPath), note: rec.to)
        }
        // 豆包（办公模式）· 2026-12-11：右键「看判断链条」
        list.onChain = { [weak self] rec in self?.showChain(rec) }
        if let old = tagsObserver { NotificationCenter.default.removeObserver(old) }
        tagsObserver = NotificationCenter.default.addObserver(forName: .fdTagsChanged, object: nil, queue: .main) { [weak self] note in
            guard let self else { return }
            self.reloadFiling()                       // 改名后流水与内存记录要跟上
            if self.kbView == "tags" { self.kbTagsChanged(note.object as? FDTags.Change) }
        }

        root.addSubview(fb)
        filingBox = fb

        // ── 待办模式（豆包（办公模式）· 2026-12-11）──
        let todo = MPTodoPage(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
        todo.autoresizingMask = [.width, .height]
        todo.isHidden = true
        root.addSubview(todo)
        todoBox = todo

        // ── 检索视图：左图 + 右来源（豆包（办公模式）· 2026-12-16：不再单独开一页，并进知识库页当一个视图，
        //    夹在知识库页的页签栏和状态条之间）──
        let sb = NSView(frame: NSRect(x: 0, y: kbStatusH, width: w, height: kbMidH))
        sb.autoresizingMask = [.width, .height]
        sb.isHidden = true

        let sg = MPGraphView(frame: NSRect(x: 0, y: 0, width: gw, height: kbMidH))
        sg.autoresizingMask = [.width, .height]
        // 检索页点节点＝看原文（右栏是来源列表，不再塞正文）
        sg.onSelect = { [weak self] n in if let n { self?.openInObsidian(n) } }
        sb.addSubview(sg)
        searchGraph = sg

        // 提问区：多行富文本（能直接粘贴带格式的整段话）
        let pg = NSView(frame: NSRect(x: 0, y: kbMidH - 104, width: gw, height: 104))
        pg.autoresizingMask = [.width, .minYMargin]
        pg.wantsLayer = true
        pg.layer?.backgroundColor = MPK.card.cgColor

        let asr = NSScrollView(frame: NSRect(x: 16, y: 14, width: gw - 132, height: 76))
        asr.hasVerticalScroller = true
        asr.drawsBackground = false
        asr.autoresizingMask = [.width]         // 并进知识库页后宽度会变，输入框跟着走
        // 输入框的底另起一个普通视图垫在滚动视图下面：直接给 NSScrollView 的图层上色不会画出来
        let wellBg = NSView(frame: asr.frame)
        wellBg.autoresizingMask = [.width]
        MPK.card(wellBg, radius: MPStudio.on ? MPStudio.rInput : 18, fill: MPK.field, clip: true)
        pg.addSubview(wellBg)

        let ati = NSTextView(frame: NSRect(x: 0, y: 0, width: gw - 132, height: 76))
        ati.isEditable = true
        ati.isRichText = true                 // 保留粘贴进来的格式
        ati.drawsBackground = false
        ati.font = MPK.font(14)
        ati.textColor = MPK.text
        ati.insertionPointColor = MPK.accent
        ati.textContainerInset = NSSize(width: 8, height: 8)
        ati.isVerticallyResizable = true
        ati.isHorizontallyResizable = false
        ati.autoresizingMask = [.width]
        ati.minSize = NSSize(width: 0, height: 0)
        ati.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        ati.textContainer?.widthTracksTextView = true
        ati.textContainer?.containerSize = NSSize(width: gw - 132, height: .greatestFiniteMagnitude)
        asr.documentView = ati
        pg.addSubview(asr)
        askInput = ati
        askScroll = asr

        let ph = NSTextField(labelWithString: "问一个问题，或直接粘贴一段文字 —— 会基于你的笔记回答")
        ph.font = MPK.font(13)
        ph.textColor = MPK.text3
        ph.frame = NSRect(x: 26, y: 60, width: gw - 150, height: 18)
        ph.autoresizingMask = [.width]
        pg.addSubview(ph)
        askPlaceholder = ph

        let askBtn = NSButton(title: "提问", target: self, action: #selector(askSubmit))
        askBtn.bezelStyle = .rounded
        askBtn.controlSize = .large
        askBtn.keyEquivalent = "\r"           // ⌘↩ 也能提交
        askBtn.keyEquivalentModifierMask = [.command]
        askBtn.frame = NSRect(x: gw - 108, y: 44, width: 92, height: 34)
        askBtn.autoresizingMask = [.minXMargin]  // 贴住右边缘：宽度变了不会被答案卡盖住
        MPK.primaryButton(askBtn, height: 34)
        pg.addSubview(askBtn)

        let tip = NSTextField(labelWithString: "⌘↩ 提问 · 支持粘贴富文本与整段文档")
        tip.font = MPK.font(10)
        tip.textColor = MPK.text3
        tip.frame = NSRect(x: gw - 196, y: 20, width: 180, height: 14)
        tip.alignment = .right
        tip.autoresizingMask = [.minXMargin]
        pg.addSubview(tip)

        sb.addSubview(pg, positioned: .above, relativeTo: sg)

        let hs = NSScrollView(frame: NSRect(x: gw, y: 0, width: w - gw, height: kbMidH))
        hs.autoresizingMask = [.minXMargin, .height]
        hs.hasVerticalScroller = true
        hs.drawsBackground = false
        let hitView = MPHitList(frame: NSRect(x: 0, y: 0, width: w - gw, height: kbMidH))
        hitView.onPick = { [weak self] (i: Int) in
            guard let self, let rows = self.hitList?.rows, i < rows.count else { return }
            let idx = rows[i].index
            let notes = MPIndex.shared.notes
            guard idx < notes.count else { return }
            self.openInObsidian(notes[idx])
        }
        hitView.topInset = 208
        hs.documentView = hitView
        sb.addSubview(hs)
        hitList = hitView

        // 答案区：右栏顶部，来源标签在它下面
        let ansBox = NSView(frame: NSRect(x: gw, y: kbMidH - 208, width: w - gw, height: 208))
        ansBox.autoresizingMask = [.minXMargin, .minYMargin]
        ansBox.wantsLayer = true
        MPK.card(ansBox, radius: MPStudio.on ? MPStudio.rCard : 20, fill: MPK.cardHi)

        let ansHead = NSTextField(labelWithString: "答案")
        ansHead.font = MPK.font(11, .semibold)
        ansHead.textColor = MPK.text2
        ansHead.frame = NSRect(x: 16, y: 178, width: 60, height: 16)
        ansBox.addSubview(ansHead)

        let asc = NSScrollView(frame: NSRect(x: 10, y: 8, width: w - gw - 20, height: 164))
        asc.hasVerticalScroller = true
        asc.drawsBackground = false
        asc.autoresizingMask = [.width, .height]
        let atv = NSTextView(frame: NSRect(x: 0, y: 0, width: w - gw - 20, height: 164))
        atv.isEditable = true
        atv.isRichText = true
        atv.insertionPointColor = MPK.accent
        atv.drawsBackground = false
        atv.textContainerInset = NSSize(width: 6, height: 4)
        atv.isVerticallyResizable = true
        atv.isHorizontallyResizable = false
        atv.minSize = NSSize(width: 0, height: 0)
        atv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        atv.textContainer?.widthTracksTextView = true
        atv.textContainer?.containerSize = NSSize(width: w - gw - 20, height: .greatestFiniteMagnitude)
        atv.delegate = self
        asc.documentView = atv
        ansBox.addSubview(asc)
        sb.addSubview(ansBox)
        answerScroll = asc
        answerText = atv
        setAnswer("回答会出现在这里", big: true)

        searchBox = sb
        if MPStudio.on, let c = kbStudioCenter {
            // 豆包（办公模式）· 2026-12-17：设计稿下检索视图并进中间那张内容卡；左右两栏让位（外壳在 searching 时把中间卡铺满）
            c.addSubview(sb)
            sb.frame = c.bounds
            sb.autoresizingMask = [.width, .height]
            let sep = lineView(NSRect(x: 0, y: pg.frame.height - 1, width: pg.frame.width, height: 1), MPK.line)
            sep.autoresizingMask = [.width]
            pg.addSubview(sep)
        } else {
            nb.addSubview(sb)
            if MPDash.on {
                // 豆包（办公模式）· 2026-12-17：看板风下检索视图也收进一张卡片里，四周留白、底色统一
                sb.frame = NSRect(x: MPDash.gap, y: kbStatusH + MPDash.gap,
                                  width: w - MPDash.gap * 2, height: kbMidH - MPDash.gap * 2)
                MPK.card(sb, radius: MPDash.rCard, clip: true)
                let sep = lineView(NSRect(x: 0, y: pg.frame.height - 1, width: pg.frame.width, height: 1), MPK.line)
                sep.autoresizingMask = [.width]
                pg.addSubview(sep)
            }
        }

        // ── 导师模式：嵌 DeepTutor 的 Web UI ──
        let tb = NSView(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
        tb.autoresizingMask = [.width, .height]
        tb.isHidden = true

        // 顶部状态条
        let bar = NSView(frame: NSRect(x: 0, y: bodyH - 46, width: w, height: 46))
        bar.autoresizingMask = [.width, .minYMargin]
        bar.wantsLayer = true
        bar.layer?.backgroundColor = MPG.card.cgColor

        let st = NSTextField(labelWithString: "导师 · DeepTutor")
        st.font = MPG.font(13, .semibold)
        st.textColor = MPG.text
        st.frame = NSRect(x: 18, y: 14, width: 200, height: 18)
        bar.addSubview(st)
        tutorStatus = st

        let openB = NSButton(title: "在浏览器打开", target: self, action: #selector(tutorOpenBrowser))
        openB.bezelStyle = .rounded
        openB.controlSize = .small
        openB.frame = NSRect(x: w - 306, y: 11, width: 104, height: 24)
        openB.autoresizingMask = [.minXMargin]
        MPGlass.pillButton(openB, height: 24)
        bar.addSubview(openB)

        let stopB = NSButton(title: "停止", target: self, action: #selector(tutorStop))
        stopB.bezelStyle = .rounded
        stopB.controlSize = .small
        stopB.frame = NSRect(x: w - 196, y: 11, width: 64, height: 24)
        stopB.autoresizingMask = [.minXMargin]
        MPGlass.pillButton(stopB, height: 24)
        bar.addSubview(stopB)

        let startB = NSButton(title: "启动", target: self, action: #selector(tutorStart))
        startB.bezelStyle = .rounded
        startB.controlSize = .small
        startB.frame = NSRect(x: w - 128, y: 11, width: 70, height: 24)
        startB.autoresizingMask = [.minXMargin]
        MPGlass.pillButton(startB, height: 24)
        bar.addSubview(startB)

        tb.addSubview(bar)

        // Web 容器
        let webCfg = WKWebViewConfiguration()
        webCfg.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: bodyH - 46), configuration: webCfg)
        wv.autoresizingMask = [.width, .height]
        wv.navigationDelegate = self
        tb.addSubview(wv)
        tutorWeb = wv

        // 未启动时的引导页（盖在 web 上）
        let gate = NSView(frame: NSRect(x: 0, y: 0, width: w, height: bodyH - 46))
        gate.autoresizingMask = [.width, .height]
        gate.wantsLayer = true
        gate.layer?.backgroundColor = MPG.card.cgColor
        let gt = NSTextField(labelWithString: "导师还没启动")
        gt.font = MPG.font(20, .semibold)
        gt.textColor = MPG.text
        gt.frame = NSRect(x: 0, y: bodyH / 2 + 24, width: w, height: 30)
        gt.alignment = .center
        gate.addSubview(gt)
        let gs = NSTextField(labelWithString: "Started DeepTutor 会在本机拉起一个容器，端口 3782，第一次启动要等 30–90 秒。")
        gs.font = MPG.font(12)
        gs.textColor = MPG.text2
        gs.frame = NSRect(x: 0, y: bodyH / 2 - 6, width: w, height: 18)
        gs.alignment = .center
        gate.addSubview(gs)
        let gb = NSButton(title: "启动 DeepTutor", target: self, action: #selector(tutorStart))
        gb.bezelStyle = .rounded
        gb.controlSize = .large
        gb.frame = NSRect(x: w / 2 - 80, y: bodyH / 2 - 72, width: 160, height: 34)
        MPGlass.primaryButton(gb, height: 34)
        gate.addSubview(gb)
        tb.addSubview(gate)
        tutorGate = gate

        root.addSubview(tb)
        tutorBox = tb

        panel = p
        root.addRim()
        p.contentView = root
        relayoutCount()
    }

    private func styleTabs(_ selected: Int) {
        modeControl?.setSelected(selected)
    }

    // MARK: 导师（DeepTutor）

    private func enterTutor() {
        setTutorStatus("导师 · 检查中…", color: MPG.text2)
        FDTutor.shared.probe { ok in
            if ok {
                self.loadTutor()
            } else {
                self.tutorGate?.isHidden = false
                self.setTutorStatus("导师 · 未启动", color: MPG.warn)
            }
        }
    }

    private func loadTutor() {
        tutorGate?.isHidden = true
        setTutorStatus("导师 · 运行中", color: MPG.ok)
        let req = URLRequest(url: FDTutor.baseURL)
        tutorWeb?.load(req)
        FD.log("导师：加载 \(FDTutor.baseURL.absoluteString)")
    }

    private func setTutorStatus(_ text: String, color: NSColor) {
        tutorStatus?.stringValue = text
        tutorStatus?.textColor = color
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        FD.log("导师：页面加载完成 \(webView.url?.absoluteString ?? "")")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        FD.log("导师：页面加载失败 \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        FD.log("导师：连接失败 \(error.localizedDescription)")
    }

    @objc private func tutorStart() {
        setTutorStatus("导师 · 启动中（首次要 30–90 秒）", color: MPG.warn)
        FDTutor.shared.start { ok, err in
            if ok {
                self.loadTutor()
            } else {
                self.tutorGate?.isHidden = false
                self.setTutorStatus("导师 · 启动失败", color: MPG.danger)
                let a = NSAlert()
                a.messageText = "DeepTutor 没起来"
                a.informativeText = err ?? "未知原因"
                a.alertStyle = .warning
                a.addButton(withTitle: "好")
                a.runModal()
            }
        }
    }

    @objc private func tutorStop() {
        FDTutor.shared.stop()
        tutorGate?.isHidden = false
        setTutorStatus("导师 · 已停止", color: MPG.text3)
    }

    @objc private func tutorOpenBrowser() {
        NSWorkspace.shared.open(FDTutor.baseURL)
    }

    /// 切页签（和鼠标点击走同一条路径：滑块滑动 + 切页）
    /// 豆包（办公模式）· 2026-12-15：放开给运行时换肤自检用
    func selectTab(_ i: Int, animated: Bool = true) {
        modeControl?.setSelected(i, animated: animated)
        applyMode(i)
    }

    private func applyMode(_ seg: Int) {
        FD.log("DEBUG 切页：seg=\(seg)")
        let knowing = seg == 0
        let filing = seg == 1
        // 豆包（办公模式）· 2026-12-16：检索并进知识库页后顶栏只有四页；检索视图的进出见 enterSearchView / kbSetView
        let tutoring = seg == 2
        let todoing = seg == 3
        let searching = knowing && kbView == "search"
        notesBox?.isHidden = !knowing
        filingBox?.isHidden = !filing
        tutorBox?.isHidden = !tutoring
        todoBox?.isHidden = !todoing
        (todoBox as? MPTodoPage)?.stop()
        search?.isHidden = !searching
        searchWell?.isHidden = !searching
        relayoutButton?.isHidden = knowing && !searching
        meta?.stringValue = ""
        // 豆包（办公模式）· 2026-12-16：从检索视图切到别的页时，焦点别留在已经收起来的提问框里
        if !knowing, kbView == "search" { panel?.makeFirstResponder(nil) }
        if todoing {
            (todoBox as? MPTodoPage)?.start()
        } else if tutoring {
            enterTutor()
        } else if filing {
            reloadFiling()
        } else {
            refreshKnowledgePage()
            if kbView == "search" { enterSearchView() }
        }
        if knowing {
            startKnowledgeWatch()
        } else {
            stopKnowledgeWatch()
            kbGraph?.stopTimers()
            kbStopDemo()
        }
        applyPanelAppearance()
    }

    /// 豆包（办公模式）· 2026-12-16：进检索视图 —— 原来「切到检索页」做的事，现在在知识库页里做
    private func enterSearchView() {
        loadNotesIndexIfNeeded()
        if let v = askInput, v.string.isEmpty { v.string = search?.stringValue ?? "" }
        askPlaceholder?.isHidden = !(askInput?.string.isEmpty ?? true)
        DispatchQueue.main.async { [weak self] in
            guard let self, let s = self.askInput else { return }
            self.panel?.makeFirstResponder(s)
        }
        if (search?.stringValue ?? "").isEmpty { setAnswer("回答会出现在这里", big: true) }
        runSearch()
    }

    /// 检索页：算命中 → 填右栏 → 把光线落点交给左图
    @objc private func runSearch() {
        guard let sg = searchGraph, searchViewActive else { return }
        let q = search?.stringValue.trimmingCharacters(in: .whitespaces) ?? ""
        guard q.count >= 1 else {
            hitList?.rows = []
            sg.setHits([], anchors: [])
            meta?.stringValue = ""
            return
        }
        if MPIndex.shared.notes.isEmpty {
            hitList?.emptyTitle = "正在读库…"
            hitList?.emptySub = "首次打开要读一遍笔记，稍等一下"
            hitList?.rows = []
            meta?.stringValue = ""
            loadNotesIndexIfNeeded()
            return
        }
        let ids = MPIndex.shared.ask(q)
        let notes = MPIndex.shared.notes
        var rows: [MPHitList.Row] = []
        for i in ids.prefix(40) {
            guard i < notes.count else { continue }
            let n = notes[i]
            rows.append(.init(index: i, title: n.title,
                              snippet: MPIndex.shared.snippet(n, q), folder: n.folder))
        }
        hitList?.rows = rows
        if rows.isEmpty {
            hitList?.emptyTitle = "库里没找到与这个问题相关的内容"
            hitList?.emptySub = "换个说法再问一次；或者先把这个主题的笔记补几篇。"
        } else {
            hitList?.emptyTitle = "问一个具体的问题"
            hitList?.emptySub = "基于你自己的笔记回答，下面列出依据。\n\n比如：\nSX126 低温起振失败怎么排查\nCE 认证要准备哪些文件"
        }
        meta?.stringValue = "依据 \(ids.count) 篇"

        let gw = sg.bounds.width
        let anchors = rows.enumerated().map { i, _ in
            CGPoint(x: gw - 6, y: MPHitList.rowCenter(i, inset: 208))
        }
        sg.setHits(rows.map { $0.index }, anchors: anchors)
        sg.needsDisplay = true
        if !suppressAnswer { composeAnswer(q, rows) }
    }

    /// 用命中的前几篇当场拼一段答案；模型不可用时诚实说明
    private func composeAnswer(_ q: String, _ rows: [MPHitList.Row]) {
        answerSeq += 1
        let seq = answerSeq
        lastAnswerQuery = q
        guard !rows.isEmpty else {
            setAnswer("没有命中。换个词试试，或者先去归档几篇笔记。")
            return
        }
        setAnswer("正在拼答案…")
        let refs = rows.prefix(6).map { "- [\($0.title)] \($0.snippet)" }.joined(separator: "\n")
        // 豆包（办公模式）· 2026-12-09：把个人画像（个人风格）拼进提示词；没填画像时 style 为空串
        let style = FDProfile.stylePrompt()
        let styleBlock = style.isEmpty ? "" : "\n\(style)\n"
        let prompt = """
        你是用户自己的知识库助手。用户问一个问题，你只能根据下面给出的笔记片段回答。
        \(styleBlock)
        操作规范（必须遵守）：
        \(FDAISkills.block(FDAISkillID.kbAnswer))

        问题：\(q)

        笔记片段：
        \(refs)
        """
        DispatchQueue.global(qos: .userInitiated).async {
            let a = FDLLM.ask(prompt, timeout: 18)
            FDAISkills.noteCall(FDAISkillID.kbAnswer, ok: a != nil)
            DispatchQueue.main.async {
                guard seq == self.answerSeq else { return }
                if let a, !a.isEmpty {
                    self.setAnswer(a)
                } else {
                    self.setAnswer("（没配模型，先看下面的来源。要自动拼答案请在 ~/.filedrop/llm.json 里填 key。）")
                }
            }
        }
    }

    private func setAnswer(_ text: String, big: Bool = false) {
        let ps = NSMutableParagraphStyle()
        ps.lineSpacing = big ? 7 : 4
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: big ? 14.5 : 12, weight: big ? .medium : .regular),
            .foregroundColor: big ? MPK.text3 : MPK.text,
            .paragraphStyle: ps
        ]
        if big {
            setAnswerRaw(text, attributes: base)
            return
        }
        let out = NSMutableAttributedString(string: text, attributes: base)

        // [[标题]] → 可点链接 mpnote://<库内序号>
        let ns = text as NSString
        let re = try! NSRegularExpression(pattern: #"\[\[([^\]]+)\]\]"#)
        let titles = MPIndex.shared.notes.enumerated().reduce(into: [String: Int]()) { acc, kv in
            acc[kv.element.title] = kv.offset
        }
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let name = ns.substring(with: m.range(at: 1))
            guard let i = titles[name] else {
                out.replaceCharacters(in: m.range, with: "「\(name)」")
                continue
            }
            let shown = NSAttributedString(string: name, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: MPK.accent,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .link: "mpnote://\(i)",
                .paragraphStyle: ps
            ])
            out.replaceCharacters(in: m.range, with: shown)
        }
        answerText?.textStorage?.setAttributedString(out)
    }

    private func setAnswerRaw(_ text: String, attributes: [NSAttributedString.Key: Any]) {
        answerText?.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let s = link as? String, s.hasPrefix("mpnote://"),
              let i = Int(s.replacingOccurrences(of: "mpnote://", with: "")),
              i < MPIndex.shared.notes.count else { return false }
        openInObsidian(MPIndex.shared.notes[i])
        return true
    }

    private var notesLoading = false
    private var kbTimer: Timer?

    /// 停在知识库页时每 4 秒看一眼库有没有变化；离开这一页或关窗就停
    private func startKnowledgeWatch() {
        kbTimer?.invalidate()
        kbTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            self?.checkVaultChanged()
        }
    }

    private func stopKnowledgeWatch() {
        kbTimer?.invalidate()
        kbTimer = nil
    }

    /// 进入知识库页：整页重画一遍；库里有新东西就重读
    private func refreshKnowledgePage() {
        loadNotesIndexIfNeeded()
        kbRenderAll()
        checkVaultChanged()
    }

    private func checkVaultChanged() {
        guard !notesLoading, !MPIndex.shared.notes.isEmpty else { return }
        let known = MPIndex.shared.signature
        guard !known.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let now = MPIndex.shared.vaultSignature()
            guard now != known else { return }
            DispatchQueue.main.async { [weak self] in self?.reloadKnowledge(reason: "库里有更新") }
        }
    }

    /// 重读库：重建笔记索引、客户归集与布局，然后整页重画，并按 rel 找回原来选中的客户 / 笔记
    private func reloadKnowledge(reason: String) {
        guard !notesLoading else { return }
        notesLoading = true
        kbStatus?.stringValue = "\(reason)，正在重读…"
        let keepRel = customerHub.flatMap { $0 < MPIndex.shared.notes.count ? MPIndex.shared.notes[$0].rel : nil }
        let keepNote = kbSelectedNote.flatMap { $0 < MPIndex.shared.notes.count ? MPIndex.shared.notes[$0].rel : nil }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            MPIndex.shared.rebuild()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.notesLoading = false
                self.kbLoaded = false
                self.kbGraph?.resetAfterRebuild()
                self.kbRenderAll()
                self.relayoutCount()
                // 豆包（办公模式）· 2026-12-16：停在检索视图里时，库重读不该把人踢回知识图谱
                if self.modeControl?.selectedSegment == 0, self.kbView != "search" {
                    let idx = MPIndex.shared
                    if let keepRel, let i = idx.notes.firstIndex(where: { $0.rel == keepRel }),
                       MPCustomerIndex.shared.hubOf[i] != nil {
                        self.kbSelectCustomer(i, focus: true)
                    } else if let keepNote, let i = idx.notes.firstIndex(where: { $0.rel == keepNote }) {
                        self.kbSelectNote(i, focus: true)
                    } else {
                        self.kbToast?.show("已重读 \(idx.notes.count) 篇笔记")
                    }
                }
                self.searchGraph?.needsDisplay = true
                if self.searchViewActive { self.runSearch() }
                FD.log("宫殿：\(reason)，已重读 \(MPIndex.shared.notes.count) 篇")
            }
        }
    }

    private func loadNotesIndexIfNeeded() {
        if !MPIndex.shared.notes.isEmpty { kbRenderAll(); return }
        guard !notesLoading else { return }
        notesLoading = true
        kbStatus?.stringValue = "正在读库…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            MPIndex.shared.ensureLayout()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.notesLoading = false
                self.kbLoaded = false
                self.kbRenderAll()
                self.relayoutCount()
                self.searchGraph?.needsDisplay = true
                // 库读完后，如果正停在检索页，把刚才空跑的查询重跑一次
                if self.searchViewActive { self.runSearch() }
                FD.log("宫殿：笔记索引就绪（后台建）")
            }
        }
    }

    /// 自检用
    /// 调试：改缩放并截图
    func debugZoom(_ z: CGFloat, to path: String) {
        open()
        selectTab(0)
        kbSetView("search")
        searchGraph?.setZoomForDebug(z)
        runSearch()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.snapshot(to: path)
        }
    }

    /// 调试：打开导师页并截图
    func debugTutor(_ query: String, to path: String) {
        open()
        selectTab(2)
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.0) { [weak self] in
            self?.snapshot(to: path)
        }
    }

    /// 调试：打开归位页，进到第 cat 个类别（并可选中第 sub 个子目录）后截图
    /// 豆包（办公模式）· 2026-12-16：目录是后台扫的，等这一层真读出来再继续（截图入口用）
    private func waitFilingLoaded(_ label: String, _ tries: Int, _ done: @escaping () -> Void) {
        guard let b = filingBrowser else { return done() }
        if tries <= 0 || (!b.isLoading && b.levelLabel == label) { return done() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.waitFilingLoaded(label, tries - 1, done)
        }
    }

    func debugFiling(cat: Int, sub: Int, to path: String, done: @escaping () -> Void = {}) {
        open()
        selectTab(1)
        let t0 = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self else { return }
            var label = ""
            if cat >= 0, cat < FDLayout.categories.count {
                label = FDLayout.categories[cat].name
                self.filingBrowser?.navigate(to: [label])
            }
            self.waitFilingLoaded(label, 160) { [weak self] in
                guard let self else { return }
                print(String(format: "filing level ready in %.2fs", Date().timeIntervalSince(t0)))
                if sub >= 0 { self.filingBrowser?.select(sub) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    self?.snapshot(to: path)
                    done()
                }
            }
        }
    }

    /// 调试：模拟真实点击页签（走 selectTab 这条真实路径）
    /// 调试：打开宫殿并停在知识库页（配合 --kb-watch 验证「库里有更新就自动重读」）
    func debugWatchKnowledge() {
        open()
        selectTab(0)
    }

    func debugTab(_ i: Int, query: String, to path: String) {
        open()
        // 豆包（办公模式）· 2026-12-16：5 = 待办页的看板模式（看真实宫殿里的看板 / 抽屉长什么样）
        if i == 5 {
            selectTab(3)
            (todoBox as? MPTodoPage)?.setMode(1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.snapshot(to: path)
            }
            return
        }
        selectTab(i)
        FD.log("DEBUG 点击页签 \(i) → 实际 seg=\(modeControl?.selectedSegment ?? -1) searchBoxHidden=\(searchBox?.isHidden ?? true) notesBoxHidden=\(notesBox?.isHidden ?? true)")
        if i == 0 {
            // 知识库页里的检索视图
            kbSetView("search")
            search?.stringValue = query
            askInput?.string = query
            askPlaceholder?.isHidden = true
            runSearch()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.snapshot(to: path)
        }
    }

    /// 调试：打开 → 知识库页的检索视图 → 执行查询 → 截图
    func debugShotSearch(_ q: String, to path: String) {
        open()
        selectTab(0)
        kbSetView("search")
        search?.stringValue = q
        askInput?.string = q
        askPlaceholder?.isHidden = true
        loadNotesIndexIfNeeded()
        runSearch()
        FD.log("DEBUG 检索视图：seg=\(modeControl?.selectedSegment ?? -1) kbView=\(kbView) searchBoxHidden=\(searchBox?.isHidden ?? true) graphNotes=\(MPIndex.shared.notes.count)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.snapshot(to: path)
        }
    }

    /// 直接打开到知识库页的检索视图，并把焦点放进提问框
    func openSearch(_ q: String = "") {
        open()
        selectTab(0)
        kbSetView("search")
        if !q.isEmpty {
            search?.stringValue = q
            askInput?.string = q
            askPlaceholder?.isHidden = true
            runSearch()
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let f = self.askInput else { return }
            self.panel?.makeFirstResponder(f)
        }
    }

    func selectFiling() {
        // 豆包（办公模式）· 2026-12-11：以前只切了页面、没动页签高亮，导致「显示的是归位、选中的却是知识库」
        selectTab(1)
    }

    /// 自检用：切到待办页
    func selectTodos() {
        selectTab(3)
    }

    /// 豆包（办公模式）· 2026-12-11：待办被自动清理后，待办页跟着重读
    func reloadTodos() {
        (todoBox as? MPTodoPage)?.reload()
    }

    func debugMove(_ file: String, to nodePath: String) { moveTo(file, nodePath) }

    /// 自检用：切到知识库页（走真实的切页路径）
    func selectNotes() {
        selectTab(0)
    }

    /// 豆包（办公模式）· 2026-12-16：检索并进知识库页的自检（只读；笔记来自 FILEDROP_VAULT 指的临时库）
    /// 只看页签、视图进出、搜索框 / 提问框 / 来源列表 / 顶栏计数；不真的去问模型拼答案
    func debugSelfTestSearchMerge(shot: String?) -> Bool {
        var ok = 0, bad = 0
        func check(_ c: Bool, _ what: String) {
            if c { ok += 1; print("PASS  \(what)") } else { bad += 1; print("FAIL  \(what)") }
        }
        if panel == nil { build() }
        check(modeControl?.debugItemCount == 4, "顶栏只剩四个页签（知识库 / 归位 / 导师 / 待办）")
        // 设计稿风格下检索视图并进中间那张内容卡，其余风格挂在知识库页容器里
        check(searchBox?.superview === notesBox || (MPStudio.on && searchBox?.superview === kbStudioCenter),
              "检索视图挂在知识库页里，不是单独一页")
        check(kbViewTabs.count == 6 && kbViewTabs.last?.title == "检索", "知识库页的视图页签里有「检索」")

        // 进检索视图
        selectTab(0, animated: false)
        kbSetView("search")
        check(!(notesBox?.isHidden ?? true), "知识库页开着")
        check(!(searchBox?.isHidden ?? true), "检索视图显示出来")
        check(!(search?.isHidden ?? true) && !(searchWell?.isHidden ?? true), "顶栏搜索框只在检索视图里出现")
        check(kbSideScroll?.isHidden == true && kbDrawerScroll?.isHidden == true && kbArea?.isHidden == true,
              "检索视图里左栏 / 抽屉 / 知识图谱让位")
        check(MPStudio.on ? kbStudioViews?.selected == 5 : kbTabBar?.centerOn == 5, "「检索」页签是选中态")

        // 等临时库读完
        var tries = 0
        while MPIndex.shared.notes.isEmpty && tries < 200 {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            tries += 1
        }
        check(!MPIndex.shared.notes.isEmpty, "临时库读进索引了（\(MPIndex.shared.notes.count) 篇）")

        // 顶栏搜索框 → 提问框 → 来源列表
        suppressAnswer = true
        search?.stringValue = "射频"
        searchChanged()
        check(askInput?.string == "射频", "顶栏搜索框的内容同步到提问框")
        check((hitList?.rows.count ?? 0) > 0, "来源列表有命中（\(hitList?.rows.count ?? 0) 条）")
        check(meta?.stringValue.hasPrefix("依据") == true, "顶栏报依据篇数：\(meta?.stringValue ?? "")")

        // 提问框 → 顶栏搜索框
        askInput?.string = "低温起振"
        askSubmit()
        check(search?.stringValue == "低温起振", "提问框提交后同步回顶栏搜索框")
        check((hitList?.rows.count ?? 0) > 0, "换一个问题也有命中（\(hitList?.rows.count ?? 0) 条）")

        // 搜不到就是搜不到
        askInput?.string = "量子纠缠"
        askSubmit()
        check((hitList?.rows.count ?? 0) == 0, "搜不到就是搜不到")
        check(hitList?.emptyTitle == "库里没找到与这个问题相关的内容", "空状态文案没变")
        suppressAnswer = false

        // 回到知识图谱
        kbSetView("graph")
        check(searchBox?.isHidden == true, "离开检索视图后它收起来")
        check(search?.isHidden == true && searchWell?.isHidden == true, "顶栏搜索框跟着收起")
        check(kbArea?.isHidden == false && kbSideScroll?.isHidden == false && kbDrawerScroll?.isHidden == false,
              "知识图谱 / 左栏 / 抽屉回来了")

        // 换到别的页再回来
        selectTab(1, animated: false)
        check(notesBox?.isHidden == true, "切到归位页：知识库页整体收起")
        selectTab(0, animated: false)
        check(kbView == "graph" && searchBox?.isHidden == true, "切回知识库页：还在原来的视图")

        // 入口：菜单 / 停靠栏 / 剪藏气泡的「检索知识库」
        suppressAnswer = true
        openSearch("天线")
        check(kbView == "search" && (modeControl?.selectedSegment ?? -1) == 0, "「检索知识库」入口落到知识库页的检索视图")
        check(askInput?.string == "天线", "入口带过来的问题进了提问框")
        check((hitList?.rows.count ?? 0) > 0, "入口带过来的问题有命中（\(hitList?.rows.count ?? 0) 条）")
        suppressAnswer = false

        if let shot { snapshot(to: shot) }
        close()
        print("检索并入知识库页自检：\(ok) 项通过，\(bad) 项失败")
        return bad == 0
    }

    private func reloadFiling() {
        filingRecords = FDArchiveLog.recent(80)
        filingBrowser?.reload(records: filingRecords)
        applyFilingFilter()
        // 豆包（办公模式）· 2026-12-11：统计头跟着流水重算，顶栏也报一下手动比例
        let s = FDArchiveLog.stats()
        filingStats?.update(s)
        // 豆包（办公模式）· 2026-12-17：监视目录那条也跟着刷新（已归档数 / 待选数会变）
        filingWatch?.refresh()
        let ratio = s.files > 0 ? String(format: " · 手动 %.0f%%", s.manualRatio * 100) : ""
        // 豆包（办公模式）· 2026-12-16：提示跟着目录浏览器改 —— 点目录只看它的记录，拖记录到目录上改判
        meta?.stringValue = "最近归位 \(filingRecords.count) 个\(ratio) · 点目录只看它的记录 · 拖记录改判 · 点记录改标签"
    }

    /// 豆包（办公模式）· 2026-12-16：按目录浏览器现在的筛选（目录 + 来源）过滤右边的流水
    private func applyFilingFilter() {
        guard let b = filingBrowser else { return }
        var recs = filingRecords
        if let s = b.filterSource { recs = recs.filter { $0.source == s } }
        if let l = b.filterLabel { recs = recs.filter { MPFilingModel.isUnder($0.to, l) } }
        filingList?.records = recs
        filingList?.filtered = b.filterLabel != nil || b.filterSource != nil
        filingFilterBar?.update(label: b.filterLabel, source: b.filterSource, count: recs.count, total: filingRecords.count)
    }

    /// 豆包（办公模式）· 2026-12-11：一条归位记录的判断链条（右键「看判断链条」）
    private func showChain(_ rec: FDArchiveRecord) {
        let a = NSAlert()
        a.messageText = "判断链条 · \(FDTags.plainName(rec.file))"
        a.informativeText = FDArchiveLog.detail(rec)
        a.addButton(withTitle: "好")
        a.runModal()
    }

    /// 拖到别的节点 = 我判错了
    private func moveTo(_ fileName: String, _ nodePath: String) {
        guard let rec = filingRecords.first(where: { $0.file == fileName }) else { return }
        let fm = FileManager.default
        let src = URL(fileURLWithPath: rec.fullPath)
        // 豆包（办公模式）· 2026-12-16：流水里的归宿写的是「类别显示名/子目录」，显示名和真实目录名可能不同
        // （客户资料 → 客户项目），以前直接把显示名拼到桌面上会落错目录，现在先解析成真实目录。
        guard let destDir = MPFilingModel.realURL(forLabel: nodePath),
              FDLayout.ensure(destDir) != nil else { return }
        var dest = destDir.appendingPathComponent(fileName)
        if fm.fileExists(atPath: dest.path) {
            // 让位后缀放在标签段前面，标签段仍在文件名末尾（豆包（办公模式）· 2026-12-10）
            dest = destDir.appendingPathComponent(FDTags.nameWithTags(plain: FDTags.plainName(fileName),
                                                                     tags: FDTags.tagsInName(fileName), unique: "-2"))
        }
        do {
            if fm.fileExists(atPath: src.path) { try fm.moveItem(at: src, to: dest) }
        } catch {
            FD.log("改判移动失败：\(error.localizedDescription)")
            return
        }
        // 豆包（办公模式）· 2026-12-10：标签跟着文件走
        FDTags.rekey(from: src, to: dest)
        // 豆包（办公模式）· 2026-12-11：纠正也写进判断链条 —— 原判断每一步 + 你拖到的新归宿
        var chain = FDChain()
        if let old = rec.chain, !old.steps.isEmpty { chain.steps = old.steps }
        else { chain.steps = ["原判断：\(rec.source.isEmpty ? "系统" : rec.source)定 \(rec.to)"] }
        chain.steps.append("你在归位页拖到 \(nodePath)")
        chain.suggested = rec.to
        chain.asked = true
        chain.changed = true
        chain.doubt = "事后纠正"
        chain.decided = "纠正"
        FDArchiveLog.append(FDArchiveRecord(file: dest.lastPathComponent, from: rec.to, to: nodePath,
                                            fullPath: dest.path, source: "纠正",
                                            confidence: "", time: Date(), chain: chain))
        FDLearn.record(fileName: FDTags.plainName(fileName), suggested: rec.to, chosen: nodePath, via: "drag")
        FD.log("改判 \(fileName)：\(rec.to) → \(nodePath)")
        reloadFiling()
    }

    private func relayoutCount() {
        let n = MPIndex.shared.notes.count
        // 豆包（办公模式）· 2026-12-09：口径和图谱 / 状态条一致，只数已解析的双链
        let raw = MPIndex.shared.notes.reduce(0) { $0 + $1.out.count }
        let e = (kbGraph?.linkCount ?? 0) > 0 ? kbGraph!.linkCount : raw
        meta?.stringValue = "\(n) 篇笔记 · \(e) 条双链 · 滚轮缩放 / 拖拽平移"
    }

    @objc private func askSubmit() {
        let q = (askInput?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        search?.stringValue = q
        askPlaceholder?.isHidden = !q.isEmpty
        runSearch()
    }

    @objc private func searchChanged() {
        let q = search?.stringValue ?? ""
        if searchViewActive {
            askInput?.string = q
            askPlaceholder?.isHidden = true
            runSearch()
        }
    }

    @objc private func relayout() {
        MPIndex.shared.resetLayout()
        kbLoaded = false
        kbFolder = ""
        customerHub = nil
        kbSelectedNote = nil
        kbGraph?.resetAfterRebuild()
        kbRenderAll()
    }

    private func openInObsidian(_ n: MPNote) {
        var comps = URLComponents()
        comps.scheme = "obsidian"
        comps.host = "open"
        comps.queryItems = [
            URLQueryItem(name: "vault", value: FD.vault.lastPathComponent),
            URLQueryItem(name: "file", value: n.rel.replacingOccurrences(of: ".md", with: ""))
        ]
        if let u = comps.url { NSWorkspace.shared.open(u) }
    }

    // MARK: - 知识库页（Event Horizon 风格原生重画 · 豆包（办公模式）· 2026-12-09）
    //
    // 页签栏（客户/目录 × 总览/知识图谱/待办/时间线）→ 左栏清单 → 中间（图谱或列表）→ 右侧抽屉 → 底栏状态条

    private var kbTabBar: MPTabBar?
    private var kbSideTabs: [NSButton] = []
    private var kbViewTabs: [NSButton] = []
    private var kbTypePills: [NSButton] = []
    private var kbClusterPills: [NSButton] = []
    private var kbDemoButton: NSButton?
    private var kbUniverseButton: NSButton?
    private var kbGraph: MPHorizonGraphView?
    private var kbArea: MPGraphArea?
    private var kbSide: MPListView?
    private var kbSideScroll: NSScrollView?
    private var kbDrawer: MPListView?
    private var kbDrawerScroll: NSScrollView?
    private var kbList: MPListView?
    private var kbListScroll: NSScrollView?
    private var kbUniverse: MPUniverseView?
    private var kbStatus: NSTextField?
    private var kbToast: MPToast?
    private var kbDemoTimer: Timer?
    private var kbDemoIndex = 0
    private var kbSideMode = "cust"          // cust / folder
    private var kbView = "graph"             // overview / graph / todos / timeline / tags / universe
    private var kbTag = ""                   // 标签视图里选中的标签（空 = 全部文件）
    private var kbTagFile: URL?              // 标签视图里选中的文件
    private var kbType = "all"
    private var kbCluster = "none"
    private var kbTodoLine = ""
    private var kbTimelineFull = false
    private var kbSelectedNote: Int?
    private var kbFolder = ""
    private var kbMtimes: [Date] = []
    private var kbLoaded = false
    /// 抽屉里当前选中的客户项目：客户枢纽 → 项目名（豆包（办公模式）· 2026-12-09：客户项目并行）
    private var kbDrawerProject: [Int: String] = [:]

    // 豆包（办公模式）· 2026-12-17：知识库页的看板风（见 MPDashboard.swift）
    private var kbDashColumns: MPDashColumns?
    private var kbDashKPI: MPDashKPIView?
    private var kbDashTrend: MPDashTrendView?
    private var kbDashPanel: MPDashPanel?
    private var kbDashDays: [MPDashDay] = []
    /// 趋势图里选中的那一天（nil = 没选）；选中时右侧面板的日期与抽屉都跟着换成这一天
    private var kbDaySelected: Int?
    private var kbMoonButton: NSButton?
    private var kbStyleButton: NSButton?

    // 豆包（办公模式）· 2026-12-17：知识库页的「设计稿」皮肤（见 MPKbKit.swift）
    private var kbStudio: MPStudioShell?
    private var kbStudioCenter: MPStudioCard?
    private var kbStudioViews: MPStudioSegmented?
    private var kbStudioSide: MPStudioSegmented?
    private var kbStudioKPI: MPStudioKPI?
    private var kbStudioTrend: MPStudioTrendView?
    private var kbStudioTile: MPStudioDateTile?
    private var kbStudioStyles: MPStudioSegmented?
    private var kbStudioCounts: NSTextField?

    private func lineView(_ frame: NSRect, _ color: NSColor) -> NSView {
        let v = NSView(frame: frame)
        v.wantsLayer = true
        v.layer?.backgroundColor = color.cgColor
        return v
    }

    private func ehButton(_ title: String, action: Selector, tag: Int = 0) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.tag = tag
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        ehStyle(b, on: false)
        return b
    }

    private func ehStyle(_ b: NSButton?, on: Bool) {
        guard let b else { return }
        // 液态玻璃：选中的页签 = 白色胶囊 + 深色字；没选中的只有灰字
        b.wantsLayer = true
        b.layer?.backgroundColor = (on ? MPK.pill : NSColor.clear).cgColor
        b.layer?.cornerRadius = 11
        b.layer?.borderWidth = on ? 1 : 0
        b.layer?.borderColor = MPK.hair.cgColor
        b.layer?.shadowColor = NSColor.black.cgColor
        b.layer?.shadowOpacity = on ? 0.10 : 0
        b.layer?.shadowOffset = NSSize(width: 0, height: -2)
        b.layer?.shadowRadius = 6
        b.attributedTitle = NSAttributedString(string: b.title, attributes: [
            .font: MPK.font(12, on ? .semibold : .regular),
            .foregroundColor: on ? MPK.text : MPK.text2
        ])
    }

    /// 设计稿皮肤里的操作按钮：平时只有字，鼠标移上去才有一块浅底
    private func kitButton(_ title: String, action: Selector) -> MPStudioGhostButton {
        let b = MPStudioGhostButton(frame: .zero)
        b.title = title
        b.target = self
        b.action = action
        b.restyle()
        return b
    }

    /// 操作按钮的样式：三套风格各走各的
    private func styleAction(_ b: NSButton?, on: Bool) {
        guard let b else { return }
        if let g = b as? MPStudioGhostButton { g.on = on; g.restyle() }
        else { ehStyle(b, on: on) }
    }

    private func pillStyle(_ b: NSButton, on: Bool, color: NSColor) {
        b.wantsLayer = true
        // 豆包（办公模式）· 2026-12-15：DawnUI 套件下是它的胶囊 —— 选中 = 浅底深字、不描边；没选 = #232323 + 内描边 #3a3a3a
        if MPK.dawn {
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [
                .font: MPK.font(10.5, on ? .semibold : .regular),
                .foregroundColor: on ? MPDawn.priInk : MPDawn.dim
            ])
            b.layer?.backgroundColor = (on ? MPDawn.pri : MPDawn.s3).cgColor
            b.layer?.cornerRadius = 11
            b.layer?.borderWidth = on ? 0 : 1
            b.layer?.borderColor = MPDawn.hex(0x3a, 0x3a, 0x3a).cgColor
            return
        }
        b.attributedTitle = NSAttributedString(string: b.title, attributes: [
            .font: MPK.font(10.5, on ? .semibold : .regular),
            .foregroundColor: on ? MPK.text : MPK.text2
        ])
        b.layer?.backgroundColor = (on ? MPK.pill : MPK.well).cgColor
        b.layer?.cornerRadius = 11
        b.layer?.borderWidth = on ? 1 : 0
        b.layer?.borderColor = color.withAlphaComponent(0.9).cgColor
    }

    private func buildKnowledgePage(_ nb: NSView, w: CGFloat, h: CGFloat, bodyH: CGFloat) {
        // 豆包（办公模式）· 2026-12-15：换肤会整窗重搭（close → build），这四组按钮每次构建都要重新收集。
        // 以前没清空 → 越攒越多 → kbStylePills() 按 3 个下标取标题时数组越界（EXC_BREAKPOINT）→ 在菜单里换肤就崩。
        kbSideTabs.removeAll(); kbViewTabs.removeAll()
        kbTypePills.removeAll(); kbClusterPills.removeAll()
        // 豆包（办公模式）· 2026-12-17：看板风的三栏、设计稿的外壳都只在各自的分支里创建 —— 每次搭页先清掉上一次的引用，
        // 否则切回另一套之后 kbRefreshDash() 还会往已经不在页面上的旧视图里塞数据。
        kbDashColumns = nil; kbDashKPI = nil; kbDashTrend = nil; kbDashPanel = nil
        kbStudio = nil; kbStudioCenter = nil; kbStudioViews = nil; kbStudioSide = nil
        kbStudioKPI = nil; kbStudioTrend = nil; kbStudioTile = nil; kbStudioStyles = nil; kbStudioCounts = nil
        kbTabBar = nil; kbMoonButton = nil; kbStyleButton = nil
        let tabH: CGFloat = 38, statusH: CGFloat = 26, sideW: CGFloat = 212, drawerW: CGFloat = 348
        let midH = bodyH - tabH - statusH
        let cw = w - sideW - drawerW
        kbMidH = midH
        kbStatusH = statusH
        let studio = MPStudio.on

        if MPDash.on {
            // 豆包（办公模式）· 2026-12-17：卡片式外壳（看板 / 设计稿）的页面底板（低饱和灰绿），盖在玻璃之上、页签栏之下
            let base = MPDashBase(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
            base.autoresizingMask = [.width, .height]
            nb.addSubview(base)
        }

        var shell: MPStudioShell?
        if studio {
            // ── 设计稿：整页外壳 = 顶栏（标题 + 视图分段控件 + 操作）+ 三栏 + 底栏 ──
            let sh = MPStudioShell(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
            sh.autoresizingMask = [.width, .height]
            nb.addSubview(sh)
            shell = sh
            kbStudio = sh
            kbStudioCenter = sh.center

            for (i, t) in ["总览", "知识图谱", "待办 0", "时间线", "标签 0", "检索"].enumerated() {
                let b = NSButton(title: t, target: self, action: #selector(kbViewTabTapped(_:)))
                b.tag = i
                sh.header.views.add(b)
                kbViewTabs.append(b)
            }
            kbStudioViews = sh.header.views
            let demoB = kitButton("演示", action: #selector(kbDemoTapped))
            let moonB = kitButton(MPDash.dark ? "☀" : "☾", action: #selector(kbDashDarkTapped))
            sh.header.actions = [kitButton("重新读库", action: #selector(kbReloadTapped)),
                                 kitButton("截图", action: #selector(kbShotTapped)),
                                 demoB,
                                 kitButton("说明", action: #selector(kbHelpTapped)),
                                 moonB]
            kbDemoButton = demoB
            kbMoonButton = moonB
            kbStudioCounts = sh.header.counts

            for (i, t) in ["客户 0", "目录 0"].enumerated() {
                let b = NSButton(title: t, target: self, action: #selector(kbSideTabTapped(_:)))
                b.tag = i
                sh.rail.sources.side.add(b)
                kbSideTabs.append(b)
            }
            kbStudioSide = sh.rail.sources.side
            sh.rail.trend.onPick = { [weak self] i in self?.kbDashDayPicked(i) }
            kbStudioKPI = sh.rail.kpi
            kbStudioTrend = sh.rail.trend
            kbStudioTile = sh.inspector.tile

            for (i, t) in ["设计稿", "看板", "皮肤"].enumerated() {
                let b = NSButton(title: t, target: self, action: #selector(kbStylePicked(_:)))
                b.tag = i
                sh.status.styles.add(b)
            }
            sh.status.styles.selected = MPKbStyle.current.index
            kbStudioStyles = sh.status.styles
            let ub = NSButton(title: "宇宙视图", target: self, action: #selector(kbToggleUniverse))
            MPStudio.styleOutline(ub, on: false)
            sh.status.extras = [ub]
            kbUniverseButton = ub
        } else {
            // 页签栏
            let tabBar = MPTabBar(frame: NSRect(x: 0, y: bodyH - tabH, width: w, height: tabH))
            tabBar.autoresizingMask = [.width, .minYMargin]
            nb.addSubview(tabBar)
            kbTabBar = tabBar
            for (i, t) in ["客户 0", "目录 0"].enumerated() {
                let b = ehButton(t, action: #selector(kbSideTabTapped(_:)), tag: i)
                tabBar.addSubview(b); tabBar.left.append(b); kbSideTabs.append(b)
            }
            for (i, t) in ["总览", "知识图谱", "待办 0", "时间线", "标签 0", "检索"].enumerated() {
                let b = ehButton(t, action: #selector(kbViewTabTapped(_:)), tag: i)
                tabBar.addSubview(b); tabBar.center.append(b); kbViewTabs.append(b)
            }
            let demoB = ehButton("演示", action: #selector(kbDemoTapped))
            for b in [ehButton("重新读库", action: #selector(kbReloadTapped)),
                      ehButton("截图", action: #selector(kbShotTapped)),
                      demoB,
                      ehButton("说明", action: #selector(kbHelpTapped))] {
                tabBar.addSubview(b); tabBar.right.append(b)
            }
            kbDemoButton = demoB
            // 豆包（办公模式）· 2026-12-17：看板风的月亮 —— 点一下切深浅
            if MPDash.on {
                let moon = ehButton(MPDash.dark ? "☀" : "☾", action: #selector(kbDashDarkTapped))
                tabBar.addSubview(moon); tabBar.right.append(moon)
                kbMoonButton = moon
            }
        }

        // 左栏
        let sideScroll = NSScrollView(frame: NSRect(x: 0, y: statusH, width: sideW, height: midH))
        sideScroll.hasVerticalScroller = true
        sideScroll.drawsBackground = false
        sideScroll.borderType = .noBorder
        let side = MPListView(frame: NSRect(x: 0, y: 0, width: sideW, height: midH))
        side.autoresizingMask = [.width]
        side.padX = 12
        sideScroll.documentView = side
        kbSide = side
        kbSideScroll = sideScroll

        // 中间：图谱区
        let g = MPHorizonGraphView(frame: NSRect(x: 0, y: 0, width: cw, height: midH))
        g.onSelect = { [weak self] i in self?.kbGraphSelected(i) }
        g.onOpen = { [weak self] i in
            guard let self, i < MPIndex.shared.notes.count else { return }
            self.openInObsidian(MPIndex.shared.notes[i])
        }
        kbGraph = g
        let area = MPGraphArea(canvas: g)
        area.search.target = self
        area.search.action = #selector(kbSearchChanged)
        area.search.sendsSearchStringImmediately = true
        for (i, t) in ["类型：全部", "类型：客户", "类型：笔记"].enumerated() {
            let b = ehButton(t, action: #selector(kbTypePillTapped(_:)), tag: i)
            area.addPill(b); kbTypePills.append(b)
        }
        for (i, t) in ["聚合：无", "聚合：客户项目", "聚合：目录"].enumerated() {
            let b = ehButton(t, action: #selector(kbClusterPillTapped(_:)), tag: i)
            area.addPill(b); kbClusterPills.append(b)
        }
        kbArea = area

        // 中间：列表区（总览 / 待办 / 时间线）
        let ls = NSScrollView(frame: NSRect(x: sideW, y: statusH, width: cw, height: midH))
        ls.hasVerticalScroller = true
        ls.drawsBackground = false
        ls.borderType = .noBorder
        ls.isHidden = true
        let list = MPListView(frame: NSRect(x: 0, y: 0, width: cw, height: midH))
        list.autoresizingMask = [.width]
        list.backgroundColor = EHT.side
        list.padX = 20
        ls.documentView = list
        kbList = list
        kbListScroll = ls

        // 中间：宇宙视图
        let uni = MPUniverseView(frame: NSRect(x: sideW, y: statusH, width: cw, height: midH))
        uni.isHidden = true
        uni.onPick = { [weak self] hub in self?.kbSelectCustomer(hub, focus: false) }
        kbUniverse = uni

        // 右侧抽屉
        let ds = NSScrollView(frame: NSRect(x: w - drawerW, y: statusH, width: drawerW, height: midH))
        ds.hasVerticalScroller = true
        ds.drawsBackground = false
        ds.borderType = .noBorder
        let drawer = MPListView(frame: NSRect(x: 0, y: 0, width: drawerW, height: midH))
        drawer.autoresizingMask = [.width]
        drawer.padX = 16
        drawer.backgroundColor = MPK.bar
        ds.documentView = drawer
        kbDrawer = drawer
        kbDrawerScroll = ds

        if let sh = shell {
            // 豆包（办公模式）· 2026-12-17：设计稿的三栏 —— 左（进度 + 趋势 + 来源清单）、中（内容卡）、右（日期砖 + 详情卡）。
            // 清单 / 图谱 / 列表 / 详情还是原来那几套视图，只是换了外壳，所以渲染代码一行都不用改。
            sh.rail.sources.addScroll(sideScroll)
            for v in [area, ls, uni] {
                v.frame = sh.center.bounds
                v.autoresizingMask = [.width, .height]
                sh.center.addSubview(v)
            }
            ds.autoresizingMask = [.width, .height]
            sh.inspector.detail.addSubview(ds)
        } else if MPDash.on {
            // 豆包（办公模式）· 2026-12-17：看板风的三栏 —— 左（进度 + 趋势 + 清单）、中（内容）、右（日期 + 详情）
            let cols = MPDashColumns(frame: NSRect(x: 0, y: statusH, width: w, height: midH))
            cols.autoresizingMask = [.width, .height]
            nb.addSubview(cols)
            kbDashColumns = cols

            let kpi = MPDashKPIView(frame: NSRect(x: 0, y: 0, width: MPDashColumns.leftW, height: MPDashKPIView.height))
            cols.left.addSubview(kpi)
            let trend = MPDashTrendView(frame: NSRect(x: 0, y: 0, width: MPDashColumns.leftW, height: MPDashTrendView.height))
            trend.onPick = { [weak self] i in self?.kbDashDayPicked(i) }
            cols.left.addSubview(trend)
            let sideCard = MPDashCard()
            sideScroll.autoresizingMask = [.width, .height]   // 跟着卡片走（MPDashCard.layout 会把它铺满）
            sideCard.addSubview(sideScroll)
            cols.left.addSubview(sideCard)
            cols.left.fixed = [.init(view: kpi, height: MPDashKPIView.height, collapsible: false),
                               .init(view: trend, height: MPDashTrendView.height, collapsible: true)]
            cols.left.filler = sideCard
            kbDashKPI = kpi
            kbDashTrend = trend

            for v in [area, ls, uni] {
                v.frame = cols.mid.bounds
                v.autoresizingMask = [.width, .height]
                cols.mid.addSubview(v)
            }

            ds.frame = cols.right.card.bounds
            ds.autoresizingMask = [.width, .height]
            cols.right.card.addSubview(ds)
            kbDashPanel = cols.right
        } else {
            sideScroll.autoresizingMask = [.height, .maxXMargin]
            let sideLine = lineView(NSRect(x: sideW - 1, y: 0, width: 1, height: midH), EHT.line)
            sideLine.autoresizingMask = [.height, .minXMargin]
            sideScroll.addSubview(sideLine)
            nb.addSubview(sideScroll)

            area.frame = NSRect(x: sideW, y: statusH, width: cw, height: midH)
            area.autoresizingMask = [.width, .height]
            nb.addSubview(area)
            ls.autoresizingMask = [.width, .height]
            nb.addSubview(ls)
            uni.autoresizingMask = [.width, .height]
            nb.addSubview(uni)

            ds.autoresizingMask = [.minXMargin, .height]
            let drawerLine = lineView(NSRect(x: 0, y: 0, width: 1, height: midH), EHT.line)
            drawerLine.autoresizingMask = [.height, .maxXMargin]
            ds.addSubview(drawerLine)
            nb.addSubview(ds)
        }

        // 底栏状态条
        if let sh = shell {
            kbStatus = sh.status.stats
        } else {
            let status = NSView(frame: NSRect(x: 0, y: 0, width: w, height: statusH))
            status.autoresizingMask = [.width, .maxYMargin]
            status.wantsLayer = true
            status.layer?.backgroundColor = MPK.bar.cgColor
            let st = NSTextField(labelWithString: "")
            st.font = EHT.mono(10.5)
            st.textColor = EHT.text3
            st.lineBreakMode = .byTruncatingTail
            st.frame = NSRect(x: 14, y: 5, width: w - 250, height: 16)
            st.autoresizingMask = [.width]
            status.addSubview(st)
            kbStatus = st
            let ub = ehButton("宇宙视图", action: #selector(kbToggleUniverse))
            ub.frame = NSRect(x: w - 96, y: 3, width: 82, height: 20)
            ub.autoresizingMask = [.minXMargin]
            status.addSubview(ub)
            kbUniverseButton = ub
            // 豆包（办公模式）· 2026-12-17：风格开关 —— 看板风 ⇄ 跟随皮肤，两个方向都要能切。
            // 按钮一直都在，标题写当前是哪种：之前只在看板风里建这个按钮，用户切到「跟随皮肤」后按钮就没了、回不去看板风。
            let sb = ehButton("风格：" + MPKbStyle.current.title, action: #selector(kbDashStyleTapped))
            sb.frame = NSRect(x: w - 196, y: 3, width: 92, height: 20)
            sb.autoresizingMask = [.minXMargin]
            status.addSubview(sb)
            kbStyleButton = sb
            nb.addSubview(status)
        }

        kbToast = MPToast(host: nb)
        kbStylePills()
        if MPDash.on { nb.layoutSubtreeIfNeeded() }   // 先把三栏摆好，后面渲染列表时宽度才是对的
    }

    // MARK: 整页渲染

    private func kbDate(_ i: Int) -> Date { i < kbMtimes.count ? kbMtimes[i] : .distantPast }

    private func kbCustomersSorted() -> [MPCustomer] {
        MPCustomerIndex.shared.customers.sorted {
            EHT.lineOrder($0.line) == EHT.lineOrder($1.line) ? $0.key < $1.key : EHT.lineOrder($0.line) < EHT.lineOrder($1.line)
        }
    }

    private func kbScrollTop(_ scroll: NSScrollView?) {
        (scroll?.contentView as? NSClipView)?.scroll(to: .zero)
    }

    private func kbRenderAll() {
        let idx = MPIndex.shared
        if !kbLoaded {
            kbMtimes = idx.notes.map { n in
                let a = try? FileManager.default.attributesOfItem(atPath: n.url.path)
                return (a?[.modificationDate] as? Date) ?? Date.distantPast
            }
            if !idx.notes.isEmpty {
                kbGraph?.reloadData()
                kbGraph?.fitAll(animate: false)
                kbLoaded = true
            }
        }
        if MPCustomerIndex.shared.isBuilt { MPCustomerIndex.shared.prepareAll() }
        kbRenderSide()
        kbRenderDrawer()
        kbRenderList()
        kbRenderStatus()
        kbRenderTabs()
        kbStylePills()
        kbApplyView()
        kbRefreshDash()
    }

    private func kbApplyView() {
        let graph = kbView == "graph"
        // 豆包（办公模式）· 2026-12-16：检索视图占满中间（左右两栏让位）；顶栏搜索框只在检索视图里出现
        let searching = kbView == "search"
        let knowing = (modeControl?.selectedSegment ?? 0) == 0
        kbArea?.isHidden = searching || !graph
        kbListScroll?.isHidden = searching || graph || kbView == "universe"
        kbUniverse?.isHidden = searching || kbView != "universe"
        kbUniverse?.selectedHub = customerHub
        kbSideScroll?.isHidden = searching
        kbDrawerScroll?.isHidden = searching
        searchBox?.isHidden = !searching
        search?.isHidden = !(knowing && searching)
        searchWell?.isHidden = !(knowing && searching)
        relayoutButton?.isHidden = knowing && !searching
        kbStudio?.searching = searching
        if graph { kbGraph?.needsDisplay = true }
    }

    private func kbRenderSide() {
        guard let side = kbSide else { return }
        let idx = MPIndex.shared
        let ci = MPCustomerIndex.shared
        var out: [MPListView.Item] = []
        if kbView == "tags" {
            out = kbTagSideItems()
        } else if idx.notes.isEmpty {
            out = [.hint("正在读库…")]
        } else if kbSideMode == "cust" {
            if ci.isBuilt, !ci.customers.isEmpty {
                var byLine: [String: [MPCustomer]] = [:]
                for c in ci.customers { byLine[c.line, default: []].append(c) }
                for line in byLine.keys.sorted(by: { MPCustomerLine.sortIndex($0) < MPCustomerLine.sortIndex($1) }) {
                    let cs = byLine[line]!.sorted { $0.key < $1.key }
                    out.append(.lineGroup(line, cs.count))
                    for c in cs {
                        out.append(.customer(c.hub, c.key, c.stage, c.line, c.strong.count + c.mentions.count,
                                             c.todos.count, c.hub == customerHub) { [weak self] in
                            self?.kbSelectCustomer(c.hub, focus: true)
                        })
                    }
                }
            } else {
                out = [.hint("还没找到客户档案。\n\n在 04_客户项目/ 里建一篇「客户-XX.md」（frontmatter 写 type: 客户档案），这里就会按 MCS / MTC / MBB / AIC 归口列出来。")]
            }
        } else {
            var count: [String: Int] = [:]
            for n in idx.notes { count[n.folder, default: 0] += 1 }
            for f in count.keys.sorted(by: { count[$0]! > count[$1]! }) {
                out.append(.folder(f, count[f]!, f == kbFolder) { [weak self] in self?.kbPickFolder(f) })
            }
        }
        side.items = out
        kbScrollTop(kbSideScroll)
    }

    private func kbRenderDrawer(keepScroll: Bool = false) {
        guard let drawer = kbDrawer else { return }
        let idx = MPIndex.shared
        let ci = MPCustomerIndex.shared
        var out: [MPListView.Item] = []
        if kbView == "tags" {
            out = kbTagFile != nil ? kbTagFileItems(kbTagFile!) : kbTagHomeItems()
        } else if idx.notes.isEmpty {
            out = [.hint("正在读库…")]
        } else if let h = customerHub, h < idx.notes.count, let c = ci.hubOf[h] {
            out = kbCustomerItems(c)
        } else if let i = kbSelectedNote, i < idx.notes.count {
            out = kbNoteItems(i)
        } else if MPDash.on, let d = kbDaySelected, d < kbDashDays.count {
            out = kbDayItems(d)
        } else {
            out = kbOverviewDrawerItems()
        }
        drawer.items = out
        if !keepScroll { kbScrollTop(kbDrawerScroll) }
    }

    // MARK: 看板风（豆包（办公模式）· 2026-12-17，见 MPDashboard.swift）

    /// 刷新左上的进度百分比、近 7 天趋势、右侧面板的日期
    private func kbRefreshDash() {
        guard MPDash.on else { return }
        // 进度：客户档案的字段收集到哪一步了
        var total = 0, missing = 0, projects = 0
        let customers = MPCustomerIndex.shared.customers
        for c in customers {
            for g in c.groups {
                for f in g.fields { total += 1; if f.isMissing { missing += 1 } }
            }
            for p in c.projects {
                projects += 1
                for f in p.fields { total += 1; if f.isMissing { missing += 1 } }
            }
        }
        let percent: Int? = total > 0 ? Int((Double(total - missing) * 100 / Double(total)).rounded()) : nil
        let detailOne = total > 0
            ? "已收集 \(total - missing) / \(total) 项 · \(customers.count) 个客户 · \(projects) 个项目"
            : (customers.isEmpty ? "还没有客户档案" : "\(customers.count) 个客户 · 还没有可统计的字段")
        let detailTwo = total > 0
            ? "已收集 \(total - missing) / \(total) 项\n\(customers.count) 个客户 · \(projects) 个项目"
            : detailOne

        // 趋势：近 7 天每天更新了几篇笔记（今天在最后一格），并跟上个 7 天比
        let now = Date()
        let days = MPDash.trend(kbMtimes, now: now)
        kbDashDays = days
        if let s = kbDaySelected, s >= days.count { kbDaySelected = nil }
        let prev = MPDash.trend(kbMtimes, now: now.addingTimeInterval(-7 * 86400)).reduce(0) { $0 + $1.count }

        // 日期：没选日子就显示今天，选了就是那一天
        let caption: String, dateText: String, subText: String
        if let s = kbDaySelected, s < days.count {
            caption = "当天更新"
            dateText = MPDashDate.cn(days[s].date)
            subText = "\(MPDashDate.weekday(days[s].date)) · 更新 \(days[s].count) 篇"
        } else {
            caption = "今天"
            dateText = MPDashDate.cn(now)
            subText = "\(MPDashDate.weekday(now)) · 近 7 天更新 \(days.reduce(0) { $0 + $1.count }) 篇"
        }

        // 豆包（办公模式）· 2026-12-17：设计稿和看板两套外壳各喂各的视图
        if let kpi = kbStudioKPI, let trend = kbStudioTrend, let tile = kbStudioTile {
            kpi.percent = percent
            kpi.detail = detailTwo
            trend.days = days
            trend.selected = kbDaySelected
            trend.prevTotal = prev
            tile.caption = caption
            tile.dateText = dateText
            tile.subText = subText
            return
        }
        guard let kpi = kbDashKPI, let trend = kbDashTrend, let panel = kbDashPanel else { return }
        kpi.percent = percent
        kpi.detail = detailOne
        trend.days = days
        trend.selected = kbDaySelected
        trend.prevTotal = prev
        panel.caption = caption
        panel.dateText = dateText
        panel.subText = subText
    }

    /// 趋势图里点了某根柱子：选这一天（再点一次取消），抽屉列出这一天更新过的笔记
    private func kbDashDayPicked(_ i: Int?) {
        kbDaySelected = i
        customerHub = nil
        kbSelectedNote = nil
        kbGraph?.restoreSelection(nil)
        kbUniverse?.selectedHub = nil
        kbRenderSide()
        kbRenderDrawer()
        kbRenderStatus()
        kbRefreshDash()
    }

    /// 点月亮：看板风的深色 / 浅色（token 是搭建时读的，所以整窗重搭，状态带走）
    @objc private func kbDashDarkTapped() {
        MPDash.dark.toggle()
        rebuildPalace()
    }

    /// 「风格」：三套轮着切（设计稿 → 看板 → 皮肤 → 设计稿）
    @objc private func kbDashStyleTapped() {
        MPKbStyle.current = MPKbStyle.current.next
        rebuildPalace()
    }

    /// 底栏「风格」三段控件：直接选哪一套（设计稿 / 看板 / 皮肤）
    @objc private func kbStylePicked(_ sender: NSButton) {
        let all: [MPKbStyle] = [.studio, .dash, .skin]
        guard sender.tag < all.count, all[sender.tag] != MPKbStyle.current else { return }
        MPKbStyle.current = all[sender.tag]
        rebuildPalace()
    }

    /// 抽屉：某一天更新过的笔记
    private func kbDayItems(_ d: Int) -> [MPListView.Item] {
        let day = kbDashDays[d]
        let idx = MPIndex.shared
        var out: [MPListView.Item] = []
        out.append(.title(MPDashDate.cn(day.date), "\(MPDashDate.weekday(day.date)) · 更新 \(day.count) 篇", nil))
        out.append(.gap(4))
        var hit = 0
        for (i, n) in idx.notes.enumerated() {
            guard i < kbMtimes.count, MPDashDate.cal.isDate(kbMtimes[i], inSameDayAs: day.date) else { continue }
            hit += 1
            out.append(.note(false, n.title, n.folder, { [weak self] in self?.kbSelectNote(i, focus: true) }))
        }
        if hit == 0 { out.append(.hint("这一天没有更新过笔记")) }
        out.append(.gap(6))
        out.append(.hint("点柱子选一天，再点一次取消；点笔记回到它的详情。"))
        return out
    }

    private func kbRenderList() {
        guard let list = kbList else { return }
        switch kbView {
        case "overview": list.items = kbOverviewItems()
        case "todos": list.items = kbTodoItems()
        case "timeline": list.items = kbTimelineItems()
        case "tags": list.items = kbTagItems()
        default: list.items = []
        }
        kbScrollTop(kbListScroll)
    }

    private func kbRenderStatus() {
        let idx = MPIndex.shared
        let ci = MPCustomerIndex.shared
        let nCust = ci.isBuilt ? ci.customers.count : 0
        let todos = ci.isBuilt ? ci.customers.reduce(0) { $0 + $1.todos.count } : 0
        let links = kbGraph?.linkCount ?? 0
        var s = "\(idx.notes.count) 篇笔记 · \(links) 条双链 · \(nCust) 个客户项目 · \(todos) 条待办"
        if let h = customerHub, let c = ci.hubOf[h] { s += " · 当前聚焦 \(c.key)" }
        else if let i = kbSelectedNote, i < idx.notes.count { s += " · 当前聚焦 \(idx.notes[i].title)" }
        kbStatus?.stringValue = s
        // 开场只对最大连通块取景：孤立的笔记在画面外，说明里如实写清楚
        let mainN = kbGraph?.mainCount ?? idx.notes.count
        let nodeText = mainN < idx.notes.count
            ? "主图谱 \(mainN) / 共 \(idx.notes.count) 个节点（孤立笔记在画面外，拖拽可看）"
            : "\(idx.notes.count) 个节点"
        kbArea?.stats.stringValue = "知识图谱 · \(nodeText) · \(links) 条双链 · \(nCust) 个客户枢纽 · 滚轮缩放 / 拖拽平移 / 双击去 Obsidian"
    }

    // MARK: 标签视图（豆包（办公模式）· 2026-12-10：按标签浏览所有文件）

    private func kbRelPath(_ u: URL) -> String {
        let root = FDLayout.root.path
        let p = u.path
        return p.hasPrefix(root + "/") ? String(p.dropFirst(root.count + 1)) : p
    }

    private func kbTagSideItems() -> [MPListView.Item] {
        let all = FDTags.allFiles()
        var out: [MPListView.Item] = []
        out.append(.folder("全部文件", all.count, kbTag.isEmpty) { [weak self] in self?.kbPickTag("") })
        let tags = FDTags.allTags()
        var shown = 0
        for t in tags {
            let n = FDTags.files(with: t.tag).count
            guard n > 0 else { continue }
            shown += 1
            out.append(.folder(t.tag, n, t.tag == kbTag) { [weak self] in self?.kbPickTag(t.tag) })
        }
        if shown == 0 {
            out.append(.hint("还没有标签。\n\n把文件拖给 KuroCat 归档，标签会写进文件名尾部；也可以在归位页点一条记录给它打标签。"))
        }
        return out
    }

    private func kbTagItems() -> [MPListView.Item] {
        let files: [(URL, FDTags.Entry)]
        if kbTag.isEmpty {
            files = FDTags.allFiles()
        } else {
            files = FDTags.files(with: kbTag).map { ($0, FDTags.cached($0) ?? FDTags.Entry()) }
        }
        guard !files.isEmpty else {
            return [.hint(kbTag.isEmpty
                          ? "标签库里还没有文件。\n\n把文件拖给 KuroCat 归档，标签会写进文件名尾部；也可以在归位页点一条记录给它打标签。"
                          : "「\(kbTag)」下还没有文件。")]
        }
        var out: [MPListView.Item] = []
        out.append(.title(kbTag.isEmpty ? "全部文件" : "#\(kbTag)",
                          "\(files.count) 个文件 · 标签写在文件名尾部，Windows / Linux 打开也能看见", nil))
        out.append(.gap(4))
        var byDir: [String: [(URL, FDTags.Entry)]] = [:]
        for f in files {
            let dir = (kbRelPath(f.0) as NSString).deletingLastPathComponent
            byDir[dir.isEmpty ? "（根目录）" : dir, default: []].append(f)
        }
        for d in byDir.keys.sorted() {
            out.append(.section(d, "\(byDir[d]!.count)"))
            for (u, e) in byDir[d]! {
                out.append(.note(false, FDTags.plainName(u), e.tags.map { "#\($0)" }.joined(separator: " ")) { [weak self] in
                    self?.kbPickTagFile(u)
                })
            }
        }
        return out
    }

    private func kbTagHomeItems() -> [MPListView.Item] {
        let tags = FDTags.allTags().filter { $0.n > 0 }
        var out: [MPListView.Item] = []
        out.append(.title("标签", "\(tags.count) 个标签 · \(FDTags.allFiles().count) 个文件", nil))
        out.append(.hint("左边选一个标签，中间列这个标签下的所有文件；点文件看详情，可以在这里改标签。\n\n标签写在文件名尾部（原名 [#标签].ext），不依赖 Finder 标签，Windows / Linux 客户端也能用。"))
        if !tags.isEmpty {
            out.append(.section("用得最多", ""))
            out.append(.chips(tags.prefix(14).map { t in
                (t.tag, t.user ? EHT.amber : EHT.cyan, t.tag == kbTag, { [weak self] in self?.kbPickTag(t.tag) } as (() -> Void)?)
            }))
        }
        return out
    }

    private func kbTagFileItems(_ u: URL) -> [MPListView.Item] {
        let e = FDTags.refresh(u)
        var out: [MPListView.Item] = []
        out.append(.title(FDTags.plainName(u), kbRelPath(u), nil))
        out.append(.section("标签", "\(e.tags.count)/\(FDTags.maxTags)"))
        if e.tags.isEmpty {
            out.append(.hint("还没有标签。"))
        } else {
            out.append(.chips(e.tags.map { t in
                (t, e.user.contains(t) ? EHT.amber : EHT.cyan, false, nil as (() -> Void)?)
            }))
        }
        out.append(.button("改标签…") { FDTagPanel.shared.show(for: u, note: "宫殿") })
        out.append(.button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([u]) })
        out.append(.gap(6))
        out.append(.field("文件名", u.lastPathComponent, false, nil))
        out.append(.field("位置", kbRelPath(u), false, nil))
        let size = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        out.append(.field("大小", ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file), false, nil))
        let upd: String = {
            guard !e.updated.isEmpty, let d = ISO8601DateFormatter().date(from: e.updated) else { return "—" }
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH:mm"
            return f.string(from: d)
        }()
        out.append(.field("标签更新", upd, false, nil))
        out.append(.hint("蓝 = 系统起的，琥珀 = 你打的。\n在资源管理器里改文件名里的 [#…] 段，等于改标签。"))
        return out
    }

    private func kbPickTag(_ t: String) {
        kbTag = (t == kbTag && !t.isEmpty) ? "" : t
        kbTagFile = nil
        kbRenderSide()
        kbRenderList()
        kbRenderDrawer()
    }

    private func kbPickTagFile(_ u: URL) {
        kbTagFile = u
        kbRenderDrawer()
    }

    /// 标签变了（改名 / 增删）：标签视图跟着刷新
    private func kbTagsChanged(_ ch: FDTags.Change?) {
        if let ch, let cur = kbTagFile, ch.from.path == cur.path { kbTagFile = ch.to }
        if let cur = kbTagFile, !FileManager.default.fileExists(atPath: cur.path) { kbTagFile = nil }
        kbRenderSide()
        kbRenderList()
        kbRenderDrawer(keepScroll: true)
        kbRenderTabs()
    }

    private func kbRenderTabs() {
        let idx = MPIndex.shared
        let ci = MPCustomerIndex.shared
        var folderCount: [String: Int] = [:]
        for n in idx.notes { folderCount[n.folder, default: 0] += 1 }
        let todos = ci.isBuilt ? ci.customers.reduce(0) { $0 + $1.todos.count } : 0
        let sideTitles = ["客户 \(ci.isBuilt ? ci.customers.count : 0)", "目录 \(folderCount.count)"]
        for (i, b) in kbSideTabs.enumerated() where i < sideTitles.count {
            b.title = sideTitles[i]
            ehStyle(b, on: (i == 0) == (kbSideMode == "cust"))
        }
        let tagCount = FDTags.allTags().filter { $0.n > 0 }.count
        let viewTitles = ["总览", "知识图谱", "待办 \(todos)", "时间线", "标签 \(tagCount)", "检索"]
        let cur = ["overview", "graph", "todos", "timeline", "tags", "search"].firstIndex(of: kbView) ?? -1
        for (i, b) in kbViewTabs.enumerated() where i < viewTitles.count {
            b.title = viewTitles[i]
            ehStyle(b, on: i == cur)
        }
        kbTabBar?.leftOn = kbSideMode == "cust" ? 0 : 1
        kbTabBar?.centerOn = cur
        kbUniverseButton?.title = kbView == "universe" ? "返回图谱" : "宇宙视图"
        ehStyle(kbUniverseButton, on: kbView == "universe")

        // 豆包（办公模式）· 2026-12-17：设计稿 —— 分段控件跟着当前视图 / 来源 / 风格走
        kbStudioViews?.selected = cur
        kbStudioViews?.refresh()
        kbStudioSide?.selected = kbSideMode == "cust" ? 0 : 1
        kbStudioSide?.refresh()
        kbStudioStyles?.selected = MPKbStyle.current.index
        kbStudioStyles?.refresh()
        kbStudioCounts?.stringValue = "\(idx.notes.count) 篇笔记 · \(folderCount.count) 个目录 · \(tagCount) 个标签"
        if MPStudio.on, let ub = kbUniverseButton { MPStudio.styleOutline(ub, on: kbView == "universe") }
        (kbMoonButton as? MPStudioGhostButton)?.restyle()
    }

    private func kbStylePills() {
        // 豆包（办公模式）· 2026-12-15：下标越界保护（按钮数超过标题数就跳过，不崩）
        let typeKeys = ["all", "cust", "note"], clusterKeys = ["none", "cust", "folder"]
        for (i, b) in kbTypePills.enumerated() where i < typeKeys.count {
            if MPStudio.on { MPStudio.stylePill(b, on: typeKeys[i] == kbType) }
            else { pillStyle(b, on: typeKeys[i] == kbType, color: EHT.cyan) }
        }
        for (i, b) in kbClusterPills.enumerated() where i < clusterKeys.count {
            if MPStudio.on { MPStudio.stylePill(b, on: clusterKeys[i] == kbCluster) }
            else { pillStyle(b, on: clusterKeys[i] == kbCluster, color: EHT.violet) }
        }
    }

    // MARK: 左栏 / 抽屉 / 列表内容

    private func kbCustomerItems(_ c: MPCustomer) -> [MPListView.Item] {
        var out: [MPListView.Item] = []
        let stage = c.stage.isEmpty ? "阶段未记录" : c.stage
        out.append(.title(c.key, "\(c.line) · \(stage) · 更新 \(c.updated.isEmpty ? "—" : c.updated)", EHT.lineColor(c.line)))
        var chips: [(String, NSColor?, Bool, (() -> Void)?)] = [(c.line, EHT.lineColor(c.line), false, nil)]
        if !MPDoc.isMissing(c.status) { chips.append((c.status, nil, false, nil)) }
        if !MPDoc.isMissing(c.risk) { chips.append(("风险 " + c.risk, EHT.red, false, nil)) }
        if !c.source.isEmpty { chips.append((c.source, nil, false, nil)) }
        out.append(.chips(chips))
        let related = c.strong.count + c.mentions.count
        out.append(.button("在图谱里看全部 \(related) 篇相关笔记") { [weak self] in
            guard let self else { return }
            self.kbSetView("graph")
            self.kbGraph?.fit([c.hub] + c.strong + c.mentions, pad: 90, maxZoom: 1.2)
        })
        let custLack = c.groups.reduce(0) { $0 + $1.fields.filter { $0.isMissing }.count }
        let projLack = c.projects.reduce(0) { $0 + $1.missingCount }
        let btnTitle = c.projects.isEmpty
            ? (custLack > 0 ? "完善客户信息 · 还有 \(custLack) 项未收集" : "补充 / 修改客户信息")
            : "完善客户信息 · 客户层缺 \(custLack) 项 · \(c.projects.count) 个项目共缺 \(projLack) 项"
        out.append(.button(btnTitle) { [weak self] in
            self?.kbOpenEditCard(c, focus: nil, project: nil)
        })

        // 重要事项：待办（琥珀高亮）
        if c.todos.isEmpty {
            out.append(.alertHead("待办", 0, EHT.green))
            out.append(.alertEmpty("目前没有未完成的待办。"))
        } else {
            out.append(.alertHead("待办", c.todos.count, EHT.amber))
            for t in c.todos.prefix(12) {
                let act: (() -> Void)? = t.note.map { n in { [weak self] in self?.kbSelectNote(n, focus: true) } }
                out.append(.alertRow(t.text, t.source, EHT.amber, act))
            }
        }
        out.append(.alertEnd)

        // 重要事项：风险（红框）
        if !c.riskNotes.isEmpty || !MPDoc.isMissing(c.risk) {
            out.append(.gap(4))
            let title = MPDoc.isMissing(c.risk) ? "风险与雷区" : "风险与雷区 · " + c.risk
            out.append(.alertHead(title, c.riskNotes.count, EHT.red))
            for r in c.riskNotes.prefix(6) { out.append(.alertRow(r, "", EHT.red, nil)) }
            out.append(.alertEnd)
        }

        // 客户层：已收集的信息（按评估表范围）
        for g in c.groups {
            let have = g.fields.filter { !$0.isMissing }
            let lack = g.fields.filter { $0.isMissing }
            if have.isEmpty && lack.isEmpty { continue }
            out.append(.section("客户层 · " + g.title, g.hint))
            // 点字段（未收集或已收集）都弹补录卡片，保存后直接写回客户档案
            for f in have {
                out.append(.field(f.label, f.value ?? "", false) { [weak self] in self?.kbOpenEditCard(c, focus: f.label, project: nil) })
            }
            for f in lack {
                out.append(.field(f.label, "未收集", true) { [weak self] in self?.kbOpenEditCard(c, focus: f.label, project: nil) })
            }
        }

        // 项目层：客户项目并行，各项目的字段互不相通
        if !c.projects.isEmpty {
            out.append(.section("客户项目（并行）", "\(c.projects.count) 个"))
            let selName = kbDrawerProject[c.hub]
            let sel = c.projects.first { $0.name == selName } ?? c.projects[0]
            var chips: [(String, NSColor?, Bool, (() -> Void)?)] = []
            for p in c.projects {
                let on = p.name == sel.name
                chips.append(("\(p.name) · 缺 \(p.missingCount)", EHT.cyan, on, { [weak self] in
                    self?.kbPickProject(c.hub, p.name)
                }))
            }
            chips.append(("＋ 新建项目", EHT.green, false, { [weak self] in
                self?.kbOpenEditCard(c, focus: nil, project: nil, newProject: true)
            }))
            out.append(.chips(chips))
            let merged = sel.merged.isEmpty ? nil : "并入：" + sel.merged.joined(separator: "、")
            out.append(.subhead("项目 · " + sel.name, "未收集 \(sel.missingCount)/\(sel.fields.count)"))
            if let merged { out.append(.hint(merged + "（同一型号的台账行；在卡片里可以拆成独立项目）")) }
            for g in sel.groups {
                out.append(.section(g.title, nil))
                for f in g.fields where !f.isMissing {
                    out.append(.field(f.label, f.value ?? "", false) { [weak self] in
                        self?.kbOpenEditCard(c, focus: f.label, project: sel.name)
                    })
                }
                for f in g.fields where f.isMissing {
                    out.append(.field(f.label, "未收集", true) { [weak self] in
                        self?.kbOpenEditCard(c, focus: f.label, project: sel.name)
                    })
                }
            }
        }

        if !c.ledger.isEmpty {
            out.append(.section("项目与型号台账", "\(c.ledger.count) 条"))
            for (label, value) in c.ledger.prefix(12) { out.append(.field(label, value, false, nil)) }
        }

        for b in c.reqBuckets {
            out.append(.section(b.title, "\(b.rows.count) 条"))
            for r in b.rows.prefix(20) {
                let act: (() -> Void)? = r.note.map { n in { [weak self] in self?.kbSelectNote(n, focus: true) } }
                out.append(.req(r.topic, r.detail, act))
            }
        }

        if !c.comms.isEmpty {
            out.append(.section("沟通记录", "最近 \(min(c.comms.count, 8)) 条"))
            for m in c.comms.prefix(8) { out.append(.comm(m.date, m.form, m.point)) }
        }

        let notes = MPIndex.shared.notes
        if !c.strong.isEmpty {
            out.append(.section("相关笔记", "\(c.strong.count) 篇 · 双链 / 路径 / 标题命中"))
            for i in c.strong.sorted(by: { notes[$0].rel < notes[$1].rel }) where i < notes.count {
                out.append(.note(true, notes[i].title, notes[i].folder) { [weak self] in self?.kbSelectNote(i, focus: true) })
            }
        }
        if !c.mentions.isEmpty {
            out.append(.section("正文提及", "\(c.mentions.count) 篇"))
            for i in c.mentions.sorted(by: { notes[$0].rel < notes[$1].rel }) where i < notes.count {
                out.append(.note(false, notes[i].title, notes[i].folder) { [weak self] in self?.kbSelectNote(i, focus: true) })
            }
        }
        return out
    }

    private func kbNoteItems(_ i: Int) -> [MPListView.Item] {
        let idx = MPIndex.shared
        guard i < idx.notes.count else { return [] }
        let n = idx.notes[i]
        let ci = MPCustomerIndex.shared
        let c = ci.isBuilt ? ci.hubOf[i] : nil
        var out: [MPListView.Item] = []
        out.append(.title(n.title, n.rel, c.map { EHT.lineColor($0.line) }))
        var chips: [(String, NSColor?, Bool, (() -> Void)?)] = [
            (n.folder, nil, false, nil),
            ("出链 \(n.out.count) · 被引 \(n.inCount)", nil, false, nil)
        ]
        if let c { chips.append(("客户项目 " + c.key, EHT.lineColor(c.line), false, nil)) }
        out.append(.chips(chips))
        out.append(.button("在 Obsidian 里打开") { [weak self] in self?.openInObsidian(n) })
        if let c {
            out.append(.section("所属客户项目", nil))
            out.append(.note(true, c.key, "\(c.line) · 待办 \(c.todos.count)") { [weak self] in self?.kbSelectCustomer(c.hub, focus: true) })
        }
        if !n.out.isEmpty {
            out.append(.section("出链", "\(n.out.count)"))
            for t in n.out.prefix(24) {
                if let j = idx.byTitle[t], j < idx.notes.count {
                    let m = idx.notes[j]
                    out.append(.note(true, m.title, m.folder) { [weak self] in self?.kbSelectNote(j, focus: true) })
                } else {
                    out.append(.note(false, t, "未建档") { [weak self] in self?.kbToast?.show("「\(t)」还没进知识库") })
                }
            }
        }
        let ins = (0..<idx.notes.count).filter { idx.notes[$0].out.contains(n.title) }
        if !ins.isEmpty {
            out.append(.section("入链", "\(ins.count)"))
            for j in ins.prefix(24) {
                out.append(.note(false, idx.notes[j].title, idx.notes[j].folder) { [weak self] in self?.kbSelectNote(j, focus: true) })
            }
        }
        out.append(.section("正文预览", "只读 · 完整内容在 Obsidian"))
        let text = (try? String(contentsOf: n.url, encoding: .utf8)) ?? "(读不到这篇笔记)"
        out.append(.rich(MDRender.render(text, width: 300)))
        return out
    }

    private func kbRecentIds(_ limit: Int) -> [Int] {
        let idx = MPIndex.shared
        return (0..<idx.notes.count).sorted { kbDate($0) > kbDate($1) }.prefix(limit).map { $0 }
    }

    private func kbOverviewDrawerItems() -> [MPListView.Item] {
        let idx = MPIndex.shared
        let ci = MPCustomerIndex.shared
        let list = ci.isBuilt ? kbCustomersSorted() : []
        var out: [MPListView.Item] = [
            .title("知识库概览", "\(idx.notes.count) 篇笔记 · \(kbGraph?.linkCount ?? 0) 条双链 · \(list.count) 个客户项目", nil),
            .hint("在图谱里点一个节点：客户枢纽 → 这里列出它的待办、风险和已收集的信息；笔记 → 这里看正文与双链。")
        ]
        if !list.isEmpty {
            out.append(.section("客户项目", "点一下聚焦"))
            for c in list {
                out.append(.customer(c.hub, c.key, c.stage, c.line, c.strong.count + c.mentions.count, c.todos.count, false) { [weak self] in
                    self?.kbSelectCustomer(c.hub, focus: true)
                })
            }
        }
        out.append(.section("最近更新", "最近 8 篇"))
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        for i in kbRecentIds(8) {
            out.append(.note(false, idx.notes[i].title, f.string(from: kbDate(i))) { [weak self] in self?.kbSelectNote(i, focus: true) })
        }
        return out
    }

    private func kbOverviewItems() -> [MPListView.Item] {
        let idx = MPIndex.shared
        let ci = MPCustomerIndex.shared
        guard !idx.notes.isEmpty else { return [.hint("正在读库…")] }
        let list = ci.isBuilt ? kbCustomersSorted() : []
        let links = kbGraph?.linkCount ?? 0
        let todos = list.reduce(0) { $0 + $1.todos.count }
        let risks = list.reduce(0) { $0 + $1.riskNotes.count }
        let week = kbMtimes.filter { $0.timeIntervalSinceNow > -7 * 86400 }.count
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        var out: [MPListView.Item] = [
            .title("知识库总览", "\(FD.vault.lastPathComponent) · 读库时间 \(f.string(from: Date()))", nil),
            .metrics([("笔记", "\(idx.notes.count)", "最近 7 天 + \(week)", EHT.bright),
                      ("双链", "\(links)", "已解析的 [[链接]]", EHT.cyan),
                      ("客户项目", "\(list.count)", "MCS / MTC / MBB / AIC 归口", EHT.green),
                      ("待办", "\(todos)", "风险 \(risks) 条", EHT.amber)]),
            .section("客户项目", "点一行看详情"),
            .tableHead(["客户", "产品线", "阶段", "相关", "待办", "风险"], [0.2, 0.11, 0.31, 0.11, 0.11, 0.16])
        ]
        let fr: [CGFloat] = [0.2, 0.11, 0.31, 0.11, 0.11, 0.16]
        for c in list {
            out.append(.tableRow([
                MPListView.Col(c.key, EHT.bright),
                MPListView.Col(c.line, EHT.lineColor(c.line)),
                MPListView.Col(c.stage.isEmpty ? "—" : c.stage, EHT.text2),
                MPListView.Col("\(c.strong.count + c.mentions.count)", EHT.text2, .right),
                MPListView.Col("\(c.todos.count)", c.todos.isEmpty ? EHT.text3 : EHT.amber, .right),
                MPListView.Col("\(c.riskNotes.count)", c.riskNotes.isEmpty ? EHT.text3 : EHT.red, .right)
            ], fr) { [weak self] in self?.kbSelectCustomer(c.hub, focus: true) })
        }
        out.append(.section("最近更新", "最近 12 篇"))
        for i in kbRecentIds(12) {
            out.append(.note(false, idx.notes[i].title, f.string(from: kbDate(i))) { [weak self] in self?.kbSelectNote(i, focus: true) })
        }
        var folderCount: [String: Int] = [:]
        for n in idx.notes { folderCount[n.folder, default: 0] += 1 }
        let top = folderCount.sorted { $0.value > $1.value }
        let maxCount = CGFloat(top.first?.value ?? 1)
        out.append(.section("目录分布", "\(top.count) 个顶层目录"))
        for (name, cnt) in top {
            out.append(.bar(name, cnt, CGFloat(cnt) / maxCount) { [weak self] in self?.kbPickFolder(name) })
        }
        return out
    }

    private func kbTodoItems() -> [MPListView.Item] {
        let ci = MPCustomerIndex.shared
        guard ci.isBuilt else { return [.hint("正在读库…")] }
        let list = kbCustomersSorted()
        let total = list.reduce(0) { $0 + $1.todos.count }
        var lines: [String] = []
        for c in list where !lines.contains(c.line) { lines.append(c.line) }
        var chips: [(String, NSColor?, Bool, (() -> Void)?)] = [
            ("全部 \(total)", nil, kbTodoLine.isEmpty, { [weak self] in self?.kbTodoLine = ""; self?.kbRenderList() })
        ]
        for l in lines {
            let n = list.filter { $0.line == l }.reduce(0) { $0 + $1.todos.count }
            chips.append(("\(l) \(n)", EHT.lineColor(l), kbTodoLine == l, { [weak self] in self?.kbTodoLine = l; self?.kbRenderList() }))
        }
        var out: [MPListView.Item] = [
            .title("待办", "共 \(total) 条未完成 · 来自客户档案里的 - [ ] 复选框 · 点一条去看原文", nil),
            .chips(chips)
        ]
        for c in list where kbTodoLine.isEmpty || c.line == kbTodoLine {
            out.append(.todoHead(c.key, c.stage, c.line, c.todos.count, EHT.lineColor(c.line)) { [weak self] in
                self?.kbSelectCustomer(c.hub, focus: true)
            })
            if c.todos.isEmpty {
                out.append(.todoRow("暂无待办", "", nil))
            } else {
                for t in c.todos {
                    let act: (() -> Void)? = t.note.map { n in { [weak self] in self?.kbSelectNote(n, focus: true) } }
                    out.append(.todoRow(t.text, t.source, act))
                }
            }
        }
        return out
    }

    private func kbTimelineItems() -> [MPListView.Item] {
        let idx = MPIndex.shared
        let ms = kbMtimes.map { $0.timeIntervalSince1970 }.sorted()
        guard !ms.isEmpty else { return [.hint("正在读库…")] }
        let now = Date().timeIntervalSince1970
        let earliest = ms[0]
        let q = ms[min(ms.count - 1, Int(Double(ms.count) * 0.05))]
        let trim = !kbTimelineFull && (q - earliest > 45 * 86400)
        let t0 = trim ? q - 5 * 86400 : earliest - 2 * 86400
        let t1 = now
        let span = max(t1 - t0, 1)
        var out: [MPListView.Item] = [
            .title("时间线", "\(idx.notes.count) 篇笔记按最后修改时间 · 每行一个顶层目录 · 琥珀刻度 = 客户档案", nil),
            .button(kbTimelineFull ? "只看最近一段" : "显示全部（从最早一篇起）") { [weak self] in
                guard let self else { return }
                self.kbTimelineFull.toggle()
                self.kbRenderList()
            }
        ]
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        var ticks: [(CGFloat, String)] = []
        var comps = cal.dateComponents([.year, .month], from: Date(timeIntervalSince1970: t0))
        comps.day = 1; comps.hour = 0; comps.minute = 0; comps.second = 0
        var d = cal.date(from: comps) ?? Date(timeIntervalSince1970: t0)
        d = cal.date(byAdding: .month, value: 1, to: d) ?? d
        while d.timeIntervalSince1970 < t1 {
            let fr = CGFloat((d.timeIntervalSince1970 - t0) / span)
            if fr > 0.02, fr < 0.98 {
                ticks.append((fr, "\(cal.component(.year, from: d))-\(String(format: "%02d", cal.component(.month, from: d)))"))
            }
            d = cal.date(byAdding: .month, value: 1, to: d) ?? d.addingTimeInterval(30 * 86400)
        }
        if ticks.isEmpty { ticks = [(0.03, "最早"), (0.97, "现在")] }
        out.append(.axis(ticks))
        let ci = MPCustomerIndex.shared
        var folderCount: [String: Int] = [:]
        for n in idx.notes { folderCount[n.folder, default: 0] += 1 }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = cal.timeZone
        for folder in folderCount.keys.sorted(by: { folderCount[$0]! > folderCount[$1]! }) {
            var lane: [(CGFloat, Bool, String, (() -> Void)?)] = []
            for (i, n) in idx.notes.enumerated() where n.folder == folder {
                let t = kbDate(i).timeIntervalSince1970
                guard t >= t0 else { continue }
                let fr = CGFloat(min(max((t - t0) / span, 0), 1))
                let hub = ci.isBuilt && ci.hubOf[i] != nil
                lane.append((fr, hub, "\(n.title) · \(f.string(from: kbDate(i)))", { [weak self] in self?.kbSelectNote(i, focus: true) }))
            }
            out.append(.lane(folder, "\(folderCount[folder]!)", lane))
        }
        if trim { out.append(.hint("轴上只画了最近一段；更早的笔记点上面的按钮显示全部。")) }
        return out
    }

    // MARK: 选中与动作

    /// 图谱点选回调：只改状态，不反过来再调图谱
    private func kbGraphSelected(_ i: Int?) {
        kbDaySelected = nil
        if let i, i < MPIndex.shared.notes.count {
            if MPCustomerIndex.shared.isBuilt, let c = MPCustomerIndex.shared.hubOf[i] {
                c.prepare(docs: MPCustomerIndex.shared.docs)
                customerHub = i
                kbSelectedNote = nil
            } else {
                kbSelectedNote = i
                customerHub = nil
            }
        } else {
            customerHub = nil
            kbSelectedNote = nil
        }
        kbRenderSide()
        kbRenderDrawer()
        kbRenderStatus()
        kbUniverse?.selectedHub = customerHub
        kbRefreshDash()
    }

    private func kbSelectCustomer(_ hub: Int, focus: Bool) {
        guard hub >= 0, hub < MPIndex.shared.notes.count,
              let c = MPCustomerIndex.shared.customer(at: hub) else { return }
        kbDaySelected = nil
        c.prepare(docs: MPCustomerIndex.shared.docs)
        customerHub = hub
        kbSelectedNote = nil
        kbFolder = ""
        kbGraph?.setFolder("")
        if kbView != "graph", kbView != "universe" { kbSetView("graph") }
        kbRenderSide()
        kbRenderDrawer()
        kbRenderStatus()
        if kbView == "graph" { kbGraph?.select(hub, focus: focus) }
        kbUniverse?.selectedHub = hub
        kbRefreshDash()
    }

    /// 抽屉里换一个项目（客户项目并行）
    private func kbPickProject(_ hub: Int, _ name: String) {
        kbDrawerProject[hub] = name
        kbRenderDrawer(keepScroll: true)
    }

    /// 打开客户信息补录卡片：focus = 点中的字段标签（nil = 从头开始）；project = 定位到哪个项目；newProject = 直接新建一个项目
    private func kbOpenEditCard(_ c: MPCustomer, focus: String?, project: String?, newProject: Bool = false) {
        guard c.hub < MPIndex.shared.notes.count else { return }
        let note = MPIndex.shared.notes[c.hub]
        c.prepare(docs: MPCustomerIndex.shared.docs)
        MPCustomerEditCard(customer: c, file: note.url, focus: focus, project: project,
                           newProject: newProject, onSaved: { [weak self] text in
            guard let self else { return }
            self.kbToast?.show(text)
            self.reloadKnowledge(reason: "客户信息补录")
        }).show(host: panel)
    }

    private func kbSelectNote(_ i: Int, focus: Bool) {
        guard i >= 0, i < MPIndex.shared.notes.count else { return }
        kbDaySelected = nil
        kbSelectedNote = i
        customerHub = nil
        if kbView != "graph", kbView != "universe" { kbSetView("graph") }
        kbRenderSide()
        kbRenderDrawer()
        kbRenderStatus()
        if kbView == "graph" { kbGraph?.select(i, focus: focus) }
        kbRefreshDash()
    }

    private func kbPickFolder(_ name: String) {
        kbSideMode = "folder"
        kbFolder = (kbFolder == name) ? "" : name
        kbSetView("graph")
        kbGraph?.setFolder(kbFolder)
        if kbFolder.isEmpty { kbGraph?.fitAll() } else { kbGraph?.fitFolder(kbFolder) }
        kbRenderSide()
    }

    private func kbSetView(_ v: String) {
        let was = kbView
        kbView = v
        kbStopDemo()
        kbApplyView()
        kbRenderSide()
        kbRenderList()
        kbRenderDrawer()
        kbRenderTabs()
        // 豆包（办公模式）· 2026-12-16：进 / 出检索视图
        if v == "search" {
            enterSearchView()
        } else if was == "search" {
            meta?.stringValue = ""
            panel?.makeFirstResponder(nil)      // 焦点别留在已经收起来的提问框里
        }
    }

    @objc private func kbSideTabTapped(_ sender: NSButton) {
        kbSideMode = sender.tag == 0 ? "cust" : "folder"
        if kbSideMode == "cust" {
            kbFolder = ""
            kbGraph?.setFolder("")
        }
        kbRenderSide()
        kbRenderTabs()
    }

    @objc private func kbViewTabTapped(_ sender: NSButton) {
        let views = ["overview", "graph", "todos", "timeline", "tags", "search"]
        guard sender.tag < views.count else { return }
        kbSetView(views[sender.tag])
    }

    @objc private func kbTypePillTapped(_ sender: NSButton) {
        guard sender.tag < 3 else { return }
        kbType = ["all", "cust", "note"][sender.tag]
        kbGraph?.setType(kbType)
        kbStylePills()
    }

    @objc private func kbClusterPillTapped(_ sender: NSButton) {
        guard sender.tag < 3 else { return }
        kbCluster = ["none", "cust", "folder"][sender.tag]
        kbGraph?.setCluster(kbCluster)
        kbStylePills()
    }

    @objc private func kbSearchChanged() {
        let q = (kbArea?.search.stringValue ?? "").trimmingCharacters(in: .whitespaces)
        kbGraph?.setQuery(q)
    }

    @objc private func kbReloadTapped() {
        reloadKnowledge(reason: "手动重读")
    }

    @objc private func kbShotTapped() {
        let dir = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let file = dir.appendingPathComponent("KuroCat-知识库-\(Int(Date().timeIntervalSince1970)).png")
        snapshot(to: file.path)
        kbToast?.show("已截图到桌面：\(file.lastPathComponent)")
    }

    @objc private func kbHelpTapped() {
        kbToast?.show("滚轮缩放 · 拖拽平移 · 单击选中（1 跳青 / 2 跳琥珀）· 双击去 Obsidian")
    }

    @objc private func kbToggleUniverse() {
        kbSetView(kbView == "universe" ? "graph" : "universe")
    }

    @objc private func kbDemoTapped() {
        if kbDemoTimer != nil { kbStopDemo(); return }
        guard !MPCustomerIndex.shared.customers.isEmpty else { return }
        kbSetView("graph")
        kbDemoIndex = 0
        kbDemoButton?.title = "停止演示"
        styleAction(kbDemoButton, on: true)
        kbTabBar?.needsLayout = true
        kbStudio?.header.needsLayout = true
        let step: () -> Void = { [weak self] in
            guard let self else { return }
            let list = self.kbCustomersSorted()
            guard !list.isEmpty else { return }
            self.kbSelectCustomer(list[self.kbDemoIndex % list.count].hub, focus: true)
            self.kbDemoIndex += 1
        }
        step()
        kbDemoTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: true) { _ in step() }
    }

    private func kbStopDemo() {
        guard kbDemoTimer != nil else { return }
        kbDemoTimer?.invalidate()
        kbDemoTimer = nil
        kbDemoButton?.title = "演示"
        styleAction(kbDemoButton, on: false)
        kbTabBar?.needsLayout = true
        kbStudio?.header.needsLayout = true
    }

    /// 调试：打开知识库页 → 可选切视图 / 聚合 → 可选选中某个客户 → 截图
    func debugKBView(_ view: String, cluster: String, name: String, to path: String, drawerScroll: String = "top") {
        open()
        selectNotes()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            guard let self else { return }
            self.kbView = view
            if view == "tags", !self.kbTag.isEmpty, let u = FDTags.files(with: self.kbTag).first { self.kbTagFile = u }
            self.kbCluster = cluster
            self.kbGraph?.setCluster(cluster)
            self.kbApplyView()
            self.kbRenderAll()
            if name != "off", let c = MPCustomerIndex.shared.customers.first(where: { $0.key == name || $0.names.contains(name) }) {
                self.kbSelectCustomer(c.hub, focus: true)
            }
            // 豆包（办公模式）· 2026-12-09：抽屉滚到底，方便看「未收集」行的样式
            if drawerScroll == "bottom" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard let sv = self.kbDrawerScroll, let doc = sv.documentView else { return }
                    let y = max(0, doc.frame.height - sv.contentSize.height)
                    sv.contentView.scroll(to: NSPoint(x: 0, y: y))
                    sv.reflectScrolledClipView(sv.contentView)
                }
            }
            // 豆包（办公模式）· 2026-12-09：proj = 抽屉滚到「客户项目（并行）」那一节
            if drawerScroll == "proj", let drawer = self.kbDrawer, let sv = self.kbDrawerScroll {
                let idx = drawer.items.firstIndex { it in
                    if case .section(let t, _) = it { return t.hasPrefix("客户项目") }
                    return false
                }
                if let idx {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        sv.contentView.scroll(to: NSPoint(x: 0, y: max(0, drawer.itemY(idx) - 8)))
                        sv.reflectScrolledClipView(sv.contentView)
                    }
                }
            }
            // 豆包（办公模式）· 2026-12-09：sheet = 像点抽屉按钮那样把补录卡片挂在宫殿窗口上（验证 sheet 路径）
            if drawerScroll == "sheet", name != "off",
               let c = MPCustomerIndex.shared.customers.first(where: { $0.key == name || $0.names.contains(name) }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    self.kbOpenEditCard(c, focus: nil, project: nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                        let s = self.panel?.attachedSheet
                        print("sheet: 挂上了=\(s != nil) 可见=\(s?.isVisible == true) 尺寸=\(s?.frame.size.width ?? 0)×\(s?.frame.size.height ?? 0) 标题=\(s?.title ?? "")")
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { self.snapshot(to: path) }
        }
    }

    /// 调试：知识库页看板风截图 —— dark = 深色；day = 趋势图里点第几根柱子（nil = 不点）
    /// 豆包（办公模式）· 2026-12-17
    func debugKBDash(dark: Bool, day: Int?, to path: String) {
        MPKbStyle.current = .dash
        UserDefaults.standard.set(dark, forKey: MPDash.darkKey)
        open()
        selectNotes()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            guard let self else { return }
            self.kbView = "graph"
            self.kbApplyView()
            self.kbRenderAll()
            if let day { self.kbDashDayPicked(day) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { self.snapshot(to: path) }
        }
    }

    /// 自检：知识库页的看板风（只读；笔记来自 FILEDROP_VAULT 指的临时库，main.swift 里已经摆好四篇并改好修改时间）
    /// 查：调色板（灰绿打底 / 亮绿只给选中柱 / 深色读数浅底深字）、近 7 天分桶、三栏宽窄不同且靠留白分开、
    ///     点柱子 → 日期与数值原地出现 + 抽屉换成那一天、点月亮重搭成深色、关掉看板风回到原样。
    /// 豆包（办公模式）· 2026-12-17
    func debugSelfTestKBDash(shot: String?) -> Bool {
        var ok = 0, bad = 0
        func check(_ c: Bool, _ what: String) {
            if c { ok += 1; print("PASS  \(what)") } else { bad += 1; print("FAIL  \(what)") }
        }
        func rgb(_ c: NSColor) -> (CGFloat, CGFloat, CGFloat) {
            let s = c.usingColorSpace(.sRGB) ?? c
            return (s.redComponent, s.greenComponent, s.blueComponent)
        }
        func lum(_ c: NSColor) -> CGFloat { let (r, g, b) = rgb(c); return 0.2126 * r + 0.7152 * g + 0.0722 * b }
        func sat(_ c: NSColor) -> CGFloat {
            let (r, g, b) = rgb(c)
            let mx = max(r, g, b), mn = min(r, g, b)
            return mx <= 0 ? 0 : (mx - mn) / mx
        }
        let ud = UserDefaults.standard
        let wasStyle = MPKbStyle.current
        let wasDark = ud.object(forKey: MPDash.darkKey) as? Bool
        defer {
            MPKbStyle.current = wasStyle
            if let wasDark { ud.set(wasDark, forKey: MPDash.darkKey) } else { ud.removeObject(forKey: MPDash.darkKey) }
        }

        // ── 调色板 ──
        ud.set(false, forKey: MPDash.darkKey)
        let (br, bg, bb) = rgb(MPDash.base)
        check(lum(MPDash.base) > 0.85 && lum(MPDash.base) < 0.97 && sat(MPDash.base) < 0.08 && bg >= br && bg >= bb,
              "浅色：页面底是低饱和的灰绿色")
        check(lum(MPDash.card) > 0.98, "浅色：卡片是实心白")
        check(sat(MPDash.barIdle) < 0.12, "浅色：没选中的柱子是灰绿，不是亮绿")
        let (lr, lg, lb) = rgb(MPDash.lime)
        check(lg > 0.7 && lg > lr * 2 && lg > lb * 2, "亮绿只留给选中的柱子")
        ud.set(true, forKey: MPDash.darkKey)
        check(lum(MPDash.base) < 0.1 && lum(MPDash.text) > 0.85, "深色：底色变深、文字跟着变亮")
        check(lum(MPDash.tipFill) > 0.8 && lum(MPDash.tipInk) < 0.2, "深色：柱顶读数是浅底深字")
        let (dr, dg, db) = rgb(MPDash.lime)
        check(dr == lr && dg == lg && db == lb, "深色：选中柱仍是同一抹亮绿")
        ud.set(false, forKey: MPDash.darkKey)
        check(lum(MPDash.tipFill) < 0.2 && lum(MPDash.tipInk) > 0.8, "浅色：柱顶读数是深底浅字")
        check(MPK.bar == NSColor.clear && MPK.dawn == false, "看板风下页签栏 / 抽屉不铺底，DawnUI 的特殊画法让位")

        // ── 近 7 天分桶 ──
        let cal = MPDashDate.cal
        let now = Date()
        let mk: (Int) -> Date = { cal.date(byAdding: .day, value: $0, to: now) ?? now }
        let t = MPDash.trend([mk(0), mk(0), mk(-1), mk(-3), mk(-6), mk(-7), mk(-10)], now: now)
        check(t.count == 7 && t.map(\.count) == [1, 0, 0, 1, 0, 1, 2],
              "近 7 天按天分桶，今天在最后一格，窗口外的（-7、-10）不计入")
        check(cal.isDate(t[6].date, inSameDayAs: now), "最后一格是今天")

        // ── 三栏：宽窄不同、靠留白分开 ──
        let cols = MPDashColumns(frame: NSRect(x: 0, y: 0, width: 1320, height: 700))
        cols.layoutSubtreeIfNeeded()
        let lw = cols.left.frame.width, mw = cols.mid.frame.width, rw = cols.right.frame.width
        check(lw != mw && mw != rw && lw != rw, "三栏宽窄不同（左 \(Int(lw)) / 中 \(Int(mw)) / 右 \(Int(rw))）")
        check(abs(cols.mid.frame.minX - cols.left.frame.maxX - MPDash.gap) < 0.5
              && abs(cols.right.frame.minX - cols.mid.frame.maxX - MPDash.gap) < 0.5,
              "卡片之间靠留白分开（间距 \(Int(MPDash.gap))pt）")
        check(cols.right.card.frame.minX >= 11.9 && cols.right.card.frame.maxY <= cols.right.bounds.maxY - 99,
              "右侧面板：上面留给日期，下面一块实心卡放详情")
        let tr = MPDashTrendView(frame: NSRect(x: 0, y: 0, width: lw, height: MPDashTrendView.height))
        tr.days = t
        check((0..<7).allSatisfy { tr.index(at: NSPoint(x: tr.barRect($0).midX, y: tr.barRect($0).midY)) == $0 },
              "点哪根柱子就选中哪根")
        check(tr.index(at: NSPoint(x: 8, y: 10)) == nil, "数字区不是柱子，点不到")
        tr.selected = 6
        check(tr.tipIndex == 6, "选中哪根，柱顶读数就在哪根上原地出现")

        // ── 真页面（浅色）──
        MPKbStyle.current = .dash
        ud.set(false, forKey: MPDash.darkKey)
        if panel == nil { build() }
        selectTab(0, animated: false)
        var tries = 0
        while MPIndex.shared.notes.isEmpty && tries < 200 {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            tries += 1
        }
        check(!MPIndex.shared.notes.isEmpty, "临时库读进索引了（\(MPIndex.shared.notes.count) 篇）")
        kbRenderAll()
        panel?.contentView?.layoutSubtreeIfNeeded()
        check(kbDashColumns != nil && kbDashKPI != nil && kbDashTrend != nil && kbDashPanel != nil, "知识库页搭成了看板风的三栏")
        check(kbSideScroll?.superview is MPDashCard, "左栏清单收进卡片里")
        if let sc = kbSideScroll, let card = sc.superview {
            check(abs(sc.frame.width - card.bounds.width) < 1 && abs(sc.frame.height - card.bounds.height) < 1,
                  "左栏清单铺满整张卡片（不是只露出列表的尾巴）")
        } else {
            check(false, "左栏清单铺满整张卡片")
        }
        check(kbDrawerScroll?.superview === kbDashPanel?.card, "详情在右侧面板的实心卡里（并排推开主区，不是盖住）")
        check(kbArea?.superview === kbDashColumns?.mid, "图谱在中间的内容卡里")
        check(kbDashTrend?.days.map(\.count) == [0, 0, 0, 1, 0, 1, 1],
              "趋势图：今天 1 篇、昨天 1 篇、三天前 1 篇，十天前那篇不计入")
        check(kbDashTrend?.total == 3 && kbDashTrend?.prevTotal == 1, "趋势图：近 7 天 3 篇，上个 7 天 1 篇（较上周 +2）")
        check(kbDashKPI?.percent == nil && kbDashKPI?.detail == "还没有客户档案", "没有客户档案时进度显示「—」，不编数字")
        check(kbDashPanel?.dateText == MPDashDate.cn(now) && kbDashPanel?.caption == "今天", "右侧面板顶上显示今天的日期")
        if let shot { snapshot(to: shot) }

        kbDashDayPicked(3)
        check(kbDaySelected == 3 && kbDashTrend?.selected == 3 && kbDashTrend?.tipIndex == 3,
              "点第 4 根柱子：选中，柱顶读数原地出现")
        check(kbDashPanel?.caption == "当天更新" && kbDashPanel?.dateText == MPDashDate.cn(mk(-3)),
              "右侧面板换成那一天的日期")
        if case .title(_, let sub, _)? = kbDrawer?.items.first {
            check(sub.contains("更新 1 篇"), "抽屉换成那一天：\(sub)")
        } else {
            check(false, "抽屉换成那一天")
        }
        if let shot { snapshot(to: (shot as NSString).deletingPathExtension + "-pick.png") }
        kbDashDayPicked(nil)
        check(kbDaySelected == nil && kbDashPanel?.caption == "今天", "取消后回到今天")

        // ── 点月亮：整页重搭成深色（走真实的按钮路径：kbDashDarkTapped → rebuildPalace）──
        // rebuildPalace 只在窗口开着的时候才重搭，所以先把窗口摆到前台并让出一下 run loop
        panel?.makeKeyAndOrderFront(nil)
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.4))
        check(isOpen, "宫殿窗口在前台（按钮路径的整窗重搭才生效）")
        kbDashDarkTapped()
        panel?.contentView?.layoutSubtreeIfNeeded()
        let midFill = (kbDashColumns?.mid.layer?.backgroundColor).flatMap { NSColor(cgColor: $0) } ?? .white
        check(MPDash.dark && kbDashColumns != nil && lum(midFill) < 0.2, "点月亮：整页重搭成深色")
        check(kbTopShade?.isHidden == false, "深色时顶栏跟着压暗（浅色渐变顶栏配深色页会跳）")
        check(kbDashTrend?.days.map(\.count) == [0, 0, 0, 1, 0, 1, 1] && kbDashKPI != nil, "重搭后趋势图和进度还在（近 7 天 3 篇）")
        if let shot { snapshot(to: (shot as NSString).deletingPathExtension + "-dark.png") }

        // ── 关掉看板风：回到跟随皮肤的原样（走真实的按钮路径：kbDashStyleTapped → rebuildPalace）──
        kbDashStyleTapped()
        check(!MPDash.on && kbDashColumns == nil && kbSideScroll?.superview === notesBox && kbDrawerScroll?.superview === notesBox,
              "关掉看板风：回到原来的左栏 + 抽屉布局")
        check(kbTopShade?.isHidden == true && MPK.bar != NSColor.clear, "顶栏压暗撤掉，页签栏 / 抽屉恢复铺底")
        // 2026-12-17 用户反馈：切到「跟随皮肤」后按钮没了、回不去看板风 —— 开关必须一直在
        check(kbStyleButton?.superview != nil && kbStyleButton?.isHidden == false && kbStyleButton?.title == "风格：皮肤",
              "切到跟随皮肤后，底栏风格开关还在（标题变成「风格：皮肤」）")
        if let shot { snapshot(to: (shot as NSString).deletingPathExtension + "-skin.png") }
        MPKbStyle.current = .dash
        rebuildPalace()
        panel?.contentView?.layoutSubtreeIfNeeded()
        check(MPDash.on && kbDashColumns != nil && kbDashTrend != nil && kbStyleButton?.title == "风格：看板",
              "切回看板风（标题变回「风格：看板」）")

        print("知识库看板风自检：\(ok) 通过 / \(bad) 失败")
        return bad == 0
    }

    /// 自检：知识库页的「设计稿」皮肤（只读；笔记来自 FILEDROP_VAULT 指的临时库，main.swift 里已经摆好四篇并改好修改时间）
    /// 查：令牌（选中行浅蓝底 / 圆角 8）、外壳几何（顶栏 56 + 三栏 + 底栏 28，三栏靠 16 留白分开）、
    ///     清单 / 图谱 / 详情各在各的卡里、环形进度 / 趋势 / 日期砖有数据、点柱子换日期、换视图时分段控件跟着走、
    ///     检索时左右两栏让位并进中间卡、点月亮重搭成深色、三套风格来回切都不丢东西。
    /// 豆包（办公模式）· 2026-12-17
    func debugSelfTestKBStudio(shot: String?) -> Bool {
        var ok = 0, bad = 0
        func check(_ c: Bool, _ what: String) {
            if c { ok += 1; print("PASS  \(what)") } else { bad += 1; print("FAIL  \(what)") }
        }
        func rgb(_ c: NSColor) -> (CGFloat, CGFloat, CGFloat) {
            let s = c.usingColorSpace(.sRGB) ?? c
            return (s.redComponent, s.greenComponent, s.blueComponent)
        }
        func lum(_ c: NSColor) -> CGFloat { let (r, g, b) = rgb(c); return 0.2126 * r + 0.7152 * g + 0.0722 * b }
        let ud = UserDefaults.standard
        let wasStyle = MPKbStyle.current
        let wasDark = ud.object(forKey: MPDash.darkKey) as? Bool
        defer {
            MPKbStyle.current = wasStyle
            if let wasDark { ud.set(wasDark, forKey: MPDash.darkKey) } else { ud.removeObject(forKey: MPDash.darkKey) }
        }
        let stem = (shot as NSString?)?.deletingPathExtension ?? ""

        // ── 令牌 ──
        MPKbStyle.current = .studio
        ud.set(false, forKey: MPDash.darkKey)
        check(MPStudio.on && MPDash.on && MPDash.studio, "默认风格是设计稿（MPDash.on 仍然为真，卡片式外壳）")
        check(lum(MPStudio.accentSoft) > 0.85 && EHT.rowRadius == 8 && EHT.rowInset == 4, "浅色：选中行是浅蓝底，行圆角 8")
        ud.set(true, forKey: MPDash.darkKey)
        check(lum(MPStudio.accentSoft) < 0.2, "深色：选中行换成深蓝底")
        ud.set(false, forKey: MPDash.darkKey)

        // ── 外壳几何（离屏摆一次）──
        let shell = MPStudioShell(frame: NSRect(x: 0, y: 0, width: 1320, height: 820))
        for t in ["总览", "知识图谱", "待办 0", "时间线", "标签 0", "检索"] {
            shell.header.views.add(NSButton(title: t, target: nil, action: nil))
        }
        for t in ["客户 0", "目录 0"] { shell.rail.sources.side.add(NSButton(title: t, target: nil, action: nil)) }
        for t in ["设计稿", "看板", "皮肤"] { shell.status.styles.add(NSButton(title: t, target: nil, action: nil)) }
        shell.layoutSubtreeIfNeeded()
        let rail = shell.rail.frame, mid = shell.center.frame, ins = shell.inspector.frame
        check(abs(mid.minX - rail.maxX - 16) < 0.5 && abs(ins.minX - mid.maxX - 16) < 0.5, "三栏靠 16pt 留白分开")
        check(abs(rail.minX - 16) < 0.5 && abs(ins.maxX - 1304) < 0.5 && abs(rail.width - 264) < 0.5 && abs(ins.width - 336) < 0.5,
              "左栏 264 / 右栏 336，左右各留 16")
        check(abs(rail.minY - 56) < 0.5 && abs(rail.maxY - 792) < 0.5, "顶栏 56、底栏 28，中间整块是三栏")
        check(mid.width > 600, "中间内容卡最宽（\(Int(mid.width))pt）")
        check(abs(shell.header.views.frame.minX - (rail.maxX + 16)) < 0.5, "视图分段控件对齐中间栏的左边")
        check(!shell.rail.trendCard.isHidden && shell.rail.sources.frame.height > 300 && shell.rail.kpi.frame == shell.rail.kpiCard.bounds,
              "左栏三块：进度卡 + 趋势卡 + 来源清单")
        check(abs(shell.inspector.tile.frame.height - 92) < 0.5 && abs(shell.inspector.detail.frame.minY - 104) < 0.5,
              "右栏：日期砖 92 + 详情卡")

        // ── 真页面（浅色）──
        if panel == nil { build() }
        selectTab(0, animated: false)
        var tries = 0
        while MPIndex.shared.notes.isEmpty && tries < 200 {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            tries += 1
        }
        check(!MPIndex.shared.notes.isEmpty, "临时库读进索引了（\(MPIndex.shared.notes.count) 篇）")
        kbRenderAll()
        panel?.contentView?.layoutSubtreeIfNeeded()
        check(kbStudio != nil && kbStudioKPI != nil && kbStudioTrend != nil && kbStudioTile != nil, "知识库页搭成了设计稿的外壳")
        check(kbSideScroll?.superview === kbStudio?.rail.sources, "左栏清单在来源卡里")
        check(kbArea?.superview === kbStudioCenter, "图谱在中间的内容卡里")
        check(kbDrawerScroll?.superview === kbStudio?.inspector.detail, "详情在右侧的详情卡里")
        check(kbStudioViews?.buttons.count == 6 && kbStudioViews?.selected == 1, "视图分段控件六段，停在「知识图谱」")
        check(kbStudioSide?.buttons.count == 2 && kbStudioSide?.selected == 0, "来源分段控件两段，停在「客户」")
        check(kbStudioStyles?.buttons.count == 3 && kbStudioStyles?.selected == 0, "风格三段：设计稿 / 看板 / 皮肤")
        check(kbStudioKPI?.percent == nil && kbStudioKPI?.detail == "还没有客户档案", "没有客户档案时进度显示「—」，不编数字")
        check(kbStudioTrend?.days.map(\.count) == [0, 0, 0, 1, 0, 1, 1] && kbStudioTrend?.total == 3 && kbStudioTrend?.prevTotal == 1,
              "趋势：今天 1 篇、昨天 1 篇、三天前 1 篇；近 7 天 3 篇，上个 7 天 1 篇")
        check(kbStudioTile?.dateText == MPDashDate.cn(Date()) && kbStudioTile?.caption == "今天", "日期砖显示今天")
        if let shot { snapshot(to: shot) }

        kbDashDayPicked(3)
        check(kbDaySelected == 3 && kbStudioTrend?.selected == 3 && kbStudioTile?.caption == "当天更新", "点第 4 根柱子：选中，日期砖换成那一天")
        if let shot, !stem.isEmpty { snapshot(to: stem + "-pick.png") }
        kbDashDayPicked(nil)
        check(kbDaySelected == nil && kbStudioTile?.caption == "今天", "取消后回到今天")

        kbSetView("overview")
        check(kbStudioViews?.selected == 0 && kbListScroll?.isHidden == false && kbArea?.isHidden == true, "切到总览：分段控件跟过去，中间换成列表")
        kbSetView("search")
        panel?.contentView?.layoutSubtreeIfNeeded()
        check(kbStudio?.searching == true && kbStudio?.rail.isHidden == true && kbStudio?.inspector.isHidden == true
              && searchBox?.superview === kbStudioCenter, "检索视图：左右两栏让位，检索并进中间卡")
        if let shot, !stem.isEmpty { snapshot(to: stem + "-search.png") }
        kbSetView("graph")
        panel?.contentView?.layoutSubtreeIfNeeded()
        check(kbStudio?.searching == false && kbStudio?.rail.isHidden == false && kbStudioViews?.selected == 1, "退出检索：三栏回来")

        // ── 点月亮：整页重搭成深色（走真实的按钮路径：kbDashDarkTapped → rebuildPalace）──
        panel?.makeKeyAndOrderFront(nil)
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.4))
        check(isOpen, "宫殿窗口在前台（按钮路径的整窗重搭才生效）")
        kbDashDarkTapped()
        panel?.contentView?.layoutSubtreeIfNeeded()
        let midFill = (kbStudioCenter?.layer?.backgroundColor).flatMap { NSColor(cgColor: $0) } ?? .white
        check(MPDash.dark && kbStudio != nil && lum(midFill) < 0.2, "点月亮：整页重搭成深色")
        check(kbStudioTrend?.days.map(\.count) == [0, 0, 0, 1, 0, 1, 1] && kbStudioKPI != nil, "重搭后趋势和进度还在（近 7 天 3 篇）")
        if let shot, !stem.isEmpty { snapshot(to: stem + "-dark.png") }

        // ── 三套风格来回切 ──
        MPKbStyle.current = .dash
        rebuildPalace()
        panel?.contentView?.layoutSubtreeIfNeeded()
        check(kbDashColumns != nil && kbStudio == nil && kbDashTrend != nil, "切到看板：回到三栏看板")
        MPKbStyle.current = .skin
        rebuildPalace()
        panel?.contentView?.layoutSubtreeIfNeeded()
        check(kbDashColumns == nil && kbStudio == nil && kbSideScroll?.superview === notesBox && kbStyleButton?.title == "风格：皮肤",
              "切到皮肤：回到左栏 + 抽屉，风格开关还在")
        MPKbStyle.current = .studio
        rebuildPalace()
        panel?.contentView?.layoutSubtreeIfNeeded()
        check(kbStudio != nil && kbStudioStyles?.selected == 0 && kbStudioTrend != nil, "切回设计稿：外壳和趋势都在")

        print("知识库设计稿自检：\(ok) 通过 / \(bad) 失败")
        return bad == 0
    }

    /// 调试：打开知识库页的标签视图 → 可选选中标签和第一个文件 → 截图
    func debugKBTags(tag: String, to path: String) {
        open()
        selectNotes()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            guard let self else { return }
            self.kbTag = tag
            self.kbTagFile = tag.isEmpty ? nil : FDTags.files(with: tag).first
            self.kbView = "tags"
            self.kbApplyView()
            self.kbRenderAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { self.snapshot(to: path) }
        }
    }

    /// 调试：打开客户信息补录卡片并截图（不保存）
    func debugKBEdit(customer name: String, field: String?, project: String?, newProject: Bool, to path: String) {
        open()
        selectNotes()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            guard let self else { return }
            MPCustomerIndex.shared.buildIfNeeded()
            guard let c = MPCustomerIndex.shared.customers.first(where: { $0.key == name || $0.names.contains(name) }),
                  c.hub < MPIndex.shared.notes.count else {
                print("kb-edit: 找不到客户 \(name)")
                exit(2)
            }
            c.prepare(docs: MPCustomerIndex.shared.docs)
            print("kb-edit: \(c.key) 项目 \(c.projects.count) 个：" + c.projects.map { "\($0.name)（缺 \($0.missingCount)/\($0.fields.count)）" }.joined(separator: "、"))
            let card = MPCustomerEditCard(customer: c, file: MPIndex.shared.notes[c.hub].url, focus: field,
                                          project: project, newProject: newProject, onSaved: nil)
            card.show(host: nil)
            print("kb-edit: 当前项目「\(card.currentProject())」 可见字段 \(card.visibleLabels().count) 个")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                card.snapshot(to: path)
                print("snapshot: \(path)")
            }
        }
    }
}

// MARK: - 知识库页的页签栏与图谱区

/// 页签栏：左侧一组、中间一组、右侧一组；选中项下面有一条绿线
final class MPTabBar: NSView {
    var left: [NSButton] = []
    var center: [NSButton] = []
    var right: [NSButton] = []
    var leftOn = 0 { didSet { needsLayout = true } }
    var centerOn = -1 { didSet { needsLayout = true } }
    private let bottomLine = NSView()
    /// 豆包（办公模式）· 2026-12-15：DawnUI 套件下选中项下面有一条虫伸缩的线
    private var worm: MPDawnWormView?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // 液态玻璃：页签栏是一条磨砂白带；选中态由白色胶囊表达，不再画下划线
        layer?.backgroundColor = MPK.bar.cgColor
        bottomLine.wantsLayer = true
        bottomLine.layer?.backgroundColor = MPK.line.cgColor
        addSubview(bottomLine)
        if MPK.dawn {
            let w = MPDawnWormView(x: 0, width: 0)
            w.color = MPDawn.hi
            addSubview(w)
            worm = w
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func width(_ b: NSButton) -> CGFloat { EHDraw.size(b.title, MPK.font(12, .semibold)).width + 22 }

    override func layout() {
        super.layout()
        let W = bounds.width, H = bounds.height
        bottomLine.frame = NSRect(x: 0, y: H - 1, width: W, height: 1)
        var x: CGFloat = 16
        for b in left {
            let w = width(b)
            b.frame = NSRect(x: x, y: 8, width: w, height: 22)
            x += w + 20
        }
        var rx = W - 16
        for b in right.reversed() {
            let w = width(b)
            rx -= w
            b.frame = NSRect(x: rx, y: 8, width: w, height: 22)
            rx -= 18
        }
        let widths = center.map { width($0) }
        let total = widths.reduce(0, +) + 24 * CGFloat(max(center.count - 1, 0))
        var cx = max((W - total) / 2, x + 24)
        if cx + total > rx - 24 { cx = max(rx - 24 - total, x + 24) }
        for (i, b) in center.enumerated() {
            b.frame = NSRect(x: cx, y: 8, width: widths[i], height: 22)
            cx += widths[i] + 24
        }
        if let worm {
            let sel: NSButton? = leftOn >= 0 && leftOn < left.count ? left[leftOn]
                : (centerOn >= 0 && centerOn < center.count ? center[centerOn] : nil)
            if let sel {
                worm.isHidden = false
                worm.frame = NSRect(x: sel.frame.minX, y: H - 3, width: sel.frame.width, height: 2)
                worm.move(to: 0, width: sel.frame.width, animated: worm.bounds.width > 0)
            } else {
                worm.isHidden = true
            }
        }
    }
}

/// 豆包（办公模式）· 2026-12-15：聚焦 / 失焦时通知外面（DawnUI 的橡皮搜索框要用）
final class MPSearchField: NSSearchField {
    var onFocus: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        onFocus?(true)
        return ok
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocus?(false)
    }
}

/// 图谱区：统计行 + 搜索框 + 筛选药丸，下面是画布
final class MPGraphArea: NSView, MPDawnTickable {
    let stats = NSTextField(labelWithString: "")
    let search = MPSearchField()
    /// 豆包（办公模式）· 2026-12-17：看板风下是实心输入槽（不盖玻璃透镜），跟随皮肤时原样
    private let searchWell = MPGlassWell(frame: .zero, radius: MPDash.on ? 10 : nil, fill: MPK.inputFill,
                                         stroke: MPK.buttonStroke, ink: MPK.text, lens: !MPDash.on)
    /// 豆包（办公模式）· 2026-12-15：DawnUI 的橡皮搜索框 —— 聚焦时弹性展开
    private let expand = MPDawnSpring(0, response: 0.45, damping: 0.62)
    private(set) var pills: [NSButton] = []
    let canvas: NSView

    override var isFlipped: Bool { true }

    init(canvas: NSView) {
        self.canvas = canvas
        super.init(frame: .zero)
        stats.font = MPK.font(10.5)
        stats.textColor = MPK.text3
        stats.lineBreakMode = .byTruncatingTail
        addSubview(stats)
        search.font = MPK.font(11.5)
        search.placeholderString = "搜笔记标题或路径…"
        // 液态玻璃：搜索框装进胶囊
        if MPStudio.on {
            // 设计稿：输入框自己摆（embed 会在槽还是 0×0 的时候定一个负尺寸），放大镜自己画一个
            (search.cell as? NSSearchFieldCell)?.searchButtonCell = nil
            search.isBezeled = false
            search.drawsBackground = false
            search.textColor = MPK.text
            search.autoresizingMask = []
            searchWell.addSubview(search)
            searchWell.addSubview(MPStudioSearchIcon(frame: NSRect(x: 9, y: 6, width: 18, height: 20)))
        } else {
            searchWell.embed(search)
        }
        addSubview(searchWell)
        addSubview(canvas)
        search.onFocus = { [weak self] on in
            guard let self, MPK.dawn else { return }
            self.expand.to(on ? 1 : 0)
            MPDawnClock.shared.add(self)
            self.needsLayout = true
        }
    }

    /// 橡皮搜索框的弹簧走一帧
    func dawnTick(_ dt: TimeInterval) -> Bool {
        let moving = expand.dawnTick(dt)
        needsLayout = true
        return moving
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func addPill(_ b: NSButton) {
        b.isBordered = false
        b.refusesFirstResponder = true
        b.wantsLayer = true
        addSubview(b)
        pills.append(b)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let W = bounds.width, H = bounds.height
        if MPStudio.on {
            // 设计稿：工具栏 = 说明行 + 搜索槽（固定 320 宽）+ 筛选标签（放不下就换行），下面整块留给画布
            let pad = MPStudio.cardPad
            var y = pad
            stats.frame = NSRect(x: pad, y: y, width: max(W - pad * 2, 40), height: 15)
            y += 15 + MPStudio.s2
            searchWell.frame = NSRect(x: pad, y: y, width: min(320, max(W - pad * 2, 80)), height: MPStudio.inputH)
            search.frame = NSRect(x: 30, y: 4, width: max(searchWell.frame.width - 38, 20), height: MPStudio.inputH - 8)
            y += MPStudio.inputH + MPStudio.s2
            var x = pad
            for b in pills {
                let w = EHDraw.size(b.title, MPK.font(11.5)).width + 20
                if x + w > W - pad, x > pad { x = pad; y += MPStudio.pillH + 6 }
                b.frame = NSRect(x: x, y: y, width: w, height: MPStudio.pillH)
                x += w + 6
            }
            y += MPStudio.pillH + pad
            canvas.frame = NSRect(x: 0, y: y, width: W, height: max(H - y, 40))
            return
        }
        var y: CGFloat = 10
        stats.frame = NSRect(x: 14, y: y, width: max(W - 28, 40), height: 15)
        y += 15 + 8
        let baseW = min(360, max(W - 28, 80))
        searchWell.frame = NSRect(x: 14, y: y, width: baseW + (MPK.dawn ? 72 * expand.value : 0), height: 30)
        y += 30 + 8
        var x: CGFloat = 14
        for b in pills {
            let w = EHDraw.size(b.title, MPK.font(10.5)).width + 20
            b.frame = NSRect(x: x, y: y, width: w, height: 22)
            x += w + 6
        }
        y += 22 + 6
        canvas.frame = NSRect(x: 0, y: y, width: W, height: max(H - y, 40))
    }
}

// MARK: - 检索结果列表（右栏，光源标签从这里出发）

final class MPHitList: NSView {
    struct Row {
        let index: Int
        let title: String
        let snippet: String
        let folder: String
    }

    var rows: [Row] = [] { didSet { needsDisplay = true } }
    var emptyTitle = "问一个具体的问题"
    var emptySub = "基于你自己的笔记回答，下面列出依据。\n\n比如：\nSX126 低温起振失败怎么排查\nCE 认证要准备哪些文件\n客户A 上次那个问题怎么解决的"
    /// 顶部留给答案区的高度
    var topInset: CGFloat = 0 { didSet { needsDisplay = true } }
    var onPick: ((Int) -> Void)?
    var onHover: ((Int?) -> Void)?
    private var hovered: Int?

    static let rowH: CGFloat = 56

    override var isFlipped: Bool { true }

    /// 第 i 行的中心 y（给光线当落点）
    static func rowCenter(_ i: Int, inset: CGFloat = 0) -> CGFloat {
        inset + 34 + CGFloat(i) * rowH + (rowH - 8) / 2
    }

    override func draw(_ dirtyRect: NSRect) {
        MPK.bar.setFill()
        bounds.fill()

        if rows.isEmpty {
            let big = NSAttributedString(string: emptyTitle, attributes: [
                .font: NSFont.systemFont(ofSize: 17, weight: .medium),
                .foregroundColor: MPK.text2
            ])
            let sub = NSAttributedString(string: emptySub, attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: MPK.text3
            ])
            let bw = bounds.width - 48
            let b1 = big.boundingRect(with: NSSize(width: bw, height: 60), options: .usesLineFragmentOrigin)
            let b2 = sub.boundingRect(with: NSSize(width: bw, height: 200), options: .usesLineFragmentOrigin)
            big.draw(in: NSRect(x: 24, y: topInset + 20, width: bw, height: b1.height + 2))
            sub.draw(in: NSRect(x: 24, y: topInset + 24 + b1.height + 10, width: bw, height: b2.height + 2))
            return
        }

        for (i, r) in rows.enumerated() {
            let y = topInset + 34 + CGFloat(i) * Self.rowH
            let box = NSRect(x: 12, y: y, width: bounds.width - 24, height: Self.rowH - 8)
            if MPK.dawn {
                // 豆包（办公模式）· 2026-12-15：DawnUI 的列表行 = 近黑渐变 + 内描边
                MPDawn.tile(box, radius: 10,
                            top: i == hovered ? MPDawn.s2 : MPDawn.hex(0x18, 0x18, 0x1b),
                            bottom: i == hovered ? MPDawn.s1 : MPDawn.hex(0x11, 0x11, 0x13),
                            stroke: i == hovered ? MPDawn.ln3 : MPDawn.hex(0x2a, 0x2a, 0x2e))
            } else {
                (i == hovered ? MPK.rowFillHi : MPK.rowFill).setFill()
                NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
            }

            // 来源色点
            let dot = NSRect(x: box.minX + 8, y: box.minY + 12, width: 7, height: 7)
            MPIndex.shared.colorFor(folder: r.folder).setFill()
            NSBezierPath(ovalIn: dot).fill()

            let title = NSAttributedString(string: r.title, attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: MPK.text
            ])
            title.draw(in: NSRect(x: box.minX + 22, y: box.minY + 8, width: box.width - 34, height: 18))

            let s = NSAttributedString(string: r.snippet, attributes: [
                .font: NSFont.systemFont(ofSize: 10.5),
                .foregroundColor: MPK.text2
            ])
            s.draw(in: NSRect(x: box.minX + 22, y: box.minY + 27, width: box.width - 34, height: 16))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let i = rowIndex(at: convert(event.locationInWindow, from: nil))
        if i != hovered { hovered = i; needsDisplay = true; onHover?(i) }
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseDown(with event: NSEvent) {
        if let i = rowIndex(at: convert(event.locationInWindow, from: nil)) { onPick?(i) }
    }

    private func rowIndex(at p: NSPoint) -> Int? {
        guard p.y >= topInset + 34 else { return nil }
        let i = Int((p.y - topInset - 34) / Self.rowH)
        return i >= 0 && i < rows.count ? i : nil
    }
}
