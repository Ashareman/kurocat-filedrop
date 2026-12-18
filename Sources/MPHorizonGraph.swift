//
//  MPHorizonGraph.swift
//  知识库页的图谱画布：Event Horizon 风格的卡片节点、1 跳青 / 2 跳琥珀、客户项目虚线、
//  网格、搜索变暗、聚合轮廓、小地图与聚焦动画。
//  豆包（办公模式）· 2026-12-09：新建（知识库 UI 按 Event Horizon 风格原生重画）
//

import AppKit

final class MPHorizonGraphView: NSView {
    var onSelect: ((Int?) -> Void)?
    var onOpen: ((Int) -> Void)?

    private var zoom: CGFloat = 0.5
    private var pan: CGPoint = .zero
    private var selected: Int?
    private var hovered: Int?
    private var query = ""
    private var typeFilter = "all"        // all / cust / note
    private var clusterMode = "none"      // none / cust / folder
    private var folderFilter = ""

    private var outIdx: [[Int]] = []
    private var inIdx: [[Int]] = []
    private var projIdx: [[Int]] = []
    private var hops: [Int: Int] = [:]
    private var boxes: [Int: NSRect] = [:]
    private var mainIds: [Int] = []
    private var worldBox = NSRect(x: -500, y: -500, width: 1000, height: 1000)

    private var target: (zoom: CGFloat, pan: CGPoint)?
    private var animTimer: Timer?
    private var pulse: CGFloat = 0
    private var pulseTimer: Timer?
    private var drag: (start: NSPoint, pan: CGPoint, moved: Bool, mini: Bool)?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: 数据

    private var notes: [MPNote] { MPIndex.shared.notes }
    private func customer(_ i: Int) -> MPCustomer? {
        MPCustomerIndex.shared.isBuilt ? MPCustomerIndex.shared.hubOf[i] : nil
    }
    private func isHub(_ i: Int) -> Bool { customer(i) != nil }

    /// 库重读后调用：重建邻接表、主网络与世界范围
    func reloadData() {
        let idx = MPIndex.shared
        let n = idx.notes.count
        outIdx = Array(repeating: [], count: n)
        inIdx = Array(repeating: [], count: n)
        projIdx = Array(repeating: [], count: n)
        for (i, note) in idx.notes.enumerated() {
            for t in note.out { if let j = idx.byTitle[t], j != i { outIdx[i].append(j) } }
        }
        for i in 0..<n { for j in outIdx[i] where !inIdx[j].contains(i) { inIdx[j].append(i) } }
        let ci = MPCustomerIndex.shared
        if ci.isBuilt {
            for c in ci.customers where c.hub < n {
                for m in c.strong + c.mentions where m < n && m != c.hub {
                    projIdx[c.hub].append(m)
                    projIdx[m].append(c.hub)
                }
            }
        }
        var parent = Array(0..<n)
        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r { r = parent[r] }
            return r
        }
        for i in 0..<n {
            for j in outIdx[i] + projIdx[i] {
                let a = find(i), b = find(j)
                if a != b { parent[a] = b }
            }
        }
        var count: [Int: Int] = [:]
        for i in 0..<n { count[find(i), default: 0] += 1 }
        let best = count.max(by: { $0.value < $1.value })?.key
        mainIds = (0..<n).filter { find($0) == best }

        if n > 0 {
            var x0 = CGFloat.greatestFiniteMagnitude, y0 = x0, x1 = -x0, y1 = -x0
            for p in idx.notes {
                x0 = min(x0, p.pos.x); x1 = max(x1, p.pos.x)
                y0 = min(y0, p.pos.y); y1 = max(y1, p.pos.y)
            }
            worldBox = NSRect(x: x0, y: y0, width: max(x1 - x0, 1), height: max(y1 - y0, 1))
        }
        hops = [:]
        boxes = [:]
        selected = nil
        hovered = nil
        needsDisplay = true
    }

    private func neighbors(_ i: Int) -> [Int] {
        guard i < outIdx.count else { return [] }
        return outIdx[i] + inIdx[i] + projIdx[i]
    }

    private func computeHops(_ i: Int?) -> [Int: Int] {
        var h: [Int: Int] = [:]
        guard let i else { return h }
        h[i] = 0
        var frontier = [i]
        for d in 1...2 {
            var next: [Int] = []
            for u in frontier {
                for v in neighbors(u) where h[v] == nil { h[v] = d; next.append(v) }
            }
            frontier = next
        }
        return h
    }

    var linkCount: Int { outIdx.reduce(0) { $0 + $1.count } }
    var mainCount: Int { mainIds.count }

    // MARK: 坐标

    private func viewPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: bounds.midX + (p.x + pan.x) * zoom, y: bounds.midY + (p.y + pan.y) * zoom)
    }

    private func worldPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - bounds.midX) / zoom - pan.x, y: (p.y - bounds.midY) / zoom - pan.y)
    }

    // MARK: 对外接口

    func setQuery(_ q: String) { query = q.lowercased(); needsDisplay = true }
    func setType(_ t: String) { typeFilter = t; needsDisplay = true }
    func setCluster(_ c: String) { clusterMode = c; needsDisplay = true }
    func setFolder(_ f: String) { folderFilter = f; needsDisplay = true }
    func setZoomForDebug(_ z: CGFloat) { zoom = z; target = nil; needsDisplay = true }
    var currentZoom: CGFloat { zoom }
    var selectedIndex: Int? { selected }

    /// 选中一个节点（nil = 取消）；focus = 把镜头推过去
    func select(_ i: Int?, focus: Bool = false) {
        selected = i
        hops = computeHops(i)
        if focus, let i { focusOn(i) }
        needsDisplay = true
        onSelect?(i)
    }

    /// 只改状态、不回调（库重读后恢复用）
    func resetAfterRebuild() {
        selected = nil
        hovered = nil
        hops = [:]
        query = ""
        folderFilter = ""
        target = nil
        needsDisplay = true
    }

    /// 豆包（办公模式）· 2026-12-17：只把选中态摆回去、不触发回调（重搭窗口后恢复用；点柱子选一天时也用它清选中）
    func restoreSelection(_ i: Int?) {
        selected = i
        hops = computeHops(i)
        needsDisplay = true
    }

    func focusOn(_ i: Int) {
        guard i >= 0, i < notes.count else { return }
        if let c = customer(i) {
            fit([c.hub] + (c.strong.isEmpty ? c.mentions : c.strong), pad: 110, maxZoom: 1.25)
        } else {
            fit([i] + neighbors(i), pad: 120, maxZoom: 1.35)
        }
    }

    func fitAll(animate: Bool = true) { fit(mainIds, pad: 70, maxZoom: 1.5, animate: animate) }

    func fitFolder(_ folder: String) {
        fit(notes.enumerated().compactMap { $0.element.folder == folder ? $0.offset : nil }, pad: 90, maxZoom: 1.3)
    }

    func fit(_ ids: [Int], pad: CGFloat = 80, maxZoom: CGFloat = 1.4, animate: Bool = true) {
        let ns = notes
        guard !ids.isEmpty, bounds.width > 10, bounds.height > 10 else { return }
        var x0 = CGFloat.greatestFiniteMagnitude, y0 = x0, x1 = -x0, y1 = -x0
        for i in ids where i < ns.count {
            let p = ns[i].pos
            x0 = min(x0, p.x); x1 = max(x1, p.x); y0 = min(y0, p.y); y1 = max(y1, p.y)
        }
        guard x0 <= x1 else { return }
        let z = min(max(min((bounds.width - pad * 2) / max(x1 - x0, 1),
                           (bounds.height - pad * 2) / max(y1 - y0, 1)), 0.1), maxZoom)
        let t = (zoom: z, pan: CGPoint(x: -(x0 + x1) / 2, y: -(y0 + y1) / 2))
        if animate { target = t; startAnim() } else { zoom = t.zoom; pan = t.pan; target = nil }
        needsDisplay = true
    }

    // MARK: 动画

    private func startAnim() {
        guard animTimer == nil else { return }
        animTimer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.stepAnim() }
        RunLoop.main.add(animTimer!, forMode: .common)
    }

    private func stepAnim() {
        guard let t = target else { animTimer?.invalidate(); animTimer = nil; return }
        let k: CGFloat = 0.18
        zoom += (t.zoom - zoom) * k
        pan.x += (t.pan.x - pan.x) * k
        pan.y += (t.pan.y - pan.y) * k
        if abs(zoom - t.zoom) < 0.002, abs(pan.x - t.pan.x) < 0.6, abs(pan.y - t.pan.y) < 0.6 {
            zoom = t.zoom; pan = t.pan; target = nil
        }
        needsDisplay = true
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); syncTimers() }
    override func viewDidHide() { super.viewDidHide(); syncTimers() }
    override func viewDidUnhide() { super.viewDidUnhide(); syncTimers() }

    private func syncTimers() {
        let on = window != nil && !isHidden
        if on, pulseTimer == nil {
            pulseTimer = Timer(timeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
                guard let self, self.window?.isVisible == true, !self.isHidden else { return }
                self.pulse += 1.0 / 15.0
                self.needsDisplay = true
            }
            RunLoop.main.add(pulseTimer!, forMode: .common)
        } else if !on {
            pulseTimer?.invalidate()
            pulseTimer = nil
        }
    }

    /// 关窗或离开知识库页时停掉所有计时器
    func stopTimers() {
        pulseTimer?.invalidate(); pulseTimer = nil
        animTimer?.invalidate(); animTimer = nil
        target = nil
    }

    // MARK: 绘制

    private enum NodeState { case sel, h1, h2, dim, hit, norm }

    private func state(_ i: Int) -> NodeState {
        if selected != nil {
            switch hops[i] ?? 9 {
            case 0: return .sel
            case 1: return .h1
            case 2: return .h2
            default: return .dim
            }
        }
        let n = notes[i]
        if !query.isEmpty {
            return (n.title.lowercased().contains(query) || n.rel.lowercased().contains(query)) ? .hit : .dim
        }
        if typeFilter == "cust", !isHub(i) { return .dim }
        if typeFilter == "note", isHub(i) { return .dim }
        if !folderFilter.isEmpty, n.folder != folderFilter { return .dim }
        return .norm
    }

    private func colors(_ i: Int, _ st: NodeState) -> (stroke: NSColor, fill: NSColor, glow: NSColor?, lw: CGFloat) {
        let lc = customer(i).map { EHT.lineColor($0.line) }
        // 豆包（办公模式）· 2026-12-11：液态玻璃 —— 节点从深色卡片改成白色玻璃片 + 彩色描边
        let base = lc ?? MPK.text3
        let gold = MPK.amber
        let card = MPK.pill
        switch st {
        case .sel: return (MPK.text, (lc ?? EHT.green).withAlphaComponent(0.20), lc ?? EHT.green, 2)
        case .h1: return (EHT.cyan, EHT.cyan.withAlphaComponent(0.14), EHT.cyan, 1.6)
        case .h2: return (gold.withAlphaComponent(0.95), gold.withAlphaComponent(0.12), gold, 1.3)
        case .hit: return (gold, gold.withAlphaComponent(0.16), gold, 1.8)
        case .dim: return (base.withAlphaComponent(0.28), NSColor(white: 1, alpha: 0.45), nil, 1)
        case .norm: return (base, lc != nil ? lc!.withAlphaComponent(0.14) : card, lc, lc != nil ? 1.6 : 1)
        }
    }

    private func nodeRect(_ p: CGPoint, hub: Bool) -> NSRect {
        let k = min(max((zoom - 0.5) / 0.3, 0), 1)
        let s = min(max(zoom, 0.85), 1.2)
        let mk: CGFloat = hub ? 22 : 14
        let w = mk + ((hub ? 176 : 138) * s - mk) * k
        let h = mk + ((hub ? 58 : 46) * s - mk) * k
        let c = viewPoint(p)
        return NSRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
    }

    private func seg(_ a: CGPoint, _ b: CGPoint, _ color: NSColor, _ width: CGFloat,
                     glow: NSColor? = nil, dash: [CGFloat]? = nil) {
        let p = NSBezierPath()
        p.move(to: a)
        p.line(to: b)
        if let glow {
            glow.withAlphaComponent(0.14).setStroke()
            p.lineWidth = width + 5
            p.stroke()
        }
        color.setStroke()
        p.lineWidth = width
        if let dash { p.setLineDash(dash, count: dash.count, phase: 0) }
        p.stroke()
    }

    private func drawGrid() {
        var step: CGFloat = 40
        while step * zoom < 22 { step *= 5 }
        let px = step * zoom
        let path = NSBezierPath()
        let sx0 = bounds.midX + pan.x * zoom, sy0 = bounds.midY + pan.y * zoom
        var x = sx0 + ceil((bounds.minX - sx0) / px) * px
        while x < bounds.maxX { path.move(to: CGPoint(x: x, y: bounds.minY)); path.line(to: CGPoint(x: x, y: bounds.maxY)); x += px }
        var y = sy0 + ceil((bounds.minY - sy0) / px) * px
        while y < bounds.maxY { path.move(to: CGPoint(x: bounds.minX, y: y)); path.line(to: CGPoint(x: bounds.maxX, y: y)); y += px }
        MPK.text3.withAlphaComponent(0.16).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private func hull(_ pts: [NSPoint]) -> [NSPoint] {
        guard pts.count >= 3 else { return [] }
        let s = pts.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        func cross(_ o: NSPoint, _ a: NSPoint, _ b: NSPoint) -> CGFloat {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lo: [NSPoint] = []
        for p in s {
            while lo.count >= 2, cross(lo[lo.count - 2], lo[lo.count - 1], p) <= 0 { lo.removeLast() }
            lo.append(p)
        }
        var up: [NSPoint] = []
        for p in s.reversed() {
            while up.count >= 2, cross(up[up.count - 2], up[up.count - 1], p) <= 0 { up.removeLast() }
            up.append(p)
        }
        lo.removeLast(); up.removeLast()
        return lo + up
    }

    private func drawHulls() {
        guard clusterMode != "none" else { return }
        var groups: [(name: String, ids: [Int], color: NSColor)] = []
        if clusterMode == "folder" {
            var bag: [String: [Int]] = [:]
            for (i, n) in notes.enumerated() { bag[n.folder, default: []].append(i) }
            groups = bag.map { (name: "\($0.key) · \($0.value.count)", ids: $0.value, color: EHT.green) }
        } else {
            groups = MPCustomerIndex.shared.customers.map {
                (name: "\($0.key) · \($0.line)", ids: [$0.hub] + $0.strong, color: EHT.lineColor($0.line))
            }
        }
        for g in groups {
            guard g.ids.count >= 3 else { continue }
            let pts = g.ids.filter { $0 < notes.count }.map { viewPoint(notes[$0].pos) }
            let h = hull(pts)
            guard h.count >= 3 else { continue }
            let path = NSBezierPath()
            path.move(to: h[0])
            for p in h.dropFirst() { path.line(to: p) }
            path.close()
            g.color.withAlphaComponent(0.07).setFill()
            path.fill()
            g.color.withAlphaComponent(0.55).setStroke()
            path.setLineDash([6, 5], count: 2, phase: 0)
            path.lineWidth = 1
            path.stroke()
            let top = h.min(by: { $0.y < $1.y })!
            EHDraw.line(g.name, EHT.mono(11, .bold), g.color.withAlphaComponent(0.9), x: top.x - 6, y: top.y - 18)
        }
    }

    private func drawEdges() {
        let ns = notes
        let sel = selected
        for i in 0..<ns.count {
            let a = viewPoint(ns[i].pos)
            for j in outIdx[i] where j < ns.count {
                var col = MPK.text3.withAlphaComponent(0.42), lw: CGFloat = 1
                var glow: NSColor?
                if sel != nil {
                    let di = hops[i] ?? 9, dj = hops[j] ?? 9
                    if (di == 0 && dj == 1) || (dj == 0 && di == 1) {
                        col = EHT.cyan.withAlphaComponent(0.95); lw = 1.6; glow = EHT.cyan
                    } else if (di == 1 && dj == 2) || (di == 2 && dj == 1) {
                        col = MPK.amber.withAlphaComponent(0.75); lw = 1.2
                    } else {
                        col = MPK.text3.withAlphaComponent(0.12)
                    }
                } else if !folderFilter.isEmpty {
                    col = (ns[i].folder == folderFilter && ns[j].folder == folderFilter)
                        ? EHT.green.withAlphaComponent(0.6) : MPK.text3.withAlphaComponent(0.12)
                }
                seg(a, viewPoint(ns[j].pos), col, lw, glow: glow)
            }
        }
        guard MPCustomerIndex.shared.isBuilt else { return }
        for c in MPCustomerIndex.shared.customers where c.hub < ns.count {
            let lc = EHT.lineColor(c.line)
            let h = viewPoint(ns[c.hub].pos)
            var a: CGFloat = 0.55
            if let sel {
                if sel == c.hub { a = 0.95 }
                else if c.strong.contains(sel) || c.mentions.contains(sel) { a = 0.5 }
                else { a = hops[c.hub] != nil ? 0.28 : 0.05 }
            }
            for m in c.strong where m < ns.count {
                seg(h, viewPoint(ns[m].pos), lc.withAlphaComponent(a), 1.2, dash: [5, 4])
            }
            for m in c.mentions where m < ns.count {
                seg(h, viewPoint(ns[m].pos), lc.withAlphaComponent(a * 0.45), 1, dash: [5, 4])
            }
        }
    }

    /// 卡片占位优先级：数字小的先占（选中 > 命中 > 1 跳枢纽 > 1 跳 > 普通枢纽 > 2 跳 > 普通；变暗的不占）
    private func cardPriority(_ i: Int) -> Int {
        switch state(i) {
        case .sel: return 0
        case .hit: return 1
        case .h1: return isHub(i) ? 2 : 3
        case .h2: return isHub(i) ? 4 : 5
        case .norm: return isHub(i) ? 3 : 6
        case .dim: return 9
        }
    }

    private func drawNodes() {
        let ns = notes
        let k = min(max((zoom - 0.5) / 0.3, 0), 1)
        let s = min(max(zoom, 0.85), 1.2)
        boxes.removeAll(keepingCapacity: true)

        // 第一步：每个节点想占的卡片框
        var want: [Int: NSRect] = [:]
        want.reserveCapacity(ns.count)
        for i in 0..<ns.count { want[i] = nodeRect(ns[i].pos, hub: isHub(i)) }

        // 第二步：按优先级排队占位，和已占的卡片相交就退化成小方块
        // （豆包（办公模式）· 2026-12-09：聚焦客户时卡片互相压住看不清，加避让）
        var cards: Set<Int> = []
        var taken: [NSRect] = []
        if k > 0.55 {
            let order = (0..<ns.count).sorted { a, b in
                let pa = cardPriority(a), pb = cardPriority(b)
                return pa == pb ? a < b : pa < pb
            }
            for i in order {
                guard let r = want[i], cardPriority(i) < 9 else { continue }
                if r.maxX < -60 || r.minX > bounds.maxX + 60 || r.maxY < -40 || r.minY > bounds.maxY + 40 { continue }
                let m = r.insetBy(dx: -4, dy: -4)
                if taken.contains(where: { $0.intersects(m) }) { continue }
                taken.append(r)
                cards.insert(i)
            }
        }

        // 小方块下面的标题：先放下面，下面撞了就放上面，都撞就放弃（选中的必画）
        var labelRects = taken
        func placeLabel(_ text: String, _ font: NSFont, _ color: NSColor, node r: NSRect, gap: CGFloat, force: Bool) {
            let tw = EHDraw.size(text, font).width
            let below = NSRect(x: r.midX - tw / 2, y: r.maxY + gap, width: tw, height: 14)
            let above = NSRect(x: r.midX - tw / 2, y: r.minY - 16, width: tw, height: 14)
            for lr in [below, above] {
                if force || !labelRects.contains(where: { $0.intersects(lr) }) {
                    EHDraw.line(text, font, color, x: lr.minX, y: lr.minY)
                    labelRects.append(lr)
                    return
                }
            }
        }

        let sq = 14 * s
        for pass in 0..<2 {
            var ids = (0..<ns.count).filter { (pass == 1) == isHub($0) }
            ids.sort { (cards.contains($0) ? 1 : 0) < (cards.contains($1) ? 1 : 0) }   // 小方块先画，卡片压在上面
            for i in ids {
                let c = customer(i)
                let hub = c != nil
                let st = state(i)
                let col = colors(i, st)
                var r = want[i]!
                let isCard = cards.contains(i)
                if !isCard {
                    let side = hub ? sq * 1.25 : sq
                    r = NSRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side)
                }
                boxes[i] = r
                if r.maxX < -60 || r.minX > bounds.maxX + 60 || r.maxY < -40 || r.minY > bounds.maxY + 40 { continue }
                let radius = isCard ? 3 + (8 - 3) * k : 2.5
                if let g = col.glow, k > 0.3 {
                    EHDraw.rrect(r.insetBy(dx: -1.5, dy: -1.5), radius: radius + 1.5,
                                 stroke: g.withAlphaComponent(st == .sel ? 0.26 : 0.13), lineWidth: 5)
                }
                EHDraw.rrect(r, radius: radius, fill: col.fill, stroke: col.stroke, lineWidth: col.lw)

                if let c, st != .dim {
                    let ph = (pulse * 0.6 + CGFloat(i) * 0.13).truncatingRemainder(dividingBy: 1)
                    EHDraw.ring(NSPoint(x: r.midX, y: r.midY), max(r.width, r.height) * 0.62 + ph * 14,
                                (c.todos.isEmpty ? EHT.lineColor(c.line) : EHT.amber).withAlphaComponent((1 - ph) * 0.55), 1.3)
                }

                if isCard {
                    let ta = min(max((k - 0.55) / 0.35, 0), 1)
                    let tf = EHT.mono(10 * s, .medium)
                    let tt = EHDraw.fit(c != nil ? "客户枢纽 · \(c!.line)" : ns[i].folder, tf, r.width - 16)
                    let tc = (c != nil ? EHT.lineColor(c!.line) : MPK.text2).withAlphaComponent(ta)
                    EHDraw.line(tt, tf, tc, x: r.midX - EHDraw.size(tt, tf).width / 2, y: r.minY + 7 * s)
                    let nf = EHT.mono(12 * s, .bold)
                    let nt = EHDraw.fit(ns[i].title, nf, r.width - 16)
                    EHDraw.line(nt, nf, MPK.text.withAlphaComponent(ta), x: r.midX - EHDraw.size(nt, nf).width / 2, y: r.minY + 25 * s)
                    if let c, !c.todos.isEmpty, st != .dim {
                        let bs = "待办 \(c.todos.count)", bf = EHT.mono(9.5 * s, .bold)
                        let bw = EHDraw.size(bs, bf).width + 10 * s
                        EHDraw.badge(bs, x: r.maxX - bw - 6 * s, y: r.maxY - 17 * s, color: EHT.amber, font: bf)
                    }
                } else if st == .sel || st == .h1 || st == .hit || (hub && st != .dim) {
                    let f = EHT.mono(11, hub ? .bold : .regular)
                    let t = EHDraw.fit(ns[i].title, f, 170)
                    let col2: NSColor = st == .sel ? MPK.text : (hub ? EHT.lineColor(c!.line) : MPK.text2)
                    placeLabel(t, f, col2, node: r, gap: hub ? 5 : 2, force: st == .sel)
                }
            }
        }
    }

    // MARK: 小地图

    private var miniOn: Bool { bounds.width >= 520 && bounds.height >= 320 }
    private func miniRect() -> NSRect { NSRect(x: bounds.maxX - 202, y: bounds.maxY - 132, width: 190, height: 120) }
    private var miniScale: CGFloat {
        let r = miniRect()
        return min((r.width - 12) / worldBox.width, (r.height - 12) / worldBox.height)
    }
    private func miniPoint(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        let r = miniRect(), sc = miniScale
        let ox = r.minX + (r.width - worldBox.width * sc) / 2, oy = r.minY + (r.height - worldBox.height * sc) / 2
        return NSPoint(x: ox + (x - worldBox.minX) * sc, y: oy + (y - worldBox.minY) * sc)
    }
    private func inMini(_ p: NSPoint) -> Bool { miniOn && miniRect().contains(p) }
    private func miniJump(_ p: NSPoint) {
        let r = miniRect(), sc = miniScale
        let ox = r.minX + (r.width - worldBox.width * sc) / 2, oy = r.minY + (r.height - worldBox.height * sc) / 2
        pan = CGPoint(x: -((p.x - ox) / sc + worldBox.minX), y: -((p.y - oy) / sc + worldBox.minY))
        target = nil
        needsDisplay = true
    }

    private func drawMini() {
        guard miniOn else { return }
        let r = miniRect()
        let studio = MPDash.studio
        if studio {
            // 设计稿：不用投影，靠底色差和描边；节点画大一点，四个节点时也看得出是缩略图
            EHDraw.rrect(r, radius: 10, fill: MPDash.cardHi, stroke: MPDash.line2)
        } else {
            let sh = NSShadow()
            sh.shadowColor = NSColor(white: 0, alpha: 0.10)
            sh.shadowOffset = NSSize(width: 0, height: -4)
            sh.shadowBlurRadius = 12
            sh.set()
            EHDraw.rrect(r, radius: 12, fill: MPK.card, stroke: MPK.hair)
            NSShadow().set()
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: r.insetBy(dx: 1, dy: 1)).addClip()
        for (i, n) in notes.enumerated() {
            let p = miniPoint(n.pos.x, n.pos.y)
            let big: CGFloat = studio ? 1.5 : 1
            if let c = customer(i) {
                EHT.lineColor(c.line).setFill()
                NSBezierPath(rect: NSRect(x: p.x - 2 * big, y: p.y - 2 * big, width: 4 * big, height: 4 * big)).fill()
            } else {
                MPK.text3.setFill()
                NSBezierPath(rect: NSRect(x: p.x - 1 * big, y: p.y - 1 * big, width: 2 * big, height: 2 * big)).fill()
            }
        }
        let a = worldPoint(CGPoint(x: bounds.minX, y: bounds.minY))
        let b = worldPoint(CGPoint(x: bounds.maxX, y: bounds.maxY))
        let pa = miniPoint(a.x, a.y), pb = miniPoint(b.x, b.y)
        MPK.accent.setStroke()
        let v = NSBezierPath(rect: NSRect(x: pa.x, y: pa.y, width: pb.x - pa.x, height: pb.y - pa.y))
        v.lineWidth = 1
        v.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawLegend() {
        var x: CGFloat = 14
        let y = bounds.maxY - 24
        let f = EHT.mono(10.5)
        let names = ["客户枢纽", "同一客户项目", "双链", "选中后 1 跳", "2 跳"]
        let total = names.reduce(0) { $0 + 13 + EHDraw.size($1, f).width + 14 }
        // 玻璃底板：图例不再和节点方块叠在一起看不清
        EHDraw.rrect(NSRect(x: x - 8, y: y - 6, width: total + 6, height: 22),
                     radius: 11, fill: MPK.pill, stroke: MPK.hair, lineWidth: 1)
        func text(_ s: String) {
            EHDraw.line(s, f, EHT.text2, x: x + 13, y: y)
            x += 13 + EHDraw.size(s, f).width + 14
        }
        EHDraw.ring(NSPoint(x: x + 5, y: y + 7), 4.5, EHT.cyan, 1.5); text("客户枢纽")
        seg(CGPoint(x: x, y: y + 7), CGPoint(x: x + 12, y: y + 7), EHT.green, 1.5, dash: [4, 3]); text("同一客户项目")
        seg(CGPoint(x: x, y: y + 7), CGPoint(x: x + 12, y: y + 7), EHT.green.withAlphaComponent(0.6), 1); text("双链")
        EHDraw.rrect(NSRect(x: x, y: y + 2, width: 9, height: 9), radius: 2, stroke: EHT.cyan, lineWidth: 1.5); text("选中后 1 跳")
        EHDraw.rrect(NSRect(x: x, y: y + 2, width: 9, height: 9), radius: 2, stroke: MPK.amber, lineWidth: 1.5); text("2 跳")
    }

    override func draw(_ dirtyRect: NSRect) {
        // 液态玻璃：画布透明，直接透出玻璃底板
        guard !notes.isEmpty, outIdx.count == notes.count else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()   // 画布外一律不画：卡片和连线不得压到左栏 / 顶栏 / 右侧抽屉
        drawGrid()
        drawHulls()
        drawEdges()
        drawNodes()
        drawMini()
        drawLegend()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: 交互

    private func nodeAt(_ p: NSPoint) -> Int? {
        if boxes.isEmpty { return nil }
        for c in MPCustomerIndex.shared.customers {
            if let r = boxes[c.hub], r.contains(p) { return c.hub }
        }
        var best: (Int, CGFloat)?
        for (i, r) in boxes where r.contains(p) {
            let d = hypot(p.x - r.midX, p.y - r.midY)
            if best == nil || d < best!.1 { best = (i, d) }
        }
        return best?.0
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, let i = nodeAt(p) { onOpen?(i); return }
        target = nil
        if inMini(p) {
            drag = (start: p, pan: pan, moved: true, mini: true)
            miniJump(p)
            return
        }
        drag = (start: p, pan: pan, moved: false, mini: false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var d = drag else { return }
        let p = convert(event.locationInWindow, from: nil)
        if d.mini { miniJump(p); return }
        let dx = p.x - d.start.x, dy = p.y - d.start.y
        if abs(dx) + abs(dy) > 3 { d.moved = true }
        if d.moved {
            pan = CGPoint(x: d.pan.x + dx / zoom, y: d.pan.y + dy / zoom)
            needsDisplay = true
        }
        drag = d
    }

    override func mouseUp(with event: NSEvent) {
        guard let d = drag else { return }
        drag = nil
        if d.mini || d.moved { return }
        select(nodeAt(convert(event.locationInWindow, from: nil)))
    }

    override func mouseMoved(with event: NSEvent) {
        let i = nodeAt(convert(event.locationInWindow, from: nil))
        if i != hovered { hovered = i; needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    private func zoomBy(_ f: CGFloat, at p: NSPoint) {
        let before = worldPoint(p)
        zoom = min(max(zoom * f, 0.08), 3.2)
        let after = worldPoint(p)
        pan.x += after.x - before.x
        pan.y += after.y - before.y
        target = nil
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        let dy = event.scrollingDeltaY
        zoomBy(exp(-dy * (event.hasPreciseScrollingDeltas ? 0.005 : 0.15)),
               at: convert(event.locationInWindow, from: nil))
    }

    override func magnify(with event: NSEvent) {
        zoomBy(1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }
}
