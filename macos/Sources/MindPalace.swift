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
        return FDTheme.folderColor(i)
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

    func ensureLayout() {
        buildIfNeeded()
        guard !notes.isEmpty else { return }
        if let data = try? Data(contentsOf: MPIndex.cacheFile),
           let cached = try? JSONDecoder().decode([String: [Double]].self, from: data) {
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
        var edges: [(Int, Int)] = []
        for (i, x) in notes.enumerated() {
            for t in x.out { if let j = idx[t], j != i { edges.append((i, j)) } }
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
            for (a, b) in edges {
                let dx = Double(notes[a].pos.x - notes[b].pos.x)
                let dy = Double(notes[a].pos.y - notes[b].pos.y)
                let d = max(sqrt(dx * dx + dy * dy), 0.01)
                let f = (d * d) / k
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
    }

    func save() {
        var d: [String: [Double]] = [:]
        for n in notes { d[n.rel] = [Double(n.pos.x), Double(n.pos.y)] }
        if let data = try? JSONEncoder().encode(d) { try? data.write(to: MPIndex.cacheFile) }
    }

    func resetLayout() {
        try? FileManager.default.removeItem(at: MPIndex.cacheFile)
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
        return FDTheme.folderColor(i)
    }

    private func radius(_ n: MPNote) -> CGFloat {
        min(4 + CGFloat(n.deg) * 0.9, 15)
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
            let r = max(radius(n) / zoom, 14 / zoom)
            if d < r, best == nil || d < best!.1 { best = (i, d) }
        }
        return best?.0
    }

    override func draw(_ dirtyRect: NSRect) {
        FDTheme.bg.setFill()
        bounds.fill()

        let notes = MPIndex.shared.notes
        guard !notes.isEmpty else { return }

        // 网格底
        NSColor(white: 1, alpha: 0.035).setStroke()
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
        if zoom < 0.50 {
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
                    FDTheme.accent.withAlphaComponent(0.9).setStroke()
                    let hi = NSBezierPath(ovalIn: NSRect(x: p.x - r - 3, y: p.y - r - 3,
                                                         width: r * 2 + 6, height: r * 2 + 6))
                    hi.lineWidth = 1.6
                    hi.stroke()
                }

                let cnt = NSAttributedString(string: "\(c.count)", attributes: [
                    .font: FDTheme.mono(13, .medium),
                    .foregroundColor: NSColor(white: 1, alpha: 0.92)
                ])
                let cb = cnt.size()
                cnt.draw(at: NSPoint(x: p.x - cb.width / 2, y: p.y - cb.height / 2 + 1))

                let name = c.folder.replacingOccurrences(of: "_", with: " ")
                let nm = NSAttributedString(string: name, attributes: [
                    .font: FDTheme.font(11.5, .medium),
                    .foregroundColor: NSColor(white: 1, alpha: 0.82)
                ])
                let nb = nm.size()
                nm.draw(at: NSPoint(x: p.x - nb.width / 2, y: p.y + r + 6))
            }

            // 标题：告诉用户现在是目录视图
            let tip = NSAttributedString(string: "目录视图 · \(cl.count) 个目录 / \(MPIndex.shared.notes.count) 篇 —— 滚轮放大看具体笔记", attributes: [
                .font: FDTheme.font(11),
                .foregroundColor: NSColor(white: 1, alpha: 0.35)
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
        NSColor(white: 1, alpha: 0.10).setStroke()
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

        // 节点
        for (i, n) in notes.enumerated() {
            // LOD 1 只画重点笔记，其余留到放大后
            if zoom < 0.95, n.deg < 4, i != selected, i != hovered, !hits.contains(i) { continue }
            let p = viewPoint(n.pos)
            guard p.x > -60, p.x < bounds.maxX + 60, p.y > -60, p.y < bounds.maxY + 60 else { continue }
            let r = radius(n) * zoom
            let hit = !hits.isEmpty ? hits.contains(i) : (query.isEmpty ? true : n.title.lowercased().contains(query))
            var c = color(for: n.folder)
            if !hit { c = c.withAlphaComponent(hits.isEmpty ? 0.18 : 0.10) }
            if i == hovered { c = c.blended(withFraction: 0.35, of: .white) ?? c }
            c.setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()

            if i == selected {
                NSColor.white.setStroke()
                let ring = NSBezierPath(ovalIn: NSRect(x: p.x - r - 3.5, y: p.y - r - 3.5,
                                                       width: r * 2 + 7, height: r * 2 + 7))
                ring.lineWidth = 1.5; ring.stroke()
            }

        }

        // 标签单独一轮：按被引用次数优先占位，互相重叠的直接不画
        var placed: [NSRect] = []
        let order = notes.enumerated()
            .filter { _, n in zoom > 0.62 || n.deg >= 6 || notes.firstIndex(where: { $0 === n }) == selected || notes.firstIndex(where: { $0 === n }) == hovered }
            .sorted { $0.element.deg > $1.element.deg }
        for (i, n) in order {
            let p = viewPoint(n.pos)
            guard p.x > -80, p.x < bounds.maxX + 80, p.y > -80, p.y < bounds.maxY + 80 else { continue }
            let r = radius(n) * zoom
            let hit = !hits.isEmpty ? hits.contains(i) : (query.isEmpty ? true : n.title.lowercased().contains(query))
            var text = n.title
            if text.count > 16 { text = String(text.prefix(15)) + "…" }
            let a: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: max(9, min(12.5, 11 * zoom))),
                .foregroundColor: NSColor(white: 1, alpha: hit ? (i == selected ? 1.0 : 0.82) : 0.22)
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
            FDTheme.bg.withAlphaComponent(hit ? 0.72 : 0.35).setFill()
            NSBezierPath(roundedRect: plate, xRadius: 4, yRadius: 4).fill()
            placed.append(box)
            str.draw(at: CGPoint(x: box.minX + 2, y: box.minY + 1))
        }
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
                    .foregroundColor: NSColor.systemTeal,
                    .backgroundColor: NSColor(white: 1, alpha: 0.07)]))
                i = s.index(after: end)
            } else if rest.hasPrefix("[["), let end = rest.range(of: "]]") {
                var t = String(rest.dropFirst(2)[..<end.lowerBound])
                if let bar = t.firstIndex(of: "|") { t = String(t[t.index(after: bar)...]) }
                out.append(NSAttributedString(string: t, attributes: [
                    .font: base, .foregroundColor: NSColor.systemBlue,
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
        let body = NSColor(srgbRed: 0.86, green: 0.87, blue: 0.90, alpha: 1)
        let dim = NSColor(white: 1, alpha: 0.45)
        let faint = NSColor(white: 1, alpha: 0.28)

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
                        .foregroundColor: NSColor.systemTeal,
                        .backgroundColor: NSColor(white: 1, alpha: 0.05)]))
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
                out.append(inline(t, size: size, color: .white))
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
                    .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor(white: 1, alpha: 0.14)]))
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

// MARK: - 面板

final class MPPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var onEsc: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEsc?(); return }
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) { onEsc?() }
}

// MARK: - 控制器

final class MindPalace: NSObject, NSTextViewDelegate, WKNavigationDelegate {
    static let shared = MindPalace()

    private var panel: MPPanel?
    private var graph: MPGraphView?
    private var textView: NSTextView?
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

    func toggle() { isOpen ? close() : open() }

    func open() {
        if panel == nil { build() }
        guard let panel else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        graph?.needsDisplay = true
        // 双击猫头就是要归类，默认落在「归位」这一页
        selectFiling()
    }

    func close() { panel?.orderOut(nil) }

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

    private var modeControl: NSSegmentedControl?
    private var tabButtons: [NSButton] = []
    private var notesBox: NSView?
    private var filingBox: NSView?
    private var folderGraph: MPFolderGraph?
    private var filingList: MPFilingList?
    private var filingScroll: NSScrollView?
    private var filingRecords: [FDArchiveRecord] = []

    private func build() {
        let w: CGFloat = 1180, h: CGFloat = 760
        let p = MPPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                        styleMask: [.titled, .fullSizeContentView, .closable, .resizable],
                        backing: .buffered, defer: false)
        p.title = ""
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isMovableByWindowBackground = true
        p.backgroundColor = FDTheme.bg
        p.onEsc = { [weak self] in self?.close() }
        p.minSize = NSSize(width: 820, height: 520)
        // 面板底色是深色，系统控件必须按深色外观画，否则按钮全是灰糊糊的
        p.appearance = NSAppearance(named: .darkAqua)

        let root = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        root.wantsLayer = true
        root.layer?.backgroundColor = FDTheme.bg.cgColor

        // 顶栏
        let top = NSView(frame: NSRect(x: 0, y: h - 52, width: w, height: 52))
        top.autoresizingMask = [.width, .minYMargin]

        let title = NSTextField(labelWithString: "思维宫殿")
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .white
        title.frame = NSRect(x: 86, y: 16, width: 100, height: 20)
        top.addSubview(title)

        let seg = NSSegmentedControl(labels: ["知识库", "归位", "检索", "导师"], trackingMode: .selectOne,
                                     target: self, action: #selector(modeChanged(_:)))
        seg.selectedSegment = 0
        seg.frame = NSRect(x: 186, y: 12, width: 196, height: 26)
        seg.isHidden = true          // 只当状态机用，界面用下面的高对比按钮
        top.addSubview(seg)
        modeControl = seg

        let holder = NSView(frame: NSRect(x: 180, y: 10, width: 294, height: 30))
        holder.wantsLayer = true
        holder.layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
        holder.layer?.cornerRadius = 9
        for (i, t) in ["知识库", "归位", "检索", "导师"].enumerated() {
            let b = NSButton(title: t, target: self, action: #selector(tabTapped(_:)))
            b.tag = i
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.cornerRadius = 7
            b.frame = NSRect(x: 3 + CGFloat(i) * 72, y: 3, width: 70, height: 24)
            holder.addSubview(b)
            tabButtons.append(b)
        }
        top.addSubview(holder)
        styleTabs(0)

        let sf = NSSearchField(frame: NSRect(x: 492, y: 12, width: 230, height: 28))
        sf.placeholderString = "搜笔记名"
        sf.target = self
        sf.action = #selector(searchChanged)
        sf.sendsSearchStringImmediately = true
        top.addSubview(sf)
        search = sf

        let count = NSTextField(labelWithString: "")
        count.font = NSFont.systemFont(ofSize: 11)
        count.textColor = NSColor(white: 1, alpha: 0.4)
        count.frame = NSRect(x: 736, y: 17, width: 250, height: 18)
        count.autoresizingMask = [.width]
        top.addSubview(count)
        meta = count

        let relayout = NSButton(title: "重新布局", target: self, action: #selector(relayout))
        relayout.bezelStyle = .inline
        relayout.controlSize = .small
        relayout.frame = NSRect(x: w - 110, y: 14, width: 90, height: 24)
        relayout.autoresizingMask = [.minXMargin]
        top.addSubview(relayout)

        root.addSubview(top)

        let bodyH = h - 52

        // ── 知识库模式 ──
        let nb = NSView(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
        nb.autoresizingMask = [.width, .height]
        let gw = w * 0.575
        let g = MPGraphView(frame: NSRect(x: 0, y: 0, width: gw, height: bodyH))
        g.autoresizingMask = [.width, .height]
        g.onSelect = { [weak self] n in if let n { self?.show(n) } }
        g.onOpenInObsidian = { [weak self] n in self?.openInObsidian(n) }
        nb.addSubview(g)
        graph = g

        let scroll = NSScrollView(frame: NSRect(x: gw, y: 0, width: w - gw, height: bodyH))
        scroll.autoresizingMask = [.minXMargin, .height]
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = FDTheme.panel
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: w - gw, height: bodyH))
        tv.isEditable = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 22, height: 22)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: w - gw, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = tv
        nb.addSubview(scroll)
        textView = tv
        root.addSubview(nb)
        notesBox = nb

        // ── 归位模式 ──
        let fb = NSView(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
        fb.autoresizingMask = [.width, .height]
        fb.isHidden = true

        let fg = MPFolderGraph(frame: NSRect(x: 0, y: 0, width: gw, height: bodyH))
        fg.autoresizingMask = [.width, .height]
        fg.registerForDraggedTypes([.string])
        fg.onDrop = { [weak self] name, node in self?.moveTo(name, node.path) }
        fb.addSubview(fg)
        folderGraph = fg

        let fs = NSScrollView(frame: NSRect(x: gw, y: 0, width: w - gw, height: bodyH))
        fs.autoresizingMask = [.minXMargin, .height]
        fs.hasVerticalScroller = true
        fs.drawsBackground = false
        fs.backgroundColor = FDTheme.panel
        let list = MPFilingList(frame: NSRect(x: 0, y: 0, width: w - gw, height: bodyH))
        fs.documentView = list
        fb.addSubview(fs)
        filingList = list
        filingScroll = fs

        root.addSubview(fb)
        filingBox = fb

        // ── 检索模式：左图 + 右来源 ──
        let sb = NSView(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
        sb.autoresizingMask = [.width, .height]
        sb.isHidden = true

        let sg = MPGraphView(frame: NSRect(x: 0, y: 0, width: gw, height: bodyH))
        sg.autoresizingMask = [.width, .height]
        // 检索页点节点＝看原文（右栏是来源列表，不再塞正文）
        sg.onSelect = { [weak self] n in if let n { self?.openInObsidian(n) } }
        sb.addSubview(sg)
        searchGraph = sg

        // 提问区：多行富文本（能直接粘贴带格式的整段话）
        let pg = NSView(frame: NSRect(x: 0, y: bodyH - 104, width: gw, height: 104))
        pg.autoresizingMask = [.width, .minYMargin]
        pg.wantsLayer = true
        pg.layer?.backgroundColor = FDTheme.bg.withAlphaComponent(0.96).cgColor

        let asr = NSScrollView(frame: NSRect(x: 16, y: 14, width: gw - 132, height: 76))
        asr.hasVerticalScroller = true
        asr.drawsBackground = true
        asr.backgroundColor = FDTheme.panel
        asr.wantsLayer = true
        asr.layer?.cornerRadius = FDTheme.rCard
        asr.layer?.borderWidth = 1
        asr.layer?.borderColor = FDTheme.stroke.cgColor

        let ati = NSTextView(frame: NSRect(x: 0, y: 0, width: gw - 132, height: 76))
        ati.isEditable = true
        ati.isRichText = true                 // 保留粘贴进来的格式
        ati.drawsBackground = false
        ati.font = FDTheme.font(14)
        ati.textColor = FDTheme.text
        ati.insertionPointColor = FDTheme.accent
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
        ph.font = FDTheme.font(13)
        ph.textColor = FDTheme.text3
        ph.frame = NSRect(x: 26, y: 60, width: gw - 150, height: 18)
        pg.addSubview(ph)
        askPlaceholder = ph

        let askBtn = NSButton(title: "提问", target: self, action: #selector(askSubmit))
        askBtn.bezelStyle = .rounded
        askBtn.controlSize = .large
        askBtn.keyEquivalent = "\r"           // ⌘↩ 也能提交
        askBtn.keyEquivalentModifierMask = [.command]
        askBtn.frame = NSRect(x: gw - 108, y: 44, width: 92, height: 34)
        pg.addSubview(askBtn)

        let tip = NSTextField(labelWithString: "⌘↩ 提问 · 支持粘贴富文本与整段文档")
        tip.font = FDTheme.font(10)
        tip.textColor = FDTheme.text3
        tip.frame = NSRect(x: gw - 190, y: 20, width: 174, height: 14)
        tip.alignment = .right
        pg.addSubview(tip)

        sb.addSubview(pg, positioned: .above, relativeTo: sg)

        let hs = NSScrollView(frame: NSRect(x: gw, y: 0, width: w - gw, height: bodyH))
        hs.autoresizingMask = [.minXMargin, .height]
        hs.hasVerticalScroller = true
        hs.drawsBackground = false
        let hitView = MPHitList(frame: NSRect(x: 0, y: 0, width: w - gw, height: bodyH))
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
        let ansBox = NSView(frame: NSRect(x: gw, y: bodyH - 208, width: w - gw, height: 208))
        ansBox.autoresizingMask = [.minXMargin, .minYMargin]
        ansBox.wantsLayer = true
        ansBox.layer?.backgroundColor = FDTheme.panel.cgColor
        ansBox.layer?.cornerRadius = 10

        let ansHead = NSTextField(labelWithString: "答案")
        ansHead.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        ansHead.textColor = NSColor(white: 1, alpha: 0.45)
        ansHead.frame = NSRect(x: 16, y: 178, width: 60, height: 16)
        ansBox.addSubview(ansHead)

        let asc = NSScrollView(frame: NSRect(x: 10, y: 8, width: w - gw - 20, height: 164))
        asc.hasVerticalScroller = true
        asc.drawsBackground = false
        asc.autoresizingMask = [.width, .height]
        let atv = NSTextView(frame: NSRect(x: 0, y: 0, width: w - gw - 20, height: 164))
        atv.isEditable = true
        atv.isRichText = true
        atv.insertionPointColor = FDTheme.accent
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

        root.addSubview(sb)
        searchBox = sb

        // ── 导师模式：嵌 DeepTutor 的 Web UI ──
        let tb = NSView(frame: NSRect(x: 0, y: 0, width: w, height: bodyH))
        tb.autoresizingMask = [.width, .height]
        tb.isHidden = true

        // 顶部状态条
        let bar = NSView(frame: NSRect(x: 0, y: bodyH - 46, width: w, height: 46))
        bar.autoresizingMask = [.width, .minYMargin]
        bar.wantsLayer = true
        bar.layer?.backgroundColor = FDTheme.panel.cgColor

        let st = NSTextField(labelWithString: "导师 · DeepTutor")
        st.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        st.textColor = NSColor(white: 1, alpha: 0.9)
        st.frame = NSRect(x: 18, y: 14, width: 200, height: 18)
        bar.addSubview(st)
        tutorStatus = st

        let openB = NSButton(title: "在浏览器打开", target: self, action: #selector(tutorOpenBrowser))
        openB.bezelStyle = .rounded
        openB.controlSize = .small
        openB.frame = NSRect(x: w - 306, y: 11, width: 104, height: 24)
        openB.autoresizingMask = [.minXMargin]
        bar.addSubview(openB)

        let stopB = NSButton(title: "停止", target: self, action: #selector(tutorStop))
        stopB.bezelStyle = .rounded
        stopB.controlSize = .small
        stopB.frame = NSRect(x: w - 196, y: 11, width: 64, height: 24)
        stopB.autoresizingMask = [.minXMargin]
        bar.addSubview(stopB)

        let startB = NSButton(title: "启动", target: self, action: #selector(tutorStart))
        startB.bezelStyle = .rounded
        startB.controlSize = .small
        startB.frame = NSRect(x: w - 128, y: 11, width: 70, height: 24)
        startB.autoresizingMask = [.minXMargin]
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
        gate.layer?.backgroundColor = FDTheme.bg.cgColor
        let gt = NSTextField(labelWithString: "导师还没启动")
        gt.font = NSFont.systemFont(ofSize: 20, weight: .semibold)
        gt.textColor = NSColor(white: 1, alpha: 0.82)
        gt.frame = NSRect(x: 0, y: bodyH / 2 + 24, width: w, height: 30)
        gt.alignment = .center
        gate.addSubview(gt)
        let gs = NSTextField(labelWithString: "Started DeepTutor 会在本机拉起一个容器，端口 3782，第一次启动要等 30–90 秒。")
        gs.font = NSFont.systemFont(ofSize: 12)
        gs.textColor = NSColor(white: 1, alpha: 0.4)
        gs.frame = NSRect(x: 0, y: bodyH / 2 - 6, width: w, height: 18)
        gs.alignment = .center
        gate.addSubview(gs)
        let gb = NSButton(title: "启动 DeepTutor", target: self, action: #selector(tutorStart))
        gb.bezelStyle = .rounded
        gb.controlSize = .large
        gb.frame = NSRect(x: w / 2 - 80, y: bodyH / 2 - 72, width: 160, height: 34)
        gate.addSubview(gb)
        tb.addSubview(gate)
        tutorGate = gate

        root.addSubview(tb)
        tutorBox = tb

        panel = p
        p.contentView = root
        relayoutCount()
    }

    private func styleTabs(_ selected: Int) {
        for (i, b) in tabButtons.enumerated() {
            let on = i == selected
            b.layer?.backgroundColor = (on ? FDTheme.accent
                                           : NSColor.clear).cgColor
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: on ? .semibold : .medium),
                .foregroundColor: NSColor(white: 1, alpha: on ? 1.0 : 0.78)
            ])
        }
    }

    // MARK: 导师（DeepTutor）

    private func enterTutor() {
        setTutorStatus("导师 · 检查中…", color: NSColor(white: 1, alpha: 0.55))
        FDTutor.shared.probe { ok in
            if ok {
                self.loadTutor()
            } else {
                self.tutorGate?.isHidden = false
                self.setTutorStatus("导师 · 未启动", color: FDTheme.warn)
            }
        }
    }

    private func loadTutor() {
        tutorGate?.isHidden = true
        setTutorStatus("导师 · 运行中", color: FDTheme.ok)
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
        setTutorStatus("导师 · 启动中（首次要 30–90 秒）", color: FDTheme.warn)
        FDTutor.shared.start { ok, err in
            if ok {
                self.loadTutor()
            } else {
                self.tutorGate?.isHidden = false
                self.setTutorStatus("导师 · 启动失败", color: FDTheme.danger)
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
        setTutorStatus("导师 · 已停止", color: NSColor(white: 1, alpha: 0.45))
    }

    @objc private func tutorOpenBrowser() {
        NSWorkspace.shared.open(FDTutor.baseURL)
    }

    @objc private func tabTapped(_ sender: NSButton) {
        modeControl?.selectedSegment = sender.tag
        styleTabs(sender.tag)
        applyMode(sender.tag)
    }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        styleTabs(sender.selectedSegment)
        applyMode(sender.selectedSegment)
    }

    private func applyMode(_ seg: Int) {
        FD.log("DEBUG 切页：seg=\(seg)")
        let filing = seg == 1
        let searching = seg == 2
        let tutoring = seg == 3
        notesBox?.isHidden = filing || searching || tutoring
        filingBox?.isHidden = !filing
        searchBox?.isHidden = !searching
        tutorBox?.isHidden = !tutoring
        search?.isHidden = filing || tutoring
        search?.placeholderString = searching ? "问一个问题" : "搜笔记名"
        meta?.stringValue = ""
        if tutoring {
            enterTutor()
        } else if filing {
            reloadFiling()
        } else if searching {
            loadNotesIndexIfNeeded()
            if let v = askInput, v.string.isEmpty { v.string = search?.stringValue ?? "" }
            askPlaceholder?.isHidden = !(askInput?.string.isEmpty ?? true)
            DispatchQueue.main.async { [weak self] in
                guard let self, let s = self.askInput else { return }
                self.panel?.makeFirstResponder(s)
            }
            if (search?.stringValue ?? "").isEmpty { setAnswer("回答会出现在这里", big: true) }
            runSearch()
        } else {
            loadNotesIndexIfNeeded()
            searchGraph?.setHits([], anchors: [])
        }
        graph?.needsDisplay = true
    }

    /// 检索页：算命中 → 填右栏 → 把光线落点交给左图
    @objc private func runSearch() {
        guard let sg = searchGraph, modeControl?.selectedSegment == 2 else { return }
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
        composeAnswer(q, rows)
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
        let prompt = """
        你是用户自己的知识库助手。用户问一个问题，你只能根据下面给出的笔记片段回答。

        要求：
        1. 中文，先给结论，再给必要的展开；总共不超过 5 句
        2. 每条关键结论后面用 [[笔记标题]] 标出依据
        3. 片段不足以回答时，用一句话说清「笔记里没有覆盖 X」，不要重复声明，也不要用通用知识冒充笔记内容
        4. 最多补一条「通用方向」的建议，并标明这是通用方法、不是你的笔记
        5. 不要复述问题，不要寒暄

        问题：\(q)

        笔记片段：
        \(refs)
        """
        DispatchQueue.global(qos: .userInitiated).async {
            let a = FDLLM.ask(prompt, timeout: 18)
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
            .foregroundColor: NSColor(white: 1, alpha: big ? 0.5 : 0.86),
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
                .foregroundColor: FDTheme.accent,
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

    private func loadNotesIndexIfNeeded() {
        if !MPIndex.shared.notes.isEmpty { relayoutCount(); graph?.needsDisplay = true; return }
        guard !notesLoading else { return }
        notesLoading = true
        meta?.stringValue = "正在读库…"
        DispatchQueue.global(qos: .userInitiated).async {
            MPIndex.shared.ensureLayout()
            DispatchQueue.main.async {
                self.notesLoading = false
                self.relayoutCount()
                self.searchGraph?.needsDisplay = true
                // 库读完后，如果正停在检索页，把刚才空跑的查询重跑一次
                if self.modeControl?.selectedSegment == 2 {
                    self.runSearch()
                }
                self.graph?.needsDisplay = true
                FD.log("宫殿：笔记索引就绪（后台建）")
            }
        }
    }

    /// 自检用
    /// 调试：改缩放并截图
    func debugZoom(_ z: CGFloat, to path: String) {
        open()
        modeControl?.selectedSegment = 2
        applyMode(2)
        styleTabs(2)
        for v in [graph, searchGraph] { v?.setZoomForDebug(z) }
        runSearch()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.snapshot(to: path)
        }
    }

    /// 调试：打开导师页并截图
    func debugTutor(_ query: String, to path: String) {
        open()
        guard let seg = modeControl else { return }
        seg.selectedSegment = 3
        seg.sendAction(seg.action, to: seg.target)
        styleTabs(3)
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.0) { [weak self] in
            self?.snapshot(to: path)
        }
    }

    /// 调试：模拟真实点击页签（走 modeChanged 这条真实路径）
    func debugTab(_ i: Int, query: String, to path: String) {
        open()
        guard let seg = modeControl else { return }
        seg.selectedSegment = i
        seg.sendAction(seg.action, to: seg.target)   // 和鼠标点击走同一个 handler
        FD.log("DEBUG 点击页签 \(i) → 实际 seg=\(seg.selectedSegment) searchBoxHidden=\(searchBox?.isHidden ?? true) notesBoxHidden=\(notesBox?.isHidden ?? true)")
        if i == 2 {
            search?.stringValue = query
            askInput?.string = query
            askPlaceholder?.isHidden = true
            runSearch()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.snapshot(to: path)
        }
    }

    /// 调试：打开→切到检索→执行查询→截图
    func debugShotSearch(_ q: String, to path: String) {
        open()
        modeControl?.selectedSegment = 2
        notesBox?.isHidden = true
        filingBox?.isHidden = true
        searchBox?.isHidden = false
        search?.isHidden = false
        search?.stringValue = q
        loadNotesIndexIfNeeded()
        runSearch()
        FD.log("DEBUG 检索页：seg=\(modeControl?.selectedSegment ?? -1) searchBoxHidden=\(searchBox?.isHidden ?? true) frame=\(searchBox?.frame.debugDescription ?? "nil") graphNotes=\(MPIndex.shared.notes.count)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.snapshot(to: path)
        }
    }

    /// 直接打开到检索页，并把焦点放进搜索框
    func openSearch(_ q: String = "") {
        open()
        guard let seg = modeControl else { return }
        seg.selectedSegment = 2
        seg.sendAction(seg.action, to: seg.target)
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
        modeControl?.selectedSegment = 1
        notesBox?.isHidden = true
        filingBox?.isHidden = false
        search?.isHidden = true
        reloadFiling()
    }

    func debugMove(_ file: String, to nodePath: String) { moveTo(file, nodePath) }

    /// 自检用：切到知识库页
    func selectNotes() {
        modeControl?.selectedSegment = 0
        notesBox?.isHidden = false
        filingBox?.isHidden = true
        search?.isHidden = false
        loadNotesIndexIfNeeded()
    }

    private func reloadFiling() {
        filingRecords = FDArchiveLog.recent(80)
        folderGraph?.reload()
        filingList?.records = filingRecords
        meta?.stringValue = "最近归位 \(filingRecords.count) 个 · 拖到左边节点上即可改判"
    }

    /// 拖到别的节点 = 我判错了
    private func moveTo(_ fileName: String, _ nodePath: String) {
        guard let rec = filingRecords.first(where: { $0.file == fileName }) else { return }
        let fm = FileManager.default
        let src = URL(fileURLWithPath: rec.fullPath)
        let destDir = FDLayout.root.appendingPathComponent(nodePath)
        guard FDLayout.ensure(destDir) != nil else { return }
        var dest = destDir.appendingPathComponent(fileName)
        if fm.fileExists(atPath: dest.path) {
            let base = (fileName as NSString).deletingPathExtension
            let ext = (fileName as NSString).pathExtension
            dest = destDir.appendingPathComponent(ext.isEmpty ? "\(base)-2" : "\(base)-2.\(ext)")
        }
        do {
            if fm.fileExists(atPath: src.path) { try fm.moveItem(at: src, to: dest) }
        } catch {
            FD.log("改判移动失败：\(error.localizedDescription)")
            return
        }
        FDArchiveLog.append(FDArchiveRecord(file: fileName, from: rec.to, to: nodePath,
                                            fullPath: dest.path, source: "纠正",
                                            confidence: "", time: Date()))
        FDLearn.record(fileName: fileName, suggested: rec.to, chosen: nodePath, via: "drag")
        FD.log("改判 \(fileName)：\(rec.to) → \(nodePath)")
        reloadFiling()
    }

    private func relayoutCount() {
        let n = MPIndex.shared.notes.count
        let e = MPIndex.shared.notes.reduce(0) { $0 + $1.out.count }
        meta?.stringValue = "\(n) 篇笔记 · \(e) 条双链 · 滚轮缩放 / 拖拽平移 / 双击节点去 Obsidian"
    }

    @objc private func askSubmit() {
        let q = (askInput?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        search?.stringValue = q
        askPlaceholder?.isHidden = !q.isEmpty
        runSearch()
    }

    @objc private func searchChanged() {
        let q = search?.stringValue ?? ""
        if modeControl?.selectedSegment == 2 {
            askInput?.string = q
            askPlaceholder?.isHidden = true
            runSearch()
            return
        }
        graph?.setQuery(q)
        guard !q.isEmpty else { return }
        if let hit = MPIndex.shared.notes.first(where: { $0.title.lowercased().contains(q.lowercased()) }) {
            graph?.focus(hit)
            show(hit)
        }
    }

    @objc private func relayout() {
        MPIndex.shared.resetLayout()
        graph?.needsDisplay = true
    }

    private func show(_ n: MPNote) {
        guard let tv = textView else { return }
        let text = (try? String(contentsOf: n.url, encoding: .utf8)) ?? "(读不到这篇笔记)"
        tv.textStorage?.setAttributedString(MDRender.render(text, width: tv.bounds.width))
        tv.scrollToBeginningOfDocument(nil)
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
        let ctx = NSGraphicsContext.current?.cgContext
        ctx?.setFillColor(FDTheme.panel.cgColor)
        ctx?.fill(bounds)

        if rows.isEmpty {
            let big = NSAttributedString(string: emptyTitle, attributes: [
                .font: NSFont.systemFont(ofSize: 17, weight: .medium),
                .foregroundColor: NSColor(white: 1, alpha: 0.55)
            ])
            let sub = NSAttributedString(string: emptySub, attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor(white: 1, alpha: 0.30)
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
            if i == hovered {
                NSColor(white: 1, alpha: 0.06).setFill()
                NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
            }

            // 来源色点
            let dot = NSRect(x: box.minX + 8, y: box.minY + 12, width: 7, height: 7)
            MPIndex.shared.colorFor(folder: r.folder).setFill()
            NSBezierPath(ovalIn: dot).fill()

            let title = NSAttributedString(string: r.title, attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: NSColor(white: 1, alpha: 0.92)
            ])
            title.draw(in: NSRect(x: box.minX + 22, y: box.minY + 8, width: box.width - 34, height: 18))

            let s = NSAttributedString(string: r.snippet, attributes: [
                .font: NSFont.systemFont(ofSize: 10.5),
                .foregroundColor: NSColor(white: 1, alpha: 0.45)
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
