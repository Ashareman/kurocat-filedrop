//
//  MPSkin.swift
//  思维宫殿 · 皮肤模板
//
//  豆包（办公模式）· 2026-12-11 新增
//
//  一套模板 = 一组 token（颜色 / 圆角 / 窗口底板 / 浮窗样式）。
//  思维宫殿（MPG / EHT 两套 token）和待办窗口（猫身待办卡片、结论弹窗、快速存待办）都只读
//  MPSkin.active，所以后台切换模板时它们一起变。
//  Windows 端可把同一套 token 映射到 LiquidGlass-Vue 的 CSS 变量。
//

import AppKit

/// 组件套件：同一组 token 下面，交互组件（按钮 / 页签 / 开关 / 勾选 / 输入）用哪一套画法
/// 豆包（办公模式）· 2026-12-15：新增 DawnUI 套件（见 MPDawn.swift）
enum MPKit {
    case glass   // 液态玻璃：胶囊、白底、虹彩描边、柔和投影
    case dawn    // DawnUI：近黑砖块、细线、按下回弹、虫伸缩页签
}

struct MPSTemplate {
    let id: String
    let name: String
    let isDark: Bool

    // 文案
    let text: NSColor
    let text2: NSColor
    let text3: NSColor
    let dim: NSColor
    // 面
    let card: NSColor
    let cardHi: NSColor
    let pill: NSColor
    let well: NSColor
    let hair: NSColor
    let line: NSColor
    let line2: NSColor
    // 强调色
    let accent: NSColor
    let accentSoft: NSColor
    let green: NSColor
    let cyan: NSColor
    let amber: NSColor
    let red: NSColor
    let violet: NSColor
    let iri: [NSColor]
    // 圆角
    let rSmall: CGFloat
    let rCard: CGFloat
    let rBig: CGFloat
    // 组件
    let buttonFill: NSColor
    let buttonFillHi: NSColor
    let buttonStroke: NSColor
    let inputFill: NSColor
    let bar: NSColor
    let field: NSColor
    let rimInner: NSColor
    let rowHover: NSColor
    let shadow: Float
    // 窗口底板
    let glassTint: NSColor
    let backdropTint: NSColor
    let backdropMaterial: NSVisualEffectView.Material
    // 浮窗（待办卡片 / 结论弹窗 / 快速存待办）
    let panelFill: NSColor
    let panelStroke: NSColor
    let panelRadius: CGFloat
    let onAccent: NSColor
    /// 组件套件（默认液态玻璃）
    var kit: MPKit = .glass

    static func hex(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }
}

extension MPSTemplate {
    /// 豆包（办公模式）· 2026-12-14：待办预览用的不透明底色 —— 跟 panelFill 同一个颜色，只是不再透出背后的东西
    var panelSolid: NSColor { panelFill.withAlphaComponent(1) }

    /// 液态玻璃 · 浅色（LiquidGlass-Vue 的默认观感，也是出厂设置）
    static let glassLight = MPSTemplate(
        id: "glass-light", name: "液态玻璃 · 浅色", isDark: false,
        text: hex(0x11, 0x18, 0x27), text2: hex(0x4b, 0x55, 0x63),
        text3: hex(0x8b, 0x94, 0xa3), dim: hex(0xb6, 0xbd, 0xc8),
        // 豆包（办公模式）· 2026-12-16：底板从乳白换成彩色极光后，卡片 / 按钮的白度各提一档，
        // 免得在彩色底上发灰（参考项目里浅色页的玻璃是 85% 白）
        card: NSColor(white: 1, alpha: 0.72), cardHi: NSColor(white: 1, alpha: 0.88),
        pill: NSColor(white: 1, alpha: 0.94), well: NSColor(white: 0, alpha: 0.05),
        hair: NSColor(white: 1, alpha: 0.85), line: NSColor(white: 0, alpha: 0.08),
        line2: NSColor(white: 0, alpha: 0.15),
        accent: hex(0x4f, 0x6b, 0xf5), accentSoft: hex(0x4f, 0x6b, 0xf5, 0.12),
        green: hex(0x0f, 0x9d, 0x6e), cyan: hex(0x0e, 0x93, 0xc4), amber: hex(0xd9, 0x86, 0x1b),
        red: hex(0xdc, 0x4c, 0x3e), violet: hex(0x7c, 0x5c, 0xf0),
        iri: [hex(0x7f, 0xe3, 0xff), hex(0xa9, 0xa0, 0xff), hex(0xff, 0xc5, 0x8a)],
        rSmall: 9, rCard: 16, rBig: 24,
        buttonFill: NSColor(white: 1, alpha: 0.68), buttonFillHi: NSColor(white: 1, alpha: 0.92),
        buttonStroke: NSColor(white: 0, alpha: 0.10), inputFill: NSColor(white: 1, alpha: 0.68),
        bar: NSColor(white: 1, alpha: 0.40), field: NSColor(white: 1, alpha: 0.80),
        rimInner: NSColor(white: 1, alpha: 0.75), rowHover: NSColor(white: 0, alpha: 0.05),
        shadow: 0.10,
        glassTint: NSColor(white: 1, alpha: 0.22), backdropTint: NSColor(white: 1, alpha: 0.46),
        backdropMaterial: .sidebar,
        panelFill: NSColor(white: 1, alpha: 0.97), panelStroke: NSColor(white: 0, alpha: 0.10),
        panelRadius: 18, onAccent: NSColor.white)

    /// 液态玻璃 · 深色（同一套玻璃，底换成深色）
    static let glassDark = MPSTemplate(
        id: "glass-dark", name: "液态玻璃 · 深色", isDark: true,
        text: NSColor(white: 1, alpha: 0.94), text2: NSColor(white: 1, alpha: 0.66),
        text3: NSColor(white: 1, alpha: 0.42), dim: NSColor(white: 1, alpha: 0.26),
        card: NSColor(white: 1, alpha: 0.09), cardHi: NSColor(white: 1, alpha: 0.15),
        pill: NSColor(white: 1, alpha: 0.20), well: NSColor(white: 0, alpha: 0.28),
        hair: NSColor(white: 1, alpha: 0.16), line: NSColor(white: 1, alpha: 0.10),
        line2: NSColor(white: 1, alpha: 0.18),
        accent: hex(0x8b, 0x9b, 0xff), accentSoft: hex(0x8b, 0x9b, 0xff, 0.20),
        green: hex(0x34, 0xd3, 0x99), cyan: hex(0x38, 0xbd, 0xf8), amber: hex(0xfb, 0xbf, 0x24),
        red: hex(0xf8, 0x71, 0x71), violet: hex(0xa7, 0x8b, 0xfa),
        iri: [hex(0x7f, 0xe3, 0xff), hex(0xa9, 0xa0, 0xff), hex(0xff, 0xc5, 0x8a)],
        rSmall: 9, rCard: 16, rBig: 24,
        buttonFill: NSColor(white: 1, alpha: 0.12), buttonFillHi: NSColor(white: 1, alpha: 0.22),
        buttonStroke: NSColor(white: 1, alpha: 0.16), inputFill: NSColor(white: 1, alpha: 0.12),
        bar: NSColor(white: 0, alpha: 0.30), field: NSColor(white: 1, alpha: 0.10),
        rimInner: NSColor(white: 1, alpha: 0.22), rowHover: NSColor(white: 1, alpha: 0.08),
        shadow: 0.28,
        glassTint: NSColor(white: 0, alpha: 0.30), backdropTint: NSColor(white: 0, alpha: 0.42),
        backdropMaterial: .hudWindow,
        panelFill: NSColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: 0.97),
        panelStroke: NSColor(white: 1, alpha: 0.12),
        panelRadius: 18, onAccent: hex(0x0b, 0x0d, 0x11))

    /// DawnUI · 仪器（github.com/csuyincs-creator/dawnui 的近黑仪器风：砖块、细线、唯一强调色橙）
    /// 豆包（办公模式）· 2026-12-15：新增。取值全部来自 DawnUI 的 kit.css / site.css；
    /// 底板与卡片一律不透明、没有投影；按钮 / 页签 / 开关 / 勾选 / 输入的画法见 MPDawn.swift。
    static let dawn = MPSTemplate(
        id: "dawn", name: "DawnUI · 仪器", isDark: true,
        text: hex(0xe8, 0xe8, 0xe8), text2: hex(0xb0, 0xb0, 0xb0),
        text3: hex(0x8a, 0x8a, 0x8a), dim: hex(0x6e, 0x6e, 0x6e),
        card: hex(0x17, 0x17, 0x17), cardHi: hex(0x1d, 0x1d, 0x1d),
        pill: hex(0x25, 0x25, 0x25), well: hex(0x11, 0x11, 0x11),
        hair: hex(0x34, 0x34, 0x34), line: hex(0x27, 0x27, 0x27),
        line2: hex(0x34, 0x34, 0x34),
        accent: hex(0xfe, 0x4d, 0x00), accentSoft: hex(0xfe, 0x4d, 0x00, 0.16),
        green: hex(0x22, 0xc5, 0x5e), cyan: hex(0x6f, 0xb6, 0xd9), amber: hex(0xff, 0xb2, 0x1e),
        red: hex(0xef, 0x44, 0x44), violet: hex(0xa7, 0x8b, 0xfa),
        iri: [hex(0x34, 0x34, 0x34)],
        rSmall: 6, rCard: 10, rBig: 14,
        buttonFill: hex(0x25, 0x25, 0x25), buttonFillHi: hex(0x2f, 0x2f, 0x2f),
        buttonStroke: hex(0x4a, 0x4a, 0x4a), inputFill: hex(0x17, 0x17, 0x17),
        bar: hex(0x0f, 0x0f, 0x10), field: hex(0x1d, 0x1d, 0x1d),
        rimInner: hex(0x2a, 0x2a, 0x2e), rowHover: hex(0x22, 0x22, 0x22),
        shadow: 0,
        glassTint: NSColor.clear, backdropTint: hex(0x0a, 0x0a, 0x0a),
        backdropMaterial: .windowBackground,
        panelFill: hex(0x17, 0x17, 0x17), panelStroke: hex(0x34, 0x34, 0x34),
        panelRadius: 12, onAccent: hex(0x11, 0x11, 0x11),
        kit: .dawn)
}

enum MPSkin {
    static let all: [MPSTemplate] = [.glassLight, .glassDark, .dawn]
    static let defaultsKey = "MP.skinTemplate"

    private static var cached: MPSTemplate?

    /// 自检 / 截图用：只在本进程里临时指定模板，不写盘
    static var override: String? {
        didSet { cached = nil }
    }

    /// 当前模板（读一次记住，换模板时清掉）
    static var active: MPSTemplate {
        if let c = cached { return c }
        let id = override ?? UserDefaults.standard.string(forKey: defaultsKey) ?? all[0].id
        let t = all.first { $0.id == id } ?? all[0]
        cached = t
        return t
    }

    /// 后台换模板：写进设置并广播，宫殿与待办窗口各自重画
    static func set(_ id: String) {
        guard let t = all.first(where: { $0.id == id }) else { return }
        UserDefaults.standard.set(t.id, forKey: defaultsKey)
        cached = nil
        NotificationCenter.default.post(name: .mpSkinChanged, object: nil)
        FD.log("皮肤模板 → \(t.name)")
    }
}

extension Notification.Name {
    static let mpSkinChanged = Notification.Name("MPSkinChanged")
}
