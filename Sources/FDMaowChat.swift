//
//  FDMaowChat.swift
//  MAOWCHAT 匿名聊天室：猫端入口。
//  数据层（多维表格）和妙搭搭建规格已经建好；妙搭应用本身在妙搭里搭，搭好把网址填进来。
//
//  豆包（办公模式）· 2026-12-10 新增
//

import AppKit

enum FDMaowChat {

    /// 豆包（办公模式）· 2026-12-10：为本机建的「MAOWCHAT 匿名聊天室」多维表格与搭建规格
    static let baseURL = "https://jq7qlkhaskb.feishu.cn/base/Lbaobg6HvaoE1Ps8KsycWTatn6g"
    static let specURL = "https://jq7qlkhaskb.feishu.cn/file/KFArbZioyomHdXxIl1Ncgy67n4d"

    private static var sec: [String: Any] { FDLark.section("maowchat") }

    /// 妙搭应用网址；空 = 还没搭
    static var url: String {
        get { (sec["url"] as? String) ?? "" }
        set { FDLark.setSection("maowchat", ["url": newValue.lkTrim]) }
    }

    static var isReady: Bool { !url.isEmpty }

    /// 打开聊天室；还没搭好返回 false
    @discardableResult
    static func open() -> Bool {
        guard let u = URL(string: url), !url.isEmpty else { return false }
        return NSWorkspace.shared.open(u)
    }

    static func openBase() { if let u = URL(string: baseURL) { NSWorkspace.shared.open(u) } }
    static func openSpec() { if let u = URL(string: specURL) { NSWorkspace.shared.open(u) } }

    /// 给妙搭的提示词（完整版在搭建规格第 6 节）
    static let prompt = """
    做一个公司内部匿名聊天室网页应用，名字叫 MAOWCHAT，深色主题（背景 #101217，强调色琥珀 #E39B3F，圆角 12px）。不需要登录。

    数据用下面五张表，字段名保持一致：
    - 房间（房间名、房间ID、简介、状态、排序）
    - 马甲（马甲名、马甲ID、关联房间、头像色、状态）
    - 消息（内容、消息ID、关联房间、关联马甲、回复、类型、点赞数、状态、创建时间）
    - 点赞（标识、关联消息、关联马甲）
    - 举报（举报单号、关联消息、关联马甲、原因、补充说明、状态）

    页面：
    1. 房间列表：只显示状态为开放或维护中的房间，按排序升序；顶部有规则入口。
    2. 聊天页：消息气泡显示头像色圆点、马甲名、时间、内容、点赞数和举报按钮，支持回复；只显示状态为正常的消息，按创建时间排序。
    3. 规则页。

    马甲：在浏览器 localStorage 里生成并保存一个随机马甲ID（m- 加 8 位随机十六进制）；进入房间时如果没有马甲，就随机生成一个猫猫名字（形容词 + 猫 + #四位随机数）和头像色并保存；马甲状态为封禁时只能看不能发。

    发消息：内容 1 到 500 字，同一马甲 10 秒最多 3 条；命中手机号、邮箱或敏感词时状态写「待审核」并提示需要审核，否则写「正常」。

    点赞：标识 = 马甲ID:消息ID，已有则删除，没有则新增；点赞数读消息表的公式字段。

    举报：同一马甲对同一消息只能举报一次，提交时状态写「待处理」。

    首页放六条规则：1 不登录、不记身份；2 马甲随机生成，只存在浏览器里；3 删掉浏览器数据就失去马甲；4 管理员看得到内容，看不到马甲背后是谁；5 不要发真实姓名、客户名、公司名、序列号和未公开信息；6 每条消息都能举报，被屏蔽的消息所有人看不到。
    """

    static func copyPrompt() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(prompt, forType: .string)
    }
}
