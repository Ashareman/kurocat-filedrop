//
//  FDTags.swift
//  开放标签层：文件归档后自动打标签（本地规则 + 模型），你也可以随时加、删。
//  标签不受「客户 / 公司 / 个人 / 学习 / 紧急」这套框架限制——系统读文件自己起，你手打的也进词表。
//
//  豆包（办公模式）· 2026-12-10：新增
//  豆包（办公模式）· 2026-12-10：改成写进文件名（原来同步 Finder 标签，Windows 客户端用不了）
//
//  落盘两处：
//    1. 文件名尾部的标签段 `原名 [#型号][#客户].ext` —— 跨平台的那一份，
//       Windows / Linux 打开就能看见；在资源管理器里改名字里的标签段，等于改标签
//    2. ~/.filedrop/tags.json   猫自己的索引：路径 → 标签、词表、学到的「词 → 标签」关联，
//       以及「这个文件删过哪些标签，以后别再加回来」
//

import AppKit
import CoreFoundation

extension Notification.Name {
    static let fdTagsChanged = Notification.Name("FDTagsChanged")
}

// MARK: - 分词与过滤

enum FDTagText {
    static let trimSet = CharacterSet(charactersIn: " \t\r\n.,;:!?()[]{}<>\"'`~@#$%^&*+=|\\/_-—–·、。，；：！？（）【】《》「」『』“”‘’…")

    /// 系统分词（ICU 词典）：中文按词出，不会把「低温起振」切成「温起」这种碎片
    static func words(_ s: String) -> [String] {
        // 下划线会被当成词的一部分（Fibocom_SX806 → "Fibocom_SX"），先换成空格
        let cf = s.replacingOccurrences(of: "_", with: " ") as CFString
        let len = CFStringGetLength(cf)
        guard len > 0 else { return [] }
        let tok = CFStringTokenizerCreate(kCFAllocatorDefault, cf, CFRangeMake(0, len),
                                          kCFStringTokenizerUnitWord,
                                          Locale(identifier: "zh_CN") as CFLocale)
        var out: [String] = []
        var t = CFStringTokenizerGoToTokenAtIndex(tok, 0)
        while t != [] {
            let r = CFStringTokenizerGetCurrentTokenRange(tok)
            if let w = CFStringCreateWithSubstring(kCFAllocatorDefault, cf, r) as String? {
                out.append(w)
            }
            t = CFStringTokenizerAdvanceToNextToken(tok)
        }
        return out
    }

    /// 字母数字混排的串（SC139 / L610 / sc139x）：系统分词会把它们拆成字母和数字，这里单独捞回来
    static func alnumRuns(_ s: String) -> [String] {
        var out: [String] = []
        for tok in s.components(separatedBy: CharacterSet.alphanumerics.inverted) where tok.count >= 3 {
            guard tok.allSatisfy({ $0.isASCII }) else { continue }
            let hasDigit = tok.contains { $0.isNumber }
            let hasLetter = tok.contains { $0.isLetter }
            if hasDigit && hasLetter { out.append(tok) }
        }
        return out
    }

    /// 先把 UUID、哈希这类噪声串抹掉（不然会捞出 a409、2674b5 这种碎片当标签）
    static func scrub(_ s: String) -> String {
        var out = s
        for p in [#"(?i)(?<![0-9a-z])[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(?![0-9a-z])"#,
                  #"(?i)(?<![0-9a-z])[0-9a-f]{16,}(?![0-9a-z])"#] {
            out = out.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        return out
    }

    /// 归一化成一个能当标签的词；不合格返回 nil
    static func key(_ raw: String) -> String? {
        let w = raw.trimmingCharacters(in: trimSet)
        guard !w.isEmpty else { return nil }
        let lower = w.lowercased()
        guard lower.count <= 12 else { return nil }
        if lower.allSatisfy({ $0.isNumber }) { return nil }
        for p in [#"\d{4}[-/年]\d{1,2}"#, #"^v?\d+(\.\d+)+$"#, #"^[0-9a-f]{8,}$"#, #"^0x[0-9a-f]+$"#, #"^\d+(\.\d+)*$"#,
                  #"^[0-9a-f]{6}$"#,                      // 颜色值（全是小写十六进制；EC20 / BC001 这类型号是大写，不受影响）
                  #"^\d+(\.\d+)?(px|pt|em|rem|vh|vw|deg|hz|khz|mhz|ghz|kb|mb|gb|tb|ms|us|ns|mm|cm|km|in|ft|db|bit|bits|byte|bytes|%)$"#] {
            if lower.range(of: p, options: .regularExpression) != nil, p != #"^[0-9a-f]{6}$"# || w == lower { return nil }
        }
        // 字母数字来回交替三次以上的随机码（1S3W8）；型号一般只交替一两次（SC139 / SC20X / L610）
        if lower.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
            var flips = 0, prev: Bool?
            for ch in lower {
                let d = ch.isNumber
                if let pv = prev, pv != d { flips += 1 }
                prev = d
            }
            if flips >= 3 { return nil }
        }
        let cjk = w.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
        let ascii = lower.unicodeScalars.filter {
            ($0.value >= 0x61 && $0.value <= 0x7A) || ($0.value >= 0x30 && $0.value <= 0x39)
        }.count
        if cjk > 0 {
            guard cjk >= 2 else { return nil }          // 单字不成标签
        } else {
            guard ascii >= 3 else { return nil }        // 太短的英文缩写（rf / 5g）不当关键词
            // 英文复数按单数再查一遍泛词表（phases → phase）
            if lower.hasSuffix("s"), lower.count >= 4, generic(String(lower.dropLast())) { return nil }
        }
        if generic(lower) { return nil }
        return lower
    }

    /// 中文相邻双字计数：分词器把术语切碎时的兜底（「低温起振」被切成单字也能捞回来）
    static func cjkBigrams(_ s: String) -> [String: Int] {
        // 虚词、方位词夹出来的双字几乎都是跨词边界的碎片（「文档中」→ 档中、「本公司」→ 本公）
        let edge = Set("的了和与及或等在是有我你他她它这那个中上下内外把被让给对从到为以于也都就还又很更最不没已而且并但则之其此该各每由至即若如因所者后前时里来去说看用做要能会可应需本".unicodeScalars)
        var out: [String: Int] = [:]
        var run: [Unicode.Scalar] = []
        func flush() {
            if run.count >= 2 {
                for i in 0..<(run.count - 1) {
                    if edge.contains(run[i]) || edge.contains(run[i + 1]) { continue }
                    let b = String(String.UnicodeScalarView([run[i], run[i + 1]]))
                    out[b, default: 0] += 1
                }
            }
            run.removeAll()
        }
        for sc in s.unicodeScalars {
            if sc.value >= 0x4E00 && sc.value <= 0x9FFF { run.append(sc) } else { flush() }
        }
        flush()
        return out
    }

    /// 泛词：出现再多也不当标签的词
    static let genericWords: Set<String> = {
        var s = Set(FD.stop)
        s.formUnion("""
        的 了 和 与 及 或 等 在 是 有 我 你 他 她 它 这 那 个 中 上 下 内 外 把 被 让 给 对 从 到 为 以 于 也 都 就 还 又 很 更 最
        我们 你们 他们 什么 怎么 如果 因为 所以 但是 可以 需要 进行 使用 通过 提供 支持 包含 包括 如下 其中 相关 其他 以及 或者 然后 最后 首先 其次
        目前 现在 已经 还是 不是 没有 是否 一个 一些 一种 这个 那个 这些 那些 时候 时间 日期 编号 名称 类型 状态 备注 结论 建议 要求 内容 数据 信息 情况 方面 部分
        附件 表格 截图 图片 照片 文件 资料 文档 报告 记录 列表 更新 版本 说明 指南 手册 测试 项目 客户 问题 分析 设计 硬件 软件 提交 发布 正式 方案 计划 总结 通知 邮件
        任何 所有 每个 当前 默认 一般 通常 可能 必须 一定 公司 部门 团队 人员 用户 工程师 同事 领导 会议 讨论 决定 确认 反馈 处理 解决 完成 开始 结束 继续
        增加 删除 修改 查询 保存 打开 关闭 启动 运行 安装 升级 维护 检查 验证 调试 跟踪 监控 管理 控制 操作 输入 输出 显示 打印 导出 导入 上传 下载 发送 接收 提醒 任务 目标
        第一 第二 第三 第四 第五 按照 根据 关于 对于 以及 并且 而且 同时 另外 此外 例如 比如 参考 附录 章节 页面 方法 步骤 示例 注意 警告 错误 成功 失败
        本文 本公 本公司 本章 本节 上述 下述 除非 由于 因此 应当 应该 不得 不要 不能 不会 不可 三方 第三方
        模块 产品 标准 系统 设备 功能 接口 参数 设置 配置 定义 描述 规格 型号 数量 金额 费用 成本 价格 报价 订单 合同 发票 付款 交付 上线 需求 原因 条件 环境 场景 效果 影响 风险 指标 结果
        消息 聊天 语音 视频 音频 文本 字符 编码 格式 单位 数值 变量 常量 字段 属性 元素 节点 对象 数组 字符串 数字 字母 中文 英文
        广和通 广和 和通
        the and for with from this that file files doc docs pdf xlsx xls docx ppt pptx png jpg jpeg zip rar txt csv log html version final draft copy rev
        phase channel table figure page section note notes warning error errors default current system device module product standard company any all each when then else
        true false null none data value name type status result output input user client server test tests case cases step steps example examples reference appendix chapter
        unit units number numbers string int float bool void self new old first second third last next previous top bottom left right high low max min set get put post
        add remove update create read write open close start stop run exec call return import export include header source target build make clean install config setting settings
        option options param params parameter parameters info debug trace enable disable on off yes no ok cancel done fail failed success exception nil undefined empty unknown
        according based using used use should shall will may must can not see also only other such same different both between within without before after during while where which what how why who
        its their our your them they there here about into over under through than more less most least very much many some few several single multiple various general specific common please ensure check verify
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        return s
    }()

    static func generic(_ k: String) -> Bool { genericWords.contains(k) }
}

// MARK: - 标签库

enum FDTags {
    struct Entry {
        var tags: [String] = []      // 全部标签，人工的排前面
        var auto: Set<String> = []   // 系统起的
        var user: Set<String> = []   // 你打的（含在文件名里手写的）
        var cut: Set<String> = []    // 被你删掉的：以后不许自动加回来
        var updated: String = ""
    }

    /// 一次改动里文件被改名了：标签条靠它跟到新路径
    struct Change {
        let from: URL
        let to: URL
    }

    /// 一个文件最多几个标签
    static let maxTags = 8
    /// 整条路径超过这么多字符，就不再往文件名里塞标签（Windows 路径上限 260，留余量）
    static let maxPathChars = 220

    /// 标签库位置；`FILEDROP_TAGS_FILE` 只给命令行自检用，指向临时文件，不动真实标签库
    static var file: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_TAGS_FILE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FD.state.appendingPathComponent("tags.json")
    }

    private static var loaded = false
    private static var entries: [String: Entry] = [:]                 // key = 绝对路径
    private static var vocab: [String: (n: Int, user: Bool)] = [:]    // 词表：标签 → 用过几次
    private static var assoc: [String: [String: Int]] = [:]           // 词 → 标签 → 几个文件这么带
    private static var assocDirty = true
    private static let io = DispatchQueue(label: "fd.tags.io", qos: .utility)

    /// 只在主线程读写；后台算标签时只拿快照，不碰这里
    static func load() {
        guard !loaded else { return }
        loaded = true
        guard let d = try? Data(contentsOf: file),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        if let v = o["vocab"] as? [String: [String: Any]] {
            for (k, x) in v { vocab[k] = (n: (x["n"] as? Int) ?? 0, user: (x["user"] as? Bool) ?? false) }
        }
        if let f = o["files"] as? [String: [String: Any]] {
            for (k, x) in f {
                var e = Entry()
                e.tags = (x["tags"] as? [String]) ?? []
                e.auto = Set((x["auto"] as? [String]) ?? [])
                e.user = Set((x["user"] as? [String]) ?? [])
                e.cut = Set((x["cut"] as? [String]) ?? [])
                e.updated = (x["t"] as? String) ?? ""
                entries[k] = e
            }
        }
        FD.log("标签库：\(entries.count) 个文件 / \(vocab.count) 个标签")
    }

    private static func now() -> String { ISO8601DateFormatter().string(from: Date()) }

    private static func snapshot() -> Data? {
        var files: [String: [String: Any]] = [:]
        for (k, e) in entries {
            files[k] = ["tags": e.tags, "auto": Array(e.auto), "user": Array(e.user),
                        "cut": Array(e.cut), "t": e.updated]
        }
        var v: [String: [String: Any]] = [:]
        for (k, x) in vocab { v[k] = ["n": x.n, "user": x.user] }
        let root: [String: Any] = ["v": 2, "vocab": v, "files": files]
        return try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    static func save(_ object: Any? = nil) {
        let data = snapshot()
        let url = file
        io.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data else { return }
            try? data.write(to: url, options: .atomic)
        }
        NotificationCenter.default.post(name: .fdTagsChanged, object: object)
    }

    private static func has(_ arr: [String], _ t: String) -> Bool {
        arr.contains { $0.caseInsensitiveCompare(t) == .orderedSame }
    }

    /// 清洗一个标签：必须能安全写进 Windows / macOS / Linux 的文件名
    static func clean(_ raw: String) -> String? {
        var t = raw.replacingOccurrences(of: "\n", with: " ")
        if let i = t.firstIndex(of: "\r") { t = String(t[..<i]) }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " \t#"))
        t = t.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " \t."))
        guard !t.isEmpty, t.count <= 12 else { return nil }
        // 文件名里不能有这些字符；方括号和 # 是标签段自己的定界符
        guard t.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:*?\"<>|[]#")) == nil else { return nil }
        if FDTagText.generic(t.lowercased()) { return nil }
        return t
    }

    // MARK: 文件名里的标签段

    /// 标签写在文件名尾部：`原名 [#型号][#客户].ext`
    /// 文件名是跨平台的那一份（Windows / Linux 打开就能看见），tags.json 只是索引、词表和「删过不再加回」的记忆
    static func splitName(_ name: String) -> (plain: String, tags: [String]) {
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ns.deletingPathExtension
        guard let r = stem.range(of: #"(\s*\[#[^\[\]]*\])+\s*$"#, options: .regularExpression) else {
            return (name, [])
        }
        let seg = String(stem[r])
        var tags: [String] = []
        if let re = try? NSRegularExpression(pattern: #"\[#([^\[\]]*)\]"#) {
            let full = NSRange(seg.startIndex..<seg.endIndex, in: seg)
            for m in re.matches(in: seg, range: full) {
                guard let rr = Range(m.range(at: 1), in: seg) else { continue }
                let t = String(seg[rr]).trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { tags.append(t) }
            }
        }
        var head = String(stem[..<r.lowerBound])
        while head.hasSuffix(" ") { head.removeLast() }
        let plain = ext.isEmpty ? head : head + "." + ext
        return (plain, tags)
    }

    static func plainName(_ name: String) -> String { splitName(name).plain }
    static func plainName(_ url: URL) -> String { splitName(url.lastPathComponent).plain }
    static func tagsInName(_ name: String) -> [String] { splitName(name).tags }

    /// 名字里放得下的标签：按顺序放，整条路径不超限
    static func mirror(_ tags: [String], plain: String, dir: String) -> [String] {
        var out: [String] = []
        for t in tags {
            let next = nameWithTags(plain: plain, tags: out + [t])
            guard dir.count + 1 + next.count <= maxPathChars else { break }
            out.append(t)
        }
        return out
    }

    /// 拼出带标签段的文件名：`原名 [#标签一][#标签二].ext`；`unique` 是重名让位用的后缀，放在标签段前面
    static func nameWithTags(plain: String, tags: [String], unique: String = "") -> String {
        let ns = plain as NSString
        let ext = ns.pathExtension
        let stem = ns.deletingPathExtension
        let seg = tags.isEmpty ? "" : " " + tags.map { "[#\($0)]" }.joined()
        return ext.isEmpty ? stem + unique + seg : stem + unique + seg + "." + ext
    }

    /// 把标签写进文件名。成功返回新 URL；没权限 / 重名写不进去就原样返回
    static func mirrorToName(_ tags: [String], url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let dir = url.deletingLastPathComponent()
        let plain = plainName(url)
        let want = mirror(tags, plain: plain, dir: dir.path)
        if want.isEmpty, !tags.isEmpty { return url }          // 一个都放不下：名字先不动
        let target = nameWithTags(plain: plain, tags: want)
        guard target != url.lastPathComponent else { return url }
        var dest = dir.appendingPathComponent(target)
        var n = 2
        while fm.fileExists(atPath: dest.path), n <= 9 {
            dest = dir.appendingPathComponent(nameWithTags(plain: plain, tags: want, unique: " \(n)"))
            n += 1
        }
        guard !fm.fileExists(atPath: dest.path) else {
            FD.log("标签写不进文件名（重名太多）：\(target)")
            return url
        }
        do {
            try fm.moveItem(at: url, to: dest)
        } catch {
            FD.log("标签写不进文件名：\(error.localizedDescription)")
            return url
        }
        FDArchiveLog.repath(from: url.path, to: dest.path)
        fixInboxNotes(oldName: url.lastPathComponent, newName: dest.lastPathComponent)
        dropLegacyFinderTags(dest.path)
        FD.log("标签写进文件名：\(dest.lastPathComponent)")
        return dest
    }

    /// 旧版把标签同步成 Finder 标签（xattr）；现在标签在文件名里，顺手把旧的抹掉，免得两边不一致
    private static func dropLegacyFinderTags(_ path: String) {
        let name = "com.apple.metadata:_kMDItemUserTags"
        guard getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW) >= 0 else { return }
        if removexattr(path, name, XATTR_NOFOLLOW) == 0 {
            FD.log("清掉旧的 Finder 标签：\((path as NSString).lastPathComponent)")
        }
    }

    /// 收件箱流水里记的是归档那一刻的文件名，改名后顺手改过来
    /// （自检 / 端到端用的是临时标签库，不碰知识库）
    private static func fixInboxNotes(oldName: String, newName: String) {
        guard oldName != newName,
              ProcessInfo.processInfo.environment["FILEDROP_TAGS_FILE"] == nil,
              let items = try? FileManager.default.contentsOfDirectory(at: FD.inbox, includingPropertiesForKeys: nil)
        else { return }
        let needle = "[[\(oldName)]]"
        for u in items where u.pathExtension == "md" {
            guard let s = try? String(contentsOf: u, encoding: .utf8), s.contains(needle) else { continue }
            try? s.replacingOccurrences(of: needle, with: "[[\(newName)]]")
                .write(to: u, atomically: true, encoding: .utf8)
        }
    }

    // MARK: 读

    /// 只读缓存（画列表用，不碰磁盘）
    static func cached(_ url: URL) -> Entry? {
        load()
        return entries[url.path]
    }

    /// 文件被别的程序挪走或改了名：原名（去掉标签段）一致 + 大小一致 + 旧路径已不存在 → 认领
    private static func adoptKey(_ url: URL) -> String? {
        let fm = FileManager.default
        let name = plainName(url)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
        guard size >= 0 else { return nil }
        for k in entries.keys where plainName((k as NSString).lastPathComponent) == name {
            guard !fm.fileExists(atPath: k) else { continue }
            let osize = (try? URL(fileURLWithPath: k).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -2
            guard osize == size else { continue }
            return k
        }
        return nil
    }

    private static func entryFor(_ url: URL) -> Entry {
        if let e = entries[url.path] { return e }
        if let k = adoptKey(url), let e = entries[k] {
            entries[url.path] = e
            entries.removeValue(forKey: k)
            FD.log("标签库：认领被挪走的文件 \(url.lastPathComponent)")
            return e
        }
        return Entry()
    }

    /// 完整读：文件名里的标签段是跨平台的那一份，手改过名字就以名字为准（读的时候不改名）
    @discardableResult
    static func refresh(_ url: URL) -> Entry {
        load()
        var e = entryFor(url)
        let (plain, nameTags) = splitName(url.lastPathComponent)
        guard !nameTags.isEmpty else { return e }      // 名字里还没有标签段：不动，也不自动改名
        let expected = mirror(e.tags, plain: plain, dir: url.deletingLastPathComponent().path)
        let same = expected.count == nameTags.count
            && zip(expected, nameTags).allSatisfy { $0.caseInsensitiveCompare($1) == .orderedSame }
        if same { return e }

        var out: [String] = []
        var user = Set<String>(), auto = Set<String>()
        func keep(_ t: String) {
            guard !has(out, t) else { return }
            out.append(t)
        }
        for raw in nameTags {
            guard let t = clean(raw) else { continue }
            if let old = e.tags.first(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
                keep(old)
                if e.user.contains(old) { user.insert(old) } else { auto.insert(old) }
            } else {
                keep(t)                      // 名字里新出现的：人手写的
                user.insert(t)
                bump(t, user: true)
            }
        }
        // 原来因为路径太长没放进文件名的标签：留着
        let inName = Set(expected.map { $0.lowercased() })
        for t in e.tags where !inName.contains(t.lowercased()) {
            keep(t)
            if e.user.contains(t) { user.insert(t) } else { auto.insert(t) }
        }
        for t in e.tags where !has(out, t) { bump(t, user: false, delta: -1) }
        e.tags = out
        e.user = user
        e.auto = auto
        e.updated = now()
        entries[url.path] = e
        assocDirty = true
        save()
        return e
    }

    // MARK: 写

    private static func bump(_ t: String, user: Bool, delta: Int = 1) {
        var v = vocab[t] ?? (n: 0, user: false)
        v.n = max(0, v.n + delta)
        if user { v.user = true }
        vocab[t] = v
    }

    /// 落盘 + 把标签写进文件名；返回改名后的 URL
    @discardableResult
    private static func write(_ e: Entry, to url: URL) -> URL {
        var e = e
        e.updated = now()
        entries[url.path] = e
        assocDirty = true
        var dest = url
        if !e.tags.isEmpty || !tagsInName(url.lastPathComponent).isEmpty {
            dest = mirrorToName(e.tags, url: url)
        }
        if dest.path != url.path {
            entries[dest.path] = e
            entries.removeValue(forKey: url.path)
        }
        save(dest.path == url.path ? nil : Change(from: url, to: dest))
        return dest
    }

    /// 自动标签（本地 / 模型）合并进来；被你删过的不加回，已有的不重复。返回改名后的 URL 和真正新增的
    @discardableResult
    static func addAuto(_ tags: [String], to url: URL) -> (url: URL, added: [String]) {
        load()
        var e = refresh(url)
        var added: [String] = []
        for raw in tags {
            guard e.tags.count < maxTags else { break }
            guard let t = clean(raw), !has(e.tags, t), !has(Array(e.cut), t) else { continue }
            e.tags.append(t)
            e.auto.insert(t)
            bump(t, user: false)
            added.append(t)
        }
        guard !added.isEmpty else { return (url, []) }
        return (write(e, to: url), added)
    }

    /// 你打的标签：排最前；撤销以前的删除
    @discardableResult
    static func addUser(_ raw: String, to url: URL) -> (url: URL, tag: String?) {
        load()
        guard let t = clean(raw) else { return (url, nil) }
        var e = refresh(url)
        let hadCut = e.cut.contains { $0.caseInsensitiveCompare(t) == .orderedSame }
        e.cut = Set(e.cut.filter { $0.caseInsensitiveCompare(t) != .orderedSame })
        if let i = e.tags.firstIndex(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
            let old = e.tags[i]
            if !e.user.contains(old) {
                e.user.insert(old)
                e.auto.remove(old)
                bump(old, user: true)
                return (write(e, to: url), old)
            }
            if hadCut { return (write(e, to: url), old) }
            return (url, old)
        }
        guard e.tags.count < maxTags else { return (url, nil) }
        e.tags.insert(t, at: 0)
        e.user.insert(t)
        bump(t, user: true)
        return (write(e, to: url), t)
    }

    /// 删一个标签，并记住「这个文件不要它」，以后自动标签不再加回来
    @discardableResult
    static func removeTag(_ raw: String, from url: URL) -> (url: URL, removed: Bool) {
        load()
        var e = refresh(url)
        guard let i = e.tags.firstIndex(where: { $0.caseInsensitiveCompare(raw) == .orderedSame }) else {
            return (url, false)
        }
        let t = e.tags.remove(at: i)
        e.auto.remove(t)
        e.user.remove(t)
        e.cut.insert(t)
        bump(t, user: false, delta: -1)
        return (write(e, to: url), true)
    }

    /// 文件被挪走（改判）时标签跟着走
    static func rekey(from old: URL, to new: URL) {
        load()
        guard let e = entries[old.path] else { return }
        entries[new.path] = e
        entries.removeValue(forKey: old.path)
        save()
    }

    // MARK: 词表与学习

    /// 词表里最常用的 n 个标签（下拉候选 / 给模型做参考）
    static func vocabTop(_ n: Int = 40) -> [String] {
        load()
        return vocab.filter { $0.value.n > 0 }
            .sorted { ($0.value.n, $0.value.user ? 1 : 0) > ($1.value.n, $1.value.user ? 1 : 0) }
            .prefix(n).map { $0.key }
    }

    static func allTags() -> [(tag: String, n: Int, user: Bool)] {
        load()
        return vocab.filter { $0.value.n > 0 }
            .sorted { ($0.value.n, $0.value.user ? 1 : 0) > ($1.value.n, $1.value.user ? 1 : 0) }
            .map { (tag: $0.key, n: $0.value.n, user: $0.value.user) }
    }

    static func files(with tag: String) -> [URL] {
        load()
        let fm = FileManager.default
        return entries.compactMap { k, e in
            guard has(e.tags, tag), fm.fileExists(atPath: k) else { return nil }
            return URL(fileURLWithPath: k)
        }.sorted { $0.path < $1.path }
    }

    /// 标签库里还在的文件，最近改过标签的在前（宫殿「标签」视图用）
    static func allFiles() -> [(url: URL, entry: Entry)] {
        load()
        let fm = FileManager.default
        return entries.compactMap { k, e in
            guard !e.tags.isEmpty, fm.fileExists(atPath: k) else { return nil }
            return (URL(fileURLWithPath: k), e)
        }.sorted { $0.entry.updated > $1.entry.updated }
    }

    /// 清掉已经不存在的文件（只在命令行显式调用）
    @discardableResult
    static func pruneMissing() -> Int {
        load()
        let fm = FileManager.default
        let gone = entries.keys.filter { !fm.fileExists(atPath: $0) }
        for k in gone { entries.removeValue(forKey: k) }
        if !gone.isEmpty { save() }
        return gone.count
    }

    /// 从标签库现算「文件名里的词 → 标签」：几个文件这么带，就记几次
    private static func rebuildAssoc() {
        assocDirty = false
        var m: [String: [String: Int]] = [:]
        for (k, e) in entries where !e.tags.isEmpty {
            for t in FDTagger.nameTokens(plainName((k as NSString).lastPathComponent)) {
                for g in e.tags { m[t, default: [:]][g, default: 0] += 1 }
            }
        }
        assoc = m
    }

    /// 同一个词在两个以上文件里带过同一个标签，才当结论（口径同 FDLearn）
    static func learned(_ tokens: [String]) -> [String] {
        load()
        if assocDirty { rebuildAssoc() }
        guard !assoc.isEmpty else { return [] }
        var tally: [String: Int] = [:]
        var best: [String: Int] = [:]
        for raw in tokens {
            guard let m = assoc[raw.lowercased()] else { continue }
            for (g, n) in m {
                tally[g, default: 0] += n
                best[g] = max(best[g] ?? 0, n)
            }
        }
        return tally.filter { (best[$0.key] ?? 0) >= 2 && $0.value >= 2 }
            .sorted { $0.value > $1.value }
            .prefix(3).map { $0.key }
    }
}

// MARK: - 自动起标签

enum FDTagger {
    struct Input {
        var fileName: String
        var content: String?
        var client: String?        // 匹配到的客户目录名
        var learned: [String] = [] // 标签库学到的关联
    }

    /// 本地候选：型号 → 客户 → 文档类型 → 学到的关联 → 正文关键词
    static func local(_ i: Input) -> [String] {
        let raw = FDTags.plainName(i.fileName)          // 名字里已有的标签段不参与分析
        let name = FDRename.stripped(raw)
        let base = (name as NSString).deletingPathExtension
        var out: [String] = []
        func add(_ raw: String?) {
            guard let t = FDTags.clean(raw ?? "") else { return }
            guard !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
            out.append(t)
        }

        for m in models(in: base).prefix(3) { add(m) }
        if let c = i.client { add(FD.display(c)) }
        let dt = FDOrganize.docType(raw, content: i.content)
        if dt != "通用文档" { add(dt) }
        for t in i.learned { add(t) }
        for t in keywords(name: base, content: i.content) { add(t) }
        return Array(out.prefix(6))
    }

    /// 型号：SC139 / SX126 / L610 / SC20x / 1262 这类「字母 + 数字」或「数字 + 字母」
    static func models(in s: String) -> [String] {
        var out: [String] = []
        let p = #"^[a-z]{1,5}\d{2,5}[a-z]?$|^\d{2,5}[a-z]{1,5}$"#
        for tok in FDTagText.scrub(s).components(separatedBy: CharacterSet.alphanumerics.inverted) where !tok.isEmpty {
            let t = tok.lowercased()
            guard t.range(of: p, options: .regularExpression) != nil else { continue }
            guard !t.hasPrefix("v") else { continue }          // v10 / v2 是版本号
            let up = tok.uppercased()
            if !out.contains(up) { out.append(up) }
        }
        return out
    }

    /// 文件名里能拿来「学关联」的词：型号 + 分词 + 中文双字
    static func nameTokens(_ fileName: String) -> [String] {
        let base = FDTagText.scrub((FDRename.stripped(FDTags.plainName(fileName)) as NSString).deletingPathExtension)
        var out = Set<String>()
        for m in models(in: base) { out.insert(m.lowercased()) }
        for w in FDTagText.words(base) { if let k = FDTagText.key(w) { out.insert(k) } }
        for w in FDTagText.alnumRuns(base) { if let k = FDTagText.key(w) { out.insert(k) } }
        for (b, _) in FDTagText.cjkBigrams(base) { if let k = FDTagText.key(b) { out.insert(k) } }
        return Array(out)
    }

    /// 正文 / 文件名里出现得多的实词
    static func keywords(name: String, content: String?) -> [String] {
        var freq: [String: Int] = [:]
        var form: [String: String] = [:]
        var inName = Set<String>()

        func feed(_ s: String, isName: Bool) {
            let s = FDTagText.scrub(s)
            for w in FDTagText.words(s) + FDTagText.alnumRuns(s) {
                guard let k = FDTagText.key(w) else { continue }
                freq[k, default: 0] += 1
                if form[k] == nil { form[k] = w.trimmingCharacters(in: FDTagText.trimSet) }
                if isName { inName.insert(k) }
            }
        }
        feed(name, isName: true)
        if let c = content { feed(c, isName: false) }

        let bodyLen = content?.count ?? 0
        let minFreq = bodyLen >= 300 ? 2 : 1
        var scored: [(String, Double)] = []
        for (k, n) in freq {
            guard n >= minFreq || inName.contains(k) else { continue }
            var s = Double(n) * (1 + 0.15 * Double(min(k.count, 6)))
            if inName.contains(k) { s *= 1.6 }
            scored.append((k, s))
        }
        // 分词器把术语切碎时的兜底：重复出现的中文双字
        if let c = content {
            for (k, n) in FDTagText.cjkBigrams(c) where n >= max(3, minFreq + 1) {
                guard FDTagText.key(k) != nil else { continue }
                var s = Double(n) * 0.45
                if inName.contains(k) { s *= 1.6 }
                scored.append((k, s))
            }
        }
        scored.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }

        var out: [String] = []
        for (k, _) in scored {
            if out.contains(where: { $0.lowercased().contains(k) || k.contains($0.lowercased()) }) { continue }
            out.append(form[k] ?? k)
            if out.count >= 3 { break }
        }
        return out
    }

    /// 合并顺序：人工 → 模型 → 本地；被删过的不加回；总数封顶
    static func merge(user: [String], llm: [String], local: [String], cut: [String],
                      limit: Int = 8) -> (tags: [String], auto: [String]) {
        var out: [String] = []
        var auto: [String] = []
        func push(_ raw: String, isAuto: Bool) {
            guard let t = FDTags.clean(raw) else { return }
            guard !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
            guard !cut.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
            guard out.count < limit else { return }
            out.append(t)
            if isAuto { auto.append(t) }
        }
        for t in user { push(t, isAuto: false) }
        for t in llm { push(t, isAuto: true) }
        for t in local { push(t, isAuto: true) }
        return (out, auto)
    }
}

/// 一个文件的一次打标签过程：本地候选先到，模型标签后到，归档后才落盘
final class FDTagJob {
    let src: URL
    var dest: URL?
    var content: String?
    var local: [String] = []
    var llmTags: [String] = []
    var llmTried = false
    var llmDone = false

    init(src: URL) { self.src = src }
}

// MARK: - 标签条

/// 边框面板默认不能收键盘输入，标签条要打字，得放开
final class FDPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?(); return }      // Esc
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// 标签条右下角的「完成」
final class FDTagDoneButton: NSView {
    var onClick: (() -> Void)?
    private var hover = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        FDTheme.accent.withAlphaComponent(hover ? 1.0 : 0.86).setFill()
        path.fill()
        let s = NSAttributedString(string: "完成", attributes: [
            .font: FDTheme.font(11.5, .semibold),
            .foregroundColor: NSColor(srgbRed: 0.06, green: 0.07, blue: 0.09, alpha: 1)
        ])
        let sz = s.size()
        s.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func mouseMoved(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
}

/// 一行行标签片：点一下删掉；末尾的「＋ 标签」点一下进输入框
final class FDTagChipsView: NSView {
    struct Chip { let name: String; let isUser: Bool }

    var chips: [Chip] = [] { didSet { needsDisplay = true } }
    var onRemove: ((String) -> Void)?
    var onAdd: (() -> Void)?

    private var rects: [NSRect] = []
    private var addRect: NSRect = .zero
    private var hoverIndex: Int? { didSet { needsDisplay = true } }

    private let h: CGFloat = 22
    private let gap: CGFloat = 6

    override var isFlipped: Bool { true }

    private static func textWidth(_ s: String) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: FDTheme.font(11.5, .medium)]).size().width
    }

    @discardableResult
    private func layout(_ width: CGFloat) -> CGFloat {
        rects.removeAll()
        var x: CGFloat = 0, y: CGFloat = 0
        for c in chips {
            let w = FDTagChipsView.textWidth(c.name) + 8 + 15 + 6
            if x + w > width, x > 0 { x = 0; y += h + gap }
            rects.append(NSRect(x: x, y: y, width: w, height: h))
            x += w + gap
        }
        let aw: CGFloat = FDTagChipsView.textWidth("＋ 标签") + 18
        if x + aw > width, x > 0 { x = 0; y += h + gap }
        addRect = NSRect(x: x, y: y, width: aw, height: h)
        return y + h
    }

    func height(for width: CGFloat) -> CGFloat { layout(width) }

    override func draw(_ dirtyRect: NSRect) {
        _ = layout(bounds.width)
        for (i, c) in chips.enumerated() where i < rects.count {
            let r = rects[i]
            let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            (c.isUser ? FDTheme.accentSoft : NSColor(srgbRed: 0.24, green: 0.55, blue: 1.0, alpha: 0.16)).setFill()
            path.fill()
            (c.isUser ? FDTheme.accent.withAlphaComponent(0.55)
                      : NSColor(srgbRed: 0.32, green: 0.64, blue: 1.0, alpha: 0.42)).setStroke()
            path.lineWidth = 1
            path.stroke()
            NSAttributedString(string: c.name, attributes: [
                .font: FDTheme.font(11.5, .medium),
                .foregroundColor: c.isUser ? FDTheme.accent : NSColor(srgbRed: 0.66, green: 0.83, blue: 1.0, alpha: 1)
            ]).draw(at: NSPoint(x: r.minX + 8, y: r.minY + 4))
            NSAttributedString(string: "×", attributes: [
                .font: FDTheme.font(11),
                .foregroundColor: NSColor(white: 1, alpha: hoverIndex == i ? 0.95 : 0.4)
            ]).draw(at: NSPoint(x: r.maxX - 15, y: r.minY + 4))
        }
        let p = NSBezierPath(roundedRect: addRect, xRadius: 6, yRadius: 6)
        NSColor(white: 1, alpha: 0.06).setFill()
        p.fill()
        NSColor(white: 1, alpha: 0.22).setStroke()
        let dash: [CGFloat] = [3, 3]
        p.setLineDash(dash, count: 2, phase: 0)
        p.lineWidth = 1
        p.stroke()
        NSAttributedString(string: "＋ 标签", attributes: [
            .font: FDTheme.font(11.5, .medium),
            .foregroundColor: NSColor(white: 1, alpha: 0.6)
        ]).draw(at: NSPoint(x: addRect.minX + 9, y: addRect.minY + 4))
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for (i, r) in rects.enumerated() where r.contains(p) {
            guard i < chips.count else { return }
            onRemove?(chips[i].name)
            return
        }
        if addRect.contains(p) { onAdd?() }
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        var idx: Int?
        for (i, r) in rects.enumerated() where r.contains(p) { idx = i }
        hoverIndex = idx
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
}

final class FDTagHostView: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
}

/// 归档完弹出的标签条：自动标签已经打好，点一下删；想加就打字，回车。
/// 也可以从归位页点某条记录打开，改已归档文件的标签。
final class FDTagPanel: NSObject, NSComboBoxDelegate {
    static let shared = FDTagPanel()

    private var panel: FDPanel?
    private var host: FDTagHostView?
    private var title: NSTextField?
    private var chips: FDTagChipsView?
    private var input: NSComboBox?
    private var hint: NSTextField?
    private var done: FDTagDoneButton?
    private var url: URL?
    private var noteText = ""
    private var shownAt = Date()
    private var hideWork: DispatchWorkItem?
    private var inside = false
    private var monitor: Any?
    private var globalMonitor: Any?

    private let W: CGFloat = 430

    func show(for url: URL, note: String = "", anchor: NSRect? = nil) {
        build()
        self.url = url
        noteText = note
        shownAt = Date()
        refresh()
        position(anchor)
        panel?.orderFrontRegardless()
        panel?.alphaValue = 1
        scheduleHide()
    }

    func hide() {
        hideWork?.cancel()
        panel?.orderOut(nil)
    }

    private func fadeOut() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.4
            panel?.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.panel?.orderOut(nil)
        })
    }

    private func scheduleHide(_ secs: TimeInterval = 14) {
        hideWork?.cancel()
        guard !inside else { return }
        let w = DispatchWorkItem { [weak self] in self?.fadeOut() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    private func build() {
        guard panel == nil else { return }
        // 归档后模型标签会晚一点到，到了就自己补进标签条；文件因为加标签被改名了，路径也跟过去
        NotificationCenter.default.addObserver(forName: .fdTagsChanged, object: nil, queue: .main) { [weak self] note in
            guard let self, self.url != nil, self.panel?.isVisible == true else { return }
            if let ch = note.object as? FDTags.Change, let cur = self.url, ch.from.path == cur.path {
                self.url = ch.to
            }
            self.refresh()
        }
        let p = FDPanel(contentRect: NSRect(x: 0, y: 0, width: W, height: 120),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let host = FDTagHostView(frame: NSRect(x: 0, y: 0, width: W, height: 120))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(srgbRed: 0.07, green: 0.08, blue: 0.10, alpha: 0.97).cgColor
        host.layer?.cornerRadius = 12
        host.layer?.borderWidth = 1
        host.layer?.borderColor = NSColor(white: 1, alpha: 0.09).cgColor
        host.onEnter = { [weak self] in self?.inside = true; self?.hideWork?.cancel() }
        host.onExit = { [weak self] in self?.inside = false; self?.scheduleHide(6) }

        let t = NSTextField(labelWithString: "")
        t.font = FDTheme.font(11.5, .medium)
        t.textColor = FDTheme.text2
        t.lineBreakMode = .byTruncatingTail

        let c = FDTagChipsView(frame: .zero)
        c.onRemove = { [weak self] name in
            guard let self, let u = self.url else { return }
            self.url = FDTags.removeTag(name, from: u).url
            self.refresh()
            self.scheduleHide()
        }
        c.onAdd = { [weak self] in self?.focusInput() }

        let cb = NSComboBox(frame: .zero)
        cb.isEditable = true
        cb.completes = true
        cb.font = FDTheme.font(12)
        cb.appearance = NSAppearance(named: .darkAqua)
        cb.placeholderAttributedString = NSAttributedString(
            string: "加标签：打字后回车，或下拉选已有的",
            attributes: [.font: FDTheme.font(12), .foregroundColor: FDTheme.text3])
        cb.delegate = self

        let hh = NSTextField(labelWithString: "改动即时保存 · 蓝 = 系统起的，琥珀 = 你打的 · Esc 或点外面关闭")
        hh.font = FDTheme.font(10)
        hh.textColor = FDTheme.text3
        hh.lineBreakMode = .byTruncatingTail

        let dn = FDTagDoneButton(frame: .zero)
        dn.onClick = { [weak self] in self?.hide() }

        host.addSubview(t)
        host.addSubview(c)
        host.addSubview(cb)
        host.addSubview(hh)
        host.addSubview(dn)
        p.contentView = host

        panel = p
        self.host = host
        title = t
        chips = c
        input = cb
        hint = hh
        done = dn
        p.onEscape = { [weak self] in self?.hide() }

        // 点到标签条上才激活应用，不然输入框收不到键盘；点到别处就关掉
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] ev in
            guard let self, let p = self.panel, p.isVisible else { return ev }
            if self.isInside(ev.window) {
                NSApp.activate(ignoringOtherApps: true)
                p.makeKeyAndOrderFront(nil)
            } else if Date().timeIntervalSince(self.shownAt) > 0.4 {
                self.hide()
            }
            return ev
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let p = self.panel, p.isVisible,
                  Date().timeIntervalSince(self.shownAt) > 0.4 else { return }
            self.hide()
        }
    }

    /// 点在标签条上（或它的下拉列表里）算里面
    private func isInside(_ w: NSWindow?) -> Bool {
        guard let p = panel else { return false }
        var cur = w
        while let x = cur {
            if x === p { return true }
            cur = x.parent
        }
        return false
    }

    private func focusInput() {
        guard let p = panel, let cb = input else { return }
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(cb)
        scheduleHide()
    }

    func refresh() {
        guard let url else { return }
        let e = FDTags.refresh(url)
        let shown = FDTags.plainName(url)
        title?.stringValue = noteText.isEmpty ? "标签 · \(shown)" : "\(shown) · \(noteText)"
        title?.toolTip = url.path
        chips?.chips = e.tags.map { FDTagChipsView.Chip(name: $0, isUser: e.user.contains($0)) }
        let typing = input?.stringValue ?? ""      // 模型标签后到时别打断正在打的字
        input?.removeAllItems()
        let left = FDTags.vocabTop(40).filter { t in
            !e.tags.contains { $0.caseInsensitiveCompare(t) == .orderedSame }
        }
        input?.addItems(withObjectValues: left)
        if !typing.isEmpty { input?.stringValue = typing }
        resize()
    }

    private func resize() {
        guard let host, let chips, let input, let title, let hint, let p = panel else { return }
        let pad: CGFloat = 14
        let titleH: CGFloat = 16
        let inputH: CGFloat = 26
        let hintH: CGFloat = 13
        let doneW: CGFloat = 52
        let chipsH = chips.height(for: W - pad * 2)
        let H = pad + titleH + 8 + chipsH + 10 + inputH + 6 + hintH + pad
        func y(_ top: CGFloat, _ h: CGFloat) -> CGFloat { H - top - h }
        title.frame = NSRect(x: pad, y: y(pad, titleH), width: W - pad * 2, height: titleH)
        let cTop = pad + titleH + 8
        chips.frame = NSRect(x: pad, y: y(cTop, chipsH), width: W - pad * 2, height: chipsH)
        let iTop = cTop + chipsH + 10
        input.frame = NSRect(x: pad, y: y(iTop, inputH), width: W - pad * 2, height: inputH)
        let hTop = iTop + inputH + 6
        hint.frame = NSRect(x: pad, y: y(hTop, hintH), width: W - pad * 2 - doneW - 8, height: hintH)
        done?.frame = NSRect(x: W - pad - doneW, y: y(hTop - 3, 20), width: doneW, height: 20)
        host.frame = NSRect(x: 0, y: 0, width: W, height: H)
        var f = p.frame
        f.origin.y += f.height - H
        f.size = NSSize(width: W, height: H)
        p.setFrame(f, display: true)
    }

    private func position(_ anchor: NSRect?) {
        guard let p = panel else { return }
        let m = NSEvent.mouseLocation
        let a = anchor ?? NSRect(x: m.x - 10, y: m.y - 10, width: 20, height: 20)
        var x = a.minX
        var y = a.minY - p.frame.height - 10
        if let sc = NSScreen.screens.first(where: { $0.frame.intersects(a) }) ?? NSScreen.main {
            let vf = sc.visibleFrame
            if y < vf.minY + 8 { y = a.maxY + 10 }
            x = min(max(x, vf.minX + 8), vf.maxX - W - 8)
            y = min(max(y, vf.minY + 8), vf.maxY - p.frame.height - 8)
        }
        p.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func commitInput(_ raw: String) {
        guard var url else { return }
        for part in raw.components(separatedBy: CharacterSet(charactersIn: ",，、;；")) {
            let t = part.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { continue }
            url = FDTags.addUser(t, to: url).url
        }
        self.url = url
        input?.stringValue = ""
        refresh()
        scheduleHide()
    }

    // MARK: 输入

    func comboBoxSelectionDidChange(_ notification: Notification) {
        guard let cb = input, cb.indexOfSelectedItem >= 0 else { return }
        commitInput(cb.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitInput(input?.stringValue ?? "")
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            hide()
            return true
        }
        return false
    }

    func controlTextDidChange(_ obj: Notification) { scheduleHide() }

    func snapshot(to path: String) {
        guard let v = panel?.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
            FD.log("标签条快照 → \(path)")
        }
    }
}

// MARK: - 自检

enum FDTagSelfTest {
    /// 全部在临时目录里跑，标签库指向临时文件，不动真实数据
    static func run() -> Int32 {
        var fail = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "  — " + detail))
            if !ok { fail += 1 }
        }
        let fm = FileManager.default

        // 用 /tmp 而不是系统临时目录：后者路径可能很长，下面「路径太长只放前几个」那条会失真
        let tmp = URL(fileURLWithPath: "/tmp")
            .appendingPathComponent("fdtag-selftest-\(Int(Date().timeIntervalSince1970))")
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        setenv("FILEDROP_TAGS_FILE", tmp.appendingPathComponent("tags.json").path, 1)

        // 1 分词与过滤
        let ws = FDTagText.words("SX126 低温起振失败怎么排查，晶振选型")
        check("分词出中文词", ws.filter { $0.count >= 2 }.count >= 3, ws.joined(separator: "/"))
        check("泛词过滤", FDTagText.key("报告") == nil && FDTagText.key("的") == nil
              && FDTagText.key("2024-10-01") == nil && FDTagText.key("v1.2.3") == nil)
        let ms = FDTagger.models(in: "SC139_低温起振_L610")
        check("型号识别", ms == ["SC139", "L610"], ms.joined(separator: " · "))

        // 2 本地标签
        let body = String(repeating: "低温起振 晶振 负载电容 低温起振 ", count: 40)
        let local = FDTagger.local(.init(fileName: "SC139_低温起振失败分析.pdf",
                                          content: body, client: "2-BBPOS", learned: []))
        check("本地标签含型号", local.contains("SC139"), local.joined(separator: " · "))
        check("本地标签含客户", local.contains("BBPOS"))
        check("本地标签含关键词", local.contains { $0.contains("起振") || $0.contains("晶振") || $0.contains("低温") })

        // 3 标签写进文件名
        let f1 = tmp.appendingPathComponent("a.pdf")
        try? "x".write(to: f1, atomically: true, encoding: .utf8)
        var cur = FDTags.addUser("待评审", to: f1).url
        cur = FDTags.addAuto(["SC139", "低温起振", "硬件资料"], to: cur).url
        let e = FDTags.refresh(cur)
        check("人工标签排最前", e.tags.first == "待评审", e.tags.joined(separator: " · "))
        check("标签写进文件名",
              cur.lastPathComponent == "a [#待评审][#SC139][#低温起振][#硬件资料].pdf"
              && fm.fileExists(atPath: cur.path) && !fm.fileExists(atPath: f1.path),
              cur.lastPathComponent)
        check("文件名里的标签读得回来", FDTags.tagsInName(cur.lastPathComponent) == e.tags,
              FDTags.tagsInName(cur.lastPathComponent).joined(separator: " · "))
        cur = FDTags.removeTag("硬件资料", from: cur).url
        let again = FDTags.addAuto(["硬件资料", "竞品分析"], to: cur)
        cur = again.url
        let added = again.added
        check("删过的不加回、新的才加", added == ["竞品分析"], added.joined(separator: " · "))
        check("删了名字里就没了",
              !FDTags.tagsInName(cur.lastPathComponent).contains("硬件资料")
              && FDTags.tagsInName(cur.lastPathComponent).contains("竞品分析"),
              cur.lastPathComponent)

        // 4 手改文件名 = 改标签
        let manual = tmp.appendingPathComponent("a [#手动标签].pdf")
        try? fm.moveItem(at: cur, to: manual)
        let e4 = FDTags.refresh(manual)
        check("手改文件名即改标签", e4.tags == ["手动标签"] && e4.user.contains("手动标签"),
              e4.tags.joined(separator: " · "))
        let withAuto = FDTags.addAuto(["BBPOS"], to: manual).url
        let stripped = tmp.appendingPathComponent("a [#BBPOS].pdf")
        try? fm.moveItem(at: withAuto, to: stripped)
        let e4b = FDTags.refresh(stripped)
        check("从名字里删掉一个标签", e4b.tags == ["BBPOS"], e4b.tags.joined(separator: " · "))

        // 5 文件被挪走
        let f2 = tmp.appendingPathComponent("b.pdf")
        try? "yy".write(to: f2, atomically: true, encoding: .utf8)
        let b = FDTags.addAuto(["SC139"], to: f2).url
        let sub = tmp.appendingPathComponent("sub")
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let f2b = sub.appendingPathComponent(b.lastPathComponent)
        try? fm.moveItem(at: b, to: f2b)
        check("挪走后标签跟得上", FDTags.refresh(f2b).tags == ["SC139"],
              FDTags.refresh(f2b).tags.joined(separator: " · "))

        // 6 学到的关联：同一个词在两个文件里带过同一个标签
        for n in ["sc139x_低温起振.pdf", "sc139x_低温起振2.pdf"] {
            let f = tmp.appendingPathComponent(n)
            try? "z".write(to: f, atomically: true, encoding: .utf8)
            _ = FDTags.addAuto(["竞品分析"], to: f)
        }
        let learned = FDTags.learned(["sc139x"])
        check("学到词 → 标签", learned.contains("竞品分析"), learned.joined(separator: " · "))
        check("标签段自己不参与学习", FDTags.learned(["竞品分析"]).isEmpty,
              FDTags.learned(["竞品分析"]).joined(separator: " · "))

        // 7 路径太长：名字里只放得下前几个，其余留在标签库
        let room = FDTags.maxPathChars - tmp.path.count - 1
        let long = tmp.appendingPathComponent(String(repeating: "L", count: max(20, room - 12)) + ".pdf")
        try? "q".write(to: long, atomically: true, encoding: .utf8)
        let r7 = FDTags.addAuto(["标签一", "标签二", "标签三"], to: long)
        let e7 = FDTags.refresh(r7.url)
        check("路径太长只放前几个",
              FDTags.tagsInName(r7.url.lastPathComponent) == ["标签一"] && e7.tags.count == 3,
              "\(FDTags.tagsInName(r7.url.lastPathComponent).count) 个在名字里 / 标签库 \(e7.tags.count) 个")

        // 8 合并
        let m = FDTagger.merge(user: ["甲"], llm: ["乙", "丙"], local: ["丁"], cut: ["丙"], limit: 3)
        check("合并顺序与封顶", m.tags == ["甲", "乙", "丁"] && m.auto == ["乙", "丁"], m.tags.joined(separator: " · "))

        // 9 清洗与拆名
        check("标签清洗", FDTags.clean("# 资料 ") == nil && FDTags.clean("a/b") == nil
              && FDTags.clean("低温起振") == "低温起振" && FDTags.clean("这个标签太长了超过十二个字了吧") == nil
              && FDTags.clean("a[b]") == nil && FDTags.clean("a?b") == nil && FDTags.clean("#SC139") == "SC139")
        let sp = FDTags.splitName("[硬件资料] Fibocom_SC20x_BP SDK使用指南_V1.2 [#SC20X][#BP SDK].pdf")
        check("拆文件名",
              sp.plain == "[硬件资料] Fibocom_SC20x_BP SDK使用指南_V1.2.pdf" && sp.tags == ["SC20X", "BP SDK"],
              sp.plain + " | " + sp.tags.joined(separator: " · "))

        try? fm.removeItem(at: tmp)
        print(fail == 0 ? "标签自检：全部通过" : "标签自检：\(fail) 项失败")
        return fail == 0 ? 0 : 1
    }
}
