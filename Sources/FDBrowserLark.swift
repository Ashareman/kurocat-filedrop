//
//  FDBrowserLark.swift
//  飞书网页版多维表格通道（无头浏览器）。
//
//  读：页面里直接 fetch 飞书网页自己的接口（带登录 Cookie），拿全部记录和表结构。
//  写：飞书网页的写操作不走 HTTP（实测抓不到写请求），所以用「记录详情面板 + 真实鼠标键盘」，
//      写完再读接口核对，对不上就重开面板重写一次，还对不上就报错 —— 不假装成功。
//
//  豆包（办公模式）· 2026-12-16 新增
//

import Foundation

enum FDBrowserLark {

    struct Status {
        var running = false
        var loggedIn = false
        var message = ""
    }

    struct Field {
        let id: String
        let name: String
        let type: Int
        let options: [String]
    }

    static let needLogin = "飞书网页登录已过期，需要重新扫码"

    /// 浏览器通道读到的「我」（数字 userId + 名字）。同步判断转办用。
    private(set) static var meID = ""
    private(set) static var meName = ""

    private static let lock = NSLock()

    static var available: Bool { FDBrowser.available }

    // MARK: 地址

    /// 租户域名：从多维表格地址（https://域名/base/token）里取
    static var origin: String {
        let u = FDLarkTodos.baseURL
        guard let r = u.range(of: "://") else { return "https://feishu.cn" }
        let rest = u[r.upperBound...]
        if let e = rest.firstIndex(of: "/") { return String(u[u.startIndex..<e]) }
        return String(u)
    }

    /// 默认视图（表格视图，没筛选没排序）。状态文件 `lark.json` → `todo.view_id` 可改。
    static var viewID: String {
        if let v = FDLark.section("todo")["view_id"] as? String, !v.isEmpty { return v }
        return "vewHkrA8fZ"
    }

    static var basePageURL: String {
        "\(origin)/base/\(FDLarkTodos.baseToken)?table=\(FDLarkTodos.tableID)&view=\(viewID)"
    }

    // MARK: 页面脚本

    private static let stateJS = """
    (() => {
      const qa = (sel) => Array.from(document.querySelectorAll(sel));
      const txt = (e) => (e && e.innerText ? e.innerText : '').trim();
      const h = location.host || '';
      const login = h.indexOf('accounts.') === 0 || h.indexOf('passport.') === 0 || /扫码登录/.test(txt(document.body).slice(0, 600));
      const mine = location.pathname === '/base/__TOKEN__' && (location.search || '').indexOf('table=__TABLE__') >= 0;
      const ready = !login && mine && qa('button').some((b) => txt(b).indexOf('添加记录') === 0);
      return { host: h, login: login, mine: mine, ready: ready, panel: qa('label.b-field-label[data-field-id]').length > 0 };
    })()
    """

    private static var pageStateJS: String {
        stateJS
            .replacingOccurrences(of: "__TOKEN__", with: FDLarkTodos.baseToken)
            .replacingOccurrences(of: "__TABLE__", with: FDLarkTodos.tableID)
    }

    /// 注入页面的脚本：window.__kc = { read, schema, state, pt }
    private static let script = #"""
    (() => {
      const TOKEN = '__TOKEN__', TBL = '__TABLE__', VIEW0 = '__VIEW__';
      const view = new URLSearchParams(location.search).get('view') || VIEW0;
      // 每次都整段换掉（不留旧版本）：页面是常驻的，脚本升级后不换就会一直跑旧的
      const qa = (sel, root) => Array.from((root || document).querySelectorAll(sel));
      const txt = (e) => (e && e.innerText ? e.innerText : '').trim();
      const vis = (e) => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
      const center = (el) => {
        if (!el) return null;
        el.scrollIntoView({ block: 'center', inline: 'nearest' });
        const r = el.getBoundingClientRect();
        if (r.width <= 0 || r.height <= 0) return null;
        return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
      };
      const csrf = () => { const m = document.cookie.match(/(?:^|;\s*)_csrf_token=([^;]+)/); return m ? m[1] : ''; };
      const gunzip = async (b64) => {
        const bin = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
        const s = new Blob([bin]).stream().pipeThrough(new DecompressionStream('gzip'));
        return JSON.parse(await new Response(s).text());
      };
      const api = async (path) => {
        const r = await fetch(path, { credentials: 'include', headers: { 'X-CSRFToken': csrf(), 'x-base-io': '1', 'x-lsc-terminal': 'web', 'doc-platform': 'web' } });
        const j = await r.json();
        if (j.code !== 0) throw new Error('飞书接口返回 ' + j.code + (j.msg ? '：' + j.msg : ''));
        return j.data;
      };
      const pad = (n) => (n < 10 ? '0' : '') + n;
      const fmt = (ms) => { const d = new Date(ms); return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds()); };
      let schema = null;
      const loadSchema = async () => {
        if (schema) return schema;
        const d = await api('/space/api/v1/bitable/' + TOKEN + '/clientvars?tableID=' + TBL + '&viewID=' + view + '&record=&recordLimit=200&ondemandLimit=200');
        // 实测有两种回包：直接给 {table, base, …}，或包一层 clientvars（还可能是 gzip+base64 字符串）
        let inner = d || {};
        if (inner.clientvars) {
          const cv = typeof inner.clientvars === 'string' ? await gunzip(inner.clientvars) : inner.clientvars;
          inner = (cv && cv.data) || cv || {};
        }
        // table 本身也可能是 gzip+base64 字符串（实测就是），解不开就明说，别静默返回空表结构
        const t0 = inner.table;
        const t = (typeof t0 === 'string' ? await gunzip(t0) : t0) || {};
        const fm = t.fieldMap || {};
        if (!Object.keys(fm).length) throw new Error('表结构里没有字段');
        const fields = {};
        for (const id of Object.keys(fm)) {
          const f = fm[id] || {};
          fields[id] = { id: id, name: f.name || id, type: f.type, options: ((f.property && f.property.options) || []).map((o) => ({ id: o.id, name: o.name })) };
        }
        const meId = String(localStorage.getItem('__base_user_id__') || '');
        const um = t.userMap || {};
        schema = { fields: fields, meId: meId, meName: (um[meId] && (um[meId].name || um[meId].enName)) || '' };
        return schema;
      };
      const toValue = (f, v) => {
        if (v === null || v === undefined) return null;
        switch (f.type) {
          case 1: return Array.isArray(v) ? v.map((x) => x.text || '').join('') : String(v);
          case 3: { const o = f.options.find((x) => x.id === v); return o ? o.name : null; }
          case 4: { if (!Array.isArray(v)) return null; return v.map((id) => { const o = f.options.find((x) => x.id === id); return o ? o.name : id; }); }
          case 5: return typeof v === 'number' ? fmt(v) : String(v);
          case 11: { const us = (v && v.users) || []; return us.map((u) => ({ id: String(u.userId || u.id || ''), name: u.name || u.enName || '' })); }
          default: return typeof v === 'object' ? null : v;
        }
      };
      const read = async () => {
        const s = await loadSchema();
        const q = 'tableId=' + TBL + '&viewId=' + view + '&depRev=%7B%7D&viewLazyLoad=true&offset=0&limit=3000&tableID=' + TBL + '&viewID=' + view + '&removeFmlExtra=true';
        const d = await api('/space/api/v1/bitable/' + TOKEN + '/records?' + q);
        const raw = typeof d.records === 'string' ? await gunzip(d.records) : d;
        const records = [];
        for (const rid of Object.keys(raw.recordMap || {})) {
          const cells = raw.recordMap[rid] || {};
          const rec = { _id: rid };
          for (const fid of Object.keys(cells)) {
            const f = s.fields[fid];
            if (!f) continue;
            const val = toValue(f, cells[fid] ? cells[fid].value : null);
            if (val !== null && val !== undefined) rec[f.name] = val;
          }
          records.push(rec);
        }
        return { ok: true, records: records, me: s.meId, meName: s.meName };
      };
      const schemaOut = async () => {
        const s = await loadSchema();
        return { ok: true, fields: Object.keys(s.fields).map((id) => s.fields[id]), me: s.meId, meName: s.meName };
      };
      const state = () => {
        const h = location.host || '';
        const login = h.indexOf('accounts.') === 0 || h.indexOf('passport.') === 0 || /扫码登录/.test(txt(document.body).slice(0, 600));
        const mine = location.pathname === '/base/' + TOKEN && (location.search || '').indexOf('table=' + TBL) >= 0;
        const ready = !login && mine && qa('button').some((b) => txt(b).indexOf('添加记录') === 0);
        return { host: h, login: login, mine: mine, ready: ready, panel: qa('label.b-field-label[data-field-id]').length > 0 };
      };
      const lab = (fid) => document.querySelector('label.b-field-label[data-field-id="' + fid + '"]');
      const pt = {
        field: (fid, kind) => {
          const l = lab(fid);
          if (!l) return null;
          const sel = {
            select: '.b-select-dropdown-menu',
            user: '.b-select-dropdown-menu',
            search: 'input.b-select-search',
            text: '.bitable-text-editor-content',
            date: 'input[placeholder="年/月/日"], input.bitable-3dad8b__calendar-picker-input',
            time: 'input[placeholder="时:分"], input.bitable-3dad8b__time-picker-input'
          }[kind];
          return center(l.querySelector(sel));
        },
        option: (fid, name) => { const l = lab(fid); if (!l) return null; return center(qa('li.b-select-option', l).find((e) => txt(e) === name)); },
        user: (fid) => { const l = lab(fid); if (!l) return null; return center(l.querySelector('[class*="larkw-option-item"]')); },
        btn: (text) => center(qa('button').filter(vis).find((e) => txt(e) === text)),
        menu: (text) => center(qa('[role="menuitem"], li').filter(vis).find((e) => txt(e) === text)),
        more: () => center(qa('.bitable-card-modal-header-v2-navbar__right button').filter((e) => vis(e) && txt(e) === '' && e.getBoundingClientRect().x > window.innerWidth - 140)[0]),
        blur: () => center(document.querySelector('.bitable-card-modal-header-v2-title-content')),
        confirm: () => { const b = qa('button').filter((e) => vis(e) && /^(删除|确定|确认)$/.test(txt(e))); return center(b[b.length - 1]); },
        qr: () => {
          const c = qa('canvas').find((e) => { const r = e.getBoundingClientRect(); return r.width >= 120 && r.width <= 260 && r.height >= 120 && r.height <= 260; });
          if (!c) return null;
          const r = c.getBoundingClientRect();
          return { x: r.x, y: r.y, w: r.width, h: r.height };
        },
        refreshQR: () => center(qa('*').find((e) => e.children.length === 0 && txt(e) === '刷新二维码'))
      };
      window.__kc = { token: TOKEN, table: TBL, view: view, read: read, schema: schemaOut, state: state, pt: pt };
      return 'ok';
    })()
    """#

    private static var installJS: String {
        script
            .replacingOccurrences(of: "__TOKEN__", with: FDLarkTodos.baseToken)
            .replacingOccurrences(of: "__TABLE__", with: FDLarkTodos.tableID)
            .replacingOccurrences(of: "__VIEW__", with: viewID)
    }

    // MARK: 状态与登录

    private static func pageState(_ p: FDBrowserPage) -> [String: Any]? {
        guard case .value(let v) = p.evaluate(pageStateJS, timeout: 20) else { return nil }
        return v as? [String: Any]
    }

    /// 当前状态。probe = false 时只看现在的页面，不导航、不改页面；
    /// probe = true 时浏览器没起就起一个，页面不在多维表格就导航过去再看（会阻塞几秒，别在主线程调）。
    static func status(probe: Bool = false) -> Status {
        if probe { lock.lock() }
        defer { if probe { lock.unlock() } }
        var s = Status()
        guard FDBrowser.available else { s.message = "没找到 Chrome / Edge"; return s }
        if !FDBrowser.running {
            if !probe { s.message = "浏览器没启动"; return s }
            guard FDBrowser.ensureRunning() else { s.message = "无头浏览器起不来"; return s }
        }
        s.running = true
        guard let p = FDBrowser.page(), let st = pageState(p) else {
            s.message = "浏览器页面没响应"
            return s
        }
        if (st["login"] as? Bool) == true { s.message = needLogin; return s }
        if (st["ready"] as? Bool) == true { s.loggedIn = true; s.message = "已登录"; return s }
        guard probe, let p2 = FDBrowser.page() else { s.message = "页面还没停在多维表格"; return s }
        if let e = ready(p2, record: nil) { s.message = e; return s }
        s.loggedIn = true
        s.message = "已登录"
        return s
    }

    /// 注入页面脚本
    private static func install(_ p: FDBrowserPage) -> String? {
        switch p.evaluate(installJS, timeout: 30) {
        case .value(let v) where (v as? String) == "ok": return nil
        case .error(let e): return "页面脚本注入失败：\(e)"
        default: return "页面脚本注入失败"
        }
    }

    /// 面板现在显示的是不是这条记录（面板里文本编辑器的 id 带 record_id）
    private static func panelShows(_ p: FDBrowserPage, record: String) -> Bool {
        let js = "!!document.querySelector('[id^=\"BITABLE_TEXT_EDITOR_CONTAINER_ID_PREFIX_\(record)_\"]')"
        guard case .value(let v) = p.evaluate(js, timeout: 10) else { return false }
        return (v as? Bool) == true
    }

    /// 等页面停在多维表格。返回 nil = 好了；登录页返回 needLogin；超时返回一句原因。
    private static func waitGrid(_ p: FDBrowserPage, seconds: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            guard let st = pageState(p) else { continue }
            if (st["login"] as? Bool) == true { return needLogin }
            if (st["ready"] as? Bool) == true { return nil }
        }
        return "多维表格没加载出来"
    }

    /// 让页面停在多维表格并注入脚本。返回 nil = 就绪；否则是一句原因。
    @discardableResult
    private static func ready(_ p: FDBrowserPage, record: String?) -> String? {
        if record == nil, let st = pageState(p) {
            if (st["login"] as? Bool) == true { return needLogin }
            if (st["ready"] as? Bool) == true { return install(p) }
        }
        var url = basePageURL
        if let record, !record.isEmpty { url += "&record=" + record }

        // 页面已经在多维表格上：先在页面里换地址（不重载），面板会直接切到这条记录。
        // 整页导航带 record= 时页面偶尔会把参数吃掉、面板不开，所以整页导航只留作兜底。
        if let record, !record.isEmpty, let st = pageState(p), (st["ready"] as? Bool) == true {
            if panelShows(p, record: record) { return install(p) }
            let js = "(() => { const u = new URL(location.href); u.searchParams.set('record', '\(record.jsEscaped)');"
                + " history.pushState({}, '', u.toString()); window.dispatchEvent(new PopStateEvent('popstate')); return true; })()"
            _ = p.evaluate(js, timeout: 10)
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline {
                Thread.sleep(forTimeInterval: 0.25)
                if panelShows(p, record: record) { return install(p) }
            }
            if ProcessInfo.processInfo.environment["KUROCAT_CDP_DEBUG"] == "1" {
                FileHandle.standardError.write(Data("[ready] 页面内换地址没开出面板，整页导航兜底 \(record)\n".utf8))
            }
        }

        for _ in 0..<2 {
            guard p.navigate(url) else { return "浏览器页面打不开" }
            Thread.sleep(forTimeInterval: 0.8)
            if let record, !record.isEmpty {
                // 等地址真的换过去了，免得把旧页面当成新页面
                let until = Date().addingTimeInterval(20)
                while Date() < until {
                    if case .value(let v) = p.evaluate("location.href", timeout: 5),
                       let s = v as? String, s.contains("record=" + record) { break }
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            if let e = waitGrid(p, seconds: 45) { return e }
            guard let record, !record.isEmpty else { return install(p) }
            let deadline = Date().addingTimeInterval(12)
            while Date() < deadline {
                if panelShows(p, record: record) { return install(p) }
                Thread.sleep(forTimeInterval: 0.4)
            }
        }
        return "记录详情面板没打开"
    }

    private static func openPage() -> (FDBrowserPage?, String) {
        guard FDBrowser.ensureRunning() else { return (nil, "无头浏览器起不来（没找到 Chrome / Edge？）") }
        guard let p = FDBrowser.page() else { return (nil, "浏览器没有可用页面") }
        return (p, "")
    }

    /// 打开多维表格；没登录就截一张登录二维码（PNG）出来。
    static func loginQR() -> (Data?, String) {
        lock.lock(); defer { lock.unlock() }
        let (pp, msg) = openPage()
        guard let p = pp else { return (nil, msg) }
        if let e = ready(p, record: nil) {
            if e != needLogin { return (nil, e) }
            if let ie = install(p) { return (nil, ie) }
        } else {
            return (nil, "已经登录了")
        }
        // 等二维码出来；过期了就点「刷新二维码」
        var rect: [String: Any]?
        for _ in 0..<40 {
            if case .value(let v) = p.evaluate("window.__kc.pt.qr()", timeout: 15), let d = v as? [String: Any] {
                rect = d
                break
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        guard var rc = rect else { return (nil, "没等到登录二维码") }
        if p.clickJS("window.__kc.pt.refreshQR()") {
            Thread.sleep(forTimeInterval: 2.5)
            if case .value(let v) = p.evaluate("window.__kc.pt.qr()", timeout: 15), let d = v as? [String: Any] { rc = d }
        } else {
            Thread.sleep(forTimeInterval: 0.8)   // 等二维码画完再截
            if case .value(let v) = p.evaluate("window.__kc.pt.qr()", timeout: 15), let d = v as? [String: Any] { rc = d }
        }
        let x = (rc["x"] as? NSNumber)?.doubleValue ?? 0
        let y = (rc["y"] as? NSNumber)?.doubleValue ?? 0
        let w = (rc["w"] as? NSNumber)?.doubleValue ?? 184
        let h = (rc["h"] as? NSNumber)?.doubleValue ?? 184
        let pad = 14.0
        let clip: [String: Any] = ["x": x - pad, "y": y - pad, "width": w + pad * 2, "height": h + pad * 2]
        guard let png = p.screenshot(clip: clip, scale: 3) else { return (nil, "二维码截图失败") }
        return (png, "")
    }

    static func stop() {
        lock.lock(); defer { lock.unlock() }
        FDBrowser.stop()
    }

    // MARK: 读

    private static func readRaw(_ p: FDBrowserPage) -> ([[String: Any]], String?) {
        switch p.evaluate("window.__kc.read()", timeout: 90) {
        case .value(let v):
            guard let d = v as? [String: Any], (d["ok"] as? Bool) == true else { return ([], "读多维表格失败") }
            if let m = d["me"] as? String, !m.isEmpty { meID = m }
            if let m = d["meName"] as? String, !m.isEmpty { meName = m }
            return ((d["records"] as? [[String: Any]]) ?? [], nil)
        case .error(let e):
            return ([], "读多维表格失败：\(e)")
        default:
            return ([], "浏览器页面没响应")
        }
    }

    private static func schema(_ p: FDBrowserPage) -> ([Field], String?) {
        switch p.evaluate("window.__kc.schema()", timeout: 60) {
        case .value(let v):
            if ProcessInfo.processInfo.environment["KUROCAT_CDP_DEBUG"] == "1",
               let d = try? JSONSerialization.data(withJSONObject: v as Any, options: [.sortedKeys]),
               let s = String(data: d, encoding: .utf8) {
                FileHandle.standardError.write(Data("[schema] \(s.prefix(600))\n".utf8))
            }
            guard let d = v as? [String: Any], (d["ok"] as? Bool) == true else { return ([], "读表结构失败") }
            if let m = d["me"] as? String, !m.isEmpty { meID = m }
            if let m = d["meName"] as? String, !m.isEmpty { meName = m }
            let arr = (d["fields"] as? [[String: Any]]) ?? []
            return (arr.map { f in
                Field(id: f["id"] as? String ?? "",
                      name: f["name"] as? String ?? "",
                      type: (f["type"] as? NSNumber)?.intValue ?? 0,
                      options: ((f["options"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String })
            }, nil)
        case .error(let e):
            return ([], "读表结构失败：\(e)")
        default:
            return ([], "浏览器页面没响应")
        }
    }

    /// 读整张表；字段名做键，`_id` 是 record_id
    static func list() -> ([[String: Any]], String?) {
        lock.lock(); defer { lock.unlock() }
        let (pp, msg) = openPage()
        guard let p = pp else { return ([], msg) }
        if let e = ready(p, record: nil) { return ([], e) }
        return readRaw(p)
    }

    // MARK: 写

    private static func sleep(_ s: TimeInterval) { Thread.sleep(forTimeInterval: s) }

    /// 文本字段写进网页编辑器前把换行压成空格（单行编辑器里换行会丢，丢了就对不上）
    private static func flat(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    private static func parseDate(_ s: String) -> Date? {
        let t = s.lkTrim
        guard !t.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        for f in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm:ss", "yyyy/MM/dd HH:mm", "yyyy-MM-dd"] {
            df.dateFormat = f
            if let d = df.date(from: t) { return d }
        }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: t) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: t)
    }

    private static func inputStrings(_ d: Date) -> (String, String) {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        df.dateFormat = "yyyy/MM/dd"
        let date = df.string(from: d)
        df.dateFormat = "HH:mm"
        return (date, df.string(from: d))
    }

    /// 我在人员搜索框里该打什么：名字的第一个词（「钟创桂 Horace zhong」→ 钟创桂）
    private static var meSearchName: String {
        var n = meName.lkTrim
        if n.isEmpty { n = FDLarkAccount.me().name.lkTrim }
        return n.split(separator: " ").first.map(String.init) ?? ""
    }

    /// 写一个字段；成功返回 nil
    private static func setField(_ p: FDBrowserPage, _ f: Field, _ value: Any, current: Any?) -> String? {
        switch f.type {
        case 1:
            let s = flat(FDLark.str(value) ?? "")
            if s.isEmpty { return nil }
            if (current as? String ?? "") == s { return nil }
            guard p.clickJS("window.__kc.pt.field('\(f.id)', 'text')") else { return "找不到「\(f.name)」输入框" }
            sleep(0.4)
            p.selectAll(); sleep(0.15)
            p.insertText(s); sleep(0.4)
            p.clickJS("window.__kc.pt.blur()"); sleep(0.9)
        case 3:
            let s = FDLark.select(value) ?? ""
            if s.isEmpty { return nil }
            if (current as? String ?? "") == s { return nil }
            guard f.options.contains(s) else { return "「\(f.name)」里没有选项「\(s)」" }
            guard p.clickJS("window.__kc.pt.field('\(f.id)', 'select')") else { return "找不到「\(f.name)」下拉框" }
            sleep(0.9)
            guard p.clickJS("window.__kc.pt.option('\(f.id)', '\(s.jsEscaped)')") else { return "「\(f.name)」里没点到选项「\(s)」" }
            sleep(1.5)
        case 5:
            guard let s = FDLark.str(value), let d = parseDate(s) else { return nil }
            if let cur = current as? String, !cur.isEmpty,
               let cd = parseDate(cur), abs(cd.timeIntervalSince(d)) < 59 { return nil }
            let (date, time) = inputStrings(d)
            guard p.clickJS("window.__kc.pt.field('\(f.id)', 'date')") else { return "找不到「\(f.name)」日期框" }
            sleep(0.6)
            p.insertText(date); sleep(0.4)
            guard p.clickJS("window.__kc.pt.field('\(f.id)', 'time')") else { return "找不到「\(f.name)」时间框" }
            sleep(0.6)
            p.insertText(time); sleep(0.4)
            p.clickJS("window.__kc.pt.blur()"); sleep(1.1)
        case 11:
            let want = ((value as? [[String: Any]])?.first?["id"] as? String) ?? ""
            let mine = meSearchName
            if want.isEmpty || mine.isEmpty { return nil }
            if want != meID && want != FDLarkAccount.me().openID { return nil }   // 只会把负责人设成自己
            if let cur = FDLark.user(current), cur.id == meID { return nil }
            guard p.clickJS("window.__kc.pt.field('\(f.id)', 'user')") else { return "找不到「\(f.name)」人员框" }
            sleep(0.9)
            guard p.clickJS("window.__kc.pt.field('\(f.id)', 'search')") else { return "找不到「\(f.name)」搜索框" }
            sleep(0.3)
            p.insertText(mine); sleep(2.2)
            guard p.clickJS("window.__kc.pt.user('\(f.id)')") else { return "「\(f.name)」里没搜到自己" }
            sleep(1.4)
        default:
            return "「\(f.name)」是 KuroCat 不会写的字段类型"
        }
        return nil
    }

    /// 读回核对；一致返回 nil
    private static func verify(_ rec: [String: Any], fields: [String: Any], schema: [Field]) -> String? {
        for (name, v) in fields {
            guard let f = schema.first(where: { $0.name == name }) else { return "表里没有字段「\(name)」" }
            let cur = rec[name]
            switch f.type {
            case 1:
                let want = flat(FDLark.str(v) ?? "")
                if want.isEmpty { continue }
                if (cur as? String ?? "") != want { return "「\(name)」没写进去" }
            case 3:
                let want = FDLark.select(v) ?? ""
                if want.isEmpty { continue }
                if (cur as? String ?? "") != want { return "「\(name)」没改成「\(want)」" }
            case 5:
                guard let want = FDLark.str(v), let wd = parseDate(want) else { continue }
                guard let cs = cur as? String, let cd = parseDate(cs), abs(cd.timeIntervalSince(wd)) < 59 else {
                    return "「\(name)」没写进去"
                }
            case 11:
                let want = ((v as? [[String: Any]])?.first?["id"] as? String) ?? ""
                if want.isEmpty || (want != meID && want != FDLarkAccount.me().openID) { continue }
                guard let cur = FDLark.user(cur), cur.id == meID else { return "「\(name)」没设成自己" }
            default: break
            }
        }
        return nil
    }

    private static let fieldOrder = ["本地ID", "标题", "状态", "优先级", "来源", "客户", "来源笔记",
                                     "链接", "备注", "处理结论", "负责人", "完成时间", "更新时间"]

    /// 往一条记录里写字段：写 → 读回核对 → 对不上重开面板再写一次
    private static func writeRecord(_ p: FDBrowserPage, id: String, fields: [String: Any],
                                    schema: [Field], panelOpen: Bool) -> String? {
        var last = "写入失败"
        // 面板开着也可能停在别的记录上（新建后、上一条写完没关），先确认是这条再动手
        var opened = panelOpen && panelShows(p, record: id)
        for _ in 0..<2 {
            if !opened {
                if let e = ready(p, record: id) { return e }
            }
            opened = false
            let (records, rerr) = readRaw(p)
            if let rerr { return rerr }
            let current = records.first { ($0["_id"] as? String) == id } ?? [:]
            let ordered = fields.sorted { a, b in
                let ia = fieldOrder.firstIndex(of: a.key) ?? fieldOrder.count
                let ib = fieldOrder.firstIndex(of: b.key) ?? fieldOrder.count
                return ia == ib ? a.key < b.key : ia < ib
            }
            // 表结构对不上就明说：以前是悄悄跳过，结果「写成功」其实一个字没写
            let missing = ordered.map(\.key).filter { name in !schema.contains(where: { $0.name == name }) }
            if !missing.isEmpty { return "表里没有字段「\(missing.joined(separator: "」「"))」，没写" }
            var fail: String?
            for (name, v) in ordered {
                guard let f = schema.first(where: { $0.name == name }) else { continue }
                if let e = setField(p, f, v, current: current[name]) { fail = e; break }
            }
            if let fail { last = fail }
            sleep(0.8)
            let (after, aerr) = readRaw(p)
            if let aerr { return aerr }
            let rec = after.first { ($0["_id"] as? String) == id } ?? [:]
            if let e = verify(rec, fields: fields, schema: schema) { last = e; continue }
            return nil
        }
        return last
    }

    /// 新建记录：先建空记录，再在详情面板里补字段。返回 record_id 列表。
    static func create(_ records: [[String: Any]]) -> ([String], String?) {
        lock.lock(); defer { lock.unlock() }
        var ids: [String] = []
        guard !records.isEmpty else { return ([], nil) }
        let (pp, msg) = openPage()
        guard let p = pp else { return ([], msg) }
        if let e = ready(p, record: nil) { return ([], e) }
        if let st = pageState(p), (st["panel"] as? Bool) == true {
            // 记录面板开着会盖住「添加记录」按钮，先整页回到表格
            guard p.navigate(basePageURL) else { return ([], "浏览器页面打不开") }
            Thread.sleep(forTimeInterval: 0.8)
            if let e = waitGrid(p, seconds: 45) { return ([], e) }
            if let e = install(p) { return ([], e) }
        }
        let (fields, serr) = schema(p)
        if let serr { return ([], serr) }
        for rec in records {
            let (before, berr) = readRaw(p)
            if let berr { return (ids, berr) }
            let had = Set(before.compactMap { $0["_id"] as? String })
            guard p.clickJS("window.__kc.pt.btn('添加记录')") else { return (ids, "找不到「添加记录」按钮") }
            sleep(2.0)
            guard p.clickJS("window.__kc.pt.btn('提交')") else { return (ids, "找不到「提交」按钮") }
            sleep(3.0)
            let (after, aerr) = readRaw(p)
            if let aerr { return (ids, aerr) }
            let fresh = after.compactMap { $0["_id"] as? String }.filter { !had.contains($0) }
            guard fresh.count == 1 else { return (ids, "新建后没找到新记录（多出 \(fresh.count) 条）") }
            let id = fresh[0]
            if let e = writeRecord(p, id: id, fields: rec, schema: fields, panelOpen: true) {
                // 半成品不留着：尽力删掉，下次同步重建
                _ = removeRecord(p, id)
                return (ids, e)
            }
            ids.append(id)
        }
        return (ids, nil)
    }

    /// 改记录：body = [record_id: [字段名: 值]]
    static func update(_ body: [String: [String: Any]]) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard !body.isEmpty else { return nil }
        let (pp, msg) = openPage()
        guard let p = pp else { return msg }
        if let e = ready(p, record: nil) { return e }
        let (fields, serr) = schema(p)
        if let serr { return serr }
        for (rid, f) in body.sorted(by: { $0.key < $1.key }) {
            if let e = ready(p, record: rid) { return e }
            if let e = writeRecord(p, id: rid, fields: f, schema: fields, panelOpen: true) { return e }
        }
        return nil
    }

    private static func removeRecord(_ p: FDBrowserPage, _ id: String) -> String? {
        if let e = ready(p, record: id) { return e }
        guard p.clickJS("window.__kc.pt.more()") else { return "找不到记录面板的更多按钮" }
        sleep(1.0)
        guard p.clickJS("window.__kc.pt.menu('删除记录')") else { return "找不到「删除记录」菜单" }
        sleep(1.3)
        guard p.clickJS("window.__kc.pt.confirm()") else { return "找不到删除确认按钮" }
        sleep(2.5)
        let (records, rerr) = readRaw(p)
        if let rerr { return rerr }
        if records.contains(where: { ($0["_id"] as? String) == id }) { return "记录 \(id) 没删掉" }
        return nil
    }

    static func delete(_ ids: [String]) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard !ids.isEmpty else { return nil }
        let (pp, msg) = openPage()
        guard let p = pp else { return msg }
        if let e = ready(p, record: nil) { return e }
        for id in ids {
            if let e = removeRecord(p, id) { return e }
        }
        return nil
    }
    // MARK: 联机自检

    /// 读 → 新建（各种字段）→ 核对 → 改 → 核对 → 删 → 核对。
    /// 会在真实的多维表格里建一条测试记录再删掉；不属于离线回归，只能手动跑。
    static func selfTest() -> Bool {
        var ok = true
        func check(_ name: String, _ pass: Bool, _ detail: String = "") {
            print("\(pass ? "✓" : "✗") \(name)\(detail.isEmpty ? "" : "：\(detail)")")
            if !pass { ok = false }
        }
        let st = status(probe: true)
        check("浏览器与登录", st.loggedIn, st.message)
        guard st.loggedIn else { return false }
        let (rows, lerr) = list()
        check("读多维表格", lerr == nil, lerr ?? "\(rows.count) 条")
        guard lerr == nil else { return false }
        let before = rows.compactMap { $0["_id"] as? String }.sorted()
        let tag = "kc-selftest-\(Int(Date().timeIntervalSince1970))"
        let now = FDLark.now()
        let title = "【自检】无头浏览器写入 🐱 \(tag)"
        let fields: [String: Any] = [
            "标题": title,
            "状态": ["待办"], "优先级": ["高"], "来源": ["剪藏"],
            "客户": "自检客户", "来源笔记": "自检笔记", "链接": "https://example.com",
            "本地ID": tag, "备注": "KuroCat 联机自检",
            "负责人": [["id": FDLarkAccount.me().openID]],
            "更新时间": now
        ]
        let (ids, cerr) = create([fields])
        check("新建记录", cerr == nil && ids.count == 1, cerr ?? (ids.first ?? "没拿到 record_id"))
        guard let id = ids.first else { return false }
        let (afterCreate, _) = list()
        let rec = afterCreate.first { ($0["_id"] as? String) == id } ?? [:]
        check("新建后核对 · 标题", (rec["标题"] as? String) == title, rec["标题"] as? String ?? "空")
        check("新建后核对 · 单选", (rec["状态"] as? String) == "待办" && (rec["优先级"] as? String) == "高" && (rec["来源"] as? String) == "剪藏",
              "\(rec["状态"] as? String ?? "空") / \(rec["优先级"] as? String ?? "空") / \(rec["来源"] as? String ?? "空")")
        check("新建后核对 · 文本", (rec["本地ID"] as? String) == tag && (rec["客户"] as? String) == "自检客户" && (rec["链接"] as? String) == "https://example.com")
        check("新建后核对 · 负责人", FDLark.user(rec["负责人"])?.id == meID && !meID.isEmpty, "\(FDLark.user(rec["负责人"])?.name ?? "空") / \(meID)")
        let upd = (rec["更新时间"] as? String) ?? ""
        check("新建后核对 · 更新时间", !upd.isEmpty && upd.prefix(16) == now.prefix(16), upd)

        let title2 = "【自检】改过 \(tag)"
        let uerr = update([id: ["状态": ["已完成"], "完成时间": now, "处理结论": "自检通过", "标题": title2]])
        check("改记录", uerr == nil, uerr ?? "")
        let (afterUpdate, _) = list()
        let rec2 = afterUpdate.first { ($0["_id"] as? String) == id } ?? [:]
        check("改后核对", (rec2["状态"] as? String) == "已完成" && (rec2["处理结论"] as? String) == "自检通过"
              && (rec2["标题"] as? String) == title2 && ((rec2["完成时间"] as? String) ?? "").prefix(16) == now.prefix(16),
              "\(rec2["状态"] as? String ?? "空") / \(rec2["处理结论"] as? String ?? "空") / \(rec2["完成时间"] as? String ?? "空")")

        let derr = delete([id])
        check("删记录", derr == nil, derr ?? "")
        let (end, _) = list()
        check("表恢复原样", end.compactMap { $0["_id"] as? String }.sorted() == before, "\(end.count) 条")
        return ok
    }
}

private extension String {
    /// 放进单引号 JS 字符串里
    var jsEscaped: String {
        replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "")
    }
}
