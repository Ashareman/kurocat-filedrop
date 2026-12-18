# 设计令牌总表（精确值）

目录：§1 基座 FDTheme｜§2 皮肤模板 MPSkin（三套全值）｜§3 知识库页令牌（Studio / Dash）｜§4 字体与字阶｜§5 间距 / 圆角 / 控件几何｜§6 窗口与画板几何｜§7 塔罗场景色板｜§8 分类色与语义色

颜色一律 sRGB；hex 后两位 / alpha 为不透明度（1 = 不透明）。Windows GDI+ 用 `Color(alpha, r, g, b)`，注意 GDI+ alpha 也是 0–255 且颜色为非预乘（PARGB 印章仅限猫咪笔刷缓存）。

## 1. 基座层 `FDTheme`（Sources/FDTheme.swift）

适用：菜单栏猫、设置窗、剪藏气泡等思维宫殿之外的所有界面。深色基调，无浅色变体。

| 令牌 | 值 | 用途 |
| --- | --- | --- |
| bg | `#0B0D11` | 页面底 |
| panel | `#14171C` | 面板底 |
| raised | `#1D2128` | 抬升面、卡片 |
| stroke | 白 9% | 细描边 / 分隔 |
| text / text2 / text3 | 白 92% / 62% / 38% | 主文 / 次文 / 弱文 |
| accent | `#E39B3F`（猫琥珀） | 唯一强调色 |
| accentSoft | 同色 18% | 选中底 |
| ok / warn / danger | `#3DDC84` / `#E8A33D` / `#F26D6D` | 语义色 |
| rSmall / rCard / rBig | 6 / 10 / 14 | 小圆角 / 卡片 / 大面 |

字体函数：常规 `systemFont(size, weight)`；数字 `monospacedDigitSystemFont(size, weight)`。

## 2. 皮肤层 `MPSTemplate`（Sources/MPSkin.swift）

三套模板字段相同，下面按字段分组给值。"白 x%"= 白色叠加 alpha，"黑 x%" 同理。

### 2.1 液态玻璃 · 浅色 `glass-light`（出厂默认，isDark=false，kit=glass）

- 文案：text `#111827`、text2 `#4B5563`、text3 `#8B94A3`、dim `#B6BDC8`
- 面：card 白72%、cardHi 白88%、pill 白94%、well 黑5%、hair 白85%、line 黑8%、line2 黑15%
- 强调：accent `#4F6BF5`、accentSoft 同色12%；green `#0F9D6E`、cyan `#0E93C4`、amber `#D9861B`、red `#DC4C3E`、violet `#7C5CF0`
- 虹彩 iri：`#7FE3FF` → `#A9A0FF` → `#FFC58A`
- 圆角：rSmall 9 / rCard 16 / rBig 24
- 组件：buttonFill 白68%、buttonFillHi 白92%、buttonStroke 黑10%、inputFill 白68%、bar 白40%、field 白80%、rimInner 白75%、rowHover 黑5%、shadow 0.10
- 窗口：glassTint 白22%、backdropTint 白46%（macOS material `.sidebar`）
- 浮窗：panelFill 白97%、panelStroke 黑10%、panelRadius 18、onAccent 白

### 2.2 液态玻璃 · 深色 `glass-dark`（isDark=true，kit=glass）

- 文案：白 94% / 66% / 42%，dim 白26%
- 面：card 白9%、cardHi 白15%、pill 白20%、well 黑28%、hair 白16%、line 白10%、line2 白18%
- 强调：accent `#8B9BFF`、accentSoft 同色20%；green `#34D399`、cyan `#38BDF8`、amber `#FBBF24`、red `#F87171`、violet `#A78BFA`；iri 同浅色
- 圆角：9 / 16 / 24
- 组件：buttonFill 白12%、buttonFillHi 白22%、buttonStroke 白16%、inputFill 白12%、bar 白30%、field 白10%、rimInner 白22%、rowHover 白8%、shadow 0.28
- 窗口：glassTint 黑30%、backdropTint 黑42%（material `.hudWindow`）
- 浮窗：panelFill `#1A1C24` 97%（srgb 0.10/0.11/0.14）、panelStroke 白12%、panelRadius 18、onAccent `#0B0D11`

### 2.3 DawnUI · 仪器 `dawn`（isDark=true，kit=dawn）

来源：github.com/csuyincs-creator/dawnui 的 kit.css / site.css。PolyForm Noncommercial 1.0.0，再分发保留 THIRD_PARTY_NOTICES.md 声明。

- 文案：text `#E8E8E8`、text2 `#B0B0B0`、text3 `#8A8A8A`、dim `#6E6E6E`
- 面：card `#171717`、cardHi `#1D1D1D`、pill `#252525`、well `#111111`、hair `#343434`、line `#272727`、line2 `#343434`
- 强调：accent `#FE4D00`、accentSoft 同色16%；green `#22C55E`、cyan `#6FB6D9`、amber `#FFB21E`、red `#EF4444`、violet `#A78BFA`；iri 仅 `#343434`（无虹彩）
- 圆角：6 / 10 / 14
- 组件：buttonFill `#252525`、buttonFillHi `#2F2F2F`、buttonStroke `#4A4A4A`、inputFill `#171717`、bar `#0F0F10`、field `#1D1D1D`、rimInner `#2A2A2E`、rowHover `#222222`、shadow 0（无投影）
- 窗口：glassTint 全透明、backdropTint `#0A0A0A`（material `.windowBackground`，实质不透明）
- 浮窗：panelFill `#171717`、panelStroke `#343434`、panelRadius 12、onAccent `#111111`

Dawn 套件自带的 CSS 变量名（Windows / Web 移植直接沿用）：`--bg #0A0A0A`、`--s1 #171717`、`--s2 #1D1D1D`、`--s3 #252525`、`--s4 #2F2F2F`、`--ln #272727`、`--ln2 #343434`、`--ln3 #4A4A4A`、`--tx #E8E8E8`、`--dim #B0B0B0`、`--mu #8A8A8A`；主按钮 pri `#ECECEC` + priInk `#111111`，悬停 priHi `#FFFFFF`。

## 3. 知识库页令牌（docs/design/kb-page.tokens.json；代码 MPDashboard.swift / MPKbKit.swift）

Studio（设计稿风，默认）与 Dash（看板风）共用同一套色板，浅 / 深双值：

| 角色 | 浅 | 深 | 用途 |
| --- | --- | --- | --- |
| bg | `#EEF1EC` | `#0F1512` | 页面底（带极淡绿灰倾向，不是纯灰） |
| surface | `#FFFFFF` | `#18201C` | 卡片 |
| surfaceAlt | `#F7F9F6` | `#1E2924` | 行悬停、次级面 |
| sunken | `#E9EDE7` | `#1F2924` | 输入槽、分段控件轨道 |
| border | `#E3E8E1` | `#2A3630` | 卡片描边、分隔线 |
| borderStrong | `#D6DED5` | `#33413A` | 控件描边、空状态虚线 |
| text / text2 / text3 | `#1A231F` / `#4B5852` / `#7B8982` | `#ECF2EE` / `#B4C2BA` / `#7F8F87` | 三级文案 |
| accent / accentSoft | `#2F6FED` / `#E7EEFD` | `#6EA0FF` / `#1B2A47` | 主操作、选中 |
| lime | `#22C55E` | `#22C55E` | 只给选中的柱子 |
| barIdle | `#D3DCD3` | `#2C3A33` | 未选中柱子 |
| positive / warning / danger / info / violet | `#16A34A` / `#B9790B` / `#D13B3B` / `#0E8AA8` / `#6D55D8` | `#3DD684` / `#F2B44C` / `#F06A6A` / `#4CC2E0` / `#A993F5` | 语义 |
| dateTile 渐变 | `#6C5CE0 → #1FB5A6` | `#4B3FA8 → #0F6F66` | 右栏日期砖 |
| tipFill / tipInk | `#1A231F` / `#FFFFFF` | `#ECF2EE` / `#101814` | 柱顶读数 |

规则：该页面**一律无投影**，层次只靠 surface/surfaceAlt/sunken 三级色差与 border 描边。

## 4. 字体与字阶

- 字体栈：`SF Pro Text / PingFang SC / system-ui`（Windows 映射见 windows-port.md §3）。
- Studio 标准字阶（tokens.json）：caption 11pt / weight 500 / 字距 0.4；body 12/400；bodyStrong 12/600；subtitle 15/600；title 20/600；date 24/700；metric 28/700；hero 44/700。
- 宫殿通用控件常见字号：10.5、11.5、12.5（半像素层级，Windows 按 DIP 保留小数，渲染时随 DPI 取整）；键帽固定 9.5。
- 权重只用 400 / 500 / 600 / 700 四档；数字、计数、时间用等宽数字字体，避免跳动。

## 5. 间距、圆角、控件尺寸

间距阶梯（px / DIP）：4、8、12、16、20、24、32。页边距 = 栏距 = 卡内边距 = 16；卡间 gap 12。

圆角体系（不许跨套件混用）：

| 套件 | 控件 rControl | 输入 rInput | 卡片 rCard | 大卡 rBig | 浮窗 panelRadius |
| --- | --- | --- | --- | --- | --- |
| 液态玻璃 | 9 | 9 | 16 | 24 | 18 |
| DawnUI | 6 | 6 | 10 | 14 | 12 |
| Studio | 8 | 10 | 14 | 18 | — |

Studio 固定控件几何（MPKbKit）：headerH 56、statusH 28、railW 264、inspectorW 336、controlH 28、inputH 32、pillH 24、rowH 36、ringD 64、kpiH 132、trendH 196、dateTileH 92。

## 6. 窗口与画板几何

- 思维宫殿设计画板 1320 × 820（与知识库设计稿同尺寸）；窗口最小 980 × 620；标题栏透明、高 52，知识库页自带顶栏 56。
- 窄窗口规则：左栏 `max(200, 20%)`、右栏 `max(240, 26%)`、中栏至少 120；间距与内边距不随窗口缩。
- 宫殿窗口：无标题文字、透明标题栏、可拖背景移动、记住位置大小（autosave 名 `KuroCat.MindPalace`）、Esc 关闭、切应用不自动隐藏、是独立窗口。
- Windows 端对应窗口保持同样的最小尺寸与三栏比例；缩放策略用现有的 96 DIP 设计单位 × 窗口 DPI。

## 7. 塔罗场景色板（Sources/FDTarot.swift，仅落位牌桌）

goldHi `#FFF1B8`、gold `#E2B659`、goldMid `#A8771F`、goldLo `#6B4A12`、goldDeep `#2A1603`；cream `#FBEFD0`；牌面 ink `#0A0B1A`、ink2 `#1C203E`、plum `#58348B`；缎带 crimson `#C2182F`、crimsonLo `#730A19`。

牌面文字带投影：黑 75%、blur 2、y 偏移 −1。推荐态金光 blur 11 / alpha 0.8，悬停热态 blur 14 / 0.95。浮动即可，**不要闪烁动画**。

## 8. 分类色与语义用法

基座文件夹分类色 8 色（饱和度压在 55–65%，冷灰底上不跳），按索引循环：青灰 `#5CA8A3`、雾蓝 `#7594C2`、灰紫 `#9E80B8`、陶土 `#D19E6B`、橄榄 `#B8B870`、灰绿 `#80B88F`、玫瑰灰 `#C2858F`、中性 `#8F99A8`。

语义色只表达状态：成功=绿、警告=琥珀、危险=红、信息=青、紫=辅助分类；同一对象状态不变时颜色不许变；红绿色差之外辅以图标 / 文案，不单独靠颜色传义。

---

变更记录：

- 2026-12-18｜豆包（办公模式）｜新建：从 FDTheme / MPSkin / MPKbKit / MPDashboard / FDTarot 源码与 kb-page.tokens.json 汇总全部现行令牌值
