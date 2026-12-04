# 文件归位 · Tauri 移植层

给 [qianyiai/KuroCat](https://github.com/qianyiai/KuroCat)（Tauri 2 + Rust + TS，MIT）加的**文件归档**能力。
目的是让 Windows / Linux 用户也能用上 macOS 版那套拖放归档。

这不是一个能独立运行的仓库，是一层**扩展**：把文件贴进上游 clone 后编译。

---

## 怎么用

```bash
git clone https://github.com/qianyiai/KuroCat.git kurocat-tauri
cd kurocat-tauri && npm ci
../tauri/apply.sh .          # 或者 ./apply.sh /path/to/kurocat-tauri
npm run tauri dev
```

`apply.sh` 做三件事：复制新增文件、打补丁（`Cargo.toml` / `lib.rs` / `main.ts` 共 50 行）、装依赖。

**单实例提醒**：这个项目和你已安装的官方 KuroCat 用同一个 bundle id，两者不能同时运行。测试前先退出官方版。

---

## 已经实现

| 功能 | 状态 |
|---|---|
| 拖文件到猫身上 | ✅ `onDragDropEvent`，OS 级拖放，直接给绝对路径 |
| 五类 + 二级选择 | ✅ |
| 自动建目录、加 `[分类]` 前缀 | ✅ |
| 判断过程气泡 | ✅ 猫头顶，逐行淡入 |
| 读正文（PDF/docx/xlsx/pptx/zip） | ✅ `pdf-extract` + `zip` |
| AI 复核 | ✅ 复用 `~/.filedrop/llm.json` |
| 归档流水 `archive.jsonl` | ✅ 与 macOS 版同一文件 |
| 剪贴板 💡 | ✅ 写同一个 `clip-history.jsonl` |
| 空闲待办 | ✅ 系统空闲检测，不需辅助功能权限 |
| 归位看板 + 拖拽改判 | ⬜ 未做 |
| 反馈学习 | ⬜ 未做 |
| 快捷键 | ⬜ 未做 |

---

## 文件

```
tauri/
├── apply.sh
├── patches/filedrop.patch          对上游 3 个文件的改动
├── src/filedrop/
│   ├── tables.ts                   规则表：别名、停用词、文档类型加权
│   ├── ui.ts                       拖放、五格面板、判断气泡
│   ├── clip.ts                     剪贴板💡
│   └── todo.ts                     空闲待办卡片
└── src-tauri/src/
    ├── filedrop.rs                 布局、客户列表、移动改名、抽取、AI、流水、剪藏
    └── todo.rs                     待办扫描、勾选回写、系统空闲
```

---

## Windows 可移植性

源码里已经处理的部分：

| 问题 | 处理 |
|---|---|
| 没有 `$HOME` | `HOME → USERPROFILE → HOMEDRIVE+HOMEPATH` 逐级回退 |
| 桌面被 OneDrive 接管 | 优先探测 `OneDrive\Desktop` |
| 路径分隔符 | 前端只传 `category + segments[]`，由 `PathBuf::push` 拼 |
| 取文件名 | 同时按 `/` 和 `\` 切分 |
| 路径超 260 字符 | ≥240 字符时加 `\\?\` 前缀 |
| 文件被 Excel/PDF 占用 | `PermissionDenied` 转成「文件可能正在被占用」 |
| 目录名非法字符 | 统一按 Windows 规则替换（`:` `*` 等换 `_`） |
| 空闲检测 | macOS 用 `CGEventSourceSecondsSinceLastEventType`，Windows 用 `GetLastInputInfo` |

**还没验证的**：以上改动只在本机 macOS 上验证过，Windows 未实机跑过。已知风险是拖放穿透——该应用会在光标不在猫剪影上时把窗口设为点击穿透，拖着文件经过时可能落不到窗口里。

---

## 数据文件（两个平台共用）

```
~/.filedrop/
├── alias.json          型号/代号 → 客户目录
├── categories.json     五大类显示名与目录名
├── llm.json            AI 配置
├── vault.json          知识库路径
├── archive.jsonl       归档流水
├── clip-history.jsonl  剪藏判重
└── life-todos.md       生活清单
```

两个平台读写同一份，所以在 Mac 上归的档，Tauri 版流水里也能看到。
