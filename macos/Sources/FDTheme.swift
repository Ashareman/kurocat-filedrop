//  设计 token：与 filedrop/DESIGN.md 对应。
//  任何界面颜色都必须从这里取，不许在别处写死。

import AppKit

enum FDTheme {
    // 中性
    static let bg      = NSColor(srgbRed: 0.043, green: 0.051, blue: 0.067, alpha: 1)   // #0B0D11
    static let panel   = NSColor(srgbRed: 0.078, green: 0.090, blue: 0.110, alpha: 1)   // #14171C
    static let raised  = NSColor(srgbRed: 0.114, green: 0.129, blue: 0.157, alpha: 1)   // #1D2128
    static let stroke  = NSColor(white: 1, alpha: 0.09)

    static let text    = NSColor(white: 1, alpha: 0.92)
    static let text2   = NSColor(white: 1, alpha: 0.62)
    static let text3   = NSColor(white: 1, alpha: 0.38)

    // 唯一强调色：猫琥珀
    static let accent      = NSColor(srgbRed: 0.890, green: 0.608, blue: 0.247, alpha: 1) // #E39B3F
    static let accentSoft  = NSColor(srgbRed: 0.890, green: 0.608, blue: 0.247, alpha: 0.18)

    // 语义
    static let ok      = NSColor(srgbRed: 0.239, green: 0.863, blue: 0.518, alpha: 1)    // #3DDC84
    static let warn    = NSColor(srgbRed: 0.910, green: 0.639, blue: 0.239, alpha: 1)    // #E8A33D
    static let danger  = NSColor(srgbRed: 0.949, green: 0.427, blue: 0.427, alpha: 1)    // #F26D6D

    // 字体
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    /// 分类色：7 个，饱和度压到 55–65%，冷灰底上不跳
    static let folders: [NSColor] = [
        NSColor(srgbRed: 0.36, green: 0.66, blue: 0.64, alpha: 1),   // 青灰
        NSColor(srgbRed: 0.46, green: 0.58, blue: 0.76, alpha: 1),   // 雾蓝
        NSColor(srgbRed: 0.62, green: 0.50, blue: 0.72, alpha: 1),   // 灰紫
        NSColor(srgbRed: 0.82, green: 0.62, blue: 0.42, alpha: 1),   // 陶土
        NSColor(srgbRed: 0.72, green: 0.72, blue: 0.44, alpha: 1),   // 橄榄
        NSColor(srgbRed: 0.50, green: 0.72, blue: 0.56, alpha: 1),   // 灰绿
        NSColor(srgbRed: 0.76, green: 0.52, blue: 0.56, alpha: 1),   // 玫瑰灰
        NSColor(srgbRed: 0.56, green: 0.60, blue: 0.66, alpha: 1),   // 中性
    ]

    static func folderColor(_ i: Int) -> NSColor {
        folders[((i % folders.count) + folders.count) % folders.count]
    }

    // 圆角与间距
    static let rSmall: CGFloat = 6
    static let rCard: CGFloat = 10
    static let rBig: CGFloat = 14
}
