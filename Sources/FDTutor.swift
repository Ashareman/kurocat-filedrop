//  DeepTutor 接入：猫做入口，导师跑在本机
//
//  原理：DeepTutor 是个本地服务（默认 127.0.0.1:3782），
//  这里负责启停 docker 容器，并把它的 Web UI 嵌进宫殿的「导师」页。
//
//  也可以用 PyPI 版：deeptutor start，只要端口对得上就行。

import Foundation

final class FDTutor {
    static let shared = FDTutor()

    enum State: String {
        case stopped = "未启动"
        case starting = "启动中"
        case running = "运行中"
    }

    private(set) var state: State = .stopped
    private var bootPoll: Timer?

    /// 地址可改：~/.filedrop/tutor.json 里的 url
    static var baseURL: URL {
        let cfg = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/tutor.json")
        if let d = try? Data(contentsOf: cfg),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let s = o["url"] as? String, let u = URL(string: s) {
            return u
        }
        return URL(string: "http://127.0.0.1:3782")!
    }

    static var imageName: String {
        let cfg = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/tutor.json")
        if let d = try? Data(contentsOf: cfg),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let s = o["image"] as? String, !s.isEmpty {
            return s
        }
        return "ghcr.io/hkuds/deeptutor:latest"
    }

    static var containerName: String { "deeptutor" }

    // MARK: 探活

    func probe(_ done: @escaping (Bool) -> Void) {
        var req = URLRequest(url: FDTutor.baseURL)
        req.timeoutInterval = 1.2
        req.httpMethod = "GET"
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async {
                if ok > 0 && ok < 500 {
                    self.state = .running
                } else if self.state != .starting {
                    self.state = .stopped
                }
                done(ok > 0 && ok < 500)
            }
        }.resume()
    }

    // MARK: 启停

    /// 用 docker 起容器。docker 没装或没开守护进程时，报错给上层。
    func start(_ done: @escaping (Bool, String?) -> Void) {
        if state == .running { done(true, nil); return }
        state = .starting
        FD.log("导师：启动 DeepTutor 容器")

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/local/bin/docker")
        p.arguments = ["run", "-d", "--rm",
                       "--name", FDTutor.containerName,
                       "-p", "127.0.0.1:3782:3782",
                       "-v", "deeptutor-data:/app/data",
                       FDTutor.imageName]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe

        do {
            try p.run()
        } catch {
            state = .stopped
            done(false, "找不到 docker（\(error.localizedDescription)）")
            return
        }
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        if p.terminationStatus != 0 {
            state = .stopped
            // 已经在跑（容器名冲突）视为成功
            if out.contains("is already in use") {
                done(true, nil)
                waitHealthy(done)
                return
            }
            FD.log("导师：启动失败 \(out.prefix(300))")
            done(false, out.isEmpty ? "docker 返回失败（daemon 没开？）" : String(out.prefix(200)))
            return
        }
        FD.log("导师：容器已启动 \(out.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12))")
        waitHealthy(done)
    }

    /// 容器起来后 Web 还要几十秒，轮询探活
    private func waitHealthy(_ done: @escaping (Bool, String?) -> Void) {
        bootPoll?.invalidate()
        var ticks = 0
        bootPoll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            ticks += 1
            self.probe { ok in
                if ok {
                    t.invalidate()
                    self.bootPoll = nil
                    self.state = .running
                    FD.log("导师：就绪 \(FDTutor.baseURL.absoluteString)")
                    done(true, nil)
                } else if ticks >= 45 {           // 最多等 90 秒
                    t.invalidate()
                    self.bootPoll = nil
                    self.state = .stopped
                    done(false, "90 秒内没起来，看容器日志：docker logs deeptutor")
                }
            }
        }
    }

    func stop(_ done: ((Bool) -> Void)? = nil) {
        bootPoll?.invalidate()
        bootPoll = nil
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/local/bin/docker")
        p.arguments = ["stop", FDTutor.containerName]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { state = .stopped; done?(false); return }
        p.waitUntilExit()
        state = .stopped
        FD.log("导师：已停止")
        done?(true)
    }
}
