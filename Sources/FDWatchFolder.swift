//
//  FDWatchFolder.swift
//  监视目录：往里面存文件，猫自己识别并归档，不用拖过来
//
//  豆包（办公模式）· 2026-12-14：按用户要求新增——
//  设置里选一个目录，往里面存文件时猫自动走和拖放相同的判定链并归档；
//  归宿不明确时照样摆牌询问，不无脑存放。
//
//  口径：
//  - 纯 Foundation 定时轮询，不依赖 macOS 专有的文件事件（Windows 端同样能用）
//  - 只看目录第一层；换目录时里面已有的文件记成基线，先不认（「重认全部」才认）
//  - 文件 / 文件夹连续两次扫描指纹一样才算写完，刚改过的再等一轮
//  - 有把握的直接归档；没把握的交给归档管线摆牌问（同拖放）
//  - 同一版本的文件最多问两次：第一次、30 分钟后一次；改了内容才算新的
//  - 归档落地的文件记一笔，不会被再认一遍（防止归档回来又被认）
//
//  豆包（办公模式）· 2026-12-18：修「监视目录选成知识库目录就无限归档」——
//  - 事件身份与写完指纹分开：文件夹身份只看直属子项数量与总大小，App 自己追加笔记 / 改标签名
//    引起的修改时间抖动不算新事件；同路径同身份的事件问满两次后永不再送，身份变了才算新的
//  - 归档、剪藏、写收件箱日记都是 App 自己在监视目录里动手，写完立刻把受影响的一级条目
//    按当前身份记成基线（noteSelfMutation），自己造成的抖动不会再触发归档
//

import AppKit

extension Notification.Name {
    static let fdWatchChanged = Notification.Name("fd.watch.changed")
}

final class FDWatchFolder {
    static let shared = FDWatchFolder()

    /// 一批最多认几个（判定链每批最多问模型 6 次，一批 6 个正好都问得到）
    static let maxBatch = 6
    /// 隔多久看一次目录（秒）
    static let interval: TimeInterval = 3
    /// 拿不准的文件问过一次之后，隔多久再问第二次
    static let reaskAfter: TimeInterval = 30 * 60
    /// 同一个版本的文件最多问几次
    static let maxAsks = 2
    /// 刚改过不到这么久（秒）的文件，再等一轮
    static let minAge: TimeInterval = 2
    /// 记进归档流水「怎么进来的」
    static let viaName = "监视目录"

    struct Config: Codable {
        var enabled = false
        var path = ""
    }

    private struct Seen: Codable {
        var at: Double
        var asks: Int        // -1 = 不主动认（基线 / 归档落地）；1、2 = 问过几次
    }

    private struct Store: Codable {
        var seen: [String: Seen] = [:]
        var filed: [String: String] = [:]     // 归档落地的路径 → 落地时的事件身份
    }

    private let lock = NSLock()
    private var config = Config()
    private var store = Store()
    private var loaded = false
    private var pending: [String: String] = [:]      // 路径 → 上一次看到的指纹（等它写完）
    private var timer: Timer?
    private var generation = 0
    private var needsBaseline = false
    private var missingTold = false
    /// 问过但还在目录里的（拿不准，等你选）
    private(set) var waiting = 0
    /// 换目录时里面已有多少个文件被记成基线
    private(set) var baselineCount = 0
    /// 一共送出过几批
    private(set) var handoffs = 0

    /// 送给归档管线；自检里换成假的
    var handler: ([URL]) -> Void = { FDController.shared.commitToTop($0, via: FDWatchFolder.viaName) }
    /// 管线还在忙（牌桌开着 / 正在拖拽 / 上一批还在识别）就先不送
    var busy: () -> Bool = { FDController.shared.isBusy }
    var toast: ((String) -> Void)?
    /// 自检里换成假时钟
    var now: () -> Date = { Date() }

    private init() {}

    // MARK: 配置

    static var configFile: URL { FD.stateFile("watch.json") }
    static var storeFile: URL { FD.stateFile("watch-seen.json") }

    var isEnabled: Bool {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        return config.enabled
    }

    var path: String {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        return config.path
    }

    /// 状态行（豆包（办公模式）· 2026-12-17：设置页与归位页共用；原来写在设置页里）
    func statusLine(_ st: FDArchiveStats) -> String {
        if !isEnabled { return path.isEmpty ? "关着 · 先选一个目录" : "关着" }
        guard dir != nil else { return "目录不见了：" + (path as NSString).abbreviatingWithTildeInPath }
        var s = "已归档 \(st.watch)（自动 \(st.watch - st.watchManual) · 你选的 \(st.watchManual)）"
        if waiting > 0 { s += " · \(waiting) 个待选" }
        if baselineCount > 0 && st.watch == 0 { s += " · 启用时 \(baselineCount) 个未认" }
        return s
    }

    var dir: URL? {
        let p = path
        guard !p.isEmpty else { return nil }
        var d: ObjCBool = false
        guard FileManager.default.fileExists(atPath: p, isDirectory: &d), d.boolValue else { return nil }
        return URL(fileURLWithPath: p, isDirectory: true)
    }

    /// 选目录 / 开 / 关 / 清除。换了目录：里面已有的文件记成基线，先不认。
    func configure(path newPath: String?, enabled: Bool) {
        ensureLoaded()
        let p = (newPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        let changed = p != config.path
        config.path = p
        config.enabled = enabled && !p.isEmpty
        let on = config.enabled
        if changed {
            // 键是「完整路径#指纹」，按目录前缀清；符号链接目录两种写法都清
            if !p.isEmpty {
                let raw = Self.trimSlash(p) + "/"
                let real = Self.trimSlash(URL(fileURLWithPath: p).resolvingSymlinksInPath().path) + "/"
                store.seen = store.seen.filter { !$0.key.hasPrefix(raw) && !$0.key.hasPrefix(real) }
            }
            store.filed = [:]
            pending = [:]
            baselineCount = 0
            needsBaseline = on
        }
        lock.unlock()
        saveConfig()
        saveStore()
        if on { start() } else { stop() }
        FD.log("监视目录：\(on ? "开" : "关") \(p)")
        post()
    }

    func start() {
        ensureLoaded()
        guard isEnabled else { return }
        guard timer == nil else { return }
        generation += 1
        let g = generation
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            guard let self, self.generation == g else { return }
            self.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == g else { return }
            self.tick()
        }
    }

    func stop() {
        generation += 1
        timer?.invalidate()
        timer = nil
        saveStore()
    }

    /// 立即看一眼（没写完的仍然等写完）
    func scanNow() {
        tick()
        post()
    }

    /// 把目录里现有的全部重新认一遍（包括换目录时就有的）
    func recognizeAll() {
        ensureLoaded()
        guard let dir = dir, let pre = prefixes() else { return }
        lock.lock()
        store.seen = store.seen.filter { !$0.key.hasPrefix(pre.raw) && !$0.key.hasPrefix(pre.real) }
        lock.unlock()
        pending = [:]
        for e in Self.list(dir) {
            guard let fp = Self.fingerprint(e.url, isDir: e.isDir) else { continue }
            pending[Self.canonical(e.url.path, pre)] = fp
        }
        saveStore()
        FD.log("监视目录：重认全部（\(pending.count) 个）")
        tick()
        post()
    }

    /// 归档落地的文件如果就在监视目录里，记一笔，别再认一遍。
    /// 豆包（办公模式）· 2026-12-18：同时把所属一级条目录成基线，覆盖落地后改名 / 内部抖动。
    func noteFiled(_ dest: URL) {
        ensureLoaded()
        guard let pre = prefixes() else { return }
        let key = Self.canonical(dest.path, pre)
        guard key.hasPrefix(pre.real), key != pre.real else { return }
        var d: ObjCBool = false
        let isDir = FileManager.default.fileExists(atPath: dest.path, isDirectory: &d) && d.boolValue
        let id = Self.identity(dest, isDir: isDir) ?? ""
        lock.lock()
        store.filed[key] = id
        lock.unlock()
        quietTop(key, pre: pre)
    }

    /// App 自己在监视目录里写了东西（归档日记、剪藏笔记、图片落库等）：把受影响的一级条目
    /// 按当前身份记成基线。自己造成的抖动不能再点燃一个归档事件。
    /// 豆包（办公模式）· 2026-12-18
    func noteSelfMutation(_ u: URL) {
        ensureLoaded()
        guard let pre = prefixes() else { return }
        let key = Self.canonical(u.path, pre)
        guard key.hasPrefix(pre.real), key != pre.real else { return }
        quietTop(key, pre: pre)
    }

    /// 把任意深度的路径归并到所属一级条目，按当前身份记成基线并清掉「等写完」的临时指纹
    private func quietTop(_ key: String, pre: (raw: String, real: String)) {
        let rest = String(key.dropFirst(pre.real.count))
        guard let name = rest.split(separator: "/", omittingEmptySubsequences: true).first.map(String.init) else { return }
        let top = pre.real + name
        let topURL = URL(fileURLWithPath: top)
        var d: ObjCBool = false
        guard FileManager.default.fileExists(atPath: topURL.path, isDirectory: &d) else { return }
        guard let id = Self.identity(topURL, isDir: d.boolValue) else { return }
        lock.lock()
        store.seen[top + "#" + id] = Seen(at: now().timeIntervalSince1970, asks: -1)
        pending.removeValue(forKey: top)
        lock.unlock()
    }

    /// 目录前缀（带结尾斜杠）。contentsOfDirectory 在符号链接目录下返回的是解析后的路径
    /// （/tmp → /private/tmp），所以统一成解析后的形式再比前缀，否则「重认全部」「归档落地」都对不上
    private func prefixes() -> (raw: String, real: String)? {
        guard let d = dir else { return nil }
        return (Self.trimSlash(d.path) + "/", Self.trimSlash(d.resolvingSymlinksInPath().path) + "/")
    }

    private static func trimSlash(_ s: String) -> String {
        var p = s
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    private static func canonical(_ path: String, _ pre: (raw: String, real: String)) -> String {
        path.hasPrefix(pre.raw) ? pre.real + String(path.dropFirst(pre.raw.count)) : path
    }

    /// 自检用：清掉内存里的状态
    func resetForTest() {
        generation += 1
        timer?.invalidate()
        timer = nil
        lock.lock()
        config = Config()
        store = Store()
        loaded = false
        pending = [:]
        needsBaseline = false
        missingTold = false
        waiting = 0
        baselineCount = 0
        handoffs = 0
        lock.unlock()
    }

    private func ensureLoaded() {
        lock.lock(); defer { lock.unlock() }
        guard !loaded else { return }
        loaded = true
        if let d = try? Data(contentsOf: Self.configFile),
           let c = try? JSONDecoder().decode(Config.self, from: d) { config = c }
        if let d = try? Data(contentsOf: Self.storeFile),
           let s = try? JSONDecoder().decode(Store.self, from: d) { store = s }
    }

    private func post() {
        NotificationCenter.default.post(name: .fdWatchChanged, object: nil)
    }

    private func markSeen(_ sig: String, asks: Int, at: Double) {
        lock.lock()
        store.seen[sig] = Seen(at: at, asks: asks)
        lock.unlock()
    }

    private func saveConfig() {
        lock.lock()
        let snap = config
        lock.unlock()
        guard let d = try? JSONEncoder().encode(snap) else { return }
        try? FileManager.default.createDirectory(at: Self.configFile.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? d.write(to: Self.configFile, options: .atomic)
    }

    private func saveStore() {
        lock.lock()
        let cutoff = now().timeIntervalSince1970 - 45 * 86400
        store.seen = store.seen.filter { $0.value.at >= cutoff }
        if store.seen.count > 6000 {
            let keep = Set(store.seen.sorted { $0.value.at > $1.value.at }.prefix(6000).map { $0.key })
            store.seen = store.seen.filter { keep.contains($0.key) }
        }
        if store.filed.count > 2000 { store.filed = [:] }
        let snap = store
        lock.unlock()
        guard let d = try? JSONEncoder().encode(snap) else { return }
        try? FileManager.default.createDirectory(at: Self.storeFile.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? d.write(to: Self.storeFile, options: .atomic)
    }

    // MARK: 扫描

    func tick() {
        ensureLoaded()
        guard isEnabled else { return }
        guard let dir = dir else {
            if !missingTold, !path.isEmpty {
                missingTold = true
                FD.log("监视目录不见了：\(path)")
                toast?("监视目录不见了：\((path as NSString).abbreviatingWithTildeInPath)")
                post()
            }
            return
        }
        missingTold = false
        guard let pre = prefixes() else { return }
        let t = now().timeIntervalSince1970
        if needsBaseline {
            needsBaseline = false
            baseline(dir, pre: pre, now: t)
            saveStore()
            post()
        }
        let entries = Self.list(dir)
        var alive = Set<String>()
        var ready: [(URL, String)] = []
        var wait = 0
        lock.lock()
        let filedNow = store.filed
        let seenNow = store.seen
        lock.unlock()
        for e in entries {
            let p = Self.canonical(e.url.path, pre)
            alive.insert(p)
            guard let fp = Self.fingerprint(e.url, isDir: e.isDir) else { continue }
            // 指纹（含修改时间）判断写完没；事件身份判断「是不是同一个事件」，抖动不改身份就不重送
            guard let id = Self.identity(e.url, isDir: e.isDir) else { continue }
            let sig = p + "#" + id
            if let f = filedNow[p] {
                if f.isEmpty || f == id {
                    // 归档落地的：记成基线，不认
                    markSeen(sig, asks: -1, at: t)
                    if f.isEmpty {
                        lock.lock(); store.filed[p] = id; lock.unlock()
                    }
                    continue
                }
                // 同名但身份变了（内容 / 结构变了）：是新文件
                lock.lock(); store.filed.removeValue(forKey: p); lock.unlock()
            }
            if let s = seenNow[sig] {
                if s.asks >= 1 {
                    if s.asks < Self.maxAsks, t - s.at >= Self.reaskAfter {
                        ready.append((e.url, sig))
                    } else {
                        wait += 1
                    }
                }
                continue
            }
            if pending[p] == fp {
                if t - e.mtime.timeIntervalSince1970 >= Self.minAge {
                    ready.append((e.url, sig))      // 先不删 pending：这批没轮到 / 管线忙，下一轮接着送
                }
            } else {
                pending[p] = fp
            }
        }
        pending = pending.filter { alive.contains($0.key) }
        waiting = wait
        guard !ready.isEmpty else { return }
        guard !busy() else { return }       // 管线忙：下一轮再说，指纹已经稳定不会丢
        ready.sort { $0.0.lastPathComponent.localizedStandardCompare($1.0.lastPathComponent) == .orderedAscending }
        let batch = Array(ready.prefix(Self.maxBatch))
        for (u, _) in batch { pending.removeValue(forKey: Self.canonical(u.path, pre)) }
        lock.lock()
        for (_, sig) in batch {
            let n = store.seen[sig]?.asks ?? 0
            store.seen[sig] = Seen(at: t, asks: max(1, n + 1))
        }
        handoffs += 1
        lock.unlock()
        saveStore()
        FD.log("监视目录：送出 \(batch.count) 个 → " + batch.map { $0.0.lastPathComponent }.joined(separator: "、"))
        handler(batch.map { $0.0 })
        post()
    }

    private func baseline(_ dir: URL, pre: (raw: String, real: String), now t: Double) {
        var n = 0
        for e in Self.list(dir) {
            guard let id = Self.identity(e.url, isDir: e.isDir) else { continue }
            store.seen[Self.canonical(e.url.path, pre) + "#" + id] = Seen(at: t, asks: -1)
            n += 1
        }
        baselineCount = n
        pending = [:]
        FD.log("监视目录基线：目录里已有 \(n) 个文件，先不认")
    }

    /// 只看第一层；隐藏文件、临时文件、没下完的文件、猫皮肤都不认。
    /// 按路径列（不用 contentsOfDirectory(at:)）：目录本身是符号链接时后者会报「不是目录」，按路径列能跟进去。
    private static func list(_ dir: URL) -> [(url: URL, isDir: Bool, mtime: Date)] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        var out: [(url: URL, isDir: Bool, mtime: Date)] = []
        for name in names {
            let u = dir.appendingPathComponent(name)
            if skip(u) { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            let m = (try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
            out.append((u, isDir.boolValue, m ?? .distantPast))
        }
        return out
    }

    static func skip(_ u: URL) -> Bool {
        let name = u.lastPathComponent
        if name.hasPrefix(".") || name.hasPrefix("~$") || name.hasPrefix("._") { return true }
        if name == "Icon\r" || name.hasSuffix("~") { return true }
        let l = name.lowercased()
        for s in [".crdownload", ".part", ".partial", ".download", ".tmp", ".temp", ".swp"] where l.hasSuffix(s) {
            return true
        }
        return FD.isSkin(u)
    }

    /// 指纹：文件 = 大小 + 修改时间；文件夹 = 自身修改时间 + 直属子项的数量 / 大小 / 最新修改时间
    private static func fingerprint(_ u: URL, isDir: Bool) -> String? {
        let fm = FileManager.default
        guard let a = try? fm.attributesOfItem(atPath: u.path) else { return nil }
        let m = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        if !isDir {
            return "F|\((a[.size] as? NSNumber)?.int64Value ?? 0)|\(m)"
        }
        var n = 0
        var sum: Int64 = 0
        var newest = 0.0
        if let kids = try? fm.contentsOfDirectory(atPath: u.path) {
            for k in kids.prefix(300) {
                n += 1
                guard let ka = try? fm.attributesOfItem(atPath: u.appendingPathComponent(k).path) else { continue }
                sum += (ka[.size] as? NSNumber)?.int64Value ?? 0
                newest = max(newest, (ka[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
            }
        }
        return "D|\(m)|\(n)|\(sum)|\(newest)"
    }

    /// 事件身份：和指纹分工——指纹带修改时间，用来判断「写完没有」；身份用来判断「是不是同一个事件」。
    /// 文件保留大小 + 修改时间（原地改内容就是新事件）；文件夹只看直属子项数量与总大小：
    /// App 自己往里面追加日记、改标签名引起的 mtime / newest 抖动不改变身份，不会重复归档。
    /// 豆包（办公模式）· 2026-12-18
    private static func identity(_ u: URL, isDir: Bool) -> String? {
        let fm = FileManager.default
        guard let a = try? fm.attributesOfItem(atPath: u.path) else { return nil }
        if !isDir {
            let m = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "F|\((a[.size] as? NSNumber)?.int64Value ?? 0)|\(m)"
        }
        var n = 0
        var sum: Int64 = 0
        if let kids = try? fm.contentsOfDirectory(atPath: u.path) {
            for k in kids.prefix(300) {
                n += 1
                guard let ka = try? fm.attributesOfItem(atPath: u.appendingPathComponent(k).path) else { continue }
                sum += (ka[.size] as? NSNumber)?.int64Value ?? 0
            }
        }
        return "D|\(n)|\(sum)"
    }
}

// MARK: - 离线自检

/// KuroCat --watch-test：前半段用假入口验监视逻辑，后半段接真实归档管线端到端验一遍。
/// 所有路径都指向家目录下的临时目录，不碰真实数据（临时目录放 /tmp 会因符号链接误报）。
enum FDWatchSelfTest {
    private static var passed = 0
    private static var failed = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok {
            passed += 1
            print("  ✓ \(name)")
        } else {
            failed += 1
            print("  ✗ \(name)\(detail.isEmpty ? "" : " — " + detail)")
        }
    }

    static func run() -> Bool {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".kc_watch.\(UUID().uuidString.prefix(8))")
        let watch = root.appendingPathComponent("收件")
        let desktop = root.appendingPathComponent("桌面")
        let state = root.appendingPathComponent("state")
        let vault = root.appendingPathComponent("vault")
        for d in [watch, desktop, state, vault] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        setenv("FILEDROP_STATE", state.path, 1)
        setenv("FILEDROP_VAULT", vault.path, 1)
        setenv("FILEDROP_LAYOUT_ROOT", desktop.path, 1)
        setenv("FILEDROP_ARCHIVE_FILE", state.appendingPathComponent("archive.jsonl").path, 1)
        setenv("FILEDROP_TAGS_FILE", state.appendingPathComponent("tags.json").path, 1)
        setenv("FILEDROP_ALIAS_FILE", state.appendingPathComponent("alias.json").path, 1)
        setenv("FILEDROP_INDEX_FILE", state.appendingPathComponent("index.json").path, 1)
        setenv("FILEDROP_LEARN_FILE", state.appendingPathComponent("feedback.jsonl").path, 1)
        setenv("KUROCAT_LARK_STATE", state.appendingPathComponent("lark.json").path, 1)
        setenv("FILEDROP_LLM", "off", 1)
        setenv("KUROCAT_LARK_CLUES", "off", 1)

        let w = FDWatchFolder.shared
        w.resetForTest()
        var handed: [[URL]] = []
        var toasts: [String] = []
        var clock = Date().addingTimeInterval(3600)      // 假时钟往前拨，免得卡「刚改过」那一关
        var busyNow = false
        w.handler = { handed.append($0) }
        w.toast = { toasts.append($0) }
        w.now = { clock }
        w.busy = { busyNow }

        func write(_ name: String, _ text: String = "内容") -> URL {
            let u = watch.appendingPathComponent(name)
            try? text.write(to: u, atomically: true, encoding: .utf8)
            return u
        }
        func names() -> [String] { handed.flatMap { $0 }.map { $0.lastPathComponent } }
        func count(_ n: String) -> Int { names().filter { $0 == n }.count }
        func waitUntil(_ seconds: TimeInterval = 25, _ cond: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if cond() { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            }
            return cond()
        }

        print("—— 监视逻辑（假入口）——")

        let a = write("a.txt")
        w.tick()
        check("没开的时候不认", handed.isEmpty)

        w.configure(path: watch.path, enabled: true)
        w.stop()
        let cfg = (try? Data(contentsOf: FDWatchFolder.configFile)).flatMap { try? JSONDecoder().decode(FDWatchFolder.Config.self, from: $0) }
        check("配置写盘：开关和路径", cfg?.enabled == true && cfg?.path == watch.path)
        check("读回来是开着的", w.isEnabled && w.dir?.path == watch.path)

        w.tick()
        check("换目录时已有的文件先不认", handed.isEmpty && w.baselineCount == 1, "基线 \(w.baselineCount)")

        let b = write("b.txt")
        w.tick()
        check("新文件第一次扫描先不认（等它写完）", handed.isEmpty)
        w.tick()
        check("第二次扫描指纹没变才认", handed.count == 1 && handed[0].first?.path == b.path)

        w.tick(); w.tick()
        check("同一个文件不重复认", handed.count == 1)

        for n in [".DS_Store", "~$草稿.docx", "下载中.crdownload", ".隐藏.txt", "备份.txt~", "._x.txt", "没下完.part"] {
            _ = write(n)
        }
        w.tick(); w.tick(); w.tick()
        check("隐藏 / 临时 / 没下完的文件不认", handed.count == 1, names().joined(separator: "、"))

        let c = write("c.txt", "abc")
        w.tick()
        try? "abcdef".write(to: c, atomically: true, encoding: .utf8)
        w.tick()
        check("写入中的文件不认", handed.count == 1)
        w.tick()
        check("写完才认，内容是最终的", handed.count == 2 && (try? String(contentsOf: c, encoding: .utf8)) == "abcdef")

        busyNow = true
        let d = write("d.txt")
        w.tick(); w.tick(); w.tick()
        check("管线忙的时候先不送", handed.count == 2)
        busyNow = false
        w.tick()
        check("不忙了下一轮就送", handed.count == 3 && names().contains(d.lastPathComponent))

        for i in 1...9 { _ = write("e\(i).txt") }
        w.tick(); w.tick()
        check("一批最多 6 个", handed.count == 4 && handed[3].count == 6, "第 4 批 \(handed.count > 3 ? handed[3].count : -1) 个")
        w.tick()
        check("剩下的下一批再送", handed.count == 5 && handed[4].count == 3)

        // 再问 / 重认这几步只留 a.txt（基线）和 f.txt，免得一堆文件都到了「30 分钟后」互相挤批次
        for n in ["b.txt", "c.txt", "d.txt"] + (1...9).map { "e\($0).txt" } {
            try? fm.removeItem(at: watch.appendingPathComponent(n))
        }
        let f = write("f.txt")
        w.tick(); w.tick()
        check("拿不准的第一次问", count(f.lastPathComponent) == 1, "f 出现 \(count(f.lastPathComponent)) 次")
        w.tick(); w.tick()
        check("刚问过不马上再问", count(f.lastPathComponent) == 1)
        clock = clock.addingTimeInterval(31 * 60)
        w.tick(); w.tick()
        check("30 分钟后问第二次", count(f.lastPathComponent) == 2, "f 出现 \(count(f.lastPathComponent)) 次")
        clock = clock.addingTimeInterval(31 * 60)
        w.tick(); w.tick()
        check("同一版本最多问两次", count(f.lastPathComponent) == 2, "f 出现 \(count(f.lastPathComponent)) 次")
        check("还在目录里的算「等你选」", w.waiting >= 1, "waiting=\(w.waiting)")

        try? "改了内容".write(to: f, atomically: true, encoding: .utf8)
        w.tick(); w.tick()
        check("内容改了算新的，再问一次", count(f.lastPathComponent) == 3, "f 出现 \(count(f.lastPathComponent)) 次")

        w.recognizeAll()
        var tries = 0
        while !names().contains(a.lastPathComponent) && tries < 6 { w.tick(); tries += 1 }
        check("重认全部：换目录时就有的文件也认", names().contains(a.lastPathComponent),
              "a 出现 \(count(a.lastPathComponent)) 次")

        let g = write("落地.txt")
        w.noteFiled(g)
        w.tick(); w.tick()
        check("归档落地的文件不会被再认一遍", !names().contains(g.lastPathComponent))
        try? "同名新文件".write(to: g, atomically: true, encoding: .utf8)
        w.tick(); w.tick()
        check("同名但内容变了算新文件", names().contains(g.lastPathComponent))

        let folder = watch.appendingPathComponent("文件夹")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? "里面".write(to: folder.appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
        w.tick(); w.tick()
        check("文件夹也认", names().contains("文件夹"))

        w.configure(path: watch.path, enabled: false)
        w.stop()
        let h = write("h.txt")
        w.tick(); w.tick(); w.tick()
        check("关掉之后不认", !names().contains(h.lastPathComponent))

        w.configure(path: root.appendingPathComponent("不存在").path, enabled: true)
        w.stop()
        toasts.removeAll()
        w.tick(); w.tick()
        check("目录不见了只提示一次", toasts.count == 1 && toasts[0].contains("不见了"), toasts.joined(separator: " | "))

        // 符号链接目录：contentsOfDirectory 返回的是解析后的路径，前缀要对得上
        let realDir = root.appendingPathComponent("真实")
        let linkDir = root.appendingPathComponent("链接")
        try? fm.createDirectory(at: realDir, withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: linkDir, withDestinationURL: realDir)
        try? "旧".write(to: realDir.appendingPathComponent("旧.txt"), atomically: true, encoding: .utf8)
        w.configure(path: linkDir.path, enabled: true)
        w.stop()
        handed.removeAll()
        w.tick()
        check("符号链接目录：已有的先不认", handed.isEmpty && w.baselineCount == 1, "基线 \(w.baselineCount)")
        try? "新".write(to: realDir.appendingPathComponent("新.txt"), atomically: true, encoding: .utf8)
        w.tick(); w.tick()
        check("符号链接目录：新文件照样认", names().contains("新.txt"), names().joined(separator: "、"))
        w.recognizeAll()
        check("符号链接目录：重认全部也认", names().contains("旧.txt"), names().joined(separator: "、"))

        // —— 端到端：接真实的归档管线 ——
        print("—— 端到端（真实归档管线）——")
        for u in (try? fm.contentsOfDirectory(at: watch, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: u)
        }
        w.resetForTest()
        handed.removeAll()
        toasts.removeAll()
        busyNow = false
        w.now = { Date().addingTimeInterval(3600) }
        w.handler = { handed.append($0); FDController.shared.commitToTop($0, via: FDWatchFolder.viaName) }
        w.busy = { FDController.shared.isBusy }
        FDController.shared.toast = { toasts.append($0) }
        w.configure(path: watch.path, enabled: true)
        w.stop()
        w.tick()
        check("端到端：空目录基线为 0", w.baselineCount == 0)

        let weekly = write("周报_2026-12-14.md", "本周客户反馈汇总")
        w.tick(); w.tick()
        check("端到端：规则明确的文件被送出", names().contains(weekly.lastPathComponent))
        let filed = waitUntil { !fm.fileExists(atPath: weekly.path) && !FDController.shared.isBusy }
        check("端到端：有把握的直接归档，不用摆牌", filed, "超时；toast=" + toasts.joined(separator: " | "))
        var found: URL?
        if let en = fm.enumerator(at: desktop, includingPropertiesForKeys: nil) {
            for case let u as URL in en where u.lastPathComponent.contains("周报") { found = u; break }
        }
        check("端到端：文件落进了归档目录", found != nil, "桌面根下没找到")
        let rec = FDArchiveLog.all().last { $0.file.contains("周报") }
        check("端到端：流水记了「监视目录」来源", rec?.chain?.via == FDWatchFolder.viaName, "via=\(rec?.chain?.via ?? "nil")")
        check("端到端：这条是规则自动定的", rec?.source == "规则", "source=\(rec?.source ?? "nil")")
        check("端到端：有归档提示", toasts.contains { $0.contains("已归档") }, toasts.joined(separator: " | "))

        let vague = watch.appendingPathComponent("随手记")
        fm.createFile(atPath: vague.path, contents: Data())
        w.tick(); w.tick()
        let asked = waitUntil(8) { FDController.shared.isBusy }
        check("端到端：归宿不明确时摆牌询问", asked && toasts.contains { $0.contains("没把握") },
              "busy=\(FDController.shared.isBusy)；toast=" + toasts.joined(separator: " | "))
        check("端到端：没选之前文件留在原处", fm.fileExists(atPath: vague.path))
        FDController.shared.cancelChoice()
        _ = waitUntil(5) { !FDController.shared.isBusy }
        check("端到端：取消后牌桌收起", !FDController.shared.isBusy)
        let before = handed.count
        w.tick(); w.tick(); w.tick()
        check("端到端：取消后不会马上再问", handed.count == before)
        check("端到端：取消后文件还在原处", fm.fileExists(atPath: vague.path))

        // —— 回归：监视目录选成知识库目录时，归档自己写的笔记不能把事件再次点燃（无限归档）——
        print("—— 知识库目录自监视：完全一样的事件不得重复 ——")
        w.resetForTest()
        handed.removeAll()
        toasts.removeAll()
        busyNow = false
        w.now = { Date().addingTimeInterval(3600) }
        w.handler = { handed.append($0); FDController.shared.commitToTop($0, via: FDWatchFolder.viaName) }
        w.busy = { FDController.shared.isBusy }
        w.configure(path: vault.path, enabled: true)
        w.stop()
        w.tick()
        check("知识库已有的结构目录（收件箱）先记基线", w.baselineCount >= 1 && handed.isEmpty,
              "基线 \(w.baselineCount)")

        let loopFile = vault.appendingPathComponent("周报_无限回归.md")
        try? "无限回归用的周报内容".write(to: loopFile, atomically: true, encoding: .utf8)
        w.tick(); w.tick()
        let loopGone = waitUntil { !fm.fileExists(atPath: loopFile.path) && !FDController.shared.isBusy }
        check("自监视：新文件照样归档出去", loopGone, "toast=" + toasts.joined(separator: " | "))
        let logCountOnce = FDArchiveLog.all().filter { $0.from == loopFile.lastPathComponent }.count
        check("这条归档流水只写了一次", logCountOnce == 1, "流水 \(logCountOnce) 条")

        // 归档会往 00_收件箱/当天.md 追加笔记：连续多轮扫描，什么新事件都不该再冒出来
        for _ in 1...8 {
            w.tick()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        _ = waitUntil(3) { !FDController.shared.isBusy }
        if FDController.shared.isBusy { FDController.shared.cancelChoice(); _ = waitUntil(3) { !FDController.shared.isBusy } }
        let extraNames = handed.flatMap { $0 }.map { $0.lastPathComponent }
        check("收件箱笔记抖动没有被当成新事件", !extraNames.contains("00_收件箱"),
              "送出：\(extraNames.joined(separator: "、"))")
        let dupes = Dictionary(grouping: extraNames, by: { $0 }).filter { $0.value.count > 1 }.keys
        check("没有任何一级条目被重复送出", dupes.isEmpty, "重复：\(dupes.joined(separator: "、"))")

        w.stop()
        w.resetForTest()
        try? fm.removeItem(at: root)
        print("—— 监视目录自检：通过 \(passed) 项，失败 \(failed) 项 ——")
        return failed == 0
    }
}

// MARK: - 设置页离屏截图

/// KuroCat --watch-ui-shot <前缀>：设置「系统」页签离屏截图（数据都写在临时目录，不动真实状态）
enum FDWatchUIShot {
    static func run(prefix: String) -> Bool {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".kc_watchui.\(UUID().uuidString.prefix(8))")
        let watch = root.appendingPathComponent("猫猫收件")
        let state = root.appendingPathComponent("state")
        try? fm.createDirectory(at: watch, withIntermediateDirectories: true)
        try? fm.createDirectory(at: state, withIntermediateDirectories: true)
        setenv("FILEDROP_STATE", state.path, 1)
        setenv("FILEDROP_ARCHIVE_FILE", state.appendingPathComponent("archive.jsonl").path, 1)
        for n in ["客户反馈.xlsx", "随手记.txt"] {
            try? "x".write(to: watch.appendingPathComponent(n), atomically: true, encoding: .utf8)
        }
        for (name, src) in [("周报_2026-12-07.md", "规则"), ("SC999_功耗测试报告.pdf", "规则"), ("随手记.txt", "手动")] {
            var c = FDChain()
            c.via = FDWatchFolder.viaName
            c.decided = src
            FDArchiveLog.append(FDArchiveRecord(file: name, from: name, to: "公司资料/周报与汇报",
                                                fullPath: watch.appendingPathComponent(name).path,
                                                source: src, confidence: "", time: Date(), chain: c))
        }
        let w = FDWatchFolder.shared
        w.resetForTest()
        w.configure(path: watch.path, enabled: true)
        w.stop()
        w.scanNow()          // 现有文件记成基线
        let settings = SettingsWindowController()
        settings.activeTab = 2
        settings.rebuildUI()
        guard let tab = settings.window?.contentView else { return false }
        // 脱离窗口再画：不可见窗口里的文本视图走 cacheDisplay 会错位
        settings.window?.contentView = nil
        let ok = save(tab, "\(prefix)-tab.png")
        try? fm.removeItem(at: root)
        return ok
    }

    private static func save(_ v: NSView, _ path: String) -> Bool {
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let d = rep.representation(using: .png, properties: [:]) else { return false }
        let ok = (try? d.write(to: URL(fileURLWithPath: path))) != nil
        print(ok ? "PASS  截图 → \(path)" : "FAIL  截图失败 \(path)")
        return ok
    }
}
