//
//  FDHotkeys.swift
//  全局快捷键（可配置）+ 快速存入待办的小面板。
//
//  豆包（办公模式）· 2026-12-11 新增
//  豆包（办公模式）· 2026-12-17：剪藏气泡弹出期间的快捷键（收进知识库 / 存成待办 / 记入周报 / 问猫猫 / 看大图 / 收起）
//

import AppKit
import Carbon

// MARK: - 动作

enum FDHotkeyAction: String, CaseIterable {
    case quickTodo       // 快速存入待办
    case palace          // 打开 / 收起思维宫殿
    case showTodos       // 显示待办
    case clipVault       // 剪贴板文字收进知识库
    case fileClipboard   // 剪贴板文件拿去归位
    case nextSkin        // 切换皮肤

    var title: String {
        switch self {
        case .quickTodo: return "快速存入待办"
        case .palace: return "打开 / 收起思维宫殿"
        case .showTodos: return "显示待办"
        case .clipVault: return "剪贴板文字收进知识库"
        case .fileClipboard: return "剪贴板文件拿去归位"
        case .nextSkin: return "切换皮肤"
        }
    }

    var hint: String {
        switch self {
        case .quickTodo: return "弹出小框，敲一行回车就记一条（⌘回车顺便起 25 分钟倒计时）"
        case .palace: return "不用双击猫头"
        case .showTodos: return "把剪藏待办卡片叫出来"
        case .clipVault: return "先复制文字，再按热键"
        case .fileClipboard: return "在访达里复制文件，再按热键"
        case .nextSkin: return "在皮肤之间轮换，不用重启"
        }
    }

    /// 默认组合（Carbon 修饰键位 + 虚拟键码）
    var defaultSpec: FDHotkeySpec {
        switch self {
        case .quickTodo: return FDHotkeySpec(keyCode: 0x11, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)      // ⌃⌥T
        case .palace: return FDHotkeySpec(keyCode: 0x28, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)         // ⌃⌥K
        case .showTodos: return FDHotkeySpec(keyCode: 0x02, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)      // ⌃⌥D
        case .clipVault: return FDHotkeySpec(keyCode: 0x08, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)      // ⌃⌥C
        case .fileClipboard: return FDHotkeySpec(keyCode: 0x09, modifiers: FDHotkeySpec.cmdOpt, enabled: true)   // ⌥⌘V
        case .nextSkin: return FDHotkeySpec(keyCode: 0x01, modifiers: FDHotkeySpec.ctrlOpt, enabled: false)      // ⌃⌥S（默认关）
        }
    }
}

// MARK: - 剪藏气泡弹出期间的快捷键（豆包（办公模式）· 2026-12-17）

/// 气泡在的时候才注册，气泡一收起就全部注销。
/// 走 Carbon 全局热键：按下去不会漏到前面的应用里，也不需要「输入监控」权限。
/// 组合固定、不可改；和用户自定义的全局热键撞上、或被别的应用占了，那个键就不注册，气泡上也不画它的键帽。
enum FDBubbleKey: UInt32, CaseIterable {
    case save = 1      // 收进知识库
    case todo = 2      // 存成待办
    case weekly = 3    // 记入周报
    case ask = 4       // 问问猫猫
    case preview = 5   // 看大图（图片气泡）
    case close = 6     // 收起

    var title: String {
        switch self {
        case .save: return "收进知识库"
        case .todo: return "存成待办"
        case .weekly: return "记入周报"
        case .ask: return "问问猫猫"
        case .preview: return "看大图"
        case .close: return "收起"
        }
    }

    var spec: FDHotkeySpec {
        switch self {
        case .save: return FDHotkeySpec(keyCode: 0x12, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)     // ⌃⌥1
        case .todo: return FDHotkeySpec(keyCode: 0x13, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)     // ⌃⌥2
        case .weekly: return FDHotkeySpec(keyCode: 0x14, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)   // ⌃⌥3
        case .ask: return FDHotkeySpec(keyCode: 0x15, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)      // ⌃⌥4
        case .preview: return FDHotkeySpec(keyCode: 0x31, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)  // ⌃⌥空格
        case .close: return FDHotkeySpec(keyCode: 0x07, modifiers: FDHotkeySpec.ctrlOpt, enabled: true)    // ⌃⌥X
        }
    }

    /// 气泡上画出来的样子：⌃⌥1、⌃⌥空格、⌃⌥X
    var display: String { spec.display }
}

// MARK: - 组合

struct FDHotkeySpec: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var enabled: Bool

    static let ctrlOpt: UInt32 = UInt32(controlKey | optionKey)
    static let cmdOpt: UInt32 = UInt32(cmdKey | optionKey)

    var display: String { FDHotkeys.display(self) }
}

// MARK: - 管理

final class FDHotkeys {
    static let shared = FDHotkeys()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?
    private let signature: OSType = 0x4B43_5448   // "KCTH"

    /// 豆包（办公模式）· 2026-12-17：气泡热键
    private static let bubbleSignature: OSType = 0x4B43_5442   // "KCTB"
    private var bubbleRefs: [UInt32: EventHotKeyRef] = [:]
    private var bubbleOK: Set<UInt32> = []

    /// 命中热键（主线程）
    var onAction: ((FDHotkeyAction) -> Void)?
    /// 气泡在的时候按到了它的快捷键（主线程）
    var onBubble: ((FDBubbleKey) -> Void)?

    private init() {}

    // MARK: 读写配置

    private static func defaultsKey(_ a: FDHotkeyAction) -> String { "FD.hotkey.\(a.rawValue)" }

    static func spec(for a: FDHotkeyAction) -> FDHotkeySpec {
        guard let d = UserDefaults.standard.dictionary(forKey: defaultsKey(a)),
              let k = d["key"] as? Int, let m = d["mod"] as? Int else { return a.defaultSpec }
        return FDHotkeySpec(keyCode: UInt32(k), modifiers: UInt32(m), enabled: (d["on"] as? Bool) ?? true)
    }

    static func set(_ s: FDHotkeySpec, for a: FDHotkeyAction) {
        UserDefaults.standard.set(["key": Int(s.keyCode), "mod": Int(s.modifiers), "on": s.enabled],
                                  forKey: defaultsKey(a))
    }

    static func resetAll() {
        for a in FDHotkeyAction.allCases { UserDefaults.standard.removeObject(forKey: defaultsKey(a)) }
    }

    /// 同一个组合有没有被别的动作占着
    static func conflict(_ s: FDHotkeySpec, excluding a: FDHotkeyAction) -> FDHotkeyAction? {
        guard s.enabled else { return nil }
        return FDHotkeyAction.allCases.first { $0 != a && spec(for: $0) == s }
    }

    // MARK: 注册

    private func ensureHandler() {
        if handlerRef != nil { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotID = EventHotKeyID()
            // 'hkid'：当前 SDK 的 Swift 接口里没有导出 kEventParamHotKeyID，直接用四字符码
            let st = GetEventParameter(event,
                                       EventParamName(0x686B6964),
                                       EventParamType(typeEventHotKeyID),
                                       nil,
                                       MemoryLayout<EventHotKeyID>.size,
                                       nil,
                                       &hotID)
            guard st == noErr else { return st }
            let sig = hotID.signature
            let id = hotID.id
            DispatchQueue.main.async {
                if sig == FDHotkeys.bubbleSignature { FDHotkeys.shared.dispatchBubble(id) }
                else { FDHotkeys.shared.dispatch(id) }
            }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }

    func install() {
        ensureHandler()
        for (_, r) in refs { UnregisterEventHotKey(r) }
        refs.removeAll()
        for (i, a) in FDHotkeyAction.allCases.enumerated() {
            let s = FDHotkeys.spec(for: a)
            guard s.enabled else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: signature, id: UInt32(i + 1))
            let st = RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if st == noErr, let ref { refs[UInt32(i + 1)] = ref }
            else { FD.log("热键注册失败：\(a.title) (\(st))") }
        }
    }

    private func dispatch(_ id: UInt32) {
        let i = Int(id) - 1
        guard i >= 0, i < FDHotkeyAction.allCases.count else { return }
        onAction?(FDHotkeyAction.allCases[i])
    }

    // MARK: 剪藏气泡的快捷键（豆包（办公模式）· 2026-12-17）

    /// 气泡弹出来了：把该有的热键注册上（没有「问猫猫」按钮 / 不是图片气泡就不注册对应那个）
    func bubbleShow(ask: Bool, image: Bool) {
        ensureHandler()
        bubbleHide()
        var want: [FDBubbleKey] = [.save, .todo, .weekly, .close]
        if ask { want.append(.ask) }
        if image { want.append(.preview) }
        for k in want {
            let s = k.spec
            if FDHotkeyAction.allCases.contains(where: {
                let g = FDHotkeys.spec(for: $0)
                return g.enabled && g.keyCode == s.keyCode && g.modifiers == s.modifiers
            }) {
                FD.log("气泡热键 \(k.display) 和自定义的全局热键撞上了，不注册")
                continue
            }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.bubbleSignature, id: k.rawValue)
            let st = RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if st == noErr, let ref {
                bubbleRefs[k.rawValue] = ref
                bubbleOK.insert(k.rawValue)
            } else {
                FD.log("气泡热键注册失败：\(k.display) (\(st))")
            }
        }
    }

    /// 气泡收起来了：全部注销，免得抢别的应用的按键
    func bubbleHide() {
        for (_, r) in bubbleRefs { UnregisterEventHotKey(r) }
        bubbleRefs.removeAll()
        bubbleOK.removeAll()
    }

    /// 这个气泡热键现在能用吗 —— 气泡上只给能用的画键帽
    func bubbleReady(_ k: FDBubbleKey) -> Bool { bubbleOK.contains(k.rawValue) }

    private func dispatchBubble(_ id: UInt32) {
        guard let k = FDBubbleKey(rawValue: id) else { return }
        onBubble?(k)
    }

    /// 自检用：往自己的事件队列里投一个气泡热键事件（走 Carbon 回调 → 按签名分流 → 气泡动作，不靠真的按键）
    @discardableResult
    static func postBubbleHotKey(_ k: FDBubbleKey) -> Bool {
        var event: EventRef?
        guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                          0.0, 0, &event) == noErr, let event else { return false }
        var hotID = EventHotKeyID(signature: bubbleSignature, id: k.rawValue)
        guard SetEventParameter(event, EventParamName(0x686B6964), EventParamType(typeEventHotKeyID),
                                MemoryLayout<EventHotKeyID>.size, &hotID) == noErr else { return false }
        return SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr
    }

    // MARK: 显示

    static func display(_ s: FDHotkeySpec) -> String {
        guard s.enabled else { return "未设置" }
        var out = ""
        if s.modifiers & UInt32(controlKey) != 0 { out += "⌃" }
        if s.modifiers & UInt32(optionKey) != 0 { out += "⌥" }
        if s.modifiers & UInt32(shiftKey) != 0 { out += "⇧" }
        if s.modifiers & UInt32(cmdKey) != 0 { out += "⌘" }
        return out + keyName(s.keyCode)
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        return m
    }

    static func keyName(_ code: UInt32) -> String { names[code] ?? "键\(code)" }

    private static let names: [UInt32: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G", 0x06: "Z", 0x07: "X",
        0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y",
        0x11: "T", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x18: "=",
        0x19: "9", 0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]", 0x1F: "O", 0x20: "U",
        0x21: "[", 0x22: "I", 0x23: "P", 0x24: "Return", 0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K",
        0x29: ";", 0x2A: "\\", 0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".", 0x30: "Tab",
        0x31: "空格", 0x33: "Delete", 0x35: "Esc",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7",
        0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑"
    ]
}

// MARK: - 快速存入待办

final class FDKeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class FDQuickTodoPanel: NSObject, NSTextFieldDelegate {
    static let shared = FDQuickTodoPanel()

    private var panel: FDKeyPanel?
    private var field: NSTextField?
    private var hint: NSTextField?
    private var titleLabel: NSTextField?

    /// 存进去：text、要不要顺手起 25 分钟倒计时
    var onSave: ((String, Bool) -> Void)?

    static let w: CGFloat = 440
    static let h: CGFloat = 104

    var visible: Bool { panel?.isVisible ?? false }

    func toggle() { if visible { hide() } else { show() } }

    func show() {
        if panel == nil { build() }
        guard let p = panel, let f = field else { return }
        f.stringValue = ""
        let sc = NSScreen.main ?? NSScreen.screens.first
        if let vf = sc?.visibleFrame {
            p.setFrame(NSRect(x: vf.midX - FDQuickTodoPanel.w / 2,
                              y: vf.midY - FDQuickTodoPanel.h / 2 + 60,
                              width: FDQuickTodoPanel.w,
                              height: FDQuickTodoPanel.h),
                       display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        p.orderFrontRegardless()
        p.makeFirstResponder(f)
    }

    func hide() { panel?.orderOut(nil) }

    private func build() {
        let p = FDKeyPanel(contentRect: NSRect(x: 0, y: 0, width: FDQuickTodoPanel.w, height: FDQuickTodoPanel.h),
                           styleMask: [.borderless],
                           backing: .buffered,
                           defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false

        // 豆包（办公模式）· 2026-12-14：快速存待办面板改成不透明 —— 原来是毛玻璃（NSVisualEffectView），和背后的东西叠在一起
        let host = NSView(frame: NSRect(x: 0, y: 0, width: FDQuickTodoPanel.w, height: FDQuickTodoPanel.h))
        host.wantsLayer = true
        host.layer?.masksToBounds = true
        host.layer?.borderWidth = 1
        p.contentView = host

        let title = NSTextField(labelWithString: "🐾 快速存入待办")
        title.font = .systemFont(ofSize: 12.5, weight: .semibold)
        title.frame = NSRect(x: 18, y: FDQuickTodoPanel.h - 30, width: 220, height: 18)
        host.addSubview(title)
        titleLabel = title

        let f = NSTextField(frame: NSRect(x: 16, y: 38, width: FDQuickTodoPanel.w - 32, height: 30))
        f.bezelStyle = .roundedBezel
        f.font = .systemFont(ofSize: 15)
        f.placeholderString = "要做什么？"
        f.target = self
        f.action = #selector(onEnter)
        f.delegate = self
        host.addSubview(f)
        field = f

        let h = NSTextField(labelWithString: "回车存入 · ⌘回车 存入并倒计时 25 分钟 · Esc 取消")
        h.font = .systemFont(ofSize: 10.5)
        h.frame = NSRect(x: 18, y: 12, width: FDQuickTodoPanel.w - 36, height: 14)
        host.addSubview(h)
        hint = h

        panel = p
        applySkin()
        // 豆包（办公模式）· 2026-12-11：皮肤模板换了 → 面板跟着变
        NotificationCenter.default.addObserver(forName: .mpSkinChanged, object: nil, queue: .main) { [weak self] _ in
            self?.applySkin()
        }
    }

    /// 底板跟着思维宫殿的皮肤模板走
    private func applySkin() {
        guard let p = panel, let host = p.contentView else { return }
        let t = MPSkin.active
        p.appearance = NSAppearance(named: t.isDark ? .darkAqua : .aqua)
        // 豆包（办公模式）· 2026-12-14：不透明底色（和待办卡片同一个颜色）
        host.layer?.backgroundColor = t.panelSolid.cgColor
        host.layer?.cornerRadius = t.panelRadius
        host.layer?.borderColor = t.panelStroke.cgColor
        titleLabel?.textColor = t.text
        hint?.textColor = t.text3
    }

    /// 自检用：把面板搭起来（不显示）
    func debugBuild() { if panel == nil { build() } }
    /// 调试：把面板搭起来离屏截图（不显示）
    func debugShot(to path: String) {
        if panel == nil { build() }
        guard let v = panel?.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        if let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: path))
        }
    }
    /// 自检用：底板底色的不透明度（1 = 完全不透明）
    var debugFillAlpha: CGFloat {
        guard let c = panel?.contentView?.layer?.backgroundColor,
              let n = NSColor(cgColor: c) else { return -1 }
        return n.alphaComponent
    }

    @objc private func onEnter() {
        guard let f = field else { return }
        let text = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { NSSound.beep(); return }
        let withTimer = NSEvent.modifierFlags.contains(.command)
        hide()
        onSave?(text, withTimer)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            hide()
            return true
        }
        return false
    }
}
