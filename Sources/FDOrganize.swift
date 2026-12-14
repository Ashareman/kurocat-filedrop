//
//  FDOrganize.swift
//  两级归档：五大类 → 类内二次归纳（客户 / 主题子文件夹），必要时自动建文件夹。
//

import AppKit

// MARK: - 目录布局

struct FDLayout {
    /// 归档根目录。豆包（办公模式）· 2026-12-14：`FILEDROP_LAYOUT_ROOT` 只给命令行自检用，指向临时目录
    static var root: URL {
        if let p = ProcessInfo.processInfo.environment["FILEDROP_LAYOUT_ROOT"], !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    }

    /// 五大类。客户资料直接复用已有的「客户项目」目录，不动任何现有文件。
    /// 五大类来自 `~/.filedrop/categories.json`（[{ "name": 显示名, "dir": 实际目录名 }]），
    /// 没有配置文件时用这套中性默认值。
    static let categories: [(name: String, dir: URL)] = {
        let p = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".filedrop/categories.json")
        if let d = try? Data(contentsOf: p),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: String]] {
            let mapped = arr.compactMap { o -> (String, URL)? in
                guard let n = o["name"], let dir = o["dir"], !n.isEmpty, !dir.isEmpty else { return nil }
                return (n, root.appendingPathComponent(dir))
            }
            if !mapped.isEmpty { return mapped }
        }
        return [
            ("客户资料", root.appendingPathComponent("客户项目")),
            ("公司资料", root.appendingPathComponent("公司资料")),
            ("个人隐私资料", root.appendingPathComponent("个人隐私资料")),
            ("学习资料", root.appendingPathComponent("学习资料")),
            ("紧急资料", root.appendingPathComponent("紧急资料")),
        ]
    }()

    /// 公司类别的显示名（categories 的第二项），源码里不写死
    static var companyName: String {
        categories.count > 1 ? categories[1].name : "公司资料"
    }

    /// 客户类别的显示名（categories 的第一项），豆包（办公模式）· 2026-12-11
    static var clientName: String {
        categories.first?.name ?? "客户资料"
    }

    static func dir(for category: String) -> URL? {
        categories.first { $0.name == category }?.dir
    }

    /// 缺就建，建失败返回 nil
    @discardableResult
    static func ensure(_ url: URL) -> URL? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDir) { return isDir.boolValue ? url : nil }
        do { try fm.createDirectory(at: url, withIntermediateDirectories: true); return url }
        catch { FD.log("建目录失败 \(url.lastPathComponent)：\(error.localizedDescription)"); return nil }
    }

    /// 只统计桌面下一级目录（用于判断哪些类还没建）
    static func existingCategories() -> [String] {
        categories.filter {
            var d: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.dir.path, isDirectory: &d) && d.boolValue
        }.map { $0.name }
    }
}

// MARK: - 二级归属

enum FDOrganize {

    /// 文档类型 → 子文件夹。文件名命中算 3 分，正文命中算 1 分，取最高分
    static func docType(_ name: String, content: String?) -> String {
        let n = name.lowercased()
        let c = String((content ?? "").prefix(1200)).lowercased()
        let groups: [(String, [String])] = [
            ("认证资料", ["认证", "fcc", "ce认证", "cta", "入网", "srrc", "ccc", "证书", "认证报告", "carrier"]),
            ("硬件资料", ["原理图", "pcb", "smt", "硬件", "设计指南", "位号图", "射频", "layout", "bom",
                        "datasheet", "schematic", "checklist", "结构", "天线", "散热"]),
            ("问题与日志", ["问题", "issue", "log", "日志", "不良", "fail", "异常", "分析", "排查", "bug",
                         "个案", "客诉", "返修", "失效", "fail"]),
            ("软件与代码", [".patch", ".diff", "sdk", "源码", "编译", "固件", "版本", "release note",
                         "code", "git", "烧录", "驱动"]),
            ("商务", ["报价", "sow", "合同", "商务", "订单", "invoice", "付款", "价格", "quotation"]),
            ("汇报与会议", ["周报", "月报", "会议", "纪要", "汇报", "计划", "总结", "策划", "方案",
                         "建议书", "复盘", "述职"]),
            ("培训与资料", ["培训", "教程", "课程", "入门", "手册", "指南", "白皮书", "笔记"]),
        ]
        // 短词（≤3 字符，纯拉丁）要求独立成词，否则 "po" 会命中 "porting"
        func match(_ haystack: String, _ k: String) -> Bool {
            if k.count > 3 || k.unicodeScalars.contains(where: { $0.value > 0x4E00 }) {
                return haystack.contains(k)
            }
            var idx = haystack.startIndex
            while let r = haystack.range(of: k, range: idx..<haystack.endIndex) {
                let before = r.lowerBound == haystack.startIndex ? " " : haystack[haystack.index(before: r.lowerBound)]
                let after = r.upperBound == haystack.endIndex ? " " : haystack[r.upperBound]
                let okBefore = !before.isLetter && !before.isNumber
                let okAfter = !after.isLetter && !after.isNumber
                if okBefore && okAfter { return true }
                idx = r.upperBound
            }
            return false
        }

        var best = ("通用文档", 0)
        for (label, ks) in groups {
            var score = 0
            for k in ks {
                if match(n, k) { score += 3 }
                if match(c, k) { score += 1 }
            }
            if score > best.1 { best = (label, score) }
        }
        return best.1 >= 2 ? best.0 : "通用文档"
    }

    /// 公司内部资料的二级
    static func companySub(_ name: String, content: String?) -> String {
        let s = (name + " " + (content?.prefix(600).description ?? "")).lowercased()
        if s.contains("周报") || s.contains("月报") || s.contains("汇报") { return "周报与汇报" }
        if s.contains("制度") || s.contains("流程") || s.contains("规范") || s.contains("sop") { return "制度与流程" }
        if s.contains("会议") || s.contains("纪要") { return "会议纪要" }
        if s.contains("fibocom") || s.contains("原厂") || s.contains("模块手册") { return "原厂资料" }
        if s.contains("kpi") || s.contains("考核") || s.contains("绩效") { return "绩效与考核" }
        return docType(name, content: content)
    }

    /// 个人隐私二级
    static func privateSub(_ name: String) -> String {
        let s = name.lowercased()
        if s.contains("身份证") || s.contains("户口") || s.contains("护照") || s.contains("学历") || s.contains("简历") { return "证件" }
        if s.contains("银行") || s.contains("社保") || s.contains("公积金") || s.contains("税") || s.contains("工资") { return "财务" }
        if s.contains("合同") || s.contains("协议") || s.contains("offer") { return "合同" }
        if s.contains("体检") || s.contains("病历") || s.contains("保险") { return "健康" }
        if s.contains("照片") || s.contains("截图") || s.hasSuffix(".png") || s.hasSuffix(".jpg") { return "照片" }
        return "其他"
    }

    static func studySub(_ name: String) -> String {
        let s = name.lowercased()
        if s.contains("课程") || s.contains("教程") || s.contains("教学") || s.contains("video") || s.contains("视频") { return "课程" }
        if s.contains("书") || s.contains("book") || s.contains("pdf") { return "书籍" }
        if s.contains("笔记") || s.contains("note") { return "笔记" }
        return "其他"
    }

    // MARK: 一级判定

    struct Plan {
        var category: String
        var sub: String
        var reason: String
    }

    static let privateKeys = ["身份证", "户口", "护照", "银行", "社保", "公积金", "工资", "简历", "offer",
                              "体检", "病历", "保险单", "密码", "私人"]
    static let urgentKeys = ["紧急", "加急", "urgent", "asap", "today", "今天必须", "马上"]
    static let companyKeys = ["周报", "月报", "制度", "流程", "规范", "sop", "kpi", "考核", "绩效",
                              "会议纪要", "内部", "培训通知", "报销", "请假", "原厂"]
    static let studyKeys = ["教程", "课程", "学习", "培训", "笔记", "书籍", "白皮书", "入门", "原理"]

    /// 给一个文件出方案：先看内容/名字里的类别词，最后才落到客户匹配
    static func plan(fileName: String, content: String?, clientMatched: String?) -> Plan {
        // 你自己改过两次以上，就按你改的来
        if let (label, n) = FDLearn.bestLabel(fileName: fileName), n >= 2 {
            let parts = label.split(separator: "/").map(String.init)
            if parts.count >= 2, FDLayout.dir(for: parts[0]) != nil {
                return Plan(category: parts[0],
                            sub: parts.dropFirst().joined(separator: "/"),
                            reason: "你以前这么归过 \(n) 次")
            }
        }

        let s = (fileName + " " + (content?.prefix(1200).description ?? "")).lowercased()
        func hit(_ ks: [String]) -> String? { ks.first { s.contains($0.lowercased()) } }

        if let k = hit(privateKeys) {
            return Plan(category: "个人隐私资料", sub: privateSub(fileName), reason: "命中「\(k)」")
        }
        if let k = hit(urgentKeys) {
            return Plan(category: "紧急资料", sub: "待处理", reason: "命中「\(k)」")
        }
        if let c = clientMatched {
            let t = docType(fileName, content: content)
            return Plan(category: "客户资料", sub: "\(c)/\(t)", reason: "客户「\(c)」＋\(t)")
        }
        if let k = hit(companyKeys) {
            return Plan(category: FDLayout.companyName, sub: companySub(fileName, content: content), reason: "命中「\(k)」")
        }
        if let k = hit(studyKeys) {
            return Plan(category: "学习资料", sub: studySub(fileName), reason: "命中「\(k)」")
        }
        return Plan(category: FDLayout.companyName, sub: docType(fileName, content: content), reason: "没匹配到客户，归公司资料")
    }

    /// 每个类别允许的二级名称（约束模型不要自由发挥）
    static func allowedTargets(category: String) -> [String] {
        if category == FDLayout.companyName {
            return ["周报与汇报", "制度与流程", "会议纪要", "原厂资料", "绩效与考核"] + docTypes
        }
        switch category {
        case "客户资料": return []
        case "个人隐私资料": return ["证件", "财务", "合同", "健康", "照片", "其他"]
        case "学习资料": return ["课程", "书籍", "笔记", "其他"]
        default: return ["待处理"]
        }
    }

    static let docTypes = ["认证资料", "硬件资料", "问题与日志", "软件与代码", "商务", "汇报与会议", "培训与资料", "通用文档"]

    /// 二级候选（供面板展示）
    static func subCandidates(category: String, fileName: String?, content: String?) -> [String] {
        let name = fileName ?? ""
        if category == FDLayout.companyName {
            let base = ["周报与汇报", "制度与流程", "会议纪要", "原厂资料", "绩效与考核"]
            let t = companySub(name, content: content)
            return [t] + base.filter { $0 != t }
        }
        switch category {
        case "客户资料":
            return FDMatcher.shared.slots(for: fileName, content: content)
        case "个人隐私资料":
            let base = ["证件", "财务", "合同", "健康", "照片"]
            let t = privateSub(name)
            return [t] + base.filter { $0 != t }
        case "学习资料":
            let base = ["课程", "书籍", "笔记", "其他"]
            let t = studySub(name)
            return [t] + base.filter { $0 != t }
        default:
            return ["待处理"]
        }
    }
}
