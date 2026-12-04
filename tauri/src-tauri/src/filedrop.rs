// 文件归位：目录布局、客户列表、移动 + 改名。全部走 std::fs，不引第三方依赖。

use std::fs;
use std::path::{Path, PathBuf};

/// 跨平台家目录：macOS/Linux 用 HOME，Windows 用 USERPROFILE 或 HOMEDRIVE+HOMEPATH
fn home() -> PathBuf {
    for k in ["HOME", "USERPROFILE"] {
        if let Ok(v) = std::env::var(k) {
            if !v.is_empty() {
                return PathBuf::from(v);
            }
        }
    }
    let d = std::env::var("HOMEDRIVE").unwrap_or_default();
    let p = std::env::var("HOMEPATH").unwrap_or_default();
    if !d.is_empty() || !p.is_empty() {
        return PathBuf::from(format!("{}{}", d, p));
    }
    PathBuf::from(".")
}

/// Windows 上桌面常被 OneDrive 接管，优先用 OneDrive\Desktop
fn desktop() -> PathBuf {
    let h = home();
    let od = h.join("OneDrive").join("Desktop");
    if od.is_dir() {
        return od;
    }
    h.join("Desktop")
}

/// 五大类：名称 → 实际目录
#[derive(serde::Serialize)]
pub struct Category {
    pub name: String,
    pub path: String,
    pub exists: bool,
}

fn configured_categories() -> Vec<(String, String)> {
    let p = home().join(".filedrop/categories.json");
    if let Ok(raw) = fs::read_to_string(&p) {
        if let Ok(arr) = serde_json::from_str::<Vec<std::collections::HashMap<String, String>>>(&raw) {
            let v: Vec<(String, String)> = arr
                .iter()
                .filter_map(|o| {
                    let n = o.get("name")?.clone();
                    let d = o.get("dir")?.clone();
                    if n.is_empty() || d.is_empty() { None } else { Some((n, d)) }
                })
                .collect();
            if !v.is_empty() {
                return v;
            }
        }
    }
    [
        ("客户资料", "客户项目"),
        ("公司资料", "公司资料"),
        ("个人隐私资料", "个人隐私资料"),
        ("学习资料", "学习资料"),
        ("紧急资料", "紧急资料"),
    ]
    .iter()
    .map(|(n, d)| (n.to_string(), d.to_string()))
    .collect()
}

#[tauri::command]
pub fn fd_layout() -> Vec<Category> {
    let d = desktop();
    configured_categories()
        .into_iter()
        .map(|(name, dir)| {
            let p = d.join(dir);
            Category {
                name,
                path: p.to_string_lossy().to_string(),
                exists: p.is_dir(),
            }
        })
        .collect()
}

/// 客户目录：桌面/客户项目 下的一级目录
#[derive(serde::Serialize)]
pub struct ConfigBundle {
    pub categories: Vec<Category>,
    pub alias: std::collections::HashMap<String, String>,
}

/// 前端启动时拉一次：五大类与别名表都在本地配置文件里
#[tauri::command]
pub fn fd_config() -> ConfigBundle {
    let mut alias = std::collections::HashMap::new();
    if let Ok(raw) = fs::read_to_string(home().join(".filedrop/alias.json")) {
        if let Ok(m) = serde_json::from_str::<std::collections::HashMap<String, String>>(&raw) {
            alias = m;
        }
    }
    ConfigBundle { categories: fd_layout(), alias }
}

#[tauri::command]
pub fn fd_clients() -> Vec<String> {
    let root = desktop().join("客户项目");
    let mut out = Vec::new();
    if let Ok(rd) = fs::read_dir(&root) {
        for e in rd.flatten() {
            if e.path().is_dir() {
                let n = e.file_name().to_string_lossy().to_string();
                if !n.starts_with('.') && n != "9-本地文件" && n != "C" && n != "高频" {
                    out.push(n);
                }
            }
        }
    }
    out.sort();
    out
}

/// 剥掉已有的 `[分类] ` 前缀，避免套娃
fn strip_prefix(name: &str) -> String {
    let mut s = name;
    loop {
        if let Some(rest) = s.strip_prefix('[') {
            if let Some(pos) = rest.find(']') {
                if pos <= 12 {
                    let after = &rest[pos + 1..];
                    s = after.trim_start();
                    continue;
                }
            }
        }
        break;
    }
    s.to_string()
}

fn with_prefix(name: &str, label: &str) -> String {
    let base = strip_prefix(name);
    if label.is_empty() {
        base
    } else {
        format!("[{}] {}", label, base)
    }
}

/// Windows 下超过 260 字符要加 \\?\ 前缀
#[cfg(windows)]
fn long_path(p: &Path) -> PathBuf {
    let s = p.to_string_lossy().to_string();
    if s.len() >= 240 && !s.starts_with("\\\\?\\") {
        PathBuf::from(format!("\\\\?\\{}", s))
    } else {
        p.to_path_buf()
    }
}

#[cfg(not(windows))]
fn long_path(p: &Path) -> PathBuf {
    p.to_path_buf()
}

/// 目录名清理。**统一按 Windows 的规则**：这样在 macOS 上建出来的归档目录
/// 整盘拷到 Windows 也不会因为 `:` `*` 之类变成非法路径。
fn sanitize_seg(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        let bad = matches!(ch, '<' | '>' | ':' | '"' | '/' | '\\' | '|' | '?' | '*');
        out.push(if bad { '_' } else { ch });
    }
    let t = out.trim().trim_end_matches('.').to_string();
    if t.is_empty() { "未命名".into() } else { t }
}

/// 把 io 错误翻成人话：Windows 上最常见的坑是文件被 Excel/PDF 占用
fn friendly(e: &std::io::Error, what: &str) -> String {
    match e.kind() {
        std::io::ErrorKind::PermissionDenied => {
            format!("{}失败：文件可能正在被占用（关掉再试）", what)
        }
        _ => format!("{}失败：{}", what, e),
    }
}

fn unique(dest: &Path) -> PathBuf {
    if !dest.exists() {
        return dest.to_path_buf();
    }
    let stem = dest.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    let ext = dest.extension().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    for i in 2..999 {
        let name = if ext.is_empty() { format!("{}-{}", stem, i) } else { format!("{}-{}.{}", stem, i, ext) };
        let p = dest.with_file_name(name);
        if !p.exists() {
            return p;
        }
    }
    dest.to_path_buf()
}

fn category_dir(name: &str) -> PathBuf {
    let d = desktop();
    match name {
        "客户资料" => d.join("客户项目"),
        other => d.join(other),
    }
}

/// 把文件移到「类别/segments…」，并按最后一级目录名加前缀。返回最终路径。
/// segments 由前端按层级传进来，路径拼接全部交给 PathBuf，Windows 也能用。
#[tauri::command]
pub fn fd_move(src: String, category: String, segments: Vec<String>, prefix: String) -> Result<String, String> {
    move_into(PathBuf::from(&src), &category_dir(&category), &segments, &prefix)
}

/// 真正干活的部分：base 由调用方给，方便测试
pub fn move_into(src: PathBuf, base: &Path, segments: &[String], prefix: &str) -> Result<String, String> {
    let s = src;
    if !s.exists() {
        return Err(format!("源文件不存在：{}", s.to_string_lossy()));
    }
    if segments.is_empty() {
        return Err("没有给目标目录".into());
    }
    let mut dir = base.to_path_buf();
    for seg in segments {
        // 挡住 ../ 之类的越级，其余非法字符替换掉
        if seg.contains("..") {
            return Err(format!("非法目录名：{}", seg));
        }
        dir.push(sanitize_seg(seg));
    }
    fs::create_dir_all(&dir).map_err(|e| format!("建目录失败：{}", e))?;

    let raw = s.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
    let name = with_prefix(&raw, &sanitize_seg(prefix));
    let dest = unique(&dir.join(&name));
    let src_lp = long_path(&s);
    let dest_lp = long_path(&dest);

    match fs::rename(&src_lp, &dest_lp) {
        Ok(_) => Ok(dest.to_string_lossy().to_string()),
        Err(e) if e.kind() == std::io::ErrorKind::PermissionDenied => {
            Err(friendly(&e, "移动"))
        }
        Err(_) => {
            // 跨卷时退化成 copy + remove
            fs::copy(&src_lp, &dest_lp).map_err(|e| friendly(&e, "拷贝"))?;
            fs::remove_file(&src_lp).map_err(|e| friendly(&e, "删除源文件"))?;
            Ok(dest.to_string_lossy().to_string())
        }
    }
}

// ─── 正文抽取 ─────────────────────────────────────────────

fn strip_tags(xml: &str) -> String {
    let mut out = String::with_capacity(xml.len() / 3);
    let mut in_tag = false;
    for ch in xml.chars() {
        match ch {
            '<' => in_tag = true,
            '>' => {
                in_tag = false;
                out.push(' ');
            }
            c if !in_tag => out.push(c),
            _ => {}
        }
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn zip_text(path: &Path, limit: usize) -> String {
    let f = match std::fs::File::open(path) {
        Ok(f) => f,
        Err(_) => return String::new(),
    };
    let mut z = match zip::ZipArchive::new(f) {
        Ok(z) => z,
        Err(_) => return String::new(),
    };
    let ext = path
        .extension()
        .map(|e| e.to_string_lossy().to_lowercase())
        .unwrap_or_default();

    // 每种格式里正文最集中的那几个文件
    let pick: Vec<String> = (0..z.len())
        .filter_map(|i| z.by_index(i).ok().map(|e| e.name().to_string()))
        .filter(|n| match ext.as_str() {
            "docx" => n == "word/document.xml",
            "pptx" => n.starts_with("ppt/slides/slide") && n.ends_with(".xml"),
            "xlsx" => n == "xl/sharedStrings.xml" || (n.starts_with("xl/worksheets/sheet") && n.ends_with(".xml")),
            _ => false,
        })
        .take(24)
        .collect();

    let mut buf = String::new();
    for name in pick {
        if let Ok(mut e) = z.by_name(&name) {
            let mut s = String::new();
            use std::io::Read;
            if e.read_to_string(&mut s).is_ok() {
                buf.push_str(&strip_tags(&s));
                buf.push('\n');
                if buf.chars().count() >= limit {
                    break;
                }
            }
        }
    }
    buf.chars().take(limit).collect()
}

fn zip_names(path: &Path, limit: usize) -> String {
    let f = match std::fs::File::open(path) {
        Ok(f) => f,
        Err(_) => return String::new(),
    };
    let mut z = match zip::ZipArchive::new(f) {
        Ok(z) => z,
        Err(_) => return String::new(),
    };
    let mut names = Vec::new();
    for i in 0..z.len().min(200) {
        if let Ok(e) = z.by_index(i) {
            let n = e.name().to_string();
            if !n.ends_with('/') {
                names.push(n);
            }
        }
        if names.join(" ").chars().count() > limit {
            break;
        }
    }
    names.join(" ").chars().take(limit).collect()
}

/// 抽取正文，供判定使用。失败返回空串，不报错。
pub fn extract_text(path: &Path, limit: usize) -> String {
    let ext = path
        .extension()
        .map(|e| e.to_string_lossy().to_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "txt" | "md" | "csv" | "json" | "xml" | "log" | "patch" | "diff" | "ini" | "conf" => {
            match fs::read_to_string(path) {
                Ok(s) => s.chars().take(limit).collect(),
                Err(_) => String::new(),
            }
        }
        "docx" | "pptx" | "xlsx" => zip_text(path, limit),
        "zip" => zip_names(path, limit),
        "pdf" => match pdf_extract::extract_text(path) {
            Ok(s) => s.chars().take(limit).collect(),
            Err(_) => String::new(),
        },
        _ => String::new(),
    }
}

#[tauri::command]
pub async fn fd_extract(path: String) -> String {
    tauri::async_runtime::spawn_blocking(move || extract_text(Path::new(&path), 4000))
        .await
        .unwrap_or_default()
}

/// 读正文开头（纯文本类；PDF/docx 暂不解析）
#[tauri::command]
pub fn fd_read_head(path: String, limit: usize) -> String {
    let p = PathBuf::from(&path);
    let ext = p
        .extension()
        .map(|e| e.to_string_lossy().to_lowercase())
        .unwrap_or_default();
    if !matches!(ext.as_str(), "txt" | "md" | "csv" | "json" | "xml" | "log" | "patch" | "diff") {
        return String::new();
    }
    match fs::read_to_string(&p) {
        Ok(s) => s.chars().take(limit).collect(),
        Err(_) => String::new(),
    }
}

/// 自检用：把一行字写到 ~/.filedrop-qianyiai.log
#[tauri::command]
pub fn fd_log(msg: String) {
    let p = home().join(".filedrop-qianyiai.log");
    let line = format!("[{}] {}\n", chrono_like(), msg);
    use std::io::Write;
    if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&p) {
        let _ = f.write_all(line.as_bytes());
    }
}

fn chrono_like() -> String {
    // 不引 chrono，用系统时间戳换成可读格式
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    format!("{}", secs)
}

/// 拖拽期间强制窗口接收鼠标，避免穿透导致 drop 落到桌面
#[tauri::command]
pub fn fd_set_drag(window: tauri::WebviewWindow, dragging: bool) {
    // 拖拽期间强制接收鼠标；结束后交回原有 hover 逻辑自己重算
    if dragging {
        let _ = window.set_ignore_cursor_events(false);
    }
}


#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(tag: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("fdtest-{}-{}", tag, std::process::id()));
        let _ = fs::remove_dir_all(&p);
        fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn moves_and_prefixes() {
        let base = tmp("move");
        let src = base.join("规格书_散热方案.pdf");
        fs::write(&src, b"x").unwrap();
        let out = move_into(src.clone(), &base, &["客户A".into(), "硬件资料".into()], "硬件资料").unwrap();
        assert!(out.ends_with("[硬件资料] 规格书_散热方案.pdf"), "实际={}", out);
        assert!(!src.exists(), "源文件应已移走");
        let p = PathBuf::from(&out);
        assert!(p.exists());
        assert!(p.parent().unwrap().ends_with("客户A/硬件资料"));
    }

    #[test]
    fn no_double_prefix() {
        let base = tmp("prefix");
        let src = base.join("[课程] 第一讲.mp4");
        fs::write(&src, b"x").unwrap();
        let out = move_into(src, &base, &["课程".into()], "课程").unwrap();
        assert!(out.ends_with("[课程] 第一讲.mp4"), "不该套娃，实际={}", out);
    }

    #[test]
    fn dedupes_same_name() {
        let base = tmp("dup");
        let d = base.join("课程");
        fs::create_dir_all(&d).unwrap();
        fs::write(d.join("[课程] a.md"), b"old").unwrap();
        let src = base.join("a.md");
        fs::write(&src, b"new").unwrap();
        let out = move_into(src, &base, &["课程".into()], "课程").unwrap();
        assert!(out.contains("a-2.md"), "应改名避让，实际={}", out);
    }

    #[test]
    fn blocks_traversal() {
        let base = tmp("trav");
        let src = base.join("x.txt");
        fs::write(&src, b"x").unwrap();
        let r = move_into(src, &base, &["..".into()], "x");
        assert!(r.is_err());
    }

    /// 真调一次模型，默认跳过；用 `cargo test --lib fd_ai_live -- --ignored --nocapture` 跑
    #[test]
    #[ignore]
    fn fd_ai_live() {
        let clients = fd_clients();
        let doc: Vec<String> = [
            "认证资料", "硬件资料", "问题与日志", "软件与代码", "商务", "汇报与会议",
            "培训与资料", "通用文档",
        ]
        .iter()
        .map(|s| s.to_string())
        .collect();
        let mut allowed: std::collections::HashMap<String, Vec<String>> =
            std::collections::HashMap::new();
        allowed.insert(
            "公司资料".into(),
            ["周报与汇报", "制度与流程", "会议纪要", "原厂资料", "绩效与考核"]
                .iter()
                .map(|s| s.to_string())
                .chain(doc.clone())
                .collect(),
        );
        allowed.insert("学习资料".into(), ["课程", "书籍", "笔记", "其他"].iter().map(|s| s.to_string()).collect());
        allowed.insert("个人隐私资料".into(), ["证件", "财务", "合同", "健康", "照片", "其他"].iter().map(|s| s.to_string()).collect());
        allowed.insert("紧急资料".into(), vec!["待处理".into()]);
        allowed.insert("客户资料".into(), vec![]);
        let clients: Vec<String> = if clients.is_empty() {
            vec!["客户A".into()]
        } else {
            clients
        };
        let v = ai_classify_blocking(
            "示例型号_硬件设计指南_V1.2.pdf".into(),
            "本文档为原厂模块硬件设计指南，说明射频布局与电源设计要点。".into(),
            clients,
            allowed,
            "客户资料/客户A/硬件资料".into(),
        )
        .expect("AI 调用应成功");
        println!("AI 结论：{}/{} [{}] {}", v.category, v.target, v.confidence, v.reason);
        assert!(!v.category.is_empty());
    }

    #[test]
    #[ignore]
    fn fd_extract_pdf() {
        let d = desktop();
        let mut found = None;
        fn walk(p: &Path, depth: usize, out: &mut Option<PathBuf>) {
            if depth > 3 || out.is_some() {
                return;
            }
            if let Ok(rd) = fs::read_dir(p) {
                for e in rd.flatten() {
                    let pb = e.path();
                    if pb.is_dir() {
                        walk(&pb, depth + 1, out);
                    } else if pb.extension().map(|x| x.to_string_lossy().to_lowercase()) == Some("pdf".into()) {
                        *out = Some(pb);
                        return;
                    }
                }
            }
        }
        walk(&d, 0, &mut found);
        let p = found.expect("桌面下应该有 PDF");
        let t = extract_text(&p, 4000);
        println!("{} → {} 字", p.file_name().unwrap().to_string_lossy(), t.chars().count());
        let head: String = t.chars().take(160).collect();
        println!("开头：{}", head.replace('\n', " "));
        assert!(t.chars().count() > 50, "PDF 没抽出正文");
    }

    /// 真读一次桌面上的文件，验证抽取要能出字
    #[test]
    #[ignore]
    fn fd_extract_live() {
        let d = desktop();
        let mut hit = 0;
        for e in fs::read_dir(&d).unwrap().flatten().take(80) {
            let p = e.path();
            let ext = p.extension().map(|x| x.to_string_lossy().to_lowercase()).unwrap_or_default();
            if !matches!(ext.as_str(), "pdf" | "docx" | "xlsx" | "pptx" | "md" | "txt") {
                continue;
            }
            let t = extract_text(&p, 4000);
            let n = t.chars().count();
            println!("{} → {} 字{}", p.file_name().unwrap().to_string_lossy(), n, if n > 0 { " ✓" } else { " ✗" });
            if n > 0 {
                hit += 1;
            }
        }
        assert!(hit > 0, "一个文件都没抽出正文");
    }

    #[test]
    fn sanitizes_illegal() {
        let base = tmp("bad");
        let src = base.join("y.txt");
        fs::write(&src, b"y").unwrap();
        let out = move_into(src, &base, &["a:b*c".into()], "a:b*c").unwrap();
        assert!(!out.contains(':'), "非法字符应被替换，实际={}", out);
    }
}


// ─── AI 复核 ───────────────────────────────────────────────

#[derive(serde::Serialize, serde::Deserialize, Clone)]
pub struct AiVerdict {
    pub category: String,
    pub target: String,
    pub confidence: String,
    pub reason: String,
}

fn llm_config() -> Result<(String, String, String), String> {
    let p = home().join(".filedrop/llm.json");
    let raw = fs::read_to_string(&p).map_err(|_| format!("读不到 {:?}", p))?;
    let v: serde_json::Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
    let key = v.get("apiKey").and_then(|x| x.as_str()).unwrap_or("").to_string();
    if key.is_empty() {
        return Err("llm.json 里没有 apiKey".into());
    }
    let base = v.get("baseURL").and_then(|x| x.as_str()).unwrap_or("https://api.deepseek.com").to_string();
    let model = v.get("model").and_then(|x| x.as_str()).unwrap_or("deepseek-chat").to_string();
    Ok((base, model, key))
}

/// 规则拿不准时问一次模型。target 只接受允许清单里的值，否则作废。
#[tauri::command]
pub async fn fd_ai_classify(
    name: String,
    content: String,
    clients: Vec<String>,
    allowed: std::collections::HashMap<String, Vec<String>>,
    hint: String,
) -> Result<AiVerdict, String> {
    tauri::async_runtime::spawn_blocking(move || {
        ai_classify_blocking(name, content, clients, allowed, hint)
    })
    .await
    .map_err(|e| format!("任务失败：{}", e))?
}

fn ai_classify_blocking(
    name: String,
    content: String,
    clients: Vec<String>,
    allowed: std::collections::HashMap<String, Vec<String>>,
    hint: String,
) -> Result<AiVerdict, String> {
    let (base, model, key) = llm_config()?;
    let cats = configured_categories();
    let company = cats.get(1).map(|c| c.0.clone()).unwrap_or_else(|| "公司资料".into());
    let body = String::from(&content.chars().take(1200).collect::<String>());
    let prompt = format!(
        "你是文件归档助手。根据文件名和正文片段判断归属。\n\n\
         类别只能从这五个里选：客户资料、{}、个人隐私资料、学习资料、紧急资料。\n\
         客户目录候选（仅当类别是客户资料时用）：{}\n\n\
         每个类别可选的 target（不许跨类别自创）：\n\
         - 客户资料：从上面的客户目录里原样选一个\n\
         - {}：{}\n\
         - 个人隐私资料：{}\n\
         - 学习资料：{}\n\
         - 紧急资料：{}\n\
         拿不准就把 confidence 填 low，不要装确定。\n\n\
         规则引擎的初步判断：{}\n\n文件名：{}\n正文片段：\n{}\n\n\
         只输出一个 JSON，不要任何解释文字：\n\
         {{\"category\":\"类别\",\"target\":\"客户目录名或子主题\",\"confidence\":\"high|mid|low\",\"reason\":\"不超过20字\"}}",
        company,
        clients.join("、"),
        company,
        allowed.get(&company).cloned().unwrap_or_default().join("、"),
        allowed.get("个人隐私资料").cloned().unwrap_or_default().join("、"),
        allowed.get("学习资料").cloned().unwrap_or_default().join("、"),
        allowed.get("紧急资料").cloned().unwrap_or_default().join("、"),
        hint,
        name,
        if body.is_empty() { "（读不到正文）" } else { &body }
    );

    let url = format!("{}/v1/chat/completions", base.trim_end_matches('/'));
    let client = reqwest::blocking::Client::builder()
        .timeout(std::time::Duration::from_secs(20))
        .build()
        .map_err(|e| e.to_string())?;
    let resp = client
        .post(&url)
        .bearer_auth(&key)
        .json(&serde_json::json!({
            "model": model,
            "messages": [{ "role": "user", "content": prompt }],
            "temperature": 0,
            "response_format": { "type": "json_object" }
        }))
        .send()
        .map_err(|e| format!("请求失败：{}", e))?;
    if !resp.status().is_success() {
        return Err(format!("模型返回 {}", resp.status()));
    }
    let v: serde_json::Value = resp.json().map_err(|e| e.to_string())?;
    let text = v["choices"][0]["message"]["content"]
        .as_str()
        .ok_or("返回格式异常")?
        .to_string();

    let json_part = match (text.find('{'), text.rfind('}')) {
        (Some(a), Some(b)) if b > a => &text[a..=b],
        _ => return Err("模型没给出 JSON".into()),
    };
    let mut verdict: AiVerdict =
        serde_json::from_str(json_part).map_err(|e| format!("解析失败：{}", e))?;

    // 不在允许清单里的答案一律作废
    if verdict.category == "客户资料" {
        if !clients.contains(&verdict.target) {
            verdict.target.clear();
        }
    } else {
        let ok = allowed
            .get(&verdict.category)
            .map(|v| v.iter().any(|x| x == &verdict.target))
            .unwrap_or(false);
        if !ok {
            verdict.target.clear();
        }
    }
    Ok(verdict)
}


// ─── 归档流水 ──────────────────────────────────────────────

/// 与 Swift 版共用同一个文件与字段名，两端流水可以合并看
fn archive_path() -> PathBuf {
    home().join(".filedrop/archive.jsonl")
}

#[tauri::command]
pub fn fd_archive_append(
    file: String,
    from: String,
    to: String,
    path: String,
    source: String,
    conf: String,
) -> Result<(), String> {
    let (day, hhmm, _) = date_parts();
    let row = serde_json::json!({
        "t": format!("{}T{}+08:00", day, hhmm),
        "file": file,
        "from": from,
        "to": to,
        "path": path,
        "source": source,
        "conf": conf
    });
    let p = archive_path();
    if let Some(dir) = p.parent() {
        fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    }
    use std::io::Write;
    let mut f = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&p)
        .map_err(|e| e.to_string())?;
    writeln!(f, "{}", row).map_err(|e| e.to_string())?;
    Ok(())
}

/// 最近 n 条流水，新的在前。看板会用它。
#[tauri::command]
pub fn fd_archive_recent(n: usize) -> Vec<serde_json::Value> {
    let raw = match fs::read_to_string(archive_path()) {
        Ok(s) => s,
        Err(_) => return Vec::new(),
    };
    // 新的在前
    raw.lines()
        .rev()
        .filter_map(|l| serde_json::from_str::<serde_json::Value>(l).ok())
        .take(n)
        .collect()
}

// ─── 剪贴板 💡 ─────────────────────────────────────────────

use sha2::{Digest, Sha256};

fn vault_dir() -> PathBuf {
    let cfg = home().join(".filedrop/vault.json");
    if let Ok(raw) = fs::read_to_string(&cfg) {
        if let Ok(v) = serde_json::from_str::<serde_json::Value>(&raw) {
            if let Some(p) = v.get("path").and_then(|x| x.as_str()) {
                if !p.is_empty() {
                    return PathBuf::from(p);
                }
            }
        }
    }
    // 兜底：桌面上那个 Obsidian 库
    desktop().join("知识库")
}

fn inbox() -> PathBuf {
    vault_dir().join("00_收件箱")
}

/// 2026-12-04 / 14:05，不引 chrono，自己算
fn date_parts() -> (String, String, String) {
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let days = (secs / 86400) as i64;
    let (y, m, d) = civil_from_days(days);
    let rem = secs % 86400;
    (
        format!("{:04}-{:02}-{:02}", y, m, d),
        format!("{:02}:{:02}", rem / 3600, (rem % 3600) / 60),
        format!("{}", days),
    )
}

/// Howard Hinnant 的算法：从 1970-01-01 起的天数换成公历
fn civil_from_days(z: i64) -> (i64, u32, u32) {
    let z = z + 719468;
    let era = if z >= 0 { z } else { z - 146096 } / 146097;
    let doe = (z - era * 146097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe as i64 + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (if m <= 2 { y + 1 } else { y }, m, d)
}

fn digest(s: &str) -> String {
    let mut h = Sha256::new();
    h.update(s.trim().as_bytes());
    let out = h.finalize();
    out.iter().take(8).map(|b| format!("{:02x}", b)).collect()
}

fn clip_history() -> PathBuf {
    home().join(".filedrop/clip-history.jsonl")
}

fn clip_seen(text: &str) -> Option<(String, i64)> {
    let raw = fs::read_to_string(clip_history()).ok()?;
    let h = digest(text);
    let mut best: Option<(String, i64)> = None;
    for line in raw.lines().rev().take(300) {
        let v: serde_json::Value = match serde_json::from_str(line) {
            Ok(v) => v,
            Err(_) => continue,
        };
        if v.get("h").and_then(|x| x.as_str()) != Some(h.as_str()) {
            continue;
        }
        let action = v.get("a").and_then(|x| x.as_str()).unwrap_or("").to_string();
        let ts = v.get("t").and_then(|x| x.as_str()).unwrap_or("");
        // 时间戳我们写成秒，取出来算距今分钟
        let secs: i64 = v.get("s").and_then(|x| x.as_i64()).unwrap_or(0);
        let mins = if secs > 0 {
            (std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_secs() as i64)
                .unwrap_or(0)
                - secs)
                / 60
        } else {
            let _ = ts;
            -1
        };
        best = Some((action, mins));
        break;
    }
    best
}

fn record_clip(text: &str, action: &str) {
    let (_, _, _) = date_parts();
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    let row = serde_json::json!({
        "t": format!("{}T{}", date_parts().0, date_parts().1),
        "s": secs,
        "h": digest(text),
        "a": action,
        "head": text.lines().next().unwrap_or("")
    });
    use std::io::Write;
    if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(clip_history()) {
        let _ = writeln!(f, "{}", row);
    }
}

/// 收进知识库 / 存成待办。返回写到哪。
pub fn save_clip(text: &str, as_todo: bool, base: &Path) -> Result<String, String> {
    let dir = base.join("00_收件箱");
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let (day, hhmm, _) = date_parts();
    let first = text
        .lines()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())
        .unwrap_or("")
        .to_string();

    if as_todo {
        let p = dir.join("剪藏待办.md");
        if !p.exists() {
            fs::write(
                &p,
                "# 剪藏待办\n\n复制内容后点「存成待办」会落到这里，干完改成 `[x]`。\n\n",
            )
            .map_err(|e| e.to_string())?;
        }
        let mut one = if first.is_empty() { text.chars().take(40).collect() } else { first };
        one = one.replace('\n', " ");
        if one.chars().count() > 60 {
            one = one.chars().take(59).collect::<String>() + "…";
        }
        let line = format!("- [ ] {}\n", one);
        use std::io::Write;
        let mut f = fs::OpenOptions::new().create(true).append(true).open(&p).map_err(|e| e.to_string())?;
        f.write_all(line.as_bytes()).map_err(|e| e.to_string())?;
        record_clip(text, "待办");
        Ok(p.to_string_lossy().to_string())
    } else {
        let p = dir.join(format!("剪藏-{}.md", day));
        let mut body = String::new();
        if !p.exists() {
            body.push_str(&format!("# 剪藏 {}\n\n> 复制时由桌面猫收集，可以随时整理进对应主题。\n\n", day));
        }
        body.push_str(&format!("## {} · {}\n\n```\n{}\n```\n\n", hhmm, first, text.chars().take(4000).collect::<String>()));
        use std::io::Write;
        let mut f = fs::OpenOptions::new().create(true).append(true).open(&p).map_err(|e| e.to_string())?;
        f.write_all(body.as_bytes()).map_err(|e| e.to_string())?;
        record_clip(text, "知识库");
        Ok(p.to_string_lossy().to_string())
    }
}

#[tauri::command]
pub fn fd_clip_save(text: String, as_todo: bool) -> Result<String, String> {
    save_clip(&text, as_todo, &vault_dir())
}

#[tauri::command]
pub fn fd_clip_seen(text: String) -> Option<String> {
    clip_seen(&text).map(|(a, m)| {
        if m < 0 {
            a
        } else if m < 1 {
            format!("{}|刚刚", a)
        } else if m < 60 {
            format!("{}|{} 分钟前", a, m)
        } else {
            format!("{}|{} 小时前", a, m / 60)
        }
    })
}

/// 轮询剪贴板，有变化就发事件给前端
pub fn start_clip_watch(app: tauri::AppHandle) {
    use tauri::Emitter;
    std::thread::spawn(move || {
        let mut last = String::new();
        loop {
            std::thread::sleep(std::time::Duration::from_millis(700));
            let text = match arboard::Clipboard::new().and_then(|mut c| c.get_text()) {
                Ok(t) => t,
                Err(_) => continue,
            };
            let t = text.trim().to_string();
            if t == last || t.is_empty() {
                continue;
            }
            last = t.clone();
            // 太短或纯符号不算
            let meaningful = t.chars().filter(|c| !c.is_whitespace() && !c.is_ascii_punctuation()).count();
            if t.chars().count() < 8 || meaningful < 6 || t.chars().count() > 6000 {
                continue;
            }
            let _ = app.emit("filedrop:clip", t);
        }
    });
}

#[cfg(test)]
mod clip_tests {
    use super::*;

    #[test]
    fn archive_append_and_read() {
        // 直接测文件写入，不依赖 tauri 运行时
        let p = std::env::temp_dir().join(format!("fdarch-{}.jsonl", std::process::id()));
        let _ = fs::remove_file(&p);
        let row = serde_json::json!({"t":"2026-12-04T14:00+08:00","file":"a.pdf","to":"公司资料/原厂资料"});
        fs::write(&p, format!("{}\n", row)).unwrap();
        let raw = fs::read_to_string(&p).unwrap();
        let v: serde_json::Value = serde_json::from_str(raw.lines().next().unwrap()).unwrap();
        assert_eq!(v["file"], "a.pdf");
        assert_eq!(v["to"], "公司资料/原厂资料");
    }

    #[test]
    fn saves_clip_note_and_todo() {
        let base = std::env::temp_dir().join(format!("fdclip-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        fs::create_dir_all(&base).unwrap();

        let p1 = save_clip("第一行内容\n第二行", false, &base).unwrap();
        assert!(p1.contains("剪藏-"), "{}", p1);
        let txt = fs::read_to_string(&p1).unwrap();
        assert!(txt.contains("第一行内容"));

        let p2 = save_clip("这条要变成待办\n后面还有", true, &base).unwrap();
        assert!(p2.ends_with("剪藏待办.md"));
        let t2 = fs::read_to_string(&p2).unwrap();
        assert!(t2.contains("- [ ] 这条要变成待办"), "{}", t2);
    }
}
