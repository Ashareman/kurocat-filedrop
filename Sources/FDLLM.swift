//
//  FDLLM.swift
//  规则的第二次意见：只在不那么确定的时候问模型，问完仍由你拍板。
//

import Foundation

// MARK: - 配置

struct FDLLMConfig {
    var provider: String = "ollama"          // ollama | openai
    var baseURL: String = "http://127.0.0.1:11434"
    var model: String = "qwen2.5:7b"
    var apiKey: String = ""
    var enabled: Bool = true

    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/llm.json")
    }

    static func load() -> FDLLMConfig {
        guard let d = try? Data(contentsOf: file),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            return FDLLMConfig()
        }
        var c = FDLLMConfig()
        if let v = o["provider"] as? String { c.provider = v }
        if let v = o["baseURL"] as? String { c.baseURL = v }
        if let v = o["model"] as? String { c.model = v }
        if let v = o["apiKey"] as? String { c.apiKey = v }
        if let v = o["enabled"] as? Bool { c.enabled = v }
        // 也接受环境变量，省得把 key 写进文件
        if c.apiKey.isEmpty {
            for k in ["DEEPSEEK_API_KEY", "OPENAI_API_KEY", "LLM_API_KEY"] {
                if let v = ProcessInfo.processInfo.environment[k], !v.isEmpty { c.apiKey = v; break }
            }
        }
        return c
    }

    static func saveSample() {
        let fm = FileManager.default
        if fm.fileExists(atPath: file.path) { return }
        try? fm.createDirectory(at: file.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        let sample: [String: Any] = [
            "provider": "ollama",
            "baseURL": "http://127.0.0.1:11434",
            "model": "qwen2.5:7b",
            "apiKey": "",
            "enabled": true
        ]
        if let d = try? JSONSerialization.data(withJSONObject: sample,
                                               options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: file)
        }
    }
}

// MARK: - 调用

enum FDLLM {

    struct Verdict {
        var category: String
        var target: String
        var confidence: String
        var reason: String
    }

    private static var availCache: Bool?
    private static var availAt = Date.distantPast

    /// 不阻塞：ollama 的连通性检查丢到后台，先返回上次结果
    static var available: Bool {
        // 豆包（办公模式）· 2026-12-14：`FILEDROP_LLM=off` 只给离线自检用，不调模型
        if ProcessInfo.processInfo.environment["FILEDROP_LLM"] == "off" { return false }
        let c = FDLLMConfig.load()
        guard c.enabled else { return false }
        if c.provider != "ollama" { return !c.apiKey.isEmpty }
        if let v = availCache, Date().timeIntervalSince(availAt) < 60 { return v }
        DispatchQueue.global(qos: .utility).async {
            let ok = ping(c)
            DispatchQueue.main.async { availCache = ok; availAt = Date() }
        }
        return availCache ?? false
    }

    private static func ping(_ c: FDLLMConfig) -> Bool {
        guard let u = URL(string: c.baseURL + "/api/tags") else { return false }
        var req = URLRequest(url: u)
        req.timeoutInterval = 1.5
        var ok = false
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, _, _ in
            if let d = data, let s = String(data: d, encoding: .utf8) {
                ok = s.contains(c.model.split(separator: ":").first.map(String.init) ?? c.model)
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 2)
        return ok
    }

    /// 同步调用（后台队列里用），失败返回 nil
    /// 通用一问一答：给 prompt，返回纯文本。失败返回 nil。
    static func ask(_ prompt: String, timeout: TimeInterval = 20) -> String? {
        let cfg = FDLLMConfig.load()
        guard cfg.enabled else { return nil }

        let urlStr: String
        var payload: [String: Any]
        if cfg.provider == "ollama" {
            urlStr = cfg.baseURL + "/api/generate"
            payload = ["model": cfg.model, "prompt": prompt, "stream": false]
        } else {
            urlStr = cfg.baseURL.hasSuffix("/v1") ? cfg.baseURL + "/chat/completions"
                                                  : cfg.baseURL + "/v1/chat/completions"
            payload = ["model": cfg.model,
                       "messages": [["role": "user", "content": prompt]],
                       "temperature": 0.2]
        }
        guard let u = URL(string: urlStr),
              let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }

        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.httpBody = data
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !cfg.apiKey.isEmpty {
            req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        }

        let sem = DispatchSemaphore(value: 0)
        var out: String?
        URLSession.shared.dataTask(with: req) { d, _, _ in
            defer { sem.signal() }
            guard let d else { return }
            if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                if let choices = o["choices"] as? [[String: Any]],
                   let msg = choices.first?["message"] as? [String: Any],
                   let c = msg["content"] as? String {
                    out = c
                } else if let c = o["response"] as? String {
                    out = c
                }
            }
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 2)
        return out?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 豆包（办公模式）· 2026-12-11：`lark` 是飞书里搜到的相关文件与相似聊天记录，一并给模型当依据
    static func classify(fileName: String, content: String?, clients: [String],
                         allowed: [String], hint: String, lark: String = "") -> Verdict? {
        let cfg = FDLLMConfig.load()
        guard cfg.enabled else { return nil }

        let body = String((content ?? "").prefix(1200))
        let prompt = """
        你是文件归档助手。根据文件名和正文片段判断归属。

        操作规范（必须遵守）：
        \(FDAISkills.block(FDAISkillID.filingClassify))

        类别只能从这些里选：客户资料、公司资料、个人隐私资料、学习资料、紧急资料。
        客户目录候选（仅当类别是客户资料时用）：\(clients.joined(separator: "、"))

        若类别是客户资料，target 必须从上面的客户目录里原样选一个。
        其他类别的 target 只能从这些里选，不许自创：\(allowed.joined(separator: "、"))

        规则引擎的初步判断：\(hint)
        \(lark.isEmpty ? "" : "\n" + lark + "\n")
        文件名：\(fileName)
        正文片段：
        \(body.isEmpty ? "（读不到正文）" : body)

        只输出一个 JSON，不要任何解释文字：
        {"category":"类别","target":"客户目录名或子主题","confidence":"high|mid|low","reason":"不超过20字"}
        """

        let urlStr: String
        var payload: [String: Any]
        if cfg.provider == "ollama" {
            urlStr = cfg.baseURL + "/api/generate"
            payload = ["model": cfg.model, "prompt": prompt, "stream": false, "format": "json"]
        } else {
            urlStr = cfg.baseURL.hasSuffix("/v1") ? cfg.baseURL + "/chat/completions"
                                                  : cfg.baseURL + "/v1/chat/completions"
            payload = ["model": cfg.model,
                       "messages": [["role": "user", "content": prompt]],
                       "temperature": 0]
        }

        guard let u = URL(string: urlStr),
              let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.httpBody = data
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if cfg.provider != "ollama", !cfg.apiKey.isEmpty {
            req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        }

        var result: Verdict?
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { d, _, err in
            defer { sem.signal() }
            guard let d else { return }
            guard let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
            let text: String
            if cfg.provider == "ollama" {
                text = (root["response"] as? String) ?? ""
            } else {
                let ch = (root["choices"] as? [[String: Any]])?.first
                text = ((ch?["message"] as? [String: Any])?["content"] as? String) ?? ""
            }
            guard let inner = extractJSON(text),
                  let o = try? JSONSerialization.jsonObject(with: inner) as? [String: Any],
                  let cat = o["category"] as? String else { return }
            var t = (o["target"] as? String) ?? ""
            // 不在允许清单里的自创名字一律作废，交回规则
            if cat == "客户资料" {
                if !clients.contains(t) { t = "" }
            } else if !allowed.contains(t) {
                t = ""
            }
            result = Verdict(category: cat, target: t,
                             confidence: (o["confidence"] as? String) ?? "mid",
                             reason: (o["reason"] as? String) ?? "")
        }.resume()
        _ = sem.wait(timeout: .now() + 15)
        FDAISkills.noteCall(FDAISkillID.filingClassify, ok: result != nil)
        return result
    }

    /// 豆包（办公模式）· 2026-12-10：给文件起标签。可以自创，不受归档类别框架限制
    static func tag(fileName: String, content: String?, candidates: [String],
                    vocab: [String], userTags: [String]) -> [String]? {
        let cfg = FDLLMConfig.load()
        guard cfg.enabled else { return nil }
        let body = String((content ?? "").prefix(1200))
        let prompt = """
        你是文件标签助手。给这个文件起 2–5 个标签，方便以后靠标签找回它。

        操作规范（必须遵守）：
        \(FDAISkills.block(FDAISkillID.filingTag))

        这个文件已经有人工标签：\(userTags.isEmpty ? "（无）" : userTags.joined(separator: "、"))

        已有标签（常用的在前）：\(vocab.isEmpty ? "（还没有）" : vocab.joined(separator: "、"))
        规则引擎的候选：\(candidates.isEmpty ? "（无）" : candidates.joined(separator: "、"))

        文件名：\(fileName)
        正文片段：
        \(body.isEmpty ? "（读不到正文）" : body)

        只输出一个 JSON，不要任何解释文字：
        {"tags":["标签1","标签2"]}
        """
        guard let text = ask(prompt, timeout: 16) else {
            FDAISkills.noteCall(FDAISkillID.filingTag, ok: false)
            return nil
        }
        guard let inner = extractJSON(text),
              let o = try? JSONSerialization.jsonObject(with: inner) as? [String: Any],
              let arr = o["tags"] as? [String] else {
            FDAISkills.noteCall(FDAISkillID.filingTag, ok: false)
            FDAISkills.noteFailure(FDAISkillID.filingTag, input: fileName, output: text, why: "不是 JSON")
            return nil
        }
        FDAISkills.noteCall(FDAISkillID.filingTag, ok: true)
        let base = (fileName as NSString).deletingPathExtension.lowercased()
        var out: [String] = []
        for raw in arr {
            guard let t = FDTags.clean(raw) else { continue }
            if t.lowercased() == base { continue }
            if out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { continue }
            out.append(t)
            if out.count >= 5 { break }
        }
        return out
    }

    /// 模型有时会包一层 ```json，抠出来
    static func extractJSON(_ s: String) -> Data? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = t.range(of: "```json") { t = String(t[a.upperBound...]) }
        if let a = t.range(of: "```") { t = String(t[..<a.lowerBound]) }
        if let a = t.firstIndex(of: "{"), let b = t.lastIndex(of: "}") {
            return String(t[a...b]).data(using: .utf8)
        }
        return nil
    }
}

// MARK: - 反馈学习

enum FDLearn {
    static var file: URL {
        // 豆包（办公模式）· 2026-12-14：`FILEDROP_LEARN_FILE` 只给命令行自检用，不动真实学习记录
        if let p = ProcessInfo.processInfo.environment["FILEDROP_LEARN_FILE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/feedback.jsonl")
    }

    /// 记录一次「谁建议的 / 最后放哪了」
    static func record(fileName: String, suggested: String, chosen: String, via: String) {
        let row: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: Date()),
            "file": fileName,
            "suggested": suggested,
            "chosen": chosen,
            "via": via
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: row),
              var s = String(data: d, encoding: .utf8) else { return }
        s += "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile(); h.write(s.data(using: .utf8)!); try? h.close()
        } else {
            try? s.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// 有效词：ASCII 至少 3 字符，或中文双字（切词后中文都是 2 字）
    static func useful(_ t: String) -> Bool {
        if t.count >= 3 { return true }
        guard t.count == 2 else { return false }
        return t.unicodeScalars.allSatisfy { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
    }

    private static var cache: [String: [String: Int]] = [:]
    private static var cachedAt = Date.distantPast

    /// 词 → 类别 的历史选择次数（只统计被改过的那两次以上）
    static func boosts() -> [String: [String: Int]] {
        if Date().timeIntervalSince(cachedAt) < 60, !cache.isEmpty { return cache }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            cache = [:]; cachedAt = Date(); return [:]
        }
        var m: [String: [String: Int]] = [:]
        for line in text.split(separator: "\n") {
            guard let d = line.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let f = o["file"] as? String,
                  let chosen = o["chosen"] as? String, !chosen.isEmpty else { continue }
            for t in FDMatcher.shared.tokens(FDRename.stripped(f)) where useful(t) {
                m[t, default: [:]][chosen, default: 0] += 1
            }
        }
        cache = m
        cachedAt = Date()
        return m
    }

    /// 这条文件以前被手动改到哪个完整路径（≥2 次才算数）
    static func bestLabel(fileName: String) -> (label: String, count: Int)? {
        let b = boosts()
        guard !b.isEmpty else { return nil }
        var tally: [String: Int] = [:]
        for t in FDMatcher.shared.tokens(FDRename.stripped(fileName)) where useful(t) {
            if let m = b[t] { for (k, v) in m { tally[k, default: 0] += v } }
        }
        guard let top = tally.max(by: { $0.value < $1.value }), top.value >= 2 else { return nil }
        // 报「改过几次」而不是词票总数：取该标签下单 token 的最大次数
        var real = 0
        for t in FDMatcher.shared.tokens(fileName) where useful(t) {
            if let n = b[t]?[top.key] { real = max(real, n) }
        }
        return (top.key, max(real, 2))
    }

    /// 给某个候选加的分：同一词被手动选过 N 次，加 N×2.5
    static func bonus(fileName: String, candidate: String) -> Double {
        let b = boosts()
        guard !b.isEmpty else { return 0 }
        var sum = 0.0
        for t in FDMatcher.shared.tokens(FDRename.stripped(fileName)) where useful(t) {
            if let n = b[t]?[candidate] { sum += Double(n) * 2.5 }
        }
        return min(sum, 15)
    }
}
