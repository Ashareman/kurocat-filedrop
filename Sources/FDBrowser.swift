//
//  FDBrowser.swift
//  无头浏览器接入层（Chrome DevTools Protocol，简称 CDP）。
//  KuroCat 用它代替 lark-cli 的用户授权：在后台起一个看不见的 Chrome，登录一次飞书网页，
//  之后读写多维表格都不再弹「飞书授权 / 登录」窗口。
//
//  只用系统自带的 Foundation（URLSessionWebSocketTask），不引第三方库。
//  同一套写法在 Windows（swift-corelibs-foundation）上也能用：不依赖任何 macOS 专有机制。
//
//  豆包（办公模式）· 2026-12-16 新增
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - 找浏览器、起浏览器

enum FDBrowser {

    /// 调试端口：状态文件 `lark.json` → `browser.port`，默认 9333。`KUROCAT_BROWSER_PORT` 只给测试用。
    static var port: Int {
        if let s = ProcessInfo.processInfo.environment["KUROCAT_BROWSER_PORT"], let p = Int(s), p > 0 { return p }
        if let p = FDLark.section("browser")["port"] as? Int, p > 0 { return p }
        return 9333
    }

    /// 专用 profile（里面是飞书网页的登录态，权限 700）。`KUROCAT_BROWSER_PROFILE` 只给测试用。
    static var profileDir: URL {
        if let p = ProcessInfo.processInfo.environment["KUROCAT_BROWSER_PROFILE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FD.state.appendingPathComponent("browser-profile")
    }

    private static let procLock = NSLock()
    private static var proc: Process?

    /// 找 Chrome / Edge：环境变量 → 常见安装位置（macOS 与 Windows）。
    static func chromePath() -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        var cands: [String] = []
        if let p = env["KUROCAT_BROWSER"], !p.isEmpty { cands.append(p) }
        if let p = FDLark.section("browser")["chrome_path"] as? String, !p.isEmpty { cands.append(p) }
        cands += [
            "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            "/Applications/Google Chrome Canary.app/Contents/MacOS/Google Chrome Canary",
            "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
            "/Applications/Chromium.app/Contents/MacOS/Chromium",
            "\(home)/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
            "C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe",
            "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
            "C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe"
        ]
        for c in cands where fm.isExecutableFile(atPath: c) { return c }
        if let local = env["LOCALAPPDATA"], !local.isEmpty {
            for c in ["\(local)\\Google\\Chrome\\Application\\chrome.exe",
                      "\(local)\\Microsoft\\Edge\\Application\\msedge.exe"]
            where fm.isExecutableFile(atPath: c) { return c }
        }
        return nil
    }

    static var available: Bool { chromePath() != nil }

    private static func get(_ path: String, timeout: TimeInterval = 2) -> Data? {
        guard let u = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = timeout
        let sem = DispatchSemaphore(value: 0)
        var out: Data?
        URLSession.shared.dataTask(with: req) { d, _, _ in out = d; sem.signal() }.resume()
        _ = sem.wait(timeout: .now() + timeout + 1)
        return out
    }

    private static func json(_ path: String, timeout: TimeInterval = 2) -> Any? {
        guard let d = get(path, timeout: timeout) else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }

    /// 浏览器版本信息；连不上就是 nil
    static func version() -> [String: Any]? {
        json("/json/version") as? [String: Any]
    }

    static var running: Bool { version() != nil }

    static func targets() -> [[String: Any]] {
        (json("/json/list") as? [[String: Any]]) ?? []
    }

    /// 浏览器没在跑就起一个（无头、专用 profile），等到调试端口应答为止。
    @discardableResult
    static func ensureRunning() -> Bool {
        if running { return true }
        guard let exe = chromePath() else {
            FD.log("[browser] 找不到 Chrome / Edge")
            return false
        }
        procLock.lock()
        defer { procLock.unlock() }
        if running { return true }
        let fm = FileManager.default
        let dir = profileDir
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = [
            "--headless=new",
            "--remote-debugging-port=\(port)",
            "--user-data-dir=\(dir.path)",
            "--window-size=1440,900",
            "--no-first-run",
            "--no-default-browser-check",
            "--disable-background-networking",
            "--disable-component-update",
            "--disable-sync",
            "--disable-blink-features=AutomationControlled",
            "--lang=zh-CN",
            "about:blank"
        ]
        let logURL = FD.state.appendingPathComponent("browser-chrome.log")
        if !fm.fileExists(atPath: logURL.path) { fm.createFile(atPath: logURL.path, contents: nil) }
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile()
            p.standardOutput = h
            p.standardError = h
        }
        do { try p.run() } catch {
            FD.log("[browser] 启动失败：\(error.localizedDescription)")
            return false
        }
        proc = p
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            if running { return true }
            if !p.isRunning { break }
            Thread.sleep(forTimeInterval: 0.4)
        }
        FD.log("[browser] 起了但调试端口没应答（端口 \(port)）")
        return false
    }

    /// 关掉浏览器：先走 CDP 的 Browser.close，不行再结束进程。
    static func stop() {
        if let v = version(), let ws = v["webSocketDebuggerUrl"] as? String,
           let u = URL(string: ws) {
            let s = FDBrowserSession(url: u)
            _ = s.call("Browser.close", [:], timeout: 5)
        }
        procLock.lock()
        if let p = proc, p.isRunning { p.terminate() }
        proc = nil
        procLock.unlock()
        for _ in 0..<20 where running {
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    /// 当前页面（第一个 type == page 的标签页）；没有就新开一个。
    static func page() -> FDBrowserPage? {
        for t in targets() where (t["type"] as? String) == "page" {
            if let p = FDBrowserPage(target: t) { return p }
        }
        return newPage(url: "about:blank")
    }

    static func newPage(url: String) -> FDBrowserPage? {
        guard let u = URL(string: "http://127.0.0.1:\(port)/json/new?" + (url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url)) else { return nil }
        var req = URLRequest(url: u)
        req.httpMethod = "PUT"
        req.timeoutInterval = 8
        let sem = DispatchSemaphore(value: 0)
        var out: Data?
        URLSession.shared.dataTask(with: req) { d, _, _ in out = d; sem.signal() }.resume()
        _ = sem.wait(timeout: .now() + 10)
        guard let d = out, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let p = FDBrowserPage(target: o) else { return nil }
        return p
    }
}

// MARK: - 一条 CDP 连接

/// 等握手完成：WebSocket 任务 resume 之后要过一小会儿才连上，没连上就发 / 收会直接报「Socket is not connected」
private final class FDBrowserWSOpen: NSObject, URLSessionWebSocketDelegate {
    let opened = DispatchSemaphore(value: 0)
    var failed = false

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        opened.signal()
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        failed = true
        opened.signal()
    }
}

/// 同步阻塞的 CDP 会话：发一条命令，等带同样 id 的回包，中间的异步事件直接丢掉。
final class FDBrowserSession {

    private let task: URLSessionWebSocketTask
    private let urlSession: URLSession
    private let openDelegate = FDBrowserWSOpen()
    private var seq = 0
    private var broken = false
    private let lock = NSLock()

    init(url: URL) {
        urlSession = URLSession(configuration: .ephemeral, delegate: openDelegate, delegateQueue: nil)
        task = urlSession.webSocketTask(with: url)
        task.resume()
        // 最多等 15 秒握手；没连上就当这条连接废了
        if openDelegate.opened.wait(timeout: .now() + 15) != .success || openDelegate.failed {
            broken = true
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    deinit { urlSession.invalidateAndCancel() }

    var isBroken: Bool { lock.lock(); defer { lock.unlock() }; return broken }

    /// 返回整条回包（`{"id":…,"result":…}` 或 `{"id":…,"error":…}`）；超时 / 断线返回 nil。
    func call(_ method: String, _ params: [String: Any] = [:], timeout: TimeInterval = 60) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        if broken { return nil }
        seq += 1
        let id = seq
        let dbg = ProcessInfo.processInfo.environment["KUROCAT_CDP_DEBUG"] == "1"
        guard let data = try? JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params]) else { return nil }
        guard send(data, timeout: min(timeout, 20)) else {
            if dbg { FileHandle.standardError.write(Data("[cdp] 发送失败 \(method)\n".utf8)) }
            broken = true
            return nil
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            guard let m = receive(timeout: max(1, deadline.timeIntervalSinceNow)) else {
                if dbg { FileHandle.standardError.write(Data("[cdp] 收包失败 \(method)\n".utf8)) }
                broken = true
                return nil
            }
            if let mid = m["id"] as? Int, mid == id { return m }
            if let mid = m["id"] as? NSNumber, mid.intValue == id { return m }
        }
        if dbg { FileHandle.standardError.write(Data("[cdp] 等回包超时 \(method)\n".utf8)) }
        broken = true
        return nil
    }

    private func send(_ data: Data, timeout: TimeInterval) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        var msg = ""
        // 必须发文本帧：飞书 / Chrome 的调试端口收到二进制帧会直接掐掉连接（实测）
        let text = String(data: data, encoding: .utf8) ?? ""
        task.send(.string(text)) { err in
            if let err { msg = err.localizedDescription }
            ok = (err == nil)
            sem.signal()
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut { return false }
        if !ok, ProcessInfo.processInfo.environment["KUROCAT_CDP_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("[cdp] send 报错：\(msg)\n".utf8))
        }
        return ok
    }

    private func receive(timeout: TimeInterval) -> [String: Any]? {
        let sem = DispatchSemaphore(value: 0)
        var out: [String: Any]?
        var msg = ""
        task.receive { r in
            switch r {
            case .success(let m):
                var d: Data?
                switch m {
                case .data(let x): d = x
                case .string(let s): d = s.data(using: .utf8)
                @unknown default: d = nil
                }
                if let d { out = try? JSONSerialization.jsonObject(with: d) as? [String: Any] }
            case .failure(let err):
                msg = err.localizedDescription
            }
            sem.signal()
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut { return nil }
        if out == nil, ProcessInfo.processInfo.environment["KUROCAT_CDP_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("[cdp] receive 失败：\(msg)\n".utf8))
        }
        return out
    }
}

// MARK: - 一个页面

final class FDBrowserPage {

    enum Eval {
        case value(Any?)
        case error(String)
        case failed
    }

    let id: String
    private let session: FDBrowserSession

    init?(target: [String: Any]) {
        guard let ws = target["webSocketDebuggerUrl"] as? String, let u = URL(string: ws) else { return nil }
        id = (target["id"] as? String) ?? ""
        session = FDBrowserSession(url: u)
    }

    var alive: Bool { !session.isBroken && !id.isEmpty && FDBrowser.targets().contains { ($0["id"] as? String) == id } }

    /// 发一条 CDP 命令，成功时返回 result 部分
    @discardableResult
    func call(_ method: String, _ params: [String: Any] = [:], timeout: TimeInterval = 60) -> [String: Any]? {
        session.call(method, params, timeout: timeout)?["result"] as? [String: Any]
    }

    /// 在页面里跑一段 JS（支持 await / Promise），拿回 JSON 值
    func evaluate(_ js: String, timeout: TimeInterval = 60) -> Eval {
        let dbg = ProcessInfo.processInfo.environment["KUROCAT_CDP_DEBUG"] == "1"
        guard let r = session.call("Runtime.evaluate",
                                   ["expression": js, "awaitPromise": true, "returnByValue": true],
                                   timeout: timeout) else {
            if dbg { FileHandle.standardError.write(Data("[cdp] evaluate 无回包\n".utf8)) }
            return .failed
        }
        if let err = r["error"] as? [String: Any] {
            return .error(err["message"] as? String ?? "CDP 报错")
        }
        guard let res = r["result"] as? [String: Any] else { return .failed }
        if let ex = res["exceptionDetails"] as? [String: Any] {
            let d = (ex["exception"] as? [String: Any])?["description"] as? String
            let m = d ?? (ex["text"] as? String) ?? "脚本异常"
            if dbg { FileHandle.standardError.write(Data("[cdp] 脚本异常：\(m)\n".utf8)) }
            return .error(m)
        }
        // 回包是 {"result": {"result": {"type": …, "value": …}}}，值在第二层
        return .value((res["result"] as? [String: Any])?["value"])
    }

    /// 取页面上某个元素中心点的坐标（CSS 像素，和鼠标事件同一套坐标）。
    /// js 是一段表达式，算出来是 {x, y} 或 null。
    func center(_ js: String) -> [String: Any]? {
        guard case .value(let v) = evaluate("(() => { const p = (\(js)); return p ? { x: p.x, y: p.y } : null; })()", timeout: 15),
              let d = v as? [String: Any],
              let x = (d["x"] as? NSNumber)?.doubleValue, let y = (d["y"] as? NSNumber)?.doubleValue,
              x > 0, y > 0 else { return nil }
        return ["x": x, "y": y]
    }

    @discardableResult
    func click(_ pt: [String: Any]?) -> Bool {
        guard let pt, let x = (pt["x"] as? NSNumber)?.doubleValue, let y = (pt["y"] as? NSNumber)?.doubleValue else { return false }
        _ = call("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": x, "y": y])
        _ = call("Input.dispatchMouseEvent", ["type": "mousePressed", "x": x, "y": y, "button": "left", "clickCount": 1])
        _ = call("Input.dispatchMouseEvent", ["type": "mouseReleased", "x": x, "y": y, "button": "left", "clickCount": 1])
        return true
    }

    /// 点一个 JS 表达式算出来的元素（表达式返回一个 {x,y} 或 null）
    @discardableResult
    func clickJS(_ js: String) -> Bool { click(center(js)) }

    @discardableResult
    func key(_ key: String, code: String, vk: Int, modifiers: Int = 0, text: String? = nil) -> Bool {
        var p: [String: Any] = ["key": key, "code": code, "windowsVirtualKeyCode": vk,
                                "nativeVirtualKeyCode": vk, "modifiers": modifiers]
        if let text { p["text"] = text }
        let a = call("Input.dispatchKeyEvent", p.merging(["type": "keyDown"]) { _, b in b })
        let b = call("Input.dispatchKeyEvent", p.merging(["type": "keyUp"]) { _, b in b })
        return a != nil && b != nil
    }

    /// 全选（macOS 是 Cmd+A，Windows / Linux 是 Ctrl+A）
    @discardableResult
    func selectAll() -> Bool {
        #if os(macOS)
        return key("a", code: "KeyA", vk: 65, modifiers: 4)
        #else
        return key("a", code: "KeyA", vk: 65, modifiers: 2)
        #endif
    }

    @discardableResult
    func enter() -> Bool { key("Enter", code: "Enter", vk: 13, text: "\r") }

    @discardableResult
    func insertText(_ s: String) -> Bool { call("Input.insertText", ["text": s]) != nil }

    func navigate(_ url: String) -> Bool {
        call("Page.navigate", ["url": url], timeout: 30) != nil
    }

    /// 截图；clip = {x,y,width,height,scale}
    func screenshot(clip: [String: Any]? = nil, scale: Double = 1) -> Data? {
        // 带 clip 时不要 captureBeyondViewport：页面会为了截整页先改视口再还原，
        // 登录页这类会重排的页面会截到一片空白（实测二维码截出来是白图）。
        var p: [String: Any] = ["format": "png"]
        if let clip {
            var c = clip
            c["scale"] = scale
            p["clip"] = c
        } else {
            p["captureBeyondViewport"] = true
        }
        guard let r = call("Page.captureScreenshot", p, timeout: 30),
              let s = r["data"] as? String else { return nil }
        return Data(base64Encoded: s)
    }
}
