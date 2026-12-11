//  塔罗牌风格的牌桌与牌：牌面（竖牌）/ 导图小牌（横牌）/ 金线连线 / 红缎桌布 / 金色立体边框。
//  豆包（办公模式）· 2026-12-11：拖拽后弹出的落位卡牌整体改成塔罗牌。
//  豆包（办公模式）· 2026-12-11：归类推演改成思维导图，节点是横放的小塔罗牌。
//  这里只负责「画」；导图的摆位、悬停与拖放在 FileDrop.swift 的 FDMapView 里。

import AppKit
import CoreImage

enum FDTarot {
    // MARK: 配色

    static let goldHi    = NSColor(srgbRed: 1.000, green: 0.945, blue: 0.720, alpha: 1)   // #FFF1B8
    static let gold      = NSColor(srgbRed: 0.886, green: 0.714, blue: 0.349, alpha: 1)   // #E2B659
    static let goldMid   = NSColor(srgbRed: 0.659, green: 0.467, blue: 0.122, alpha: 1)   // #A8771F
    static let goldLo    = NSColor(srgbRed: 0.420, green: 0.290, blue: 0.071, alpha: 1)   // #6B4A12
    static let goldDeep  = NSColor(srgbRed: 0.165, green: 0.086, blue: 0.012, alpha: 1)   // #2A1603
    static let cream     = NSColor(srgbRed: 0.984, green: 0.937, blue: 0.816, alpha: 1)   // #FBEFD0
    static let ink       = NSColor(srgbRed: 0.039, green: 0.043, blue: 0.102, alpha: 1)   // 牌面底：近黑的午夜蓝
    static let ink2      = NSColor(srgbRed: 0.110, green: 0.125, blue: 0.243, alpha: 1)   // 牌面顶：靛蓝
    static let plum      = NSColor(srgbRed: 0.345, green: 0.204, blue: 0.545, alpha: 1)   // 牌面的紫光
    static let crimson   = NSColor(srgbRed: 0.761, green: 0.094, blue: 0.184, alpha: 1)   // 缎带
    static let crimsonLo = NSColor(srgbRed: 0.451, green: 0.039, blue: 0.098, alpha: 1)

    static let textShadow: NSShadow = {
        let s = NSShadow()
        s.shadowColor = NSColor(white: 0, alpha: 0.75)
        s.shadowBlurRadius = 2
        s.shadowOffset = NSSize(width: 0, height: -1)
        return s
    }()

    static func goldGradient() -> NSGradient? {
        grad([goldHi, gold, goldMid, goldLo], [0, 0.32, 0.68, 1])
    }

    /// 带位置点的渐变（NSGradient 没有直接收位置点数组的构造器，走指定构造器）
    static func grad(_ colors: [NSColor], _ locs: [CGFloat]? = nil) -> NSGradient? {
        guard let locs, locs.count == colors.count, !colors.isEmpty else {
            return NSGradient(colors: colors)
        }
        return locs.withUnsafeBufferPointer { buf in
            NSGradient(colors: colors, atLocations: buf.baseAddress, colorSpace: .sRGB)
        }
    }

    // MARK: 字体与文字

    /// 衬线字体：中文用宋体，西文用 Didot / Baskerville；都没有就退回系统字体
    static func serif(_ size: CGFloat, bold: Bool = false, latin: Bool = false) -> NSFont {
        let names = latin
            ? (bold ? ["Didot-Bold", "Baskerville-Bold", "TimesNewRomanPS-BoldMT", "Georgia-Bold"]
                    : ["Didot", "Baskerville", "TimesNewRomanPSMT", "Georgia"])
            : (bold ? ["Songti SC Bold", "Songti SC", "STSongti-SC-Bold", "STSong", "SimSun"]
                    : ["Songti SC", "STSongti-SC-Regular", "STSong", "SimSun"])
        for n in names { if let f = NSFont(name: n, size: size) { return f } }
        return NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
    }

    static func roman(_ n: Int) -> String {
        let table = ["0", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X",
                     "XI", "XII", "XIII", "XIV", "XV", "XVI", "XVII", "XVIII", "XIX", "XX", "XXI"]
        return n >= 0 && n < table.count ? table[n] : "\(n)"
    }

    private static func centered(_ s: String, font: NSFont, color: NSColor, in r: NSRect) {
        guard !s.isEmpty else { return }
        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        ps.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: s, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: ps, .shadow: textShadow
        ]).draw(with: r, options: [.usesLineFragmentOrigin])
    }

    /// 按宽度把标题手动折成最多 maxLines 行（逐字量宽，放不下就在最后一行截断）。
    /// 系统对「西文 + 中文」混排常常整串不折，文件名又长，只能自己断
    static func wrap(_ s: String, font: NSFont, width: CGFloat, maxLines: Int) -> String {
        func w(_ t: String) -> CGFloat { (t as NSString).size(withAttributes: [.font: font]).width }
        var lines: [String] = []
        var cur = ""
        for ch in s {
            if ch == "\n" { lines.append(cur); cur = ""; continue }
            if cur.isEmpty || w(cur + String(ch)) <= width { cur += String(ch) }
            else { lines.append(cur); cur = String(ch) }
        }
        if !cur.isEmpty { lines.append(cur) }
        if lines.count > maxLines {
            lines = Array(lines.prefix(maxLines))
            var last = lines[maxLines - 1]
            while !last.isEmpty && w(last + "…") > width { last.removeLast() }
            lines[maxLines - 1] = last + "…"
        }
        return lines.joined(separator: "\n")
    }

    /// 在几个字号里挑第一个能完整放进 maxLines 行的；都放不下就用最小的那个
    static func fitted(_ s: String, sizes: [CGFloat], bold: Bool,
                       width: CGFloat, maxLines: Int) -> (String, CGFloat) {
        for sz in sizes {
            let t = wrap(s, font: serif(sz, bold: bold), width: width, maxLines: maxLines)
            if !t.contains("…") { return (t, sz) }
        }
        let sz = sizes.last ?? 11
        return (wrap(s, font: serif(sz, bold: bold), width: width, maxLines: maxLines), sz)
    }

    // MARK: 基础图形

    /// n 角星。rotation = 0 时第一个尖朝右
    static func star(_ c: NSPoint, outer: CGFloat, inner: CGFloat, points: Int,
                     rotation: CGFloat = 0) -> NSBezierPath {
        let p = NSBezierPath()
        for i in 0..<(points * 2) {
            let a = rotation + CGFloat(i) * .pi / CGFloat(points)
            let rad = i.isMultiple(of: 2) ? outer : inner
            let pt = NSPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad)
            if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
        }
        p.close()
        return p
    }

    /// NSBezierPath → CGPath（NSBezierPath.cgPath 要 macOS 14+，这里按元素自己拼，11.0 也能用）
    private static func cgPath(from path: NSBezierPath) -> CGPath? {
        let cg = CGMutablePath()
        var pts = [NSPoint](repeating: .zero, count: 3)
        for i in 0..<path.elementCount {
            switch path.element(at: i, associatedPoints: &pts) {
            case .moveTo: cg.move(to: pts[0])
            case .lineTo: cg.addLine(to: pts[0])
            case .curveTo, .cubicCurveTo:
                cg.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
            case .quadraticCurveTo:
                cg.addQuadCurve(to: pts[1], control: pts[0])
            case .closePath: cg.closeSubpath()
            @unknown default: break
            }
        }
        return cg
    }

    /// 用渐变描边：把路径换成「描边后的轮廓」当裁剪区，再按路径包围盒铺渐变
    static func stroke(_ path: NSBezierPath, _ g: NSGradient?, angle: CGFloat = -45, width: CGFloat) {
        guard let g, let cg = NSGraphicsContext.current?.cgContext, let p = cgPath(from: path) else { return }
        cg.saveGState()
        cg.beginPath()
        cg.addPath(p)
        cg.setLineWidth(width)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        cg.replacePathWithStrokedPath()
        cg.clip()
        g.draw(in: path.bounds, angle: angle)
        cg.restoreGState()
    }

    /// 只画光晕：实体挪到画面外，只留它的影子（阴影偏移按设备像素算，要乘当前缩放）
    static func glow(_ path: NSBezierPath, color: NSColor, radius: CGFloat, alpha: CGFloat) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let s = max(abs(cg.ctm.a), abs(cg.ctm.d), 1)
        let far: CGFloat = 4000
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: far * s), blur: radius * s,
                     color: color.withAlphaComponent(alpha).cgColor)
        cg.translateBy(x: 0, y: -far)
        color.setStroke()
        path.lineWidth = 2.5
        path.stroke()
        cg.restoreGState()
    }

    /// 圆角矩形周长上等距取点（从底边左端起，顺时针）
    static func perimeterPoints(_ r: NSRect, radius: CGFloat, spacing: CGFloat) -> [NSPoint] {
        var pts: [NSPoint] = []
        let rad = max(0.5, min(radius, r.width / 2, r.height / 2))
        let sw = r.width - 2 * rad, sh = r.height - 2 * rad
        let quarter = CGFloat.pi / 2 * rad
        let per = 2 * (sw + sh) + 4 * quarter
        let n = max(8, Int(per / spacing))
        let step = per / CGFloat(n)
        for i in 0..<n {
            var d = CGFloat(i) * step
            if d < sw { pts.append(NSPoint(x: r.minX + rad + d, y: r.minY)); continue }
            d -= sw
            if d < quarter {
                let a = -CGFloat.pi / 2 + d / rad
                pts.append(NSPoint(x: r.maxX - rad + cos(a) * rad, y: r.minY + rad + sin(a) * rad)); continue
            }
            d -= quarter
            if d < sh { pts.append(NSPoint(x: r.maxX, y: r.minY + rad + d)); continue }
            d -= sh
            if d < quarter {
                let a = d / rad
                pts.append(NSPoint(x: r.maxX - rad + cos(a) * rad, y: r.maxY - rad + sin(a) * rad)); continue
            }
            d -= quarter
            if d < sw { pts.append(NSPoint(x: r.maxX - rad - d, y: r.maxY)); continue }
            d -= sw
            if d < quarter {
                let a = CGFloat.pi / 2 + d / rad
                pts.append(NSPoint(x: r.minX + rad + cos(a) * rad, y: r.maxY - rad + sin(a) * rad)); continue
            }
            d -= quarter
            if d < sh { pts.append(NSPoint(x: r.minX, y: r.maxY - rad - d)); continue }
            d -= sh
            let a = CGFloat.pi + d / rad
            pts.append(NSPoint(x: r.minX + rad + cos(a) * rad, y: r.minY + rad + sin(a) * rad))
        }
        return pts
    }

    // MARK: 牌面

    static func drawFace(in r: NSRect, index: Int, title: String, caption: String,
                         recommended: Bool, hot: Bool, lifted: Bool, tint: NSColor,
                         titleSize: CGFloat = 11.5) {
        let rad: CGFloat = 9
        let body = NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad)

        // 光晕：推荐是金色柔光，拖入时更亮
        if hot { glow(body, color: goldHi, radius: 14, alpha: 0.95) }
        else if recommended { glow(body, color: gold, radius: 11, alpha: 0.8) }

        // 牌厚：底边露出的一条金色侧边
        let edge = NSBezierPath(roundedRect: r.offsetBy(dx: 0, dy: -2.6), xRadius: rad, yRadius: rad)
        if let g = grad([goldMid, goldLo, goldMid], [0, 0.5, 1]) {
            g.draw(in: edge, angle: 0)
        }

        // 牌面底色 + 顶部紫光 + 星点
        NSGraphicsContext.saveGraphicsState()
        body.addClip()
        if let g = grad([ink2, ink], [0, 1]) { g.draw(in: r, angle: -90) }
        if let g = grad([plum.withAlphaComponent(0.42), plum.withAlphaComponent(0)], [0, 1]) {
            g.draw(in: NSRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2), angle: -90)
        }
        var seed = UInt64(index &+ 1) &* 2654435761
        func rnd() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) % 1000) / 1000
        }
        for _ in 0..<14 {
            let x = r.minX + 8 + rnd() * (r.width - 16)
            let y = r.minY + r.height * 0.42 + rnd() * (r.height * 0.50)
            let s = 0.5 + rnd() * 0.9
            cream.withAlphaComponent(0.25 + rnd() * 0.5).setFill()
            NSBezierPath(ovalIn: NSRect(x: x - s / 2, y: y - s / 2, width: s, height: s)).fill()
        }
        if lifted {
            NSColor(white: 1, alpha: 0.05).setFill()
            r.fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // 外圈金边 + 内细线 + 四角星
        let outer = NSBezierPath(roundedRect: r.insetBy(dx: 3.2, dy: 3.2), xRadius: rad - 2.6, yRadius: rad - 2.6)
        stroke(outer, goldGradient(), angle: -45, width: 1.9)
        let inner = NSBezierPath(roundedRect: r.insetBy(dx: 6.6, dy: 6.6), xRadius: rad - 5, yRadius: rad - 5)
        gold.withAlphaComponent(0.55).setStroke()
        inner.lineWidth = 0.7
        inner.stroke()
        let ci = r.insetBy(dx: 11.5, dy: 11.5)
        gold.setFill()
        for p in [NSPoint(x: ci.minX, y: ci.minY), NSPoint(x: ci.maxX, y: ci.minY),
                  NSPoint(x: ci.minX, y: ci.maxY), NSPoint(x: ci.maxX, y: ci.maxY)] {
            star(p, outer: 3.4, inner: 1.2, points: 4, rotation: .pi / 2).fill()
        }

        // 顶部：罗马数字牌位 + 右上角类别宝石
        let cr = NSRect(x: r.midX - 12, y: r.maxY - 24, width: 24, height: 13.5)
        let cart = NSBezierPath(roundedRect: cr, xRadius: 3, yRadius: 3)
        NSColor(white: 0, alpha: 0.5).setFill()
        cart.fill()
        gold.setStroke()
        cart.lineWidth = 0.8
        cart.stroke()
        centered(roman(index + 1), font: serif(9.5, bold: true, latin: true), color: goldHi,
                 in: NSRect(x: cr.minX, y: cr.minY + 1.5, width: cr.width, height: cr.height - 2))

        let gc = NSPoint(x: r.maxX - 14, y: r.maxY - 17.2)
        let gem = NSBezierPath()
        gem.move(to: NSPoint(x: gc.x, y: gc.y + 4.2))
        gem.line(to: NSPoint(x: gc.x + 3.2, y: gc.y))
        gem.line(to: NSPoint(x: gc.x, y: gc.y - 4.2))
        gem.line(to: NSPoint(x: gc.x - 3.2, y: gc.y))
        gem.close()
        tint.setFill()
        gem.fill()
        gold.setStroke()
        gem.lineWidth = 0.7
        gem.stroke()
        NSColor(white: 1, alpha: 0.75).setFill()
        NSBezierPath(ovalIn: NSRect(x: gc.x - 1.6, y: gc.y + 0.6, width: 1.3, height: 1.3)).fill()

        // 中央：太阳纹章 + 首字
        let c = NSPoint(x: r.midX, y: r.minY + 96)
        let rays = NSBezierPath()
        let n = 16
        for i in 0..<n {
            let a = CGFloat(i) * 2 * .pi / CGFloat(n) + .pi / 2
            let w = .pi / CGFloat(n) * 0.55
            let ro: CGFloat = i.isMultiple(of: 2) ? 29.5 : 24.5
            let ri: CGFloat = 18.5
            rays.move(to: NSPoint(x: c.x + cos(a - w) * ri, y: c.y + sin(a - w) * ri))
            rays.line(to: NSPoint(x: c.x + cos(a) * ro, y: c.y + sin(a) * ro))
            rays.line(to: NSPoint(x: c.x + cos(a + w) * ri, y: c.y + sin(a + w) * ri))
            rays.close()
        }
        if let g = grad([goldHi, gold, goldMid], [0, 0.5, 1]) {
            NSGraphicsContext.saveGraphicsState()
            rays.addClip()
            g.draw(in: NSRect(x: c.x - 30, y: c.y - 30, width: 60, height: 60), angle: -90)
            NSGraphicsContext.restoreGraphicsState()
        }
        let disc = NSRect(x: c.x - 18.5, y: c.y - 18.5, width: 37, height: 37)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: disc).addClip()
        if let g = grad([tint.withAlphaComponent(0.55), tint.withAlphaComponent(0.16), ink], [0, 0.55, 1]) {
            g.draw(in: disc, relativeCenterPosition: NSPoint(x: 0, y: 0.25))
        }
        NSGraphicsContext.restoreGraphicsState()
        gold.setStroke()
        let ring = NSBezierPath(ovalIn: disc)
        ring.lineWidth = 1.5
        ring.stroke()
        goldHi.withAlphaComponent(0.6).setStroke()
        let ring2 = NSBezierPath(ovalIn: disc.insetBy(dx: 2.6, dy: 2.6))
        ring2.lineWidth = 0.6
        ring2.stroke()

        let first = String(title.prefix(1))
        let ff = serif(21, bold: true)
        let fw = (first as NSString).size(withAttributes: [.font: ff]).width
        NSAttributedString(string: first, attributes: [
            .font: ff, .foregroundColor: cream, .shadow: textShadow
        ]).draw(at: NSPoint(x: c.x - fw / 2, y: c.y - ff.pointSize * 0.36))

        // 标题横幅（最多两行）
        let bx0 = r.minX + 8, bx1 = r.maxX - 8
        let by0 = r.minY + 31, by1 = r.minY + 63
        let banner = NSBezierPath()
        banner.move(to: NSPoint(x: bx0, y: by1))
        banner.line(to: NSPoint(x: bx1, y: by1))
        banner.line(to: NSPoint(x: bx1 - 5, y: (by0 + by1) / 2))
        banner.line(to: NSPoint(x: bx1, y: by0))
        banner.line(to: NSPoint(x: bx0, y: by0))
        banner.line(to: NSPoint(x: bx0 + 5, y: (by0 + by1) / 2))
        banner.close()
        NSColor(white: 0, alpha: 0.38).setFill()
        banner.fill()
        gold.withAlphaComponent(0.6).setStroke()
        banner.lineWidth = 0.7
        banner.stroke()

        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        ps.lineBreakMode = .byTruncatingTail
        let ts = NSAttributedString(string: title, attributes: [
            .font: serif(titleSize, bold: true), .foregroundColor: cream, .paragraphStyle: ps
        ])
        let tw = bx1 - bx0 - 12
        let bs = ts.boundingRect(with: NSSize(width: tw, height: 32), options: [.usesLineFragmentOrigin])
        ts.draw(with: NSRect(x: r.midX - tw / 2, y: (by0 + by1) / 2 - bs.height / 2,
                             width: tw, height: bs.height + 1),
                options: [.usesLineFragmentOrigin])

        // 底部小字；拖入时换成「松手放这里」
        centered(hot ? "松手放这里" : caption,
                 font: FDTheme.font(9.5, hot ? .semibold : .regular),
                 color: hot ? goldHi : gold.withAlphaComponent(0.85),
                 in: NSRect(x: r.minX + 7, y: r.minY + 13.5, width: r.width - 14, height: 13))

        // 推荐缎带：压在牌顶边上
        if recommended {
            let cx = r.midX, cy = r.maxY - 3.5
            let w: CGFloat = 21, h: CGFloat = 6.5
            let rb = NSBezierPath()
            rb.move(to: NSPoint(x: cx - w, y: cy + h))
            rb.line(to: NSPoint(x: cx + w, y: cy + h))
            rb.line(to: NSPoint(x: cx + w - 4, y: cy))
            rb.line(to: NSPoint(x: cx + w, y: cy - h))
            rb.line(to: NSPoint(x: cx - w, y: cy - h))
            rb.line(to: NSPoint(x: cx - w + 4, y: cy))
            rb.close()
            if let g = grad([crimson, crimsonLo], [0, 1]) { g.draw(in: rb, angle: -90) }
            gold.setStroke()
            rb.lineWidth = 0.8
            rb.stroke()
            centered("推荐", font: FDTheme.font(8.5, .bold), color: goldHi,
                     in: NSRect(x: cx - w + 4, y: cy - h + 2, width: (w - 4) * 2, height: h * 2 - 3))
        }

        // 拖入：整张牌提亮 + 亮金粗边
        if hot {
            NSColor(srgbRed: 1, green: 0.9, blue: 0.55, alpha: 0.10).setFill()
            body.fill()
            goldHi.setStroke()
            body.lineWidth = 2.4
            body.stroke()
        }
    }

    // MARK: - 导图小牌（横牌）

    /// 导图上的一个节点：一张横放的小塔罗牌。左边太阳纹章 + 首字，右边一行标题
    static func drawPlaque(in r: NSRect, title: String, recommended: Bool,
                           hot: Bool, onRoute: Bool, tint: NSColor, emblem: String? = nil) {
        let rad: CGFloat = 7
        let body = NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad)

        // 落在桌布上的影子
        let sh = NSShadow()
        sh.shadowColor = NSColor(white: 0, alpha: 0.65)
        sh.shadowBlurRadius = 5
        sh.shadowOffset = NSSize(width: 0, height: -2.5)
        NSGraphicsContext.saveGraphicsState()
        sh.set()
        NSColor(white: 0, alpha: 0.5).setFill()
        body.fill()
        NSGraphicsContext.restoreGraphicsState()

        // 光晕：路线上的节点泛金光，拖入时最亮
        if hot { glow(body, color: goldHi, radius: 12, alpha: 0.95) }
        else if onRoute || recommended { glow(body, color: gold, radius: 8, alpha: onRoute ? 0.7 : 0.5) }

        // 牌厚：底边露出的一条金色侧边
        let edge = NSBezierPath(roundedRect: r.offsetBy(dx: 0, dy: -1.8), xRadius: rad, yRadius: rad)
        if let g = grad([goldMid, goldLo, goldMid], [0, 0.5, 1]) { g.draw(in: edge, angle: 0) }

        // 牌面：午夜蓝 + 左半边紫光
        NSGraphicsContext.saveGraphicsState()
        body.addClip()
        if let g = grad([ink2, ink], [0, 1]) { g.draw(in: r, angle: -90) }
        if let g = grad([plum.withAlphaComponent(0.5), plum.withAlphaComponent(0)], [0, 1]) {
            g.draw(in: NSRect(x: r.minX, y: r.minY, width: r.width * 0.6, height: r.height), angle: 0)
        }
        NSGraphicsContext.restoreGraphicsState()

        // 金边 + 内细线 + 四角星
        let outer = NSBezierPath(roundedRect: r.insetBy(dx: 2.2, dy: 2.2), xRadius: rad - 1.8, yRadius: rad - 1.8)
        stroke(outer, goldGradient(), angle: -45, width: hot ? 2.3 : (onRoute ? 1.8 : 1.4))
        let inner = NSBezierPath(roundedRect: r.insetBy(dx: 4.4, dy: 4.4), xRadius: rad - 3.6, yRadius: rad - 3.6)
        gold.withAlphaComponent(onRoute ? 0.75 : 0.45).setStroke()
        inner.lineWidth = 0.6
        inner.stroke()
        let ci = r.insetBy(dx: 7.4, dy: 7.4)
        gold.setFill()
        for p in [NSPoint(x: ci.minX, y: ci.minY), NSPoint(x: ci.maxX, y: ci.minY),
                  NSPoint(x: ci.minX, y: ci.maxY), NSPoint(x: ci.maxX, y: ci.maxY)] {
            star(p, outer: 2.1, inner: 0.75, points: 4, rotation: .pi / 2).fill()
        }

        // 左侧：太阳纹章 + 首字
        let c = NSPoint(x: r.minX + 17, y: r.midY)
        let rays = NSBezierPath()
        let n = 12
        for i in 0..<n {
            let a = CGFloat(i) * 2 * .pi / CGFloat(n) + .pi / 2
            let w = .pi / CGFloat(n) * 0.55
            let ro: CGFloat = i.isMultiple(of: 2) ? 10.6 : 8.8
            let ri: CGFloat = 6.6
            rays.move(to: NSPoint(x: c.x + cos(a - w) * ri, y: c.y + sin(a - w) * ri))
            rays.line(to: NSPoint(x: c.x + cos(a) * ro, y: c.y + sin(a) * ro))
            rays.line(to: NSPoint(x: c.x + cos(a + w) * ri, y: c.y + sin(a + w) * ri))
            rays.close()
        }
        if let g = grad([goldHi, gold, goldMid], [0, 0.5, 1]) {
            NSGraphicsContext.saveGraphicsState()
            rays.addClip()
            g.draw(in: NSRect(x: c.x - 11, y: c.y - 11, width: 22, height: 22), angle: -90)
            NSGraphicsContext.restoreGraphicsState()
        }
        let disc = NSRect(x: c.x - 6.8, y: c.y - 6.8, width: 13.6, height: 13.6)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: disc).addClip()
        if let g = grad([tint.withAlphaComponent(0.6), tint.withAlphaComponent(0.18), ink], [0, 0.55, 1]) {
            g.draw(in: disc, relativeCenterPosition: NSPoint(x: 0, y: 0.25))
        }
        NSGraphicsContext.restoreGraphicsState()
        gold.setStroke()
        let ring = NSBezierPath(ovalIn: disc)
        ring.lineWidth = 1
        ring.stroke()

        // 豆包（办公模式）· 2026-12-11：徽记可以指定（文件牌用 ？待定 / ✓按推荐 / ✎手动）
        let first = emblem ?? String(title.prefix(1))
        let ff = serif(9.5, bold: true)
        let fw = (first as NSString).size(withAttributes: [.font: ff]).width
        NSAttributedString(string: first, attributes: [
            .font: ff, .foregroundColor: cream, .shadow: textShadow
        ]).draw(at: NSPoint(x: c.x - fw / 2, y: c.y - ff.pointSize * 0.36))

        // 标题：一行，放不下截断
        let ps = NSMutableParagraphStyle()
        ps.lineBreakMode = .byTruncatingTail
        let tf = serif(12, bold: true)
        let th = ceil(NSLayoutManager().defaultLineHeight(for: tf))
        NSAttributedString(string: title, attributes: [
            .font: tf, .foregroundColor: hot ? goldHi : cream, .paragraphStyle: ps, .shadow: textShadow
        ]).draw(with: NSRect(x: r.minX + 30, y: r.midY - th / 2, width: r.width - 43, height: th),
                options: [.usesLineFragmentOrigin])

        // 右侧：类别宝石
        let gc = NSPoint(x: r.maxX - 8.5, y: r.midY)
        let gem = NSBezierPath()
        gem.move(to: NSPoint(x: gc.x, y: gc.y + 3.6))
        gem.line(to: NSPoint(x: gc.x + 2.7, y: gc.y))
        gem.line(to: NSPoint(x: gc.x, y: gc.y - 3.6))
        gem.line(to: NSPoint(x: gc.x - 2.7, y: gc.y))
        gem.close()
        tint.setFill()
        gem.fill()
        gold.setStroke()
        gem.lineWidth = 0.6
        gem.stroke()
        NSColor(white: 1, alpha: 0.75).setFill()
        NSBezierPath(ovalIn: NSRect(x: gc.x - 1.3, y: gc.y + 0.5, width: 1.1, height: 1.1)).fill()

        // 推荐缎带：压在牌顶边上
        if recommended {
            let cx = r.midX, cy = r.maxY - 2.5
            let w: CGFloat = 14.5, h: CGFloat = 5
            let rb = NSBezierPath()
            rb.move(to: NSPoint(x: cx - w, y: cy + h))
            rb.line(to: NSPoint(x: cx + w, y: cy + h))
            rb.line(to: NSPoint(x: cx + w - 3, y: cy))
            rb.line(to: NSPoint(x: cx + w, y: cy - h))
            rb.line(to: NSPoint(x: cx - w, y: cy - h))
            rb.line(to: NSPoint(x: cx - w + 3, y: cy))
            rb.close()
            if let g = grad([crimson, crimsonLo], [0, 1]) { g.draw(in: rb, angle: -90) }
            gold.setStroke()
            rb.lineWidth = 0.7
            rb.stroke()
            centered("推荐", font: FDTheme.font(7.5, .bold), color: goldHi,
                     in: NSRect(x: cx - w + 3, y: cy - h + 1.8, width: (w - 3) * 2, height: h * 2 - 2.6))
        }

        // 拖入：整张牌提亮 + 亮金粗边
        if hot {
            NSColor(srgbRed: 1, green: 0.9, blue: 0.55, alpha: 0.12).setFill()
            body.fill()
            goldHi.setStroke()
            body.lineWidth = 2.2
            body.stroke()
        }
    }


    /// 水滴：指针周围一圈很淡的凸透镜高光 + 细亮边，标出放大区的中心
    static func drawLens(at c: NSPoint, radius: CGFloat) {
        let r = NSRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
        let oval = NSBezierPath(ovalIn: r)
        if let g = NSGradient(colors: [NSColor(white: 1, alpha: 0.15), NSColor(white: 1, alpha: 0.05),
                                       NSColor(white: 1, alpha: 0)],
                              atLocations: [0, 0.72, 1], colorSpace: .deviceRGB) {
            g.draw(in: oval, relativeCenterPosition: .zero)
        }
        goldHi.withAlphaComponent(0.3).setStroke()
        oval.lineWidth = 1
        oval.stroke()
    }
    // MARK: - 导图连线

    enum BranchState { case dim, route, hot }

    /// 从父节点右缘到子节点左缘的一条 S 形金线，两头各嵌一颗小宝石
    static func drawBranch(from a: NSPoint, to b: NSPoint, state: BranchState) {
        let p = NSBezierPath()
        let mx = (a.x + b.x) / 2
        p.move(to: a)
        p.curve(to: b, controlPoint1: NSPoint(x: mx, y: a.y), controlPoint2: NSPoint(x: mx, y: b.y))
        switch state {
        case .dim:
            goldDeep.withAlphaComponent(0.85).setStroke()
            p.lineWidth = 1.5
            p.stroke()
            gold.withAlphaComponent(0.5).setStroke()
            p.lineWidth = 0.8
            p.stroke()
        case .route, .hot:
            let w: CGFloat = state == .hot ? 2.8 : 2.1
            let sh = NSShadow()
            sh.shadowColor = (state == .hot ? goldHi : gold).withAlphaComponent(0.9)
            sh.shadowBlurRadius = state == .hot ? 7 : 5
            sh.shadowOffset = .zero
            NSGraphicsContext.saveGraphicsState()
            sh.set()
            goldHi.setStroke()
            p.lineWidth = w
            p.stroke()
            NSGraphicsContext.restoreGraphicsState()
            stroke(p, goldGradient(), angle: 0, width: w)
        }
        let r0: CGFloat = state == .dim ? 1.6 : 2.6
        goldHi.setFill()
        NSBezierPath(ovalIn: NSRect(x: a.x - r0, y: a.y - r0, width: r0 * 2, height: r0 * 2)).fill()
        let r1: CGFloat = state == .dim ? 1.3 : 2.1
        NSBezierPath(ovalIn: NSRect(x: b.x - r1, y: b.y - r1, width: r1 * 2, height: r1 * 2)).fill()
    }

    // MARK: 牌桌：红缎桌布 + 金色立体边框

    /// 布料纹理：一张 96×96 的细噪点，只生成一次
    private static let grain: NSImage? = {
        let n = 96
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        guard let base = rep.bitmapData else { return nil }
        let row = rep.bytesPerRow
        var seed: UInt64 = 7
        for y in 0..<n {
            for x in 0..<n {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let v = Double((seed >> 33) % 256) / 255
                let dark = (seed >> 20) & 1 == 0
                // 预乘 alpha：白色像素的 RGB 要乘上 alpha，否则会被当成不透明的白点
                let a8 = UInt8((v * (dark ? 0.075 : 0.05) * 255).rounded())
                let c: UInt8 = dark ? 0 : a8
                let o = y * row + x * 4
                base[o] = c; base[o + 1] = c; base[o + 2] = c; base[o + 3] = a8
            }
        }
        let img = NSImage(size: NSSize(width: n, height: n))
        img.addRepresentation(rep)
        return img
    }()

    /// 缎面褶皱：斜向交替的亮带与暗带
    private static func satinFolds(in rect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.saveGState()
        cg.translateBy(x: rect.midX, y: rect.midY)
        cg.rotate(by: -0.42)
        let span = rect.width * 0.75 + rect.height
        var x = -span
        var k = 0
        var seed: UInt64 = 20261211
        func rnd() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) % 1000) / 1000
        }
        while x < span {
            let w = 34 + rnd() * 60
            let hi = k % 2 == 0
            let a: CGFloat = hi ? 0.07 + rnd() * 0.13 : 0.16 + rnd() * 0.20
            let col = hi ? NSColor(srgbRed: 1, green: 0.86, blue: 0.80, alpha: a)
                         : NSColor(white: 0, alpha: a)
            if let g = grad([col.withAlphaComponent(0), col, col.withAlphaComponent(0)], [0, 0.5, 1]) {
                g.draw(in: NSRect(x: x, y: -span, width: w, height: span * 2), angle: 0)
            }
            x += w * (0.75 + rnd() * 0.5)
            k += 1
        }
        cg.restoreGState()
    }

    static func drawTable(in rect: NSRect, title: String, hint: String) {
        let R: CGFloat = 20
        let tray = NSBezierPath(roundedRect: rect, xRadius: R, yRadius: R)
        NSGraphicsContext.saveGraphicsState()
        tray.addClip()

        // 1. 红缎：底色渐变 + 褶皱 + 大块柔光 + 布纹 + 暗角
        if let g = grad([NSColor(srgbRed: 0.66, green: 0.08, blue: 0.12, alpha: 1),
                                       NSColor(srgbRed: 0.49, green: 0.05, blue: 0.09, alpha: 1),
                                       NSColor(srgbRed: 0.27, green: 0.02, blue: 0.05, alpha: 1)], [0, 0.5, 1]) {
            g.draw(in: rect, angle: -90)
        }
        satinFolds(in: rect)
        if let g = grad([NSColor(white: 1, alpha: 0.22), NSColor(white: 1, alpha: 0)], [0, 1]) {
            g.draw(in: NSRect(x: rect.minX - rect.width * 0.35, y: rect.maxY - rect.height * 1.1,
                              width: rect.width * 1.3, height: rect.height * 2.2),
                    relativeCenterPosition: NSPoint(x: 0.35, y: 0.42))
        }
        if let grain {
            NSColor(patternImage: grain).setFill()
            rect.fill()
        }
        if let g = grad([NSColor(white: 0, alpha: 0), NSColor(white: 0, alpha: 0.55)], [0.45, 1]) {
            g.draw(in: rect, relativeCenterPosition: .zero)
        }

        // 2. 边框压在桌布上的内阴影
        let sh = NSShadow()
        sh.shadowColor = NSColor(white: 0, alpha: 0.75)
        sh.shadowBlurRadius = 9
        sh.shadowOffset = NSSize(width: 0, height: -3)
        NSGraphicsContext.saveGraphicsState()
        sh.set()
        NSColor(white: 0, alpha: 0.5).setStroke()
        let innerEdge = NSBezierPath(roundedRect: rect.insetBy(dx: 7, dy: 7), xRadius: R - 7, yRadius: R - 7)
        innerEdge.lineWidth = 2
        innerEdge.stroke()
        NSGraphicsContext.restoreGraphicsState()

        // 3. 金色立体边框：外暗边 + 渐变金带 + 高光 / 暗线 + 珠边 + 内金线 + 四角星
        let rim = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), xRadius: R - 0.75, yRadius: R - 0.75)
        goldDeep.setStroke()
        rim.lineWidth = 1.5
        rim.stroke()

        let bandRect = rect.insetBy(dx: 4, dy: 4)
        let band = NSBezierPath(roundedRect: bandRect, xRadius: R - 4, yRadius: R - 4)
        stroke(band, goldGradient(), angle: -45, width: 5)
        let hi = NSBezierPath(roundedRect: rect.insetBy(dx: 2.6, dy: 2.6), xRadius: R - 2.6, yRadius: R - 2.6)
        NSColor(white: 1, alpha: 0.55).setStroke()
        hi.lineWidth = 0.8
        hi.stroke()
        let lo = NSBezierPath(roundedRect: rect.insetBy(dx: 5.7, dy: 5.7), xRadius: R - 5.7, yRadius: R - 5.7)
        NSColor(white: 0, alpha: 0.40).setStroke()
        lo.lineWidth = 0.8
        lo.stroke()

        for p in perimeterPoints(bandRect, radius: R - 4, spacing: 7.2) {
            NSColor(white: 0, alpha: 0.45).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - 1.3, y: p.y - 1.9, width: 2.6, height: 2.6)).fill()
            gold.setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - 1.3, y: p.y - 1.3, width: 2.6, height: 2.6)).fill()
            NSColor(white: 1, alpha: 0.7).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - 0.8, y: p.y - 0.1, width: 0.9, height: 0.9)).fill()
        }

        let lineRect = rect.insetBy(dx: 9.5, dy: 9.5)
        let line = NSBezierPath(roundedRect: lineRect, xRadius: R - 9.5, yRadius: R - 9.5)
        stroke(line, goldGradient(), angle: -45, width: 1)
        let line2 = NSBezierPath(roundedRect: rect.insetBy(dx: 11, dy: 11), xRadius: R - 11, yRadius: R - 11)
        NSColor(white: 0, alpha: 0.35).setStroke()
        line2.lineWidth = 0.7
        line2.stroke()

        let cc = rect.insetBy(dx: 15, dy: 15)
        for p in [NSPoint(x: cc.minX, y: cc.minY), NSPoint(x: cc.maxX, y: cc.minY),
                  NSPoint(x: cc.minX, y: cc.maxY), NSPoint(x: cc.maxX, y: cc.maxY)] {
            star(p, outer: 4.2, inner: 1.5, points: 4, rotation: .pi / 2).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // 4. 标题
        guard !title.isEmpty else { return }
        NSAttributedString(string: title, attributes: [
            .font: serif(13, bold: true), .foregroundColor: goldHi, .shadow: textShadow
        ]).draw(at: NSPoint(x: rect.minX + 30, y: rect.maxY - 25))
        let hs = NSAttributedString(string: hint, attributes: [
            .font: serif(11.5), .foregroundColor: goldHi.withAlphaComponent(0.9), .shadow: textShadow
        ])
        hs.draw(at: NSPoint(x: rect.maxX - 30 - hs.size().width, y: rect.maxY - 24.5))
    }

    /// 把牌桌画成一张 2x 位图：桌布和边框是静态的，卡牌动画时不用重画
    static func tableImage(size: NSSize, title: String, hint: String) -> NSImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(size.width * scale),
                                         pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: scale, y: scale)
        drawTable(in: NSRect(origin: .zero, size: size), title: title, hint: hint)
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: size)
        img.addRepresentation(rep)
        return img
    }
}
