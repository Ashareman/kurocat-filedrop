//  周报：把本周的剪藏、素材、完成项、归档流水聚成一篇。
//
//  素材来源（点「记入周报」即时攒）：
//    vault/00_收件箱/周报素材/2026-W49.md
//  输出：
//    vault/00_收件箱/周报/周报-2026-W49.md

import Foundation

enum FDWeekly {

    // MARK: 周

    static func weekKey(_ d: Date = Date()) -> String {
        var cal = Calendar(identifier: .iso8601)
        cal.firstWeekday = 2
        let y = cal.component(.yearForWeekOfYear, from: d)
        let w = cal.component(.weekOfYear, from: d)
        return String(format: "%04d-W%02d", y, w)
    }

    static func weekRange(_ d: Date = Date()) -> (start: Date, end: Date) {
        var cal = Calendar(identifier: .iso8601)
        cal.firstWeekday = 2
        let start = cal.dateInterval(of: .weekOfYear, for: d)?.start ?? d
        return (start, cal.date(byAdding: .day, value: 6, to: start) ?? d)
    }

    static var materialDir: URL { FD.vault.appendingPathComponent("00_收件箱/周报素材") }
    static var weeklyDir: URL { FD.vault.appendingPathComponent("00_收件箱/周报") }

    static func materialFile(_ key: String = weekKey()) -> URL {
        materialDir.appendingPathComponent("\(key).md")
    }

    // MARK: 记入素材

    /// 剪贴板点「记入周报」走这里：一条一行，带上时间
    @discardableResult
    static func appendMaterial(_ text: String, source: String = "剪贴板") -> URL {
        let fm = FileManager.default
        try? fm.createDirectory(at: materialDir, withIntermediateDirectories: true)
        let f = materialFile()
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        df.locale = Locale(identifier: "zh_CN")

        let one = firstLine(text)
        var body = ""
        if !fm.fileExists(atPath: f.path) {
            body += "# 周报素材 · \(weekKey())\n\n> 复制时点「记入周报」会攒到这里，周五一起整理。\n\n"
        }
        body += "- \(df.string(from: Date())) **\(one)**（\(source)）\n"
        // 内容超过一行就留个引用块，方便周五回看原文
        if text.count > one.count {
            let quote = text
                .split(separator: "\n", omittingEmptySubsequences: true)
                .prefix(6)
                .map { "  > " + $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: "\n")
            body += quote + "\n"
        }
        append(body, to: f)
        FD.log("周报素材 +1：\(one.prefix(24))")
        return f
    }

    private static func firstLine(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = t.split(separator: "\n").first.map(String.init) ?? t
        let s = line.trimmingCharacters(in: .whitespaces)
        return s.count > 40 ? String(s.prefix(39)) + "…" : s
    }

    /// 豆包（办公模式）· 2026-12-14：剪贴板里的图片记入周报素材。
    /// 图片先落到收件箱的「剪藏图片」，这里只留一行 + 缩进嵌图（收集时嵌图行不算一条）。
    @discardableResult
    static func appendImageMaterial(_ img: FDClipImage, source: String = "剪贴板") -> URL? {
        guard let file = FDClip.writeImage(img) else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: materialDir, withIntermediateDirectories: true)
        let f = materialFile()
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        df.locale = Locale(identifier: "zh_CN")

        var body = ""
        if !fm.fileExists(atPath: f.path) {
            body += "# 周报素材 · \(weekKey())\n\n> 复制时点「记入周报」会攒到这里，周五一起整理。\n\n"
        }
        body += "- \(df.string(from: Date())) **\(FDClip.imageTitle(img))**（\(source)）\n"
        body += "  ![[\(file.lastPathComponent)]]\n"
        append(body, to: f)
        FD.log("周报素材 +1：图片")
        return f
    }

    private static func append(_ s: String, to f: URL) {
        if let h = try? FileHandle(forWritingTo: f) {
            h.seekToEndOfFile()
            h.write(s.data(using: .utf8) ?? Data())
            try? h.close()
        } else {
            try? s.write(to: f, atomically: true, encoding: .utf8)
        }
    }

    // MARK: 收集本周

    struct Collected {
        var clips: [(day: String, text: String)] = []
        var materials: [String] = []
        var done: [(day: String, text: String)] = []
        var pending: [(day: String, text: String)] = []
        var filed: [(day: String, text: String)] = []
    }

    static func collect() -> Collected {
        var c = Collected()
        let fm = FileManager.default
        let (start, _) = weekRange()
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")

        // 1. 本周每天的剪藏文件
        let inbox = FD.vault.appendingPathComponent("00_收件箱")
        var day = start
        while day <= Date() {
            let p = inbox.appendingPathComponent("剪藏-\(df.string(from: day)).md")
            if let t = try? String(contentsOf: p, encoding: .utf8) {
                for line in t.split(separator: "\n") where line.hasPrefix("## ") {
                    // ## 14:05 · 标题
                    let body = line.replacingOccurrences(of: "## ", with: "")
                    c.clips.append((df.string(from: day), body))
                }
            }
            day = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? Date()
        }

        // 2. 手攒的素材
        if let t = try? String(contentsOf: materialFile(), encoding: .utf8) {
            for line in t.split(separator: "\n") {
                let s = line.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("- ") { c.materials.append(String(s.dropFirst(2))) }
            }
        }

        // 3. 待办：完成的 / 还挂着的
        let todoFile = inbox.appendingPathComponent("剪藏待办.md")
        if let t = try? String(contentsOf: todoFile, encoding: .utf8) {
            for line in t.split(separator: "\n") {
                let s = line.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("- [x]") {
                    // 只收本周勾掉的：行尾有 ✅yyyy-MM-dd 才算数，老数据没有日期就不列
                    guard let r = s.range(of: "✅\\s*\\d{4}-\\d{2}-\\d{2}", options: .regularExpression) else { continue }
                    let stamp = String(s[r]).replacingOccurrences(of: "✅", with: "").trimmingCharacters(in: .whitespaces)
                    let (start, _) = weekRange()
                    let df2 = DateFormatter()
                    df2.dateFormat = "yyyy-MM-dd"
                    df2.locale = Locale(identifier: "en_US_POSIX")
                    guard let when = df2.date(from: stamp), when >= start else { continue }
                    var body = String(s.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    body = body.replacingOccurrences(of: String(s[r]), with: "").trimmingCharacters(in: .whitespaces)
                    c.done.append((stamp, body))
                } else if s.hasPrefix("- [ ]") {
                    c.pending.append((weekKey(), String(s.dropFirst(5)).trimmingCharacters(in: .whitespaces)))
                }
            }
        }

        // 4. 本周归档流水
        let arch = FD.state.appendingPathComponent("archive.jsonl")
        if let t = try? String(contentsOf: arch, encoding: .utf8) {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let iso2 = ISO8601DateFormatter()
            for line in t.split(separator: "\n") {
                guard let d = line.data(using: .utf8),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let ts = o["t"] as? String,
                      let when = iso.date(from: ts) ?? iso2.date(from: ts),
                      when >= start else { continue }
                let to = (o["to"] as? String) ?? ""
                let file = (o["file"] as? String) ?? ""
                c.filed.append((df.string(from: when), "\(file) → \(to)"))
            }
        }
        _ = fm
        return c
    }

    // MARK: 生成

    /// 生成并返回文件路径；已存在则覆盖（当天可反复重写）
    @discardableResult
    static func generate() -> URL? {
        let key = weekKey()
        let c = collect()
        let df = DateFormatter()
        df.dateFormat = "MM.dd"
        let (s, e) = weekRange()

        var out = "# \(key) 周报（\(df.string(from: s))–\(df.string(from: e))）\n\n"

        out += "## 这周收进来的\n\n"
        if c.materials.isEmpty && c.clips.isEmpty {
            out += "_没有记录。复制东西时点「记入周报」就会攒进来。_\n\n"
        } else {
            for m in c.materials { out += "- \(m)\n" }
            // 剪藏只列标题，避免刷屏
            let clipHeads = c.clips.map { $0.text }
            let shown = clipHeads.prefix(10)
            for h in shown { out += "- \(h)\n" }
            if clipHeads.count > shown.count {
                out += "- …另有 \(clipHeads.count - shown.count) 条剪藏\n"
            }
            out += "\n"
        }

        out += "## 做完的\n\n"
        if c.done.isEmpty { out += "_这周没有勾掉的条目。_\n\n" }
        else { for d in c.done { out += "- [x] \(d.text)\n" }; out += "\n" }

        out += "## 还挂着\n\n"
        if c.pending.isEmpty { out += "_没有未完成项。_\n\n" }
        else {
            for p in c.pending.prefix(12) { out += "- [ ] \(p.text)\n" }
            if c.pending.count > 12 { out += "- …另有 \(c.pending.count - 12) 条\n" }
            out += "\n"
        }

        out += "## 归档\n\n"
        if c.filed.isEmpty { out += "_这周没有归档记录。_\n\n" }
        else {
            out += "本周归入 \(c.filed.count) 份文件，最近 8 条：\n\n"
            for f in c.filed.suffix(8) { out += "- \(f.text)\n" }
            out += "\n"
        }

        out += "## 下周建议\n\n"
        out += suggest(c)

        do {
            try FileManager.default.createDirectory(at: weeklyDir, withIntermediateDirectories: true)
            let f = weeklyDir.appendingPathComponent("周报-\(key).md")
            try out.write(to: f, atomically: true, encoding: .utf8)
            FD.log("周报已生成：\(f.lastPathComponent)（素材 \(c.materials.count) 条 / 剪藏 \(c.clips.count) 条 / 待办 \(c.pending.count) 条）")
            return f
        } catch {
            FD.log("周报生成失败：\(error.localizedDescription)")
            return nil
        }
    }

    /// 规则版建议：挑还挂着的、且这周没碰过的主题
    private static func suggest(_ c: Collected) -> String {
        guard !c.pending.isEmpty else {
            return "_这周收尾得挺干净，可以往前看一步。_\n"
        }
        var s = ""
        let head = c.pending.prefix(3).map { "「\($0.text.prefix(24))」" }.joined(separator: "、")
        s += "- 先清掉这 \(min(3, c.pending.count)) 条最老的：\(head)\n"
        if c.materials.isEmpty {
            s += "- 这周几乎没有素材沉淀，下周复制到有用的东西记得点「记入周报」\n"
        }
        if c.filed.count > 20 {
            s += "- 归档了 \(c.filed.count) 份，建议抽 10 分钟扫一遍，看有没有该补笔记的\n"
        }
        return s
    }
}
