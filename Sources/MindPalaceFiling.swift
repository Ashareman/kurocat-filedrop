//
//  MindPalaceFiling.swift
//  思维宫殿的「归位」模式：左边是目录星系，右边是刚归位的文件。
//  文件拖到别的节点上 = 我判错了，请你改，并记住这次。
//

import AppKit

// MARK: - 归档流水

struct FDArchiveRecord {
    let file: String
    let from: String
    let to: String          // 相对 Desktop 的路径，如 客户资料/客户A/硬件资料
    let fullPath: String
    let source: String      // 规则 / AI / 手动 / 纠正
    let confidence: String
    let time: Date
}

enum FDArchiveLog {
    /// 归档流水位置。`FILEDROP_ARCHIVE_FILE` 只给命令行自检用，指向临时文件就不动真实流水
    static var file: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_ARCHIVE_FILE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/archive.jsonl")
    }

    static func append(_ r: FDArchiveRecord) {
        let row: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: r.time),
            "file": r.file, "from": r.from, "to": r.to,
            "path": r.fullPath, "source": r.source, "conf": r.confidence
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: row),
              var s = String(data: d, encoding: .utf8) else { return }
        s += "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile(); h.write(s.data(using: .utf8)!); try? h.close()
        } else {
            try? s.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// 文件改名（标签写进文件名）后，把流水里的路径和文件名跟过去
    static func repath(from oldPath: String, to newPath: String) {
        guard oldPath != newPath,
              let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        let newName = (newPath as NSString).lastPathComponent
        var changed = false
        var lines: [String] = []
        for line in text.split(separator: "\n") {
            guard let d = line.data(using: .utf8),
                  var o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  (o["path"] as? String) == oldPath else { lines.append(String(line)); continue }
            o["path"] = newPath
            o["file"] = newName
            guard let nd = try? JSONSerialization.data(withJSONObject: o),
                  let s = String(data: nd, encoding: .utf8) else { lines.append(String(line)); continue }
            lines.append(s)
            changed = true
        }
        guard changed else { return }
        try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// 最近 n 条，新的在前
    static func recent(_ n: Int = 40) -> [FDArchiveRecord] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        let iso = ISO8601DateFormatter()
        var out: [FDArchiveRecord] = []
        for line in text.split(separator: "\n").suffix(400) {
            guard let d = line.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let f = o["file"] as? String, let to = o["to"] as? String else { continue }
            out.append(FDArchiveRecord(file: f,
                                       from: (o["from"] as? String) ?? "",
                                       to: to,
                                       fullPath: (o["path"] as? String) ?? "",
                                       source: (o["source"] as? String) ?? "",
                                       confidence: (o["conf"] as? String) ?? "",
                                       time: iso.date(from: (o["t"] as? String) ?? "") ?? Date()))
        }
        return Array(out.reversed().prefix(n))
    }
}

// MARK: - 目录树节点

final class MPDirNode {
    let path: String            // 相对 Desktop
    let name: String
    let depth: Int
    var children: [MPDirNode] = []
    var pos: CGPoint = .zero
    weak var parent: MPDirNode?

    init(path: String, name: String, depth: Int) {
        self.path = path; self.name = name; self.depth = depth
    }

    var isLeaf: Bool { children.isEmpty }
}

enum MPDirTree {
    /// 从 5 大类出发，扫两层真实目录
    static func build() -> [MPDirNode] {
        var roots: [MPDirNode] = []
        for c in FDLayout.categories {
            let root = MPDirNode(path: c.name, name: c.name, depth: 0)
            let fm = FileManager.default
            if let subs = try? fm.contentsOfDirectory(atPath: c.dir.path) {
                for s in subs.sorted() where !s.hasPrefix(".") && !FD.skipDirs.contains(s) {
                    var isDir: ObjCBool = false
                    let p = c.dir.appendingPathComponent(s).path
                    guard fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue else { continue }
                    let n = MPDirNode(path: "\(c.name)/\(s)", name: s, depth: 1)
                    n.parent = root
                    root.children.append(n)
                }
            }
            roots.append(root)
        }
        layout(roots)
        return roots
    }

    /// 静态放射布局：五个类围一圈，子目录挂在外面
    private static func layout(_ roots: [MPDirNode]) {
        let n = max(roots.count, 1)
        for (i, r) in roots.enumerated() {
            let a = Double(i) / Double(n) * 2 * .pi - .pi / 2
            r.pos = CGPoint(x: cos(a) * 150, y: sin(a) * 150)
            let k = r.children.count
            // 子目录越多，弧越开、圈越大，避免挤成一坨
            let spread = min(0.35 + Double(k) * 0.085, .pi * 0.92)
            let rad = 300.0 + Double(k) * 9.0
            for (j, c) in r.children.enumerated() {
                let t = k <= 1 ? 0 : (Double(j) / Double(k - 1) - 0.5) * 2
                let ang = a + t * spread
                c.pos = CGPoint(x: cos(ang) * rad, y: sin(ang) * rad)
            }
        }
    }
}

// MARK: - 目录星系图

final class MPFolderGraph: NSView {
    var roots: [MPDirNode] = [] { didSet { needsDisplay = true } }
    var onDrop: ((String, MPDirNode) -> Void)?
    var onHover: ((MPDirNode?) -> Void)?

    private var zoom: CGFloat = 0.62
    private var pan: CGPoint = .zero
    private var hovered: MPDirNode?
    private var dragging = false
    private var lastPoint: CGPoint = .zero
    private var flashNode: MPDirNode?

    private let palette: [NSColor] = [.systemTeal, .systemBlue, .systemPink, .systemGreen, .systemOrange]

    override var isFlipped: Bool { true }
    // 拖拽画布时别把整个窗口搬走
    override var mouseDownCanMoveWindow: Bool { false }

    func reload() {
        roots = MPDirTree.build()
        needsDisplay = true
    }

    private func viewPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: bounds.midX + (p.x + pan.x) * zoom, y: bounds.midY + (p.y + pan.y) * zoom)
    }

    private func radius(_ n: MPDirNode) -> CGFloat {
        n.depth == 0 ? 26 : 15
    }

    private func nodeAt(_ p: CGPoint) -> MPDirNode? {
        for r in roots {
            if hypot(viewPoint(r.pos).x - p.x, viewPoint(r.pos).y - p.y) < 34 * zoom { return r }
            for c in r.children {
                if hypot(viewPoint(c.pos).x - p.x, viewPoint(c.pos).y - p.y) < 22 * zoom { return c }
            }
        }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        // 豆包（办公模式）· 2026-12-11：液态玻璃皮肤 —— 画布不再铺深色底，直接透出玻璃
        guard !roots.isEmpty else { return }

        for (i, r) in roots.enumerated() {
            let p = viewPoint(r.pos)
            let col = palette[i % palette.count]
            (hovered === r ? MPG.text2 : MPG.text3.withAlphaComponent(0.55)).setStroke()
            for c in r.children {
                let q = viewPoint(c.pos)
                let l = NSBezierPath(); l.move(to: p); l.line(to: q)
                l.lineWidth = hovered === r ? 1.4 : 0.8
                l.stroke()
            }
            _ = col
        }

        for (i, r) in roots.enumerated() {
            let col = palette[i % palette.count]
            for c in r.children {
                let q = viewPoint(c.pos)
                let rr = radius(c) * zoom
                let hot = hovered === c
                let sh = NSShadow()
                sh.shadowColor = NSColor(white: 0, alpha: 0.20)
                sh.shadowOffset = NSSize(width: 0, height: -2)
                sh.shadowBlurRadius = 5
                sh.set()
                (hot ? col.blended(withFraction: 0.35, of: .white) ?? col : col.withAlphaComponent(0.92)).setFill()
                NSBezierPath(ovalIn: NSRect(x: q.x - rr, y: q.y - rr, width: rr * 2, height: rr * 2)).fill()
                NSShadow().set()
                if hot {
                    MPG.text.setStroke()
                    let ring = NSBezierPath(ovalIn: NSRect(x: q.x - rr - 3, y: q.y - rr - 3,
                                                           width: rr * 2 + 6, height: rr * 2 + 6))
                    ring.lineWidth = 1.5; ring.stroke()
                }
                // 节点多的时候，子目录标签只在悬停时显示，否则全叠在一起
                if hovered === c || hovered === r || r.children.count <= 8 || zoom > 1.05 {
                    drawLabel(c.name, at: CGPoint(x: q.x, y: q.y + rr + 4), size: 10.5,
                              alpha: hovered === c ? 1.0 : 0.62)
                }
            }
            let p = viewPoint(r.pos)
            let rr = radius(r) * zoom
            let sh = NSShadow()
            sh.shadowColor = NSColor(white: 0, alpha: 0.24)
            sh.shadowOffset = NSSize(width: 0, height: -3)
            sh.shadowBlurRadius = 8
            sh.set()
            (hovered === r ? col.blended(withFraction: 0.35, of: .white) ?? col : col).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2)).fill()
            NSShadow().set()
            drawLabel(r.name, at: CGPoint(x: p.x, y: p.y + rr + 5), size: 12.5, alpha: 0.95)
        }

        // 提示条
        let tip = NSAttributedString(string: "把右边的文件拖到节点上 = 改归到这里", attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: MPG.text3
        ])
        tip.draw(at: NSPoint(x: 18, y: bounds.maxY - 26))
    }

    private func drawLabel(_ text: String, at p: CGPoint, size: CGFloat, alpha: CGFloat) {
        var t = text
        if t.count > 12 { t = String(t.prefix(11)) + "…" }
        let s = NSAttributedString(string: t, attributes: [
            .font: NSFont.systemFont(ofSize: size),
            .foregroundColor: MPG.text.withAlphaComponent(alpha)
        ])
        let bb = s.boundingRect(with: NSSize(width: 240, height: 40), options: .usesLineFragmentOrigin)
        s.draw(at: CGPoint(x: p.x - bb.width / 2, y: p.y))
    }

    // MARK: 交互

    override func mouseDown(with event: NSEvent) { lastPoint = convert(event.locationInWindow, from: nil); dragging = false }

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

    override func mouseUp(with event: NSEvent) { dragging = false }

    override func mouseMoved(with event: NSEvent) {
        let n = nodeAt(convert(event.locationInWindow, from: nil))
        if n !== hovered { hovered = n; onHover?(n); needsDisplay = true }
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
        let wx = (p.x - bounds.midX) / zoom - pan.x
        let wy = (p.y - bounds.midY) / zoom - pan.y
        let f = event.hasPreciseScrollingDeltas ? 1 + event.scrollingDeltaY * 0.01 : 1 + event.scrollingDeltaY * 0.06
        zoom = min(2.4, max(0.22, zoom * f))
        pan.x = (p.x - bounds.midX) / zoom - wx
        pan.y = (p.y - bounds.midY) / zoom - wy
        needsDisplay = true
    }

    // 拖放目标
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let n = nodeAt(convert(sender.draggingLocation, from: nil))
        if n !== hovered { hovered = n; needsDisplay = true }
        return n == nil ? [] : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { hovered = nil; needsDisplay = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { hovered = nil; needsDisplay = true }
        guard let node = nodeAt(convert(sender.draggingLocation, from: nil)) else { return false }
        // 用私有的拖动类型拿「哪条记录」
        guard let s = sender.draggingPasteboard.string(forType: .string), !s.isEmpty else { return false }
        onDrop?(s, node)
        flashNode = node
        return true
    }
}

// MARK: - 右侧文件列表

final class MPFilingList: NSView {
    var records: [FDArchiveRecord] = [] { didSet { build() } }
    var onBeginDrag: ((FDArchiveRecord, NSEvent) -> Void)?
    /// 豆包（办公模式）· 2026-12-10：点一下某条记录 = 打开标签条改标签
    var onClick: ((FDArchiveRecord) -> Void)?

    private var rows: [MPFilingRow] = []
    private let rowH: CGFloat = 62

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func build() {
        rows.forEach { $0.removeFromSuperview() }
        subviews.filter { $0 is NSTextField }.forEach { $0.removeFromSuperview() }
        rows = []
        if records.isEmpty {
            let t = NSTextField(labelWithString: "还没有归位记录。\n拖文件到猫身上，这里就会出现流水；\n判错了，拖到左边正确的节点上即可改判。")
            t.font = NSFont.systemFont(ofSize: 12)
            t.textColor = MPG.text3
            t.frame = NSRect(x: 18, y: 22, width: max(bounds.width - 36, 200), height: 76)
            addSubview(t)
        }
        for (i, r) in records.enumerated() {
            let row = MPFilingRow(frame: NSRect(x: 8, y: CGFloat(i) * rowH, width: bounds.width - 16, height: rowH - 6),
                                  record: r)
            row.onDrag = { [weak self] rec, ev in self?.beginDrag(rec, ev) }
            row.onClick = { [weak self] rec in self?.onClick?(rec) }
            addSubview(row)
            rows.append(row)
        }
        frame.size.height = max(CGFloat(records.count) * rowH + 8, 130)
        needsDisplay = true
    }

    private func beginDrag(_ rec: FDArchiveRecord, _ ev: NSEvent) {
        let pb = NSPasteboard(name: .drag)
        pb.clearContents()
        pb.setString(rec.file, forType: .string)     // 用文件名当载荷，图那边按名字找记录
        let item = NSDraggingItem(pasteboardWriter: NSString(string: rec.file))
        item.setDraggingFrame(NSRect(x: 0, y: 0, width: 220, height: 28),
                              contents: dragImage(rec.file))
        beginDraggingSession(with: [item], event: ev, source: DragSource())
    }

    private func dragImage(_ text: String) -> NSImage {
        let img = NSImage(size: NSSize(width: 220, height: 28))
        img.lockFocus()
        MPG.pill.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 220, height: 28), xRadius: 14, yRadius: 14).fill()
        MPG.line2.setStroke()
        NSBezierPath(roundedRect: NSRect(x: 0.5, y: 0.5, width: 219, height: 27), xRadius: 13.5, yRadius: 13.5).stroke()
        let t = text.count > 24 ? String(text.prefix(23)) + "…" : text
        NSAttributedString(string: t, attributes: [
            .font: MPG.font(11.5, .medium),
            .foregroundColor: MPG.text
        ]).draw(at: NSPoint(x: 12, y: 7))
        img.unlockFocus()
        return img
    }
}

private final class DragSource: NSObject, NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

final class MPFilingRow: NSView {
    let record: FDArchiveRecord
    var onDrag: ((FDArchiveRecord, NSEvent) -> Void)?
    /// 豆包（办公模式）· 2026-12-10：单击（没拖动）= 打开标签条
    var onClick: ((FDArchiveRecord) -> Void)?
    private var hover = false { didSet { needsDisplay = true } }
    private var downPoint: NSPoint?

    init(frame: NSRect, record: FDArchiveRecord) {
        self.record = record
        super.init(frame: frame)
        registerForDraggedTypes([.string])
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    // 豆包（办公模式）· 2026-12-11：悬停时右下角出现「打开」「文件夹」两个小按钮；右键出菜单；双击直接打开
    private func openRect() -> NSRect { NSRect(x: bounds.maxX - 8 - 48 - 6 - 44, y: 6, width: 44, height: 18) }
    private func folderRect() -> NSRect { NSRect(x: bounds.maxX - 8 - 48, y: 6, width: 48, height: 18) }

    private func openFile() {
        let u = URL(fileURLWithPath: record.fullPath)
        guard FileManager.default.fileExists(atPath: u.path) else { NSSound.beep(); return }
        NSWorkspace.shared.open(u)
    }

    private func revealInFinder() {
        let u = URL(fileURLWithPath: record.fullPath)
        if FileManager.default.fileExists(atPath: u.path) {
            NSWorkspace.shared.activateFileViewerSelecting([u])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([u.deletingLastPathComponent()])
        }
    }

    @objc private func ctxOpenFile() { openFile() }
    @objc private func ctxReveal() { revealInFinder() }
    @objc private func ctxTags() { onClick?(record) }

    override func rightMouseDown(with event: NSEvent) {
        let m = NSMenu()
        let o = NSMenuItem(title: "打开文件", action: #selector(ctxOpenFile), keyEquivalent: "")
        o.target = self
        m.addItem(o)
        let f = NSMenuItem(title: "打开文件所在的文件夹", action: #selector(ctxReveal), keyEquivalent: "")
        f.target = self
        m.addItem(f)
        m.addItem(.separator())
        let t = NSMenuItem(title: "改标签…", action: #selector(ctxTags), keyEquivalent: "")
        t.target = self
        m.addItem(t)
        NSMenu.popUpContextMenu(m, with: event, for: self)
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseDown(with event: NSEvent) { downPoint = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) { onDrag?(record, event) }
    override func mouseUp(with event: NSEvent) {
        defer { downPoint = nil }
        guard let d = downPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        if folderRect().contains(p) { revealInFinder(); return }
        if openRect().contains(p) { openFile(); return }
        guard hypot(p.x - d.x, p.y - d.y) < 4 else { return }
        if event.clickCount >= 2 { openFile() } else { onClick?(record) }
    }

    override func draw(_ dirtyRect: NSRect) {
        // 玻璃卡片：白底 62%，悬停更白并带一点投影
        let card = NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14)
        let sh = NSShadow()
        sh.shadowColor = NSColor(white: 0, alpha: hover ? 0.12 : 0.06)
        sh.shadowOffset = NSSize(width: 0, height: -3)
        sh.shadowBlurRadius = hover ? 12 : 7
        sh.set()
        (hover ? MPG.cardHi : MPG.card).setFill()
        card.fill()
        NSShadow().set()
        MPG.hair.setStroke()
        card.lineWidth = 1
        card.stroke()

        var name = FDTags.plainName(record.file)      // 标签行已经单独画了，名字里那截不重复显示
        if name.count > 26 { name = String(name.prefix(25)) + "…" }
        NSAttributedString(string: name, attributes: [
            .font: MPG.font(12.5, .medium),
            .foregroundColor: MPG.text
        ]).draw(at: NSPoint(x: 12, y: bounds.maxY - 22))

        NSAttributedString(string: record.to, attributes: [
            .font: MPG.font(10.5),
            .foregroundColor: MPG.text2
        ]).draw(at: NSPoint(x: 12, y: bounds.maxY - 36))

        // 标签行：琥珀色是你打的，蓝色是系统起的；没有标签时提示点一下就能加
        var x: CGFloat = 12
        let y = bounds.maxY - 51
        if let e = FDTags.cached(URL(fileURLWithPath: record.fullPath)), !e.tags.isEmpty {
            for t in e.tags.prefix(6) {
                let isUser = e.user.contains(t)
                let s = NSAttributedString(string: "#" + t, attributes: [
                    .font: NSFont.systemFont(ofSize: 10),
                    .foregroundColor: isUser ? MPG.accent : MPG.cyan
                ])
                let w = s.size().width
                if x + w > bounds.maxX - 44 { break }
                s.draw(at: NSPoint(x: x, y: y))
                x += w + 7
            }
        } else if hover {
            NSAttributedString(string: "＋ 标签", attributes: [
                .font: NSFont.systemFont(ofSize: 10),
                .foregroundColor: MPG.text3
            ]).draw(at: NSPoint(x: 12, y: y))
        }

        // 来源角标
        let label = record.source.isEmpty ? "—" : record.source
        let color: NSColor = label == "AI" ? MPG.accent
                          : label == "手动" ? MPG.violet
                          : label == "纠正" ? MPG.amber
                          : MPG.text3
        let w: CGFloat = label.count > 2 ? 34 : 26
        let tag = NSRect(x: bounds.maxX - w - 10, y: bounds.maxY - 27, width: w, height: 16)
        color.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: tag, xRadius: 8, yRadius: 8).fill()
        let s = NSAttributedString(string: label, attributes: [
            .font: MPG.font(9, .semibold),
            .foregroundColor: color
        ])
        let bb = s.boundingRect(with: tag.size, options: .usesLineFragmentOrigin)
        s.draw(at: NSPoint(x: tag.midX - bb.width / 2, y: tag.midY - bb.height / 2))

        // 豆包（办公模式）· 2026-12-11：悬停按钮
        if hover {
            for (r, t) in [(openRect(), "打开"), (folderRect(), "文件夹")] {
                NSColor(white: 0, alpha: 0.07).setFill()
                NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill()
                let ts = NSAttributedString(string: t, attributes: [
                    .font: MPG.font(10.5, .medium),
                    .foregroundColor: MPG.text
                ])
                let tb = ts.boundingRect(with: r.size, options: .usesLineFragmentOrigin)
                ts.draw(at: NSPoint(x: r.midX - tb.width / 2, y: r.midY - tb.height / 2))
            }
        }
    }
}
