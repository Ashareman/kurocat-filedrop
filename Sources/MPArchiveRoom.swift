//
//  MPArchiveRoom.swift
//  思维宫殿「归位」页 · 档案室
//
//  豆包（办公模式）· 2026-12-16 新增
//
//  图书馆档案室风格：墙面一排排书架，顶上一盏绿罩吊灯，正中一张阅览台；
//  台面上横向滑动呈现各个目录的档案盒，点中间的档案盒进去，
//  看到的是这个目录下每个子目录的卡片和它的信息（文件 / 子目录 / 归位记录 / 最近文件）。
//
//  原来的「目录星系」放射图换掉了；右边的「最近归位流水 + 判断链条统计」没动，
//  流水里的记录照样能拖到档案盒 / 子目录卡上改判。
//  皮肤：浅色玻璃 = 白天的档案室，深色玻璃 = 夜里亮着灯的档案室，DawnUI = 近黑 + 橙。
//  Windows 端：整个视图自绘、不依赖 macOS 专有机制；「在访达里打开」对应「在资源管理器中打开」。
//

import AppKit

// MARK: - 数据

/// 一个子目录的信息
struct MPArchiveSub {
    let name: String
    /// 流水里的归宿写法：类别显示名/子目录
    let label: String
    let url: URL
    var exists = false
    /// 本层文件数
    var files = 0
    /// 文件太多，只数到上限
    var truncated = false
    /// 本层子目录数
    var folders = 0
    var lastModified: Date?
    /// 本层最近改动的几个文件（新的在前）
    var recentFiles: [(name: String, date: Date)] = []
    /// 流水里归宿在这个子目录下的记录
    var filed = 0
    var auto = 0
    var manual = 0
    var lastFiled: Date?
    var recentRecords: [FDArchiveRecord] = []
}

/// 一个类别（顶层目录）
struct MPArchiveCategory {
    let name: String
    /// 真实目录名（和显示名可能不同：客户资料 → 客户项目）
    let dirName: String
    let url: URL
    var exists = false
    /// 直接放在这一层的文件数
    var filesHere = 0
    var lastModified: Date?
    var subs: [MPArchiveSub] = []
    var filed = 0
    var auto = 0
    var manual = 0
    var lastFiled: Date?
}

enum MPArchiveRoomModel {
    /// 单个目录最多数这么多项（客户项目底下有十几万个文件，不能全数）
    static let itemCap = 3000

    /// 流水里的归宿写法（类别显示名/子目录/…）→ 真实目录。
    /// 类别显示名和真实目录名可能不同（客户资料 → 客户项目），不能直接把显示名拼到桌面上。
    static func realURL(forLabel label: String) -> URL? {
        let parts = label.split(separator: "/").map(String.init)
        guard let base = FDLayout.dir(for: parts.first ?? "") else { return nil }
        var u = base
        for p in parts.dropFirst() { u = u.appendingPathComponent(p) }
        return u
    }

    /// 扫一遍各个类别和它们底下的子目录（只扫一层），再把流水按归宿归进去
    static func build(records: [FDArchiveRecord]) -> [MPArchiveCategory] {
        var byCat: [String: [FDArchiveRecord]] = [:]
        var bySub: [String: [FDArchiveRecord]] = [:]
        for r in records {
            let parts = r.to.split(separator: "/").map(String.init)
            guard let c = parts.first, !c.isEmpty else { continue }
            byCat[c, default: []].append(r)
            if parts.count >= 2 { bySub["\(c)/\(parts[1])", default: []].append(r) }
        }
        var out: [MPArchiveCategory] = []
        for c in FDLayout.categories {
            var cat = MPArchiveCategory(name: c.name, dirName: c.dir.lastPathComponent, url: c.dir)
            let top = list(c.dir)
            cat.exists = top.exists
            cat.filesHere = top.files.count
            cat.lastModified = top.last
            let t = tally((byCat[c.name] ?? []).sorted { $0.time > $1.time })
            cat.filed = t.n; cat.auto = t.auto; cat.manual = t.manual; cat.lastFiled = t.last
            for name in top.dirs {
                let u = c.dir.appendingPathComponent(name)
                var s = MPArchiveSub(name: name, label: "\(c.name)/\(name)", url: u)
                let l = list(u)
                s.exists = l.exists
                s.files = l.files.count
                s.truncated = l.truncated
                s.folders = l.dirs.count
                s.lastModified = l.last
                s.recentFiles = Array(l.files.prefix(8))
                let rs = (bySub[s.label] ?? []).sorted { $0.time > $1.time }
                let st = tally(rs)
                s.filed = st.n; s.auto = st.auto; s.manual = st.manual; s.lastFiled = st.last
                s.recentRecords = Array(rs.prefix(6))
                cat.subs.append(s)
            }
            out.append(cat)
        }
        return out
    }

    private static func tally(_ recs: [FDArchiveRecord]) -> (n: Int, auto: Int, manual: Int, last: Date?) {
        var auto = 0, manual = 0
        var last: Date?
        for r in recs {
            if r.source == "手动" || r.source == "纠正" { manual += 1 } else { auto += 1 }
            if last == nil || r.time > last! { last = r.time }
        }
        return (recs.count, auto, manual, last)
    }

    private static func list(_ url: URL)
        -> (exists: Bool, files: [(name: String, date: Date)], dirs: [String], last: Date?, truncated: Bool) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
              let items = try? fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]) else {
            return (false, [], [], nil, false)
        }
        var files: [(name: String, date: Date)] = []
        var dirs: [String] = []
        var last: Date?
        var truncated = false
        for (n, u) in items.enumerated() {
            if n >= itemCap { truncated = true; break }
            let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            let d = v?.contentModificationDate ?? Date.distantPast
            if v?.isDirectory == true {
                let name = u.lastPathComponent
                if !FD.skipDirs.contains(name) { dirs.append(name) }
            } else {
                files.append((u.lastPathComponent, d))
            }
            if last == nil || d > last! { last = d }
        }
        files.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        dirs.sort()
        return (true, files, dirs, last, truncated)
    }
}

// MARK: - 配色（三套皮肤各一间档案室）

struct MPArchivePalette {
    let wallTop, wallBottom: NSColor
    let shelf, shelfEdge, spineLabel: NSColor
    let spines: [NSColor]
    let cord, lampTop, lampBottom, lampRim: NSColor
    let glow: NSColor
    let tableTop, tableBottom, tableEdge, frontTop, frontBottom: NSColor
    let boxTop, boxBottom, boxFlap, boxEdge: NSColor
    let brassTop, brassBottom: NSColor
    let paper, paperEdge: NSColor
    /// 纸上的字
    let ink, ink2, ink3: NSColor
    /// 墙 / 桌上的字
    let roomText, roomText2, roomText3: NSColor
    let accent, auto, manual: NSColor
    let card, cardHi, cardEdge: NSColor
    let panel, panelEdge, detail: NSColor
    let shadow, ghost: NSColor
    /// 书架整体压暗：上浓下淡
    let shelfVeil: NSColor

    private static func c(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }

    static var active: MPArchivePalette {
        if MPDawn.on { return .dawn }
        return MPSkin.active.isDark ? .night : .day
    }

    /// 白天：橡木书架、牛皮纸档案盒
    static let day = MPArchivePalette(
        wallTop: c(0xef, 0xe4, 0xd0), wallBottom: c(0xe2, 0xd3, 0xb8),
        shelf: c(0xb9, 0x97, 0x6b), shelfEdge: c(0x8d, 0x6e, 0x47), spineLabel: c(0xf4, 0xea, 0xd6),
        spines: [c(0xc7, 0xa4, 0x6c), c(0xb8, 0x8a, 0x5b), c(0x93, 0xa1, 0x84), c(0xad, 0x7a, 0x62),
                 c(0x84, 0x96, 0xa8), c(0xd6, 0xc1, 0x9a), c(0x9c, 0x84, 0x68)],
        cord: c(0x6b, 0x5a, 0x45), lampTop: c(0x3b, 0x8a, 0x66), lampBottom: c(0x25, 0x6a, 0x4c),
        lampRim: c(0xb0, 0x8d, 0x3c),
        glow: c(0xff, 0xf3, 0xd6, 0.55),
        tableTop: c(0xc9, 0xa6, 0x79), tableBottom: c(0xad, 0x8a, 0x5d), tableEdge: c(0xe6, 0xcc, 0xa2),
        frontTop: c(0x8f, 0x6f, 0x49), frontBottom: c(0x7a, 0x5c, 0x3a),
        boxTop: c(0xe4, 0xc6, 0x8f), boxBottom: c(0xcf, 0xa9, 0x68), boxFlap: c(0xb9, 0x8f, 0x52),
        boxEdge: c(0x8f, 0x6d, 0x3a),
        brassTop: c(0xe6, 0xc8, 0x77), brassBottom: c(0xa8, 0x84, 0x2f),
        paper: c(0xfb, 0xf4, 0xe2), paperEdge: c(0xc9, 0xb4, 0x8a),
        ink: c(0x2b, 0x1d, 0x12), ink2: c(0x5e, 0x4a, 0x36), ink3: c(0x8c, 0x76, 0x5c),
        roomText: c(0x2b, 0x1d, 0x12), roomText2: c(0x5e, 0x4a, 0x36), roomText3: c(0x8c, 0x76, 0x5c),
        accent: c(0xb4, 0x53, 0x2a), auto: c(0x3f, 0x7d, 0x5a), manual: c(0xb4, 0x53, 0x2a),
        card: c(0xf7, 0xee, 0xd8), cardHi: c(0xff, 0xfa, 0xf0), cardEdge: c(0xcd, 0xb2, 0x7c),
        panel: c(0xfb, 0xf5, 0xe6), panelEdge: c(0xcd, 0xb2, 0x7c), detail: c(0xf3, 0xe8, 0xcf),
        shadow: NSColor(white: 0, alpha: 0.28), ghost: c(0x8c, 0x76, 0x5c),
        shelfVeil: c(0xef, 0xe4, 0xd0, 0.42))

    /// 夜里：胡桃木书架，吊灯下一圈暖光
    static let night = MPArchivePalette(
        wallTop: c(0x1b, 0x15, 0x11), wallBottom: c(0x2a, 0x20, 0x19),
        shelf: c(0x4a, 0x38, 0x2a), shelfEdge: c(0x6b, 0x51, 0x3a), spineLabel: c(0xc9, 0xb9, 0x98),
        spines: [c(0x8a, 0x6a, 0x43), c(0x6f, 0x52, 0x36), c(0x4f, 0x5e, 0x4a), c(0x6b, 0x46, 0x3a),
                 c(0x46, 0x56, 0x6a), c(0x9a, 0x85, 0x60), c(0x5c, 0x4a, 0x3a)],
        cord: c(0x0f, 0x0c, 0x0a), lampTop: c(0x2f, 0x7d, 0x5b), lampBottom: c(0x1f, 0x5a, 0x41),
        lampRim: c(0xb0, 0x8d, 0x3c),
        glow: c(0xff, 0xd9, 0xa0, 0.26),
        tableTop: c(0x5b, 0x44, 0x31), tableBottom: c(0x43, 0x31, 0x1f), tableEdge: c(0x7a, 0x5d, 0x42),
        frontTop: c(0x2e, 0x21, 0x17), frontBottom: c(0x22, 0x18, 0x10),
        boxTop: c(0xd6, 0xb3, 0x77), boxBottom: c(0xb8, 0x8f, 0x52), boxFlap: c(0x9c, 0x77, 0x40),
        boxEdge: c(0x6e, 0x52, 0x27),
        brassTop: c(0xdc, 0xb9, 0x61), brassBottom: c(0x8f, 0x6f, 0x2a),
        paper: c(0xf1, 0xe6, 0xcb), paperEdge: c(0xb8, 0x9f, 0x6c),
        ink: c(0x2b, 0x1d, 0x12), ink2: c(0x5e, 0x4a, 0x36), ink3: c(0x8c, 0x76, 0x5c),
        roomText: c(0xf3, 0xe9, 0xd2), roomText2: c(0xc9, 0xb9, 0x98), roomText3: c(0x9a, 0x8a, 0x6e),
        accent: c(0xe6, 0xa9, 0x4a), auto: c(0x6f, 0xbf, 0x8f), manual: c(0xe6, 0xa9, 0x4a),
        card: c(0xea, 0xd9, 0xb3), cardHi: c(0xf5, 0xe8, 0xc8), cardEdge: c(0xb8, 0x9f, 0x6c),
        panel: c(0xef, 0xe3, 0xc6), panelEdge: c(0xb8, 0x9f, 0x6c), detail: c(0xe4, 0xd5, 0xb0),
        shadow: NSColor(white: 0, alpha: 0.5), ghost: c(0x9a, 0x8a, 0x6e),
        shelfVeil: c(0x1b, 0x15, 0x11, 0.46))

    /// DawnUI · 仪器：近黑的档案室，唯一的强调色是橙
    static let dawn = MPArchivePalette(
        wallTop: c(0x0b, 0x0b, 0x0b), wallBottom: c(0x12, 0x12, 0x12),
        shelf: c(0x1c, 0x1c, 0x1c), shelfEdge: c(0x2e, 0x2e, 0x2e), spineLabel: c(0x8a, 0x8a, 0x8a),
        spines: [c(0x1f, 0x1f, 0x1f), c(0x26, 0x26, 0x26), c(0x2c, 0x2c, 0x2c), c(0x22, 0x22, 0x22),
                 c(0x30, 0x30, 0x30), c(0x1a, 0x1a, 0x1a)],
        cord: c(0x2a, 0x2a, 0x2a), lampTop: c(0x2a, 0x2a, 0x2a), lampBottom: c(0x1a, 0x1a, 0x1a),
        lampRim: c(0xfe, 0x4d, 0x00),
        glow: c(0xfe, 0x4d, 0x00, 0.10),
        tableTop: c(0x16, 0x16, 0x16), tableBottom: c(0x10, 0x10, 0x10), tableEdge: c(0x2e, 0x2e, 0x2e),
        frontTop: c(0x0e, 0x0e, 0x0e), frontBottom: c(0x0a, 0x0a, 0x0a),
        boxTop: c(0x2c, 0x2c, 0x2c), boxBottom: c(0x20, 0x20, 0x20), boxFlap: c(0x18, 0x18, 0x18),
        boxEdge: c(0x3c, 0x3c, 0x3c),
        brassTop: c(0xfe, 0x4d, 0x00), brassBottom: c(0xb8, 0x3a, 0x00),
        paper: c(0x1d, 0x1d, 0x1d), paperEdge: c(0x3a, 0x3a, 0x3a),
        ink: c(0xe8, 0xe8, 0xe8), ink2: c(0xb0, 0xb0, 0xb0), ink3: c(0x8a, 0x8a, 0x8a),
        roomText: c(0xe8, 0xe8, 0xe8), roomText2: c(0xb0, 0xb0, 0xb0), roomText3: c(0x8a, 0x8a, 0x8a),
        accent: c(0xfe, 0x4d, 0x00), auto: c(0x6f, 0xb6, 0xd9), manual: c(0xfe, 0x4d, 0x00),
        card: c(0x1d, 0x1d, 0x1d), cardHi: c(0x26, 0x26, 0x26), cardEdge: c(0x34, 0x34, 0x34),
        panel: c(0x14, 0x14, 0x14), panelEdge: c(0x2a, 0x2a, 0x2a), detail: c(0x18, 0x18, 0x18),
        shadow: NSColor(white: 0, alpha: 0.6), ghost: c(0x6e, 0x6e, 0x6e),
        shelfVeil: c(0x0b, 0x0b, 0x0b, 0.35))
}

enum MPArchiveFont {
    /// 档案室的标题字：宋体；DawnUI 皮肤下用系统字
    static func serif(_ size: CGFloat, _ bold: Bool = false) -> NSFont {
        if !MPDawn.on, let f = NSFont(name: "Songti SC", size: size) {
            return bold ? NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) : f
        }
        return NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
    }
}

// MARK: - 档案室

final class MPArchiveRoomView: NSView {

    enum Hit: Equatable {
        case none
        case box(Int)       // 档案盒（顶层目录）
        case dot(Int)       // 页码点
        case back           // 返回
        case crumb          // 面包屑（把记录拖到这里 = 改判到这个大类）
        case card(Int)      // 子目录卡
        case reveal         // 在访达里打开
        case create         // 建这个目录
    }

    // 回调
    /// 把一条记录改判到这个归宿（流水写法：类别名 或 类别名/子目录）
    var onDrop: ((String, String) -> Void)?
    /// 在访达里打开
    var onReveal: ((URL) -> Void)?
    /// 建一个还不存在的类别目录
    var onCreate: ((String) -> Void)?

    private(set) var cats: [MPArchiveCategory] = []
    /// 舞台现在停在第几个目录（连续值，动画途中是小数）
    private(set) var pos: CGFloat = 0
    private(set) var target: CGFloat = 0
    /// 0 = 舞台（目录滑动）· 1 = 进到目录里
    private(set) var enterT: CGFloat = 0
    private var enterGoal: CGFloat = 0
    private(set) var enterIndex: Int = -1
    private(set) var selectedSub: Int = -1
    private(set) var scrollY: CGFloat = 0
    private var hovered: Hit = .none
    private var dropHit: Hit = .none
    private var timer: Timer?
    private var generation = 0
    private var loading = false
    private var downPoint: NSPoint = .zero
    private var downPos: CGFloat = 0
    private var dragging = false
    private var wheelAccum: CGFloat = 0

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    deinit { timer?.invalidate() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopAnimating() }
    }

    // MARK: 状态

    var level: Int { enterT > 0.5 ? 1 : 0 }

    var currentCategory: MPArchiveCategory? {
        let i = enterT > 0.5 ? enterIndex : Int(round(pos))
        return (i >= 0 && i < cats.count) ? cats[i] : nil
    }

    var currentSub: MPArchiveSub? {
        guard enterIndex >= 0, enterIndex < cats.count else { return nil }
        let subs = cats[enterIndex].subs
        return (selectedSub >= 0 && selectedSub < subs.count) ? subs[selectedSub] : nil
    }

    var cardCount: Int {
        (enterIndex >= 0 && enterIndex < cats.count) ? cats[enterIndex].subs.count : 0
    }

    // MARK: 数据

    /// 后台扫盘，主线程换数据（只读，不动任何文件）
    func reload(records: [FDArchiveRecord]) {
        generation += 1
        let gen = generation
        loading = cats.isEmpty
        needsDisplay = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let built = MPArchiveRoomModel.build(records: records)
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                self.apply(built)
            }
        }
    }

    /// 直接换数据（自检用）
    func apply(_ c: [MPArchiveCategory]) {
        cats = c
        loading = false
        let maxIdx = max(c.count - 1, 0)
        if enterIndex >= c.count {
            enterIndex = -1; enterGoal = 0; enterT = 0; selectedSub = -1; scrollY = 0
        }
        if Int(round(target)) > maxIdx { target = CGFloat(maxIdx) }
        if pos > target { pos = target }
        if selectedSub >= cardCount { selectedSub = -1 }
        scrollY = min(scrollY, maxScroll())
        needsDisplay = true
    }

    // MARK: 几何（纯函数，自检直接核对）

    private var spacing: CGFloat { min(236, max(150, bounds.width * 0.30)) }
    private var boxW: CGFloat { min(214, max(150, bounds.width * 0.34)) }
    private var boxH: CGFloat { min(270, max(170, bounds.height * 0.36)) }
    private var baseY: CGFloat { bounds.height * 0.80 }
    private var tableBackY: CGFloat { bounds.height * 0.60 }
    private var tableFrontY: CGFloat { bounds.height * 0.88 }
    private var dotsY: CGFloat { baseY + 22 }
    private let cardH: CGFloat = 92
    private let cardGap: CGFloat = 10

    /// 第 i 个档案盒在舞台上的位置（随 pos 滑动；越靠边越小、越往后）
    func boxRect(_ i: Int) -> NSRect {
        let d = CGFloat(i) - pos
        let s = 1 / (1 + 0.5 * abs(d))
        let w = boxW * s, h = boxH * s
        let lift: CGFloat = (hovered == .box(i) || dropHit == .box(i)) ? 6 * s : 0
        return NSRect(x: bounds.midX + d * spacing - w / 2,
                      y: baseY - min(abs(d), 2.2) * 20 - h - lift,
                      width: w, height: h)
    }

    func dotRect(_ i: Int) -> NSRect {
        let n = CGFloat(cats.count)
        return NSRect(x: bounds.midX + (CGFloat(i) - (n - 1) / 2) * 18 - 8, y: dotsY - 8, width: 16, height: 16)
    }

    func panelRect() -> NSRect {
        NSRect(x: 18, y: 22, width: max(bounds.width - 36, 200), height: max(bounds.height - 44, 200))
    }

    private var detailW: CGFloat { panelRect().width >= 620 ? 262 : 0 }

    func backRect() -> NSRect {
        NSRect(x: panelRect().minX + 14, y: panelRect().minY + 13, width: 84, height: 30)
    }

    /// 面包屑那条（不含返回按钮）
    func crumbRect() -> NSRect {
        let p = panelRect()
        let x = backRect().maxX + 6
        return NSRect(x: x, y: p.minY, width: p.width - (x - p.minX) - 14, height: 56)
    }

    private func gridRect() -> NSRect {
        let p = panelRect()
        return NSRect(x: p.minX + 14, y: p.minY + 66,
                      width: max(p.width - 28 - (detailW > 0 ? detailW + 12 : 0), 100),
                      height: max(p.height - 80, 60))
    }

    private func detailRect() -> NSRect? {
        guard detailW > 0 else { return nil }
        let p = panelRect()
        return NSRect(x: p.maxX - 14 - detailW, y: p.minY + 66, width: detailW, height: max(p.height - 80, 60))
    }

    private var columns: Int { max(1, Int((gridRect().width + cardGap) / (150 + cardGap))) }

    private var cardW: CGFloat {
        (gridRect().width - cardGap * CGFloat(columns - 1)) / CGFloat(columns)
    }

    func cardRect(_ k: Int) -> NSRect {
        let g = gridRect()
        let col = k % columns, row = k / columns
        return NSRect(x: g.minX + CGFloat(col) * (cardW + cardGap),
                      y: g.minY + CGFloat(row) * (cardH + cardGap) - scrollY,
                      width: cardW, height: cardH)
    }

    private func maxScroll() -> CGFloat {
        let rows = Int(ceil(Double(cardCount) / Double(columns)))
        let content = CGFloat(rows) * (cardH + cardGap) - cardGap
        return max(0, content - gridRect().height)
    }

    func revealRect() -> NSRect? {
        guard let d = detailRect(), currentSub != nil else { return nil }
        return NSRect(x: d.minX + 14, y: d.maxY - 42, width: 118, height: 28)
    }

    func createRect() -> NSRect? {
        guard level == 1, enterIndex >= 0, enterIndex < cats.count, !cats[enterIndex].exists else { return nil }
        let g = gridRect()
        return NSRect(x: g.midX - 74, y: g.minY + 84, width: 148, height: 32)
    }

    func hit(at p: NSPoint) -> Hit {
        if level == 1 {
            if backRect().contains(p) { return .back }
            if let r = revealRect(), r.contains(p) { return .reveal }
            if let r = createRect(), r.contains(p) { return .create }
            let g = gridRect()
            if g.contains(p) {
                for k in 0..<cardCount where cardRect(k).contains(p) { return .card(k) }
            }
            if crumbRect().contains(p) { return .crumb }
            return .none
        }
        // 舞台：近处的盒子盖住远处的
        let order = cats.indices.sorted { abs(CGFloat($0) - pos) < abs(CGFloat($1) - pos) }
        for i in order where boxRect(i).contains(p) { return .box(i) }
        for i in cats.indices where dotRect(i).contains(p) { return .dot(i) }
        return .none
    }

    /// 拖一条记录过来：落在哪个归宿上（流水写法）；落不到任何东西上返回 nil
    func dropLabel(at p: NSPoint) -> String? {
        switch hit(at: p) {
        case .box(let i), .dot(let i): return cats[i].name
        case .card(let k): return cats[enterIndex].subs[k].label
        case .crumb: return cats[enterIndex].name
        default: return nil
        }
    }

    // MARK: 动作

    func slide(to index: Int) {
        guard !cats.isEmpty else { return }
        target = CGFloat(min(max(index, 0), cats.count - 1))
        if MPDawn.reduceMotion { settle() } else { startAnimating() }
        needsDisplay = true
    }

    func step(_ delta: Int) { slide(to: Int(round(target)) + delta) }

    func enter(_ index: Int) {
        guard index >= 0, index < cats.count else { return }
        enterIndex = index
        selectedSub = -1
        scrollY = 0
        enterGoal = 1
        target = CGFloat(index)
        pos = CGFloat(index)
        if MPDawn.reduceMotion { settle() } else { startAnimating() }
        needsDisplay = true
    }

    func back() {
        guard enterIndex >= 0 else { return }
        enterGoal = 0
        if MPDawn.reduceMotion { settle() } else { startAnimating() }
        needsDisplay = true
    }

    /// 动画直接落位（自检 / 减少动态效果）
    func settle() {
        stopAnimating()
        pos = target
        enterT = enterGoal
        if enterT == 0 { enterIndex = -1; selectedSub = -1; scrollY = 0 }
        needsDisplay = true
    }

    func click(at p: NSPoint, double: Bool = false) {
        switch hit(at: p) {
        case .box(let i):
            if abs(CGFloat(i) - pos) < 0.5 { enter(i) } else { slide(to: i) }
        case .dot(let i):
            slide(to: i)
        case .back:
            back()
        case .card(let k):
            if double { onReveal?(cats[enterIndex].subs[k].url) }
            else { selectedSub = k; needsDisplay = true }
        case .reveal:
            if let s = currentSub { onReveal?(s.url) }
        case .create:
            if let c = currentCategory { onCreate?(c.name) }
        case .crumb, .none:
            break
        }
    }

    func beginDrag(at p: NSPoint) {
        downPoint = p
        downPos = pos
        dragging = false
    }

    func drag(to p: NSPoint) {
        guard level == 0 else { return }
        let dx = p.x - downPoint.x
        if !dragging, abs(dx) > 4 { dragging = true; stopAnimating() }
        guard dragging else { return }
        let maxIdx = CGFloat(max(cats.count - 1, 0))
        var np = downPos - dx / spacing
        if np < 0 { np = max(np * 0.35, -0.4) }
        if np > maxIdx { np = maxIdx + min((np - maxIdx) * 0.35, 0.4) }
        pos = np
        target = np
        needsDisplay = true
    }

    func endDrag(at p: NSPoint) {
        guard dragging else { click(at: p); return }
        dragging = false
        slide(to: Int(round(pos)))
    }

    func scroll(dx: CGFloat, dy: CGFloat, precise: Bool) {
        if level == 1 {
            let d = precise ? dy : dy * 12
            scrollY = min(max(scrollY - d, 0), maxScroll())
            needsDisplay = true
            return
        }
        let d = abs(dx) > abs(dy) ? dx : dy
        guard d != 0 else { return }
        if precise {
            wheelAccum += d
            if abs(wheelAccum) >= 60 {
                step(wheelAccum > 0 ? -1 : 1)
                wheelAccum = 0
            }
        } else {
            step(d > 0 ? -1 : 1)
        }
    }

    /// 方向键 / 回车 / 空格 / 退格
    func key(code: UInt16) {
        switch code {
        case 123:                                  // ←
            if level == 1 { back() } else { step(-1) }
        case 124:                                  // →
            if level == 0 { step(1) }
        case 36, 76, 49:                           // 回车 / 小键盘回车 / 空格
            if level == 0 { enter(Int(round(pos))) }
        case 51, 117:                              // 退格 / 删除
            if level == 1 { back() }
        default:
            break
        }
    }

    // MARK: 动画

    private func startAnimating() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopAnimating() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let k: CGFloat = 0.22
        if pos != target {
            pos += (target - pos) * k
            if abs(target - pos) < 0.004 { pos = target }
        }
        if enterT != enterGoal {
            enterT += (enterGoal - enterT) * k
            if abs(enterGoal - enterT) < 0.004 { enterT = enterGoal }
        }
        if enterT == 0, enterGoal == 0 { enterIndex = -1; selectedSub = -1; scrollY = 0 }
        needsDisplay = true
        if pos == target, enterT == enterGoal { stopAnimating() }
    }

    // MARK: 绘制

    override func draw(_ dirtyRect: NSRect) {
        drawAll()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        beginDrag(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        drag(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        endDrag(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let h = hit(at: convert(event.locationInWindow, from: nil))
        if h != hovered {
            hovered = h
            needsDisplay = true
            if case .none = h { NSCursor.arrow.set() } else { NSCursor.pointingHand.set() }
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hovered != .none { hovered = .none; needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        scroll(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 124, 36, 76, 49, 51, 117:
            key(code: event.keyCode)
        default:
            super.keyDown(with: event)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }

    private func updateDrop(_ sender: NSDraggingInfo) -> NSDragOperation {
        let h = hit(at: convert(sender.draggingLocation, from: nil))
        let ok: Bool
        switch h {
        case .box, .dot, .card, .crumb: ok = true
        default: ok = false
        }
        let nh: Hit = ok ? h : .none
        if nh != dropHit { dropHit = nh; needsDisplay = true }
        return ok ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if dropHit != .none { dropHit = .none; needsDisplay = true }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dropHit = .none; needsDisplay = true }
        guard let label = dropLabel(at: convert(sender.draggingLocation, from: nil)),
              let s = sender.draggingPasteboard.string(forType: .string), !s.isEmpty else { return false }
        onDrop?(s, label)
        return true
    }
}

// MARK: - 绘制

private extension MPArchiveRoomView {

    func rnd(_ a: Int, _ b: Int) -> Int {
        var h = (a &* 73856093) ^ (b &* 19349663)
        h = (h ^ (h >> 13)) &* 1274126177
        return abs(h ^ (h >> 16))
    }

    /// 从上到下的竖向渐变（视图是 flipped 的，minY 在上面）。
    /// NSGradient.draw(from:to:) 会铺满整个裁剪区而不是只画两个点之间，所以必须先裁到 rect。
    func vgrad(_ rect: NSRect, _ top: NSColor, _ bottom: NSColor) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        NSGradient(starting: top, ending: bottom)?
            .draw(from: NSPoint(x: rect.midX, y: rect.minY), to: NSPoint(x: rect.midX, y: rect.maxY))
        NSGraphicsContext.restoreGraphicsState()
    }

    @discardableResult
    func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ font: NSFont, _ color: NSColor) -> CGFloat {
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
        a.draw(at: NSPoint(x: x, y: y))
        return a.size().width
    }

    func textWidth(_ s: String, _ font: NSFont) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: font]).size().width
    }

    /// 放进一个框里：超长截断（默认截尾巴），可居中 / 右对齐
    func fit(_ s: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor,
             align: NSTextAlignment = .left, mode: NSLineBreakMode = .byTruncatingTail) {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = mode
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
            .draw(in: rect)
    }

    func fillRounded(_ rect: NSRect, _ radius: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    func strokeRounded(_ rect: NSRect, _ radius: CGFloat, _ color: NSColor, _ width: CGFloat = 1) {
        color.setStroke()
        let p = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        p.lineWidth = width
        p.stroke()
    }

    static let md: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f
    }()

    func md(_ d: Date?) -> String {
        guard let d else { return "" }
        return MPArchiveRoomView.md.string(from: d)
    }

    func drawAll() {
        let pal = MPArchivePalette.active
        let clip = NSBezierPath(roundedRect: bounds, xRadius: 18, yRadius: 18)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        drawRoom(pal)
        let a = 1 - enterT
        if a > 0.01 {
            if cats.isEmpty {
                let msg = loading ? "正在清点档案室…" : "没有可归档的目录"
                fit(msg, NSRect(x: 0, y: bounds.height * 0.45, width: bounds.width, height: 24),
                    MPArchiveFont.serif(16), pal.roomText2, align: .center)
            } else {
                drawCarousel(pal, alpha: a)
            }
        }
        if enterT > 0.01, enterIndex >= 0, enterIndex < cats.count {
            drawPanel(pal, alpha: enterT)
        }
        NSGraphicsContext.restoreGraphicsState()
        pal.panelEdge.withAlphaComponent(0.55).setStroke()
        clip.lineWidth = 1
        clip.stroke()
    }

    // 墙、书架、吊灯、阅览台
    func drawRoom(_ pal: MPArchivePalette) {
        let w = bounds.width, h = bounds.height
        vgrad(bounds, pal.wallTop, pal.wallBottom)

        // 书架：三排书脊
        let top = h * 0.045, bottom = tableBackY - 6
        let rows = 3
        let rowH = (bottom - top) / CGFloat(rows)
        for r in 0..<rows {
            let boardY = top + rowH * CGFloat(r + 1) - 9
            var x: CGFloat = -CGFloat(rnd(r, 7) % 14)
            var k = 0
            while x < w + 4 {
                let sw = CGFloat(15 + rnd(r, k) % 19)
                let sh = rowH * (0.56 + CGFloat(rnd(r, k + 1000) % 24) / 100)
                let col = pal.spines[rnd(r, k + 2000) % pal.spines.count]
                let sr = NSRect(x: x, y: boardY - sh, width: sw - 2, height: sh)
                col.setFill()
                NSBezierPath(roundedRect: sr, xRadius: 2, yRadius: 2).fill()
                if rnd(r, k + 3000) % 3 != 0 {
                    pal.spineLabel.withAlphaComponent(0.5).setFill()
                    NSRect(x: sr.minX + 3, y: sr.minY + sh * 0.58, width: sw - 8, height: sh * 0.15).fill()
                }
                x += sw
                k += 1
            }
            pal.shelf.setFill()
            NSRect(x: 0, y: boardY, width: w, height: 9).fill()
            pal.shelfEdge.setFill()
            NSRect(x: 0, y: boardY, width: w, height: 1.5).fill()
            NSColor(white: 0, alpha: 0.20).setFill()
            NSRect(x: 0, y: boardY + 9, width: w, height: 5).fill()
        }
        // 书架整体压暗，退到后面
        NSGradient(starting: pal.shelfVeil, ending: pal.shelfVeil.withAlphaComponent(0.25))?
            .draw(from: NSPoint(x: w / 2, y: top), to: NSPoint(x: w / 2, y: bottom))

        // 吊灯
        let cx = w / 2
        let shadeY = h * 0.075, shadeH: CGFloat = 30
        pal.cord.setStroke()
        let cord = NSBezierPath()
        cord.move(to: NSPoint(x: cx, y: 0))
        cord.line(to: NSPoint(x: cx, y: shadeY - 6))
        cord.lineWidth = 1.5
        cord.stroke()
        fillRounded(NSRect(x: cx - 9, y: shadeY - 8, width: 18, height: 10), 3, pal.lampRim)
        let shade = NSBezierPath()
        shade.move(to: NSPoint(x: cx - 30, y: shadeY))
        shade.line(to: NSPoint(x: cx + 30, y: shadeY))
        shade.curve(to: NSPoint(x: cx + 84, y: shadeY + shadeH),
                    controlPoint1: NSPoint(x: cx + 54, y: shadeY),
                    controlPoint2: NSPoint(x: cx + 80, y: shadeY + shadeH * 0.45))
        shade.line(to: NSPoint(x: cx - 84, y: shadeY + shadeH))
        shade.curve(to: NSPoint(x: cx - 30, y: shadeY),
                    controlPoint1: NSPoint(x: cx - 80, y: shadeY + shadeH * 0.45),
                    controlPoint2: NSPoint(x: cx - 54, y: shadeY))
        shade.close()
        NSGraphicsContext.saveGraphicsState()
        shade.addClip()
        vgrad(shade.bounds, pal.lampTop, pal.lampBottom)
        NSColor(white: 1, alpha: 0.22).setFill()
        NSRect(x: cx - 30, y: shadeY + 3, width: 60, height: 3).fill()
        NSGraphicsContext.restoreGraphicsState()
        pal.lampRim.setStroke()
        let rim = NSBezierPath()
        rim.move(to: NSPoint(x: cx - 84, y: shadeY + shadeH))
        rim.line(to: NSPoint(x: cx + 84, y: shadeY + shadeH))
        rim.lineWidth = 2
        rim.stroke()

        // 光锥
        let spread = min(w * 0.36, 320)
        let cone = NSBezierPath()
        cone.move(to: NSPoint(x: cx - 76, y: shadeY + shadeH))
        cone.line(to: NSPoint(x: cx + 76, y: shadeY + shadeH))
        cone.line(to: NSPoint(x: cx + spread, y: baseY + 26))
        cone.line(to: NSPoint(x: cx - spread, y: baseY + 26))
        cone.close()
        NSGraphicsContext.saveGraphicsState()
        cone.addClip()
        NSGradient(starting: pal.glow, ending: pal.glow.withAlphaComponent(0))?
            .draw(from: NSPoint(x: cx, y: shadeY + shadeH), to: NSPoint(x: cx, y: baseY + 26))
        NSGraphicsContext.restoreGraphicsState()

        // 阅览台
        let table = NSRect(x: 0, y: tableBackY, width: w, height: tableFrontY - tableBackY)
        vgrad(table, pal.tableTop, pal.tableBottom)
        for i in 0..<5 {
            let y = tableBackY + table.height * CGFloat(i + 1) / 6
            NSColor(white: 0, alpha: 0.05).setFill()
            NSRect(x: 0, y: y, width: w, height: 1).fill()
        }
        pal.tableEdge.setFill()
        NSRect(x: 0, y: tableBackY, width: w, height: 1.5).fill()
        NSGradient(starting: pal.glow, ending: pal.glow.withAlphaComponent(0))?
            .draw(in: NSRect(x: cx - spread, y: baseY - 62, width: spread * 2, height: 112),
                  relativeCenterPosition: NSPoint(x: 0.5, y: 0.5))
        vgrad(NSRect(x: 0, y: tableFrontY, width: w, height: h - tableFrontY), pal.frontTop, pal.frontBottom)
        pal.tableEdge.withAlphaComponent(0.7).setFill()
        NSRect(x: 0, y: tableFrontY, width: w, height: 1.5).fill()
    }

    // 舞台：档案盒 + 页码点 + 铜牌
    func drawCarousel(_ pal: MPArchivePalette, alpha: CGFloat) {
        let order = cats.indices.sorted { abs(CGFloat($0) - pos) > abs(CGFloat($1) - pos) }
        let shift = enterT * bounds.width * 0.45
        for i in order {
            let d = abs(CGFloat(i) - pos)
            let dim = max(0.30, 1 - 0.42 * d)
            let r = boxRect(i).offsetBy(dx: -shift, dy: 0)
            drawBox(cats[i], index: i, rect: r, hot: hovered == .box(i), drop: dropHit == .box(i),
                    pal: pal, alpha: alpha * dim)
        }
        // 页码点
        for i in cats.indices {
            let on = abs(CGFloat(i) - pos) < 0.5
            let r = dotRect(i)
            let rad: CGFloat = on ? 4 : 3
            (on ? pal.accent : pal.roomText3.withAlphaComponent(0.55 * alpha)).setFill()
            NSBezierPath(ovalIn: NSRect(x: r.midX - rad, y: r.midY - rad, width: rad * 2, height: rad * 2)).fill()
        }
        // 铜牌：当前目录的摘要
        if let c = currentCategory {
            let pw = min(460, bounds.width - 48), ph: CGFloat = 46
            let pr = NSRect(x: bounds.midX - pw / 2,
                            y: tableFrontY + (bounds.height - tableFrontY - ph) / 2 - 4,
                            width: pw, height: ph)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.setAlpha(alpha)
            vgrad(pr, pal.brassTop, pal.brassBottom)
            strokeRounded(pr, 8, pal.brassBottom)
            strokeRounded(pr.insetBy(dx: 3, dy: 3), 6, pal.brassBottom.withAlphaComponent(0.45))
            fit(c.name, NSRect(x: pr.minX + 12, y: pr.minY + 5, width: pw - 24, height: 22),
                MPArchiveFont.serif(15, true), pal.ink, align: .center)
            let line: String
            if !c.exists {
                line = "这个目录还不存在"
            } else {
                line = "\(c.subs.count) 个子目录 · 本层 \(c.filesHere) 个文件 · 归位 \(c.filed) 次"
                    + (c.lastFiled != nil ? " · 最近 \(md(c.lastFiled))" : "")
            }
            fit(line, NSRect(x: pr.minX + 12, y: pr.minY + 27, width: pw - 24, height: 16),
                MPG.font(10.5), pal.ink2, align: .center)
            NSGraphicsContext.restoreGraphicsState()
        }
        fit("点中间的档案盒进入 · 拖动 / 滚轮 / ← → 切换目录",
            NSRect(x: 0, y: bounds.height - 19, width: bounds.width, height: 16),
            MPG.font(10.5), pal.roomText3.withAlphaComponent(alpha), align: .center)
    }

    func drawBox(_ c: MPArchiveCategory, index: Int, rect r: NSRect, hot: Bool, drop: Bool,
                 pal: MPArchivePalette, alpha: CGFloat) {
        let s = r.width / 214
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.setAlpha(alpha)
        defer { NSGraphicsContext.restoreGraphicsState() }

        let body = NSBezierPath(roundedRect: r, xRadius: 10 * s, yRadius: 10 * s)
        if c.exists {
            let sh = NSShadow()
            sh.shadowColor = pal.shadow
            sh.shadowOffset = NSSize(width: 0, height: 7 * s)
            sh.shadowBlurRadius = 16 * s
            sh.set()
            pal.boxBottom.setFill()
            body.fill()
            NSShadow().set()
            NSGraphicsContext.saveGraphicsState()
            body.addClip()
            vgrad(r, hot ? (pal.boxTop.blended(withFraction: 0.14, of: .white) ?? pal.boxTop) : pal.boxTop,
                  pal.boxBottom)
            let flapH = 30 * s
            pal.boxFlap.withAlphaComponent(0.85).setFill()
            NSRect(x: r.minX, y: r.minY, width: r.width, height: flapH).fill()
            pal.boxEdge.withAlphaComponent(0.45).setFill()
            NSRect(x: r.minX, y: r.minY + flapH, width: r.width, height: 1).fill()
            pal.boxEdge.withAlphaComponent(0.32).setFill()
            NSBezierPath(ovalIn: NSRect(x: r.midX - 13 * s, y: r.minY + flapH - 7 * s,
                                        width: 26 * s, height: 14 * s)).fill()
            NSColor(white: 0, alpha: 0.07).setFill()
            NSRect(x: r.maxX - 14 * s, y: r.minY, width: 14 * s, height: r.height).fill()
            NSColor(white: 1, alpha: 0.18).setFill()
            NSRect(x: r.minX, y: r.minY, width: 3 * s, height: r.height).fill()
            NSGraphicsContext.restoreGraphicsState()
            pal.boxEdge.setStroke()
            body.lineWidth = 1
            body.stroke()
        } else {
            pal.ghost.withAlphaComponent(0.10).setFill()
            body.fill()
            let dash: [CGFloat] = [6, 5]
            body.setLineDash(dash, count: 2, phase: 0)
            pal.ghost.withAlphaComponent(0.75).setStroke()
            body.lineWidth = 1.2
            body.stroke()
        }

        // 标签夹
        let lw = r.width * 0.76, lh = r.height * 0.42
        let lr = NSRect(x: r.midX - lw / 2, y: r.minY + 42 * s, width: lw, height: lh)
        let fr = lr.insetBy(dx: -4 * s, dy: -4 * s)
        vgrad(fr, pal.brassTop, pal.brassBottom)
        strokeRounded(fr, 5 * s, pal.brassBottom)
        fillRounded(lr, 3 * s, pal.paper)
        strokeRounded(lr, 3 * s, pal.paperEdge)
        pal.brassBottom.setFill()
        for x in [fr.minX + 5 * s, fr.maxX - 5 * s] {
            NSBezierPath(ovalIn: NSRect(x: x - 1.8 * s, y: fr.midY - 1.8 * s,
                                        width: 3.6 * s, height: 3.6 * s)).fill()
        }
        fit("No. \(index + 1)", NSRect(x: lr.minX, y: lr.minY + 5 * s, width: lw, height: 12 * s),
            NSFont.monospacedSystemFont(ofSize: max(8.5 * s, 6), weight: .regular), pal.ink3, align: .center)
        var fs = 18 * s
        while fs > 10 * s, textWidth(c.name, MPArchiveFont.serif(fs, true)) > lw - 14 * s { fs -= 1 }
        fit(c.name, NSRect(x: lr.minX + 7 * s, y: lr.minY + lh * 0.30 - 2 * s, width: lw - 14 * s, height: fs * 1.45),
            MPArchiveFont.serif(fs, true), pal.ink, align: .center)
        pal.paperEdge.setFill()
        NSRect(x: lr.minX + 12 * s, y: lr.minY + lh * 0.66, width: lw - 24 * s, height: 1).fill()
        let l1 = c.exists ? "\(c.subs.count) 个子目录" : "还没建"
        let l2 = c.filed > 0 ? "归位 \(c.filed) 次" : "还没归位过"
        let fs2 = max(10.5 * s, 7)
        fit(l1, NSRect(x: lr.minX, y: lr.minY + lh * 0.70, width: lw, height: fs2 * 1.4),
            MPG.font(fs2), pal.ink2, align: .center)
        fit(l2, NSRect(x: lr.minX, y: lr.minY + lh * 0.70 + fs2 * 1.35, width: lw, height: fs2 * 1.4),
            MPG.font(fs2), c.filed > 0 ? pal.ink2 : pal.ink3, align: .center)

        // 取阅孔
        let hole = NSBezierPath(ovalIn: NSRect(x: r.midX - 12 * s, y: r.maxY - 42 * s,
                                               width: 24 * s, height: 24 * s))
        (c.exists ? (pal.boxEdge.blended(withFraction: 0.55, of: .black) ?? .black)
                  : pal.ghost.withAlphaComponent(0.4)).setFill()
        hole.fill()
        pal.boxEdge.setStroke()
        hole.lineWidth = 1.5 * s
        hole.stroke()

        if hot || drop {
            pal.accent.setStroke()
            let ring = NSBezierPath(roundedRect: r.insetBy(dx: -2, dy: -2), xRadius: 11 * s, yRadius: 11 * s)
            ring.lineWidth = drop ? 2.5 : 1.5
            ring.stroke()
        }
        if drop {
            let tw: CGFloat = 118
            let tr = NSRect(x: r.midX - tw / 2, y: r.maxY - 26, width: tw, height: 20)
            fillRounded(tr, 10, pal.accent)
            fit("松手改判到这里", tr, MPG.font(10.5, .medium), pal.paper, align: .center)
        }
    }

    // 进去之后：子目录卡片 + 详情
    func drawPanel(_ pal: MPArchivePalette, alpha: CGFloat) {
        let cat = cats[enterIndex]
        let p = panelRect()
        let g = gridRect()
        NSGraphicsContext.saveGraphicsState()
        let cg = NSGraphicsContext.current?.cgContext
        cg?.setAlpha(alpha)
        cg?.translateBy(x: (1 - enterT) * 90, y: 0)
        defer { NSGraphicsContext.restoreGraphicsState() }

        // 文件夹：耳朵 + 身体
        let tabW = min(240, max(120, textWidth(cat.name, MPArchiveFont.serif(13, true)) + 44))
        let sh = NSShadow()
        sh.shadowColor = pal.shadow
        sh.shadowOffset = NSSize(width: 0, height: 10)
        sh.shadowBlurRadius = 24
        sh.set()
        pal.panel.setFill()
        NSBezierPath(roundedRect: NSRect(x: p.minX + 20, y: p.minY - 12, width: tabW, height: 28),
                     xRadius: 8, yRadius: 8).fill()
        NSBezierPath(roundedRect: p, xRadius: 12, yRadius: 12).fill()
        NSShadow().set()
        strokeRounded(p, 12, pal.panelEdge)
        text(cat.name, p.minX + 34, p.minY - 9, MPArchiveFont.serif(13, true), pal.ink2)

        // 头：返回 + 面包屑 + 摘要
        let br = backRect()
        fillRounded(br, 15, hovered == .back ? pal.cardHi : pal.card)
        strokeRounded(br, 15, pal.cardEdge)
        fit("‹ 返回", br, MPG.font(12.5, .medium), pal.ink, align: .center)
        var x = br.maxX + 14
        x += text("档案室", x, p.minY + 21, MPG.font(11.5), pal.ink3) + 8
        x += text("›", x, p.minY + 20, MPG.font(12), pal.ink3) + 8
        fit(cat.name, NSRect(x: x, y: p.minY + 14, width: max(p.maxX - x - 250, 60), height: 26),
            MPArchiveFont.serif(17, true), pal.ink)
        let summary: String
        if !cat.exists {
            summary = "这个目录还不存在"
        } else {
            summary = "\(cat.subs.count) 个子目录 · 归位 \(cat.filed) 次"
                + (cat.lastFiled != nil ? " · 最近 \(md(cat.lastFiled))" : "")
        }
        fit(summary, NSRect(x: p.maxX - 16 - 240, y: p.minY + 21, width: 240, height: 18),
            MPG.font(11.5), pal.ink2, align: .right)
        pal.panelEdge.setFill()
        NSRect(x: p.minX + 14, y: p.minY + 56, width: p.width - 28, height: 1).fill()

        // 子目录卡片
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: g).addClip()
        if cat.subs.isEmpty {
            let msg: String
            if !cat.exists { msg = "「\(cat.name)」还没有建" }
            else if cat.filesHere > 0 { msg = "这个目录下没有子目录，\(cat.filesHere) 个文件直接放在这一层" }
            else { msg = "这个目录下还没有子目录" }
            fit(msg, NSRect(x: g.minX, y: g.minY + 34, width: g.width, height: 22),
                MPArchiveFont.serif(15), pal.ink2, align: .center)
            if let cr = createRect() {
                fillRounded(cr, 16, hovered == .create ? pal.accent : pal.cardHi)
                strokeRounded(cr, 16, pal.accent)
                fit("建这个目录", cr, MPG.font(12.5, .medium), hovered == .create ? pal.paper : pal.ink,
                    align: .center)
            }
        } else {
            for k in cat.subs.indices {
                let r = cardRect(k)
                if r.maxY < g.minY - 8 || r.minY > g.maxY + 8 { continue }
                drawCard(cat.subs[k], k, rect: r, pal: pal)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        // 滚动条
        let ms = maxScroll()
        if ms > 0 {
            let track = NSRect(x: g.maxX - 3, y: g.minY, width: 3, height: g.height)
            fillRounded(track, 1.5, pal.panelEdge.withAlphaComponent(0.5))
            let th = max(24, g.height * g.height / (g.height + ms))
            let ty = g.minY + (g.height - th) * (scrollY / ms)
            fillRounded(NSRect(x: g.maxX - 3, y: ty, width: 3, height: th), 1.5, pal.ink3)
        }
        drawDetail(cat, pal: pal)
    }

    func drawCard(_ s: MPArchiveSub, _ k: Int, rect r: NSRect, pal: MPArchivePalette) {
        let hot = hovered == .card(k) || dropHit == .card(k)
        let sel = selectedSub == k
        let rr = r.offsetBy(dx: 0, dy: (hot || sel) ? -2 : 0)
        let sh = NSShadow()
        sh.shadowColor = pal.shadow
        sh.shadowOffset = NSSize(width: 0, height: 3)
        sh.shadowBlurRadius = (hot || sel) ? 10 : 5
        sh.set()
        let fill = (sel || hot) ? pal.cardHi : pal.card
        fill.setFill()
        NSBezierPath(roundedRect: NSRect(x: rr.minX + 10, y: rr.minY - 5, width: 44, height: 14),
                     xRadius: 5, yRadius: 5).fill()
        NSBezierPath(roundedRect: rr, xRadius: 9, yRadius: 9).fill()
        NSShadow().set()
        strokeRounded(rr, 9, (sel || hot) ? pal.accent : pal.cardEdge, sel ? 1.8 : 1)
        fit(s.name, NSRect(x: rr.minX + 10, y: rr.minY + 9, width: rr.width - 30, height: 19),
            MPG.font(13, .semibold), pal.ink)
        let line2 = s.exists
            ? "文件 \(s.files)\(s.truncated ? "+" : "") · 子目录 \(s.folders)"
            : "还不存在"
        text(line2, rr.minX + 10, rr.minY + 34, MPG.font(10.5), pal.ink2)
        let line3 = s.filed > 0 ? "归位 \(s.filed) 次 · \(md(s.lastFiled))" : "还没归位过"
        text(line3, rr.minX + 10, rr.minY + 54, MPG.font(10.5), s.filed > 0 ? pal.ink2 : pal.ink3)
        if s.filed > 0 {
            (s.manual > s.auto ? pal.manual : pal.auto).setFill()
            NSBezierPath(ovalIn: NSRect(x: rr.maxX - 17, y: rr.minY + 13, width: 7, height: 7)).fill()
        }
        if dropHit == .card(k) {
            let tw: CGFloat = 104
            let tr = NSRect(x: rr.maxX - tw - 8, y: rr.maxY - 26, width: tw, height: 19)
            fillRounded(tr, 9.5, pal.accent)
            fit("松手改判到这里", tr, MPG.font(10, .medium), pal.paper, align: .center)
        }
    }

    func drawDetail(_ cat: MPArchiveCategory, pal: MPArchivePalette) {
        guard let d = detailRect() else { return }
        fillRounded(d, 10, pal.detail)
        strokeRounded(d, 10, pal.panelEdge)
        guard let s = currentSub else {
            let msg = cat.subs.isEmpty ? "把记录拖到面包屑上\n可以改判到「\(cat.name)」" : "点一张子目录卡\n看它的文件与归位记录"
            let p = NSMutableParagraphStyle()
            p.alignment = .center
            p.lineSpacing = 6
            NSAttributedString(string: msg, attributes: [
                .font: MPArchiveFont.serif(14), .foregroundColor: pal.ink3, .paragraphStyle: p
            ]).draw(in: NSRect(x: d.minX + 16, y: d.midY - 30, width: d.width - 32, height: 70))
            return
        }
        var y = d.minY + 14
        fit(s.name, NSRect(x: d.minX + 14, y: y, width: d.width - 28, height: 24),
            MPArchiveFont.serif(16, true), pal.ink)
        y += 26
        let path = s.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        fit(path, NSRect(x: d.minX + 14, y: y, width: d.width - 28, height: 16),
            MPG.font(10), pal.ink3, mode: .byTruncatingMiddle)
        y += 24

        // 三个小格
        let tiles = [("文件", s.truncated ? "\(s.files)+" : "\(s.files)"),
                     ("子目录", "\(s.folders)"),
                     ("归位", "\(s.filed)")]
        let tw = (d.width - 28 - 16) / 3
        for (i, t) in tiles.enumerated() {
            let tr = NSRect(x: d.minX + 14 + CGFloat(i) * (tw + 8), y: y, width: tw, height: 46)
            fillRounded(tr, 8, pal.card)
            strokeRounded(tr, 8, pal.cardEdge)
            fit(t.1, NSRect(x: tr.minX, y: tr.minY + 5, width: tw, height: 22),
                MPArchiveFont.serif(17, true), pal.ink, align: .center)
            fit(t.0, NSRect(x: tr.minX, y: tr.minY + 28, width: tw, height: 14),
                MPG.font(10), pal.ink3, align: .center)
        }
        y += 60

        text("最近文件", d.minX + 14, y, MPG.font(11, .semibold), pal.ink2)
        y += 20
        if s.recentFiles.isEmpty {
            text(s.exists ? "（这一层没有文件）" : "（目录还不存在）", d.minX + 14, y, MPG.font(10.5), pal.ink3)
            y += 20
        } else {
            for f in s.recentFiles.prefix(6) {
                fit(f.name, NSRect(x: d.minX + 14, y: y, width: d.width - 28 - 46, height: 16),
                    MPG.font(10.5), pal.ink)
                fit(md(f.date), NSRect(x: d.maxX - 14 - 42, y: y + 1, width: 42, height: 14),
                    MPG.font(10), pal.ink3, align: .right)
                y += 18
            }
        }
        y += 8

        text("归位流水", d.minX + 14, y, MPG.font(11, .semibold), pal.ink2)
        y += 20
        if s.recentRecords.isEmpty {
            text("还没归位到这里", d.minX + 14, y, MPG.font(10.5), pal.ink3)
        } else {
            for r in s.recentRecords.prefix(4) {
                fit(FDTags.plainName(r.file), NSRect(x: d.minX + 14, y: y, width: d.width - 28 - 88, height: 16),
                    MPG.font(10.5), pal.ink)
                let src = r.source.isEmpty ? "—" : r.source
                let col: NSColor = src == "AI" ? pal.accent
                    : (src == "手动" || src == "纠正") ? pal.manual
                    : src == "飞书" ? pal.auto : pal.ink3
                let bw: CGFloat = src.count > 2 ? 32 : 26
                let br = NSRect(x: d.maxX - 14 - 42 - bw - 6, y: y - 1, width: bw, height: 16)
                col.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect: br, xRadius: 8, yRadius: 8).fill()
                fit(src, br, MPG.font(9, .semibold), col, align: .center)
                fit(md(r.time), NSRect(x: d.maxX - 14 - 42, y: y + 1, width: 42, height: 14),
                    MPG.font(10), pal.ink3, align: .right)
                y += 20
            }
        }

        if let b = revealRect() {
            fillRounded(b, 14, hovered == .reveal ? pal.accent : pal.card)
            strokeRounded(b, 14, pal.accent)
            fit("在访达里打开", b, MPG.font(11.5, .medium), hovered == .reveal ? pal.paper : pal.ink,
                align: .center)
        }
    }
}

// MARK: - 离线自检（豆包（办公模式）· 2026-12-16）

/// 档案室自检：临时归档根 + 临时流水（`FILEDROP_LAYOUT_ROOT` / `FILEDROP_ARCHIVE_FILE`），不动真实数据
enum MPArchiveRoomSelfTest {

    /// 护栏：没指向临时目录 / 临时流水就直接拒绝运行
    static func guardSandbox() {
        let env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        var why: [String] = []
        if let r = env["FILEDROP_LAYOUT_ROOT"], !r.isEmpty {
            let p = (r as NSString).resolvingSymlinksInPath
            let desk = ((home + "/Desktop") as NSString).resolvingSymlinksInPath
            if p == desk || p.hasPrefix(desk + "/") { why.append("FILEDROP_LAYOUT_ROOT 指着真实桌面（\(p)）") }
        } else {
            why.append("缺少 FILEDROP_LAYOUT_ROOT")
        }
        if let f = env["FILEDROP_ARCHIVE_FILE"], !f.isEmpty {
            let d = ((f as NSString).deletingLastPathComponent as NSString).resolvingSymlinksInPath
            let real = ((home + "/.filedrop") as NSString).resolvingSymlinksInPath
            if d == real || d.hasPrefix(real + "/") { why.append("FILEDROP_ARCHIVE_FILE 还是真实流水（\(f)）") }
        } else {
            why.append("缺少 FILEDROP_ARCHIVE_FILE")
        }
        guard why.isEmpty else {
            FileHandle.standardError.write(Data("""
            拒绝运行 --archive-room-test：\(why.joined(separator: "；"))。
            这项自检会在归档根里造目录、写归档流水，必须先指向临时目录（放家目录下，别放 /tmp）：
              D=$(mktemp -d "$HOME/.kc_test.XXXXXX"); mkdir -p "$D/state" "$D/vault" "$D/shots"
              FILEDROP_LAYOUT_ROOT="$D/vault" FILEDROP_ARCHIVE_FILE="$D/state/archive.jsonl" \\
              KuroCat --archive-room-test "$D/shots"

            """.utf8))
            exit(2)
        }
    }

    static func run(shots: String?) -> Bool {
        var pass = 0, fail = 0
        func ok(_ name: String, _ cond: Bool) {
            if cond { pass += 1; print("  ✓ \(name)") } else { fail += 1; print("  ✗ \(name)") }
        }
        let fm = FileManager.default
        let root = FDLayout.root
        try? fm.removeItem(at: FDArchiveLog.file)
        let cats = FDLayout.categories
        guard cats.count >= 2 else {
            print("  ✗ 至少要有两个类别")
            return false
        }
        let c0 = cats[0], c1 = cats[1]
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)

        // 造目录：类别一两个子目录（其中一个带下一层）、一个该跳过的目录；类别二一个子目录
        let a = c0.dir.appendingPathComponent("1-禾苗")
        let b = c0.dir.appendingPathComponent("2-BBPOS")
        let skip = c0.dir.appendingPathComponent(FD.skipDirs.first ?? "9-本地文件")
        let h = c1.dir.appendingPathComponent("硬件资料")
        for d in [a, b, skip, h, a.appendingPathComponent("硬件资料")] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        func put(_ name: String, _ dir: URL, _ dt: TimeInterval) {
            let u = dir.appendingPathComponent(name)
            try? "x".write(to: u, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.modificationDate: t0.addingTimeInterval(dt)], ofItemAtPath: u.path)
        }
        put("旧.pdf", a, 10)
        put("新.md", a, 500)
        put("c.txt", b, 20)
        put("x.pdf", h, 30)
        put("跳过.txt", skip, 40)
        put("顶层.txt", c0.dir, 50)
        func rec(_ file: String, _ to: String, _ source: String, _ dt: TimeInterval) {
            FDArchiveLog.append(FDArchiveRecord(file: file, from: file, to: to,
                                                fullPath: root.appendingPathComponent(to).path,
                                                source: source, confidence: "",
                                                time: t0.addingTimeInterval(dt)))
        }
        rec("新.md", "\(c0.name)/1-禾苗", "手动", 100)
        rec("旧.pdf", "\(c0.name)/1-禾苗/硬件资料", "规则", 110)
        rec("c.txt", "\(c0.name)/2-BBPOS", "AI", 120)
        rec("x.pdf", "\(c1.name)/硬件资料", "飞书", 130)
        rec("旧.pdf", "\(c0.name)/1-禾苗", "纠正", 140)

        // ── 数据 ──
        let built = MPArchiveRoomModel.build(records: FDArchiveLog.all())
        ok("类别数对得上", built.count == cats.count)
        guard built.count == cats.count else { return false }
        let k0 = built[0], k1 = built[1]
        ok("类别一：存在、两个子目录（跳过目录不算）", k0.exists && k0.subs.map { $0.name } == ["1-禾苗", "2-BBPOS"])
        ok("类别一：本层 1 个文件", k0.filesHere == 1)
        ok("类别一：归位 4 次 · 自动 2 · 手动 2", k0.filed == 4 && k0.auto == 2 && k0.manual == 2)
        ok("类别一：最近归位时间取最后一条", abs((k0.lastFiled?.timeIntervalSince1970 ?? 0) - (t0.timeIntervalSince1970 + 140)) < 1)
        let s0 = k0.subs.first { $0.name == "1-禾苗" }
        ok("子目录：2 个文件 · 1 个子目录", s0?.files == 2 && s0?.folders == 1)
        ok("子目录：归位 3 次 · 自动 1 · 手动 2", s0?.filed == 3 && s0?.auto == 1 && s0?.manual == 2)
        ok("子目录：最近文件新的在前", s0?.recentFiles.first?.name == "新.md" && s0?.recentFiles.count == 2)
        ok("子目录：流水新的在前", s0?.recentRecords.first?.file == "旧.pdf" && s0?.recentRecords.count == 3)
        ok("子目录：归宿写法是显示名/子目录", s0?.label == "\(c0.name)/1-禾苗")
        ok("子目录：真实目录用真实目录名", s0?.url.path == a.path)
        ok("类别二：1 个子目录 · 归位 1 次", k1.subs.count == 1 && k1.filed == 1 && k1.subs[0].filed == 1)
        ok("不存在的类别：exists=false、子目录为空", built.last?.exists == false && built.last?.subs.isEmpty == true)
        ok("归宿写法 → 真实目录（显示名 ≠ 目录名）",
           MPArchiveRoomModel.realURL(forLabel: "\(c0.name)/1-禾苗/硬件资料")?.path
            == a.appendingPathComponent("硬件资料").path)
        ok("不认识的类别解析不出来", MPArchiveRoomModel.realURL(forLabel: "没有这个类别/x") == nil)

        // ── 舞台 ──
        let v = MPArchiveRoomView(frame: NSRect(x: 0, y: 0, width: 840, height: 760))
        v.apply(built)
        v.settle()
        let mid = NSPoint(x: v.bounds.midX, y: v.bounds.height * 0.62)
        ok("舞台：停在第一个目录", v.pos == 0 && v.level == 0 && v.currentCategory?.name == c0.name)
        ok("舞台：正中是第一个档案盒", v.hit(at: mid) == .box(0))
        let r1 = v.boxRect(1)
        ok("舞台：第二个盒子在右边、更小", r1.midX > v.bounds.midX + 100 && r1.width < v.boxRect(0).width)
        ok("舞台：后面的盒子排在更右边", v.boxRect(built.count - 1).midX > v.boxRect(0).midX)
        v.click(at: NSPoint(x: r1.midX, y: r1.midY))
        v.settle()
        ok("点侧边的盒子 → 滑到正中", v.pos == 1 && v.hit(at: mid) == .box(1))
        v.step(-9); v.settle()
        ok("往回滑到头不越界", v.pos == 0)
        v.step(99); v.settle()
        ok("往前滑到头不越界", v.pos == CGFloat(built.count - 1))
        v.click(at: NSPoint(x: v.dotRect(0).midX, y: v.dotRect(0).midY)); v.settle()
        ok("点页码点 → 滑过去", v.pos == 0)

        // 拖动 / 滚轮 / 键盘
        let last = CGFloat(built.count - 1)
        v.beginDrag(at: mid)
        v.drag(to: NSPoint(x: mid.x - 300, y: mid.y))
        v.endDrag(at: NSPoint(x: mid.x - 300, y: mid.y))
        v.settle()
        ok("向左拖 → 下一个目录", v.pos == 1)
        v.scroll(dx: 0, dy: -1, precise: false); v.settle()
        let p2 = min(2, last)
        ok("滚轮向下 → 下一个目录", v.pos == p2)
        v.scroll(dx: 80, dy: 0, precise: true); v.settle()
        ok("触控板右滑 → 上一个目录", v.pos == max(0, p2 - 1))
        v.key(code: 123); v.settle()
        ok("← 上一个目录", v.pos == max(0, p2 - 2))
        v.key(code: 124); v.settle()
        ok("→ 下一个目录", v.pos == max(0, p2 - 1))
        v.slide(to: 0); v.settle()

        // ── 进去 ──
        v.click(at: mid)
        v.settle()
        ok("点中间的盒子 → 进入", v.level == 1 && v.enterIndex == 0)
        ok("进去后有 2 张子目录卡", v.cardCount == 2)
        ok("返回按钮在", v.hit(at: NSPoint(x: v.backRect().midX, y: v.backRect().midY)) == .back)
        let cr0 = v.cardRect(0), cr1 = v.cardRect(1)
        ok("两张卡不重叠、都在网格里", !cr0.intersects(cr1) && cr0.minX >= v.panelRect().minX)
        v.click(at: NSPoint(x: cr0.midX, y: cr0.midY))
        ok("点卡片 → 选中", v.selectedSub == 0 && v.currentSub?.name == "1-禾苗")
        ok("详情里有「在访达里打开」", v.revealRect() != nil
            && v.hit(at: NSPoint(x: v.revealRect()!.midX, y: v.revealRect()!.midY)) == .reveal)
        ok("拖到卡片上 = 改判到这个子目录", v.dropLabel(at: NSPoint(x: cr1.midX, y: cr1.midY)) == "\(c0.name)/2-BBPOS")
        ok("拖到面包屑 = 改判到这个大类",
           v.dropLabel(at: NSPoint(x: v.crumbRect().midX, y: v.crumbRect().midY)) == c0.name)
        ok("拖到返回按钮上不算", v.dropLabel(at: NSPoint(x: v.backRect().midX, y: v.backRect().midY)) == nil)
        ok("拖到空白处不算", v.dropLabel(at: NSPoint(x: v.panelRect().midX, y: v.panelRect().maxY - 6)) == nil)
        v.click(at: NSPoint(x: cr1.midX, y: cr1.midY))
        ok("换选第二张卡", v.selectedSub == 1 && v.currentSub?.name == "2-BBPOS")
        v.key(code: 51); v.settle()
        ok("退格 → 返回", v.level == 0 && v.enterIndex == -1)
        v.key(code: 36); v.settle()
        ok("回车 → 进入", v.level == 1 && v.enterIndex == 0)
        v.click(at: NSPoint(x: v.backRect().midX, y: v.backRect().midY)); v.settle()
        ok("点返回 → 回到舞台", v.level == 0 && v.pos == 0)

        // 不存在的目录：进去是空状态 + 建目录按钮
        v.slide(to: built.count - 1); v.settle()
        v.click(at: mid); v.settle()
        ok("不存在的目录：进去是空状态", v.level == 1 && v.cardCount == 0)
        ok("不存在的目录：有「建这个目录」", v.createRect() != nil
            && v.hit(at: NSPoint(x: v.createRect()!.midX, y: v.createRect()!.midY)) == .create)
        v.back(); v.settle()

        // 回调
        var dropped: (String, String)?
        v.onDrop = { dropped = ($0, $1) }
        v.onReveal = { _ in }
        v.slide(to: 0); v.settle()
        ok("舞台上的盒子：拖上去 = 改判到这个大类", v.dropLabel(at: mid) == c0.name)

        // 数据换了之后不越界
        v.apply(Array(built.prefix(1)))
        v.settle()
        ok("类别变少后不越界", v.pos == 0 && v.currentCategory?.name == c0.name)

        // ── 离屏渲染 ──
        func render(_ name: String) -> NSBitmapImageRep? {
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
            v.cacheDisplay(in: v.bounds, to: rep)
            if let shots, let d = rep.representation(using: .png, properties: [:]) {
                try? fm.createDirectory(atPath: shots, withIntermediateDirectories: true)
                try? d.write(to: URL(fileURLWithPath: shots).appendingPathComponent(name))
            }
            return rep
        }
        func varied(_ rep: NSBitmapImageRep?) -> Bool {
            guard let rep else { return false }
            var seen = Set<String>()
            var y = 2
            while y < rep.pixelsHigh {
                var x = 2
                while x < rep.pixelsWide {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                        seen.insert(String(format: "%.2f-%.2f-%.2f", c.redComponent, c.greenComponent, c.blueComponent))
                    }
                    x += 3
                }
                y += 3
            }
            return seen.count >= 12
        }
        v.apply(built)
        v.slide(to: 1); v.settle()
        let shot0 = render("archive-stage.png")
        ok("舞台离屏渲染有内容", varied(shot0))
        v.enter(0)
        v.settle()
        v.click(at: NSPoint(x: v.cardRect(0).midX, y: v.cardRect(0).midY))
        let shot1 = render("archive-inside.png")
        ok("子目录页离屏渲染有内容", varied(shot1))

        print("档案室自检：\(pass) 项通过，\(fail) 项失败")
        return fail == 0
    }
}
