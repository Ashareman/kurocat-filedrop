---
name: kurocat-ui-design
description: KuroCat（FileDrop）桌面端界面设计规范与跨端视觉一致性判定依据。用于：(1) 在 Windows（Win32 C++/GDI+ 原生自绘）或 Linux 端移植 / 新画任何 KuroCat 界面、面板、浮窗、控件、动效；(2) macOS 端新增页面或改动视觉前确认令牌与皮肤归属；(3) 评审一个界面"像不像 KuroCat"、做截图对比验收；(4) 把设计稿 / 视频里的交互翻译成 KuroCat 风格。触发词：KuroCat 视觉、皮肤、液态玻璃、DawnUI、设计稿风、看板风、组件、配色、圆角、字体、动效、GDI+ 画界面、Windows UI 统一。
---

# KuroCat 界面设计规范（跨端统一）

本 Skill 是 KuroCat 视觉的唯一汇总入口。目标：**同一份令牌与判定规则，macOS（Swift/AppKit）、Windows（Win32/GDI+）、Linux 各自原生绘制，产出观感一致的界面。**

所有数值都能在 macOS 源码里找到出处，写 Windows 代码时以 references 里的数值为准，不要凭感觉取色或量间距。

## 0. 先读什么

| 你要做的事 | 读这个 |
| --- | --- |
| 查任何颜色 / 字号 / 圆角 / 间距的精确值 | references/tokens.md |
| 画具体控件（按钮、开关、卡片、弹窗、键帽……）或对控件状态 | references/components.md |
| 实现动画 / 弹性 / 过渡，或评审动效手感 | references/motion.md |
| 在 Windows GDI+ 上落地、做 DPI / 字体 / 毛玻璃降级 / 移植验收 | references/windows-port.md |

macOS 侧的事实源码（遇到疑问以代码现状为准）：`Sources/FDTheme.swift`（基座令牌）、`Sources/MPSkin.swift`（三套皮肤模板）、`Sources/MPGlass.swift` / `MPGlassLens.swift`（液态玻璃材质）、`Sources/MPDawn.swift`（DawnUI 套件与弹簧）、`Sources/MPMotion.swift`（五个交互动效）、`Sources/MPKbKit.swift` + `Sources/MPDashboard.swift`（知识库页两套页面风格）、`Sources/FDTarot.swift`（塔罗牌场景色板）、`docs/design/kb-page.tokens.json`（W3C 设计令牌）。

## 1. 设计系统分四层，先判层级再动手

任何一个视觉元素，先判断它属于哪一层，只允许读那一层的令牌：

1. **基座层 `FDTheme`**：菜单栏猫相关、设置窗口、剪藏气泡等非宫殿界面。深色、唯一强调色"猫琥珀" `#E39B3F`，圆角 6/10/14。
2. **皮肤层 `MPSkin.active`**：思维宫殿主窗及它的所有浮窗（待办卡、结论弹窗、快速存待办、归位牌）。三套模板，用户可运行时切换，id 分别是 `glass-light`（出厂）、`glass-dark`、`dawn`。
3. **页面风格层 `MPKbStyle` / `MPDash` / `MPStudio`**：仅作用于宫殿里的知识库页，三套：`studio`（设计稿风，默认）、`dash`（看板风）、`skin`（跟随当前皮肤）。
4. **场景特例层**：塔罗牌桌（`FDTarot` 自带金/缎/午夜蓝一套色板）等强主题场景，只在该场景内生效，不外溢。

判断依据：看这个控件"活在哪个窗口里"。活在思维宫殿窗口及其子弹窗 → 皮肤层；活在知识库页 → 页面风格层；其余 → 基座层。**禁止跨层借色**（例如不许把琥珀色 accent 画进宫殿，也不许把 Dawn 的橙画到设置窗）。

## 2. 十条硬规则（评审一票否决项）

1. **不许写死颜色 / 字号 / 圆角。** macOS 源码 `FDTheme.swift` 开篇即红线："任何界面颜色都必须从这里取"。Windows 端先建一份与令牌同名的常量头（建议 `windows/src/UiTheme.hpp`），所有 GDI+ 画刷从常量取。
2. **同一屏只有一个强调色块。** 其余全部中性色；语义色（成功 / 警告 / 危险 / 信息）只给状态点、徽章和对应文案，不做大面积填充。
3. **浮窗、弹窗、待办卡片、剪藏气泡一律不透明。** 只有思维宫殿主窗背板允许毛玻璃。用户明确要求过"待办预览窗口、处理结论弹窗、快速存待办面板、剪藏气泡均需改为不透明，避免与背景重合"。取值用皮肤的 `panelFill`（本身 97% 不透明，需要时取 `panelSolid`）。
4. **层次靠底色差 + 描边，不靠投影。** Studio 风与 DawnUI 明确"无投影"（`shadow = 0`）；只有液态玻璃皮肤允许柔和投影（浅色 0.10 / 深色 0.28 透明度的黑阴影）。
5. **圆角跟套件走，禁止同屏混用。** 玻璃 9/16/24；Dawn 6/10/14；Studio 8/10/14/18。控件 8、输入 10、卡片 14 是 Studio 的固定搭配。历史上出现过一行之内 2/3/0 像素圆角混用，属于已修掉的缺陷，不允许回退。
6. **间距只用 4 的倍数阶梯**：4 / 8 / 12 / 16 / 20 / 24 / 32。页面边距、栏距、卡内边距统一 16。
7. **字体只用系统字体栈**，字阶见 tokens.md §4，不引入第三方字体；数字用等宽数字字体（macOS `monospacedDigitSystemFont`，Windows Consolas / Segoe UI 的 tabular 数字）。
8. **动效只用统一弹簧模型**（motion.md §1），时长 / damping 不允许临时捏；系统开启"减弱动态效果"时所有弹簧直接到位（snap），不做位移动画。
9. **Windows 端所有面板原生自绘（Win32 + GDI+），禁止弹出网页 / WebView 壳。** 这是用户对 Windows 客户端的硬性要求。
10. **皮肤切换必须整窗一起换**：令牌是运行时数据，控件不许缓存解析后的颜色；macOS 靠 `MPSkinChanged` 通知重画，Windows 端要实现等价的"换肤 → 全窗口 invalidate 重绘"。

## 3. 皮肤 / 风格怎么选（判断依据）

- 用户没特别设置 → 宫殿默认 `glass-light`，知识库页默认 `studio`。
- 需要真实折射 / 彩色极光底 / 胶囊页签 → 玻璃套件（kit = glass）；Windows 做不到真实折射时按 windows-port.md §4 降级成纯色背板 + 1pt 高光描边，**组件形状、圆角、字阶必须保持一致**，不允许降级时顺手改成直角方块。
- 需要近黑仪器风、砖块面、细线、唯一橙强调、按压回弹 → DawnUI（kit = dawn）；该套件底板与卡片全部不透明、无阴影、圆角更小。
- 知识库页内的版式密度（264 / 336 侧栏、56 顶栏、28 状态条）只在 `studio` / `dash` 定义；`skin` 风格是把同一外壳的面替换成当前皮肤令牌，几何不动。
- 深色模式不是反色：三套模板各自有独立色值（尤其强调色在浅深下不同，见 tokens.md §2），禁止用滤镜反相生成深色。

## 4. 组件与交互的统一口径（要点速查，完整状态表见 components.md）

- 主操作才用强调色填充；次按钮用面底色 + 细描边；幽灵按钮无底、悬停才出底。
- 页签用分段控件：凹槽轨道 + 白色 / 面底色滑块，选中文字加重（600），未选 text2。
- 清单行：默认无底；悬停 surfaceAlt 圆角 8；选中 accentSoft 底 + 左侧 2px 圆头强调条。
- 输入槽高 32、控件高 28、筛选胶囊高 24、行高 36；聚焦时描边换 accent（Studio 为 1.5pt）。
- 快捷键提示统一画成"键帽"（components.md §10）：9.5pt 半粗等宽数字、高 17、圆角 4.5、0.5pt 描边，贴在按钮右侧内沿；**快捷键注册失败 / 被占用时不画键帽**，不能指一个按了没反应的键。
- 标签小片只显示值，不写"客 / 项 / 型 / 功"种类前缀，种类靠颜色区分。
- 空状态用虚线描边 + 二级标题 + 弱说明文案，不用插画占位。
- 塔罗落位牌：金色立体边框 + 午夜蓝牌面 + 红缎桌布，**只允许浮动效果，禁止闪烁**。

## 5. 在 Windows 上的工作流（摘要，详见 windows-port.md）

1. 先在 `windows/src/UiTheme.hpp`（或等价常量单元）里按 tokens.md 建好三套皮肤的常量，命名与 `MPSTemplate` 字段对齐，皮肤 id 字符串保持 `glass-light` / `glass-dark` / `dawn` 不变。
2. 所有布局按 96 DPI 设计单位（DIP）书写，绘制时乘当前窗口 DPI 缩放（现有"换装间"窗口已是此模式，见 `windows/src/main.cpp`）。
3. 字体映射：SF Pro Text / PingFang SC → Segoe UI + Microsoft YaHei UI 回退；等宽数字 → Consolas。
4. 毛玻璃按 acrylic → 纯色 tint 两级降级；动效按 motion.md 的弹簧方程手写半隐式积分（与 macOS 同一公式、同一组 response/damping 常量）。
5. 完成后跑 windows-port.md §7 的验收清单（三套皮肤 × 浅深、100% / 150% DPI、强调色唯一性、减弱动效、截图对位）。

## 6. 改动本规范的规则

- 令牌数值以 macOS 源码为唯一事实源；改设计先改令牌（或 `docs/design/kb-page.tokens.json`），再改各端实现，不允许先在端内写特例再回填。
- 新增皮肤 / 组件 / 动效时，同步更新本 Skill 对应 reference，并在文件末尾署名留痕（仓库根 AGENTS.md 的署名规则同样适用于 `skills/` 下文件）。

---

变更记录：

- 2026-12-18｜豆包（办公模式）｜新建：汇总 FDTheme / MPSkin 三套皮肤 / Studio·Dawn 页面风格 / 塔罗场景的设计规范与 Windows GDI+ 移植判定依据
