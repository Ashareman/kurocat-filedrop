//
//  FDImagePreview.swift
//  图片待办的预览：缩略图 + 应用内的大图预览窗
//
//  豆包（办公模式）· 2026-12-15 新增：
//  剪藏成待办的图片，以前在清单 / 看板 / 抽屉 / 猫身卡片上只有一行「🖼 图片 …」文字，点了丢给系统「预览」。
//  现在这几处都出缩略图，点缩略图（或点这条待办）在应用内开大图预览窗：适应窗口 / 原始大小、
//  ⌘ + 滚轮或触控板捏合缩放、Esc 关闭；大图窗里仍能丢给系统「预览」打开。
//  状态文件口径不变（FDTodo.image / FDFlowIssue.image 还是图片绝对路径），Windows 端不受影响。
//

import AppKit

// MARK: - 读图 / 缩略图

enum FDImagePreview {
    /// 原图缓存：路径 →（文件戳, 图）。文件改了（时间或大小变了）自动重读
    private static var full: [String: (stamp: String, image: NSImage)] = [:]
    /// 缩略图缓存：「路径|边长」→（文件戳, 图）。同一张图在清单 / 看板 / 猫身卡片上不重复解码
    private static var small: [String: (stamp: String, image: NSImage)] = [:]
    private static let lock = NSLock()
    private static let cacheLimit = 48

    private static func stamp(_ path: String) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path),
              let m = a[.modificationDate] as? Date,
              let s = a[.size] as? NSNumber else { return nil }
        return "\(m.timeIntervalSince1970)|\(s.intValue)"
    }

    /// 这条待办有没有能看的图（路径在、文件在、读得出来）
    static func available(_ path: String?) -> Bool {
        guard let path, !path.isEmpty else { return false }
        return image(at: path) != nil
    }

    /// 读原图（带缓存）
    static func image(at path: String) -> NSImage? {
        guard !path.isEmpty, let st = stamp(path) else { return nil }
        lock.lock()
        if let hit = full[path], hit.stamp == st { lock.unlock(); return hit.image }
        lock.unlock()
        guard let img = NSImage(contentsOfFile: path) else { return nil }
        if img.size.width < 1 || img.size.height < 1,
           let rep = img.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            img.size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        lock.lock()
        if full.count >= cacheLimit { full.removeAll() }
        full[path] = (st, img)
        lock.unlock()
        return img
    }

    /// 读缩略图（长边不超过 maxSide；比它小的图不放大）。带缓存
    static func thumb(at path: String, maxSide: CGFloat) -> NSImage? {
        guard let img = image(at: path), let st = stamp(path) else { return nil }
        let key = "\(path)|\(Int(maxSide.rounded()))"
        lock.lock()
        if let hit = small[key], hit.stamp == st { lock.unlock(); return hit.image }
        lock.unlock()
        let s = img.size
        guard s.width > 0, s.height > 0 else { return nil }
        let k = min(1, maxSide / max(s.width, s.height))
        let w = max(1, (s.width * k).rounded()), h = max(1, (s.height * k).rounded())
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w), pixelsHigh: Int(h),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: NSSize(width: w, height: h))
        out.addRepresentation(rep)
        lock.lock()
        if small.count >= cacheLimit { small.removeAll() }
        small[key] = (st, out)
        lock.unlock()
        return out
    }

    /// 等比放进框里，返回在框里居中的矩形（框或图尺寸为 0 时返回空矩形）
    static func fit(size: NSSize, in box: NSSize) -> NSRect {
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let k = min(box.width / size.width, box.height / size.height)
        let w = size.width * k, h = size.height * k
        return NSRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    static func sizeText(_ bytes: Int) -> String {
        let kb = Double(bytes) / 1024
        return kb >= 1024 ? String(format: "%.1f MB", kb / 1024) : String(format: "%.0f KB", max(1, kb))
    }

    /// 在应用内打开大图预览。读不出图时返回 false，调用方照旧走原来的路（丢给系统「预览」）
    @discardableResult
    static func open(path: String) -> Bool {
        guard let img = image(at: path) else { return false }
        FDImagePreviewWindow.shared.show(image: img, path: path)
        return true
    }

    /// 在应用内打开大图预览（还没落盘的图，比如剪藏气泡里那张）
    static func open(image: NSImage, title: String) {
        FDImagePreviewWindow.shared.show(image: image, path: nil, title: title)
    }
}

// MARK: - 缩略图视图

/// 缩略图：等比适配、圆角、描边；点一下开大图预览。读不到图时画个占位
final class FDImageThumb: NSView {
    private let img: NSImage?
    private let path: String?
    var onTap: (() -> Void)?
    var radius: CGFloat = 6
    private var hover = false { didSet { needsDisplay = true } }

    var hasImage: Bool { img != nil }

    /// 已落盘的图：按路径读缩略图
    convenience init(path: String?, maxSide: CGFloat = 192) {
        if let p = path, !p.isEmpty, let t = FDImagePreview.thumb(at: p, maxSide: maxSide) {
            self.init(image: t, path: p)
        } else {
            self.init(image: nil, path: path)
        }
    }

    /// 有图才给缩略图（读不到就返回 nil，调用方照旧只显示文字）
    static func make(path: String?, maxSide: CGFloat = 192) -> FDImageThumb? {
        guard FDImagePreview.available(path) else { return nil }
        return FDImageThumb(path: path, maxSide: maxSide)
    }

    init(image: NSImage?, path: String?) {
        self.img = image
        self.path = path
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shape = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSColor(white: 1, alpha: 0.06).setFill()
        shape.fill()
        if let img {
            let fr = FDImagePreview.fit(size: img.size, in: bounds.insetBy(dx: 1, dy: 1).size)
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            img.draw(in: fr, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                     hints: [.interpolation: NSImageInterpolation.high])
            NSGraphicsContext.restoreGraphicsState()
        } else {
            let f = NSFont.systemFont(ofSize: max(10, min(bounds.height * 0.5, 22)))
            let s = NSAttributedString(string: "🖼", attributes: [.font: f])
            let sz = s.size()
            s.draw(at: NSPoint(x: bounds.midX - sz.width / 2, y: bounds.midY - sz.height / 2))
        }
        (hover ? MPG.accent : NSColor(white: 1, alpha: 0.16)).setStroke()
        shape.lineWidth = hover ? 1.5 : 1
        shape.stroke()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }

    override func mouseDown(with event: NSEvent) {
        if let onTap { onTap() } else if let p = path { _ = FDImagePreview.open(path: p) }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

// MARK: - 大图预览窗

/// 放图的文档视图：图比窗口小就居中，比窗口大就撑开让滚动条负责（原点在左上）
private final class FDPreviewImageView: NSImageView {
    var onDouble: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDouble?(); return }
        super.mouseDown(with: event)
    }
}

private final class FDImageCanvas: NSView {
    let imageView = FDPreviewImageView()
    let pad: CGFloat = 12
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(imageView)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        let clip = enclosingScrollView?.contentSize ?? bounds.size
        let s = imageView.frame.size
        let w = max(clip.width, s.width + pad * 2), h = max(clip.height, s.height + pad * 2)
        if abs(frame.width - w) > 0.5 || abs(frame.height - h) > 0.5 {
            setFrameSize(NSSize(width: w, height: h))
        }
        imageView.setFrameOrigin(NSPoint(x: (w - s.width) / 2, y: (h - s.height) / 2))
    }
}

/// 窗口大小变了 → 让文档视图重新居中
private final class FDImageClip: NSClipView {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        documentView?.needsLayout = true
    }
}

/// ⌘ + 滚轮 = 缩放（不按 ⌘ 照旧滚动）
private final class FDImageZoomScroll: NSScrollView {
    var onZoom: ((CGFloat) -> Void)?
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            onZoom?(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.005 : 0.05))
            return
        }
        super.scrollWheel(with: event)
    }
}

/// 预览窗的内容视图：上面工具栏、中间放图、最底下一行提示
private final class FDPreviewRoot: NSView {
    static let barH: CGFloat = 44
    static let hintH: CGFloat = 24
    let bar = NSView()
    let scroll = FDImageZoomScroll()
    let hint = NSTextField(labelWithString: "双击图片：原始大小 / 适应窗口　·　⌘ + 滚轮或触控板捏合：缩放　·　Esc：关闭")
    var onLayout: ((NSSize) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(scroll)
        addSubview(bar)
        addSubview(hint)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        bar.frame = NSRect(x: 0, y: h - Self.barH, width: w, height: Self.barH)
        hint.frame = NSRect(x: 12, y: 0, width: max(40, w - 24), height: Self.hintH)
        scroll.frame = NSRect(x: 0, y: Self.hintH, width: w, height: max(40, h - Self.barH - Self.hintH))
        onLayout?(bar.bounds.size)
    }
}

/// 应用内的大图预览窗。整个应用只有一个：再点别的图就换图带到前面
final class FDImagePreviewWindow: NSObject {
    static let shared = FDImagePreviewWindow()

    private var win: MPWindow?
    private let root = FDPreviewRoot()
    private let canvas = FDImageCanvas()
    private let zoomLabel = NSTextField(labelWithString: "100%")
    private let openBtn = MPTapButton(title: "在「预览」里打开")
    private var barButtons: [NSButton] = []
    private var path: String?
    private var pinchBase: CGFloat?
    private(set) var zoom: CGFloat = 1
    private let minZoom: CGFloat = 0.1
    private let maxZoom: CGFloat = 8
    private let minW: CGFloat = 500
    private let minH: CGFloat = 300

    var debugWindow: MPWindow? { win }
    var isVisible: Bool { win?.isVisible ?? false }

    /// 自检用：工具栏 / 滚动区 / 图片都确实挂在窗口里（并且有尺寸）
    var debugImageInWindow: Bool {
        guard win?.contentView === root,
              root.scroll.isDescendant(of: root), root.bar.isDescendant(of: root),
              root.hint.isDescendant(of: root), canvas.imageView.isDescendant(of: root) else { return false }
        return root.scroll.frame.width > 1 && root.scroll.frame.height > 1
            && canvas.imageView.frame.width > 1 && canvas.imageView.frame.height > 1
            && canvas.imageView.frame.width <= root.scroll.frame.width + 1
    }

    private func ensure() -> MPWindow {
        if let w = win { return w }
        let w = MPWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        // 不透明（和宫殿 / 弹窗一个口径）；切到别的应用不自动隐藏；关掉后窗口对象留在手里
        w.isOpaque = true
        w.backgroundColor = NSColor(srgbRed: 0.075, green: 0.075, blue: 0.085, alpha: 1)
        w.hidesOnDeactivate = false
        w.contentMinSize = NSSize(width: minW, height: minH)
        w.collectionBehavior = [.fullScreenAuxiliary, .managed]
        w.onEsc = { [weak w] in w?.close() }
        w.contentView = root

        let bar = root.bar
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.125, alpha: 1).cgColor
        root.hint.font = NSFont.systemFont(ofSize: 10.5)
        root.hint.textColor = NSColor(white: 1, alpha: 0.42)
        root.hint.alignment = .center
        root.hint.lineBreakMode = .byTruncatingTail

        let scroll = root.scroll
        scroll.contentView = FDImageClip()
        scroll.documentView = canvas
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.onZoom = { [weak self] step in
            guard let self else { return }
            self.setZoom(self.zoom * exp(step))
        }
        scroll.addGestureRecognizer(NSMagnificationGestureRecognizer(target: self, action: #selector(magnified(_:))))

        canvas.imageView.imageScaling = .scaleAxesIndependently
        canvas.imageView.onDouble = { [weak self] in self?.toggleActual() }

        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomLabel.textColor = NSColor(white: 1, alpha: 0.75)
        zoomLabel.alignment = .center
        bar.addSubview(zoomLabel)

        let minus = MPTapButton(title: "－")
        let plus = MPTapButton(title: "＋")
        let fitBtn = MPTapButton(title: "适应窗口")
        let oneBtn = MPTapButton(title: "原始大小")
        minus.onTap = { [weak self] in guard let self else { return }; self.setZoom(self.zoom / 1.25) }
        plus.onTap = { [weak self] in guard let self else { return }; self.setZoom(self.zoom * 1.25) }
        fitBtn.onTap = { [weak self] in guard let self else { return }; self.setZoom(self.fitZoom()) }
        oneBtn.onTap = { [weak self] in self?.setZoom(1) }
        openBtn.onTap = { [weak self] in self?.openInSystem() }
        barButtons = [minus, plus, fitBtn, oneBtn, openBtn]
        for b in barButtons { bar.addSubview(b) }

        root.onLayout = { [weak self] size in self?.layoutBar(size) }
        win = w
        return w
    }

    /// 工具栏：按钮从右往左排（「在「预览」里打开」最右），中间夹着缩放百分比
    private func layoutBar(_ size: NSSize) {
        let h: CGFloat = 28
        let y = (size.height - h) / 2
        var x = size.width - 12
        let f = MPG.font(12.5, .medium)
        func place(_ b: NSButton) {
            let w = EHDraw.size(b.title, f).width + 28
            x -= w
            b.frame = NSRect(x: x, y: y, width: w, height: h)
            x -= 6
        }
        for b in [openBtn, barButtons[3], barButtons[2], barButtons[1]] { place(b) }
        x -= 52
        zoomLabel.frame = NSRect(x: x, y: y + 5, width: 52, height: 18)
        x -= 6
        place(barButtons[0])
    }

    private func updateZoomLabel() {
        zoomLabel.stringValue = "\(Int((zoom * 100).rounded()))%"
    }

    /// 适应窗口时的倍数（按当前滚动区大小算）
    func fitZoom() -> CGFloat {
        guard let img = canvas.imageView.image else { return 1 }
        let s = img.size
        let c = root.scroll.contentSize
        let w = max(40, c.width - canvas.pad * 2), h = max(40, c.height - canvas.pad * 2)
        guard s.width > 0, s.height > 0 else { return 1 }
        return min(maxZoom, max(minZoom, min(w / s.width, h / s.height)))
    }

    /// 缩放（1 = 原始大小）。默认保持窗口中心对着图的同一点
    func setZoom(_ z: CGFloat, keepCenter: Bool = true) {
        guard let img = canvas.imageView.image else { return }
        let s = img.size
        guard s.width > 0, s.height > 0 else { return }
        let z0 = zoom
        let clip = root.scroll.contentView.bounds
        let f0 = canvas.imageView.frame
        let fx = min(1, max(0, (clip.midX - f0.minX) / max(1, s.width * z0)))
        let fy = min(1, max(0, (clip.midY - f0.minY) / max(1, s.height * z0)))
        zoom = min(maxZoom, max(minZoom, z))
        canvas.imageView.frame = NSRect(x: 0, y: 0, width: max(1, s.width * zoom), height: max(1, s.height * zoom))
        canvas.needsLayout = true
        canvas.layout()
        if keepCenter {
            let c2 = root.scroll.contentView.bounds
            let f1 = canvas.imageView.frame
            root.scroll.contentView.scroll(to: NSPoint(x: f1.minX + fx * s.width * zoom - c2.width / 2,
                                                       y: f1.minY + fy * s.height * zoom - c2.height / 2))
            root.scroll.reflectScrolledClipView(root.scroll.contentView)
        }
        updateZoomLabel()
    }

    /// 双击：现在是「适应窗口」就切到原始大小，否则切回适应窗口
    func toggleActual() {
        let f = fitZoom()
        setZoom(abs(zoom - f) < 0.002 ? 1 : f)
    }

    @objc private func magnified(_ g: NSMagnificationGestureRecognizer) {
        switch g.state {
        case .began: pinchBase = zoom
        case .changed: setZoom((pinchBase ?? zoom) * (1 + g.magnification))
        default: pinchBase = nil
        }
    }

    private func openInSystem() {
        guard let p = path, FileManager.default.fileExists(atPath: p) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: p))
    }

    func close() { win?.close() }

    /// 打开大图预览。activate = false 给自检用（只搭窗口，不抢焦点）
    func show(image: NSImage, path: String?, title: String? = nil, activate: Bool = true) {
        let w = ensure()
        self.path = path
        let s = image.size
        let px: String = {
            if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
                return "\(rep.pixelsWide)×\(rep.pixelsHigh)"
            }
            return "\(Int(s.width.rounded()))×\(Int(s.height.rounded()))"
        }()
        let name = title ?? path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "图片"
        var info = px
        if let path,
           let n = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber {
            info += " · " + FDImagePreview.sizeText(n.intValue)
        }
        w.title = "🖼 \(name)  ·  \(info)"
        canvas.imageView.image = image

        // 窗口大小：按屏幕可见区域的 80% 适配（四周留出画布的边），小图不放大。
        // 窗口撑好后再按滚动区的实际大小算「适应窗口」的倍数 —— 和工具栏的「适应窗口」/ 双击是同一个口径
        let vf = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let chrome = FDPreviewRoot.barH + FDPreviewRoot.hintH
        let pad = canvas.pad * 2
        let maxW = max(minW, vf.width * 0.8) - pad
        let maxH = max(minH, vf.height * 0.8) - chrome - pad
        let k = (s.width > 0 && s.height > 0) ? min(1, maxW / s.width, maxH / s.height) : 1
        w.setContentSize(NSSize(width: max(minW, ceil(s.width * k) + pad),
                                height: max(minH, ceil(s.height * k) + pad + chrome)))
        w.layoutIfNeeded()
        zoom = min(1, fitZoom())
        canvas.imageView.frame = NSRect(x: 0, y: 0, width: max(1, s.width * zoom), height: max(1, s.height * zoom))
        canvas.needsLayout = true
        canvas.layout()
        root.scroll.contentView.scroll(to: .zero)
        root.scroll.reflectScrolledClipView(root.scroll.contentView)
        updateZoomLabel()
        openBtn.isHidden = !(path.map { FileManager.default.fileExists(atPath: $0) } ?? false)
        if !w.isVisible { w.center() }
        if activate { NSApp.activate(ignoringOtherApps: true) }
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
    }
}

// MARK: - 自检（豆包（办公模式）· 2026-12-15）

enum FDImagePreviewSelfTest {
    private static func snapshot(_ v: NSView, _ path: String) -> Bool {
        guard v.bounds.width > 1, v.bounds.height > 1,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let d = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? d.write(to: URL(fileURLWithPath: path))) != nil
    }

    /// 让主循环转一会儿（窗口的图层要提交过一次才画得出来）
    private static func pump(_ sec: Double = 0.5) {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(sec))
    }

    /// 截窗口实际合成出来的画面（含图层）；截不到就退回 cacheDisplay
    private static func windowShot(_ w: NSWindow, _ content: NSView, _ path: String) -> Bool {
        pump()
        if w.windowNumber > 0,
           let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber),
                                            [.boundsIgnoreFraming, .bestResolution]) {
            let rep = NSBitmapImageRep(cgImage: cg)
            if let d = rep.representation(using: .png, properties: [:]),
               (try? d.write(to: URL(fileURLWithPath: path))) != nil { return true }
        }
        return snapshot(content, path)
    }

    static func run(prefix: String) -> Bool {
        var total = 0, failed = 0
        func check(_ ok: Bool, _ msg: String) {
            total += 1
            if ok { print("  ✅ \(msg)") } else { failed += 1; print("  ❌ \(msg)") }
        }
        let fm = FileManager.default
        try? fm.createDirectory(at: URL(fileURLWithPath: prefix).deletingLastPathComponent(),
                                withIntermediateDirectories: true)

        // A. 读图与缓存
        let src = prefix + "-src.png"
        let a = FDClip.sampleImage(width: 640, height: 400, caption: "自检")
        check((try? a.png.write(to: URL(fileURLWithPath: src))) != nil, "自检用的图落盘")
        let img = FDImagePreview.image(at: src)
        check(img != nil && img?.size == NSSize(width: 640, height: 400), "落盘的 PNG 读得出来，尺寸 640×400")
        check(FDImagePreview.image(at: src) === img, "同一张图第二次读走缓存")
        check(!FDImagePreview.available(nil) && !FDImagePreview.available(""), "没有路径 → 没有图")
        check(!FDImagePreview.available(prefix + "-nope.png"), "文件不在 → 没有图")
        let txt = prefix + "-not-image.txt"
        try? "这不是图片".write(toFile: txt, atomically: true, encoding: .utf8)
        check(FDImagePreview.image(at: txt) == nil, "不是图片的文件 → 读不出来")
        let b = FDClip.sampleImage(width: 300, height: 200, caption: "改过")
        try? b.png.write(to: URL(fileURLWithPath: src))
        check(FDImagePreview.image(at: src)?.size == NSSize(width: 300, height: 200), "文件改了 → 重新读（300×200）")
        try? a.png.write(to: URL(fileURLWithPath: src))

        // B. 缩略图
        let t160 = FDImagePreview.thumb(at: src, maxSide: 160)
        check(t160?.size == NSSize(width: 160, height: 100), "缩略图按比例缩：长边 160 → 160×100")
        check(FDImagePreview.thumb(at: src, maxSide: 160) === t160, "缩略图也走缓存")
        let small = prefix + "-small.png"
        try? FDClip.sampleImage(width: 60, height: 40).png.write(to: URL(fileURLWithPath: small))
        check(FDImagePreview.thumb(at: small, maxSide: 160)?.size == NSSize(width: 60, height: 40), "比框小的图不放大")
        let f1 = FDImagePreview.fit(size: NSSize(width: 200, height: 100), in: NSSize(width: 100, height: 100))
        check(abs(f1.minX) < 0.01 && abs(f1.minY - 25) < 0.01 && abs(f1.width - 100) < 0.01 && abs(f1.height - 50) < 0.01,
              "宽图放进方框：左右贴边、上下各留 25")
        let f2 = FDImagePreview.fit(size: NSSize(width: 100, height: 200), in: NSSize(width: 100, height: 100))
        check(abs(f2.minX - 25) < 0.01 && abs(f2.minY) < 0.01 && abs(f2.width - 50) < 0.01 && abs(f2.height - 100) < 0.01,
              "高图放进方框：上下贴边、左右各留 25")
        check(FDImagePreview.fit(size: .zero, in: NSSize(width: 10, height: 10)) == .zero, "尺寸为 0 → 空矩形")

        // C. 缩略图视图
        let t1 = FDImageThumb(path: src, maxSide: 192)
        t1.frame = NSRect(x: 0, y: 0, width: 96, height: 72)
        check(t1.hasImage, "缩略图视图：有图")
        check(snapshot(t1, prefix + "-thumb.png"), "缩略图快照")
        let t2 = FDImageThumb(path: prefix + "-nope.png")
        t2.frame = NSRect(x: 0, y: 0, width: 96, height: 72)
        check(!t2.hasImage, "缩略图视图：读不到 → 占位")
        check(snapshot(t2, prefix + "-thumb-missing.png"), "占位也画得出来")
        check(FDImageThumb.make(path: nil) == nil && FDImageThumb.make(path: prefix + "-nope.png") == nil,
              "没有图就不给缩略图（调用方照旧只显示文字）")

        // D. 大图预览窗
        let pv = FDImagePreviewWindow.shared
        pv.show(image: img!, path: src, activate: false)
        guard let w = pv.debugWindow, let content = w.contentView else {
            check(false, "大图预览窗搭起来了")
            print("image-preview-test: \(total - failed)/\(total) 通过")
            return false
        }
        check(w.isVisible, "大图预览窗打开了")
        check(pv.debugImageInWindow, "工具栏 / 滚动区 / 图片都挂在窗口里，图不超过滚动区")
        check(!w.isKind(of: NSPanel.self) && w.canBecomeKey && !w.isReleasedWhenClosed && !w.hidesOnDeactivate,
              "普通窗口 · 能拿键盘焦点 · 关掉不释放 · 切走不隐藏")
        check(w.isOpaque && w.backgroundColor.alphaComponent >= 0.999, "预览窗不透明")
        let vf = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let cs = content.bounds.size
        check(cs.width <= vf.width * 0.8 + 1 && cs.height <= vf.height * 0.8 + 1, "窗口不超过屏幕可见区域的 80%")
        check(abs(pv.zoom - 1) < 0.001, "小图不放大（zoom = 100%）")
        check(windowShot(w, content, prefix + "-preview-fit.png"), "预览窗快照（适应窗口）")
        pv.setZoom(2.5)
        check(abs(pv.zoom - 2.5) < 0.001, "缩放到 250%")
        check(windowShot(w, content, prefix + "-preview-zoom.png"), "预览窗快照（放大）")
        pv.setZoom(100)
        check(abs(pv.zoom - 8) < 0.001, "缩放有上限（800%）")
        pv.setZoom(0.0001)
        check(abs(pv.zoom - 0.1) < 0.001, "缩放有下限（10%）")

        // 大图：先适应（< 100%），双击切原始大小，再双击切回适应
        let big = prefix + "-big.png"
        try? FDClip.sampleImage(width: 4000, height: 3000).png.write(to: URL(fileURLWithPath: big))
        pv.show(image: FDImagePreview.image(at: big)!, path: big, activate: false)
        let fitBig = pv.zoom
        check(fitBig < 1, "大图按窗口缩小显示（\(Int((fitBig * 100).rounded()))%）")
        pv.toggleActual()
        check(abs(pv.zoom - 1) < 0.001, "双击 → 原始大小")
        pv.toggleActual()
        check(abs(pv.zoom - fitBig) < 0.001, "再双击 → 回到适应窗口")
        check(windowShot(w, content, prefix + "-preview-big.png"), "预览窗快照（大图）")

        w.onEsc?()
        check(!w.isVisible, "Esc 关闭")
        pv.show(image: img!, path: src, activate: false)
        check(w.isVisible && pv.debugWindow === w, "再点别的图：复用同一个窗口")

        // E. 三处接入
        let todo = FDTodo(text: "🖼 图片 12-15 09:53（640×400）", noteRel: "00_收件箱/剪藏待办.md",
                         noteTitle: "剪藏待办", modified: Date(), source: "剪藏", image: src)
        let plain = FDTodo(text: "一条普通的文字待办", noteRel: "00_收件箱/剪藏待办.md",
                          noteTitle: "剪藏待办", modified: Date(), source: "剪藏")
        // 清单行
        let rowW: CGFloat = 560
        let hImg = MPTodoRow.height2(for: todo, width: rowW)
        let hPlain = MPTodoRow.height2(for: plain, width: rowW)
        check(hImg >= MPTodoRow.thumbH + 16 && hPlain < hImg, "清单行：图片待办的行高够放缩略图（\(Int(hPlain)) → \(Int(hImg))）")
        let row = MPTodoRow(todo: todo)
        row.frame = NSRect(x: 0, y: 0, width: rowW, height: hImg)
        row.layoutSubtreeIfNeeded()
        check(row.debugThumb != nil, "清单行：带缩略图")
        check(row.debugTextRect.maxX <= (row.debugThumb?.frame.minX ?? 0), "清单行：正文让开缩略图")
        check(snapshot(row, prefix + "-list-row.png"), "清单行快照")
        let row2 = MPTodoRow(todo: plain)
        row2.frame = NSRect(x: 0, y: 0, width: rowW, height: hPlain)
        row2.layoutSubtreeIfNeeded()
        check(row2.debugThumb == nil && hPlain == MPTodoRow.height2(for: plain, width: rowW), "清单行：文字待办不变")

        // 看板卡
        let now = Date()
        func mk(_ t: FDTodo) -> FDFlowIssue {
            FDFlowIssue(key: FDDone.key(t), text: t.text, noteRel: t.noteRel, noteTitle: t.noteTitle,
                        source: t.source, link: nil, status: .todo, assignee: .me,
                        createdAt: now, updatedAt: now, blockedReason: nil, runs: [], events: [], image: t.image)
        }
        let cardW: CGFloat = 240
        let ch1 = MPBoardCard.height(for: mk(todo), width: cardW)
        let ch2 = MPBoardCard.height(for: mk(plain), width: cardW)
        check(abs((ch1 - ch2) - (MPBoardCard.thumbH + 8)) < 0.5, "看板卡：图片待办多出缩略图那一块")
        let card = MPBoardCard(issue: mk(todo))
        card.frame = NSRect(x: 0, y: 0, width: cardW, height: ch1)
        card.layoutSubtreeIfNeeded()
        check(snapshot(card, prefix + "-board-card.png"), "看板卡快照")
        check(!card.debugThumbRect.isEmpty, "看板卡：卡上画出了缩略图区域")
        let card2 = MPBoardCard(issue: mk(plain))
        card2.frame = NSRect(x: 0, y: 0, width: cardW, height: ch2)
        card2.layoutSubtreeIfNeeded()
        check(card2.debugThumbRect.isEmpty, "看板卡：文字待办不变")

        // 猫身卡片行
        let catW: CGFloat = 380
        let catH = FDTodoRow.height(for: todo, width: catW)
        let catPlainH = FDTodoRow.height(for: plain, width: catW)
        check(catH >= FDTodoRow.thumbBlock && catPlainH < catH, "猫身卡片：图片待办的行高抬到缩略图块（\(Int(catPlainH)) → \(Int(catH))）")
        let catRow = FDTodoRow(frame: NSRect(x: 0, y: 0, width: catW, height: catH), todo: todo, index: 0)
        check(catRow.debugThumbRect != nil, "猫身卡片：带缩略图")
        check(snapshot(catRow, prefix + "-cat-row.png"), "猫身卡片行快照")
        let catRow2 = FDTodoRow(frame: NSRect(x: 0, y: 0, width: catW, height: catPlainH), todo: plain, index: 0)
        check(catRow2.debugThumbRect == nil, "猫身卡片：文字待办不变")

        // F. 点图片待办走应用内预览；图没了才照旧
        check(FDImagePreview.open(path: src), "点图片待办 → 打开大图预览")
        check(!FDImagePreview.open(path: prefix + "-nope.png"), "图读不出来 → 不打开（调用方照旧走原来的路）")
        pv.close()

        print("image-preview-test: \(total - failed)/\(total) 通过")
        return failed == 0
    }
}
