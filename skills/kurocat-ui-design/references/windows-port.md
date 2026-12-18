# Windows（Win32 / GDI+）落地指南

目录：§1 工程前提与红线｜§2 令牌常量层怎么建｜§3 字体映射与文字渲染｜§4 DPI / DIP 布局规则｜§5 形状、描边与颜色换算｜§6 毛玻璃降级阶梯｜§7 动效移植｜§8 换肤运行时｜§9 图标与素材｜§10 交付前视觉验收清单｜§11 事实源码索引

目标：在不引入 WebView / 网页弹层的前提下，用 Win32 + GDI+ 原生自绘出与 macOS 像素观感对齐（允许字体与模糊材质的平台差异）的界面。

## 1. 工程前提与红线

- 技术栈固定：Win32 C++ + GDI+（现有 `windows/src/main.cpp` 已全程 GDI+ 自绘，含"换装间"窗口先例）；不允许 Tauri / CEF / WebView2 弹窗，不允许弹出网页。
- 界面与业务逻辑都要能跨端复用：纯数据 / 算法写成与平台无关的 C++ 放 `shared/`（参照 `shared/SkinSpec.hpp` 的做法），Windows 侧只做绘制与窗口。
- 不依赖任何 macOS 专有机制：标签写进文件名 `[#标签]` 而不是 Finder 标签；路径、配置、归档格式三端共用。
- 本地安装包 / 可执行文件名带 `everything-` 前缀（IT 拦截规则）；这是打包约束，与视觉无关但发版前必查。
- 猫咪画布是 360×320 逻辑单位 + 用户 scale（`CatPhysics::CanvasWidth/Height`）；**UI 面板另用一套 96 DPI 设计单位**，两者不要混用。

## 2. 令牌常量层怎么建

新增 `windows/src/UiTheme.hpp`（或等价单元），结构与 `MPSTemplate` 字段一一对齐：

```cpp
struct UiSkin {
    const wchar_t* id;            // "glass-light" / "glass-dark" / "dawn"，字符串不许改
    bool isDark;
    Gdiplus::Color text, text2, text3, dim;
    Gdiplus::Color card, cardHi, pill, well, hair, line, line2;
    Gdiplus::Color accent, accentSoft, green, cyan, amber, red, violet;
    Gdiplus::Color iri[3];        // Dawn 只用第 1 个
    float rSmall, rCard, rBig, panelRadius;
    Gdiplus::Color buttonFill, buttonFillHi, buttonStroke, inputFill;
    Gdiplus::Color bar, field, rimInner, rowHover, panelFill, panelStroke, onAccent;
    float shadow;                 // 0 = 不画投影
    int kit;                      // 0=glass 1=dawn
};
```

- 三套皮肤全量数值从 tokens.md §2 抄，知识库页色板（tokens.md §3）另建 `UiKbTheme`，id 与 `MPKbStyle` 的 studio/dash/skin 对齐。
- 所有绘制函数只接收 `const UiSkin&`，禁止出现硬编码 `Color(255, ...)`；审查时 grep 颜色字面量，只允许出现在令牌头与塔罗场景表。
- 基座色板（FDTheme，猫 / 设置 / 气泡）建第三个表 `UiBase`，琥珀强调 `#E39B3F` 仅在这张表出现。

## 3. 字体映射与文字渲染

| macOS | Windows |
| --- | --- |
| SF Pro Text（拉丁） | Segoe UI（Win10/11 自带） |
| PingFang SC（中文） | Microsoft YaHei UI（菜单 / UI 专用字面，不是 Microsoft YaHei 正文族） |
| monospacedDigitSystemFont | Consolas；数字场景也可用 Segoe UI 的 tabular figures（GDI+ 无 OpenType feature 控制时优先 Consolas） |
| systemFont weight 400/500/600/700 | FontStyle 只有 Regular/Bold/Italic：400→Regular、500→Regular（字距 0.4pt 用 DrawString 定位补）、600/700→Bold |

规则：

- FontFamily 回退链写成 `L"Segoe UI", L"Microsoft YaHei UI"`，GDI+ FontFamily 不支持链式回退时用字体合并绘制（先量拉丁段、缺字段落换 YaHei UI）。
- 字号全部以 DIP 声明（11/12/15/20/24/28/44 字阶 + 控件常用 9.5/10.5/11.5/12.5），创建 Font 时乘当前 DPI scale。
- 开 TextRenderingHintClearType（深色底上确认灰度与 ClearType 的对比，必要时用 AntiAliasGridFit）；行高取字号 1.35 倍，与 macOS 系统字体度量接近。
- 中文标点 / 全角快捷键文案按 Windows 习惯：⌘ → Ctrl、⌥ → Alt，符号用文字"Ctrl + K"风格或 Segoe Fluent Icons  glyph，不画 Mac 键帽符号。

## 4. DPI / DIP 布局规则

- 进程启动按现有顺序声明 Per-Monitor V2 DPI 感知（`SetProcessDpiAwarenessContext`，失败回退 `SetProcessDpiAwareness`，见 main.cpp:882）。
- 所有面板布局用 96 DPI 设计单位书写，绘制时 `scale = GetDpiForWindow(hwnd)/96.0f`（换装间已有 `dressingScale` 先例，main.cpp:298、1988）。
- WM_DPICHANGED 时只按系统给的建议矩形缩放窗口、按新 scale 重布局；**不要回头读旧的 settings 位置值**（跨 DPI 拖屏弹回 bug 的既有教训，见 PRODUCT_PROGRESS 红线 #94/#97）。
- 描边、1pt hairline、0.5pt 键帽边在物理像素上四舍五入到整像素（GDI+ 亚像素描边在 100% DPI 下发虚）；圆角半径先乘 scale 再取整，描边宽度与半径同一轮取整，保证同心圆不错边。
- 验收必须覆盖 100% / 150%（笔记本默认）两档；条件允许加 125% / 175%。

## 5. 形状、描边与颜色换算

- hex `#RRGGBBAA` → `Color(aa, rr, gg, bb)`；tokens 里的"白 72%"= `Color(184,255,255,255)`。普通界面用非预乘 ARGB；只有猫咪笔刷印章用 PARGB 缓存（性能红线）。
- 圆角矩形用 GraphicsPath 自绘（AddArc 四段），半径上限为宽高的一半；三个圆角体系（玻璃 9/16/24、Dawn 6/10/14、Studio 8/10/14/18）建成枚举，不接受魔法数字。
- 半透明叠加顺序与 macOS 一致：背板 → 填充面 → 1pt 描边（描边画在填充内侧，路径 inset 半个线宽）→ 文字；否则边线会比 Mac 粗一圈。
- 渐变：日期砖 / 塔罗金边 / 极光底用 LinearGradientBrush / PathGradientBrush，色标位置照 tokens.md 与 FDTarot 比例，渐变方向统一自上而下（日期砖 90°）。

## 6. 毛玻璃降级阶梯（判定依据）

思维宫殿主窗与停靠栏需要玻璃感，按运行环境逐级降级，组件形状 / 圆角 / 字阶在任何一级都不变：

1. **首选 Acrylic**（Win10 1803+）：`SetWindowCompositionAttribute` + ACCENT_ENABLE_ACRYLICBLURBEHIND，tint 用皮肤 backdropTint（浅色白 46% / 深色黑 42%），再在客户区自绘 1pt rimInner 高光边与卡片层。
2. **次选 DWM Blur**（老版本）：`DwmEnableBlurBehindWindow` + glassTint 染色，边缘描边加粗半级弥补模糊不足。
3. **兜底纯色**：直接用 backdropTint 不透明实底（浅色近似 `#F4F5F7`、深色 `#0B0D11`，Dawn 固定 `#0A0A0A`），顶部加一条 1pt 白色 18%（深色）/ 黑色 8%（浅色）内高光模拟玻璃棱边。
4. 浮窗 / 弹窗 / 气泡 / 待办卡**不参与降级讨论，永远不透明**（components.md §11）。
5. 远程桌面 / 关闭透明效果（系统性能选项）时直接走第 3 级，不尝试 acrylic 失败闪烁。

极光底（MPAurora，saturation 1.5、alpha 0.94 / 深色 0.92）在 Windows 上用两块大尺寸径向渐变 + 1.5 倍饱和度的预烘焙位图实现（窗口尺寸变化时缓存重建，节流到 300ms），不要每帧重算渐变。

## 7. 动效移植

- 弹簧照抄 motion.md §1 的方程与全部 response / damping / 停稳阈值；建议用一个 `Spring` C++ 类 + 单一定时器（120Hz 逻辑 tick，绘制跟随），子步 1/240s。
- 胶囊 / 虫伸缩需要左右沿两根弹簧 + delay，结构对照 `MPDawnWorm`；按钮按压用 scale 变换矩阵，时长 0.12/0.32s。
- Border Beam 用沿圆角路径的点位移（周长按 2(w+h)−8r+2πr 算），2.4s 一周；聚光用径向渐变画刷跟随鼠标位置，强度按到卡边距离衰减。
- 尊重"减弱动态效果"：用 `SystemParametersInfo(SPI_GETCLIENTAREAANIMATION, ...)` 读系统"窗口内动画"开关（Win10 1803+），关闭时全部 snap；更老系统默认开启动画。

## 8. 换肤运行时

- 配置里保存皮肤 id 字符串（与 macOS UserDefaults 键 `MP.skinTemplate` 的取值一致），启动读一次、切换即广播重绘消息给所有面板窗口（等价 `MPSkinChanged`）。
- 控件构造时不许缓存 Color / Brush / Font 到成员变量跨换肤使用；画刷在 WM_PAINT 内按当前 UiSkin 创建并释放（或做带 skin id 的缓存键，换 id 即失效）。
- 三套皮肤 + 知识库三风格的矩阵都要可来回切，macOS 曾出现换肤时数组越界崩溃，Windows 侧同样要保证切换中途没有悬空的旧风格控件引用。

## 9. 图标与素材

- 优先用 Segoe Fluent Icons（Win10/11）线性 glyph 替代 SF Symbols，描边粗细按 1pt 视觉等价选；放大镜这类会被圆角裁切的小图标直接自绘路径（macOS 已有教训）。
- 猫咪本体、`.kurocat` 皮肤、rig 坐标走 `shared/` 既有跨端方案，与本规范无关；UI 图标若新建，统一线性、1.5pt 笔触、24×24 DIP 网格、圆角线帽。
- 不引入彩色卡通图标包；强调色只出现在状态点 / 主操作。

## 10. 交付前视觉验收清单

每个 Windows UI 改动合入前逐项过：

1. 三套皮肤（glass-light / glass-dark / dawn）各截一遍主窗 + 全部浮窗，与 macOS 同页截图并排比对：布局尺寸差 ≤ 2 DIP、圆角一致、色相肉眼无差。
2. 知识库页三风格（studio / dash / skin）切换不崩、不残留旧颜色。
3. 100% 与 150% DPI 下：描边不虚、圆角同心、文字不裁切（重点：搜索放大镜、键帽、分段控件）。
4. 浮窗 / 气泡 / 待办卡 / 预览窗全部不透明；主窗毛玻璃在 acrylic 不可用时走纯色兜底且高光边仍在。
5. 任一屏截图里强调色只出现一个视觉重心；无投影面上（Studio/Dawn）确认没有任何阴影。
6. 开减弱动态效果：无位移 / 弹跳，状态即时到位；关：弹簧过冲与停稳手感和 motion.md 参数一致。
7. 键帽只在热键注册成功时出现；塔罗牌无闪烁；循环流光只在目标卡 / 未读收件箱上。
8. grep 自检：绘制代码里无硬编码颜色 / 字号 / 圆角魔法值；无 WebView / 网页弹窗调用。
9. 间距全部落在 4 的倍数阶梯；控件高度对齐 28 / 32 / 36 / 24 四档。
10. 改了共享令牌或跨端行为，按仓库 AGENTS.md 同步更新文档并在变更记录署名。

## 11. 事实源码索引

| 主题 | macOS 出处 | Windows 现状 |
| --- | --- | --- |
| 基座令牌 | Sources/FDTheme.swift | 待建 UiTheme.hpp（本表 §2） |
| 皮肤模板与换肤 | Sources/MPSkin.swift | 无思维宫殿，待移植 |
| 玻璃材质 / 极光 | Sources/MPGlass.swift、MPGlassLens.swift | acrylic 降级（§6） |
| Dawn 组件 / 弹簧 | Sources/MPDawn.swift | 常量 + Spring 类移植 |
| 五大动效 | Sources/MPMotion.swift | §7 |
| 知识库 Studio / Dash | Sources/MPKbKit.swift、MPDashboard.swift、docs/design/kb-page.tokens.json | 待移植 |
| 塔罗牌 | Sources/FDTarot.swift | 色板照抄、GDI+ 渐变 |
| 键帽 / 剪藏气泡 | Sources/FDClip.swift（FDKeycap） | 快捷键文案改 Ctrl/Alt |
| DPI / GDI+ 先例 | — | windows/src/main.cpp:298、882、1988 |
| 跨端皮肤数据格式 | docs/skin-format.md、shared/SkinSpec.hpp | 已落地，勿改格式 |

---

变更记录：

- 2026-12-18｜豆包（办公模式）｜新建：Windows GDI+ 原生自绘的令牌层、字体 / DPI / 毛玻璃 / 弹簧移植方案与视觉验收清单
