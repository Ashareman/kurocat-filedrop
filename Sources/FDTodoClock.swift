//
//  FDTodoClock.swift
//  待办倒计时（时钟）：给一条待办起一个倒计时，到点提醒。
//
//  豆包（办公模式）· 2026-12-11 新增
//

import AppKit

final class FDTodoClock {
    static let shared = FDTodoClock()

    struct Entry: Codable {
        var key: String
        var text: String
        var endsAt: Date
        var minutes: Int
        var noteRel: String
    }

    private(set) var entries: [String: Entry] = [:]
    /// 到点回调（主线程）
    var onFire: ((Entry) -> Void)?
    /// 列表有变化（开始 / 取消 / 到点）
    var onChange: (() -> Void)?

    private var timer: Timer?

    static var file: URL { FD.stateFile("todo-timers.json") }

    private init() { load() }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func remaining(_ key: String) -> TimeInterval? {
        guard let e = entries[key] else { return nil }
        return max(0, e.endsAt.timeIntervalSinceNow)
    }

    func entry(_ key: String) -> Entry? { entries[key] }
    var active: [Entry] { entries.values.sorted { $0.endsAt < $1.endsAt } }
    var hasActive: Bool { !entries.isEmpty }

    func start(_ t: FDTodo, minutes: Int) {
        let k = FDDone.key(t)
        entries[k] = Entry(key: k,
                           text: t.text,
                           endsAt: Date().addingTimeInterval(Double(max(1, minutes)) * 60),
                           minutes: minutes,
                           noteRel: t.noteRel)
        save()
        FDTodoCleaner.shared.cancel(key: k)      // 豆包（办公模式）· 2026-12-11：重新计时就不自动清理了
        onChange?()
    }

    func cancel(key: String) {
        guard entries.removeValue(forKey: key) != nil else { return }
        save()
        onChange?()
    }

    /// 豆包（办公模式）· 2026-12-15：改标题 —— 倒计时跟着新主键走
    func rekey(from old: String, to new: String, text: String) {
        guard old != new, var e = entries[old] else { return }
        entries.removeValue(forKey: old)
        e.key = new
        e.text = text
        entries[new] = e
        save()
        onChange?()
    }

    /// 没在倒计时就起一个（默认 25 分钟），在倒计时就取消
    func toggle(_ t: FDTodo, minutes: Int = 25) {
        let k = FDDone.key(t)
        if entries[k] != nil { cancel(key: k) } else { start(t, minutes: minutes) }
    }

    func tick() {
        let now = Date()
        let due = entries.values.filter { $0.endsAt <= now }.sorted { $0.endsAt < $1.endsAt }
        guard !due.isEmpty else { return }
        for e in due { entries.removeValue(forKey: e.key) }
        save()
        for e in due { onFire?(e) }
        onChange?()
    }

    /// 秒 → mm:ss（超过一小时带小时）
    static func fmt(_ s: TimeInterval) -> String {
        let total = max(0, Int(s.rounded(.down)))
        let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    /// 豆包（办公模式）· 2026-12-11：过期的也留着，重启后第一秒就补提醒（到点没处理的要走自动清理）
    private func load() {
        guard let d = try? Data(contentsOf: FDTodoClock.file),
              let arr = try? JSONDecoder().decode([Entry].self, from: d) else { return }
        for e in arr { entries[e.key] = e }
    }

    private func save() {
        let url = FDTodoClock.file
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(entries.values.sorted { $0.endsAt < $1.endsAt }) else { return }
        try? d.write(to: url, options: .atomic)
    }
}
