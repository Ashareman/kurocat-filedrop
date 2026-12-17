//
//  MPFilingBrowser.swift
//  思维宫殿「归位」页 · 目录浏览器
//
//  豆包（办公模式）· 2026-12-16 新增（替换同一天早些时候做的「档案室」）
//
//  为什么重做：档案室是拟物场景（书架、吊灯、阅览台），和宫殿其它页的液态玻璃不是一套语言，
//  「滑到哪个盒子、点哪里进去」也不符合大家用文件管理器的习惯。
//
//  这一版按文件管理器的习惯来：左边目录栏、中间当前目录的内容、右边看这个目录的归位记录。
//  借鉴自 10 个开源项目（2026-12-16 在 GitHub 上逐个核对过）：
//    · Zotero         —— 左馆藏树 + 中条目列表 + 右详情；点馆藏就只看它的条目；条目拖到馆藏上归位
//    · Spacedrive     —— 侧栏 / 资源管理器 / 检查器三段式；标签带颜色、点一下就筛
//    · Files          —— 面包屑路径、预览窗格、列表 / 网格切换（Windows 端最熟的样子）
//    · ranger         —— 父 / 当前 / 预览三栏，键盘一路走到底（方向键、回车进、退格回）
//    · Paperless-ngx  —— 筛选条件可以叠加
//    · Docspell       —— 左侧按类别导航
//    · TagStudio      —— 标签有颜色
//    · TagSpaces      —— 同一个文件夹多种视角
//    · Komga          —— 库在左侧菜单，内容用卡片网格
//    · Audiobookshelf —— 卡片 + 搜索 + 排序 + 详情
//
//  皮肤：全部用 MPG 的色板（浅色玻璃 / 深色玻璃 / DawnUI 各一套），不再自造配色。
//  Windows 端：整个视图自绘、不依赖 macOS 专有机制；「在访达里打开」对应「在资源管理器中打开」。
//

import AppKit

// MARK: - 数据

/// 当前这一层里看到的一个子目录
struct MPFItem {
    let name: String
    /// 流水里的归宿写法：类别显示名/子目录/…
    let label: String
    let url: URL
    var exists = false
    /// 本层文件数（-1 = 太多没数）
    var files = 0
    /// 文件太多，只数到上限
    var truncated = false
    /// 本层子目录数（-1 = 没数）
    var folders = 0
    var lastModified: Date?
    /// 本层最近改动的几个文件（新的在前）
    var recentFiles: [(name: String, date: Date)] = []
    /// 流水里归宿落在这个目录（含下级）的记录
    var filed = 0
    var auto = 0
    var manual = 0
    var lastFiled: Date?
    var recentRecords: [FDArchiveRecord] = []
}

/// 当前所在目录
struct MPFLevel {
    /// 流水写法；"" = 全部目录（虚拟根）
    var label = ""
    var name = "全部目录"
    var url: URL?
    var exists = true
    var items: [MPFItem] = []
    var files: [(name: String, date: Date)] = []
    var filesTruncated = false
    var lastModified: Date?
    var filed = 0
    var auto = 0
    var manual = 0
    var lastFiled: Date?
    var recentRecords: [FDArchiveRecord] = []
}

/// 目录栏里的一行（顶层目录）
struct MPFCategory {
    let name: String
    /// 真实目录名（和显示名可能不同：客户资料 → 客户项目）
    let dirName: String
    let url: URL
    var exists = false
    var subCount = 0
    var filesHere = 0
    var filed = 0
    var auto = 0
    var manual = 0
    var lastFiled: Date?
}

enum MPFilingSort: String, CaseIterable {
    case name, files, recent, filed
    var title: String {
        switch self {
        case .name: return "名称"
        case .files: return "文件数"
        case .recent: return "最近改动"
        case .filed: return "归位次数"
        }
    }
}

enum MPFilingModel {
    /// 单个目录最多数这么多项（客户项目底下有十几万个文件，不能全数）
    static let itemCap = 3000
    /// 一层里最多给这么多子目录数文件数
    static let subScanCap = 240

    /// 流水里的归宿写法（类别显示名/子目录/…）→ 真实目录。
    /// 类别显示名和真实目录名可能不同（客户资料 → 客户项目），不能直接把显示名拼到桌面上。
    static func realURL(forLabel label: String) -> URL? {
        let parts = label.split(separator: "/").map(String.init)
        guard let base = FDLayout.dir(for: parts.first ?? "") else { return nil }
        var u = base
        for p in parts.dropFirst() { u = u.appendingPathComponent(p) }
        return u
    }

    /// 归宿 `to` 是不是落在 `label` 这个目录里（含下级）
    static func isUnder(_ to: String, _ label: String) -> Bool {
        label.isEmpty || to == label || to.hasPrefix(label + "/")
    }

    /// 目录栏：各个顶层目录的概况
    static func sidebar(records: [FDArchiveRecord]) -> [MPFCategory] {
        var out: [MPFCategory] = []
        for c in FDLayout.categories {
            var cat = MPFCategory(name: c.name, dirName: c.dir.lastPathComponent, url: c.dir)
            let top = list(c.dir)
            cat.exists = top.exists
            cat.filesHere = top.files.count
            cat.subCount = top.dirs.count
            let t = tally(records.filter { isUnder($0.to, c.name) })
            cat.filed = t.n; cat.auto = t.auto; cat.manual = t.manual; cat.lastFiled = t.last
            out.append(cat)
        }
        return out
    }

    /// 某一层：目录本身 + 它的子目录（各扫一层）+ 落到这里的归位记录
    static func level(label: String, records: [FDArchiveRecord]) -> MPFLevel {
        var lv = MPFLevel()
        lv.label = label
        let mine = records.filter { isUnder($0.to, label) }.sorted { $0.time > $1.time }
        let t = tally(mine)
        lv.filed = t.n; lv.auto = t.auto; lv.manual = t.manual; lv.lastFiled = t.last
        lv.recentRecords = Array(mine.prefix(6))

        if label.isEmpty {
            lv.name = "全部目录"
            lv.url = nil
            for c in FDLayout.categories {
                var it = MPFItem(name: c.name, label: c.name, url: c.dir)
                let top = list(c.dir)
                it.exists = top.exists
                it.files = top.files.count
                it.truncated = top.truncated
                it.folders = top.dirs.count
                it.lastModified = top.last
                it.recentFiles = Array(top.files.prefix(8))
                let rs = records.filter { isUnder($0.to, c.name) }.sorted { $0.time > $1.time }
                let tt = tally(rs)
                it.filed = tt.n; it.auto = tt.auto; it.manual = tt.manual; it.lastFiled = tt.last
                it.recentRecords = Array(rs.prefix(6))
                lv.items.append(it)
            }
            return lv
        }

        lv.name = label.split(separator: "/").last.map(String.init) ?? label
        guard let u = realURL(forLabel: label) else {
            lv.exists = false
            return lv
        }
        lv.url = u
        let here = list(u)
        lv.exists = here.exists
        lv.files = here.files
        lv.filesTruncated = here.truncated
        lv.lastModified = here.last
        for (n, name) in here.dirs.enumerated() {
            var it = MPFItem(name: name, label: label + "/" + name, url: u.appendingPathComponent(name))
            if n < subScanCap {
                let l = list(it.url)
                it.exists = l.exists
                it.files = l.files.count
                it.truncated = l.truncated
                it.folders = l.dirs.count
                it.lastModified = l.last
                it.recentFiles = Array(l.files.prefix(8))
            } else {
                it.files = -1
                it.folders = -1
            }
            let rs = records.filter { isUnder($0.to, it.label) }.sorted { $0.time > $1.time }
            let tt = tally(rs)
            it.filed = tt.n; it.auto = tt.auto; it.manual = tt.manual; it.lastFiled = tt.last
            it.recentRecords = Array(rs.prefix(6))
            lv.items.append(it)
        }
        return lv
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

    /// 只读一层目录；数到上限就停，不把十几万个文件全读出来
    private static func list(_ url: URL)
        -> (exists: Bool, files: [(name: String, date: Date)], dirs: [String], last: Date?, truncated: Bool) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
              let en = fm.enumerator(at: url,
                                     includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                                     options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else {
            return (false, [], [], nil, false)
        }
        var files: [(name: String, date: Date)] = []
        var dirs: [String] = []
        var last: Date?
        var truncated = false
        var n = 0
        for case let u as URL in en {
            if n >= itemCap { truncated = true; break }
            n += 1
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

// MARK: - 视图

final class MPFilingBrowserView: NSView {

    enum Hit: Equatable {
        case none
        case sideRoot        // 目录栏「全部目录」
        case sideCat(Int)    // 目录栏里的顶层目录
        case source(Int)     // 来源筛选
        case crumb(Int)      // 面包屑第几段（0 = 全部目录）
        case card(Int)       // 子目录卡 / 列表行
        case file(Int)       // 本层文件
        case viewCards       // 视图：卡片
        case viewList        // 视图：列表
        case sort            // 排序
        case reveal          // 在访达里打开
        case enter           // 进入
        case create          // 建这个目录
        case info            // 信息条
        case content         // 内容区空白处（= 当前目录）
    }

    static let sources = ["", "规则", "飞书", "AI", "手动", "纠正"]
    static let sourceNames = ["全部", "规则", "飞书", "AI", "手动", "纠正"]

    /// 把一条记录改判到这个归宿（流水写法：类别名 或 类别名/子目录/…）
    var onDrop: ((String, String) -> Void)?
    /// 在访达里打开
    var onReveal: ((URL) -> Void)?
    /// 打开一个文件
    var onOpenFile: ((URL) -> Void)?
    /// 建一个还不存在的类别目录
    var onCreate: ((String) -> Void)?
    /// 流水筛选变了：只看哪个目录（nil = 全部）+ 哪种来源（nil = 全部）
    var onFilter: ((String?, String?) -> Void)?

    private(set) var cats: [MPFCategory] = []
    private(set) var level = MPFLevel()
    /// 当前所在目录（流水写法的各段）
    private(set) var path: [String] = []
    /// 选中的子目录卡（按显示顺序）
    private(set) var selected = -1
    private(set) var listMode = false
    private(set) var sort: MPFilingSort = .name
    private(set) var query = ""
    private(set) var source = ""
    private(set) var scrollY: CGFloat = 0
    private(set) var visibleItems: [MPFItem] = []
    private(set) var visibleFiles: [(name: String, date: Date)] = []

    private var hovered: Hit = .none
    private var dropHit: Hit = .none
    private var loading = false
    private var generation = 0
    private var lastRecords: [FDArchiveRecord] = []
    /// 流水至少送过来一次（可能是空的）；没送过之前 navigate 不自己读盘
    private var recordsLoaded = false
    private var downPoint: NSPoint?
    private var crumbLead = false
    private var searchWell: MPGlassWell?
    private var searchField: NSSearchField?

    /// 截图入口用：这一层是不是还在扫盘、现在显示的是哪一层
    var isLoading: Bool { loading }
    var levelLabel: String { level.label }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let d = UserDefaults.standard
        listMode = d.bool(forKey: "filing.listMode")
        sort = MPFilingSort(rawValue: d.string(forKey: "filing.sort") ?? "") ?? .name
        let well = MPGlassWell(frame: NSRect(x: 0, y: 0, width: 150, height: 30))
        let sf = NSSearchField(frame: .zero)
        well.embed(sf)
        sf.font = MPG.font(12)
        sf.placeholderString = "搜这个目录"
        sf.target = self
        sf.action = #selector(searchChanged)
        sf.sendsSearchStringImmediately = true
        addSubview(well)
        searchWell = well
        searchField = sf
    }

    required init?(coder: NSCoder) { fatalError("MPFilingBrowserView 不支持 xib") }

    override func layout() {
        super.layout()
        searchWell?.frame = searchRect()
    }

    /// 窗口拉宽 / 缩窄：列数跟着变，滚动位置别停在内容外面
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        scrollY = min(scrollY, maxScroll())
        needsDisplay = true
    }

    @objc private func searchChanged() { setQuery(searchField?.stringValue ?? "") }

    // MARK: 状态

    /// 流水现在只看哪个目录：选了子目录就看子目录，否则看当前所在目录，根上没选就是全部
    var filterLabel: String? {
        if selected >= 0, selected < visibleItems.count { return visibleItems[selected].label }
        return path.isEmpty ? nil : path.joined(separator: "/")
    }

    var filterSource: String? { source.isEmpty ? nil : source }

    private var inspectedItem: MPFItem? {
        (selected >= 0 && selected < visibleItems.count) ? visibleItems[selected] : nil
    }

    private var inspectedURL: URL? { inspectedItem?.url ?? level.url }

    private func inspectedLabel() -> String? {
        if let it = inspectedItem { return it.label }
        return path.isEmpty ? nil : path.joined(separator: "/")
    }

    private func notifyFilter() { onFilter?(filterLabel, filterSource) }

    // MARK: 数据

    /// 后台扫盘，主线程换数据（只读，不动任何文件）
    func reload(records: [FDArchiveRecord]) {
        generation += 1
        let gen = generation
        lastRecords = records
        recordsLoaded = true
        loading = true
        needsDisplay = true
        let label = path.joined(separator: "/")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let side = MPFilingModel.sidebar(records: records)
            let lv = MPFilingModel.level(label: label, records: records)
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                self.apply(side: side, level: lv)
            }
        }
    }

    /// 同步读盘（自检 / 截图用）
    func loadSync(records: [FDArchiveRecord]) {
        generation += 1
        apply(side: MPFilingModel.sidebar(records: records),
              level: MPFilingModel.level(label: path.joined(separator: "/"), records: records))
    }

    /// 直接换数据（自检用）
    func apply(side: [MPFCategory], level lv: MPFLevel) {
        cats = side
        level = lv
        loading = false
        // 数据和所在目录对不上（自检直接换数据）时，以数据为准
        if lv.label != path.joined(separator: "/") {
            path = lv.label.split(separator: "/").map(String.init)
            selected = -1
            scrollY = 0
        }
        rebuildVisible()
        if selected >= visibleItems.count { selected = -1 }
        scrollY = min(scrollY, maxScroll())
        needsDisplay = true
        notifyFilter()
    }

    private func rebuildVisible() {
        let q = query.trimmingCharacters(in: .whitespaces)
        var its = level.items
        if !q.isEmpty { its = its.filter { $0.name.localizedCaseInsensitiveContains(q) } }
        let byName = { (a: MPFItem, b: MPFItem) in a.name.localizedStandardCompare(b.name) == .orderedAscending }
        // 根上是「五大类」，按你自己排的顺序，不重排
        if !level.label.isEmpty {
            switch sort {
            case .name:
                its.sort(by: byName)
            case .files:
                its.sort { $0.files == $1.files ? byName($0, $1) : $0.files > $1.files }
            case .recent:
                let far = Date.distantPast
                its.sort {
                    let a = $0.lastModified ?? far, b = $1.lastModified ?? far
                    return a == b ? byName($0, $1) : a > b
                }
            case .filed:
                its.sort { $0.filed == $1.filed ? byName($0, $1) : $0.filed > $1.filed }
            }
        }
        visibleItems = its
        visibleFiles = q.isEmpty ? level.files : level.files.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    // MARK: 几何（纯函数，自检直接核对）

    private let pad: CGFloat = 8
    private let rowH: CGFloat = 32
    private let cardH: CGFloat = 76
    private let cardGap: CGFloat = 10
    private let fileH: CGFloat = 30

    private var sideW: CGFloat { min(216, max(178, bounds.width * 0.235)) }

    func sideRect() -> NSRect { NSRect(x: 0, y: 0, width: sideW - pad, height: bounds.height) }

    func contentRect() -> NSRect {
        NSRect(x: sideW, y: 0, width: max(bounds.width - sideW - pad, 200), height: bounds.height)
    }

    /// 目录栏第 i 行（0 = 全部目录，1… = 顶层目录）
    func sideRowRect(_ i: Int) -> NSRect {
        let s = sideRect()
        return NSRect(x: s.minX + 6, y: s.minY + 36 + CGFloat(i) * rowH, width: s.width - 12, height: rowH - 2)
    }

    func sourceChipRect(_ i: Int) -> NSRect {
        let s = sideRect()
        let cols = 3
        let gap: CGFloat = 6
        let w = (s.width - 12 - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let y0 = s.minY + 36 + CGFloat(cats.count + 1) * rowH + 34
        return NSRect(x: s.minX + 6 + CGFloat(i % cols) * (w + gap),
                      y: y0 + CGFloat(i / cols) * 30, width: w, height: 24)
    }

    private func toolbarRect() -> NSRect {
        let c = contentRect()
        return NSRect(x: c.minX + 12, y: c.minY + 10, width: c.width - 24, height: 30)
    }

    func sortRect() -> NSRect {
        let t = toolbarRect()
        return NSRect(x: t.maxX - 100, y: t.minY, width: 100, height: 30)
    }

    /// 视图切换的左段（卡片）/ 右段（列表）
    func viewRect(_ list: Bool) -> NSRect {
        let s = sortRect()
        let w: CGFloat = 46
        let x = s.minX - 8 - w * 2
        return NSRect(x: list ? x + w : x, y: s.minY, width: w, height: 30)
    }

    private func searchRect() -> NSRect {
        let v = viewRect(false)
        let w = min(170, max(104, v.minX - toolbarRect().minX - 250))
        return NSRect(x: v.minX - 8 - w, y: v.minY, width: w, height: 30)
    }

    /// 面包屑：[(位置, 标题, 第几层)]；太宽就从前面收起来，前面留一个「…」
    private func crumbLayout() -> [(rect: NSRect, title: String, depth: Int)] {
        let t = toolbarRect()
        let avail = max(searchRect().minX - 10 - t.minX, 60)
        let sepW: CGFloat = 18
        func width(_ s: String, _ last: Bool) -> CGFloat {
            (s as NSString).size(withAttributes: [.font: MPG.font(12.5, last ? .semibold : .regular)]).width + 12
        }
        var parts: [(String, Int, Bool)] = [("全部目录", 0, path.isEmpty)]
        for (i, p) in path.enumerated() { parts.append((p, i + 1, i == path.count - 1)) }
        var total = parts.reduce(0) { $0 + width($1.0, $1.2) } + sepW * CGFloat(max(parts.count - 1, 0))
        var lead = false
        while total > avail && parts.count > 1 {
            let removed = parts.removeFirst()
            total -= width(removed.0, removed.2) + sepW
            lead = true
        }
        crumbLead = lead
        var x = t.minX + (lead ? 22 : 0)
        var out: [(rect: NSRect, title: String, depth: Int)] = []
        for (i, p) in parts.enumerated() {
            let w = width(p.0, p.2)
            out.append((rect: NSRect(x: x, y: t.minY, width: w, height: t.height), title: p.0, depth: p.1))
            x += w
            if i < parts.count - 1 { x += sepW }
        }
        return out
    }

    func infoRect() -> NSRect {
        let c = contentRect()
        return NSRect(x: c.minX + 12, y: c.minY + 50, width: c.width - 24, height: 92)
    }

    func revealRect() -> NSRect? {
        guard inspectedURL != nil else { return nil }
        let i = infoRect()
        return NSRect(x: i.maxX - 12 - 104, y: i.minY + 10, width: 104, height: 28)
    }

    func enterRect() -> NSRect? {
        guard let it = inspectedItem, it.exists, let r = revealRect() else { return nil }
        return NSRect(x: r.minX - 8 - 64, y: r.minY, width: 64, height: 28)
    }

    func listRect() -> NSRect {
        let c = contentRect()
        let y = infoRect().maxY + 10
        return NSRect(x: c.minX + 12, y: y, width: c.width - 24, height: max(c.maxY - 10 - y, 60))
    }

    private var itemH: CGFloat { listMode ? 40 : cardH }

    private var columns: Int { listMode ? 1 : max(1, Int((listRect().width + cardGap) / (196 + cardGap))) }

    private var cardW: CGFloat { (listRect().width - cardGap * CGFloat(columns - 1)) / CGFloat(columns) }

    private func itemsOriginY() -> CGFloat { (listMode && !visibleItems.isEmpty) ? 48 : 26 }

    private func filesHeaderY() -> CGFloat {
        let rows = Int(ceil(Double(visibleItems.count) / Double(columns)))
        let itemsH = rows > 0 ? CGFloat(rows) * (itemH + cardGap) - cardGap : 0
        return itemsOriginY() + itemsH + 14
    }

    private func filesOriginY() -> CGFloat {
        visibleFiles.isEmpty ? filesHeaderY() : filesHeaderY() + 24
    }

    private func contentHeight() -> CGFloat {
        filesOriginY() + CGFloat(visibleFiles.count) * fileH + 6
    }

    private func maxScroll() -> CGFloat { max(0, contentHeight() - listRect().height) }

    func itemRect(_ k: Int) -> NSRect {
        let l = listRect()
        let col = k % columns, row = k / columns
        return NSRect(x: l.minX + CGFloat(col) * (cardW + cardGap),
                      y: l.minY + itemsOriginY() + CGFloat(row) * (itemH + cardGap) - scrollY,
                      width: cardW, height: itemH)
    }

    func fileRect(_ k: Int) -> NSRect {
        let l = listRect()
        return NSRect(x: l.minX, y: l.minY + filesOriginY() + CGFloat(k) * fileH - scrollY,
                      width: l.width, height: fileH - 2)
    }

    func createRect() -> NSRect? {
        guard !path.isEmpty, !level.exists, !loading else { return nil }
        let l = listRect()
        return NSRect(x: l.minX + (l.width - 132) / 2, y: l.minY + 76, width: 132, height: 32)
    }

    func hit(at p: NSPoint) -> Hit {
        if sideRect().contains(p) {
            if sideRowRect(0).contains(p) { return .sideRoot }
            for i in cats.indices where sideRowRect(i + 1).contains(p) { return .sideCat(i) }
            for i in Self.sources.indices where sourceChipRect(i).contains(p) { return .source(i) }
            return .none
        }
        guard contentRect().contains(p) else { return .none }
        if toolbarRect().contains(p) {
            for s in crumbLayout() where s.rect.contains(p) { return .crumb(s.depth) }
            if sortRect().contains(p) { return .sort }
            if viewRect(false).contains(p) { return .viewCards }
            if viewRect(true).contains(p) { return .viewList }
            return .none
        }
        if infoRect().contains(p) {
            if let r = revealRect(), r.contains(p) { return .reveal }
            if let r = enterRect(), r.contains(p) { return .enter }
            return .info
        }
        if listRect().contains(p) {
            if let r = createRect(), r.contains(p) { return .create }
            for k in visibleItems.indices where itemRect(k).contains(p) { return .card(k) }
            for k in visibleFiles.indices where fileRect(k).contains(p) { return .file(k) }
            return .content
        }
        return .content
    }

    /// 拖一条记录过来：落在哪个归宿上（流水写法）；落不到任何东西上返回 nil
    func dropLabel(at p: NSPoint) -> String? {
        switch hit(at: p) {
        case .sideCat(let i): return cats[i].name
        case .card(let k): return visibleItems[k].label
        case .crumb(let d): return d == 0 ? nil : path.prefix(d).joined(separator: "/")
        case .info: return inspectedLabel()
        case .content: return path.isEmpty ? nil : path.joined(separator: "/")
        default: return nil
        }
    }

    private func isDropTarget(_ h: Hit) -> Bool {
        switch h {
        case .sideCat, .card, .info, .content: return true
        case .crumb(let d): return d > 0
        default: return false
        }
    }

    // MARK: 动作

    /// 换到另一个目录（流水写法的各段）
    func navigate(to newPath: [String]) {
        path = newPath
        selected = -1
        scrollY = 0
        hovered = .none
        dropHit = .none
        level = MPFLevel(label: newPath.joined(separator: "/"),
                         name: newPath.last ?? "全部目录",
                         exists: MPFilingModel.realURL(forLabel: newPath.joined(separator: "/")) != nil)
        loading = true
        rebuildVisible()
        needsDisplay = true
        notifyFilter()
        // 豆包（办公模式）· 2026-12-16：流水是空的也要读盘 —— 原来写成「有流水才读」，
        // 真实流水为空时进任何目录都停在「正在读取…」
        if recordsLoaded { reload(records: lastRecords) }
    }

    func goUp() {
        guard !path.isEmpty else { return }
        navigate(to: Array(path.dropLast()))
    }

    func select(_ k: Int) {
        guard k >= 0, k < visibleItems.count else { return }
        selected = k
        needsDisplay = true
        notifyFilter()
    }

    func deselect() {
        guard selected != -1 else { return }
        selected = -1
        needsDisplay = true
        notifyFilter()
    }

    func enter(_ k: Int) {
        guard k >= 0, k < visibleItems.count, visibleItems[k].exists else { return }
        navigate(to: path + [visibleItems[k].name])
    }

    func enterSelected() {
        if selected >= 0 { enter(selected) }
    }

    /// 筛选全部放掉：回到「全部目录」、来源选「全部」
    func resetFilter() {
        source = ""
        navigate(to: [])
    }

    func setSource(_ s: String) {
        guard source != s else { return }
        source = s
        needsDisplay = true
        notifyFilter()
    }

    func setQuery(_ q: String) {
        guard query != q else { return }
        query = q
        selected = -1
        scrollY = 0
        rebuildVisible()
        needsDisplay = true
        notifyFilter()
    }

    func cycleSort() {
        let all = MPFilingSort.allCases
        setSort(all[(all.firstIndex(of: sort).map { $0 + 1 } ?? 0) % all.count])
    }

    func setSort(_ s: MPFilingSort) {
        guard sort != s else { return }
        sort = s
        UserDefaults.standard.set(s.rawValue, forKey: "filing.sort")
        selected = -1
        rebuildVisible()
        needsDisplay = true
    }

    func setListMode(_ b: Bool) {
        guard listMode != b else { return }
        listMode = b
        UserDefaults.standard.set(b, forKey: "filing.listMode")
        selected = -1
        scrollY = 0
        rebuildVisible()
        needsDisplay = true
    }

    func click(at p: NSPoint) {
        switch hit(at: p) {
        case .sideRoot: navigate(to: [])
        case .sideCat(let i): navigate(to: [cats[i].name])
        case .source(let i): setSource(Self.sources[i])
        case .crumb(let d): navigate(to: Array(path.prefix(d)))
        case .card(let k): select(k)
        case .viewCards: setListMode(false)
        case .viewList: setListMode(true)
        case .sort: cycleSort()
        case .reveal: if let u = inspectedURL { onReveal?(u) }
        case .enter: enterSelected()
        case .create: onCreate?(path.first ?? "")
        case .content, .info: deselect()
        default: break
        }
    }

    func doubleClick(at p: NSPoint) {
        switch hit(at: p) {
        case .card(let k): enter(k)
        case .file(let k):
            guard let u = level.url, k < visibleFiles.count else { return }
            onOpenFile?(u.appendingPathComponent(visibleFiles[k].name))
        default: break
        }
    }

    private func afterMove() {
        if selected >= 0 {
            let r = itemRect(selected), l = listRect()
            if r.minY < l.minY { scrollY = max(0, scrollY - (l.minY - r.minY) - 8) }
            if r.maxY > l.maxY { scrollY = min(maxScroll(), scrollY + (r.maxY - l.maxY) + 8) }
        }
        needsDisplay = true
        notifyFilter()
    }

    /// 方向键 / 回车 / 空格 / 退格 / Esc
    func key(code: UInt16) {
        let n = visibleItems.count
        switch code {
        case 125:                                  // ↓
            guard n > 0 else { return }
            selected = selected < 0 ? 0 : min(n - 1, selected + columns)
            afterMove()
        case 126:                                  // ↑
            guard n > 0 else { return }
            selected = selected < 0 ? 0 : max(0, selected - columns)
            afterMove()
        case 124:                                  // →
            guard n > 0 else { return }
            selected = selected < 0 ? 0 : min(n - 1, selected + 1)
            afterMove()
        case 123:                                  // ←
            guard n > 0 else { return }
            selected = selected <= 0 ? 0 : selected - 1
            afterMove()
        case 36, 76, 49:                           // 回车 / 小键盘回车 / 空格
            enterSelected()
        case 51, 117:                              // 退格 / 删除
            goUp()
        case 53:                                   // Esc
            deselect()
        default:
            break
        }
    }

    func scroll(dx: CGFloat, dy: CGFloat, precise: Bool) {
        let step = precise ? dy : dy * 28
        scrollY = min(max(0, scrollY - step), maxScroll())
        needsDisplay = true
    }

    // MARK: 事件

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        downPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downPoint = nil }
        let p = convert(event.locationInWindow, from: nil)
        guard let d = downPoint, hypot(p.x - d.x, p.y - d.y) < 4 else { return }
        if event.clickCount >= 2 { doubleClick(at: p) } else { click(at: p) }
    }

    override func mouseMoved(with event: NSEvent) {
        let h = hit(at: convert(event.locationInWindow, from: nil))
        if h != hovered {
            hovered = h
            needsDisplay = true
            switch h {
            case .none, .content, .info: NSCursor.arrow.set()
            default: NSCursor.pointingHand.set()
            }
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
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "f" {
            window?.makeFirstResponder(searchField)
            return
        }
        switch event.keyCode {
        case 123, 124, 125, 126, 36, 76, 49, 51, 117, 53:
            key(code: event.keyCode)
        default:
            super.keyDown(with: event)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }

    private func updateDrop(_ sender: NSDraggingInfo) -> NSDragOperation {
        let h = hit(at: convert(sender.draggingLocation, from: nil))
        let ok = isDropTarget(h) && dropLabel(at: convert(sender.draggingLocation, from: nil)) != nil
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

    // MARK: 绘制

    override func draw(_ dirtyRect: NSRect) {
        drawSidebar()
        drawContent()
    }

    private func pillR(_ h: CGFloat) -> CGFloat { MPDawn.on ? min(8, h / 3) : h / 2 }

    private func fillRound(_ r: NSRect, _ fill: NSColor, _ stroke: NSColor?, _ radius: CGFloat) {
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        fill.setFill()
        p.fill()
        if let s = stroke, s.alphaComponent > 0 {
            s.setStroke()
            p.lineWidth = 1
            p.stroke()
        }
    }

    private func strokeRound(_ r: NSRect, _ color: NSColor, _ width: CGFloat, _ radius: CGFloat) {
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        color.setStroke()
        p.lineWidth = width
        p.stroke()
    }

    private func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ color: NSColor) {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x0, y: y0))
        p.line(to: NSPoint(x: x1, y: y1))
        color.setStroke()
        p.lineWidth = 1
        p.stroke()
    }

    @discardableResult
    private func drawText(_ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ font: NSFont, _ color: NSColor,
                          align: NSTextAlignment = .left, h: CGFloat? = nil) -> CGFloat {
        let ps = NSMutableParagraphStyle()
        ps.alignment = align
        ps.lineBreakMode = .byTruncatingTail
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: ps])
        a.draw(in: NSRect(x: x, y: y, width: max(w, 1), height: h ?? font.pointSize * 1.4))
        return a.size().width
    }

    private static let mdFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f
    }()

    private func rel(_ d: Date?) -> String {
        guard let d else { return "—" }
        let s = Date().timeIntervalSince(d)
        if s < 60 { return "刚刚" }
        if s < 3600 { return "\(Int(s / 60)) 分钟前" }
        if s < 86400 { return "\(Int(s / 3600)) 小时前" }
        if s < 86400 * 30 { return "\(Int(s / 86400)) 天前" }
        return Self.mdFormatter.string(from: d)
    }

    private func catColor(_ i: Int) -> NSColor {
        let cs: [NSColor] = [MPG.accent, MPG.cyan, MPG.violet, MPG.amber, MPG.green]
        return cs[((i % cs.count) + cs.count) % cs.count]
    }

    private func color(forLabel label: String) -> NSColor {
        let first = label.split(separator: "/").first.map(String.init) ?? ""
        return catColor(FDLayout.categories.firstIndex { $0.name == first } ?? 0)
    }

    private func prettyPath(_ p: String) -> String {
        let home = NSHomeDirectory()
        return p.hasPrefix(home) ? "~" + String(p.dropFirst(home.count)) : p
    }

    /// 路径太长就从前面收：保留后面几层，前面加「…/」
    private func fitPath(_ p: String, _ font: NSFont, _ width: CGFloat) -> String {
        func w(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
        if w(p) <= width { return p }
        var parts = p.split(separator: "/").map(String.init)
        while parts.count > 1, w("…/" + parts.joined(separator: "/")) > width { parts.removeFirst() }
        return "…/" + parts.joined(separator: "/")
    }

    /// 文件夹小图标：先画标签再画盒身，盒身盖住标签的下半截
    private func folderGlyph(_ r: NSRect, _ c: NSColor, dashed: Bool) {
        let tab = NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: r.width * 0.48, height: r.height * 0.5),
                               xRadius: 3, yRadius: 3)
        let body = NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY + r.height * 0.18, width: r.width, height: r.height * 0.82),
                                xRadius: 4, yRadius: 4)
        c.withAlphaComponent(0.20).setFill()
        tab.fill()
        body.fill()
        if dashed {
            let dash: [CGFloat] = [3, 2]
            tab.setLineDash(dash, count: 2, phase: 0)
            body.setLineDash(dash, count: 2, phase: 0)
        }
        c.setStroke()
        tab.lineWidth = 1.2
        body.lineWidth = 1.2
        tab.stroke()
        body.stroke()
    }

    private func fileGlyph(_ r: NSRect, _ c: NSColor) {
        let p = NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2)
        c.withAlphaComponent(0.10).setFill()
        p.fill()
        c.setStroke()
        p.lineWidth = 1
        p.stroke()
        line(r.minX + 3, r.minY + r.height * 0.36, r.maxX - 3, r.minY + r.height * 0.36, c)
        line(r.minX + 3, r.minY + r.height * 0.62, r.maxX - 5, r.minY + r.height * 0.62, c)
    }

    private func drawButton(_ r: NSRect, _ title: String, _ hover: Bool) {
        fillRound(r, hover ? MPG.buttonFillHi : MPG.buttonFill, MPG.buttonStroke, pillR(r.height))
        drawText(title, r.minX, r.midY - 7.5, r.width, MPG.font(11.5, .medium), MPG.text, align: .center, h: 15)
    }

    private func dropTag(_ r: NSRect) {
        let w: CGFloat = 66
        let tr = NSRect(x: r.maxX - w - 6, y: r.minY + 6, width: w, height: 18)
        fillRound(tr, MPG.accent, nil, 9)
        drawText("改判到这里", tr.minX, tr.midY - 7, tr.width, MPG.font(10, .semibold), MPG.onAccent, align: .center, h: 14)
    }

    // ── 目录栏 ──

    private func drawSidebar() {
        let s = sideRect()
        fillRound(s, MPG.card, MPG.hair, MPG.rCard)
        drawText("目录", s.minX + 14, s.minY + 13, s.width - 28, MPG.font(11, .semibold), MPG.text3, h: 15)
        drawSideRow(0, title: "全部目录", color: nil, count: cats.reduce(0) { $0 + $1.subCount },
                    current: path.isEmpty, hover: hovered == .sideRoot, drop: false, missing: false)
        for i in cats.indices {
            let c = cats[i]
            drawSideRow(i + 1, title: c.name, color: catColor(i), count: c.subCount,
                        current: path.first == c.name, hover: hovered == .sideCat(i),
                        drop: dropHit == .sideCat(i), missing: !c.exists)
        }
        let cy = sourceChipRect(0).minY
        line(s.minX + 12, cy - 30, s.maxX - 12, cy - 30, MPG.line)
        drawText("来源", s.minX + 14, cy - 22, s.width - 28, MPG.font(11, .semibold), MPG.text3, h: 15)
        for i in Self.sources.indices { drawSourceChip(i) }
        drawText("点目录或卡片，\n右边就只看它的归位记录；\n拖记录到目录或卡片上 = 改判。",
                 s.minX + 14, s.maxY - 76, s.width - 24, MPG.font(10.5), MPG.text3, h: 46)
    }

    private func drawSideRow(_ i: Int, title: String, color: NSColor?, count: Int,
                             current: Bool, hover: Bool, drop: Bool, missing: Bool) {
        let r = sideRowRect(i)
        if current { fillRound(r, MPG.pill, MPG.hair, 9) }
        else if hover { fillRound(r, MPG.rowHover, nil, 9) }
        if drop { strokeRound(r.insetBy(dx: 1, dy: 1), MPG.accent, 2, 9) }
        let midY = r.midY
        if let c = color {
            c.setFill()
            NSBezierPath(ovalIn: NSRect(x: r.minX + 12, y: midY - 4.5, width: 9, height: 9)).fill()
        } else {
            for k in 0..<3 {
                let rr = NSRect(x: r.minX + 10 + CGFloat(k) * 2.5, y: midY - 6 + CGFloat(k) * 3.5, width: 13, height: 7)
                let p = NSBezierPath(roundedRect: rr, xRadius: 2, yRadius: 2)
                MPG.text2.withAlphaComponent(0.14 + CGFloat(k) * 0.12).setFill()
                p.fill()
                MPG.text2.setStroke()
                p.lineWidth = 1
                p.stroke()
            }
        }
        drawText(title, r.minX + 30, midY - 8.5, r.width - 30 - 44, MPG.font(12.5, current ? .semibold : .regular),
                 MPG.text, h: 17)
        if missing {
            drawText("未建", r.maxX - 12 - 40, midY - 7.5, 40, MPG.font(10.5, .medium), MPG.amber, align: .right, h: 15)
        } else {
            drawText("\(count)", r.maxX - 12 - 40, midY - 7.5, 40, MPG.font(10.5), MPG.text3, align: .right, h: 15)
        }
    }

    private func drawSourceChip(_ i: Int) {
        let r = sourceChipRect(i)
        let on = source == Self.sources[i]
        if on { fillRound(r, MPG.pill, MPG.hair, pillR(r.height)) }
        else { fillRound(r, hovered == .source(i) ? MPG.rowHover : MPG.well, nil, pillR(r.height)) }
        drawText(Self.sourceNames[i], r.minX, r.midY - 7.5, r.width, MPG.font(11, on ? .semibold : .regular),
                 on ? MPG.text : MPG.text2, align: .center, h: 15)
    }

    // ── 内容区 ──

    private func drawContent() {
        let c = contentRect()
        fillRound(c, MPG.card, MPG.hair, MPG.rCard)
        drawToolbar()
        drawInfo()
        drawListing()
        if dropHit == .content { strokeRound(c.insetBy(dx: 1.5, dy: 1.5), MPG.accent, 2, MPG.rCard) }
    }

    private func drawToolbar() {
        let crumbs = crumbLayout()
        if crumbLead { drawText("…", toolbarRect().minX, toolbarRect().midY - 9, 20, MPG.font(12.5), MPG.text3, h: 18) }
        for s in crumbs {
            let last = s.depth == path.count
            if hovered == .crumb(s.depth) { fillRound(s.rect, MPG.rowHover, nil, 7) }
            if dropHit == .crumb(s.depth) { strokeRound(s.rect.insetBy(dx: 0.75, dy: 3), MPG.accent, 1.5, 7) }
            drawText(s.title, s.rect.minX, s.rect.midY - 8.5, s.rect.width,
                     MPG.font(12.5, last ? .semibold : .regular), last ? MPG.text : MPG.text2, align: .center, h: 17)
        }
        if crumbs.count > 1 {
            for i in 0..<(crumbs.count - 1) {
                drawText("›", crumbs[i].rect.maxX, crumbs[i].rect.midY - 9, 18, MPG.font(12.5), MPG.text3, align: .center, h: 18)
            }
        }
        let sr = sortRect()
        fillRound(sr, hovered == .sort ? MPG.buttonFillHi : MPG.buttonFill, MPG.buttonStroke, pillR(sr.height))
        drawText("排序 · \(sort.title)", sr.minX, sr.midY - 7.5, sr.width, MPG.font(11, .medium), MPG.text, align: .center, h: 15)
        let a = viewRect(false), b = viewRect(true)
        fillRound(NSRect(x: a.minX, y: a.minY, width: b.maxX - a.minX, height: a.height), MPG.well, nil, pillR(a.height))
        let segs: [(NSRect, Bool, Bool, String)] = [(a, !listMode, hovered == .viewCards, "卡片"),
                                                    (b, listMode, hovered == .viewList, "列表")]
        for (r, on, hov, title) in segs {
            let rr = r.insetBy(dx: 2, dy: 2)
            if on { fillRound(rr, MPG.pill, MPG.hair, pillR(rr.height)) }
            else if hov { fillRound(rr, MPG.rowHover, nil, pillR(rr.height)) }
            drawText(title, r.minX, r.midY - 7.5, r.width, MPG.font(11, on ? .semibold : .regular),
                     on ? MPG.text : MPG.text2, align: .center, h: 15)
        }
    }

    private func drawInfo() {
        let r = infoRect()
        fillRound(r, MPG.well, nil, 12)
        if dropHit == .info { strokeRound(r.insetBy(dx: 1, dy: 1), MPG.accent, 2, 12) }
        let it = inspectedItem
        let name = it?.name ?? level.name
        let exists = it?.exists ?? level.exists
        let label = it?.label ?? level.label
        let url = it?.url ?? level.url
        folderGlyph(NSRect(x: r.minX + 14, y: r.minY + 12, width: 34, height: 26), color(forLabel: label), dashed: !exists)
        let rightW: CGFloat = 190
        drawText(name + (exists ? "" : "（还没建）"), r.minX + 60, r.minY + 8, r.width - 60 - rightW,
                 MPG.font(14, .semibold), MPG.text, h: 20)
        let pathText = url.map { fitPath(prettyPath($0.path), MPG.mono(10.5), r.width - 60 - rightW) }
            ?? "桌面下的 \(cats.count) 个顶层目录"
        drawText(pathText, r.minX + 60, r.minY + 30, r.width - 60 - rightW, MPG.mono(10.5), MPG.text3, h: 14)

        var pills: [String] = []
        if label.isEmpty {
            pills.append("顶层目录 \(cats.count)")
        } else if exists {
            let f = it?.files ?? level.files.count
            let d = it?.folders ?? level.items.count
            pills.append("文件 \(f < 0 ? "…" : "\(f)")" + ((it?.truncated ?? level.filesTruncated) ? "+" : ""))
            pills.append("子目录 \(d < 0 ? "…" : "\(d)")")
        }
        let filed = it?.filed ?? level.filed
        let auto = it?.auto ?? level.auto
        let manual = it?.manual ?? level.manual
        pills.append(filed > 0 ? "归位 \(filed) · 自动 \(auto) · 手动 \(manual)" : "还没归位过")
        var x = r.minX + 60
        for p in pills {
            let w = (p as NSString).size(withAttributes: [.font: MPG.font(10.5, .medium)]).width + 18
            let pr = NSRect(x: x, y: r.minY + 48, width: w, height: 20)
            fillRound(pr, MPG.card, MPG.hair, pillR(20))
            drawText(p, pr.minX, pr.midY - 7, pr.width, MPG.font(10.5, .medium), MPG.text2, align: .center, h: 14)
            x += w + 6
        }

        var recent = ""
        if label.isEmpty {
            if let rec = level.recentRecords.first {
                recent = "最近归位  \(FDTags.plainName(rec.file)) → \(rec.to) · \(rec.source) · \(rel(rec.time))"
            } else {
                recent = "还没有归位记录"
            }
        } else if let f = (it?.recentFiles ?? level.files).first {
            let names = (it?.recentFiles ?? level.files).prefix(5).map { $0.name }.joined(separator: " · ")
            recent = "最近文件  \(names)  （\(rel(f.date))）"
        } else {
            recent = exists ? "这个目录里还没有文件" : "点下面的按钮建出来"
        }
        drawText(recent, r.minX + 14, r.minY + 72, r.width - 28, MPG.font(11), MPG.text2, h: 15)

        if let rr = revealRect() { drawButton(rr, "在访达里打开", hovered == .reveal) }
        if let er = enterRect() { drawButton(er, "进入 ›", hovered == .enter) }
    }

    private func drawListing() {
        let l = listRect()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: l).addClip()
        defer { NSGraphicsContext.restoreGraphicsState() }

        if loading {
            drawText("正在读取…", l.minX, l.minY + 40, l.width, MPG.font(12), MPG.text3, align: .center, h: 17)
            return
        }
        if !level.exists {
            drawText("「\(level.name)」这个目录还不存在", l.minX, l.minY + 34, l.width, MPG.font(13, .medium),
                     MPG.text2, align: .center, h: 19)
            if let cr = createRect() { drawButton(cr, "建这个目录", hovered == .create) }
            return
        }
        let oy = l.minY - scrollY
        drawText("子目录 · \(visibleItems.count)", l.minX + 2, oy + 4, 240, MPG.font(11, .semibold), MPG.text3, h: 15)
        if visibleItems.isEmpty {
            drawText(query.isEmpty ? "这个目录下还没有子目录" : "没有名字里带「\(query)」的子目录",
                     l.minX, oy + 40, l.width, MPG.font(12), MPG.text3, align: .center, h: 17)
        } else if listMode {
            drawListHeader(oy + 26)
        }
        for k in visibleItems.indices {
            if listMode { drawItemRow(k) } else { drawItemCard(k) }
        }
        if !visibleFiles.isEmpty {
            let fy = l.minY + filesHeaderY() - scrollY
            drawText("本层文件 · \(visibleFiles.count)" + (level.filesTruncated ? "+" : ""),
                     l.minX + 2, fy + 4, 240, MPG.font(11, .semibold), MPG.text3, h: 15)
            for k in visibleFiles.indices { drawFileRow(k) }
        }
        let ms = maxScroll()
        if ms > 0 {
            let ch = contentHeight()
            let th = max(28, l.height * l.height / max(ch, 1))
            let ty = l.minY + (scrollY / ms) * (l.height - th)
            fillRound(NSRect(x: l.maxX - 4, y: ty, width: 4, height: th), MPG.text3.withAlphaComponent(0.35), nil, 2)
        }
    }

    private func drawItemCard(_ k: Int) {
        let it = visibleItems[k]
        let r = itemRect(k)
        let sel = selected == k, hov = hovered == .card(k), drop = dropHit == .card(k)
        fillRound(r, (sel || hov) ? MPG.cardHi : MPG.card, MPG.hair, 12)
        if sel { strokeRound(r.insetBy(dx: 0.75, dy: 0.75), MPG.accent, 1.5, 12) }
        if drop {
            strokeRound(r.insetBy(dx: 1, dy: 1), MPG.accent, 2, 12)
            dropTag(r)
        }
        folderGlyph(NSRect(x: r.minX + 12, y: r.minY + 12, width: 26, height: 20), color(forLabel: it.label), dashed: !it.exists)
        drawText(it.name, r.minX + 46, r.minY + 10, r.width - 58, MPG.font(13, .medium), MPG.text, h: 18)
        let line2: String
        if !it.exists { line2 = "还没建这个目录" }
        else if it.files < 0 { line2 = "…" }
        else { line2 = "\(it.files) 个文件\(it.truncated ? "+" : "") · \(it.folders) 个子目录" }
        drawText(line2, r.minX + 46, r.minY + 30, r.width - 58, MPG.font(11), MPG.text2, h: 15)
        let line3: String
        if it.filed > 0 { line3 = "归位 \(it.filed) 次 · \(rel(it.lastFiled))" }
        else if let m = it.lastModified, it.exists { line3 = "还没归位过 · \(rel(m))改动" }
        else { line3 = "还没归位过" }
        drawText(line3, r.minX + 12, r.minY + 53, r.width - 24, MPG.font(10.5), MPG.text3, h: 15)
    }

    /// 列表视图的列位置：名称 / 文件 / 子目录 / 归位 / 最近改动
    private func listColumns(_ w: CGFloat) -> [CGFloat] { [w * 0.60, w * 0.72, w * 0.84, w - 12] }

    private func drawListHeader(_ y: CGFloat) {
        let l = listRect()
        let xs = listColumns(l.width)
        let titles = ["文件", "子目录", "归位", "最近改动"]
        for (i, t) in titles.enumerated() {
            drawText(t, l.minX + xs[i] - 70, y, 70, MPG.font(10.5), MPG.text3, align: .right, h: 15)
        }
    }

    private func drawItemRow(_ k: Int) {
        let it = visibleItems[k]
        let r = itemRect(k)
        let sel = selected == k, hov = hovered == .card(k), drop = dropHit == .card(k)
        if sel { fillRound(r, MPG.pill, MPG.hair, 9) }
        else if hov { fillRound(r, MPG.rowHover, nil, 9) }
        if drop {
            strokeRound(r.insetBy(dx: 1, dy: 1), MPG.accent, 2, 9)
            dropTag(r)
        }
        folderGlyph(NSRect(x: r.minX + 10, y: r.midY - 8, width: 20, height: 16), color(forLabel: it.label), dashed: !it.exists)
        drawText(it.name, r.minX + 38, r.midY - 8.5, r.width * 0.60 - 44, MPG.font(12.5, sel ? .semibold : .regular),
                 MPG.text, h: 17)
        let xs = listColumns(r.width)
        let cells = [it.files < 0 ? "…" : "\(it.files)", it.folders < 0 ? "…" : "\(it.folders)",
                     it.filed > 0 ? "\(it.filed)" : "—", it.exists ? rel(it.lastModified) : "未建"]
        for (i, c) in cells.enumerated() {
            drawText(c, r.minX + xs[i] - 70, r.midY - 7.5, 70, MPG.font(11), i == 3 ? MPG.text3 : MPG.text2, align: .right, h: 15)
        }
    }

    private func drawFileRow(_ k: Int) {
        let f = visibleFiles[k]
        let r = fileRect(k)
        if hovered == .file(k) { fillRound(r, MPG.rowHover, nil, 8) }
        fileGlyph(NSRect(x: r.minX + 10, y: r.midY - 8, width: 13, height: 16), MPG.text3)
        drawText(f.name, r.minX + 32, r.midY - 8, r.width - 32 - 96, MPG.font(12), MPG.text, h: 16)
        drawText(rel(f.date), r.maxX - 10 - 80, r.midY - 7.5, 80, MPG.font(10.5), MPG.text3, align: .right, h: 15)
    }
}

// MARK: - 三栏容器（豆包（办公模式）· 2026-12-16）

/// 归位页的三栏：左边目录浏览器固定占 63%，右边「统计 + 筛选条 + 流水」占剩下的。
/// 不能靠 autoresizingMask —— 它只保边距：窗口比建的时候宽（宫殿会记住上次的大小），
/// 浏览器就按「右边距不变」变宽，压到右栏上。这里按比例摆，窗口多大都不互相压。
final class MPFilingColumns: NSView {
    var ratio: CGFloat = 0.63
    var statsHeight: CGFloat = 0
    var barHeight: CGFloat = 0
    /// 豆包（办公模式）· 2026-12-17：左栏顶上那条监视目录设置的高度（0 = 没有）
    var watchHeight: CGFloat = 0
    weak var browser: NSView?
    weak var stats: NSView?
    weak var bar: NSView?
    weak var scroll: NSView?
    weak var watch: NSView?

    override func resizeSubviews(withOldSize oldSize: NSSize) { place() }

    override func layout() {
        super.layout()
        place()
    }

    private func place() {
        let b = bounds
        guard b.width > 1, b.height > 1 else { return }
        let rw = (b.width * ratio).rounded()
        let right = max(0, b.width - rw)
        let wh = min(watchHeight, max(0, b.height - 120))
        watch?.frame = NSRect(x: 0, y: b.height - wh, width: rw, height: wh)
        watch?.isHidden = wh <= 0
        browser?.frame = NSRect(x: 0, y: 0, width: rw, height: max(0, b.height - wh))
        stats?.frame = NSRect(x: rw, y: b.height - statsHeight, width: right, height: statsHeight)
        bar?.frame = NSRect(x: rw, y: b.height - statsHeight - barHeight, width: right, height: barHeight)
        scroll?.frame = NSRect(x: rw, y: 0, width: right, height: max(0, b.height - statsHeight - barHeight))
    }
}

// MARK: - 离线自检（豆包（办公模式）· 2026-12-16）

/// 归位页目录浏览器自检：临时归档根 + 临时流水（`FILEDROP_LAYOUT_ROOT` / `FILEDROP_ARCHIVE_FILE`），不动真实数据
enum MPFilingBrowserSelfTest {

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
            拒绝运行 --filing-browser-test：\(why.joined(separator: "；"))。
            这项自检会在归档根里造目录、写归档流水，必须先指向临时目录（放家目录下，别放 /tmp）：
              D=$(mktemp -d "$HOME/.kc_test.XXXXXX"); mkdir -p "$D/state" "$D/vault" "$D/shots"
              FILEDROP_LAYOUT_ROOT="$D/vault" FILEDROP_ARCHIVE_FILE="$D/state/archive.jsonl" \\
              KuroCat --filing-browser-test "$D/shots"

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
        let deep = a.appendingPathComponent("硬件资料")
        for d in [a, b, skip, h, deep] {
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
        put("datasheet.pdf", deep, 60)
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
        let records = FDArchiveLog.all()
        let side = MPFilingModel.sidebar(records: records)
        ok("目录栏：类别数对得上", side.count == cats.count)
        guard side.count == cats.count else { return false }
        ok("目录栏：类别一存在、2 个子目录（跳过目录不算）、本层 1 个文件",
           side[0].exists && side[0].subCount == 2 && side[0].filesHere == 1)
        ok("目录栏：类别一归位 4 次 · 自动 2 · 手动 2", side[0].filed == 4 && side[0].auto == 2 && side[0].manual == 2)
        ok("目录栏：类别二 1 个子目录 · 归位 1 次", side[1].subCount == 1 && side[1].filed == 1)
        ok("目录栏：不存在的类别标成不存在", side.last?.exists == false)

        let top = MPFilingModel.level(label: "", records: records)
        ok("根：每个类别一张卡", top.items.count == cats.count && top.items[0].folders == 2 && top.items[0].filed == 4)
        ok("根：归位合计 5 次", top.filed == 5 && top.recentRecords.first?.file == "旧.pdf")

        let lv0 = MPFilingModel.level(label: c0.name, records: records)
        ok("类别一：两个子目录按名称排", lv0.exists && lv0.items.map { $0.name } == ["1-禾苗", "2-BBPOS"])
        ok("类别一：本层 1 个文件", lv0.files.map { $0.name } == ["顶层.txt"])
        let s0 = lv0.items[0]
        ok("子目录：2 个文件 · 1 个子目录", s0.files == 2 && s0.folders == 1)
        ok("子目录：归位 3 次（含下一层）· 自动 1 · 手动 2", s0.filed == 3 && s0.auto == 1 && s0.manual == 2)
        ok("子目录：最近文件新的在前", s0.recentFiles.first?.name == "新.md" && s0.recentFiles.count == 2)
        ok("子目录：流水新的在前", s0.recentRecords.first?.file == "旧.pdf" && s0.recentRecords.count == 3)
        ok("子目录：归宿写法是显示名/子目录", s0.label == "\(c0.name)/1-禾苗")
        ok("子目录：真实目录用真实目录名", s0.url.path == a.path)

        let lv1 = MPFilingModel.level(label: s0.label, records: records)
        ok("再进一层：子目录 1 个 · 文件 2 个", lv1.items.map { $0.name } == ["硬件资料"] && lv1.files.map { $0.name } == ["新.md", "旧.pdf"])
        ok("再进一层：归位还是 3 次", lv1.filed == 3 && lv1.items[0].filed == 1)
        let lv2 = MPFilingModel.level(label: "\(s0.label)/硬件资料", records: records)
        ok("第三层：只有 1 个文件、没有子目录", lv2.files.map { $0.name } == ["datasheet.pdf"] && lv2.items.isEmpty)
        let missing = MPFilingModel.level(label: cats[cats.count - 1].name, records: records)
        ok("不存在的类别：exists=false、没有子目录", !missing.exists && missing.items.isEmpty && missing.files.isEmpty)
        ok("归宿写法 → 真实目录（显示名 ≠ 目录名）",
           MPFilingModel.realURL(forLabel: "\(c0.name)/1-禾苗/硬件资料")?.path == deep.path)
        ok("不认识的类别解析不出来", MPFilingModel.realURL(forLabel: "没有这个类别/x") == nil)
        ok("是不是落在目录里（含下级）",
           MPFilingModel.isUnder("\(c0.name)/1-禾苗/硬件资料", "\(c0.name)/1-禾苗")
           && MPFilingModel.isUnder("\(c0.name)/1-禾苗", "\(c0.name)")
           && !MPFilingModel.isUnder("\(c0.name)/1-禾苗", "\(c1.name)")
           && !MPFilingModel.isUnder("\(c0.name)X", "\(c0.name)"))

        // ── 视图 ──
        let v = MPFilingBrowserView(frame: NSRect(x: 0, y: 0, width: 860, height: 760))
        v.setListMode(false)
        v.setSort(.name)
        v.apply(side: side, level: top)
        var filters: [(String?, String?)] = []
        v.onFilter = { filters.append(($0, $1)) }
        ok("根：停在全部目录、没有选中", v.path.isEmpty && v.selected == -1 && v.filterLabel == nil)
        ok("根：5 类卡片都在", v.visibleItems.count == cats.count)
        ok("目录栏：点得到「全部目录」和每个类别",
           v.hit(at: NSPoint(x: v.sideRowRect(0).midX, y: v.sideRowRect(0).midY)) == .sideRoot
           && v.hit(at: NSPoint(x: v.sideRowRect(1).midX, y: v.sideRowRect(1).midY)) == .sideCat(0))
        let r0 = v.itemRect(0), r1 = v.itemRect(1)
        ok("根：点得到类别卡、卡片互不重叠", v.hit(at: NSPoint(x: r0.midX, y: r0.midY)) == .card(0) && !r0.intersects(r1))
        ok("根：拖到类别卡 = 改判到这个大类", v.dropLabel(at: NSPoint(x: r0.midX, y: r0.midY)) == c0.name)
        ok("根：拖到目录栏的类别 = 改判到这个大类",
           v.dropLabel(at: NSPoint(x: v.sideRowRect(2).midX, y: v.sideRowRect(2).midY)) == c1.name)
        ok("根：拖到空白处不算", v.dropLabel(at: NSPoint(x: v.listRect().midX, y: v.listRect().maxY - 6)) == nil)
        ok("根：拖到「全部目录」上不算", v.dropLabel(at: NSPoint(x: v.sideRowRect(0).midX, y: v.sideRowRect(0).midY)) == nil)

        v.click(at: NSPoint(x: r0.midX, y: r0.midY))
        ok("点类别卡 → 选中，右边只看这个类别", v.selected == 0 && v.filterLabel == c0.name && filters.last?.0 == c0.name)
        ok("选中后有「进入」和「在访达里打开」",
           v.hit(at: NSPoint(x: v.enterRect()!.midX, y: v.enterRect()!.midY)) == .enter
           && v.hit(at: NSPoint(x: v.revealRect()!.midX, y: v.revealRect()!.midY)) == .reveal)
        ok("选中后拖到信息条 = 改判到选中的目录",
           v.dropLabel(at: NSPoint(x: v.infoRect().midX, y: v.infoRect().maxY - 6)) == c0.name)
        v.click(at: NSPoint(x: v.contentRect().midX, y: v.contentRect().maxY - 3))
        ok("点空白处 → 取消选中", v.selected == -1 && v.filterLabel == nil)

        // 进到类别一
        v.doubleClick(at: NSPoint(x: r0.midX, y: r0.midY))
        v.loadSync(records: records)
        ok("双击类别卡 → 进到这个类别", v.path == [c0.name] && v.visibleItems.map { $0.name } == ["1-禾苗", "2-BBPOS"])
        ok("进去后右边只看这个类别", v.filterLabel == c0.name)
        ok("进去后本层文件在", v.visibleFiles.map { $0.name } == ["顶层.txt"])
        ok("拖到内容区空白处 = 改判到当前目录",
           v.dropLabel(at: NSPoint(x: v.listRect().midX, y: v.listRect().maxY - 6)) == c0.name)
        let k0 = v.itemRect(0), k1 = v.itemRect(1)
        v.click(at: NSPoint(x: k0.midX, y: k0.midY))
        ok("点子目录卡 → 选中，右边只看这个子目录", v.selected == 0 && v.filterLabel == "\(c0.name)/1-禾苗")
        ok("拖到子目录卡 = 改判到这个子目录", v.dropLabel(at: NSPoint(x: k1.midX, y: k1.midY)) == "\(c0.name)/2-BBPOS")
        v.click(at: NSPoint(x: v.enterRect()!.midX, y: v.enterRect()!.midY))
        v.loadSync(records: records)
        ok("点「进入」→ 再进一层", v.path == [c0.name, "1-禾苗"] && v.visibleItems.map { $0.name } == ["硬件资料"])
        ok("第三层：本层文件新的在前", v.visibleFiles.map { $0.name } == ["新.md", "旧.pdf"])
        ok("第三层：面包屑三段都点得到",
           v.hit(at: NSPoint(x: v.contentRect().minX + 20, y: v.contentRect().minY + 25)) == .crumb(0))
        ok("第三层：拖到面包屑最后一段 = 改判到当前目录",
           v.dropLabel(at: NSPoint(x: v.contentRect().minX + 20, y: v.contentRect().minY + 25)) == nil)

        // 键盘：退格上去，方向键选，回车进
        v.key(code: 51)
        v.loadSync(records: records)
        ok("退格 → 回到上一层", v.path == [c0.name] && v.visibleItems.count == 2)
        v.key(code: 125)
        ok("↓ → 选中第一张", v.selected == 0)
        v.key(code: 124)
        ok("→ → 选中第二张", v.selected == 1 && v.filterLabel == "\(c0.name)/2-BBPOS")
        v.key(code: 123)
        ok("← → 回到第一张", v.selected == 0)
        v.key(code: 36)
        v.loadSync(records: records)
        ok("回车 → 进入选中的目录", v.path == [c0.name, "1-禾苗"])
        v.key(code: 117)
        v.loadSync(records: records)
        ok("删除键 → 也是回到上一层", v.path == [c0.name])

        // 面包屑：点第一段回根
        v.click(at: NSPoint(x: v.contentRect().minX + 20, y: v.contentRect().minY + 25))
        v.loadSync(records: records)
        ok("点面包屑第一段 → 回到全部目录", v.path.isEmpty && v.visibleItems.count == cats.count)

        // 目录栏：点类别直接过去
        v.click(at: NSPoint(x: v.sideRowRect(2).midX, y: v.sideRowRect(2).midY))
        v.loadSync(records: records)
        ok("点目录栏的类别 → 直接到这个类别", v.path == [c1.name] && v.visibleItems.map { $0.name } == ["硬件资料"])
        v.click(at: NSPoint(x: v.sideRowRect(0).midX, y: v.sideRowRect(0).midY))
        v.loadSync(records: records)
        ok("点「全部目录」→ 回根", v.path.isEmpty)

        // 排序 / 视图 / 搜索
        v.click(at: NSPoint(x: v.sideRowRect(1).midX, y: v.sideRowRect(1).midY))
        v.loadSync(records: records)
        v.cycleSort()
        ok("排序：按文件数，多的在前", v.sort == .files && v.visibleItems.map { $0.name } == ["1-禾苗", "2-BBPOS"])
        v.cycleSort()
        ok("排序：按最近改动，新的在前", v.sort == .recent && v.visibleItems.first?.name == "1-禾苗")
        v.cycleSort(); v.cycleSort()
        ok("排序：转一圈回到名称", v.sort == .name)
        v.setListMode(true)
        ok("列表视图：一列、行更矮", v.itemRect(0).height == 40 && v.itemRect(1).minY > v.itemRect(0).maxY
           && v.itemRect(0).width > v.itemRect(0).height * 4)
        v.setListMode(false)
        v.setQuery("禾")
        ok("搜索：只留名字里带「禾」的", v.visibleItems.map { $0.name } == ["1-禾苗"] && v.visibleFiles.isEmpty)
        v.setQuery("")
        ok("搜索：清掉后都回来", v.visibleItems.count == 2 && v.visibleFiles.count == 1)

        // 来源筛选
        v.setSource("规则")
        ok("来源筛选：只看规则", v.filterSource == "规则" && filters.last?.1 == "规则")
        v.click(at: NSPoint(x: v.sourceChipRect(0).midX, y: v.sourceChipRect(0).midY))
        ok("点「全部」→ 来源筛选放掉", v.filterSource == nil)
        v.setSource("AI")
        v.resetFilter()
        v.loadSync(records: records)
        ok("「显示全部」：回到根、来源也放掉", v.path.isEmpty && v.filterSource == nil && v.filterLabel == nil)

        // 不存在的目录：空状态 + 建目录按钮
        v.click(at: NSPoint(x: v.sideRowRect(cats.count).midX, y: v.sideRowRect(cats.count).midY))
        v.loadSync(records: records)
        ok("不存在的类别：空状态 + 「建这个目录」", !v.level.exists && v.createRect() != nil
           && v.hit(at: NSPoint(x: v.createRect()!.midX, y: v.createRect()!.midY)) == .create)
        var created: String?
        v.onCreate = { created = $0 }
        v.click(at: NSPoint(x: v.createRect()!.midX, y: v.createRect()!.midY))
        ok("点「建这个目录」→ 回调带类别名", created == cats[cats.count - 1].name)
        v.click(at: NSPoint(x: v.sideRowRect(0).midX, y: v.sideRowRect(0).midY))
        v.loadSync(records: records)

        // 回调：拖放 / 打开文件
        var dropped: (String, String)?
        v.onDrop = { dropped = ($0, $1) }
        v.onOpenFile = { _ in }
        v.click(at: NSPoint(x: v.sideRowRect(1).midX, y: v.sideRowRect(1).midY))
        v.loadSync(records: records)
        ok("拖放目标：类别一", v.dropLabel(at: NSPoint(x: v.sideRowRect(1).midX, y: v.sideRowRect(1).midY)) == c0.name)
        ok("拖放目标：点不到的地方返回 nil", v.dropLabel(at: NSPoint(x: -5, y: -5)) == nil)

        // 滚动不出界；数据变少后不越界
        v.scroll(dx: 0, dy: -3, precise: false)
        ok("内容不够长时滚不动", v.scrollY == 0)
        v.apply(side: Array(side.prefix(1)), level: MPFilingModel.level(label: c0.name, records: records))
        ok("类别变少后不越界", v.cats.count == 1 && v.path == [c0.name])
        v.apply(side: side, level: top)

        // ── 真实异步路径：流水是空的也要能进目录 ──
        // 豆包（办公模式）· 2026-12-16：navigate 原来写成「有流水才读盘」，真实流水为空时进任何目录都停在「正在读取…」
        func waitLoaded(_ limit: TimeInterval = 5) {
            let deadline = Date().addingTimeInterval(limit)
            while v.isLoading, Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
            }
        }
        v.reload(records: [])
        v.navigate(to: [c0.name])
        ok("空流水：进目录时先显示正在读取", v.isLoading)
        waitLoaded()
        ok("空流水：后台扫完自动换成目录内容",
           !v.isLoading && v.levelLabel == c0.name && v.visibleItems.map { $0.name } == ["1-禾苗", "2-BBPOS"])
        v.navigate(to: [])
        waitLoaded()
        ok("空流水：回根也读得出来", !v.isLoading && v.levelLabel.isEmpty && v.visibleItems.count == cats.count)
        v.apply(side: side, level: top)

        // ── 离屏渲染 ──
        // 豆包（办公模式）· 2026-12-16：截图要带上宫殿的玻璃底板，否则深色皮肤下是白底，看不出真实观感
        let stage = MPGlassBackdrop(frame: v.frame)
        stage.content.addSubview(v)
        func render(_ name: String) -> NSBitmapImageRep? {
            guard let rep = stage.bitmapImageRepForCachingDisplay(in: stage.bounds) else { return nil }
            stage.cacheDisplay(in: stage.bounds, to: rep)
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
        let shot0 = render("filing-root.png")
        ok("根目录离屏渲染有内容", varied(shot0))
        v.click(at: NSPoint(x: v.sideRowRect(1).midX, y: v.sideRowRect(1).midY))
        v.loadSync(records: records)
        v.click(at: NSPoint(x: v.itemRect(0).midX, y: v.itemRect(0).midY))
        let shot1 = render("filing-inside.png")
        ok("类别内离屏渲染有内容", varied(shot1))
        v.setListMode(true)
        let shot2 = render("filing-list.png")
        ok("列表视图离屏渲染有内容", varied(shot2))
        v.setListMode(false)

        print("归位页目录浏览器自检：\(pass) 项通过，\(fail) 项失败")
        return fail == 0
    }
}
