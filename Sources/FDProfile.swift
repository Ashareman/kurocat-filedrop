//
//  FDProfile.swift
//  用户画像：首次启动引导 + 右键菜单 / 设置入口。
//  填完落两处：~/.filedrop/profile.json（程序自己读）与知识库里的一篇笔记（固化成个人风格）。
//  所有字段都可留空；空的不会进笔记，也不会进模型提示词。
//
//  豆包（办公模式）· 2026-12-09 新增
//

import AppKit

// MARK: - 数据

struct FDProfileData {
    // 基本信息
    var name = ""            // 姓名
    var enName = ""          // 英文名 / 花名
    var employeeNo = ""      // 工号
    var email = ""           // 邮箱
    var city = ""            // 办公地点

    // 组织架构
    var dept1 = ""           // 一级部门
    var dept2 = ""           // 二级部门
    var dept3 = ""           // 三级部门
    var jobTitle = ""        // 岗位
    var jobLevel = ""        // 职级
    var manager = ""         // 直接上级

    // 职业信息（5 项）
    var productLines = ""    // ① 负责的产品线 / 模组
    var customers = ""       // ② 主要客户 / 行业
    var techDomains = ""     // ③ 核心技术域 / 专长
    var tools = ""           // ④ 常用工具
    var focus = ""           // ⑤ 当前工作重点

    // 期望与目标
    var expect = ""          // 希望工具帮到你什么
    var learnKind = ""       // 学习目标类型：语言 / 编程 / 工具 / 其他
    var learnGoal = ""       // 学习目标
    var learnDeadline = ""   // 期限

    var updatedAt = ""       // ISO8601
    var saved = false        // true = 点过保存；false = 点过「以后再说」

    /// 字段名 → 取值，存盘与读取都用它，省得手写两遍
    var fields: [(key: String, value: String)] {
        [
            ("name", name), ("enName", enName), ("employeeNo", employeeNo),
            ("email", email), ("city", city),
            ("dept1", dept1), ("dept2", dept2), ("dept3", dept3),
            ("jobTitle", jobTitle), ("jobLevel", jobLevel), ("manager", manager),
            ("productLines", productLines), ("customers", customers),
            ("techDomains", techDomains), ("tools", tools), ("focus", focus),
            ("expect", expect), ("learnKind", learnKind),
            ("learnGoal", learnGoal), ("learnDeadline", learnDeadline)
        ]
    }

    var isEmpty: Bool { fields.allSatisfy { $0.value.trimmed.isEmpty } }

    init() {}

    /// 容错读取：缺哪个键就用空串，不因为少字段整个画像读不出来
    init(dict: [String: Any]) {
        func s(_ k: String) -> String { (dict[k] as? String)?.trimmed ?? "" }
        name = s("name"); enName = s("enName"); employeeNo = s("employeeNo")
        email = s("email"); city = s("city")
        dept1 = s("dept1"); dept2 = s("dept2"); dept3 = s("dept3")
        jobTitle = s("jobTitle"); jobLevel = s("jobLevel"); manager = s("manager")
        productLines = s("productLines"); customers = s("customers")
        techDomains = s("techDomains"); tools = s("tools"); focus = s("focus")
        expect = s("expect"); learnKind = s("learnKind")
        learnGoal = s("learnGoal"); learnDeadline = s("learnDeadline")
        updatedAt = s("updatedAt")
        saved = (dict["saved"] as? Bool) ?? false
    }

    func toDict() -> [String: Any] {
        var d: [String: Any] = [:]
        for f in fields { d[f.key] = f.value }
        d["updatedAt"] = updatedAt
        d["saved"] = saved
        return d
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// 表格单元格里不能有换行和竖线
    var cell: String {
        trimmed
            .replacingOccurrences(of: "|", with: "｜")
            .replacingOccurrences(of: "\n", with: " ")
    }
    /// 提示词里压成一行；每行末尾的标点去掉再用「；」接，避免出现「，；」
    var oneLine: String {
        trimmed
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { s -> String in
                var t = s
                while let l = t.last, "，、；,;。".contains(l) { t.removeLast() }
                return t
            }
            .filter { !$0.isEmpty }
            .joined(separator: "；")
    }
}

// MARK: - 存取

enum FDProfile {

    /// 画像落盘位置。`FILEDROP_PROFILE` 只给测试用，指向别处就不会动真实画像。
    static var file: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_PROFILE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        return FD.state.appendingPathComponent("profile.json")
    }

    /// 部门候选表；`~/.filedrop/org.json` 不存在时写一份默认的（可自己改）
    static var orgFile: URL { FD.state.appendingPathComponent("org.json") }

    /// 知识库里的画像笔记。文件名固定，换名字不会留下旧文件。
    static var noteURL: URL {
        FD.vault.appendingPathComponent("95_管理/用户画像/笔记-用户画像.md")
    }

    static func load() -> FDProfileData {
        guard let d = try? Data(contentsOf: file),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            return FDProfileData()
        }
        return FDProfileData(dict: o)
    }

    @discardableResult
    static func save(_ p: FDProfileData) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = try? JSONSerialization.data(withJSONObject: p.toDict(),
                                                  options: [.prettyPrinted, .sortedKeys]) else { return false }
        do {
            try d.write(to: file, options: .atomic)
            return true
        } catch {
            FD.log("画像保存失败：\(error.localizedDescription)")
            return false
        }
    }

    /// 第一次启动：还没写过 profile.json（保存或点「以后再说」都会写）
    static var needsOnboarding: Bool {
        !FileManager.default.fileExists(atPath: file.path)
    }

    // MARK: 部门候选

    static let defaultOrg: [String: Any] = [
        "company": "深圳市广和通无线股份有限公司",
        "source": "2026-12-09 由飞书群名称确认；当前账号的通讯录权限读不到部门名称与层级，层级关系未核实。直接改本文件即可补充。",
        "updated": "2026-12-09",
        "departments": [
            "营销中心 Marketing & Sales Center",
            "客户技术支持部 Customer Technical Support Dept.",
            "中国区客户技术支持部 Domestic Customer Technical Support Dept.",
            "大客户支持部 Key Account Support Department"
        ],
        "product_lines": ["SOC 智能模组", "MTC", "MBB", "AIC AI 算力模组"],
        "product_lines_source": "知识库 95_管理/归档规范 第 1 节的四条产品线"
    ]

    static func org() -> [String: Any] {
        let fm = FileManager.default
        if let d = try? Data(contentsOf: orgFile),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            return o
        }
        try? fm.createDirectory(at: orgFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: defaultOrg,
                                              options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: orgFile, options: .atomic)
        }
        return defaultOrg
    }

    static func orgList(_ key: String) -> [String] {
        (org()[key] as? [String]) ?? []
    }

    // MARK: 个人风格（喂给模型的口径）

    /// 空画像返回空串，调用方直接拼进 prompt 即可
    static func stylePrompt(_ p: FDProfileData? = nil) -> String {
        let p = p ?? load()
        var lines: [String] = []
        func add(_ k: String, _ v: String) {
            let t = v.oneLine
            if !t.isEmpty { lines.append("- \(k)：\(t)") }
        }
        let n = p.name.trimmed, e = p.enName.trimmed
        add("姓名", n.isEmpty ? e : (e.isEmpty ? n : "\(n)（\(e)）"))
        add("部门", [p.dept1, p.dept2, p.dept3].filter { !$0.trimmed.isEmpty }.joined(separator: " / "))
        add("岗位", [p.jobTitle, p.jobLevel].filter { !$0.trimmed.isEmpty }.joined(separator: " · "))
        add("负责产品线", p.productLines)
        add("主要客户/行业", p.customers)
        add("技术专长", p.techDomains)
        add("常用工具", p.tools)
        add("当前重点", p.focus)
        add("希望工具帮忙", p.expect)
        add("学习目标", [p.learnKind, p.learnGoal,
                         p.learnDeadline.trimmed.isEmpty ? "" : "期限 \(p.learnDeadline.trimmed)"]
            .filter { !$0.trimmed.isEmpty }.joined(separator: " · "))
        guard !lines.isEmpty else { return "" }
        return "【用户画像】回答时据此调整口径、举例和详略，不要复述这一段：\n" + lines.joined(separator: "\n")
    }

    // MARK: 写进知识库

    static func today() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df.string(from: Date())
    }

    /// 把画像写成知识库笔记；返回写出的路径，失败返回 nil。
    /// 正文物案整体重写，「变更记录」只追加，不动别人留下的行。
    @discardableResult
    static func writeNote(_ p: FDProfileData) -> URL? {
        let fm = FileManager.default
        let url = noteURL
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let old = try? String(contentsOf: url, encoding: .utf8)
        var history: [String] = []
        if let old, let r = old.range(of: "## 变更记录") {
            for line in old[r.upperBound...].split(separator: "\n") {
                let s = line.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("- ") { history.append(s) }
            }
        }
        history.append("- \(today())｜KuroCat（用户画像）｜" + (old == nil ? "首次生成" : "更新画像"))

        let md = noteMarkdown(p, history: history)
        do {
            try md.write(to: url, atomically: true, encoding: .utf8)
            FD.log("画像已写进知识库：\(url.path)")
            return url
        } catch {
            FD.log("画像写知识库失败：\(error.localizedDescription)")
            return nil
        }
    }

    static func noteMarkdown(_ p: FDProfileData, history: [String]) -> String {
        let who = p.name.trimmed.isEmpty ? "未填姓名" : p.name.trimmed
        var out = "---\n"
        out += "title: 用户画像 · \(who)\n"
        out += "type: 用户画像\n"
        out += "tags:\n  - 管理/用户画像\n"
        out += "status: 已确认\n"
        out += "author: KuroCat（用户画像）\n"
        out += "updated_by: KuroCat（用户画像）\n"
        out += "updated: \(today())\n"
        out += "---\n\n"
        out += "# 用户画像 · \(who)\n\n"
        out += "> 本篇正文由 KuroCat 的「个人画像」面板自动生成，保存画像时会整体重写；手写补充请另建笔记双链过来。\n"
        out += "> 「变更记录」只追加、不改写（规则见根目录 AGENTS.md）。所有字段都可留空，空项不显示。\n\n"

        if p.isEmpty {
            out += "_还没有填任何内容。在 KuroCat 右键菜单里打开「个人画像」补上。_\n\n"
        } else {
            var basic: [(String, String)] = []
            func put(_ list: inout [(String, String)], _ k: String, _ v: String) {
                if !v.trimmed.isEmpty { list.append((k, v.cell)) }
            }
            put(&basic, "姓名", p.name)
            put(&basic, "英文名 / 花名", p.enName)
            put(&basic, "工号", p.employeeNo)
            put(&basic, "邮箱", p.email)
            put(&basic, "办公地点", p.city)
            if !basic.isEmpty {
                out += "## 基本信息\n\n| 项 | 内容 |\n| --- | --- |\n"
                for r in basic { out += "| \(r.0) | \(r.1) |\n" }
                out += "\n"
            }

            var orgRows: [(String, String)] = []
            put(&orgRows, "一级部门", p.dept1)
            put(&orgRows, "二级部门", p.dept2)
            put(&orgRows, "三级部门", p.dept3)
            put(&orgRows, "岗位", p.jobTitle)
            put(&orgRows, "职级", p.jobLevel)
            put(&orgRows, "直接上级", p.manager)
            if !orgRows.isEmpty {
                out += "## 组织架构\n\n| 项 | 内容 |\n| --- | --- |\n"
                for r in orgRows { out += "| \(r.0) | \(r.1) |\n" }
                out += "\n"
            }

            let career: [(String, String)] = [
                ("负责的产品线 / 模组", p.productLines),
                ("主要客户 / 行业", p.customers),
                ("核心技术域 / 专长", p.techDomains),
                ("常用工具", p.tools),
                ("当前工作重点", p.focus)
            ].filter { !$0.1.trimmed.isEmpty }
            if !career.isEmpty {
                out += "## 职业信息\n\n"
                for (i, r) in career.enumerated() { out += "\(i + 1). \(r.0)：\(r.1.cell)\n" }
                out += "\n"
            }

            if !p.expect.trimmed.isEmpty {
                out += "## 希望工具帮到我\n\n\(p.expect.trimmed)\n\n"
            }

            let learn: [(String, String)] = [
                ("类型", p.learnKind), ("目标", p.learnGoal), ("期限", p.learnDeadline)
            ].filter { !$0.1.trimmed.isEmpty }
            if !learn.isEmpty {
                out += "## 学习目标\n\n"
                for r in learn { out += "- \(r.0)：\(r.1.cell)\n" }
                out += "\n"
            }

            let style = stylePrompt(p)
            if !style.isEmpty {
                out += "## 个人风格（喂给模型的口径）\n\n```\n\(style)\n```\n\n"
            }
        }

        out += "## 变更记录\n\n"
        out += history.joined(separator: "\n") + "\n"
        return out
    }
}

// MARK: - 画像窗口

final class FDProfileWindowController: NSWindowController, NSWindowDelegate, NSComboBoxDataSource, NSComboBoxDelegate {

    static let shared = FDProfileWindowController()

    /// 保存 / 跳过后的回执，AppDelegate 拿去弹猫头 toast
    var onSaved: ((String) -> Void)?

    private var firstRun = false
    private var handled = false      // 保存 / 跳过 / 取消都算处理过，关闭时不再补写
    private var controls: [String: NSControl] = [:]
    private var expectView: NSTextView?
    private var suggestions: [Int: [String]] = [:]

    private let winW: CGFloat = 640
    private let winH: CGFloat = 700
    private let fieldW: CGFloat = 420
    private let labelW: CGFloat = 150

    private init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: winW, height: winH),
                           styleMask: [.titled, .closable],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = FDTheme.bg
        win.titlebarAppearsTransparent = true
        super.init(window: win)
        win.delegate = self
        win.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func windowWillClose(_ notification: Notification) {
        // 首次引导里直接点红叉或「取消」：记一笔，下次启动不再弹
        if firstRun, !handled, FDProfile.needsOnboarding {
            markSkipped()
        }
        // 关掉就释放控件，别让十几个输入框一直挂在内存里
        controls.removeAll()
        suggestions.removeAll()
        expectView = nil
        window?.contentView = nil
    }

    private func markSkipped() {
        var p = FDProfile.load()
        p.updatedAt = ISO8601DateFormatter().string(from: Date())
        p.saved = false
        FDProfile.save(p)
        FD.log("画像：首次引导被跳过")
    }

    func present(firstRun: Bool) {
        self.firstRun = firstRun
        self.handled = false
        build()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// 命令行截图用：KuroCat --profile-shot /tmp/p.png
    func debugShot(to path: String) {
        present(firstRun: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let v = self?.window?.contentView,
                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                try? d.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    // MARK: 搭界面

    private func build() {
        guard let win = window else { return }
        controls.removeAll()
        suggestions.removeAll()
        expectView = nil

        let p = FDProfile.load()
        let depts = FDProfile.orgList("departments")
        let lines = FDProfile.orgList("product_lines")
        win.title = firstRun ? "先认识一下你（都可以不填）" : "个人画像"
        win.backgroundColor = FDTheme.bg

        let root = NSView(frame: NSRect(x: 0, y: 0, width: winW, height: winH))
        root.wantsLayer = true
        root.layer?.backgroundColor = FDTheme.bg.cgColor

        let title = NSTextField(labelWithString: firstRun ? "先认识一下你" : "个人画像")
        title.font = FDTheme.font(18, .semibold)
        title.textColor = FDTheme.text
        title.translatesAutoresizingMaskIntoConstraints = false

        let sub = NSTextField(wrappingLabelWithString:
            "填了会固化成你的个人风格写进知识库，猫回答问题、举例时按这个口径来。所有项都可以不填，之后在右键菜单「个人画像」里随时改。")
        sub.font = FDTheme.font(12)
        sub.textColor = FDTheme.text2
        sub.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack

        func header(_ text: String) {
            let l = NSTextField(labelWithString: text)
            l.font = FDTheme.font(13, .semibold)
            l.textColor = FDTheme.accent
            stack.addArrangedSubview(l)
            stack.setCustomSpacing(14, after: l)
        }
        func hint(_ text: String) {
            let l = NSTextField(wrappingLabelWithString: text)
            l.font = FDTheme.font(11)
            l.textColor = FDTheme.text3
            l.translatesAutoresizingMaskIntoConstraints = false
            l.widthAnchor.constraint(equalToConstant: labelW + fieldW).isActive = true
            stack.addArrangedSubview(l)
        }
        func row(_ text: String, _ control: NSView) {
            let l = NSTextField(labelWithString: text)
            l.font = FDTheme.font(13)
            l.textColor = FDTheme.text2
            l.translatesAutoresizingMaskIntoConstraints = false
            l.widthAnchor.constraint(equalToConstant: labelW).isActive = true
            let h = NSStackView(views: [l, control])
            h.orientation = .horizontal
            h.alignment = .centerY
            h.spacing = 10
            stack.addArrangedSubview(h)
        }

        header("基本信息")
        row("姓名", text("name", p.name, "如：钟创桂"))
        row("英文名 / 花名", text("enName", p.enName, "如：Horace"))
        row("工号", text("employeeNo", p.employeeNo, "选填"))
        row("邮箱", text("email", p.email, "选填"))
        row("办公地点", text("city", p.city, "如：广东省/深圳市"))

        header("组织架构")
        hint("部门可以下拉选，也可以直接打字；下拉里没有的以你打的为准。")
        row("一级部门", combo("dept1", p.dept1, depts, tag: 1))
        row("二级部门", combo("dept2", p.dept2, depts, tag: 2))
        row("三级部门", combo("dept3", p.dept3, depts, tag: 3))
        row("岗位", text("jobTitle", p.jobTitle, "如：FAE 现场应用工程师"))
        row("职级", text("jobLevel", p.jobLevel, "选填"))
        row("直接上级", text("manager", p.manager, "选填"))

        header("职业信息")
        row("① 负责的产品线 / 模组", combo("productLines", p.productLines, lines, tag: 4))
        row("② 主要客户 / 行业", text("customers", p.customers, "如：POS 支付、车载、欧洲运营商"))
        row("③ 核心技术域 / 专长", text("techDomains", p.techDomains, "如：射频天线、认证合规、协议栈"))
        row("④ 常用工具", text("tools", p.tools, "如：adb、QXDM、示波器、Python、Obsidian"))
        row("⑤ 当前工作重点", text("focus", p.focus, "如：把 BBPOS 的认证资料补齐"))

        header("希望工具帮到我")
        row("", expectBox(p.expect))

        header("学习目标")
        row("类型", popup("learnKind", p.learnKind, ["（不设）", "语言", "编程", "工具", "其他"]))
        row("目标", text("learnGoal", p.learnGoal, "如：能用英语开客户周会 / 学会用 Python 处理日志"))
        row("期限", text("learnDeadline", p.learnDeadline, "如：2027-03"))

        let later = NSButton(title: "以后再说", target: self, action: #selector(laterTapped))
        later.isHidden = !firstRun
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        let save = NSButton(title: "保存", target: self, action: #selector(saveTapped))
        save.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        let footer = NSStackView(views: [later, spacer, cancel, save])
        footer.orientation = .horizontal
        footer.spacing = 10
        footer.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(title)
        root.addSubview(sub)
        root.addSubview(scroll)
        root.addSubview(footer)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            sub.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            sub.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            footer.heightAnchor.constraint(equalToConstant: 30),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor)
        ])

        win.contentView = root
    }

    private func text(_ key: String, _ value: String, _ placeholder: String) -> NSTextField {
        let f = NSTextField()
        f.stringValue = value
        f.placeholderString = placeholder
        f.font = FDTheme.font(13)
        f.textColor = FDTheme.text
        f.focusRingType = .none
        f.translatesAutoresizingMaskIntoConstraints = false
        f.widthAnchor.constraint(equalToConstant: fieldW).isActive = true
        f.heightAnchor.constraint(equalToConstant: 26).isActive = true
        controls[key] = f
        return f
    }

    private func combo(_ key: String, _ value: String, _ items: [String], tag: Int) -> NSComboBox {
        let c = NSComboBox()
        c.usesDataSource = true
        c.dataSource = self
        c.delegate = self
        c.completes = true
        c.numberOfVisibleItems = 8
        c.stringValue = value
        c.font = FDTheme.font(13)
        c.textColor = FDTheme.text
        c.focusRingType = .none
        c.tag = tag
        c.translatesAutoresizingMaskIntoConstraints = false
        c.widthAnchor.constraint(equalToConstant: fieldW).isActive = true
        c.heightAnchor.constraint(equalToConstant: 26).isActive = true
        suggestions[tag] = items
        controls[key] = c
        return c
    }

    private func popup(_ key: String, _ value: String, _ items: [String]) -> NSPopUpButton {
        let b = NSPopUpButton()
        b.addItems(withTitles: items)
        b.selectItem(withTitle: value.isEmpty ? items[0] : value)
        b.font = FDTheme.font(13)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 160).isActive = true
        controls[key] = b
        return b
    }

    private func expectBox(_ value: String) -> NSView {
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: fieldW, height: 64))
        tv.isRichText = false
        tv.isEditable = true
        tv.font = FDTheme.font(13)
        tv.textColor = FDTheme.text
        tv.backgroundColor = FDTheme.raised
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: fieldW, height: .greatestFiniteMagnitude)
        tv.string = value

        let sv = NSScrollView()
        sv.documentView = tv
        sv.hasVerticalScroller = true
        sv.borderType = .bezelBorder
        sv.translatesAutoresizingMaskIntoConstraints = false
        sv.widthAnchor.constraint(equalToConstant: fieldW).isActive = true
        sv.heightAnchor.constraint(equalToConstant: 64).isActive = true
        expectView = tv
        return sv
    }

    // MARK: NSComboBoxDataSource

    func numberOfItems(in comboBox: NSComboBox) -> Int {
        suggestions[comboBox.tag]?.count ?? 0
    }

    func comboBox(_ comboBox: NSComboBox, objectValueForItemAt index: Int) -> Any? {
        guard let l = suggestions[comboBox.tag], index >= 0, index < l.count else { return nil }
        return l[index]
    }

    func comboBox(_ comboBox: NSComboBox, completedString string: String) -> String? {
        guard let l = suggestions[comboBox.tag] else { return nil }
        let lower = string.lowercased()
        return l.first { $0.lowercased().hasPrefix(lower) && $0 != string }
    }

    // MARK: 动作

    private func collect() -> FDProfileData {
        var p = FDProfile.load()
        func s(_ k: String) -> String {
            guard let c = controls[k] else { return "" }
            if let f = c as? NSTextField { return f.stringValue.trimmed }
            if let cb = c as? NSComboBox { return cb.stringValue.trimmed }
            if let pb = c as? NSPopUpButton {
                let t = pb.titleOfSelectedItem ?? ""
                return t.hasPrefix("（") ? "" : t
            }
            return ""
        }
        p.name = s("name"); p.enName = s("enName")
        p.employeeNo = s("employeeNo"); p.email = s("email"); p.city = s("city")
        p.dept1 = s("dept1"); p.dept2 = s("dept2"); p.dept3 = s("dept3")
        p.jobTitle = s("jobTitle"); p.jobLevel = s("jobLevel"); p.manager = s("manager")
        p.productLines = s("productLines"); p.customers = s("customers")
        p.techDomains = s("techDomains"); p.tools = s("tools"); p.focus = s("focus")
        p.learnKind = s("learnKind"); p.learnGoal = s("learnGoal"); p.learnDeadline = s("learnDeadline")
        p.expect = expectView?.string.trimmed ?? ""
        return p
    }

    @objc private func saveTapped() {
        handled = true
        var p = collect()
        p.updatedAt = ISO8601DateFormatter().string(from: Date())
        p.saved = true
        FDProfile.save(p)
        let note = FDProfile.writeNote(p)
        close()
        onSaved?(note == nil ? "画像已保存，但知识库没写进去（看日志）" : "画像已保存 · 已写进知识库")
    }

    @objc private func laterTapped() {
        handled = true
        markSkipped()
        close()
        onSaved?("以后再说 · 右键猫 → 个人画像 随时补")
    }

    @objc private func cancelTapped() {
        handled = true
        if firstRun { markSkipped() }
        close()
    }
}
