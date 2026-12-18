//
//  MindPalaceFiling.swift
//  思维宫殿的「归位」模式：左边是目录星系，右边是刚归位的文件。
//  文件拖到别的节点上 = 我判错了，请你改，并记住这次。
//

import AppKit

// MARK: - 归档流水

/// 一次归档的判断链条（豆包（办公模式）· 2026-12-11）：
/// 规则 → 飞书线索 → AI → 拍板，每一步一句话；再记下系统推荐的归宿、有没有问过你、
/// 你有没有改道、当时为什么没把握、最后是谁拍的板。老记录没有这一段。
struct FDChain {
    var steps: [String] = []
    /// 系统当时推荐的归宿（相对桌面的标签）
    var suggested = ""
    /// 系统没把握，摆牌桌问过你
    var asked = false
    /// 你选的与推荐不同（改道）
    var changed = false
    /// 没把握的原因，一句话
    var doubt = ""
    /// 谁拍的板：规则 / 飞书 / AI / 手动 / 纠正（等于记录的 source）
    var decided = ""
    /// 豆包（办公模式）· 2026-12-14：怎么进来的（拖放为空；监视目录为「监视目录」）
    var via = ""
}

struct FDArchiveRecord {
    let file: String
    let from: String
    let to: String          // 相对 Desktop 的路径，如 客户资料/客户A/硬件资料
    let fullPath: String
    let source: String      // 规则 / 飞书 / AI / 手动 / 纠正
    let confidence: String
    let time: Date
    /// 判断链条；老记录为 nil
    var chain: FDChain?
}

/// 建议往别名表里加一条：文件名里的代号还没认到任何客户，你却改道到了某家客户
struct FDAliasSuggestion {
    let token: String
    let client: String
    let count: Int
    let sample: String
}

/// 归位判断链条的统计（豆包（办公模式）· 2026-12-11）
struct FDArchiveStats {
    /// 归位过的文件数（同名文件以最后一次为准）
    var files = 0
    var rule = 0, lark = 0, ai = 0, other = 0
    /// 你在牌桌上补充选的
    var manual = 0
    /// 在归位页事后拖改的
    var fixed = 0
    /// 系统没把握、问过你的次数
    var asked = 0
    /// 问了，你照推荐选的
    var confirmed = 0
    /// 问了，你改道的
    var rerouted = 0
    /// 老记录：只有「谁定的」
    var legacy = 0
    /// 没把握的原因排行
    var doubts: [(String, Int)] = []
    /// 推荐 → 实际 排行
    var reroutes: [(String, String, Int)] = []
    var suggestions: [FDAliasSuggestion] = []
    /// 近 recentWindow 个 / 更早的
    var recentFiles = 0, recentManual = 0, beforeFiles = 0, beforeManual = 0
    /// 豆包（办公模式）· 2026-12-14：监视目录送进来的（其中你手动选的）
    var watch = 0, watchManual = 0

    var auto: Int { rule + lark + ai }
    var hand: Int { manual + fixed }
    var manualRatio: Double { files > 0 ? Double(hand) / Double(files) : 0 }
    var recentRatio: Double { recentFiles > 0 ? Double(recentManual) / Double(recentFiles) : 0 }
    var beforeRatio: Double { beforeFiles > 0 ? Double(beforeManual) / Double(beforeFiles) : 0 }
    var topDoubt: (String, Int)? { doubts.first }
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

    /// 所有写盘走同一条队列：多个归档批次在后台并发落地时，追加不会互相打断写出断行残片
    /// 豆包（办公模式）· 2026-12-18
    private static let writeQueue = DispatchQueue(label: "fd.archive.write")

    /// 容错读文本：个别非法 UTF-8 字节只替换成 �，不因为一个坏字节让整本流水读成空
    /// （现场遇到并发追加写出的半截中文字符 + 断行，String(contentsOf:.utf8) 会直接抛错）
    /// 豆包（办公模式）· 2026-12-18
    private static func readText() -> String {
        guard let data = try? Data(contentsOf: file) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func append(_ r: FDArchiveRecord) {
        var row: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: r.time),
            "file": r.file, "from": r.from, "to": r.to,
            "path": r.fullPath, "source": r.source, "conf": r.confidence
        ]
        if let c = r.chain {
            row["chain"] = c.steps
            row["sugg"] = c.suggested
            row["asked"] = c.asked
            row["changed"] = c.changed
            row["doubt"] = c.doubt
            if !c.via.isEmpty { row["via"] = c.via }
        }
        guard let d = try? JSONSerialization.data(withJSONObject: row),
              var s = String(data: d, encoding: .utf8) else { return }
        s += "\n"
        let f = file
        writeQueue.sync {
            let fm = FileManager.default
            try? fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let line = s.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: f) {
                h.seekToEndOfFile(); h.write(line); try? h.close()
            } else {
                try? s.write(to: f, atomically: true, encoding: .utf8)
            }
        }
    }

    /// 文件改名（标签写进文件名）后，把流水里的路径和文件名跟过去
    static func repath(from oldPath: String, to newPath: String) {
        // 豆包（办公模式）· 2026-12-14：改完名的新路径如果落在监视目录里，记一笔别再认
        FDWatchFolder.shared.noteFiled(URL(fileURLWithPath: newPath))
        guard oldPath != newPath else { return }
        let text = readText()
        guard !text.isEmpty else { return }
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
        let content = lines.joined(separator: "\n") + "\n"
        let f = file
        writeQueue.sync { try? content.write(to: f, atomically: true, encoding: .utf8) }
    }

    /// 清理流水里的坏行（半截 JSON、非法 UTF-8、空行）。有坏行才动盘，先把原文件备份成
    /// `.corrupt-时间.bak`，再只保留能完整解析的行；返回保留 / 丢弃的行数。
    /// 豆包（办公模式）· 2026-12-18
    @discardableResult
    static func repair() -> (kept: Int, dropped: Int) {
        let raw = readText()
        var good: [String] = []
        var dropped = 0
        for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            if let d = String(line).data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: d)) != nil {
                good.append(String(line))
            } else {
                dropped += 1
            }
        }
        guard dropped > 0 || raw.contains("\u{FFFD}") else { return (good.count, 0) }
        if let original = try? Data(contentsOf: file) {
            let df = DateFormatter(); df.dateFormat = "yyyyMMdd-HHmmss"
            let bak = file.deletingLastPathComponent()
                .appendingPathComponent(file.lastPathComponent + ".corrupt-\(df.string(from: Date())).bak")
            try? original.write(to: bak, options: .atomic)
        }
        let out = good.isEmpty ? "" : good.joined(separator: "\n") + "\n"
        let f = file
        writeQueue.sync { try? out.write(to: f, atomically: true, encoding: .utf8) }
        FD.log("归位流水修复：保留 \(good.count) 行，丢弃 \(dropped) 个坏行 / 空行")
        return (good.count, dropped)
    }

    private static func parse(_ o: [String: Any], iso: ISO8601DateFormatter) -> FDArchiveRecord? {
        guard let f = o["file"] as? String, let to = o["to"] as? String else { return nil }
        var r = FDArchiveRecord(file: f,
                                from: (o["from"] as? String) ?? "",
                                to: to,
                                fullPath: (o["path"] as? String) ?? "",
                                source: (o["source"] as? String) ?? "",
                                confidence: (o["conf"] as? String) ?? "",
                                time: iso.date(from: (o["t"] as? String) ?? "") ?? Date())
        if let steps = o["chain"] as? [String] {
            var c = FDChain()
            c.steps = steps
            c.suggested = (o["sugg"] as? String) ?? ""
            c.asked = (o["asked"] as? Bool) ?? false
            c.changed = (o["changed"] as? Bool) ?? false
            c.doubt = (o["doubt"] as? String) ?? ""
            c.via = (o["via"] as? String) ?? ""
            r.chain = c
        }
        return r
    }

    /// 全部流水，按时间从旧到新。坏字节 / 断行残片在这里被跳过，不影响其他好记录
    /// 豆包（办公模式）· 2026-12-18
    static func all() -> [FDArchiveRecord] {
        let text = readText()
        let iso = ISO8601DateFormatter()
        var out: [FDArchiveRecord] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let d = line.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let r = parse(o, iso: iso) else { continue }
            out.append(r)
        }
        return out
    }

    /// 最近 n 条，新的在前
    static func recent(_ n: Int = 40) -> [FDArchiveRecord] {
        Array(all().suffix(600).reversed().prefix(n))
    }

    /// 手动比例与判断链条统计。
    /// 口径：按文件名归并、以最后一条为准；手动 = 牌桌上补充选 + 归位页事后拖改；
    /// 「全部按推荐」里原本没把握的算你拍板（照推荐）。
    static func stats(recentWindow: Int = 30) -> FDArchiveStats {
        var s = FDArchiveStats()
        let recs = all()
        var order: [String] = []
        var last: [String: FDArchiveRecord] = [:]
        for r in recs {
            if last[r.file] == nil { order.append(r.file) }
            last[r.file] = r
        }
        let finals = order.compactMap { last[$0] }.sorted { $0.time < $1.time }
        s.files = finals.count
        for r in finals {
            if r.chain?.via == FDWatchFolder.viaName {
                s.watch += 1
                if r.source == "手动" || r.source == "纠正" { s.watchManual += 1 }
            }
            switch r.source {
            case "手动": s.manual += 1
            case "纠正": s.fixed += 1
            case "飞书": s.lark += 1
            case "AI": s.ai += 1
            case "规则": s.rule += 1
            default: s.other += 1
            }
            if r.chain == nil { s.legacy += 1 }
        }
        let recent = finals.suffix(recentWindow)
        s.recentFiles = recent.count
        s.recentManual = recent.filter { $0.source == "手动" || $0.source == "纠正" }.count
        let before = finals.prefix(max(0, finals.count - recentWindow))
        s.beforeFiles = before.count
        s.beforeManual = before.filter { $0.source == "手动" || $0.source == "纠正" }.count

        let alias = FD.alias
        let rx = try? NSRegularExpression(pattern: FDLarkClues.codePattern)
        var doubtCount: [String: Int] = [:]
        var pairCount: [String: (String, String, Int)] = [:]
        var aliasTally: [String: (String, String, Int, String)] = [:]   // 代号 → (原样, 客户, 次数, 例子)
        for r in recs {
            guard let c = r.chain else { continue }
            if c.asked {
                s.asked += 1
                // 没给推荐就无从谈「照推荐」，只算问过
                if c.changed { s.rerouted += 1 } else if !c.suggested.isEmpty { s.confirmed += 1 }
                if !c.doubt.isEmpty { doubtCount[c.doubt, default: 0] += 1 }
            }
            if c.changed, !c.suggested.isEmpty, c.suggested != r.to {
                let k = c.suggested + "→" + r.to
                var p = pairCount[k] ?? (c.suggested, r.to, 0)
                p.2 += 1
                pairCount[k] = p
            }
            guard c.changed else { continue }
            let parts = r.to.split(separator: "/").map(String.init)
            guard parts.count >= 2, parts[0] == FDLayout.clientName else { continue }
            let client = parts[1]
            let plain = FDTags.plainName(r.file)
            let stem = (FDRename.stripped(plain) as NSString).deletingPathExtension
            var tokens: [String] = []
            if let rx {
                let ns = stem as NSString
                for m in rx.matches(in: stem, range: NSRange(location: 0, length: ns.length)) {
                    tokens.append(ns.substring(with: m.range))
                }
            }
            let disp = FD.display(client)
            if !disp.isEmpty, stem.contains(disp) { tokens.append(disp) }
            var seen = Set<String>()
            for t in tokens {
                let key = t.lowercased()
                guard !seen.contains(key), alias[key] == nil else { continue }
                seen.insert(key)
                let k = key + "→" + client
                var a = aliasTally[k] ?? (t, client, 0, plain)
                a.2 += 1
                aliasTally[k] = a
            }
        }
        s.doubts = doubtCount
            .sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
            .map { ($0.key, $0.value) }
        s.reroutes = pairCount.values
            .sorted { $0.2 > $1.2 || ($0.2 == $1.2 && $0.0 + $0.1 < $1.0 + $1.1) }
            .map { ($0.0, $0.1, $0.2) }
        s.suggestions = aliasTally.values
            .sorted { $0.2 > $1.2 || ($0.2 == $1.2 && $0.0 < $1.0) }
            .prefix(3)
            .map { FDAliasSuggestion(token: $0.0, client: $0.1, count: $0.2, sample: $0.3) }
        return s
    }

    /// 统计的文字版（命令行 `--filing-stats`）
    static func report(_ s: FDArchiveStats) -> String {
        var out: [String] = []
        out.append("归位 \(s.files) 个文件：自动 \(s.auto)（规则 \(s.rule) · 飞书 \(s.lark) · AI \(s.ai)）· 手动 \(s.hand)（补充 \(s.manual) · 纠正 \(s.fixed)）")
        if s.files > 0 { out.append(String(format: "手动比例 %.0f%%", s.manualRatio * 100)) }
        if s.beforeFiles > 0 {
            out.append(String(format: "近 %d 个 %.0f%% · 更早的 %d 个 %.0f%%", s.recentFiles, s.recentRatio * 100, s.beforeFiles, s.beforeRatio * 100))
        }
        out.append("要你补充的 \(s.asked) 次：照推荐 \(s.confirmed) · 改道 \(s.rerouted)")
        if s.watch > 0 {
            out.append("监视目录送进来 \(s.watch) 个：自动 \(s.watch - s.watchManual) · 你选的 \(s.watchManual)")
        }
        if !s.doubts.isEmpty {
            out.append("最常问的原因：" + s.doubts.prefix(4).map { "\($0.0) \($0.1) 次" }.joined(separator: " · "))
        }
        if !s.reroutes.isEmpty {
            out.append("最常改道：" + s.reroutes.prefix(4).map { "\($0.0) → \($0.1)（\($0.2) 次）" }.joined(separator: " · "))
        }
        if s.suggestions.isEmpty {
            out.append("优化建议：暂无")
        } else {
            for g in s.suggestions {
                out.append("优化建议：把「\(g.token)」加进别名表 → \(FD.display(g.client))（改道 \(g.count) 次，例：\(g.sample)）")
            }
        }
        if s.legacy > 0 { out.append("其中 \(s.legacy) 条是老记录，只有「谁定的」，没有链条明细") }
        return out.joined(separator: "\n")
    }

    /// 一条记录的链条明细（归位页右键「看判断链条」）
    static func detail(_ r: FDArchiveRecord) -> String {
        var lines: [String] = []
        lines.append("归宿：\(r.to)")
        lines.append("谁拍的板：\(r.source)")
        if let c = r.chain {
            if !c.suggested.isEmpty { lines.append("系统推荐：\(c.suggested)") }
            if !c.doubt.isEmpty { lines.append("没把握的原因：\(c.doubt)") }
            lines.append("系统问过你：\(c.asked ? "是" : "否")　你改道：\(c.changed ? "是" : "否")")
            if !c.via.isEmpty { lines.append("怎么进来的：\(c.via)") }
            if !c.steps.isEmpty {
                lines.append("")
                for (i, s) in c.steps.enumerated() { lines.append("\(i + 1). \(s)") }
            }
        } else {
            lines.append("老记录：只有「谁定的」，没有链条明细")
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        lines.append("")
        lines.append("文件：\(FDTags.plainName(r.file))")
        lines.append("时间：\(df.string(from: r.time))")
        return lines.joined(separator: "\n")
    }
}

// MARK: - 右侧文件列表

final class MPFilingList: NSView {
    var records: [FDArchiveRecord] = [] { didSet { build() } }
    var onBeginDrag: ((FDArchiveRecord, NSEvent) -> Void)?
    /// 豆包（办公模式）· 2026-12-10：点一下某条记录 = 打开标签条改标签
    var onClick: ((FDArchiveRecord) -> Void)?
    /// 豆包（办公模式）· 2026-12-11：右键「看判断链条」
    var onChain: ((FDArchiveRecord) -> Void)?

    /// 豆包（办公模式）· 2026-12-16：现在是不是带着筛选（目录 / 来源）在看
    var filtered = false { didSet { if oldValue != filtered { build() } } }
    private var rows: [MPFilingRow] = []
    /// 豆包（办公模式）· 2026-12-11：多一行判断链条，行高 62 → 86
    private let rowH: CGFloat = 86

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// 豆包（办公模式）· 2026-12-16：窗口拉宽 / 缩窄时行宽要跟着变
    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(newSize.width - frame.width) > 0.5
        super.setFrameSize(newSize)
        if changed { build() }
    }

    private func build() {
        rows.forEach { $0.removeFromSuperview() }
        subviews.filter { $0 is NSTextField }.forEach { $0.removeFromSuperview() }
        rows = []
        if records.isEmpty {
            // 豆包（办公模式）· 2026-12-16：左边换成了目录浏览器，提示跟着改；带筛选时说的是筛选
            let t = NSTextField(labelWithString: filtered
                ? "这个筛选下没有归位记录。\n点上面的「显示全部」看所有记录。"
                : "还没有归位记录。\n拖文件到猫身上，这里就会出现流水；\n判错了，拖到左边的目录或卡片上即可改判。")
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
            row.onChain = { [weak self] rec in self?.onChain?(rec) }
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

// MARK: - 流水筛选条（豆包（办公模式）· 2026-12-16）

/// 归位流水顶上的筛选条：现在只看哪个目录、哪种来源；带筛选时给一个「显示全部」
final class MPFilingFilterBar: NSView {
    var onClear: (() -> Void)?
    private var text = "全部目录"
    private var filtered = false
    private var hoverClear = false

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func clearRect() -> NSRect {
        NSRect(x: bounds.maxX - 10 - 68, y: (bounds.height - 22) / 2, width: 68, height: 22)
    }

    func update(label: String?, source: String?, count: Int, total: Int) {
        filtered = label != nil || source != nil
        var parts = [label.map { "只看「\($0.replacingOccurrences(of: "/", with: " › "))」" } ?? "全部目录"]
        if let s = source { parts.append("来源「\(s)」") }
        parts.append("\(count) 条" + (filtered && count != total ? "（共 \(total) 条）" : ""))
        text = parts.joined(separator: " · ")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        drawText(text, 14, bounds.midY - 8, bounds.width - 14 - 84, MPG.font(11.5, filtered ? .medium : .regular),
                 filtered ? MPG.text : MPG.text2)
        guard filtered else { return }
        let r = clearRect()
        let p = NSBezierPath(roundedRect: r, xRadius: MPDawn.on ? 7 : 11, yRadius: MPDawn.on ? 7 : 11)
        (hoverClear ? MPG.buttonFillHi : MPG.buttonFill).setFill()
        p.fill()
        MPG.buttonStroke.setStroke()
        p.lineWidth = 1
        p.stroke()
        drawText("显示全部", r.minX, r.midY - 7.5, r.width, MPG.font(11, .medium), MPG.text, align: .center)
    }

    private func drawText(_ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ font: NSFont, _ color: NSColor,
                          align: NSTextAlignment = .left) {
        let ps = NSMutableParagraphStyle()
        ps.alignment = align
        ps.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: ps])
            .draw(in: NSRect(x: x, y: y, width: max(w, 1), height: 16))
    }

    override func mouseMoved(with event: NSEvent) {
        let h = filtered && clearRect().contains(convert(event.locationInWindow, from: nil))
        if h != hoverClear { hoverClear = h; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverClear { hoverClear = false; needsDisplay = true }
    }

    override func mouseUp(with event: NSEvent) {
        guard filtered, clearRect().contains(convert(event.locationInWindow, from: nil)) else { return }
        onClear?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
}

final class MPFilingRow: NSView {
    let record: FDArchiveRecord
    var onDrag: ((FDArchiveRecord, NSEvent) -> Void)?
    /// 豆包（办公模式）· 2026-12-10：单击（没拖动）= 打开标签条
    var onClick: ((FDArchiveRecord) -> Void)?
    /// 豆包（办公模式）· 2026-12-11：右键「看判断链条」
    var onChain: ((FDArchiveRecord) -> Void)?
    private var hover = false { didSet { needsDisplay = true } }
    private var downPoint: NSPoint?

    init(frame: NSRect, record: FDArchiveRecord) {
        self.record = record
        super.init(frame: frame)
        registerForDraggedTypes([.string])
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        // 豆包（办公模式）· 2026-12-11：鼠标停一会儿就能看到完整的判断链条
        toolTip = FDArchiveLog.detail(record)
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
    @objc private func ctxChain() { onChain?(record) }

    override func rightMouseDown(with event: NSEvent) {
        let m = NSMenu()
        let o = NSMenuItem(title: "打开文件", action: #selector(ctxOpenFile), keyEquivalent: "")
        o.target = self
        m.addItem(o)
        let f = NSMenuItem(title: "打开文件所在的文件夹", action: #selector(ctxReveal), keyEquivalent: "")
        f.target = self
        m.addItem(f)
        m.addItem(.separator())
        // 豆包（办公模式）· 2026-12-11：这条记录是怎么定下来的
        let c = NSMenuItem(title: "看判断链条", action: #selector(ctxChain), keyEquivalent: "")
        c.target = self
        m.addItem(c)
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

        // 豆包（办公模式）· 2026-12-11：判断链条一行（规则 → 飞书线索 → AI → 谁拍的板），放不下就截断
        let chain: String
        if let c = record.chain, !c.steps.isEmpty { chain = c.steps.joined(separator: " → ") }
        else { chain = "老记录：只有「\(record.source)」，没有链条明细" }
        let attrs: [NSAttributedString.Key: Any] = [.font: MPG.font(10), .foregroundColor: MPG.text3]
        var shown = chain
        var cs = NSAttributedString(string: shown, attributes: attrs)
        let room = bounds.width - 24
        while cs.size().width > room && shown.count > 6 {
            shown = String(shown.prefix(max(6, shown.count * 9 / 10))) + "…"
            cs = NSAttributedString(string: shown, attributes: attrs)
        }
        cs.draw(at: NSPoint(x: 12, y: bounds.maxY - 50))

        // 标签行：琥珀色是你打的，蓝色是系统起的；没有标签时提示点一下就能加
        var x: CGFloat = 12
        let y = bounds.maxY - 66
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

        // 来源角标（豆包（办公模式）· 2026-12-11：多一种「飞书」）
        let label = record.source.isEmpty ? "—" : record.source
        let color: NSColor = label == "AI" ? MPG.accent
                          : label == "手动" ? MPG.violet
                          : label == "纠正" ? MPG.amber
                          : label == "飞书" ? MPG.cyan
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

// MARK: - 右上：手动比例与判断链条统计（豆包（办公模式）· 2026-12-11）

/// 手动比例、谁拍的板、为什么没把握、优化建议。文字都现画，换皮肤模板时跟着变。
final class MPFilingStatsView: NSView {
    static let height: CGFloat = 160
    var onAddAlias: ((FDAliasSuggestion) -> Void)?
    private var stats = FDArchiveStats()
    private var shown: [FDAliasSuggestion] = []

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func update(_ s: FDArchiveStats) {
        stats = s
        shown = Array(s.suggestions.prefix(2))
        subviews.forEach { $0.removeFromSuperview() }
        for (i, _) in shown.enumerated() {
            let b = NSButton(title: "加进别名表", target: self, action: #selector(addAlias(_:)))
            b.tag = i
            b.frame = NSRect(x: bounds.width - 22 - 88, y: 103 + CGFloat(i) * 24, width: 88, height: 20)
            b.autoresizingMask = [.minXMargin]
            b.isBordered = false
            b.refusesFirstResponder = true
            b.wantsLayer = true
            // 豆包（办公模式）· 2026-12-15：DawnUI 套件下是它的次要按钮 .bt
            b.layer?.backgroundColor = (MPDawn.on ? MPDawn.s3 : MPG.accent).cgColor
            b.layer?.borderWidth = MPDawn.on ? 1 : 0
            b.layer?.borderColor = MPDawn.ln3.cgColor
            b.layer?.cornerRadius = MPDawn.on ? 6 : 10
            b.attributedTitle = NSAttributedString(string: "加进别名表", attributes: [
                .font: MPG.font(10.5, .medium), .foregroundColor: MPDawn.on ? MPDawn.tx : MPG.onAccent
            ])
            addSubview(b)
        }
        needsDisplay = true
    }

    @objc private func addAlias(_ sender: NSButton) {
        guard sender.tag < shown.count else { return }
        onAddAlias?(shown[sender.tag])
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let cr = NSRect(x: 8, y: 6, width: max(w - 16, 40), height: bounds.height - 12)
        if MPDawn.on {
            // 豆包（办公模式）· 2026-12-15：DawnUI 的仪表盘卡片
            MPDawn.tile(cr, radius: 12)
        } else {
            let card = NSBezierPath(roundedRect: cr, xRadius: 14, yRadius: 14)
            MPG.card.setFill(); card.fill()
            MPG.hair.setStroke(); card.lineWidth = 1; card.stroke()
        }

        @discardableResult
        func text(_ t: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat,
                  _ color: NSColor, _ weight: NSFont.Weight = .regular) -> CGFloat {
            let a = NSAttributedString(string: t, attributes: [.font: MPG.font(size, weight), .foregroundColor: color])
            a.draw(at: NSPoint(x: x, y: y))
            return a.size().width
        }

        let s = stats
        var x: CGFloat
        if MPDawn.on {
            let a = MPDawn.cap("手动比例 · 归位判断", size: 10.5, color: MPDawn.mu)
            a.draw(at: NSPoint(x: 22, y: 18))
            x = 22 + a.size().width + 8
        } else {
            x = 22 + text("手动比例", 22, 18, 11, MPG.text3) + 8
        }
        let pct = s.files > 0 ? String(format: "%.0f%%", s.manualRatio * 100) : "—"
        x += text(pct, x, 10, 22, MPG.text, .semibold) + 10
        if s.files > 0 {
            text("自动 \(s.auto) · 手动 \(s.hand)（补充 \(s.manual) · 纠正 \(s.fixed)）", x, 19, 11.5, MPG.text2)
        } else {
            text("还没有归位记录", x, 19, 11.5, MPG.text3)
        }
        if s.beforeFiles > 0 {
            let down = s.recentRatio < s.beforeRatio - 0.005
            let up = s.recentRatio > s.beforeRatio + 0.005
            let trend = String(format: "近 %d 个 %.0f%% %@ 更早 %.0f%%", s.recentFiles, s.recentRatio * 100,
                               down ? "↓" : (up ? "↑" : "→"), s.beforeRatio * 100)
            let a = NSAttributedString(string: trend, attributes: [
                .font: MPG.font(11), .foregroundColor: down ? MPG.green : (up ? MPG.red : MPG.text3)
            ])
            a.draw(at: NSPoint(x: w - 22 - a.size().width, y: 19))
        }

        // 构成条：规则 / 飞书 / AI / 手动 / 纠正
        let barX: CGFloat = 22, barW = max(w - 44, 40), barY: CGFloat = 46, barH: CGFloat = 8
        let track = NSBezierPath(roundedRect: NSRect(x: barX, y: barY, width: barW, height: barH),
                                 xRadius: 4, yRadius: 4)
        MPG.well.setFill(); track.fill()
        let segs: [(String, Int, NSColor)] = [("规则", s.rule, MPG.text3), ("飞书", s.lark, MPG.cyan),
                                             ("AI", s.ai, MPG.accent), ("手动", s.manual, MPG.violet),
                                             ("纠正", s.fixed, MPG.amber)]
        if s.files > 0 {
            NSGraphicsContext.saveGraphicsState()
            track.addClip()
            var bx = barX
            for (_, n, c) in segs where n > 0 {
                let sw = barW * CGFloat(n) / CGFloat(s.files)
                c.setFill()
                NSRect(x: bx + 0.5, y: barY, width: max(sw - 1, 0.5), height: barH).fill()
                bx += sw
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        var lx: CGFloat = 22
        for (name, n, c) in segs where n > 0 {
            c.setFill()
            NSBezierPath(ovalIn: NSRect(x: lx, y: 64, width: 7, height: 7)).fill()
            lx += 11
            lx += text("\(name) \(n)", lx, 60, 10.5, MPG.text2) + 14
        }

        // 要你补充了多少次、最常因为什么
        var line3 = ""
        if s.files == 0 {
            line3 = "拖文件到猫身上，归位后这里会记下每次是谁定的、为什么没把握"
        } else if s.asked > 0 {
            line3 = "要你补充的 \(s.asked) 次：照推荐 \(s.confirmed) · 改道 \(s.rerouted)"
            if let d = s.topDoubt { line3 += " ｜ 最常问：\(d.0)（\(d.1) 次）" }
        } else if s.legacy == s.files {
            line3 = "都是老记录：只有「谁定的」，没有链条明细"
        } else {
            line3 = "系统都有把握，还没要你补充过"
        }
        text(line3, 22, 82, 11, MPG.text2)

        // 优化建议：改道到某家客户、而代号还没进别名表
        if shown.isEmpty {
            if s.files > 0 {
                text("优化建议：暂无。改道到某家客户、而代号还没进别名表时，这里会给出建议。", 22, 106, 11, MPG.text3)
            }
        } else {
            for (i, g) in shown.enumerated() {
                text("建议加别名：「\(g.token)」→ \(FD.display(g.client))（改道 \(g.count) 次）",
                     22, 106 + CGFloat(i) * 24, 11, MPG.text)
            }
        }
    }
}

// MARK: - 离线自检（豆包（办公模式）· 2026-12-11）

/// 归位判断链条的离线自检：用临时流水 + 临时别名表（`FILEDROP_ARCHIVE_FILE` / `FILEDROP_ALIAS_FILE`），不动真实数据
enum FDFilingSelfTest {
    static func run() -> Bool {
        var pass = 0, fail = 0
        func ok(_ name: String, _ cond: Bool) {
            if cond { pass += 1; print("  ✓ \(name)") } else { fail += 1; print("  ✗ \(name)") }
        }
        try? FileManager.default.removeItem(at: FDArchiveLog.file)
        FD.resetAliasCacheForTest()
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)

        func chain(_ steps: [String], _ suggested: String, asked: Bool = false, changed: Bool = false,
                   doubt: String = "", decided: String) -> FDChain {
            var c = FDChain()
            c.steps = steps; c.suggested = suggested; c.asked = asked; c.changed = changed
            c.doubt = doubt; c.decided = decided
            return c
        }
        func put(_ file: String, _ to: String, _ source: String, _ c: FDChain?, _ dt: TimeInterval) {
            var r = FDArchiveRecord(file: file, from: file, to: to, fullPath: "/tmp/" + file,
                                    source: source, confidence: "", time: t0.addingTimeInterval(dt))
            r.chain = c
            FDArchiveLog.append(r)
        }

        // 空流水
        var s = FDArchiveLog.stats()
        ok("空流水：0 个文件、比例 0", s.files == 0 && s.manualRatio == 0 && s.suggestions.isEmpty)
        ok("空流水：报告不崩", FDArchiveLog.report(s).contains("归位 0 个文件"))

        // 1) 老记录：只有「谁定的」
        put("老记录.pdf", "公司资料/会议纪要", "规则", nil, 0)
        // 2) 规则有把握，自动定
        put("周会纪要.md", "公司资料/会议纪要", "规则",
            chain(["规则：命中「周会」，没认出客户", "规则有把握，自动定 公司资料/会议纪要"],
                  "公司资料/会议纪要", decided: "规则"), 10)
        // 3) 飞书线索够硬，自动定
        put("[硬件资料] SC236_低温起振失败分析.pdf", "客户资料/2-BBPOS/硬件资料", "飞书",
            chain(["规则：没匹配到客户，归公司资料", "飞书线索：群聊「BBPOS 硬件」等（11 条证据）",
                   "飞书线索够硬，自动定 客户资料/2-BBPOS/硬件资料"],
                  "客户资料/2-BBPOS/硬件资料", decided: "飞书"), 20)
        // 4) AI 很确定，自动定
        put("认证_射频测试报告.pdf", "公司资料/认证资料", "AI",
            chain(["规则：命中「认证」，没认出客户", "AI 复核：公司资料/认证资料（high）",
                   "AI 很确定，自动定 公司资料/认证资料"],
                  "公司资料/认证资料", decided: "AI"), 30)
        // 5) 没把握 → 问你 → 你照推荐
        put("体检报告.pdf", "公司资料/其他", "手动",
            chain(["规则：没认出是哪家客户", "你拍板：照推荐 公司资料/其他"],
                  "公司资料/其他", asked: true, doubt: "没认出是哪家客户", decided: "手动"), 40)
        // 6) 没把握 → 问你 → 你改道
        put("Q390_硬件评审纪要.pdf", "客户资料/8-测试客户A/硬件资料", "手动",
            chain(["规则：没认出是哪家客户", "飞书线索：不够硬（1 条证据）",
                   "你改道到 客户资料/8-测试客户A/硬件资料"],
                  "公司资料/硬件资料", asked: true, changed: true, doubt: "飞书线索不够硬（1 条证据）", decided: "手动"), 50)
        // 7) 规则自动定，后来在归位页拖改
        put("SC999_原理图.pdf", "公司资料/硬件资料", "规则",
            chain(["规则：命中「原理图」，没认出客户", "规则有把握，自动定 公司资料/硬件资料"],
                  "公司资料/硬件资料", decided: "规则"), 60)
        put("SC999_原理图.pdf", "客户资料/9-测试客户B/硬件资料", "纠正",
            chain(["原判断：规则有把握，自动定 公司资料/硬件资料", "你在归位页拖到 客户资料/9-测试客户B/硬件资料"],
                  "公司资料/硬件资料", asked: true, changed: true, doubt: "事后纠正", decided: "纠正"), 70)

        let recs = FDArchiveLog.all()
        ok("流水 8 条", recs.count == 8)
        ok("老记录没有链条", recs.first?.chain == nil)
        ok("新记录有链条", recs.last?.chain?.steps.count == 2)
        let recent = FDArchiveLog.recent(2)
        ok("recent 新的在前", recent.first?.file == "SC999_原理图.pdf" && recent.count == 2)

        s = FDArchiveLog.stats()
        ok("文件数按文件名归并：7", s.files == 7)
        ok("规则 2 · 飞书 1 · AI 1", s.rule == 2 && s.lark == 1 && s.ai == 1)
        ok("手动 2 · 纠正 1 · 其他 0", s.manual == 2 && s.fixed == 1 && s.other == 0)
        ok("自动 4 · 手动 3", s.auto == 4 && s.hand == 3)
        ok("手动比例 3/7", abs(s.manualRatio - 3.0 / 7.0) < 1e-9)
        ok("问过你 3 次：照推荐 1 · 改道 2", s.asked == 3 && s.confirmed == 1 && s.rerouted == 2)
        ok("老记录 1 条", s.legacy == 1)
        ok("没把握的原因 3 种", s.doubts.count == 3)
        ok("改道 2 种", s.reroutes.count == 2)
        let s3 = FDArchiveLog.stats(recentWindow: 3)
        ok("近 3 个全是手动 · 更早 4 个全是自动", s3.recentFiles == 3 && s3.recentManual == 3
            && s3.beforeFiles == 4 && s3.beforeManual == 0)
        ok("别名建议：Q390、SC999", s.suggestions.count == 2
            && Set(s.suggestions.map { $0.token }) == ["Q390", "SC999"])
        let rep = FDArchiveLog.report(s)
        ok("报告里有手动比例 43%", rep.contains("手动比例 43%"))
        ok("报告里有优化建议", rep.contains("Q390") && rep.contains("SC999"))
        ok("链条明细", FDArchiveLog.detail(recs.last!).contains("你在归位页拖到"))

        // 加进别名表后建议消失
        ok("加别名 Q390", FD.addAlias("Q390", "8-测试客户A"))
        ok("别名表小写存", FD.alias["q390"] == "8-测试客户A")
        ok("重复加不进去", !FD.addAlias("Q390", "8-测试客户A"))
        s = FDArchiveLog.stats()
        ok("加一条后建议剩 1 条", s.suggestions.count == 1 && s.suggestions[0].token == "SC999")
        ok("加第二条", FD.addAlias("SC999", "9-测试客户B"))
        ok("建议清空", FDArchiveLog.stats().suggestions.isEmpty)

        // 趋势窗口
        let s2 = FDArchiveLog.stats(recentWindow: 30)
        ok("窗口 30 时不拆趋势", s2.beforeFiles == 0 && s2.recentFiles == 7)

        // 容错：非法 UTF-8 字节、断行残片、空行不能让整本流水变空（豆包（办公模式）· 2026-12-18 现场事故）
        var junk = Data()
        junk.append(contentsOf: "\n".data(using: .utf8)!)
        junk.append(contentsOf: "v1.0.xlsx\",\"t\":\"broken\"}\n".data(using: .utf8)!)
        junk.append(contentsOf: [0x8e, 0x9f])
        junk.append(contentsOf: "半截中文残片\n".data(using: .utf8)!)
        if let h = try? FileHandle(forWritingTo: FDArchiveLog.file) {
            h.seekToEndOfFile(); h.write(junk); try? h.close()
        }
        put("坏字节后的新记录.pdf", "公司资料/通用文档", "规则", nil, 80)
        let tolerant = FDArchiveLog.all()
        ok("坏字节 / 残片 / 空行不拖垮整本流水（读到 9 条）", tolerant.count == 9)
        ok("坏字节之后的好记录照样读得到", tolerant.last?.file == "坏字节后的新记录.pdf")
        ok("容错后统计仍然可用", FDArchiveLog.stats().files == 8)
        let fixed = FDArchiveLog.repair()
        ok("repair 保留 9 行好记录", fixed.kept == 9)
        ok("repair 丢掉残片坏行（≥2）", fixed.dropped >= 2)
        ok("repair 后文件本身已是干净 UTF-8",
           (try? String(contentsOf: FDArchiveLog.file, encoding: .utf8)) != nil)
        ok("repair 再跑一次没有东西可丢", FDArchiveLog.repair().dropped == 0)
        ok("repair 留了备份", (try? FileManager.default.contentsOfDirectory(atPath: FDArchiveLog.file.deletingLastPathComponent().path)
            .contains { $0.hasPrefix("archive.jsonl.corrupt-") && $0.hasSuffix(".bak") }) == true)

        print("归位链条自检：\(pass) 项通过，\(fail) 项失败")
        return fail == 0
    }
}
