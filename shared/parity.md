# 能力对齐表

改完功能顺手更新这里。`✅` 已实现 / `🟡` 部分 / `⬜` 未做 / `—` 不适用

| 功能 | Swift 版 | Tauri 版 | 备注 |
|---|---|---|---|
| 拖文件到猫身上 | ✅ | ✅ | Tauri 用 `onDragDropEvent` |
| 两级选择（五类 + 二级） | ✅ | ✅ | |
| 自动建目录 | ✅ | ✅ | |
| 自动加 `[分类]` 前缀 | ✅ | ✅ | 两端同名同格式 |
| 重名自动让位（a-2） | ✅ | ✅ | |
| 判断过程面板 | ✅ | ✅ | Tauri 面板在窗口内底部 |
| 读正文（txt/md/zip） | ✅ | ✅ | |
| 读正文（PDF） | ✅ | ✅ | Swift 用 PDFKit，Tauri 用 pdf-extract |
| 读正文（docx/xlsx/pptx） | ✅ | ✅ | |
| AI 复核（DeepSeek） | ✅ | ✅ | 共用 `~/.filedrop/llm.json` |
| 反馈学习（改 2 次生效） | ✅ | ⬜ | Tauri 未接 |
| 思维宫殿 · 知识库 | ✅ | ⬜ | 需 three.js 重画 |
| 归位看板 + 拖拽改判 | ✅ | ⬜ | |
| 空闲待办卡片 | ✅ | ⬜ | |
| 剪贴板 💡 | ✅ | ✅ | 共用 `clip-history.jsonl` |
| 快捷键 ⌥⌘V / Ctrl+Alt+V | ✅ | ⬜ | |
| 归档流水 `archive.jsonl` | ✅ | ⬜ | |
