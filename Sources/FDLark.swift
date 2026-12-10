//
//  FDLark.swift
//  飞书接入层：找 lark-cli、跑命令、读写 ~/.filedrop/lark.json。
//  所有飞书操作都走 lark-cli（代表本人），不存任何密钥。
//
//  豆包（办公模式）· 2026-12-10 新增
//

import Foundation
import CryptoKit

// MARK: - 小工具

extension String {
    /// 去掉首尾空白
    var lkTrim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum FDLark {

    /// 后台队列：所有跑命令、扫库、写文件的活都放这儿
    static let queue = DispatchQueue(label: "kurocat.lark", qos: .utility)

    // MARK: 状态文件

    /// `KUROCAT_LARK_STATE` 只给测试用，指向别处就不动真实状态
    static var stateFile: URL {
        if let p = ProcessInfo.processInfo.environment["KUROCAT_LARK_STATE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FD.state.appendingPathComponent("lark.json")
    }

    private static let lock = NSLock()

    static func state() -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        guard let d = try? Data(contentsOf: stateFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }

    /// 读一段 → 改 → 写回，全程持锁
    static func updateState(_ mutate: (inout [String: Any]) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var o: [String: Any] = [:]
        if let d = try? Data(contentsOf: stateFile),
           let x = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { o = x }
        mutate(&o)
        let fm = FileManager.default
        try? fm.createDirectory(at: stateFile.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: o,
                                              options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: stateFile, options: .atomic)
        }
    }

    static func section(_ key: String) -> [String: Any] {
        (state()[key] as? [String: Any]) ?? [:]
    }

    static func setSection(_ key: String, _ v: [String: Any]) {
        updateState { $0[key] = v }
    }

    // MARK: 找 lark-cli

    private static var cliCache: String?

    private static func executable(_ p: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: p)
    }

    /// 依次找：环境变量 → 状态文件里的 cli_path → 常见安装位置 → 登录 shell 的 PATH。
    /// Windows 上同名可执行文件是 lark-cli.exe，候选里一并带上。
    static func cliPath() -> String? {
        let env = ProcessInfo.processInfo.environment
        if let p = env["KUROCAT_LARK_CLI"], !p.isEmpty, executable(p) { return p }
        if let p = state()["cli_path"] as? String, !p.isEmpty, executable(p) { return p }
        if let c = cliCache, executable(c) { return c }
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var cands: [String] = []
        for d in [".local/bin", ".bun/bin", ".npm-global/bin", "bin"] {
            cands.append("\(home)/\(d)/lark-cli")
            cands.append("\(home)/\(d)/lark-cli.exe")
        }
        cands += ["/opt/homebrew/bin/lark-cli", "/usr/local/bin/lark-cli", "/usr/bin/lark-cli"]
        // 豆包办公模式的沙箱里也有一份（这台机器上实测可用）
        let envRoot = "\(home)/Library/Application Support/DoubaoWork/Default/sandbox_envs_dir/envs"
        if let dirs = try? fm.contentsOfDirectory(atPath: envRoot) {
            for d in dirs.sorted().reversed() {
                cands.append("\(envRoot)/\(d)/override_dlcs/bin/lark-cli")
            }
        }
        for c in cands where executable(c) {
            cliCache = c
            updateState { $0["cli_path"] = c }   // 下次直接从状态文件拿
            return c
        }
        // 登录 shell：用户自己装的（npm -g、brew、nvm）通常只有这里能找到
        for sh in ["/bin/zsh", "/bin/bash"] where executable(sh) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: sh)
            p.arguments = ["-lc", "command -v lark-cli"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            guard (try? p.run()) != nil else { continue }
            let d = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let path = (String(data: d, encoding: .utf8) ?? "").lkTrim
            if !path.isEmpty, executable(path) { cliCache = path; return path }
        }
        return nil
    }

    static var cliInstalled: Bool { cliPath() != nil }

    // MARK: 跑命令

    struct Result {
        var ok: Bool
        var json: [String: Any]
        var error: String
        var data: [String: Any] { (json["data"] as? [String: Any]) ?? [:] }
    }

    /// 同步跑一条 lark-cli 命令（只在后台队列里调）。默认代表本人（--as user）。
    @discardableResult
    static func run(_ args: [String], timeout: TimeInterval = 90) -> Result {
        spawn(args, input: nil, timeout: timeout)
    }

    /// 带一段文本参数走 stdin（lark-cli 的 --content / --text / --markdown 支持 `-`）
    @discardableResult
    static func runStdin(_ args: [String], input: Data, timeout: TimeInterval = 90) -> Result {
        spawn(args, input: input, timeout: timeout)
    }

    private static func spawn(_ args: [String], input: Data?, timeout: TimeInterval) -> Result {
        guard let cli = cliPath() else {
            return Result(ok: false, json: [:],
                          error: "找不到 lark-cli。装好后可用环境变量 KUROCAT_LARK_CLI 指定路径。")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cli)
        p.arguments = args + ["--as", "user"]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        if let input {
            let inp = Pipe()
            p.standardInput = inp
            // 写完必须关掉，否则子进程一直等输入
            DispatchQueue.global().async {
                inp.fileHandleForWriting.write(input)
                try? inp.fileHandleForWriting.close()
            }
        }
        do { try p.run() } catch {
            return Result(ok: false, json: [:], error: "启动 lark-cli 失败：\(error.localizedDescription)")
        }
        // 两根管子分开读，免得一边写满把另一边堵死
        var od = Data(), ed = Data()
        let g = DispatchGroup()
        DispatchQueue.global().async(group: g) { od = out.fileHandleForReading.readDataToEndOfFile() }
        DispatchQueue.global().async(group: g) { ed = err.fileHandleForReading.readDataToEndOfFile() }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        p.waitUntilExit()
        g.wait()
        killer.cancel()

        let text = String(data: od, encoding: .utf8) ?? ""
        guard let o = try? JSONSerialization.jsonObject(with: od) as? [String: Any] else {
            let e = (String(data: ed, encoding: .utf8) ?? "").lkTrim
            let m = (e.isEmpty ? text : e).lkTrim
            return Result(ok: false, json: [:], error: m.isEmpty ? "lark-cli 没有返回内容" : String(m.prefix(240)))
        }
        let ok = (o["ok"] as? Bool) ?? false
        var msg = ""
        if let e = o["error"] as? [String: Any] { msg = (e["message"] as? String) ?? "" }
        else if let e = o["error"] as? String { msg = e }
        return Result(ok: ok, json: o, error: msg)
    }

    /// 带一段 JSON 参数：写临时文件再传 @路径，避开引号转义。
    /// lark-cli 的 @文件 只认 cwd / /tmp / ~/Doubao 等白名单目录（实测 ~/.filedrop 不在里面），
    /// 所以临时文件放 /tmp；真被白名单拒了就退回内联 JSON（校验失败时不会产生写入，重试安全）。
    @discardableResult
    static func runJSON(_ args: [String], json: Any, timeout: TimeInterval = 90) -> Result {
        guard let d = try? JSONSerialization.data(withJSONObject: json) else {
            return Result(ok: false, json: [:], error: "参数序列化失败")
        }
        #if os(Windows)
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        #else
        let dir = URL(fileURLWithPath: "/tmp")
        #endif
        let f = dir.appendingPathComponent("kurocat-lark-\(UUID().uuidString).json")
        try? d.write(to: f)
        defer { try? FileManager.default.removeItem(at: f) }
        let r = run(args + ["--json", "@\(f.path)"], timeout: timeout)
        if !r.ok, r.error.contains("file path") || r.error.contains("allowlist"),
           let s = String(data: d, encoding: .utf8), s.utf8.count < 100_000 {
            return run(args + ["--json", s], timeout: timeout)
        }
        return r
    }

    // MARK: 取值

    /// JSON 里的 null / 缺失都返回 nil
    static func str(_ v: Any?) -> String? {
        guard let v, !(v is NSNull) else { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    /// 多维表格单选 / 多选单元格 → 第一个选项
    static func select(_ v: Any?) -> String? {
        if let a = v as? [Any] { return str(a.first) }
        return str(v)
    }

    /// 人员单元格 → (open_id, 名字)
    static func user(_ v: Any?) -> (id: String, name: String)? {
        guard let a = v as? [[String: Any]], let f = a.first else { return nil }
        let id = str(f["id"]) ?? ""
        guard !id.isEmpty else { return nil }
        return (id, str(f["name"]) ?? "")
    }

    static func now() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        return df.string(from: Date())
    }

    static func isoNow() -> String { ISO8601DateFormatter().string(from: Date()) }

    /// 多维表格读回来的时间（2026-12-10T21:21:50.000+08:00）或 ISO8601 → 本地时间 2026-12-10 21:21
    static func prettyTime(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "" }
        let iso = ISO8601DateFormatter()
        var d = iso.date(from: s)
        if d == nil {
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            d = iso.date(from: s)
        }
        if let d {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm"
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone.current
            return df.string(from: d)
        }
        let t = s.replacingOccurrences(of: "T", with: " ")
        if let i = t.firstIndex(of: ".") { return String(t[..<i]).prefix(16).description }
        if let i = t.firstIndex(of: "+") { return String(t[..<i]).prefix(16).description }
        return String(t.prefix(16))
    }

    /// 稳定主键：来源 + 文本 + 笔记相对路径 的 SHA-256 前 16 位。
    /// 换行、挪目录会变；同一条待办在猫和飞书之间靠它对上号。
    static func stableKey(source: String, text: String, noteRel: String) -> String {
        let code = ["知识库": "kb", "剪藏": "clip", "生活": "life",
                    "飞书": "fs", "任务": "task", "飞书表格": "tbl"][source] ?? "x"
        let digest = SHA256.hash(data: Data("\(source)|\(text)|\(noteRel)".utf8))
        let hex = digest.compactMap { String(format: "%02x", $0) }.joined()
        return code + "-" + hex.prefix(16)
    }

    // MARK: 群与消息

    struct Chat {
        var id = ""
        var name = ""
    }

    /// 闲聊群不进识别与吸收
    static let noiseWords = ["羽毛球", "协会", "食堂", "篮球", "团建", "生日", "福利",
                             "招聘", "班车", "拼车", "外卖", "健身", "读书会", "闲置"]

    /// 我所在的正常群（不含单聊）
    static func chats(limit: Int = 60) -> [Chat] {
        let r = run(["im", "+chat-list", "--page-limit", "\(limit)"], timeout: 45)
        guard r.ok, let arr = r.data["chats"] as? [[String: Any]] else { return [] }
        var out: [Chat] = []
        for c in arr {
            guard (c["chat_status"] as? String) == "normal" else { continue }
            if let mode = c["chat_mode"] as? String, mode != "group" { continue }
            let id = str(c["chat_id"]) ?? ""
            guard !id.isEmpty else { continue }
            let name = str(c["name"]) ?? ""
            if noiseWords.contains(where: { name.contains($0) }) { continue }
            out.append(Chat(id: id, name: name))
        }
        return out
    }

    /// 某个群的消息（新的在前）。`since` 是 ISO8601 起点。
    static func messages(chatID: String, since: String? = nil, pages: Int = 1,
                         pageSize: Int = 50) -> [[String: Any]] {
        var args = ["im", "+chat-messages-list", "--chat-id", chatID, "--order", "desc",
                    "--page-size", "\(pageSize)", "--page-limit", "\(pages)"]
        if let since, !since.isEmpty { args += ["--start", since] }
        let r = run(args, timeout: 60)
        guard r.ok, let arr = r.data["messages"] as? [[String: Any]] else { return [] }
        return arr
    }

    static func senderID(_ m: [String: Any]) -> String {
        str((m["sender"] as? [String: Any])?["id"]) ?? ""
    }

    static func senderName(_ m: [String: Any]) -> String {
        str((m["sender"] as? [String: Any])?["name"]) ?? ""
    }

    /// 消息正文去掉 @、富文本标签和图片占位
    static func cleanMessage(_ raw: Any?) -> String {
        var t = str(raw) ?? ""
        t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"@_user_\d+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"@_all"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"!\[Image\]\([^)]*\)"#, with: "[图片]", options: .regularExpression)
        return t.lkTrim
    }

    /// 知识库里的客户名（04_客户项目/客户-XXX.md 的 XXX）
    static func knownCustomers() -> [String] {
        let dir = MPIndex.vault.appendingPathComponent("04_客户项目")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var out: [String] = []
        for f in files where f.hasSuffix(".md") {
            let n = f.replacingOccurrences(of: "客户-", with: "")
                .replacingOccurrences(of: ".md", with: "")
            if !n.isEmpty, !out.contains(n) { out.append(n) }
        }
        return out.sorted()
    }
}

// MARK: - 身份

struct FDLarkIdentity {
    var name = ""
    var enName = ""
    var email = ""
    var openID = ""
    var unionID = ""
    var userID = ""
    var tenantKey = ""
    var city = ""
    var workStation = ""
    var loggedAt = ""

    var isLoggedIn: Bool { !openID.isEmpty }

    /// 姓名拆成中英文两份：飞书返回「钟创桂 Horace zhong」这样的合并名
    var cnName: String {
        let parts = name.split(separator: " ").map(String.init)
        guard parts.count > 1 else { return name }
        let first = parts[0]
        if first.unicodeScalars.contains(where: { $0.value >= 0x4E00 && $0.value <= 0x9FFF }) {
            return first
        }
        return name
    }
    var latinName: String {
        let parts = name.split(separator: " ").map(String.init)
        guard parts.count > 1 else { return "" }
        let first = parts[0]
        if first.unicodeScalars.contains(where: { $0.value >= 0x4E00 && $0.value <= 0x9FFF }) {
            return parts.dropFirst().joined(separator: " ")
        }
        return name
    }

    init() {}

    init(dict: [String: Any]) {
        name = FDLark.str(dict["name"]) ?? ""
        enName = FDLark.str(dict["en_name"]) ?? ""
        email = FDLark.str(dict["email"]) ?? ""
        openID = FDLark.str(dict["open_id"]) ?? ""
        unionID = FDLark.str(dict["union_id"]) ?? ""
        userID = FDLark.str(dict["user_id"]) ?? ""
        tenantKey = FDLark.str(dict["tenant_key"]) ?? ""
        city = FDLark.str(dict["city"]) ?? ""
        workStation = FDLark.str(dict["work_station"]) ?? ""
        loggedAt = FDLark.str(dict["logged_at"]) ?? ""
    }

    var dict: [String: Any] {
        ["name": name, "en_name": enName, "email": email, "open_id": openID,
         "union_id": unionID, "user_id": userID, "tenant_key": tenantKey,
         "city": city, "work_station": workStation, "logged_at": loggedAt]
    }
}

enum FDLarkAccount {

    static func me() -> FDLarkIdentity { FDLarkIdentity(dict: FDLark.section("identity")) }

    static func logout() { FDLark.setSection("identity", [:]) }

    /// 飞书登录：读当前账号并落盘。失败给一句人话。（同步版，命令行与后台队列用）
    static func loginSync() -> (FDLarkIdentity?, String) {
        let r = FDLark.run(["contact", "+get-user"], timeout: 40)
        guard r.ok, let u = r.data["user"] as? [String: Any],
              let open = FDLark.str(u["open_id"]), !open.isEmpty else {
            return (nil, r.error.isEmpty ? "读不到飞书账号（lark-cli 是否已登录？）" : r.error)
        }
        var id = FDLarkIdentity(dict: u)
        id.loggedAt = FDLark.isoNow()
        // 通讯录接口能补到城市和工位；部门与职务当前账号读不到（见 FDProfile 注释）
        let c = FDLark.run(["api", "GET", "/open-apis/contact/v3/users/\(open)"], timeout: 40)
        if c.ok, let cu = c.data["user"] as? [String: Any] {
            id.city = FDLark.str(cu["city"]) ?? ""
            id.workStation = FDLark.str(cu["work_station"]) ?? ""
        }
        FDLark.setSection("identity", id.dict)
        FD.log("飞书登录：\(id.name) <\(id.email)>")
        return (id, "")
    }

    static func login(completion: @escaping (FDLarkIdentity?, String) -> Void) {
        FDLark.queue.async {
            let (id, err) = loginSync()
            DispatchQueue.main.async { completion(id, err) }
        }
    }
}
