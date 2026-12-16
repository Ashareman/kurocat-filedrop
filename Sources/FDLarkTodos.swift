//
//  FDLarkTodos.swift
//  待办 ↔ 飞书多维表格「KuroCat 待办」双向同步。
//
//  推：本地没勾的「剪藏待办」写进多维表格（形成工作记录）。
//  拉：飞书里勾掉的，本地也勾掉；转办给别人的，本地不再提醒。
//  清：多维表格只保留剪藏出来的待办，其余记录（知识库 / 生活 / 飞书 / 手工加的）同步时清掉，删前备份到 ~/.filedrop/backup/。
//  两边靠「本地ID」（来源+文本+笔记路径的哈希）对上号，不靠标题猜。
//
//  豆包（办公模式）· 2026-12-10 新增；2026-12-11 改为只保留剪藏待办
//  豆包（办公模式）· 2026-12-16：数据通道可选「无头浏览器」（默认，不再弹飞书授权窗）或「lark-cli」
//

import Foundation

enum FDLarkTodos {

    /// 豆包（办公模式）· 2026-12-10：为本机建的「KuroCat 待办」多维表格
    static let defaultBaseToken = "Vs0CbNQcwa9qrGsXy2hcZZtEn6b"
    static let defaultTableID = "tblceaX9yt2i5R5y"
    static let defaultBaseURL = "https://jq7qlkhaskb.feishu.cn/base/Vs0CbNQcwa9qrGsXy2hcZZtEn6b"

    /// 豆包（办公模式）· 2026-12-16：数据通道
    enum Channel: String {
        case browser   // 无头浏览器：自己起 Chrome，用网页登录态读写，不弹授权窗
        case cli       // lark-cli（--as user）：授权过期会弹飞书登录窗
    }

    struct Summary {
        var ok = false
        var message = ""
        var local = 0
        var remote = 0
        var created = 0
        var updated = 0
        var completed = 0
        var delegated = 0
        var external = 0
        var pruned = 0
        var cleaned = 0
        var conclusions = 0
        var duplicates = 0
        var at = ""

        var text: String {
            var t = "本地 \(local) 条 · 飞书 \(remote) 条 · 新增 \(created) · 更新 \(updated) · " +
            "飞书勾掉 \(completed) · 转办 \(delegated)"
            if pruned > 0 { t += " · 清掉非剪藏 \(pruned) 条" }
            if cleaned > 0 { t += " · 到点自动清理 \(cleaned) 条" }
            if conclusions > 0 { t += " · 写入处理结论 \(conclusions) 条" }
            if duplicates > 0 { t += " · 飞书里有 \(duplicates) 组重复的本地ID（建议在多维表格里删掉旧的那条）" }
            return t
        }
    }

    // MARK: 配置

    private static var todoSection: [String: Any] { FDLark.section("todo") }

    static var baseToken: String {
        let env = ProcessInfo.processInfo.environment["KUROCAT_LARK_TODO_BASE"]
        if let env, !env.isEmpty { return env }
        return (todoSection["base_token"] as? String) ?? defaultBaseToken
    }

    static var tableID: String {
        let env = ProcessInfo.processInfo.environment["KUROCAT_LARK_TODO_TABLE"]
        if let env, !env.isEmpty { return env }
        return (todoSection["table_id"] as? String) ?? defaultTableID
    }

    static var baseURL: String {
        (todoSection["base_url"] as? String) ?? defaultBaseURL
    }

    /// 自动同步间隔（分钟）；0 = 关
    static var autoMinutes: Int {
        get { (todoSection["auto_minutes"] as? Int) ?? 15 }
        set { FDLark.updateState { $0["todo"] = FDLark.section("todo").merging(["auto_minutes": newValue]) { _, b in b } } }
    }

    /// 豆包（办公模式）· 2026-12-16：数据通道，默认无头浏览器
    static var channel: Channel {
        get { Channel(rawValue: (todoSection["channel"] as? String) ?? "") ?? .browser }
        set { FDLark.updateState { $0["todo"] = FDLark.section("todo").merging(["channel": newValue.rawValue]) { _, b in b } } }
    }

    static var lastSync: String { (todoSection["last_sync"] as? String) ?? "" }
    static var lastSummary: String { (todoSection["last_summary"] as? String) ?? "" }

    static func configured() -> Bool { !baseToken.isEmpty && !tableID.isEmpty }

    // MARK: 转办 / 飞书新增

    private static var hiddenCache: Set<String> = []
    private static var hiddenAt = Date.distantPast
    private static let hiddenLock = NSLock()

    private static func hiddenKeys() -> Set<String> {
        hiddenLock.lock(); defer { hiddenLock.unlock() }
        if Date().timeIntervalSince(hiddenAt) < 30 { return hiddenCache }
        let d = (FDLark.section("todo")["delegated"] as? [String: Any]) ?? [:]
        hiddenCache = Set(d.keys)
        hiddenAt = Date()
        return hiddenCache
    }

    static func invalidateCaches() {
        hiddenLock.lock(); hiddenAt = .distantPast; hiddenLock.unlock()
    }

    /// 豆包（办公模式）· 2026-12-15：改标题 —— 多维表格的本地对照表（记录 / 已转办 / 已清理）
    /// 跟着新标题的本地 ID 走，免得下次同步把同一条当成新的再建一遍
    static func rekey(from old: String, to new: String, text: String) {
        guard old != new else { return }
        FDLark.updateState { st in
            var sec = (st["todo"] as? [String: Any]) ?? [:]
            var moved = false
            for name in ["map", "delegated", "cleaned"] {
                guard var d = sec[name] as? [String: Any], let v = d[old] else { continue }
                d.removeValue(forKey: old)
                if name == "map", var m = v as? [String: Any] {
                    m["text"] = text
                    d[new] = m
                } else {
                    d[new] = v
                }
                sec[name] = d
                moved = true
            }
            if moved { st["todo"] = sec }
        }
        invalidateCaches()
    }

    /// 已转办给别人的待办：猫不再提醒
    static func isDelegated(_ t: FDTodo) -> Bool { hiddenKeys().contains(FDDone.key(t)) }

    /// 豆包（办公模式）· 2026-12-11：多维表格只保留剪藏出来的待办，飞书里直接加的记录不再进猫
    static func externalTodos() -> [FDTodo] { [] }

    // MARK: 同步

    private static var running = false
    private static let runLock = NSLock()

    static func sync(completion: ((Summary) -> Void)? = nil) {
        runLock.lock()
        if running {
            runLock.unlock()
            var s = Summary()
            s.message = "正在同步"
            completion?(s)
            return
        }
        running = true
        runLock.unlock()
        FDLark.queue.async {
            let s = syncNow()
            runLock.lock(); running = false; runLock.unlock()
            DispatchQueue.main.async { completion?(s) }
        }
    }

    /// 到点了就同步一次（AppDelegate 每分钟问一次）
    static func autoSyncIfDue() {
        let m = autoMinutes
        guard m > 0, configured() else { return }
        let last = ISO8601DateFormatter().date(from: lastSync) ?? .distantPast
        guard Date().timeIntervalSince(last) >= Double(m) * 60 else { return }
        FDLark.queue.async {
            // 豆包（办公模式）· 2026-12-16：浏览器通道看网页登录态，lark-cli 通道看授权
            if channel == .browser {
                // 没登录时别每分钟都去撞一次登录页：5 分钟探一次
                if Date().timeIntervalSince(lastProbe) < 300 { return }
                lastProbe = Date()
                guard FDBrowserLark.status(probe: true).loggedIn else { return }
            } else {
                guard FDLarkAccount.me().isLoggedIn else { return }
            }
            sync { s in
                if s.ok, s.created + s.updated + s.completed + s.delegated + s.external > 0 {
                    FD.log("待办同步：\(s.text)")
                }
            }
        }
    }

    private static var lastProbe = Date.distantPast

    /// 同步版（后台队列与命令行用）
    static func syncNow() -> Summary {
        var s = Summary()
        let base = baseToken, table = tableID
        guard configured() else { s.message = "还没配置「KuroCat 待办」多维表格"; return s }
        // 豆包（办公模式）· 2026-12-16：默认走无头浏览器通道
        let useBrowser = channel == .browser
        let me = FDLarkAccount.me()
        if useBrowser {
            guard FDBrowserLark.available else { s.message = "找不到 Chrome / Edge，没法用无头浏览器通道"; return s }
            let st = FDBrowserLark.status(probe: true)
            guard st.loggedIn else {
                s.message = "\(st.message)。飞书面板 → 待办 → 扫码登录"
                return s
            }
        } else {
            guard FDLark.cliInstalled else { s.message = "找不到 lark-cli"; return s }
            guard me.isLoggedIn else { s.message = "先登录飞书"; return s }
        }
        // 两边都认的「我」：lark-cli 的 open_id 和浏览器里的数字 userId
        func isMe(_ id: String) -> Bool {
            if !me.openID.isEmpty, id == me.openID { return true }
            if !FDBrowserLark.meID.isEmpty, id == FDBrowserLark.meID { return true }
            return me.openID.isEmpty && FDBrowserLark.meID.isEmpty   // 都不知道自己是谁：不乱判成转办
        }

        var sec = todoSection
        var map = (sec["map"] as? [String: [String: Any]]) ?? [:]
        var delegated = (sec["delegated"] as? [String: [String: Any]]) ?? [:]
        var external = (sec["external"] as? [String: [String: Any]]) ?? [:]
        let now = FDLark.now()

        // 1. 远端
        let (allRemote, listError) = listRecords(base: base, table: table)
        if let listError {
            s.message = "读多维表格失败：\(listError)"
            return s
        }
        s.remote = allRemote.count
        var remote = allRemote

        // 1.1 豆包（办公模式）· 2026-12-11：多维表格只保留剪藏出来的待办，其余记录清掉。
        // 删之前把原样记录备份到 ~/.filedrop/backup/，删错还能找回来。
        let drop = remote.filter { !(FDLark.str($0["本地ID"]) ?? "").hasPrefix("clip-") }
        if !drop.isEmpty {
            s.pruned += deleteWithBackup(drop, base: base, table: table, tag: "prune").count
            remote = remote.filter { (FDLark.str($0["本地ID"]) ?? "").hasPrefix("clip-") }
            map = map.filter { $0.key.hasPrefix("clip-") }
            delegated = delegated.filter { $0.key.hasPrefix("剪藏|") }
            external = [:]
        }

        var remoteByKey: [String: [String: Any]] = [:]
        var dupKeys = Set<String>()
        for r in remote {
            if let k = FDLark.str(r["本地ID"]), !k.isEmpty {
                if remoteByKey[k] != nil { dupKeys.insert(k) }
                remoteByKey[k] = r
            }
        }
        s.duplicates = dupKeys.count

        // 2. 本地（只认剪藏出来的待办）
        let local = FDIdle.scanClips()
        s.local = local.count

        // 2.1 本地状态里没有、飞书里已经有的（换了机器 / 状态丢了）：按「本地ID」认回来，不重复建
        var localByKey: [String: FDTodo] = [:]
        for t in local { localByKey[FDLark.stableKey(source: t.source, text: t.text, noteRel: t.noteRel)] = t }
        for (k, r) in remoteByKey where map[k] == nil {
            let rid = FDLark.str(r["_id"]) ?? ""
            guard !rid.isEmpty else { continue }
            let t = localByKey[k]
            map[k] = ["record_id": rid,
                      "status": FDLark.select(r["状态"]) ?? "",
                      "assignee": FDLark.user(r["负责人"])?.id ?? "",
                      "text": t?.text ?? (FDLark.str(r["标题"]) ?? ""),
                      "noteRel": t?.noteRel ?? "",
                      "noteTitle": t?.noteTitle ?? (FDLark.str(r["来源笔记"]) ?? ""),
                      "source": t?.source ?? (FDLark.select(r["来源"]) ?? "知识库")]
        }

        // 2.2 豆包（办公模式）· 2026-12-11：到点没处理被自动清理的 → 飞书里的记录也删掉（先备份）
        var cleaned = (sec["cleaned"] as? [String: Any]) ?? [:]
        if !cleaned.isEmpty {
            cleaned = cleaned.filter { localByKey[$0.key] == nil }        // 又回到清单里的不算
            let stale = remote.filter { r in
                guard let k = FDLark.str(r["本地ID"]), cleaned[k] != nil else { return false }
                return true
            }
            if !stale.isEmpty {
                let deleted = Set(deleteWithBackup(stale, base: base, table: table, tag: "cleaned"))
                s.cleaned += deleted.count
                // 只把真正删掉的划掉；没删掉的留到下次同步再试
                let gone = Set(stale.compactMap { r -> String? in
                    guard let id = FDLark.str(r["_id"]), deleted.contains(id) else { return nil }
                    return FDLark.str(r["本地ID"])
                })
                remote = remote.filter { !gone.contains(FDLark.str($0["本地ID"]) ?? "") }
                remoteByKey = remoteByKey.filter { !gone.contains($0.key) }
                map = map.filter { !gone.contains($0.key) }
                for k in gone { cleaned.removeValue(forKey: k) }
            }
        }

        // 3. 拉：飞书里勾掉的 → 本地也勾；转办给别人的 → 本地不再提醒
        var doneKeys = FDDone.all()
        for (k, var m) in map {
            guard let r = remoteByKey[k], let rid = FDLark.str(r["_id"]) else { continue }
            m["record_id"] = rid
            let status = FDLark.select(r["状态"]) ?? ""
            let who = FDLark.user(r["负责人"])
            let t = FDTodo(text: m["text"] as? String ?? "",
                           noteRel: m["noteRel"] as? String ?? "",
                           noteTitle: m["noteTitle"] as? String ?? "",
                           modified: Date(),
                           source: m["source"] as? String ?? "知识库")
            // 认回来的记录如果本地已经没有这条待办（noteRel 为空），没法算本地勾选键，也就没法在猫里屏蔽
            let tracked = !t.noteRel.isEmpty
            let dk = FDDone.key(t)
            if status == "已完成" {
                if tracked, !doneKeys.contains(dk) {
                    FDDone.mark(t)
                    FDDone.closeSource(t)
                    doneKeys.insert(dk)
                    s.completed += 1
                }
                if delegated[dk] != nil { delegated.removeValue(forKey: dk) }
            } else if let who, !isMe(who.id) {
                if tracked {
                    if delegated[dk] == nil { s.delegated += 1 }
                    delegated[dk] = ["assignee": who.id, "name": who.name, "at": FDLark.isoNow()]
                }
            } else if delegated[dk] != nil {
                delegated.removeValue(forKey: dk)
                s.delegated += 1
            }
            m["status"] = status
            m["assignee"] = who?.id ?? ""
            map[k] = m
        }

        // 4. 推
        var creates: [[String: Any]] = []
        var createKeys: [String] = []
        var updates: [String: [String: Any]] = [:]
        func merge(_ rid: String, _ f: [String: Any]) {
            updates[rid] = (updates[rid] ?? [:]).merging(f) { a, _ in a }
        }

        for t in local {
            let k = FDLark.stableKey(source: t.source, text: t.text, noteRel: t.noteRel)
            if var m = map[k] {
                if let rid = m["record_id"] as? String, !rid.isEmpty,
                   (m["text"] as? String) != t.text {
                    merge(rid, ["标题": t.text, "更新时间": now])
                    m["text"] = t.text
                    map[k] = m
                }
                continue
            }
            creates.append(fields(for: t, key: k, me: me, now: now))
            createKeys.append(k)
        }

        // 本地勾掉的（done.jsonl）
        if let text = try? String(contentsOf: FDDone.file, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                guard let d = line.data(using: .utf8),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let key = o["key"] as? String else { continue }
                let parts = key.components(separatedBy: "|")
                guard parts.count >= 4 else { continue }
                let source = parts[0]
                let noteTitle = parts[parts.count - 1]
                let noteRel = parts[parts.count - 2]
                let todoText = parts[1..<(parts.count - 2)].joined(separator: "|")
                let k = FDLark.stableKey(source: source, text: todoText, noteRel: noteRel)
                guard var m = map[k], let rid = m["record_id"] as? String, !rid.isEmpty,
                      (m["status"] as? String) != "已完成" else { continue }
                let doneAt = (o["t"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
                merge(rid, ["状态": ["已完成"], "完成时间": stamp(doneAt), "更新时间": now])
                m["status"] = "已完成"
                map[k] = m
            }
        }

        // 本地写了处理结论的（todo-conclusions.jsonl）→ 写进多维表格的「处理结论」列
        if allRemote.contains(where: { $0.keys.contains("处理结论") }) {
            for c in FDTodoConclusion.all() {
                let k = FDLark.stableKey(source: c.source, text: c.text, noteRel: c.noteRel)
                guard let m = map[k], let rid = m["record_id"] as? String, !rid.isEmpty else { continue }
                guard (FDLark.str(remoteByKey[k]?["处理结论"]) ?? "") != c.conclusion else { continue }
                merge(rid, ["处理结论": c.conclusion, "更新时间": now])
                s.conclusions += 1
            }
        }

        // 6. 写远端（串行，每批 200）
        var writeError = ""
        var idx = 0
        while idx < creates.count {
            let end = min(idx + 200, creates.count)
            let chunk = Array(creates[idx..<end])
            let keys = Array(createKeys[idx..<end])
            let (ids, err) = batchCreate(base: base, table: table, records: chunk)
            if let err {
                writeError = err
                break
            }
            guard ids.count == chunk.count else {
                writeError = "写入条数对不上（要 \(chunk.count) 条，返回 \(ids.count) 条）"
                break
            }
            for (i, k) in keys.enumerated() {
                let t = local.first { FDLark.stableKey(source: $0.source, text: $0.text, noteRel: $0.noteRel) == k }
                map[k] = ["record_id": ids[i], "status": "待办", "assignee": me.openID,
                          "text": t?.text ?? "", "noteRel": t?.noteRel ?? "",
                          "noteTitle": t?.noteTitle ?? "", "source": t?.source ?? "知识库"]
            }
            s.created += chunk.count
            idx = end
        }
        if writeError.isEmpty, !updates.isEmpty {
            if useBrowser {
                // 豆包（办公模式）· 2026-12-16：无头浏览器逐条改，写完读回核对
                if let e = FDBrowserLark.update(updates) { writeError = e }
                else { s.updated = updates.count }
            } else {
                let items = updates.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
                var j = 0
                while j < items.count {
                    let end = min(j + 200, items.count)
                    var body: [String: [String: Any]] = [:]
                    for (rid, f) in items[j..<end] { body[rid] = f }
                    let r = FDLark.runJSON(["base", "+record-batch-update", "--base-token", base,
                                            "--table-id", table],
                                           json: ["update_records": body], timeout: 120)
                    if !r.ok {
                        writeError = r.error.isEmpty ? "更新失败" : r.error
                        break
                    }
                    j = end
                }
                if writeError.isEmpty { s.updated = updates.count }
            }
        }

        // 7. 存状态
        sec["base_token"] = base
        sec["table_id"] = table
        sec["map"] = map
        sec["delegated"] = delegated
        sec["external"] = external
        sec["cleaned"] = cleaned
        sec["last_sync"] = FDLark.isoNow()
        sec["last_summary"] = s.text
        FDLark.setSection("todo", sec)
        invalidateCaches()

        s.at = now
        s.ok = writeError.isEmpty
        s.message = writeError.isEmpty ? s.text : "写入多维表格失败：\(writeError)（已写入 \(s.created) 条）"
        FD.log("待办同步：\(s.message)")
        return s
    }

    // MARK: 字段

    /// 豆包（办公模式）· 2026-12-11：这条被自动清理了 —— 下次同步把飞书里的记录也删掉（先备份）
    static func noteCleaned(_ t: FDTodo) {
        let k = FDLark.stableKey(source: t.source, text: t.text, noteRel: t.noteRel)
        FDLark.updateState { st in
            var sec = (st["todo"] as? [String: Any]) ?? [:]
            var cleaned = (sec["cleaned"] as? [String: Any]) ?? [:]
            cleaned[k] = ["text": t.text, "at": FDLark.isoNow()]
            sec["cleaned"] = cleaned
            st["todo"] = sec
        }
    }

    /// 删远端记录：先把原样记录备份到 ~/.filedrop/backup/；备份没落盘就不删。返回真正删掉的 record_id
    private static func deleteWithBackup(_ records: [[String: Any]], base: String, table: String, tag: String) -> [String] {
        guard !records.isEmpty else { return [] }
        let dir = FD.stateFile("backup")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = FDLark.now().replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "-")
        let file = dir.appendingPathComponent("lark-todos-\(tag)-\(name).json")
        var backedUp = false
        if let d = try? JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted]) {
            do { try d.write(to: file); backedUp = true } catch { FD.log("备份待删记录失败：\(error.localizedDescription)") }
        }
        // 备份没落盘就不删，宁可留着也不让记录凭空消失
        var ids = backedUp ? records.compactMap { FDLark.str($0["_id"]) }.filter { !$0.isEmpty } : []
        var deleted: [String] = []
        if channel == .browser {
            // 豆包（办公模式）· 2026-12-16：无头浏览器逐条删（面板里点「删除记录」），删完读回核对
            if !ids.isEmpty {
                if let e = FDBrowserLark.delete(ids) {
                    FD.log("删除多维表格记录失败（\(tag)）：\(e)")
                } else {
                    deleted = ids
                }
            }
            return deleted
        }
        while !ids.isEmpty {
            let chunk = Array(ids.prefix(50))
            var args = ["base", "+record-delete", "--base-token", base, "--table-id", table]
            for id in chunk { args += ["--record-id", id] }
            args.append("--yes")
            let r = FDLark.run(args, timeout: 120)
            guard r.ok else {
                FD.log("删除多维表格记录失败（\(tag)）：\(r.error.isEmpty ? "删除失败" : r.error)")
                break
            }
            deleted += chunk
            ids.removeFirst(chunk.count)
        }
        return deleted
    }

    private static func fields(for t: FDTodo, key: String, me: FDLarkIdentity, now: String) -> [String: Any] {
        let prio = ["high": "高", "low": "低"][t.urgency] ?? "中"
        let src = ["飞书": "飞书消息", "任务": "飞书任务", "飞书表格": "飞书表格"][t.source] ?? t.source
        return [
            "标题": t.text,
            "状态": ["待办"],
            "优先级": [prio],
            "来源": [src],
            "客户": customer(of: t),
            "负责人": [["id": me.openID]],
            "来源笔记": t.noteTitle,
            "链接": t.link ?? "",
            "本地ID": key,
            "备注": "KuroCat 同步",
            "更新时间": now
        ]
    }

    /// 这条待办属于哪个客户：先看笔记在不在客户目录，再看正文里有没有客户名
    static func customer(of t: FDTodo) -> String {
        let comps = t.noteRel.split(separator: "/").map(String.init)
        if let i = comps.firstIndex(of: "04_客户项目"), i + 1 < comps.count {
            return comps[i + 1]
                .replacingOccurrences(of: "客户-", with: "")
                .replacingOccurrences(of: ".md", with: "")
        }
        for n in FDLark.knownCustomers() where t.text.localizedCaseInsensitiveContains(n) { return n }
        return ""
    }

    private static func stamp(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        return df.string(from: d)
    }

    // MARK: 多维表格读写

    /// 读整张表；失败给一句错误
    static func listRecords(base: String, table: String) -> ([[String: Any]], String?) {
        // 豆包（办公模式）· 2026-12-16：无头浏览器通道
        if channel == .browser { return FDBrowserLark.list() }
        var out: [[String: Any]] = []
        var offset = 0
        while true {
            let r = FDLark.run(["base", "+record-list", "--base-token", base, "--table-id", table,
                                "--limit", "200", "--offset", "\(offset)", "--format", "json"],
                               timeout: 120)
            guard r.ok, let rows = r.data["data"] as? [[Any]],
                  let fields = r.data["fields"] as? [String],
                  let ids = r.data["record_id_list"] as? [String] else {
                return (out, r.error.isEmpty ? "没有返回记录" : r.error)
            }
            for (i, row) in rows.enumerated() where i < ids.count {
                var rec: [String: Any] = ["_id": ids[i]]
                for (j, name) in fields.enumerated() where j < row.count { rec[name] = row[j] }
                out.append(rec)
            }
            let more = (r.data["has_more"] as? Bool) ?? false
            if !more || rows.isEmpty { break }
            offset += rows.count
        }
        return (out, nil)
    }

    static func batchCreate(base: String, table: String, records: [[String: Any]]) -> ([String], String?) {
        // 豆包（办公模式）· 2026-12-16：无头浏览器通道
        if channel == .browser { return FDBrowserLark.create(records) }
        let r = FDLark.runJSON(["base", "+record-batch-create", "--base-token", base, "--table-id", table],
                               json: ["create_records": records], timeout: 120)
        guard r.ok else { return ([], r.error.isEmpty ? "创建失败" : r.error) }
        return ((r.data["record_id_list"] as? [String]) ?? [], nil)
    }
}
