// 空闲待办：读知识库里的 - [ ] 与生活清单，按优先级挑三条。

use std::fs;
use std::path::{Path, PathBuf};

#[derive(serde::Serialize, Clone)]
pub struct TodoItem {
    pub text: String,
    pub source: String,   // 剪藏 / 生活 / 知识库
    pub note: String,     // 来自哪篇
    pub file: String,
    pub line: usize,
}

fn home() -> PathBuf {
    for k in ["HOME", "USERPROFILE"] {
        if let Ok(v) = std::env::var(k) {
            if !v.is_empty() {
                return PathBuf::from(v);
            }
        }
    }
    PathBuf::from(".")
}

fn desktop() -> PathBuf {
    let h = home();
    let od = h.join("OneDrive").join("Desktop");
    if od.is_dir() {
        return od;
    }
    h.join("Desktop")
}

fn vault() -> PathBuf {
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
    desktop().join("知识库")
}

fn skip_dir(name: &str) -> bool {
    name.starts_with('.')
        || matches!(name, "90_模板" | "filedrop" | "kurocat" | "node_modules" | "ref-qianyiai")
}

/// 只认行首的 `- [ ]`，行内勾选不算
fn todo_line(line: &str) -> Option<String> {
    let t = line.trim_start();
    for p in ["- [ ] ", "- [ ]"] {
        if let Some(rest) = t.strip_prefix(p) {
            let s = rest.trim();
            if s.chars().count() > 2 {
                return Some(s.to_string());
            }
        }
    }
    for p in ["* [ ] ", "* [ ]"] {
        if let Some(rest) = t.strip_prefix(p) {
            let s = rest.trim();
            if s.chars().count() > 2 {
                return Some(s.to_string());
            }
        }
    }
    None
}

fn collect(dir: &Path, depth: usize, out: &mut Vec<TodoItem>) {
    if depth > 4 || out.len() > 800 {
        return;
    }
    let rd = match fs::read_dir(dir) {
        Ok(r) => r,
        Err(_) => return,
    };
    for e in rd.flatten() {
        let p = e.path();
        let name = e.file_name().to_string_lossy().to_string();
        if p.is_dir() {
            if !skip_dir(&name) {
                collect(&p, depth + 1, out);
            }
            continue;
        }
        if p.extension().map(|x| x.to_string_lossy().to_lowercase()) != Some("md".into()) {
            continue;
        }
        let text = match fs::read_to_string(&p) {
            Ok(t) => t,
            Err(_) => continue,
        };
        let is_clip = name.contains("剪藏待办");
        let title = name.trim_end_matches(".md").to_string();
        for (i, line) in text.lines().enumerate() {
            if let Some(t) = todo_line(line) {
                out.push(TodoItem {
                    text: t,
                    source: if is_clip { "剪藏".into() } else { "知识库".into() },
                    note: title.clone(),
                    file: p.to_string_lossy().to_string(),
                    line: i,
                });
            }
        }
    }
}

fn life_todos() -> Vec<TodoItem> {
    let p = home().join(".filedrop/life-todos.md");
    let text = match fs::read_to_string(&p) {
        Ok(t) => t,
        Err(_) => return Vec::new(),
    };
    let mut out = Vec::new();
    for (i, line) in text.lines().enumerate() {
        if let Some(t) = todo_line(line) {
            out.push(TodoItem {
                text: t,
                source: "生活".into(),
                note: "生活清单".into(),
                file: p.to_string_lossy().to_string(),
                line: i,
            });
        }
    }
    out
}

/// 优先级：剪藏(≤2) → 生活(1) → 知识库补齐
#[tauri::command]
pub fn fd_todos(n: usize) -> Vec<TodoItem> {
    let mut all = Vec::new();
    collect(&vault(), 0, &mut all);
    let clips: Vec<TodoItem> = all.iter().filter(|t| t.source == "剪藏").cloned().collect();
    let notes: Vec<TodoItem> = all.iter().filter(|t| t.source == "知识库").cloned().collect();

    let mut out: Vec<TodoItem> = Vec::new();
    out.extend(clips.into_iter().take(2));
    if out.len() < n {
        if let Some(l) = life_todos().into_iter().next() {
            out.push(l);
        }
    }
    // 同一篇笔记只取一条，避免三行全一样
    let mut seen = std::collections::HashSet::new();
    for t in notes {
        if out.len() >= n {
            break;
        }
        if !seen.insert(t.file.clone()) {
            continue;
        }
        out.push(t);
    }
    out.truncate(n);
    out
}

/// 勾掉：把那一行的 [ ] 改成 [x]
#[tauri::command]
pub fn fd_todo_done(file: String, line: usize, text: String) -> Result<(), String> {
    let p = PathBuf::from(&file);
    let raw = fs::read_to_string(&p).map_err(|e| e.to_string())?;
    let mut lines: Vec<String> = raw.lines().map(|s| s.to_string()).collect();
    if line >= lines.len() {
        return Err("行号越界".into());
    }
    // 行号可能因为前一次勾选而漂移，先按行号试，不行再按内容找
    let target = if lines[line].contains("- [ ]") && lines[line].contains(text.chars().take(8).collect::<String>().as_str()) {
        line
    } else {
        lines
            .iter()
            .position(|l| l.contains("- [ ]") && l.contains(text.chars().take(8).collect::<String>().as_str()))
            .ok_or("找不到这一行，可能已被改动")?
    };
    lines[target] = lines[target].replacen("- [ ]", "- [x]", 1);
    let out = lines.join("\n") + "\n";
    fs::write(&p, out).map_err(|e| e.to_string())?;
    Ok(())
}

// ─── 系统空闲时间 ──────────────────────────────────────────

#[tauri::command]
pub fn fd_idle_seconds() -> f64 {
    #[cfg(target_os = "macos")]
    {
        #[repr(C)]
        struct CGEventSource {
            _p: [u8; 0],
        }
        type CGEventSourceStateID = i32;
        type CGEventType = u32;
        extern "C" {
            fn CGEventSourceSecondsSinceLastEventType(state: CGEventSourceStateID, ev: CGEventType) -> f64;
        }
        const COMBINED: CGEventSourceStateID = 0;
        const ANY: CGEventType = u32::MAX;
        unsafe { CGEventSourceSecondsSinceLastEventType(COMBINED, ANY) }
    }
    #[cfg(windows)]
    {
        #[repr(C)]
        struct LastInputInfo {
            cb_size: u32,
            dw_time: u32,
        }
        extern "system" {
            fn GetLastInputInfo(pli: *mut LastInputInfo) -> i32;
            fn GetTickCount() -> u32;
        }
        unsafe {
            let mut li = LastInputInfo { cb_size: std::mem::size_of::<LastInputInfo>() as u32, dw_time: 0 };
            if GetLastInputInfo(&mut li) != 0 {
                let now = GetTickCount();
                return (now.wrapping_sub(li.dw_time)) as f64 / 1000.0;
            }
        }
        0.0
    }
    #[cfg(not(any(target_os = "macos", windows)))]
    {
        0.0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_todo_lines() {
        assert_eq!(todo_line("- [ ] 做点事"), Some("做点事".into()));
        assert_eq!(todo_line("  - [ ] 缩进也行"), Some("缩进也行".into()));
        assert_eq!(todo_line("- [x] 已完成"), None);
        assert_eq!(todo_line("正文里提到 - [ ] 不算"), None);
        assert_eq!(todo_line("- [ ] "), None);
    }

    #[test]
    fn flips_checkbox() {
        let p = std::env::temp_dir().join(format!("fdtodo-{}.md", std::process::id()));
        fs::write(&p, "# t\n\n- [ ] 第一条\n- [ ] 第二条\n").unwrap();
        fd_todo_done(p.to_string_lossy().to_string(), 2, "第一条".into()).unwrap();
        let t = fs::read_to_string(&p).unwrap();
        assert!(t.contains("- [x] 第一条"), "{}", t);
        assert!(t.contains("- [ ] 第二条"), "{}", t);
    }

    #[test]
    fn idle_is_number() {
        let v = fd_idle_seconds();
        assert!(v >= 0.0);
    }
}
