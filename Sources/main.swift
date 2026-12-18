import Foundation
import AppKit

// 豆包（办公模式）· 2026-12-11：自检 / 截图临时指定皮肤模板（只在本进程里生效，不写设置）
//   KuroCat --skin glass-dark --palace-tab 4 /tmp/p.png
if let idx = CommandLine.arguments.firstIndex(of: "--skin"), idx + 1 < CommandLine.arguments.count {
    MPSkin.override = CommandLine.arguments[idx + 1]
}

// 豆包（办公模式）· 2026-12-11：性能自检   KuroCat --perf-drag [帧数]
if let idx = CommandLine.arguments.firstIndex(of: "--perf-drag") {
    let frames = (idx + 1 < CommandLine.arguments.count) ? (Int(CommandLine.arguments[idx + 1]) ?? 240) : 240
    let scale = (idx + 2 < CommandLine.arguments.count) ? (Double(CommandLine.arguments[idx + 2]) ?? 2) : 2
    let glass = (idx + 3 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 3] == "1" : false
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let v = CatCanvasView(frame: NSRect(x: 0, y: 0, width: CatPhysics.canvasSize.width,
                                        height: CatPhysics.canvasSize.height + CatCanvasView.contentTopInset))
    print(v.debugPerfDrag(frames: frames, scale: CGFloat(scale), glass: glass))
    exit(0)
}

// 豆包（办公模式）· 2026-12-11：液态玻璃皮肤自检截图   KuroCat --glass-shot <png> [drag]
if let idx = CommandLine.arguments.firstIndex(of: "--glass-shot"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let v = CatCanvasView(frame: NSRect(x: 0, y: 0, width: CatPhysics.canvasSize.width,
                                        height: CatPhysics.canvasSize.height + CatCanvasView.contentTopInset))
    v.debugGlassShot(to: path, dragging: CommandLine.arguments.contains("drag"))
    print("snapshot: \(path)")
    exit(0)
}

// 豆包（办公模式）· 2026-12-11：提示条截图   KuroCat --toast-shot /tmp/t.png "已收进知识库 · 00_收件箱/剪藏-2026-12-11.md"
if let idx = CommandLine.arguments.firstIndex(of: "--toast-shot"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let text = (idx + 2 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 2] : "已收进知识库 · 00_收件箱/剪藏-2026-12-11.md"
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let v = CatCanvasView(frame: NSRect(x: 0, y: 0, width: CatPhysics.canvasSize.width,
                                        height: CatPhysics.canvasSize.height + CatCanvasView.contentTopInset))
    print(v.debugToastShot(text, to: path))
    exit(0)
}

// Support headless multi-pose preview rendering for visual verification
// 调试：KuroCat --clip-shot /tmp/c.png "要问的内容"
if let idx = CommandLine.arguments.firstIndex(of: "--clip-shot"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let text = (idx + 2 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 2] : "SX126 低温起振失败怎么排查"
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let b = FDClipBubble()
    b.debugShow(text, to: path)
    RunLoop.current.run(until: Date().addingTimeInterval(1.2))
    exit(0)
}

// 豆包（办公模式）· 2026-12-14：调试：KuroCat --clip-image-shot /tmp/ci.png [跟着图的文字]
if let idx = CommandLine.arguments.firstIndex(of: "--clip-image-shot"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let caption = (idx + 2 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 2] : ""
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let b = FDClipBubble()
    b.debugShow(image: FDClip.sampleImage(caption: caption), to: path)
    RunLoop.current.run(until: Date().addingTimeInterval(1.2))
    exit(0)
}

// 豆包（办公模式）· 2026-12-14：调试：KuroCat --quick-shot <png>  快速存待办面板离屏截图（不显示）
if let idx = CommandLine.arguments.firstIndex(of: "--quick-shot"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    _ = NSApplication.shared
    FDQuickTodoPanel.shared.debugShot(to: path)
    exit(0)
}

// 调试：KuroCat --palace-zoom 0.35 /tmp/p.png
if let idx = CommandLine.arguments.firstIndex(of: "--palace-zoom"),
   idx + 2 < CommandLine.arguments.count {
    let z = CGFloat(Double(CommandLine.arguments[idx + 1]) ?? 0.55)
    let path = CommandLine.arguments[idx + 2]
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    MindPalace.shared.debugZoom(z, to: path)
    RunLoop.current.run(until: Date().addingTimeInterval(3.0))
    exit(0)
}

// 调试：KuroCat --palace-tab 2 /tmp/p.png 射频
if let idx = CommandLine.arguments.firstIndex(of: "--palace-tab"),
   idx + 2 < CommandLine.arguments.count {
    let i = Int(CommandLine.arguments[idx + 1]) ?? 0
    let path = CommandLine.arguments[idx + 2]
    let q = (idx + 3 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 3] : "射频"
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    MindPalace.shared.debugTab(i, query: q, to: path)
    RunLoop.current.run(until: Date().addingTimeInterval(3.2))
    exit(0)
}

// 调试：KuroCat --palace-shot /tmp/p.png 射频
if let idx = CommandLine.arguments.firstIndex(of: "--palace-shot"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let q = (idx + 2 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 2] : "射频"
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    MindPalace.shared.debugShotSearch(q, to: path)
    RunLoop.current.run(until: Date().addingTimeInterval(3.0))
    print("snapshot: \(path)")
    exit(0)
}

// 豆包（办公模式）· 2026-12-10：拖到猫头上之后落位卡牌
// 豆包（办公模式）· 2026-12-11：落位卡牌改成归类推演导图，命令行跟着换
//   KuroCat --map-shot <png> [聚焦类别|-] [悬停节点|-] [拖入节点|-] [指针x,y|-] [文件数|-]   把猫下面的归类导图摆出来截图（不碰真实文件）
//   文件数 > 1 时摆一批假文件，看「每个文件各走各的路」的牌桌
//   节点写成路径：类别名 / 类别/二级 / 类别/客户/文档类型
if let idx = CommandLine.arguments.firstIndex(of: "--map-shot"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let arg: (Int) -> String? = { i in
        guard idx + i < CommandLine.arguments.count else { return nil }
        let s = CommandLine.arguments[idx + i]
        return s == "-" ? nil : s
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    var near: NSPoint?
    if let s = arg(5) {
        let parts = s.split(separator: ",").compactMap { Double($0) }
        if parts.count == 2 { near = NSPoint(x: parts[0], y: parts[1]) }
    }
    FDController.shared.debugMap(to: path, focus: arg(2), hoverKey: arg(3), hotKey: arg(4), near: near,
                                 files: arg(6).flatMap { Int($0) } ?? 1)
    print("snapshot: \(path)")
    exit(0)
}

// 豆包（办公模式）· 2026-12-11：多个文件 / 文件夹逐个识别归宿（只推演，不归档、不动文件）
//   KuroCat --batch-plan [--lark] <文件或文件夹...>
//   加 --lark：规则没把握的，真去飞书找相关文件与相似聊天记录（只读）
if let idx = CommandLine.arguments.firstIndex(of: "--batch-plan") {
    let files = CommandLine.arguments[(idx + 1)...]
        .filter { $0 != "--lark" }
        .map { URL(fileURLWithPath: $0) }
        .filter { !FD.isSkin($0) }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    FDController.shared.debugPlan(files, lark: CommandLine.arguments.contains("--lark"))
    exit(0)
}

// 豆包（办公模式）· 2026-12-11：打印每个文件的判断链条（只推演，不归档、不动文件）
//   KuroCat --batch-chain [--lark] <文件或文件夹...>
if let idx = CommandLine.arguments.firstIndex(of: "--batch-chain") {
    let files = CommandLine.arguments[(idx + 1)...]
        .filter { $0 != "--lark" }
        .map { URL(fileURLWithPath: $0) }
        .filter { !FD.isSkin($0) }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    FDController.shared.debugChain(files, lark: CommandLine.arguments.contains("--lark"))
    exit(0)
}

// 豆包（办公模式）· 2026-12-11：导图重绘耗时自检（指针在牌桌上乱走，每次都重画整张牌桌）
//   KuroCat --map-bench [次数]
if let idx = CommandLine.arguments.firstIndex(of: "--map-bench") {
    let n = idx + 1 < CommandLine.arguments.count ? Int(CommandLine.arguments[idx + 1]) ?? 300 : 300
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    FDController.shared.benchMap(iterations: n)
    exit(0)
}

// 豆包（办公模式）· 2026-12-14：待办类自检的护栏。
// 这两项自检会整篇覆盖收件箱里的「剪藏待办.md」，还会改写流程 / 线索 / 飞书状态；
// 没指向临时目录就直接拒绝运行 —— 2026-12-14 回归时漏配环境变量，真实笔记被测试内容盖过一次。
func requireSandbox(_ names: [String], _ flag: String,
                    _ what: String = "这项自检会整篇覆盖「剪藏待办.md」并改写流程、线索、飞书状态",
                    checkVault: Bool = true) {
    let env = ProcessInfo.processInfo.environment
    let missing = names.filter { (env[$0] ?? "").isEmpty }
    let home = NSHomeDirectory()
    let realState = (home + "/.filedrop" as NSString).resolvingSymlinksInPath
    var realVault = ""
    if let d = try? Data(contentsOf: URL(fileURLWithPath: home + "/.filedrop/vault.json")),
       let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
       let p = o["path"] as? String, !p.isEmpty {
        realVault = (p as NSString).resolvingSymlinksInPath
    }
    let inbox = (FDClip.vaultInbox.path as NSString).resolvingSymlinksInPath
    let state = (FD.stateFile("todo-flow.json").deletingLastPathComponent().path as NSString)
        .resolvingSymlinksInPath
    var why: [String] = []
    if !missing.isEmpty { why.append("缺少 " + missing.joined(separator: " / ")) }
    if checkVault, !realVault.isEmpty, inbox == realVault + "/00_收件箱" || inbox.hasPrefix(realVault + "/") {
        why.append("知识库落点还是真实库（\(inbox)）")
    }
    if state == realState { why.append("状态落点还是真实目录（\(state)）") }
    guard why.isEmpty else {
        FileHandle.standardError.write(Data("""
        拒绝运行 \(flag)：\(why.joined(separator: "；"))。
        \(what)，必须先指向临时目录（放家目录下，别放 /tmp）：
          D=$(mktemp -d "$HOME/.kc_test.XXXXXX"); mkdir -p "$D/state" "$D/vault" "$D/shots"
          FILEDROP_VAULT="$D/vault" FILEDROP_STATE="$D/state" KUROCAT_LARK_STATE="$D/state/lark.json" \
          KuroCat \(flag) "$D/shots/x"
        （该入口上方注释里写了它还要哪些环境变量）

        """.utf8))
        exit(2)
    }
}

// 豆包（办公模式）· 2026-12-14：自检护栏（续）。
// 2026-12-14 18:01 回归时，这几个自检因为没配环境变量跑在了真实状态上：
// 线索自检先删掉了真实的 todo-flow.json / todo-threads.json / done.jsonl，飞书收件箱自检盖掉了 lark.json，
// 归位自检清空了归档流水、往别名表里塞了测试客户。现在没指向临时目录就拒绝运行。

/// 只要求状态目录是临时的（自检不碰知识库时用）
func requireTempState(_ names: [String], _ flag: String, _ what: String) {
    requireSandbox(names, flag, what, checkVault: false)
}

/// 要求这几个环境变量指着临时文件（不能是真实状态目录里的文件）
func requireTempFiles(_ names: [String], _ flag: String, _ what: String) {
    let env = ProcessInfo.processInfo.environment
    let realState = (NSHomeDirectory() + "/.filedrop" as NSString).resolvingSymlinksInPath
    var why: [String] = []
    for n in names {
        guard let p = env[n], !p.isEmpty else { why.append("缺少 \(n)"); continue }
        let dir = (URL(fileURLWithPath: p).deletingLastPathComponent().path as NSString)
            .resolvingSymlinksInPath
        if dir == realState || dir.hasPrefix(realState + "/") {
            why.append("\(n) 还是真实状态目录里的文件（\(p)）")
        }
    }
    guard why.isEmpty else {
        FileHandle.standardError.write(Data("""
        拒绝运行 \(flag)：\(why.joined(separator: "；"))。
        \(what)，必须先指向临时文件（放家目录下，别放 /tmp）：
          D=$(mktemp -d "$HOME/.kc_test.XXXXXX"); mkdir -p "$D/state"
          FILEDROP_ARCHIVE_FILE="$D/state/archive.jsonl" FILEDROP_ALIAS_FILE="$D/state/alias.json" \
          KuroCat \(flag)

        """.utf8))
        exit(2)
    }
}

// 豆包（办公模式）· 2026-12-14：剪贴板图片自检的护栏 —— 除了知识库和状态，剪藏历史也要指向临时文件
func requireClipSandbox(_ flag: String) {
    requireSandbox(["FILEDROP_VAULT", "FILEDROP_STATE", "FILEDROP_CLIP_HISTORY"], flag,
                   "这项自检会往收件箱写「剪藏待办.md」「剪藏-当天.md」「周报素材」，并写完成记录和剪藏历史")
    let real = (NSHomeDirectory() + "/.filedrop/clip-history.jsonl" as NSString).resolvingSymlinksInPath
    let cur = (FDClip.historyFile.path as NSString).resolvingSymlinksInPath
    guard cur != real else {
        FileHandle.standardError.write(Data("拒绝运行 \(flag)：剪藏历史还是真实文件（\(cur)）。\n".utf8))
        exit(2)
    }
}

// 豆包（办公模式）· 2026-12-17：自检里不真的问模型 —— 看板 / 列表一打开就会在后台补认待办标签，
// 不关掉的话每项自检都可能去连一次模型（慢、还不确定）。--tags-test 自己会注入假模型，不受这条影响。
if CommandLine.arguments.contains(where: { $0.hasSuffix("-test") && $0 != "--tags-test" && $0 != "--tag-test" }) {
    FDTodoTags.modelReady = { false }
}

// 豆包（办公模式）· 2026-12-14：剪贴板图片自检（临时知识库 + 临时状态 + 临时剪藏历史；不碰系统剪贴板、不动真实数据）
//   D=$(mktemp -d "$HOME/.kc_test.XXXXXX"); mkdir -p "$D/state" "$D/vault" "$D/shots"
//   FILEDROP_VAULT="$D/vault" FILEDROP_STATE="$D/state" FILEDROP_CLIP_HISTORY="$D/state/clip-history.jsonl" \
//   KuroCat --clip-image-test "$D/shots/x"
if let idx = CommandLine.arguments.firstIndex(of: "--clip-image-test") {
    guard idx + 1 < CommandLine.arguments.count else {
        FileHandle.standardError.write(Data("拒绝运行 --clip-image-test：后面要跟截图前缀（临时目录里的路径）。\n".utf8))
        exit(2)
    }
    requireClipSandbox("--clip-image-test")
    let prefix = CommandLine.arguments[idx + 1]
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    exit(FDClipImageSelfTest.run(prefix: prefix) ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-11：待办收尾自检（临时知识库 + 临时状态目录，不动真实数据）
//   FILEDROP_VAULT=<临时库> FILEDROP_STATE=<临时状态> KUROCAT_LARK_STATE=<临时状态>/lark.json \
//   KuroCat --todo-test <截图前缀>
if let idx = CommandLine.arguments.firstIndex(of: "--todo-test") {
    guard idx + 1 < CommandLine.arguments.count else {
        FileHandle.standardError.write(Data("拒绝运行 --todo-test：后面要跟截图前缀（临时目录里的路径）。\n".utf8))
        exit(2)
    }
    requireSandbox(["FILEDROP_VAULT", "FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--todo-test")
    let prefix = CommandLine.arguments[idx + 1]
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    exit(FDTodoSelfTest.run(prefix: prefix) ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-14：待办流程自检（临时知识库 + 临时状态目录 + 假智能体，不动真实数据）
//   FILEDROP_VAULT=<临时库> FILEDROP_STATE=<临时状态> KUROCAT_LARK_STATE=<临时状态>/lark.json \
//   KuroCat --todo-flow-test <截图前缀>
if let idx = CommandLine.arguments.firstIndex(of: "--todo-flow-test") {
    guard idx + 1 < CommandLine.arguments.count else {
        FileHandle.standardError.write(Data("拒绝运行 --todo-flow-test：后面要跟截图前缀（临时目录里的路径）。\n".utf8))
        exit(2)
    }
    requireSandbox(["FILEDROP_VAULT", "FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--todo-flow-test")
    let prefix = CommandLine.arguments[idx + 1]
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let model = FDTodoFlowSelfTest.run(prefix: prefix)
    let ui = FDTodoFlowSelfTest.runBoard(prefix: prefix)
    exit(model && ui ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-15：改标题自检（临时知识库 + 临时状态目录，不动真实数据）
//   FILEDROP_VAULT=<临时库> FILEDROP_STATE=<临时状态> KUROCAT_LARK_STATE=<临时状态>/lark.json \
//   KuroCat --rename-test
if CommandLine.arguments.contains("--rename-test") {
    requireSandbox(["FILEDROP_VAULT", "FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--rename-test")
    exit(FDTodoRenameSelfTest.run() ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-15：补同步线索名 —— 以前改代表待办的标题时线索名不跟着走，这里补一次。
// 会写真实状态（~/.filedrop/todo-threads.json）；跑之前先退出猫。
//   KuroCat --threads-sync-renamed
if CommandLine.arguments.contains("--threads-sync-renamed") {
    _ = FDTodoThreads.syncRenamedTitles()
    exit(0)
}

// 豆包（办公模式）· 2026-12-14：命令行看待办流程（只读）
//   KuroCat --todo-flow            列出流程里的每条待办
//   KuroCat --todo-flow runtimes   列出本机探测到的 agent CLI
if CommandLine.arguments.contains("--todo-flow") {
    let flow = FDTodoFlow.shared
    if CommandLine.arguments.contains("runtimes") {
        for r in flow.runtimes() {
            print("\(r.online ? "在线  " : "未安装")  \(r.name)  \(r.path ?? "")  \(r.version ?? "")")
        }
    } else {
        let s = flow.settingsSnapshot()
        for it in flow.allIssues() {
            let who = FDTodoFlow.assigneeLabel(it.assignee, s)
            let run = it.lastRun.map { " · 第 \($0.attempt) 次\($0.stateLabel)" } ?? ""
            print("[\(it.status.label)] \(who) · \(it.text)\(run)")
        }
        let unread = flow.unreadNotices()
        if !unread.isEmpty {
            print("—— 收件箱 \(unread.count) 条未读 ——")
            for n in unread { print("· \(n.text)") }
        }
    }
    exit(0)
}

// 豆包（办公模式）· 2026-12-14：AI 技能（每个用到模型的功能一条规范，缺了自动整理生成，攒够纠正就优化）
//   KuroCat --skills                 列出每条技能与状态
//   KuroCat --skills-generate        缺的补上（模型可用时让模型整理）
//   KuroCat --skills-optimize [id]   按记住的纠正优化（不给 id 就全部）
//   KuroCat --skills-test            离线自检（配合 FILEDROP_SKILLS 指向临时文件）
if CommandLine.arguments.contains("--skills-test") {
    _ = NSApplication.shared
    exit(FDAISkillsSelfTest.run() ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-14：AI 技能界面离屏截图（配合 FILEDROP_SKILLS 指向临时文件，不动真实数据）
//   FILEDROP_SKILLS=<临时>/ai-skills.json KuroCat --skills-ui-shot <截图前缀>
if let idx = CommandLine.arguments.firstIndex(of: "--skills-ui-shot"),
   idx + 1 < CommandLine.arguments.count {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    exit(AISkillUIShot.run(prefix: CommandLine.arguments[idx + 1]) ? 0 : 1)
}
if CommandLine.arguments.contains("--skills-generate") {
    _ = NSApplication.shared
    let made = FDAISkills.bootstrap(wait: true)
    for id in made {
        print("[\(FDAISkills.originLabel(FDAISkills.skill(id)?.origin ?? ""))] \(FDAISkills.spec(id)?.title ?? id)")
    }
    print(made.isEmpty ? "每条技能都齐了" : "补了 \(made.count) 条")
    exit(0)
}
if let i = CommandLine.arguments.firstIndex(of: "--skills-optimize") {
    _ = NSApplication.shared
    var ids = FDAISkills.specs.map { $0.id }
    if i + 1 < CommandLine.arguments.count, !CommandLine.arguments[i + 1].hasPrefix("--") {
        ids = [CommandLine.arguments[i + 1]]
    }
    var n = 0
    for id in ids where FDAISkills.optimize(id, manual: true, wait: true) { n += 1 }
    print("优化了 \(n) 条技能")
    exit(0)
}
if CommandLine.arguments.contains("--skills") {
    _ = NSApplication.shared
    let o = FDAISkills.options()
    print("自动生成：\(o.autoGenerate ? "开" : "关") · 自动优化：\(o.autoOptimize ? "开" : "关") · 攒 \(o.threshold) 条纠正就优化")
    for (spec, s) in FDAISkills.list() {
        guard let s else {
            print("[\(spec.id)] \(spec.title) —— 还没建档")
            continue
        }
        let lock = s.locked ? " · 已锁定" : ""
        print("[\(spec.id)] \(spec.title) · \(FDAISkills.originLabel(s.origin)) v\(s.version)\(s.enabled ? "" : " · 已停用")\(lock)")
        print("    \(spec.place)；调用 \(s.stats.calls) 次，失败 \(s.stats.fails)，纠正 \(s.stats.corrections)，历史 \(s.history.count) 版")
        print("    " + s.text.replacingOccurrences(of: "\n", with: " / "))
    }
    exit(0)
}

// 豆包（办公模式）· 2026-12-14：线索（把同一件事的几条待办归到一起）
//   KuroCat --threads            列出每条线索
//   KuroCat --threads-test       离线自检（配合 KUROCAT_LARK_STATE / FILEDROP_STATE 指向临时目录）
//   KuroCat --threads-rename     给所有归了两条以上的线索按内容重新起名（模型可用时用模型）
// 豆包（办公模式）· 2026-12-14：待办关键角色离线自检
//   KUROCAT_LARK_STATE=<临时状态>/lark.json FILEDROP_STATE=<临时状态> KuroCat --keyperson-test
if CommandLine.arguments.contains("--keyperson-test") {
    requireSandbox(["FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--keyperson-test",
                   "这项自检会改写飞书收件箱状态和 key-person.json", checkVault: false)
    exit(FDKeyPersonSelfTest.run() ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-17：待办标签（客户 / 项目 / 型号 / feature）离线自检
//   FILEDROP_STATE=<临时状态> KuroCat --tags-test
if CommandLine.arguments.contains("--tags-test") {
    requireTempState(["FILEDROP_STATE"], "--tags-test",
                     "这项自检会改写状态目录里的 todo-tags.json 和 ai-skills.json")
    exit(FDTodoTagsSelfTest.run() ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-17：真实规模的「打开待办页 + 标签陆续认出来」实测（量主线程最长停顿）
//   知识库可以就是真实库（只读）；状态必须是临时目录（会写 todo-tags.json / todo-flow.json）
//   D=$(mktemp -d "$HOME/.kc_test.XXXXXX"); mkdir -p "$D/state"; cp ~/.filedrop/*.json ~/.filedrop/*.jsonl "$D/state/" 2>/dev/null
//   FILEDROP_STATE="$D/state" KUROCAT_LARK_STATE="$D/state/lark.json" FILEDROP_CLIP_HISTORY="$D/state/clip-history.jsonl" \
//   KuroCat --todo-tags-perf-test
if CommandLine.arguments.contains("--todo-tags-perf-test") {
    requireTempState(["FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--todo-tags-perf-test",
                     "这项实测会改写状态目录里的 todo-tags.json / todo-flow.json / todo-threads.json")
    exit(FDTodoTagsPerfTest.run() ? 0 : 1)
}
if CommandLine.arguments.contains("--threads-test") {
    requireTempState(["FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--threads-test",
                     "这项自检会先删掉状态目录里的 todo-threads.json / done.jsonl / todo-flow.json，再写测试数据")
    _ = NSApplication.shared
    exit(FDTodoThreadsSelfTest.run() ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-14：窗口 / 浮窗自检（只把窗口搭起来看属性，不显示、不碰任何状态）
//   KuroCat --window-test
if CommandLine.arguments.contains("--window-test") {
    _ = NSApplication.shared
    exit(MPWindowSelfTest.run() ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-15：DawnUI 皮肤自检（只在本进程里临时指定模板，不写盘、不碰任何状态）
//   KuroCat --dawn-test <截图前缀>
if let idx = CommandLine.arguments.firstIndex(of: "--dawn-test") {
    guard idx + 1 < CommandLine.arguments.count, !CommandLine.arguments[idx + 1].hasPrefix("--") else {
        FileHandle.standardError.write(Data("拒绝运行 --dawn-test：后面要跟截图前缀（临时目录里的路径）。\n".utf8))
        exit(2)
    }
    exit(MPDawnSelfTest.run(prefix: CommandLine.arguments[idx + 1]) ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-16：液态玻璃材质自检（只在本进程里搭离屏场景，不显示窗口、不碰任何状态）
//   KuroCat --glass-test <截图前缀>
if let idx = CommandLine.arguments.firstIndex(of: "--glass-test") {
    guard idx + 1 < CommandLine.arguments.count, !CommandLine.arguments[idx + 1].hasPrefix("--") else {
        FileHandle.standardError.write(Data("拒绝运行 --glass-test：后面要跟截图前缀（临时目录里的路径）。\n".utf8))
        exit(2)
    }
    _ = NSApplication.shared
    exit(MPGlassLensSelfTest.run(prefix: CommandLine.arguments[idx + 1]) ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-15：运行时换肤自检（临时知识库 + 临时状态目录，不动真实数据）
//   FILEDROP_VAULT=<临时库> FILEDROP_STATE=<临时状态> KUROCAT_LARK_STATE=<临时状态>/lark.json \
//   KuroCat --skin-switch-test
if CommandLine.arguments.contains("--skin-switch-test") {
    requireSandbox(["FILEDROP_VAULT", "FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--skin-switch-test")
    exit(MPDawnSelfTest.runSkinSwitch() ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-16：检索并进知识库页的自检（临时知识库 + 临时状态目录，不动真实数据；不真的问模型）
//   FILEDROP_VAULT=<临时库> FILEDROP_STATE=<临时状态> KUROCAT_LARK_STATE=<临时状态>/lark.json \
//   KuroCat --search-merge-test [截图路径]
if CommandLine.arguments.contains("--search-merge-test") {
    requireSandbox(["FILEDROP_VAULT", "FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--search-merge-test")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let ai = CommandLine.arguments.firstIndex(of: "--search-merge-test")!
    let shot = (ai + 1 < CommandLine.arguments.count && !CommandLine.arguments[ai + 1].hasPrefix("--"))
        ? CommandLine.arguments[ai + 1] : nil
    // 临时库里放三篇笔记
    let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FILEDROP_VAULT"] ?? "")
    let dir = vault.appendingPathComponent("笔记")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? "# 射频天线调试\n\n射频 天线 调试记录：驻波比 1.2。\n".write(to: dir.appendingPathComponent("射频-天线调试.md"), atomically: true, encoding: .utf8)
    try? "# SX126 低温起振\n\n低温起振失败的排查步骤。\n".write(to: dir.appendingPathComponent("SX126-低温起振.md"), atomically: true, encoding: .utf8)
    try? "# CE 认证资料\n\nCE 认证要准备的文件清单。\n".write(to: dir.appendingPathComponent("CE认证资料.md"), atomically: true, encoding: .utf8)
    exit(MindPalace.shared.debugSelfTestSearchMerge(shot: shot) ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-17：知识库页看板风自检（临时知识库 + 临时状态目录，不动真实数据）
//   FILEDROP_VAULT=<临时库> FILEDROP_STATE=<临时状态> KUROCAT_LARK_STATE=<临时状态>/lark.json \
//   KuroCat --kb-dash-test [截图路径]      （另存 <截图>-dark.png / <截图>-skin.png）
if CommandLine.arguments.contains("--kb-dash-test") {
    requireSandbox(["FILEDROP_VAULT", "FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--kb-dash-test")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let ai = CommandLine.arguments.firstIndex(of: "--kb-dash-test")!
    let shot = (ai + 1 < CommandLine.arguments.count && !CommandLine.arguments[ai + 1].hasPrefix("--"))
        ? CommandLine.arguments[ai + 1] : nil
    // 临时库里放四篇笔记，修改时间分别是今天 / 昨天 / 三天前 / 十天前（十天前那篇在 7 天窗口外）
    let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FILEDROP_VAULT"] ?? "")
    let dir = vault.appendingPathComponent("笔记")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
    let now = Date()
    for (name, offset) in [("今天更新.md", 0), ("昨天更新.md", -1), ("三天前更新.md", -3), ("十天前更新.md", -10)] {
        let u = dir.appendingPathComponent(name)
        try? "# \(name)\n\n看板风自检用的临时笔记。\n".write(to: u, atomically: true, encoding: .utf8)
        let d = cal.date(byAdding: .day, value: offset, to: now) ?? now
        try? FileManager.default.setAttributes([.modificationDate: d], ofItemAtPath: u.path)
    }
    exit(MindPalace.shared.debugSelfTestKBDash(shot: shot) ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-17：知识库页「设计稿」皮肤自检（临时知识库 + 临时状态目录，不动真实数据）
//   FILEDROP_VAULT=<临时库> FILEDROP_STATE=<临时状态> KUROCAT_LARK_STATE=<临时状态>/lark.json \
//   KuroCat --kb-studio-test [截图路径]      （另存 <截图>-pick.png / <截图>-search.png / <截图>-dark.png）
if CommandLine.arguments.contains("--kb-studio-test") {
    requireSandbox(["FILEDROP_VAULT", "FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--kb-studio-test")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let ai = CommandLine.arguments.firstIndex(of: "--kb-studio-test")!
    let shot = (ai + 1 < CommandLine.arguments.count && !CommandLine.arguments[ai + 1].hasPrefix("--"))
        ? CommandLine.arguments[ai + 1] : nil
    // 临时库里放四篇笔记，修改时间分别是今天 / 昨天 / 三天前 / 十天前（十天前那篇在 7 天窗口外）
    let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FILEDROP_VAULT"] ?? "")
    let dir = vault.appendingPathComponent("笔记")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
    let now = Date()
    for (name, offset) in [("今天更新.md", 0), ("昨天更新.md", -1), ("三天前更新.md", -3), ("十天前更新.md", -10)] {
        let u = dir.appendingPathComponent(name)
        try? "# \(name)\n\n设计稿自检用的临时笔记。\n".write(to: u, atomically: true, encoding: .utf8)
        let d = cal.date(byAdding: .day, value: offset, to: now) ?? now
        try? FileManager.default.setAttributes([.modificationDate: d], ofItemAtPath: u.path)
    }
    exit(MindPalace.shared.debugSelfTestKBStudio(shot: shot) ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-17：知识库页看板风截图（读真实知识库，只读）
//   KuroCat --kb-dash-shot <png> [light|dark] [第几根柱子]
if let idx = CommandLine.arguments.firstIndex(of: "--kb-dash-shot"), idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let mode = (idx + 2 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 2] : "light"
    let day = (idx + 3 < CommandLine.arguments.count) ? Int(CommandLine.arguments[idx + 3]) : nil
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    MindPalace.shared.debugKBDash(dark: mode == "dark", day: day, to: path)
    RunLoop.current.run(until: Date().addingTimeInterval(5.6))
    print("snapshot: \(path)")
    exit(0)
}
// 豆包（办公模式）· 2026-12-15：图片预览自检（读临时状态里的待办流程 / 线索 / 完成记录；只往截图前缀所在的临时目录写图）
//   FILEDROP_STATE=<临时状态> KuroCat --image-preview-test <截图前缀>
if let idx = CommandLine.arguments.firstIndex(of: "--image-preview-test") {
    guard idx + 1 < CommandLine.arguments.count, !CommandLine.arguments[idx + 1].hasPrefix("--") else {
        FileHandle.standardError.write(Data("拒绝运行 --image-preview-test：后面要跟截图前缀（临时目录里的路径）。\n".utf8))
        exit(2)
    }
    requireTempState(["FILEDROP_STATE"], "--image-preview-test", "这项自检会读待办流程 / 线索 / 完成记录")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    exit(FDImagePreviewSelfTest.run(prefix: CommandLine.arguments[idx + 1]) ? 0 : 1)
}
// 豆包（办公模式）· 2026-12-16：五个交互动效自检（液态胶囊 / 聚光 / 边缘流光 / 原位展开 / 玻璃停靠栏）
//   FILEDROP_VAULT=<临时库> FILEDROP_STATE=<临时状态> KUROCAT_LARK_STATE=<临时状态>/lark.json \
//   KuroCat --motion-test <截图前缀>
if let idx = CommandLine.arguments.firstIndex(of: "--motion-test") {
    guard idx + 1 < CommandLine.arguments.count, !CommandLine.arguments[idx + 1].hasPrefix("--") else {
        FileHandle.standardError.write(Data("拒绝运行 --motion-test：后面要跟截图前缀（临时目录里的路径）。\n".utf8))
        exit(2)
    }
    requireSandbox(["FILEDROP_VAULT", "FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--motion-test")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    exit(MPMotionSelfTest.run(prefix: CommandLine.arguments[idx + 1]) ? 0 : 1)
}
if CommandLine.arguments.contains("--threads-rename") {
    let th = FDTodoThreads.shared
    let before = Dictionary(th.all().map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
    let n = th.renameAll()
    let deadline = Date().addingTimeInterval(240)
    while FDThreadNaming.busy() && Date() < deadline { Thread.sleep(forTimeInterval: 0.3) }
    for t in th.all() where t.members.count >= 2 {
        let who = t.titleBy == "ai" ? "AI" : (t.titleBy == "local" ? "本地" : t.titleBy)
        print("[\(who)] \(before[t.id] ?? "")  →  \(t.title)  · \(t.members.count) 条")
    }
    print("重新起了 \(n) 条线索的名字")
    exit(0)
}
if CommandLine.arguments.contains("--threads") {
    let th = FDTodoThreads.shared
    let open = Set(FDIdle.openTodos().map { FDDone.key($0) })
    for t in th.all() {
        let live = t.members.filter { open.contains($0.key) }.count
        let who = t.titleBy == "ai" ? " · AI 起名" : (t.titleBy == "local" ? " · 本地起名" : "")
        print("[\(t.isAuto ? "自动" : "手动")] \(t.title)  · \(t.members.count) 条（未完成 \(live)）\(who)")
        print("    \(t.summary)")
        for m in t.members {
            print("    · \(open.contains(m.key) ? " " : "✓") \(m.text)  — \(m.title)")
        }
        for n in t.notes where n.kind == "note" {
            print("    备注（\(n.who)）：\(n.text)")
        }
    }
    print("共 \(th.count()) 条线索")
    exit(0)
}

// 豆包（办公模式）· 2026-12-10：开放标签
//   KuroCat --tag-test <文件> [--llm]        只看会打什么标签，不写盘
//   KuroCat --tag-selftest                   标签库 / 分词 / 文件名标签自检（临时目录，不动真实数据）
//   KuroCat --tag-panel-shot <png> <文件>     打开标签条截图（不保存）
//   KuroCat --tag-e2e <文件> [--shot <png>]  走一遍「归档 → 标签 → 标签条」，全在临时目录里
//   KuroCat --tags [标签]                    列出标签库，或某个标签下的文件
//   KuroCat --tag-backfill [n] [--llm] [--apply]   给已归档的最近 n 个文件补标签；默认只预览（会改文件名）

if let idx = CommandLine.arguments.firstIndex(of: "--tag-test"),
   idx + 1 < CommandLine.arguments.count {
    let u = URL(fileURLWithPath: CommandLine.arguments[idx + 1])
    let text = FDText.extract(u)
    let name = FDTags.plainName(u.lastPathComponent)          // 名字里已有的标签段不参与分析
    let client = FDMatcher.shared.decide(name, content: text).client
    let local = FDTagger.local(.init(fileName: name, content: text,
                                     client: client,
                                     learned: FDTags.learned(FDTagger.nameTokens(name))))
    print("文件：\(name)")
    print("正文：\(text.count) 字；匹配客户：\(client.map { FD.display($0) } ?? "（无）")")
    print("本地标签：\(local.isEmpty ? "（无）" : local.joined(separator: " · "))")
    if CommandLine.arguments.contains("--llm") {
        let user = FDTags.cached(u).map { Array($0.user) } ?? []
        if let llm = FDLLM.tag(fileName: name, content: text, candidates: local,
                               vocab: FDTags.vocabTop(40), userTags: user) {
            print("模型标签：\(llm.joined(separator: " · "))")
        } else {
            print("模型标签：（没拿到）")
        }
    }
    print("（只分析，没写盘）")
    exit(0)
}

if CommandLine.arguments.contains("--tag-selftest") {
    exit(FDTagSelfTest.run())
}

if let idx = CommandLine.arguments.firstIndex(of: "--tag-panel-shot"),
   idx + 2 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let u = URL(fileURLWithPath: CommandLine.arguments[idx + 2])
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    FDTagPanel.shared.show(for: u, note: "自检截图")
    RunLoop.current.run(until: Date().addingTimeInterval(1.0))
    FDTagPanel.shared.snapshot(to: path)
    print("snapshot: \(path)")
    exit(0)
}

if let idx = CommandLine.arguments.firstIndex(of: "--tag-e2e"),
   idx + 1 < CommandLine.arguments.count {
    let src = URL(fileURLWithPath: CommandLine.arguments[idx + 1])
    var shot: String?
    if let si = CommandLine.arguments.firstIndex(of: "--shot"), si + 1 < CommandLine.arguments.count {
        shot = CommandLine.arguments[si + 1]
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("fdtag-e2e-\(Int(Date().timeIntervalSince1970))")
    let inbox = root.appendingPathComponent("inbox")
    let dest = root.appendingPathComponent("dest/客户项目/2-BBPOS/硬件资料")
    try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
    setenv("FILEDROP_TAGS_FILE", root.appendingPathComponent("tags.json").path, 1)
    setenv("FILEDROP_ARCHIVE_FILE", root.appendingPathComponent("archive.jsonl").path, 1)
    let copy = inbox.appendingPathComponent(src.lastPathComponent)
    try? fm.copyItem(at: src, to: copy)

    // 1) 拖入：起标签任务
    FDController.shared.draggingChanged([copy], physics: nil)
    // 2) 落位：归档 + 落标签 + 弹标签条
    FDController.shared.commit([copy], to: dest, label: "客户项目/2-BBPOS/硬件资料", source: "自检")
    // 3) 等标签落盘（本地先到，模型稍后；最多 20 秒）
    let deadline = Date().addingTimeInterval(20)
    var moved: URL?
    while Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.25))
        if let d = FDController.shared.debugJobs[copy.path]?.dest { moved = d }     // 加标签会改名，跟着走
        if moved == nil,
           let names = try? fm.contentsOfDirectory(atPath: dest.path),
           let n = names.first(where: { !$0.hasPrefix(".") }) {
            moved = dest.appendingPathComponent(n)
        }
        guard let m = moved, let job = FDController.shared.debugJobs[copy.path] else { continue }
        _ = FDTags.refresh(m)
        if job.llmTried && job.llmDone { break }
    }
    guard let m = moved else { print("失败：文件没归档进 \(dest.path)"); exit(1) }
    let job = FDController.shared.debugJobs[copy.path]
    let e = FDTags.refresh(m)
    print("归档后：\(m.path)")
    print("本地标签：\(job.map { $0.local.isEmpty ? "（无）" : $0.local.joined(separator: " · ") } ?? "（没起任务）")")
    print("模型标签：\(job.map { $0.llmTags.isEmpty ? ($0.llmTried ? "（没拿到）" : "（没走模型）") : $0.llmTags.joined(separator: " · ") } ?? "（没起任务）")")
    print("标签库里的标签：\(e.tags.isEmpty ? "（无）" : e.tags.joined(separator: " · "))")
    let inName = FDTags.tagsInName(m.lastPathComponent)
    print("文件名里的标签：\(inName.isEmpty ? "（无）" : inName.joined(separator: " · "))")
    print("文件名与标签库一致：\(inName == e.tags ? "是" : "否")")
    let log = (try? String(contentsOf: FDArchiveLog.file, encoding: .utf8)) ?? ""
    print("归档流水 \(log.split(separator: "\n").count) 条")
    if let s = shot {
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        FDTagPanel.shared.snapshot(to: s)
        print("snapshot: \(s)")
    }
    print("临时目录：\(root.path)")
    exit(0)
}

if let idx = CommandLine.arguments.firstIndex(of: "--tags") {
    if idx + 1 < CommandLine.arguments.count {
        let tag = CommandLine.arguments[idx + 1]
        let files = FDTags.files(with: tag)
        print("标签「\(tag)」下 \(files.count) 个文件：")
        for f in files { print("  \(f.path)") }
    } else {
        let all = FDTags.allTags()
        print("标签库共 \(all.count) 个标签：")
        for t in all { print("  \(t.tag)  \(t.n) 个文件\(t.user ? "（含人工）" : "")") }
    }
    exit(0)
}

if let idx = CommandLine.arguments.firstIndex(of: "--tag-backfill") {
    let n = idx + 1 < CommandLine.arguments.count ? (Int(CommandLine.arguments[idx + 1]) ?? 20) : 20
    let useLLM = CommandLine.arguments.contains("--llm")
    let apply = CommandLine.arguments.contains("--apply")
    var done = 0, changed = 0
    for r in FDArchiveLog.recent(n) {
        let u = URL(fileURLWithPath: r.fullPath)
        guard FileManager.default.fileExists(atPath: u.path) else { continue }
        let name = FDTags.plainName(u.lastPathComponent)
        let text = FDText.extract(u)
        let client = FDMatcher.shared.decide(name, content: text).client
        let local = FDTagger.local(.init(fileName: name, content: text, client: client,
                                         learned: FDTags.learned(FDTagger.nameTokens(name))))
        var llm: [String] = []
        if useLLM, let x = FDLLM.tag(fileName: name, content: text, candidates: local,
                                     vocab: FDTags.vocabTop(40), userTags: []) { llm = x }
        let all = FDTagger.merge(user: [], llm: llm, local: local, cut: [], limit: FDTags.maxTags).tags
        if apply {
            var dest = FDTags.addAuto(local, to: u).url
            dest = FDTags.addAuto(llm, to: dest).url
            if dest.path != u.path { changed += 1 }
            print("\(u.lastPathComponent)\n  → \(dest.lastPathComponent)")
        } else {
            let want = FDTags.nameWithTags(plain: name,
                                           tags: FDTags.mirror(all, plain: name, dir: u.deletingLastPathComponent().path))
            print("\(u.lastPathComponent)\n  → \(want)   [标签：\(all.isEmpty ? "（无）" : all.joined(separator: " · "))]")
        }
        done += 1
    }
    print(apply ? "已补 \(done) 个文件的标签，改名 \(changed) 个" : "预览 \(done) 个文件；加 --apply 才真改（会改文件名）")
    exit(0)
}

// 豆包（办公模式）· 2026-12-09：客户信息补录卡片
//   KuroCat --kb-edit-selftest                          把每个客户档案拷到临时目录，补录几项再按原规则读回来核对（不动真实知识库）
//   KuroCat --kb-edit-shot Breville /tmp/p.png [字段标签]   打开补录卡片截图（不保存）
if CommandLine.arguments.contains("--kb-edit-selftest") {
    exit(MPCustomerEditSelfTest.run(all: CommandLine.arguments.contains("all")))
}

// 豆包（办公模式）· 2026-12-09：只列每个字段会落到哪一行，不改文件（人工核对会不会改错行）
//   客户层一份 + 每个客户项目各一份（项目层按项目隔离，互不相通）
if CommandLine.arguments.contains("--kb-edit-audit") {
    let ci = MPCustomerIndex.shared
    ci.buildIfNeeded()
    ci.prepareAll()
    var mismatch = 0
    for c in ci.customers {
        let file = MPIndex.shared.notes[c.hub].url
        var scopes: [(String, MPEditScope, [MPEditField])] = [("客户层", .customer, c.customerEditFields())]
        for p in c.projects {
            scopes.append((p.origin == .legacy ? "项目·旧结构" : "项目·" + p.name,
                           p.origin == .legacy ? .legacy : .project(p.name), c.projectEditFields(p)))
        }
        for s in scopes {
            for f in s.2 {
                let a = MPCustomerWriter.audit(file: file, field: f, scope: s.1)
                let cur = (f.value ?? "").replacingOccurrences(of: "\t", with: " ")
                // 客户层 / 旧结构已收集却只能加行或新建章节：写完抽屉还是显示旧值
                let bad = !f.isMissing && (a.kind == "主表加行" || a.kind == "新建章节")
                if bad { mismatch += 1 }
                print("\(c.key)\t\(s.0)\t\(f.group)\t\(f.label)\t\(a.kind)\t\(a.line)\t\(f.isMissing ? "未收集" : "已收集")\t\(cur)\t\(bad ? "读写不一致" : "")")
            }
        }
    }
    print("读写不一致：\(mismatch) 处")
    exit(mismatch == 0 ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-09：列出某个客户每个字段的下拉候选（共性信息），不改文件
//   KuroCat --kb-edit-candidates Breville [项目名]
if let idx = CommandLine.arguments.firstIndex(of: "--kb-edit-candidates"),
   idx + 1 < CommandLine.arguments.count {
    let name = CommandLine.arguments[idx + 1]
    let proj = (idx + 2 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 2] : nil
    let ci = MPCustomerIndex.shared
    ci.buildIfNeeded()
    ci.prepareAll()
    guard let c = ci.customers.first(where: { $0.key == name }) else {
        print("找不到客户 \(name)")
        exit(1)
    }
    for f in c.customerEditFields() {
        let list = MPCustomerOptions.candidates(for: f, scope: .customer, hub: c.hub)
        print("客户层\t\(f.group)\t\(f.label)\t\(f.isMissing ? "未收集" : "已收集")\t\(list.joined(separator: " ／ "))")
    }
    for p in c.projects where proj == nil || p.name == proj {
        let scope: MPEditScope = p.origin == .legacy ? .legacy : .project(p.name)
        for f in c.projectEditFields(p) {
            let list = MPCustomerOptions.candidates(for: f, scope: scope, hub: c.hub)
            print("项目·\(p.name)\t\(f.group)\t\(f.label)\t\(f.isMissing ? "未收集" : "已收集")\t\(list.joined(separator: " ／ "))")
        }
    }
    exit(0)
}

//   KuroCat --kb-edit-shot Breville /tmp/p.png [字段标签|none] [项目名|none] [--kb-edit-new]
if let idx = CommandLine.arguments.firstIndex(of: "--kb-edit-shot"),
   idx + 2 < CommandLine.arguments.count {
    let name = CommandLine.arguments[idx + 1]
    let path = CommandLine.arguments[idx + 2]
    let arg3 = (idx + 3 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 3] : nil
    let arg4 = (idx + 4 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 4] : nil
    let field = (arg3 == nil || arg3 == "none") ? nil : arg3
    let project = (arg4 == nil || arg4 == "none") ? nil : arg4
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    MindPalace.shared.debugKBEdit(customer: name, field: field, project: project,
                                  newProject: CommandLine.arguments.contains("--kb-edit-new"), to: path)
    RunLoop.current.run(until: Date().addingTimeInterval(5.6))
    exit(0)
}

// 调试：KuroCat --kb-watch 8   打开宫殿停在知识库页 8 秒后退出（验证库变化后自动重读）
if let idx = CommandLine.arguments.firstIndex(of: "--kb-watch") {
    let secs = Double(CommandLine.arguments[idx + 1]) ?? 8
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    MindPalace.shared.debugWatchKnowledge()
    RunLoop.current.run(until: Date().addingTimeInterval(secs))
    exit(0)
}

// 豆包（办公模式）· 2026-12-09：知识库页按 Event Horizon 风格原生重画后的自检截图
//   KuroCat --kb-view graph /tmp/p.png [none|cust|folder] [客户名|off]
//   KuroCat --kb-view overview|todos|timeline|universe /tmp/p.png
if let idx = CommandLine.arguments.firstIndex(of: "--kb-view"),
   idx + 2 < CommandLine.arguments.count {
    let view = CommandLine.arguments[idx + 1]
    let path = CommandLine.arguments[idx + 2]
    let cluster = (idx + 3 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 3] : "none"
    let name = (idx + 4 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 4] : "off"
    // 豆包（办公模式）· 2026-12-09：第 5 个参数 bottom = 抽屉滚到底（看「未收集」行的样式）
    let scroll = (idx + 5 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 5] : "top"
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    MindPalace.shared.debugKBView(view, cluster: cluster, name: name, to: path, drawerScroll: scroll)
    RunLoop.current.run(until: Date().addingTimeInterval(5.6))
    print("snapshot: \(path)")
    exit(0)
}

// 豆包（办公模式）· 2026-12-10：标签视图截图   KuroCat --kb-tags-shot <png> [标签]
if let idx = CommandLine.arguments.firstIndex(of: "--kb-tags-shot"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let tag = (idx + 2 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 2] : ""
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    MindPalace.shared.debugKBTags(tag: tag, to: path)
    RunLoop.current.run(until: Date().addingTimeInterval(5.6))
    print("snapshot: \(path)")
    exit(0)
}

// 调试：KuroCat --kb-export /tmp/kb.json   把笔记索引、布局坐标与客户归集导出成 JSON（给网页版原型当数据源）
if let idx = CommandLine.arguments.firstIndex(of: "--kb-export"),
   idx + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    let path = CommandLine.arguments[idx + 1]
    let index = MPIndex.shared
    index.ensureLayout()
    let ci = MPCustomerIndex.shared
    ci.buildIfNeeded()
    ci.prepareAll()
    let notes = index.notes
    let fm = FileManager.default
    var notesOut: [[String: Any]] = []
    for (i, n) in notes.enumerated() {
        let attrs = try? fm.attributesOfItem(atPath: n.url.path)
        let mtime = (attrs?[.modificationDate] as? Date).map { Int($0.timeIntervalSince1970) } ?? 0
        notesOut.append([
            "i": i, "rel": n.rel, "title": n.title, "folder": n.folder, "deg": n.deg,
            "out": n.out.compactMap { index.byTitle[$0] },
            "x": Double(n.pos.x), "y": Double(n.pos.y), "mtime": mtime
        ])
    }
    var custOut: [[String: Any]] = []
    for c in ci.customers {
        custOut.append([
            "hub": c.hub, "key": c.key, "names": c.names, "line": c.line, "rawLine": c.rawLine,
            "stage": c.stage, "risk": c.risk, "status": c.status, "updated": c.updated, "source": c.source,
            "strong": c.strong, "mentions": c.mentions,
            "todos": c.todos.map { ["text": $0.text, "source": $0.source, "note": $0.note ?? -1] },
            "risks": c.riskNotes,
            "groups": c.groups.map { g in
                ["title": g.title, "hint": g.hint ?? "",
                 "fields": g.fields.map { ["label": $0.label, "value": $0.value ?? "", "missing": $0.isMissing] }]
            },
            "reqs": c.reqBuckets.map { b in
                ["title": b.title, "rows": b.rows.map { ["topic": $0.topic, "detail": $0.detail, "note": $0.note ?? -1] }]
            },
            "comms": c.comms.map { ["date": $0.date, "form": $0.form, "point": $0.point] },
            "ledger": c.ledger.map { ["label": $0.0, "value": $0.1] }
        ])
    }
    let root: [String: Any] = [
        "generated": Int(Date().timeIntervalSince1970),
        "vault": MPIndex.vault.path,
        "notes": notesOut,
        "customers": custOut
    ]
    if let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) {
        try? data.write(to: URL(fileURLWithPath: path))
        print("kb-export: \(notes.count) notes / \(custOut.count) customers → \(path)")
    }
    exit(0)
}

if CommandLine.arguments.contains("--customers") {
    _ = NSApplication.shared
    MPIndex.shared.buildIfNeeded()
    MPCustomerIndex.shared.buildIfNeeded()
    print(MPCustomerIndex.shared.report())
    exit(0)
}

// 命令行检索：KuroCat --search 射频
if let idx = CommandLine.arguments.firstIndex(of: "--search"),
   idx + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    let q = CommandLine.arguments[idx + 1]
    MPIndex.shared.buildIfNeeded()
    let ids = MPIndex.shared.search(q)
    let notes = MPIndex.shared.notes
    print("命中 \(ids.count) 篇（库 \(notes.count) 篇）")
    for i in ids.prefix(10) where i < notes.count {
        let n = notes[i]
        print("  · \(n.title)  [\(n.folder)]")
        print("    \(MPIndex.shared.snippet(n, q))")
    }
    exit(0)
}

// 命令行拼答案：KuroCat --answer 射频
if let idx = CommandLine.arguments.firstIndex(of: "--answer"),
   idx + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    let q = CommandLine.arguments[idx + 1]
    MPIndex.shared.buildIfNeeded()
    let ids = MPIndex.shared.ask(q)
    let notes = MPIndex.shared.notes
    let refs = ids.prefix(6).compactMap { i -> String? in
        guard i < notes.count else { return nil }
        return "- [\(notes[i].title)] \(MPIndex.shared.snippet(notes[i], q))"
    }.joined(separator: "\n")
    let prompt = """
    你在帮用户查他自己的知识库。只根据下面给出的笔记片段回答，不许编造。
    \(FDProfile.stylePrompt().isEmpty ? "" : "\n" + FDProfile.stylePrompt() + "\n")
    操作规范（必须遵守）：
    \(FDAISkills.block(FDAISkillID.kbAnswer))
    问题：\(q)
    片段：
    \(refs)
    """
    let a = FDLLM.ask(prompt)
    FDAISkills.noteCall(FDAISkillID.kbAnswer, ok: a != nil)
    if let a { print(a) } else { print("模型不可用") }
    exit(0)
}

// 命令行直接生成周报：KuroCat --weekly
if CommandLine.arguments.contains("--weekly") {
    _ = NSApplication.shared
    if let f = FDWeekly.generate() {
        print(f.path)
        exit(0)
    }
    FileHandle.standardError.write("周报生成失败，见 ~/.filedrop/filedrop.log\n".data(using: .utf8)!)
    exit(1)
}

// 豆包（办公模式）· 2026-12-09：画像相关命令行（不启动桌宠，供验证用）
//   KuroCat --profile-save /tmp/p.json    用给定 JSON 落盘并写知识库
//                                         （配 FILEDROP_PROFILE / FILEDROP_VAULT 可指向临时位置）
//   KuroCat --profile-print               打印当前画像与个人风格块
//   （画像面板已随「个人画像」入口一起取消，截图请用 --lark-shot）
if let idx = CommandLine.arguments.firstIndex(of: "--profile-save"),
   idx + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    let src = CommandLine.arguments[idx + 1]
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: src)),
          let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
        FileHandle.standardError.write("读不了 \(src)\n".data(using: .utf8)!)
        exit(1)
    }
    var p = FDProfileData(dict: o)
    p.updatedAt = ISO8601DateFormatter().string(from: Date())
    p.saved = true
    let ok = FDProfile.save(p)
    print("profile.json → \(FDProfile.file.path) \(ok ? "已写" : "失败")")
    if let n = FDProfile.writeNote(p) {
        print("笔记 → \(n.path)")
    } else {
        FileHandle.standardError.write("知识库笔记写入失败\n".data(using: .utf8)!)
        exit(1)
    }
    exit(0)
}

if CommandLine.arguments.contains("--profile-print") {
    _ = NSApplication.shared
    let p = FDProfile.load()
    print("已填字段：")
    for f in p.fields where !f.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        print("  \(f.key) = \(f.value)")
    }
    let style = FDProfile.stylePrompt(p)
    print("--- 个人风格块 ---")
    print(style.isEmpty ? "（空）" : style)
    exit(0)
}

// 豆包（办公模式）· 2026-12-10：飞书相关命令行（不启动桌宠，供验证与自动化用）
//   KuroCat --lark-login              登录飞书 + 识别岗位，打印结果
//   KuroCat --lark-todos-sync         待办与「KuroCat 待办」多维表格同步一次
//   KuroCat --lark-absorb             扫一遍飞书群消息，打印新候选
//   KuroCat --lark-absorb-accept-all  把全部候选收进知识库（00_收件箱/飞书吸收-<日期>.md）
//   KuroCat --lark-faq                生成一期 FAQ 并发布到飞书
//   KuroCat --lark-shot <页> <png>    截一张飞书面板（页：0 身份 / 1 待办 / 2 吸收 / 3 FAQ）
//   状态与多维表格可用 KUROCAT_LARK_STATE / KUROCAT_LARK_TODO_BASE / KUROCAT_LARK_TODO_TABLE 指向别处
if CommandLine.arguments.contains("--lark-login") {
    _ = NSApplication.shared
    let (id, err) = FDLarkAccount.loginSync()
    guard let id else {
        FileHandle.standardError.write("飞书登录失败：\(err)\n".data(using: .utf8)!)
        exit(1)
    }
    print("已登录：\(id.name) <\(id.email)> \(id.openID)\(id.city.isEmpty ? "" : " · " + id.city)")
    let r = FDLarkRole.recognizeSync()
    print("识别：\(r.by) / \(r.confidence)")
    for (k, v) in r.fields.sorted(by: { $0.key < $1.key }) { print("  \(FDProfileData.label(k))：\(v)") }
    for e in r.evidence { print("  依据：\(e)") }
    for k in r.kept { print("  保留：\(k)") }
    for rec in r.recommendations { print("  建议：\(rec.title) —— \(rec.detail)") }
    exit(r.ok ? 0 : 1)
}

if CommandLine.arguments.contains("--lark-todos-sync") {
    _ = NSApplication.shared
    let s = FDLarkTodos.syncNow()
    print(s.message)
    exit(s.ok ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-16：无头浏览器通道联机自检（不启动桌宠）。
//   KuroCat --browser-selftest        读 → 新建 → 改 → 删，各步都读回核对；会在真实多维表格里建一条测试记录再删掉
//   KuroCat --browser-status          只看浏览器与登录状态
if CommandLine.arguments.contains("--browser-selftest") {
    _ = NSApplication.shared
    exit(FDBrowserLark.selfTest() ? 0 : 1)
}

if CommandLine.arguments.contains("--browser-status") {
    _ = NSApplication.shared
    let st = FDBrowserLark.status(probe: CommandLine.arguments.contains("--probe"))
    print("浏览器：\(st.running ? "在跑" : "没启动") · 登录：\(st.loggedIn ? "已登录" : "未登录") · \(st.message)")
    exit(st.loggedIn ? 0 : 1)
}

//   KuroCat --browser-qr <png>       没登录时截一张登录二维码存成 PNG（设置里的「扫码登录飞书」走同一条路）
if let i = CommandLine.arguments.firstIndex(of: "--browser-qr") {
    _ = NSApplication.shared
    let path = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : "/tmp/kurocat-login-qr.png"
    let (png, msg) = FDBrowserLark.loginQR()
    if let png, (try? png.write(to: URL(fileURLWithPath: path))) != nil {
        print("二维码已存到 \(path)")
        exit(0)
    }
    print(msg)
    exit(1)
}

// 只读：打印本地待办的「本地ID」，用来和多维表格里的「本地ID」对号（排查重复建记录）
if CommandLine.arguments.contains("--lark-todos-keys") {
    _ = NSApplication.shared
    let local = FDIdle.scanClips()
    for t in local {
        print("\(FDLark.stableKey(source: t.source, text: t.text, noteRel: t.noteRel))\t\(t.source)\t\(t.noteRel)\t\(t.text)")
    }
    exit(0)
}

if CommandLine.arguments.contains("--lark-absorb") {
    _ = NSApplication.shared
    let r = FDLarkAbsorb.scanNow()
    print(r.message)
    for it in FDLarkAbsorb.pending() {
        print("  · \(it.title)｜\(it.chat) · \(it.sender) · \(FDLark.prettyTime(it.time))")
        print("    \(it.summary)")
    }
    exit(r.ok ? 0 : 1)
}

if CommandLine.arguments.contains("--lark-absorb-accept-all") {
    _ = NSApplication.shared
    let n = FDLarkAbsorb.acceptAll()
    print(n == 0 ? "没有可收的候选" : "收进知识库 \(n) 条")
    exit(0)
}

// 豆包（办公模式）· 2026-12-11：飞书 @我 / 私聊 → 待办
//   真查一次（只读飞书，写本地清单）：KuroCat --lark-inbox
if CommandLine.arguments.contains("--lark-inbox") {
    _ = NSApplication.shared
    let (n, msg) = FDLarkInbox.pollOnce()
    print(msg)
    for t in FDLarkInbox.todos() { print("  · [\(t.source)] \(t.noteTitle)｜\(t.text)") }
    exit(n >= 0 ? 0 : 1)
}

//   离线自检（不联网）：KuroCat --lark-inbox-test
//   配合 KUROCAT_LARK_STATE / FILEDROP_STATE 指向临时目录，不碰真实状态
if CommandLine.arguments.contains("--lark-inbox-test") {
    requireTempState(["FILEDROP_STATE", "KUROCAT_LARK_STATE"], "--lark-inbox-test",
                     "这项自检会清空并改写飞书收件箱清单（lark.json）")
    _ = NSApplication.shared
    exit(FDLarkInboxSelfTest.run() ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-11：归位推演的飞书线索（相关文件 / 相似聊天记录），只读
//   真查一次：KuroCat --lark-clues <文件名> [正文文件]     打印证据、候选客户与结论
//   离线自检：KuroCat --lark-clues-test                    不联网，用桩取数
if let idx = CommandLine.arguments.firstIndex(of: "--lark-clues"),
   idx + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    FDMatcher.shared.buildIfNeeded()
    let name = CommandLine.arguments[idx + 1]
    let content = (idx + 2 < CommandLine.arguments.count)
        ? (try? String(contentsOfFile: CommandLine.arguments[idx + 2], encoding: .utf8)) : nil
    let r = FDLarkClues.lookup(name: name, content: content, corpus: FDMatcher.shared.snapshot())
    print(r.report)
    exit(0)
}

if CommandLine.arguments.contains("--lark-clues-test") {
    _ = NSApplication.shared
    exit(FDLarkCluesSelfTest.run() ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-11：归位判断链条与手动比例
//   打印统计：KuroCat --filing-stats
//   离线自检：KuroCat --filing-test   配合 FILEDROP_ARCHIVE_FILE / FILEDROP_ALIAS_FILE 指向临时文件，不碰真实数据
if CommandLine.arguments.contains("--filing-stats") {
    _ = NSApplication.shared
    print(FDArchiveLog.report(FDArchiveLog.stats()))
    exit(0)
}

// 豆包（办公模式）· 2026-12-18：
//   KuroCat --archive-repair   修归位流水里的坏字节 / 断行残片（先备份 .corrupt-时间.bak，再只留好行）
if CommandLine.arguments.contains("--archive-repair") {
    _ = NSApplication.shared
    let r = FDArchiveLog.repair()
    if r.dropped == 0 && !r.kept.description.isEmpty {
        print("归位流水没有坏行，共 \(r.kept) 条好记录，未改动")
    } else {
        print("修复完成：保留 \(r.kept) 条，丢弃 \(r.dropped) 个坏行 / 空行；原文件已备份为 archive.jsonl.corrupt-*.bak")
    }
    exit(0)
}

// 豆包（办公模式）· 2026-12-14：监视目录
//   KuroCat --watch        看当前配置与状态（只读，不触发归档）
//   KuroCat --watch-test   离线自检（全部指向家目录下的临时目录，不碰真实数据）
if CommandLine.arguments.contains("--watch") {
    _ = NSApplication.shared
    let w = FDWatchFolder.shared
    let st = FDArchiveLog.stats()
    print("监视目录：\(w.isEnabled ? "开" : "关")")
    print("目录：\(w.path.isEmpty ? "（没选）" : w.path)\(w.dir == nil && !w.path.isEmpty ? "（不存在）" : "")")
    print("已归档 \(st.watch) 个（自动 \(st.watch - st.watchManual) · 你选的 \(st.watchManual)）")
    exit(0)
}

if CommandLine.arguments.contains("--watch-test") {
    _ = NSApplication.shared
    exit(FDWatchSelfTest.run() ? 0 : 1)
}

//   KuroCat --watch-ui-shot <截图前缀>   设置「系统」页签离屏截图（数据写在临时目录）
if let idx = CommandLine.arguments.firstIndex(of: "--watch-ui-shot"),
   idx + 1 < CommandLine.arguments.count {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    exit(FDWatchUIShot.run(prefix: CommandLine.arguments[idx + 1]) ? 0 : 1)
}

if CommandLine.arguments.contains("--filing-test") {
    requireTempFiles(["FILEDROP_ARCHIVE_FILE", "FILEDROP_ALIAS_FILE"], "--filing-test",
                     "这项自检会清空并重写归档流水、往别名表里加测试客户")
    _ = NSApplication.shared
    exit(FDFilingSelfTest.run() ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-16：归位页的目录浏览器（目录栏 → 当前目录内容 → 右边只看它的归位记录）
//   离线自检：KuroCat --filing-browser-test <截图目录>
//     配合 FILEDROP_LAYOUT_ROOT（临时归档根）/ FILEDROP_ARCHIVE_FILE（临时流水），不动真实数据
//   截图：KuroCat --filing-shot <png> [第几个类别|-] [第几个子目录|-]
//     打开归位页，进到某个类别 / 选中某个子目录后截图（只读真实目录）
if let idx = CommandLine.arguments.firstIndex(of: "--filing-browser-test"),
   idx + 1 < CommandLine.arguments.count {
    MPFilingBrowserSelfTest.guardSandbox()
    _ = NSApplication.shared
    exit(MPFilingBrowserSelfTest.run(shots: CommandLine.arguments[idx + 1]) ? 0 : 1)
}

// 豆包（办公模式）· 2026-12-17：归位页顶上的监视目录设置（开关 / 选目录 / 清除 / 立即扫描 / 重认全部）
//   离线自检：KuroCat --filing-watch-test <截图目录>
//     配合 FILEDROP_STATE（临时状态）/ FILEDROP_ARCHIVE_FILE（临时流水），不动真实数据
if let idx = CommandLine.arguments.firstIndex(of: "--filing-watch-test"),
   idx + 1 < CommandLine.arguments.count {
    MPFilingWatchSelfTest.guardSandbox()
    _ = NSApplication.shared
    exit(MPFilingWatchSelfTest.run(shots: CommandLine.arguments[idx + 1]) ? 0 : 1)
}

if let idx = CommandLine.arguments.firstIndex(of: "--filing-shot"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let cat = (idx + 2 < CommandLine.arguments.count) ? (Int(CommandLine.arguments[idx + 2]) ?? -1) : -1
    let sub = (idx + 3 < CommandLine.arguments.count) ? (Int(CommandLine.arguments[idx + 3]) ?? -1) : -1
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // 豆包（办公模式）· 2026-12-16：等目录真读出来、截完图再退出（原来固定 5 秒，目录没读完就截到「正在读取…」）
    MindPalace.shared.debugFiling(cat: cat, sub: sub, to: path) { print("snapshot: \(path)"); exit(0) }
    RunLoop.current.run(until: Date().addingTimeInterval(60.0))
    print("snapshot timeout: \(path)")
    exit(1)
}

if CommandLine.arguments.contains("--lark-faq") {
    _ = NSApplication.shared
    let r = FDLarkFAQ.generateNow()
    print(r.message)
    if !r.url.isEmpty { print(r.url) }
    exit(r.ok ? 0 : 1)
}

if let idx = CommandLine.arguments.firstIndex(of: "--lark-shot"),
   idx + 2 < CommandLine.arguments.count {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let page = Int(CommandLine.arguments[idx + 1]) ?? 0
    FDLarkWindowController.shared.debugShot(tab: page, to: CommandLine.arguments[idx + 2])
    RunLoop.current.run(until: Date().addingTimeInterval(1.8))
    exit(0)
}

if let idx = CommandLine.arguments.firstIndex(of: "--render-preview"),
   idx + 1 < CommandLine.arguments.count {
    let outPath = CommandLine.arguments[idx + 1]
    renderPreviewSheet(to: outPath, forceSiamese: false)
    exit(0)
}

if let idx = CommandLine.arguments.firstIndex(of: "--render-siamese-preview"),
   idx + 1 < CommandLine.arguments.count {
    let outPath = CommandLine.arguments[idx + 1]
    renderPreviewSheet(to: outPath, forceSiamese: true)
    exit(0)
}

// Support headless Live-style animated frame sequence export (for GIF & MP4 generation)
if let idx = CommandLine.arguments.firstIndex(of: "--render-demos"),
   idx + 1 < CommandLine.arguments.count {
    let outDir = CommandLine.arguments[idx + 1]
    renderAllLiveDemos(to: outDir)
    exit(0)
}

// Support custom-background full feature showcase video (skin switch, typing, hunting boba eyes, petting, combo!)
if let idx = CommandLine.arguments.firstIndex(of: "--render-showcase-video"),
   idx + 2 < CommandLine.arguments.count {
    let bgPath = CommandLine.arguments[idx + 1]
    let outDir = CommandLine.arguments[idx + 2]
    renderCustomShowcaseVideo(bgPath: bgPath, outDir: outDir)
    exit(0)
}

func renderPreviewSheet(to path: String, forceSiamese: Bool = false) {
    let prevCoat = CatSettings.shared.coatTheme
    let prevEye = CatSettings.shared.eyeTheme
    let prevKb = CatSettings.shared.keyboardTheme
    if forceSiamese {
        CatSettings.shared.coatTheme = .siamese
        CatSettings.shared.eyeTheme = .siameseBlue
        CatSettings.shared.keyboardTheme = .classicMilk
    } else {
        CatSettings.shared.coatTheme = .classicBlack
        CatSettings.shared.eyeTheme = .neonChartreuse
        CatSettings.shared.keyboardTheme = .classicMilk
    }
    defer {
        CatSettings.shared.coatTheme = prevCoat
        CatSettings.shared.eyeTheme = prevEye
        CatSettings.shared.keyboardTheme = prevKb
    }
    let cellW = 360
    let cellH = 320
    let scale = 2
    let cols = 3
    let rows = 2
    let totalW = cellW * cols * scale
    let totalH = cellH * rows * scale

    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: totalW,
        height: totalH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return }

    // Flip context to match top-down NSView coordinates
    ctx.translateBy(x: 0, y: CGFloat(totalH))
    ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))

    // Soft desktop wallpaper backdrop matching reference aesthetic
    let bgColors = [
        NSColor(calibratedRed: 0.72, green: 0.74, blue: 0.71, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.54, green: 0.56, blue: 0.55, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: cellW * cols, y: cellH * rows), options: [])
    }

    let scenarios: [(String, (CatPhysics) -> Void)] = [
        ("1. Idle (Seamless Thick Neck)", { p in
            p.leftPaw.x.value = CatPhysics.leftPawRest.x
            p.leftPaw.y.value = CatPhysics.leftPawRest.y
            p.rightPaw.x.value = CatPhysics.rightPawRest.x
            p.rightPaw.y.value = CatPhysics.rightPawRest.y
            p.headYaw.value = 0
            p.headPitch.value = 0
            p.eyeGaze.x.value = 0
            p.eyeGaze.y.value = 0
        }),
        ("2. 2.5D Head Turn Left-Up", { p in
            p.leftPaw.x.value = CatPhysics.mouseBaseCenter.x + 2
            p.leftPaw.y.value = CatPhysics.mouseBaseCenter.y - 3
            p.bodyShiftX.value = -9
            p.bodyTilt.value = -0.07
            p.headYaw.value = -0.88
            p.headPitch.value = -0.62
            p.headTilt.value = -0.11
            p.eyeGaze.x.value = -0.78
            p.eyeGaze.y.value = -0.58
        }),
        ("3. 2.5D Head Turn Right-Down", { p in
            let burst: [PhysicalKey] = [.j, .o, .e, .a]
            for (i, k) in burst.enumerated() {
                p.triggerKeyDown(k)
                if i < p.floatingKeycaps.count {
                    p.floatingKeycaps[i].age = 0.22 + CGFloat(burst.count - 1 - i) * 0.12
                }
            }
            let ptL = KeyboardLayout.canvasPoint(for: .o) // viewer-left = cat's right hand (O)
            let ptR = KeyboardLayout.canvasPoint(for: .f) // viewer-right = cat's left hand (F)
            p.leftPaw.x.value = ptL.x; p.leftPaw.y.value = ptL.y
            p.rightPaw.x.value = ptR.x; p.rightPaw.y.value = ptR.y
            p.headYaw.value = 0.72
            p.headPitch.value = 0.78
            p.headTilt.value = 0.09
            p.eyeGaze.x.value = 0.65
            p.eyeGaze.y.value = 0.72
        }),
        ("4. Hunting Mode! (Round Boba Eyes)", { p in
            p.leftPaw.x.value = CatPhysics.mouseBaseCenter.x + 2
            p.leftPaw.y.value = CatPhysics.mouseBaseCenter.y - 3
            p.huntIntensity.value = 1.0
            p.bodySquash.value = 0.89
            p.headOffsetY.value = 10.5
            p.earFold.value = -0.18
            p.headYaw.value = -0.55
            p.headPitch.value = -0.25
            p.headTilt.value = -0.09
            p.eyeGaze.x.value = -0.50
            p.eyeGaze.y.value = -0.22
        }),
        ("5. Gaming 3-Key + Hind Foot!", { p in
            p.triggerKeyDown(.w)
            p.triggerKeyDown(.leftShift)
            p.triggerKeyDown(.space)
            for i in p.floatingKeycaps.indices { p.floatingKeycaps[i].age = 0.20 }
            let ptL = KeyboardLayout.canvasPoint(for: .space)
            let ptR = KeyboardLayout.canvasPoint(for: .w)
            let ptF = KeyboardLayout.canvasPoint(for: .leftShift)
            p.leftPaw.x.value = ptL.x; p.leftPaw.y.value = ptL.y
            p.rightPaw.x.value = ptR.x; p.rightPaw.y.value = ptR.y
            p.hindFoot.x.value = ptF.x; p.hindFoot.y.value = ptF.y
            p.hindFootActive.value = 1.0
            p.pupilScale.value = 1.24
            p.headPitch.value = 0.55
            p.eyeGaze.x.value = 0.15; p.eyeGaze.y.value = 0.60
        }),
        ("6. Petting (Happy Closed Eyes)", { p in
            p.leftPaw.x.value = CatPhysics.mouseBaseCenter.x + 2
            p.leftPaw.y.value = CatPhysics.mouseBaseCenter.y - 3
            p.bodyShiftX.value = -7
            p.bodyTilt.value = -0.05
            p.headYaw.value = -0.25
            p.headTilt.value = -0.08
            p.earFold.value = 0.65
            for _ in 0..<10 {
                p.registerPetStroke(canvasPoint: CGPoint(x: 184, y: 120), delta: 16, isHead: true)
            }
            p.triggerKeyDown(.s)
            p.floatingKeycaps[0].age = 0.22
        })
    ]

    for (index, (label, configure)) in scenarios.enumerated() {
        let col = index % cols
        let row = index / cols
        let ox = CGFloat(col * cellW)
        let oy = CGFloat(row * cellH)

        let physics = CatPhysics()
        configure(physics)

        ctx.saveGState()
        ctx.translateBy(x: ox, y: oy)

        // Subtle panel divider
        ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.25).cgColor)
        ctx.setLineWidth(1.0)
        ctx.stroke(CGRect(x: 0.5, y: 0.5, width: CGFloat(cellW) - 1, height: CGFloat(cellH) - 1))

        CatRenderer.draw(in: ctx, physics: physics, showPermissionPill: false)

        // Label badge top-left
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        ctx.setFillColor(NSColor(calibratedWhite: 0.08, alpha: 0.72).cgColor)
        ctx.fill(CGRect(x: 8, y: 8, width: 215, height: 22))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSAttributedString(string: label, attributes: attrs).draw(at: CGPoint(x: 14, y: 11))
        NSGraphicsContext.restoreGraphicsState()

        ctx.restoreGState()
    }

    guard let cgImg = ctx.makeImage() else { return }
    let rep = NSBitmapImageRep(cgImage: cgImg)
    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: path))
    }
}

// MARK: - Live-Style Animated Demo Exporter (30fps frames -> GIF / MP4)

private func drawDemoBackdrop(in ctx: CGContext, width: CGFloat, height: CGFloat) {
    let cs = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.78, green: 0.80, blue: 0.77, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.62, green: 0.65, blue: 0.63, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: width, y: height), options: [])
    }
    // Soft subtle vignette / studio light glow behind cat
    let glowColors = [
        NSColor(calibratedWhite: 1.0, alpha: 0.22).cgColor,
        NSColor(calibratedWhite: 1.0, alpha: 0.0).cgColor
    ] as CFArray
    if let rad = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0, 1]) {
        let c = CGPoint(x: width * 0.5, y: height * 0.46)
        ctx.drawRadialGradient(rad, startCenter: c, startRadius: 10, endCenter: c, endRadius: width * 0.58, options: [])
    }
}

private func drawMacCursor(in ctx: CGContext, at pt: CGPoint, clicking: Bool) {
    ctx.saveGState()
    ctx.translateBy(x: pt.x, y: pt.y)
    if clicking {
        ctx.setFillColor(NSColor(calibratedRed: 0.79, green: 0.95, blue: 0.25, alpha: 0.45).cgColor)
        ctx.fillEllipse(in: CGRect(x: -11, y: -11, width: 22, height: 22))
    }
    let scale: CGFloat = clicking ? 0.90 : 1.0
    ctx.scaleBy(x: scale, y: scale)

    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 0, y: 0))
    arrow.addLine(to: CGPoint(x: 0, y: 18))
    arrow.addLine(to: CGPoint(x: 4.6, y: 14.2))
    arrow.addLine(to: CGPoint(x: 7.8, y: 20.5))
    arrow.addLine(to: CGPoint(x: 10.6, y: 19.2))
    arrow.addLine(to: CGPoint(x: 7.4, y: 12.8))
    arrow.addLine(to: CGPoint(x: 13.0, y: 12.8))
    arrow.closeSubpath()

    ctx.setFillColor(NSColor(calibratedWhite: 0.08, alpha: 1.0).cgColor)
    ctx.addPath(arrow)
    ctx.fillPath()
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(1.5)
    ctx.setLineJoin(.round)
    ctx.addPath(arrow)
    ctx.strokePath()
    ctx.restoreGState()
}

private func renderSequence(
    name: String,
    outRoot: String,
    durationSec: Double,
    fps: Int = 30,
    driver: (_ t: Double, _ dt: Double, _ physics: CatPhysics, _ state: inout ScriptedFrameInput, _ showCursor: inout Bool) -> Void
) {
    let dir = (outRoot as NSString).appendingPathComponent(name)
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

    let outW = 540
    let outH = 480
    let canvasW = CatPhysics.canvasSize.width   // 360
    let canvasH = CatPhysics.canvasSize.height  // 320
    let scaleX = CGFloat(outW) / canvasW
    let scaleY = CGFloat(outH) / canvasH

    // Virtual window frame in screen coordinates (origin at 0,0, width=360, height=320)
    let winFrame = CGRect(x: 0, y: 0, width: canvasW, height: canvasH)
    let physics = CatPhysics()

    var state = ScriptedFrameInput(
        now: 100.0,
        activeKeys: [],
        orderedKeys: [],
        mouseScreenPos: CGPoint(x: 184, y: 196),
        mouseVelocity: .zero,
        leftMouseDown: false,
        rightMouseDown: false,
        lastMouseMoveTime: 0,
        lastMouseClickTime: 0,
        lastKeyActivityTime: 0
    )

    let totalFrames = Int(durationSec * Double(fps))
    let subSteps = 2
    let subDt = 1.0 / Double(fps * subSteps)
    let cs = CGColorSpaceCreateDeviceRGB()

    for frameIdx in 0..<totalFrames {
        var showCursor = false
        for s in 0..<subSteps {
            let t = (Double(frameIdx) + Double(s) / Double(subSteps)) / Double(fps)
            state.now = 100.0 + t
            driver(t, subDt, physics, &state, &showCursor)
            physics.step(dt: CGFloat(subDt), windowFrameInScreen: winFrame, scripted: state)
        }

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { continue }

        ctx.translateBy(x: 0, y: CGFloat(outH))
        ctx.scaleBy(x: scaleX, y: -scaleY)

        drawDemoBackdrop(in: ctx, width: canvasW, height: canvasH)
        CatRenderer.draw(in: ctx, physics: physics, showPermissionPill: false)

        if showCursor {
            // Convert bottom-up virtual screen coords to top-down canvas coords
            let cPt = CGPoint(x: state.mouseScreenPos.x, y: canvasH - state.mouseScreenPos.y)
            drawMacCursor(in: ctx, at: cPt, clicking: state.leftMouseDown || state.rightMouseDown)
        }

        if let cgImg = ctx.makeImage() {
            let rep = NSBitmapImageRep(cgImage: cgImg)
            if let png = rep.representation(using: .png, properties: [:]) {
                let fn = String(format: "frame_%04d.png", frameIdx)
                try? png.write(to: URL(fileURLWithPath: (dir as NSString).appendingPathComponent(fn)))
            }
        }
    }
}

func renderAllLiveDemos(to outDir: String) {
    // Preserve user's saved themes; use classic iconic Xiaohongshu look for the demos
    let prevEye = CatSettings.shared.eyeTheme
    let prevKb = CatSettings.shared.keyboardTheme
    let prevBadges = CatSettings.shared.showKeyBadges
    let prevFoot = CatSettings.shared.footEasterEgg

    CatSettings.shared.eyeTheme = .neonChartreuse
    CatSettings.shared.keyboardTheme = .classicMilk
    CatSettings.shared.showKeyBadges = true
    CatSettings.shared.footEasterEgg = true

    defer {
        CatSettings.shared.eyeTheme = prevEye
        CatSettings.shared.keyboardTheme = prevKb
        CatSettings.shared.showKeyBadges = prevBadges
        CatSettings.shared.footEasterEgg = prevFoot
    }

    // 1. Typing animation (3.4s)
    let typingEvents: [(Double, Double, PhysicalKey)] = [
        (0.20, 0.36, .h), (0.38, 0.54, .e), (0.56, 0.72, .l), (0.74, 0.90, .l), (0.92, 1.08, .o),
        (1.14, 1.30, .space),
        (1.34, 1.50, .k), (1.52, 1.68, .u), (1.70, 1.86, .r), (1.88, 2.04, .o),
        (2.12, 2.28, .c), (2.30, 2.46, .a), (2.48, 2.64, .t), (2.70, 2.92, .enter)
    ]
    var firedTyping = Set<Int>()
    renderSequence(name: "01_typing", outRoot: outDir, durationSec: 3.4) { t, _, physics, state, showCursor in
        showCursor = false
        var active = Set<PhysicalKey>()
        var ordered: [PhysicalKey] = []
        for (idx, (t0, t1, key)) in typingEvents.enumerated() {
            if t >= t0 && t < t1 {
                active.insert(key)
                ordered.append(key)
                if !firedTyping.contains(idx) {
                    firedTyping.insert(idx)
                    state.lastKeyActivityTime = state.now
                    physics.triggerKeyDown(key, at: state.now)
                }
            }
        }
        state.activeKeys = active
        state.orderedKeys = ordered
    }

    // 2. Fast mouse waving -> 2.5D head turn + gradually dilating HUGE round boba hunting eyes! (4.4s)
    var prevMouse2 = CGPoint(x: 184, y: 270)
    renderSequence(name: "02_hunting", outRoot: outDir, durationSec: 4.4) { t, dt, _, state, showCursor in
        showCursor = true
        let mx: CGFloat
        let my: CGFloat
        let speedBoostMultiplier: CGFloat
        if t < 1.15 {
            // Smooth curious sweep left -> right above cat's head to showcase 2.5D head turning
            let p = t / 1.15
            mx = 184 + CGFloat(sin(p * .pi * 2.0)) * 138
            my = 278 + CGFloat(cos(p * .pi * 2.0)) * 18 // top of frame (canvas y ~24..60, never blocks face!)
            speedBoostMultiplier = 0.4 // gentle gaze first, slits stay narrow!
        } else if t < 3.25 {
            // Rapid laser-pointer figure-8 darting! Smoothly dilates pupils into HUGE round boba hunting eyes!
            let p = t - 1.15
            mx = 184 + CGFloat(sin(p * 11.5)) * 145
            my = 276 + CGFloat(sin(p * 23.0)) * 22
            speedBoostMultiplier = 2.6 // maps crisp virtual canvas motion to real-screen brisk mouse waving
        } else {
            // Cursor slows & stops -> pupils smoothly shrink back from big boba -> sleek slits!
            let p = min(1.0, (t - 3.25) / 1.15)
            let ease = CGFloat(1.0 - p)
            mx = 184 + CGFloat(sin(2.1 * 11.5)) * 145 * ease
            my = 276
            speedBoostMultiplier = 0.2
        }
        let cur = CGPoint(x: mx, y: my)
        let vx = (cur.x - prevMouse2.x) / CGFloat(dt) * speedBoostMultiplier
        let vy = (cur.y - prevMouse2.y) / CGFloat(dt) * speedBoostMultiplier
        prevMouse2 = cur
        state.mouseScreenPos = cur
        state.mouseVelocity = CGVector(dx: vx, dy: vy)
        if hypot(vx, vy) > 15 {
            state.lastMouseMoveTime = state.now
        }
        state.activeKeys = []
        state.orderedKeys = []
    }

    // 3. Simultaneous typing/gaming + dragging & clicking mouse! (4.0s)
    let comboEvents: [(Double, Double, PhysicalKey)] = [
        (0.25, 0.85, .w), (0.55, 1.15, .d),
        (1.25, 1.85, .a), (1.45, 1.90, .leftShift),
        (2.05, 2.70, .w), (2.15, 2.65, .leftShift), (2.25, 2.75, .space), // 3-key hind foot!
        (2.90, 3.25, .s), (3.15, 3.45, .f)
    ]
    var firedCombo = Set<Int>()
    var prevMouse3 = CGPoint(x: 85, y: 278)
    var prevClick3 = false
    renderSequence(name: "03_typing_and_mouse", outRoot: outDir, durationSec: 4.0) { t, dt, physics, state, showCursor in
        showCursor = true
        // Smooth active gaming mouse aiming & dragging cleanly in the upper sky (never overlapping face!)
        let mx = 180 + CGFloat(sin(t * 2.6)) * 135
        let my = 278 + CGFloat(sin(t * 4.2)) * 22
        let cur = CGPoint(x: mx, y: my)
        let vx = (cur.x - prevMouse3.x) / CGFloat(dt)
        let vy = (cur.y - prevMouse3.y) / CGFloat(dt)
        prevMouse3 = cur
        state.mouseScreenPos = cur
        state.mouseVelocity = CGVector(dx: vx * 0.45, dy: vy * 0.45) // purposeful aim, not frantic hunt
        state.lastMouseMoveTime = state.now

        let clicking = (t > 0.45 && t < 0.65) || (t > 1.55 && t < 1.85) || (t > 2.40 && t < 2.65)
        state.leftMouseDown = clicking
        if clicking != prevClick3 {
            prevClick3 = clicking
            if clicking { state.lastMouseClickTime = state.now }
            physics.triggerMouseClick(button: 0, isDown: clicking)
        }

        var active = Set<PhysicalKey>()
        var ordered: [PhysicalKey] = []
        for (idx, (t0, t1, key)) in comboEvents.enumerated() {
            if t >= t0 && t < t1 {
                active.insert(key)
                ordered.append(key)
                if !firedCombo.contains(idx) {
                    firedCombo.insert(idx)
                    state.lastKeyActivityTime = state.now
                    physics.triggerKeyDown(key, at: state.now)
                }
            }
        }
        state.activeKeys = active
        state.orderedKeys = ordered
    }
}

// MARK: - Custom Background Full Showcase Video (Black Cat -> Typing -> Hunting -> Petting -> Skin Switch -> Siamese!)

private func drawOpenHandCursor(in ctx: CGContext, at pt: CGPoint) {
    ctx.saveGState()
    ctx.translateBy(x: pt.x, y: pt.y)

    // Crisp minimal macOS-style open petting hand silhouette (white fill, dark charcoal stroke)
    let hand = CGMutablePath()
    // Palm base
    hand.addRoundedRect(in: CGRect(x: -7.5, y: -1.5, width: 15, height: 12), cornerWidth: 5.5, cornerHeight: 5.5)
    // Four fingers + thumb
    hand.addRoundedRect(in: CGRect(x: -7.2, y: -10.5, width: 3.3, height: 10.5), cornerWidth: 1.6, cornerHeight: 1.6)
    hand.addRoundedRect(in: CGRect(x: -3.4, y: -12.5, width: 3.4, height: 12.5), cornerWidth: 1.7, cornerHeight: 1.7)
    hand.addRoundedRect(in: CGRect(x: 0.5,  y: -12.0, width: 3.4, height: 12.0), cornerWidth: 1.7, cornerHeight: 1.7)
    hand.addRoundedRect(in: CGRect(x: 4.3,  y: -9.5,  width: 3.1, height: 9.8),  cornerWidth: 1.5, cornerHeight: 1.5)
    hand.addRoundedRect(in: CGRect(x: -11.0, y: -1.0, width: 4.8, height: 3.4), cornerWidth: 1.6, cornerHeight: 1.6)

    ctx.setFillColor(NSColor.white.cgColor)
    ctx.setStrokeColor(NSColor(calibratedWhite: 0.12, alpha: 1.0).cgColor)
    ctx.setLineWidth(1.5)
    ctx.addPath(hand)
    ctx.drawPath(using: .fillStroke)
    ctx.restoreGState()
}

private func drawToastPill(in ctx: CGContext, text: String, center: CGPoint, alpha: CGFloat, accent: NSColor) {
    guard alpha > 0.01 else { return }
    ctx.saveGState()
    ctx.setAlpha(alpha)

    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
        .foregroundColor: NSColor.white
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let sz = attrStr.size()
    let padX: CGFloat = 18
    let padY: CGFloat = 9
    let rect = CGRect(
        x: center.x - (sz.width * 0.5 + padX),
        y: center.y - (sz.height * 0.5 + padY),
        width: sz.width + padX * 2,
        height: sz.height + padY * 2
    )
    let path = CGPath(roundedRect: rect, cornerWidth: rect.height * 0.5, cornerHeight: rect.height * 0.5, transform: nil)

    ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.12, alpha: 0.88).cgColor)
    ctx.addPath(path)
    ctx.fillPath()

    ctx.setStrokeColor(accent.withAlphaComponent(0.9).cgColor)
    ctx.setLineWidth(1.6)
    ctx.addPath(path)
    ctx.strokePath()

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    attrStr.draw(at: CGPoint(x: center.x - sz.width * 0.5, y: center.y - sz.height * 0.5 - 0.5))
    NSGraphicsContext.restoreGraphicsState()

    ctx.restoreGState()
}

func renderCustomShowcaseVideo(bgPath: String, outDir: String) {
    try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

    guard let bgNSImage = NSImage(contentsOfFile: bgPath),
          let bgCGImage = bgNSImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        fputs("Failed to load background image: \(bgPath)\n", stderr)
        return
    }

    let prevCoat = CatSettings.shared.coatTheme
    let prevEye = CatSettings.shared.eyeTheme
    let prevKb = CatSettings.shared.keyboardTheme
    let prevBadges = CatSettings.shared.showKeyBadges
    let prevFoot = CatSettings.shared.footEasterEgg

    CatSettings.shared.coatTheme = .classicBlack
    CatSettings.shared.eyeTheme = .neonChartreuse
    CatSettings.shared.keyboardTheme = .classicMilk
    CatSettings.shared.showKeyBadges = true
    CatSettings.shared.footEasterEgg = true

    defer {
        CatSettings.shared.coatTheme = prevCoat
        CatSettings.shared.eyeTheme = prevEye
        CatSettings.shared.keyboardTheme = prevKb
        CatSettings.shared.showKeyBadges = prevBadges
        CatSettings.shared.footEasterEgg = prevFoot
    }

    // Output resolution matches uploaded background cleanly (even dims for H.264!)
    let outW = 1024
    let outH = 780
    let fps = 30
    let durationSec = 16.5
    let totalFrames = Int(durationSec * Double(fps))
    let subSteps = 2
    let subDt = 1.0 / Double(fps * subSteps)

    // Place the cat cleanly in the lower-right desktop region (scale 1.18 -> 424.8 x 377.6)
    let catScale: CGFloat = 1.18
    let catW = CatPhysics.canvasSize.width * catScale
    let catH = CatPhysics.canvasSize.height * catScale
    let catOriginX: CGFloat = CGFloat(outW) - catW - 18.0    // ~581
    let catOriginYTop: CGFloat = CGFloat(outH) - catH - 16.0 // ~386 (top-down canvas Y)

    // Virtual macOS bottom-up screen frame for eye/head tracking math
    let winFrameBottomUp = CGRect(
        x: catOriginX,
        y: CGFloat(outH) - (catOriginYTop + catH),
        width: catW,
        height: catH
    )

    let physics = CatPhysics()
    var state = ScriptedFrameInput(
        now: 100.0,
        activeKeys: [],
        orderedKeys: [],
        mouseScreenPos: CGPoint(x: 420, y: 460),
        mouseVelocity: .zero,
        leftMouseDown: false,
        rightMouseDown: false,
        lastMouseMoveTime: 0,
        lastMouseClickTime: 0,
        lastKeyActivityTime: 0
    )

    // Act 1 (0.2s - 3.2s): Black Cat typing burst
    let act1Keys: [(Double, Double, PhysicalKey)] = [
        (0.25, 0.43, .l), (0.45, 0.63, .i), (0.65, 0.83, .f), (0.85, 1.03, .e),
        (1.08, 1.26, .space),
        (1.30, 1.48, .k), (1.50, 1.68, .l), (1.70, 1.88, .i), (1.90, 2.08, .n), (2.10, 2.28, .e),
        (2.36, 2.58, .enter), (2.68, 2.90, .a), (2.82, 3.05, .s)
    ]
    // Act 5a (10.6s - 12.8s): Siamese multitasking (mouse drag + WASD + 3-key hind foot!)
    let act5Keys: [(Double, Double, PhysicalKey)] = [
        (10.65, 11.15, .w), (10.90, 11.40, .d),
        (11.45, 11.95, .a), (11.60, 12.00, .leftShift),
        (12.05, 12.65, .w), (12.12, 12.60, .leftShift), (12.20, 12.70, .space)
    ]
    var firedAct1 = Set<Int>()
    var firedAct5 = Set<Int>()
    var switchedToSiamese = false

    // Track screen-space cursor (top-down for easy choreography, converted to bottom-up for physics)
    var prevCursorTop = CGPoint(x: 360, y: 310)
    var prevPetCanvasPt: CGPoint? = nil
    var prevClick = false

    let cs = CGColorSpaceCreateDeviceRGB()

    for frameIdx in 0..<totalFrames {
        var cursorTop = prevCursorTop
        var cursorVisible = false
        var cursorIsHand = false
        var toastText: String? = nil
        var toastAlpha: CGFloat = 0
        var skinBurstProgress: CGFloat = -1 // 0..1 right at 9.5s

        for s in 0..<subSteps {
            let t = (Double(frameIdx) + Double(s) / Double(subSteps)) / Double(fps)
            state.now = 100.0 + t

            var active = Set<PhysicalKey>()
            var ordered: [PhysicalKey] = []
            var clicking = false
            var speedMult: CGFloat = 1.0

            // --- ACT 1 (0.0 - 3.3s): Black Cat Typing ---
            if t < 3.3 {
                cursorVisible = false
                cursorTop = CGPoint(x: 420, y: 340)
                for (idx, (t0, t1, k)) in act1Keys.enumerated() {
                    if t >= t0 && t < t1 {
                        active.insert(k)
                        ordered.append(k)
                        if !firedAct1.contains(idx) {
                            firedAct1.insert(idx)
                            state.lastKeyActivityTime = state.now
                            physics.triggerKeyDown(k, at: state.now)
                        }
                    }
                }
            }
            // --- ACT 2 (3.3 - 6.9s): Mouse Follow (2.5D Head Turn) + Rapid Waving (Hunting Boba Eyes!) ---
            else if t < 6.9 {
                cursorVisible = true
                if t < 4.5 {
                    // Graceful sweep over K-line chart to showcase 2.5D head tracking
                    let p = (t - 3.3) / 1.2
                    cursorTop = CGPoint(
                        x: 420 + CGFloat(sin(p * .pi * 1.6)) * 280,
                        y: 260 - CGFloat(cos(p * .pi * 1.6)) * 120
                    )
                    speedMult = 0.35
                } else if t < 6.2 {
                    // Rapid laser-pointer darting across upper-left/mid chart -> FULL BOBA HUNTING EYES!
                    let p = t - 4.5
                    cursorTop = CGPoint(
                        x: 430 + CGFloat(sin(p * 12.5)) * 290,
                        y: 210 + CGFloat(sin(p * 25.0)) * 75
                    )
                    speedMult = 2.0
                } else {
                    // Ease gently toward the cat's head to prepare for petting
                    let p = CGFloat((t - 6.2) / 0.7)
                    let targetX = catOriginX + 184 * catScale
                    let targetY = catOriginYTop + 115 * catScale
                    cursorTop = CGPoint(
                        x: 430 + (targetX - 430) * p,
                        y: 210 + (targetY - 210) * p
                    )
                    speedMult = 0.25
                }
            }
            // --- ACT 3 (6.9 - 9.3s): Petting Black Cat's Head -> Happy Closed Lime Eyes! ---
            else if t < 9.3 {
                cursorVisible = true
                cursorIsHand = true
                let p = t - 6.9
                let headCanvasX: CGFloat = 184 + CGFloat(sin(p * 7.2)) * 26
                let headCanvasY: CGFloat = 114 + CGFloat(cos(p * 14.4)) * 7
                cursorTop = CGPoint(
                    x: catOriginX + headCanvasX * catScale,
                    y: catOriginYTop + headCanvasY * catScale
                )
                let curPetPt = CGPoint(x: headCanvasX, y: headCanvasY)
                if let prev = prevPetCanvasPt {
                    let d = hypot(curPetPt.x - prev.x, curPetPt.y - prev.y)
                    if d > 0.4 {
                        physics.registerPetStroke(canvasPoint: curPetPt, delta: d * 1.35, isHead: true, at: state.now)
                    }
                }
                prevPetCanvasPt = curPetPt
                speedMult = 0.15
            }
            // --- ACT 4 (9.3 - 10.6s): Skin Switch -> 挖煤暹罗猫! ---
            else if t < 10.6 {
                prevPetCanvasPt = nil
                cursorVisible = true
                let p = t - 9.3
                cursorTop = CGPoint(x: 470, y: 300)
                speedMult = 0.1
                if t >= 9.6 && !switchedToSiamese {
                    switchedToSiamese = true
                    CatSettings.shared.coatTheme = .siamese
                    CatSettings.shared.eyeTheme = .siameseBlue
                    physics.bodySquash.velocity -= 2.2
                    physics.earTwitch.velocity += 5.0
                }
                if t >= 9.45 && t <= 10.55 {
                    skinBurstProgress = CGFloat(max(0, min(1, (t - 9.6) / 0.6)))
                    toastText = L("🐱 切换皮肤：挖煤暹罗猫", "🐱 Skin: Siamese Cat", "🐱 Скин: сиамский кот")
                    let fadeIn = min(1.0, (t - 9.45) / 0.18)
                    let fadeOut = min(1.0, (10.55 - t) / 0.22)
                    toastAlpha = CGFloat(min(fadeIn, fadeOut))
                }
                _ = p
            }
            // --- ACT 5a (10.6 - 12.8s): Siamese Multitasking (Dragging Mouse + WASD + 3-Key Foot!) ---
            else if t < 12.8 {
                cursorVisible = true
                let p = t - 10.6
                cursorTop = CGPoint(
                    x: 340 + CGFloat(sin(p * 3.1)) * 220,
                    y: 250 + CGFloat(cos(p * 4.4)) * 95
                )
                speedMult = 0.32
                clicking = (p > 0.3 && p < 0.65) || (p > 1.25 && p < 1.65)

                for (idx, (t0, t1, k)) in act5Keys.enumerated() {
                    if t >= t0 && t < t1 {
                        active.insert(k)
                        ordered.append(k)
                        if !firedAct5.contains(idx) {
                            firedAct5.insert(idx)
                            state.lastKeyActivityTime = state.now
                            physics.triggerKeyDown(k, at: state.now)
                        }
                    }
                }
            }
            // --- ACT 5b (12.8 - 14.7s): Siamese Hunting Mode (Huge Sapphire-Ring Boba Eyes!) ---
            else if t < 14.7 {
                cursorVisible = true
                let p = t - 12.8
                if p < 1.35 {
                    cursorTop = CGPoint(
                        x: 420 + CGFloat(sin(p * 13.0)) * 295,
                        y: 200 + CGFloat(sin(p * 26.0)) * 70
                    )
                    speedMult = 2.1
                } else {
                    let q = CGFloat((p - 1.35) / 0.55)
                    let targetX = catOriginX + 184 * catScale
                    let targetY = catOriginYTop + 114 * catScale
                    cursorTop = CGPoint(
                        x: 420 + (targetX - 420) * q,
                        y: 200 + (targetY - 200) * q
                    )
                    speedMult = 0.2
                }
            }
            // --- ACT 5c (14.7 - 16.5s): Petting Siamese Head -> Happy Closed Blue Eyes! ---
            else {
                cursorVisible = true
                cursorIsHand = true
                let p = t - 14.7
                let headCanvasX: CGFloat = 184 + CGFloat(sin(p * 7.0)) * 25
                let headCanvasY: CGFloat = 114 + CGFloat(cos(p * 14.0)) * 6
                cursorTop = CGPoint(
                    x: catOriginX + headCanvasX * catScale,
                    y: catOriginYTop + headCanvasY * catScale
                )
                let curPetPt = CGPoint(x: headCanvasX, y: headCanvasY)
                if let prev = prevPetCanvasPt {
                    let d = hypot(curPetPt.x - prev.x, curPetPt.y - prev.y)
                    if d > 0.4 {
                        physics.registerPetStroke(canvasPoint: curPetPt, delta: d * 1.35, isHead: true, at: state.now)
                    }
                }
                prevPetCanvasPt = curPetPt
                speedMult = 0.12
            }

            // Convert top-down cursor -> bottom-up macOS screen coords & velocity
            let vx = (cursorTop.x - prevCursorTop.x) / CGFloat(subDt) * speedMult
            let vy = -(cursorTop.y - prevCursorTop.y) / CGFloat(subDt) * speedMult
            prevCursorTop = cursorTop

            state.mouseScreenPos = CGPoint(x: cursorTop.x, y: CGFloat(outH) - cursorTop.y)
            state.mouseVelocity = CGVector(dx: vx, dy: vy)
            if cursorVisible && hypot(vx, vy) > 12 {
                state.lastMouseMoveTime = state.now
            }

            state.leftMouseDown = clicking
            if clicking != prevClick {
                prevClick = clicking
                if clicking { state.lastMouseClickTime = state.now }
                physics.triggerMouseClick(button: 0, isDown: clicking)
            }

            state.activeKeys = active
            state.orderedKeys = ordered

            physics.step(dt: CGFloat(subDt), windowFrameInScreen: winFrameBottomUp, scripted: state)
        }

        // Render composited frame (User's K-Line Screenshot + Live Cat + Cursor + Skin Toast)
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { continue }

        // 1. Draw background image cleanly right-side-up (CGContext default is bottom-up)
        ctx.draw(bgCGImage, in: CGRect(x: 0, y: 0, width: outW, height: outH))

        // 2. Flip to top-down coordinates for CatRenderer & overlays
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(outH))
        ctx.scaleBy(x: 1.0, y: -1.0)

        // Draw Cat in lower-right desktop area
        ctx.saveGState()
        ctx.translateBy(x: catOriginX, y: catOriginYTop)
        ctx.scaleBy(x: catScale, y: catScale)
        CatRenderer.draw(in: ctx, physics: physics, showPermissionPill: false)
        ctx.restoreGState()

        // Magical ring pop right at skin switch moment
        if skinBurstProgress > 0 && skinBurstProgress < 1 {
            let center = CGPoint(x: catOriginX + 184 * catScale, y: catOriginYTop + 175 * catScale)
            let radius = 40 + skinBurstProgress * 130
            let alpha = (1.0 - skinBurstProgress) * 0.65
            ctx.saveGState()
            ctx.setStrokeColor(EyeColorTheme.siameseBlue.primaryColor.withAlphaComponent(alpha).cgColor)
            ctx.setLineWidth(4.0 * (1.0 - skinBurstProgress))
            ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            ctx.restoreGState()
        }

        // Skin-switch translucent macOS toast pill above the cat
        if let text = toastText, toastAlpha > 0.01 {
            drawToastPill(
                in: ctx,
                text: text,
                center: CGPoint(x: catOriginX + 184 * catScale, y: catOriginYTop + 26),
                alpha: toastAlpha,
                accent: EyeColorTheme.siameseBlue.primaryColor
            )
        }

        // Realistic cursor (arrow or open petting hand!)
        if cursorVisible {
            if cursorIsHand {
                drawOpenHandCursor(in: ctx, at: cursorTop)
            } else {
                drawMacCursor(in: ctx, at: cursorTop, clicking: state.leftMouseDown)
            }
        }

        ctx.restoreGState()

        if let cgImg = ctx.makeImage() {
            let rep = NSBitmapImageRep(cgImage: cgImg)
            if let png = rep.representation(using: .png, properties: [:]) {
                let fn = String(format: "frame_%04d.png", frameIdx)
                try? png.write(to: URL(fileURLWithPath: (outDir as NSString).appendingPathComponent(fn)))
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// 豆包（办公模式）· 2026-12-15：DawnUI 套件下所有扁平按钮都有按下回弹与悬停变色
MPDawnPress.shared.install()
// 豆包（办公模式）· 2026-12-16：液态玻璃皮肤下所有扁平按钮都有按下凝胶回弹与悬停提亮
MPGlassPress.shared.install()
app.run()
