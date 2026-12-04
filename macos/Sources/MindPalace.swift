//
//  MindPalace.swift
//  双击猫头 → 思维宫殿：左侧双链星系图，右侧阅读窗。
//  首次打开做一次力学布局并存盘，以后位置固定。
//

import AppKit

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

    static var vault: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop/知识库")
    }

    static var cacheFile: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/KuroCat")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("mindpalace.json")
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

    private let palette: [NSColor] = [
        .systemTeal, .systemBlue, .systemIndigo, .systemPink,
        .systemOrange, .systemGreen, .systemPurple, .systemYellow, .systemGray
    ]

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func setQuery(_ q: String) {
        query = q.lowercased()
        needsDisplay = true
    }

    private func color(for folder: String) -> NSColor {
        let i = MPIndex.shared.folders.firstIndex(of: folder) ?? 0
        return palette[i % palette.count]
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
        NSColor(srgbRed: 0.055, green: 0.063, blue: 0.086, alpha: 1).setFill()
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

        // 边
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

        // 节点
        for (i, n) in notes.enumerated() {
            let p = viewPoint(n.pos)
            guard p.x > -60, p.x < bounds.maxX + 60, p.y > -60, p.y < bounds.maxY + 60 else { continue }
            let r = radius(n) * zoom
            let hit = query.isEmpty ? true : n.title.lowercased().contains(query)
            var c = color(for: n.folder)
            if !hit { c = c.withAlphaComponent(0.18) }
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
            let hit = query.isEmpty ? true : n.title.lowercased().contains(query)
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

final class MindPalace {
    static let shared = MindPalace()

    private var panel: MPPanel?
    private var graph: MPGraphView?
    private var textView: NSTextView?
    private var search: NSSearchField?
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
        p.backgroundColor = NSColor(srgbRed: 0.055, green: 0.063, blue: 0.086, alpha: 1)
        p.onEsc = { [weak self] in self?.close() }
        p.minSize = NSSize(width: 820, height: 520)

        let root = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(srgbRed: 0.055, green: 0.063, blue: 0.086, alpha: 1).cgColor

        // 顶栏
        let top = NSView(frame: NSRect(x: 0, y: h - 52, width: w, height: 52))
        top.autoresizingMask = [.width, .minYMargin]

        let title = NSTextField(labelWithString: "思维宫殿")
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .white
        title.frame = NSRect(x: 86, y: 16, width: 100, height: 20)
        top.addSubview(title)

        let seg = NSSegmentedControl(labels: ["知识库", "归位"], trackingMode: .selectOne,
                                     target: self, action: #selector(modeChanged(_:)))
        seg.selectedSegment = 0
        seg.frame = NSRect(x: 186, y: 12, width: 132, height: 26)
        top.addSubview(seg)
        modeControl = seg

        let sf = NSSearchField(frame: NSRect(x: 334, y: 12, width: 240, height: 28))
        sf.placeholderString = "搜笔记名"
        sf.target = self
        sf.action = #selector(searchChanged)
        sf.sendsSearchStringImmediately = true
        top.addSubview(sf)
        search = sf

        let count = NSTextField(labelWithString: "")
        count.font = NSFont.systemFont(ofSize: 11)
        count.textColor = NSColor(white: 1, alpha: 0.4)
        count.frame = NSRect(x: 588, y: 17, width: 360, height: 18)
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
        scroll.backgroundColor = NSColor(srgbRed: 0.075, green: 0.082, blue: 0.105, alpha: 1)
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
        fs.backgroundColor = NSColor(srgbRed: 0.075, green: 0.082, blue: 0.105, alpha: 1)
        let list = MPFilingList(frame: NSRect(x: 0, y: 0, width: w - gw, height: bodyH))
        fs.documentView = list
        fb.addSubview(fs)
        filingList = list
        filingScroll = fs

        root.addSubview(fb)
        filingBox = fb

        panel = p
        p.contentView = root
        relayoutCount()
    }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        let filing = sender.selectedSegment == 1
        notesBox?.isHidden = filing
        filingBox?.isHidden = !filing
        search?.isHidden = filing
        meta?.stringValue = ""
        if filing {
            reloadFiling()
        } else {
            loadNotesIndexIfNeeded()
        }
        graph?.needsDisplay = true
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
                self.graph?.needsDisplay = true
                FD.log("宫殿：笔记索引就绪（后台建）")
            }
        }
    }

    /// 自检用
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

    @objc private func searchChanged() {
        let q = search?.stringValue ?? ""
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
