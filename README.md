# KuroCat · 文件归位

把文件拖到桌面上的猫身上，它判断该放哪儿，两下点击归位。

这是给两个开源桌面猫项目加的**扩展层**，不含它们本身的代码：

| 目标 | 上游 | 状态 |
|---|---|---|
| macOS（Swift） | [chanke17/KuroCat](https://github.com/chanke17/KuroCat) | 功能完整 |
| 跨平台（Tauri） | [qianyiai/KuroCat](https://github.com/qianyiai/KuroCat) | 已迁 8 项，缺看板/学习/快捷键 |

macOS 版对应 chanke17/KuroCat **v1.7.3**，Tauri 版对应 qianyiai/KuroCat **5.1.9**。上游继续演进时，补丁可能需要手工对照合并。

---

## 它能做什么

**拖文件到猫身上**，猫张嘴，同时弹出两级选择：先选五大类，再选客户或主题。目录不存在会自动建。

```
拖入  规格书_散热方案_V2.pdf
落到  客户资料 / 客户A / 硬件资料/
改名  [硬件资料] 规格书_散热方案_V2.pdf
```

**它会读正文**。PDF、docx、xlsx、pptx、zip 都能抽取，文件名没信息也能判。

**判断过程写在屏幕上**，逐行滚出，不是事后编一个理由：

```
▸ 收到 需求说明_客户A_0921.pptx
▸ 命中 需求 · 说明 → 客户A
▸ 打分 1.客户A 21   2.客户B 6
▸ 领先 3 倍 → 置信强
▸ 扫了正文 1113 字
→ 正文确认 客户A
✓ 已移动 1 个进 客户资料/客户A/汇报与会议
```

**判错了可以改**。拖到正确的目录节点上，它真的挪过去并记住：同一个词 + 同一个目标被改过 2 次，以后同类文件直接按你改的走。

**停手三分钟**，猫旁边递几张待办，点方框即完成，源头那行一起勾掉。

**复制文字**，猫头冒 💡，可一键收进知识库或存成待办。

---

## 安装 · macOS

```bash
git clone --branch v1.7.3 https://github.com/chanke17/KuroCat.git kurocat-mac
git clone <this-repo> filedrop
./filedrop/macos/apply.sh kurocat-mac
cd kurocat-mac && ./build.sh && open KuroCat.app
```

已在干净 v1.7.3 clone 上验证：打完补丁能直接编译出 `KuroCat.app`。

首次启动要授权「输入监控」与「辅助功能」，否则猫不会跟着键盘动。

## 安装 · 跨平台

```bash
git clone https://github.com/qianyiai/KuroCat.git kurocat-tauri
cd kurocat-tauri && npm ci
./filedrop/tauri/apply.sh .
npm run tauri dev
```

同一个 bundle id 只能跑一个实例，测试前先退出已安装的官方版。

---

## 配置

全部在 `~/.filedrop/`，纯文本，改完重启生效。两个平台读写同一份。

| 文件 | 作用 |
|---|---|
| `alias.json` | 型号/项目代号 → 客户目录名，如 `{"POSEIDON": "客户A"}` |
| `categories.json` | 五大类的显示名与实际目录名 |
| `llm.json` | AI 复核的模型配置（可关） |
| `vault.json` | 知识库路径 |
| `life-todos.md` | 生活清单，写 `- [ ] 内容` |
| `archive.jsonl` | 归档流水 |
| `clip-history.jsonl` | 剪藏判重 |

**本仓库不含任何真实客户名。** 别名表默认为空，需要自己填。

---

## 隐私

- 判断在本地完成，不上传文件本体
- 只有走 AI 复核时，正文前 1200 字会发给模型；关掉 `llm.json` 里的开关，规则层照常工作
- 没有遥测

---

## 目录

```
macos/
├── apply.sh
├── Sources/            新增的 7 个 Swift 文件（判定、拖放、看板、待办、剪贴板…）
└── patches/host-hooks.patch   对上游 4 个文件的挂接点
tauri/
├── apply.sh
├── patches/filedrop.patch     对上游 3 个文件的挂接点
├── src/filedrop/              前端：规则表、面板、气泡、待办卡片
└── src-tauri/src/             Rust：归位、抽取、AI、流水、剪藏、待办
shared/
├── rules.json         两端的规则真相源（别名、停用词、类型权重）
├── golden.jsonl       金标用例（12 条，两端都跑）
└── parity.md          能力对齐表
```

---

## 许可证

MIT。上游猫本体版权归各自作者；本仓库的扩展层同样以 MIT 发布，见 [LICENSE](LICENSE)。
