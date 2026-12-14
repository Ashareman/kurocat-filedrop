# KuroCat 产品更新进度、Bug 追踪与开发铁律文档

> **所有 AI Agent 与开发者在修改代码、回退提交或发版前，必须先完整阅读本文档！**  
> 每次完成功能改动、Bug 修复或版本发布后，必须同步更新本文档对应条目。

最后更新：2026-12-14（当前最新线上版本：`v1.7.3`）

## 2026-12-14 · 待办页接入 Multica 的任务流程：看板子页、智能体探测与可选真执行

- 豆包（办公模式）：用户要求「GitHub 上有个项目叫 multica-ai/multica，帮我接入改到代办页面里，结合目前的代办逻辑把它的移植过来」。确认过的方向：本地移植任务模型与流程（不部署服务器，数据存本地、继续同步飞书多维表格）；智能体执行做到「探测本机 agent CLI + 可选真执行」，没装就标「未安装」并降级为人工处理；待办页保留现有列表与时钟倒计时，新增「看板」子页，与列表共用同一份数据。
- **移植了什么**：只移植模型口径，没有拷贝 Multica 的代码。它的仓库是自定义 Multica License（Apache-2.0 加额外条件：自组织内免费，对外托管或嵌入售卖需商业授权）。
  - 任务（Issue）就是待办本身，带状态、优先级、指派（我 / 某个智能体 / 不指派）、活动流、运行记录与日志、交付物。
  - 七个状态分四类生命周期：未开始（待排期 / 待办）、进行中（进行中 / 待评审 / 阻塞）、完成（已完成）、关闭（已取消）。
  - 指派给智能体立即入队（待排期除外）；运行时离线则运行留在队列里；智能体开工置「进行中」，交付置「待评审」；运行失败、没有别的运行在跑、又没触发重试时「进行中」回滚「待办」；支持自动重试与超时；交付和失败都进收件箱等你拍板。
  - 没移植：Skills、Squads、Projects、Chat、PR 集成、Git 托管集成。
- **流程模型与存储**（`Sources/FDTodoFlow.swift`，新增）：状态文件 `~/.filedrop/todo-flow.json`；每条待办默认「待办 · 指派给我」；活动流、评论、运行日志都有上限（日志 400 行、单行 1000 字、事件 200 条、运行 20 条）；Autopilot 每 60 秒补跑一次队列，启动时回收上次没跑完的运行。
- **智能体探测与执行**（同文件）：内置 14 个常见 agent CLI 规格（Claude Code、OpenAI Codex、Cursor Agent、GitHub Copilot CLI、OpenCode、Qwen Code、Kimi、MiniMax Code、Factory Droid、Amp、Grok、Antigravity、Trae CLI、CodeBuddy），在常见安装目录里找，`--version` 最多等 4 秒并缓存 10 分钟。执行器用 `Process` 收 stdout / stderr，支持超时与取消，输出里的 `RESULT:` 行作为交付摘要。执行设置里可改执行目录（默认知识库）、自动开工、失败重试、最多重试（默认 1 次）、单次超时（默认 20 分钟）、各家参数（`{prompt}` 占位）与停用；没装的标「未安装」，派给它的待办一直排队并写明原因，等你人工处理。同时最多 2 个运行。
- **看板子页**（`Sources/MindPalaceBoard.swift`，新增）：待办页右上角多「列表 | 看板」页签。看板五列（待办 / 进行中 / 待评审 / 阻塞 / 已完成）加右侧详情抽屉（状态按钮、指派下拉、评审通过 / 打回 / 取消运行 / 开工 / 撤掉排队 / 重试 / 标记完成 / 打开来源、运行记录可展开看日志、活动流、评论）。工具条有收件箱（带未读数）、⏱ 25 分钟倒计时（给选中的卡起 / 撤）、在线智能体摘要、执行设置。拖卡换列就是改状态：拖回待办 = 打回，拖到已完成 = 评审通过并勾掉源头、问处理结论，从已完成拖回进行中 = 重新打开。沿用宫殿皮肤模板与塔罗牌卡片样式；看板模式下不显示左侧时钟卡，倒计时改放在工具条。
- **与现有待办逻辑的衔接**（`Sources/MindPalaceTodos.swift`、`Sources/FDIdle.swift`、`Sources/FDLarkInbox.swift`、`Sources/AppDelegate.swift`、`Sources/main.swift`、`build.sh`）：列表行挂流程徽标（状态 / 指派 / 失败）；完成时仍然问处理结论；已取消的待办不再进清单，也不再同步到飞书多维表格；新增 `FDDone.unmark`，从已完成拖回时撤掉源头勾选；智能体交付 / 失败时猫头提示（🤖 / ⚠️）；命令行 `--todo-flow`（只读看流程）、`--todo-flow runtimes`（看本机探测结果）、`--todo-flow-test <截图前缀>`（模型 + 界面自检）。
- 自检：43 个源文件类型检查、`./build.sh`（exit 0，二进制 sha256 `adc00f44…`）；`--todo-flow-test` 73 项全过（模型 57 项，含假智能体的排队 / 开工 / 交付 / 失败 / 超时 / 重试 / 收件箱；界面 16 项，含五列、同一张卡不重复、拖卡改状态、抽屉、收件箱、执行设置、倒计时）；首轮自检抓到一个真 bug（同一张卡同时出现在「待办」和「待评审」两列），已修；`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` / `--todo-test` / `--lark-inbox-test` / `--lark-clues-test` / `--filing-test` 全过；看板、详情抽屉、收件箱、执行设置四张离屏截图已目视。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261214-flow-before.app`）；装好的实例 `--todo-flow runtimes` 报 14 个智能体全部「未安装」（本机确实没装任何 agent CLI）。
- 未做 / 待定：只在离屏截图和自检里验收，没有在真实窗口里拖过卡、点过抽屉；本机没有任何 agent CLI，真执行只在自检的假智能体脚本上验收过，各家 CLI 的默认无头参数是按常见写法填的、没有实跑验证（可在执行设置里改）；口径是我定的 —— 默认指派给我、同一智能体不重复排队、同时最多 2 个运行、超时 20 分钟、最多重试 1 次、执行目录默认知识库、已取消不再进清单与多维表格（表里已有的旧记录不会自动删）；Multica License 的额外条件对「只移植流程口径」是否适用没有核实；Multica 的 Skills / Squads / Projects / Chat / PR 集成 / Git 托管集成没有移植；Windows 端未移植。

## 2026-12-11 · 归位页记下每次判断的逻辑链条，统计手动比例并给出优化建议

- 豆包（办公模式）：用户要求「思维宫殿中的归位 页面 增加 记录补充判断的逻辑链条 是ai 判定后 放到这里的 还是 用户手动。统计手动比例，逐渐做出优化。」
- **记录**（`Sources/MindPalaceFiling.swift`、`Sources/FileDrop.swift`）：每归档一个文件，流水里多一段判断链条 —— 规则这一步一句话（依据 + 别名 / 命中词 + 认出的客户与把握）、飞书线索这一步（够硬被采纳 / 不够硬 / 没找到 / 没查成）、AI 复核这一步（类别 / 目标 / 把握）、最后谁拍的板（规则 / 飞书 / AI / 手动 / 纠正）。同时记下系统推荐的归宿、有没有问过你、你有没有改道、当时为什么没把握。归位页里事后拖改也写链条：原判断每一步 +「你在归位页拖到 X」。
- **口径**：手动比例 =（牌桌上补充选 + 归位页事后拖改）/ 归位过的文件数；同名文件以最后一次为准；「全部按推荐」里原本没把握的算你拍板（照推荐）。
- **呈现**（`Sources/MindPalace.swift`）：归位页右上角多一块统计 —— 手动比例大字、构成色条（规则 / 飞书 / AI / 手动 / 纠正）、问过你几次（照推荐 / 改道）、最常问的原因、优化建议；流水每行多一行链条摘要（鼠标停一会儿看完整链条，右键「看判断链条」）；顶栏也报手动比例。
- **优化建议**：你改道到某家客户、而文件名里的代号（或客户名）还没进别名表时，给出「把 X 加进别名表 → 客户」的建议，旁边一键加；加完立刻从建议里消失。
- **老记录**：25 条老流水只有「谁定的」，没有链条明细，统计里单独标出，不混进「问过你几次」。
- **入口**：`KuroCat --filing-stats` 打印统计与建议；`--batch-chain [--lark] <文件…>` 打印每个文件的判断链条；`--filing-test` 离线自检（配合 `FILEDROP_ARCHIVE_FILE` / `FILEDROP_ALIAS_FILE` 指向临时文件，不碰真实数据）。
- 自检：41 个源文件类型检查、`./build.sh`（exit 0，二进制 sha256 `151f264d…`）；`--filing-test` 27 项全过；`--lark-clues-test` 29 项、`--todo-test` 38 项、`--lark-inbox-test` 18 项、`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` 全过；真实流水副本统计：25 个文件、手动比例 28%、全是老记录；样例流水与真实流水的归位页截图确认统计头、链条行、别名建议都画对了。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-chain-before.app`）。
- 未做 / 待定：没有在真实屏幕上拖文件归档后回宫殿看过链条（走的是样例流水 + 命令行推演）；趋势（近 30 个 vs 更早）要超过 30 个文件才显示；手动比例的分子分母、「全部按推荐」算你拍板、别名建议只在改道到客户时给，都是我定的口径，用户没有给细则；Windows 端未移植；未推送远端。

## 2026-12-11 · 判断文件归宿的推演链多了一路依据：到飞书里找相关文件与相似的聊天记录

- 豆包（办公模式）：用户要求「判断文件归宿的逻辑链可以 到飞书里找相关的文件 或者相似的聊天记录作为判断」。
- **取数**（`Sources/FDLarkClues.swift`，新增）：从文件名里抽最多两个关键词（已知代号 > 型号样式如 SC236 / Q390 > 英文词 > 去掉泛词的中文短语；文件名里没代号时看正文开头），每个关键词并行发两条只读搜索 —— 跨会话搜聊天记录（`im +messages-search`）和搜云空间文件（`drive +search`）。撤回的消息、闲聊群不取，标题里的高亮标签剥掉。实测一个关键词两条命令合计 3–5 秒。
- **打分**：每条证据（群名 / 文档标题 / 消息正文）对照本地每个客户目录 —— 证据里出现代号 +12、出现客户目录名 +8、与该目录里文件名重合的「够特别」的词按稀有度计分（封顶 8）；同一客户的多条证据按 1、1/2、1/3… 递减累加，同一条消息被重复搜到不会虚增。
- **什么时候算数**：至少两条独立证据、至少一条硬锚（证据里直接出现代号或客户名）、分数 ≥ 10 且明显领先第二名（≥ 1.6 倍）才算「够硬」，才替规则定客户；不够硬只把线索写进推演链让人自己拍板；规则认的是另一家时不自动定，导图上并排写出两边的说法。规则自己已经认准（强）的不查飞书。
- **呈现**：思维面板多出「▸ 飞书线索够硬 → BBPOS（11 条证据）」和证据行；导图根牌显示「飞书线索」，底部依据写「飞书线索：群聊「…」（11 条证据）」；不够硬时依据里写「飞书里有线索指向 X（n 条），不够确定」。先落「规则 + 飞书线索」，还不够明确才把线索块一并交给模型复核。
- **预算**：每次拖拽最多查 6 个文件、总时限 40 秒，同关键词的结果缓存 10 分钟（一批里同代号的文件只查一次）；没装 lark-cli、没登录飞书、文件名抽不出关键词时直接跳过，不影响原来的推演。
- **入口**：`KuroCat --lark-clues <文件名> [正文文件]` 真查一次并打印证据、候选客户与结论；`--batch-plan --lark` 推演时带上飞书线索；`--lark-clues-test` 跑离线自检。
- 自检：41 个源文件类型检查、`./build.sh`（exit 0，二进制 sha256 `c0639919…`）；`--lark-clues-test` 29 项全过；`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` / `--todo-test` 38 项 / `--lark-inbox-test` 18 项全过。真实只读查询：「SC236_低温起振失败分析.pdf」3.7 秒拿到 12 条证据，BBPOS 166.3 分 / 11 条证据 → 够硬；「信雅达_人脸支付终端_硬件评审纪要.pdf」「Q390_硬件评审纪要.txt」飞书里没有相关记录，如实写「没找到」。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-clues-before.app`）。
- 未做 / 待定：只在只读查询、自检和命令行推演里验收，没有在真实屏幕上拖文件看过牌桌上的线索行；飞书证据够硬的阈值（2 条证据 + 硬锚 + 10 分 + 1.6 倍领先）、规则与线索冲突时不自动归档、每次拖拽 6 次 / 40 秒的预算是我定的口径，用户没有给细则；线索只影响「客户」这一层，文档类型仍由规则判断；Windows 端未移植；未推送远端。

## 2026-12-11 · 剪藏保存后的提示条不再被裁掉：长文案折行，路径和待办内容整条显示

- 豆包（办公模式）：用户反馈「剪藏保存后它的弹窗 信息显示不全」。
- **原因**：猫头上的提示条按文字宽度画成一行，气泡比猫的窗口还宽时左右两头被窗口裁掉（例：「已收进知识库 · 00_收件箱/剪藏-2026-12-11.md」）；「已存成待办」只显示前 18 个字。
- **修法**（`Sources/OverlayWindow.swift`）：一行放得下的还是原来的单行 18pt；放不下的折成 14pt、最多 4 行（再多截断加省略号），宽度不超过猫画布；带「 · 」的先在分隔处断行（标题一行、详情另起一行）；顶上留白放不下时气泡往猫头上靠，不再出界。字多时多停一会儿（原来固定 4.2 秒，按字数最多加到 8.2 秒）。
- **内容**（`Sources/AppDelegate.swift`）：「已收进知识库」显示完整路径；「已存成待办」显示完整待办内容（原来只露前 18 个字），气泡 / 热键 / 快速存待办三处都一样。
- 自检：40 个源文件类型检查、`./build.sh`（exit 0，二进制 sha256 `2c91f4a8…`）；仓库五项自检、`--lark-inbox-test` 18 项、`--todo-test` 38 项、`--tag-e2e` 全过；新增 `--toast-shot <png> <文字>` 截了短文案、完整路径、40 字待办、67 字待办（实际存的待办最长 60 字）四张图，均完整显示。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-toast-before.app`）。
- 未做 / 待定：只在离屏截图里验收，没有在真实屏幕上存一条剪藏看过；提示条最多 4 行，超长文案仍会截断；Windows 端未移植；未推送远端。

## 2026-12-11 · 去掉 MAOWCHAT 匿名聊天室

- 豆包（办公模式）：用户要求「去掉maowchat 功能」。
- **删掉的文件**：`Sources/FDMaowChat.swift`（猫端入口：网址存取、打开多维表格 / 搭建规格、复制妙搭提示词）、`docs/MAOWCHAT-妙搭搭建规格.md`（备份在 git 历史 `29a1e8c`）。
- **删掉的入口**：状态栏菜单「💬 MAOWCHAT 匿名聊天室」；飞书面板的第 5 个页签「MAOWCHAT」（面板变成四个页签：身份 / 待办 / 吸收 / FAQ；越界的页码一律落到 FAQ）；设置卡片里「飞书（登录 / 待办 / 吸收 / FAQ / MAOWCHAT）」的文案（三语）；`build.sh` 的登记。
- **没动**：飞书侧的「MAOWCHAT 匿名聊天室」多维表格和搭建规格云文档没有删（那是飞书上的数据，删不删由你定）；`~/.filedrop/lark.json` 里本来就没有 `maowchat` 段。
- 自检：40 个源文件类型检查、`./build.sh`（exit 0，二进制 sha256 `3555e495…`）；`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` 全过；`--lark-inbox-test` 18 项、`--todo-test` 38 项、`--tag-e2e` 全过；`--lark-shot 4` 截图确认面板只剩四个页签、页码 4 落到 FAQ；装好的二进制里搜不到 `maowchat`。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-nomaow-before.app`）。
- 未做 / 待定：没有在真实屏幕上点过菜单和面板；飞书多维表格与云文档保留；Windows 端未移植；未推送远端。

## 2026-12-11 · 飞书群里 @我 的消息、别人私聊我的消息，自动收成待办

- 豆包（办公模式）：用户要求「自动识别 飞书中群@我 的信息保存进代办 或者私聊我的」。
- **取数**（`Sources/FDLarkInbox.swift`，新增）：每轮只跑两条飞书消息搜索 —— 一条查「@我 的群消息」，一条查「单聊消息」，都限定起始时间。搜索的「@我」会把「@所有人」和本人发的消息一起带回来，所以再按消息里 `mentions` 的 open_id 精确筛「真正 @ 到我的」，并排除本人发送、已撤回、机器人发送。
- **筛选**：正文去掉 @ 名字、富文本标签、图片占位，多行压成一段，超 300 字截断；纯图片 / 纯表情 / 纯文件 / 纯贴纸不收；私聊里「收到 / 好的 / 谢谢 / ok」这类纯应答和一两个字的碎片不收。
- **存法**：只存本地（`~/.filedrop/lark.json` 的 `inbox` 段），按消息 id 去重，清单最多 400 条，清掉的保留 30 天防重复。不写「KuroCat 待办」多维表格 —— 用户此前明确要求多维表格只保留剪藏的待办。
- **节奏**：默认开启，每 5 分钟查一次（菜单可改成 2 / 5 / 10 / 30 分钟、关掉、现在查一次）；第一次回看 6 小时，之后从上次水位前 5 分钟起查，两路都成功才推进水位；启动 20 秒后先查一次。
- **呈现**：和剪藏待办走同一套流程 —— 猫身卡片、思维宫殿待办页、倒计时、完成时的结论弹窗、到点自动清理都认它；卡片上带来源角标（群@ 蓝、私聊 绿）和「群名 · 发送人」，点标题直接在飞书里打开那条消息。到点没处理直接清理，并在「已清理待办.md」留一行归档。
- **入口**：状态栏菜单新增「📨 飞书 @我 / 私聊 → 待办」子菜单；命令行 `--lark-inbox` 立刻查一次，`--lark-inbox-test` 跑离线自检。
- 自检：41 个源文件类型检查、`./build.sh`（exit 0，二进制 sha256 `ddd6df44…`）；`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` 全过；`--lark-inbox-test` 18 项全过；`--todo-test` 38 项全过（含飞书待办一段）；`--tag-e2e` 端到端归档正常。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-inbox-before.app`）；装上后第一次自动检查按 6 小时回看，收进 16 条（群@ 12 · 私聊 4），日志里有一条「飞书待办：新收 16 条」。
- 未做 / 待定：只在只读查询与自检里验收，没有在真实屏幕上点过菜单和卡片；新待办只存本地、没有同步到飞书多维表格（按「只保留剪藏的」旧口径）；首次回看 6 小时是默认值；纯图片 / 纯文件消息目前不收；Windows 端未移植；未推送远端。

## 2026-12-11 · 多个文件 / 文件夹一起拖进来：每个单独识别归宿，不再整批按第一个存

- 豆包（办公模式）：用户要求「多个文件拖拽进去的时候 需要 单独识别每个独立文件/文件夹 要存放到哪里」。
- **原因**：之前一次拖入只拿第一个文件推演（文件名、正文、AI 结论都只看第一个），整批文件按同一条路线归档。
- **批次模型**（`Sources/FileDrop.swift` 的 `FDController`）：一次拖入的每个文件 / 文件夹各存一份 `BatchItem`（名字、是不是文件夹、正文、AI 结论、规则方案、推荐路线、已定归宿、是否用户亲手选的）。先按文件名各判一遍，后台再逐个读正文（文件夹读不出正文，就把里面装的文件名当线索，最多 60 个；文件最多读前 20 个），规则没把握的再各问一次 AI（每次拖拽最多 6 次）。思考面板逐条报每个文件的归宿与依据。
- **落在猫身上**：每个文件各看各的归宿 —— 有把握的（学过 / 命中关键词 / 客户认得很准 / AI 很确定）直接按自己的推荐归档；只要有没把握的就不无脑存放，摆出牌桌逐个问，并自动聚焦第一个没把握的。
- **牌桌**（`FDMapView`）：单个文件时左侧还是原来那张竖牌；多个文件时左侧变成一列文件牌（一次看 6 张，围绕正看的那个开窗，滚轮翻页），徽记颜色表示状态：朱红「？」还没定、青绿「✓」按推荐定了、金色「✎」你亲手改过；右侧三列仍是「正看的那个」的路线，底部文字带文件名。点文件牌换看；为正看的那个走完路线就给它定下归宿并自动跳到下一个没定的；都定完按归宿分组、一组一次归档。还留了一张「全部按推荐」一次收掉剩下的没把握项；按住 ⌥ 点牌 = 剩下的都放那儿。牌桌标题与提示跟着换成「逐个归类 · 每个文件 / 文件夹各走各的路」。
- **等补充时**：牌桌摆出来后，后台才读清的条目会直接按推荐定下；都定完就自动归档。等待超时从 2 分钟改成每个文件多给 15 秒。
- 自检：40 个源文件类型检查、`./build.sh`（exit 0）、`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` 全过；`--todo-test` 全过；`--tag-e2e` 端到端归档正常；新增 `--batch-plan <文件或文件夹...>`（只推演不归档）用 6 个自造文件 / 文件夹验证：6 个条目得到 6 种归宿，各走各的路；新增 `--map-shot ... [文件数]` 截了多文件牌桌（4 个 / 8 个开窗）、悬停文件牌、拖到叶子牌与单文件回归图，均已目视。
- 未做 / 待定：只在离屏截图与自检里验收，没有在真实屏幕上拖过一批文件；正文只读前 20 个、AI 最多问 6 次（超出的只按文件名判）；文件很多（上百）时没有做过性能验证；Windows 端未移植；未推送远端。


## 2026-12-11 · 待办窗口跟着思维宫殿的皮肤模板走；皮肤可在菜单里后台切换

- 豆包（办公模式）：用户要求「代办窗口也变成跟随思维宫殿的皮肤模板改变」。
- **皮肤模板层**（`Sources/MPSkin.swift`，新增）：一套模板就是一组 token（文案色 / 面 / 强调色 / 虹彩 / 圆角 / 按钮与输入框 / 窗口底板 / 浮窗样式）。内置两套：「液态玻璃 · 浅色」（与原来的宫殿观感逐值一致，出厂默认）和「液态玻璃 · 深色」。`MPSkin.active` 读当前模板并缓存；`MPSkin.set` 写进 `UserDefaults`（`MP.skinTemplate`）并广播 `mpSkinChanged`。
- **宫殿跟着变**：`MPG`（`MPGlass.swift`）与 `EHT`（`MPHorizon.swift`）的 token 从 `static let` 改成读 `MPSkin.active` 的计算属性，成员名不变，几百处引用自动跟着换；玻璃卡片投影、胶囊按钮、输入井、页签描边、窗口底板（玻璃染色 / 材质 / 乳白层）以及宫殿里写死的白底都改走 token；窗口外观按模板取浅色 / 深色。宫殿开着时换模板：拆掉旧窗口按原位置、原页签重搭（标签变更观察者重搭前先移除，不会越攒越多；检索页光束定时器在视图释放时停掉）。
- **待办窗口跟着变**：猫身待办卡片（`FDTodoPanel` / `FDTodoRow`）、完成时的结论弹窗（`FDConclusionPanel`、按钮 `FDPillButton`、倒计时条 `FDCountdownBar`）、快速存待办面板（`FDQuickTodoPanel`）的底板、描边、圆角、文字、勾选框、悬停底、强调点、按钮全部改读模板，面板外观一起切；已打开的卡片和弹窗收到通知后原地重画（正在写的结论草稿不丢）。宫殿待办页本来就用 `MPG`，自动跟随。
- **入口**：状态栏菜单新增「🎨 思维宫殿皮肤」（紧挨「🧹 到点没处理自动清理」），选哪套立刻生效，不用重启；命令行 `--skin <id>` 只在本进程里临时指定模板，给自检和截图用。
- 自检：40 个源文件类型检查、`./build.sh`（exit 0）、`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` 全过；`--todo-test` 31 项全过（新增皮肤模板 5 项）；深色模板的待办卡片 / 结论弹窗 / 宫殿待办页与浅色模板的待办卡片离屏截图看过。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（二进制 sha256 `d9281ac0…`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-skin-before.app`）。
- 未做 / 待定：猫身待办卡片、结论弹窗、快速存待办面板由原来的深色变成与宫殿一致的浅色玻璃（默认模板），想用深色在菜单里切；只做了两套模板（浅色 / 深色），没有做更多花色，也没有设置窗口；换模板时宫殿整窗重搭只在代码层面验证过，没有在真实屏幕上看过重搭后的状态（导师页 WebView、图谱定时器等）；只在离屏截图里验收，没有在真实屏幕上点过菜单切换；Windows 端未移植；未推送远端。

## 2026-12-11 · 待办正文不再只露一行：猫身卡片、宫殿待办页、结论弹窗都整段折行

- 豆包（办公模式）：用户反馈「代办的事情显示不全」。
- **原因**：猫身卡片的行把正文截成一行（按宽度逐字删到放得下再加「…」）；宫殿待办页的标题用单行截断的按钮；结论弹窗里待办文字只露一两行；宫殿倒计时卡的标题也是单行截断。
- **修法**（`Sources/FDIdle.swift`）：`FDTodoRow` 正文改成整段折行自绘，行高随行数自适应（勾选框跟第一行、来源角标固定右上、倒计时固定右下、笔记名在底部）；`FDTodoPanel` 按每行实际高度排版，总高超过所在屏幕可见高度（且不超过 720）时行放进滚动视图。
- **宫殿待办页**（`Sources/MindPalaceTodos.swift`）：每行标题改成本行自绘折行、行高自适应；倒计时卡标题可折两行。
- **结论弹窗**（`Sources/FDTodoDone.swift`）：待办文字整段折行（最多 6 行），弹窗高度随行数变高。
- 自检：`--todo-test` 新增长文本一节（长待办行高、长短行高、三行卡片变高、滚动兜底、高度封顶、宫殿页与结论弹窗离屏截图），连同皮肤模板一段共 31 项全过；长待办卡片、滚动兜底、宫殿待办页离屏截图看过（结论弹窗长文本那张截图没能目视）。已随皮肤模板版本一起替换并重启 `~/Applications/KuroCat-FileDrop.app`。
- 未做 / 待定：只在离屏截图与自检里验收，没有在真实屏幕上看过；Windows 端未移植；未推送远端。

## 2026-12-11 · 待办做完了问一句「要不要写处理结论」；到点没处理自动清理

- 豆包（办公模式）：用户要求「代办完成时 可以增加一个弹窗 提示 要不要 写处理结论。到时间没有处理自动清理掉」。
- **完成弹窗**（`FDConclusionPanel`，`Sources/FDTodoDone.swift`）：在猫身待办卡片或思维宫殿待办页勾掉一条待办，猫旁边弹出浮窗问「要不要写处理结论？」，20 秒没人理自动收起（底部有倒计时条）。点「写结论」展开输入框（⌘↵ 保存、Esc 取消），保存后结论记两处：源头那一行后面追加「 · 结论：xxx」（`FDTodoConclusion`，换行压成一行），以及 `~/.filedrop/todo-conclusions.jsonl`；随后触发一次飞书同步。
- **到点没处理自动清理**（`FDTodoCleaner`）：倒计时到点先响铃并把这条待办叫出来，同时排上宽限期（默认 10 分钟；菜单「🧹 到点没处理自动清理」可选 到点立刻清理 / 宽限 10 分钟 / 宽限 30 分钟 / 不自动清理）。宽限期内猫身卡片和思维宫殿待办页的这一行显示红色 🧹 倒计时；做完了就取消清理，重新起倒计时也取消。宽限期走完还没处理：这一行从「剪藏待办.md」挪到 `00_收件箱/已清理待办.md`（标成 `- [-]` 并注明到点时间），`~/.filedrop/cleaned.jsonl` 留清理流水，猫的卡片与思维宫殿待办页刷新，飞书记录在下次同步时删掉（先备份）。
- **重启补提醒**（`FDTodoClock.load`）：以前重启时已过期的倒计时直接丢掉，现在留着，启动第一秒就补提醒并排上宽限期。
- **飞书**（`FDLarkTodos`）：「KuroCat 待办」多维表格新增文本字段「处理结论」（`fldpSKb6aT`），同步时把本地结论写进对应记录；被自动清理的待办同步时删除远端记录，删前备份到 `~/.filedrop/backup/`（没删掉的留到下次再试）。
- 自检：39 个源文件类型检查、`./build.sh`（exit 0）、`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` 全过；新增 `--todo-test <截图前缀>`（临时知识库 + 临时状态目录，不动真实数据）17 项全过，三张离屏截图（问一句 / 写结论 / 到点卡片带红色倒计时）看过；另用临时状态对真实多维表格跑了一次同步：自检记录的「处理结论」写进去了、被标记清理的记录删掉了（带备份），两条自检临时记录事后都已删掉。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（二进制 sha256 `a7b7296f…`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-todo-done-before.app`）。
- 未做 / 待定：「到时间没有处理自动清理掉」按「倒计时到点仍未完成 → 宽限 10 分钟后清理」实现（弹窗本身也有 20 秒自动收起），想改成到点立刻清可在菜单里选；宽限期与弹窗时长存在 UserDefaults（`FD.todoCleanGrace` / `FD.todoDoneAskSeconds`），没有做设置窗口入口；只在自检与离屏截图里验收，没有在真实屏幕上点过；Windows 端未移植；未推送远端。

## 2026-12-11 · 拖拽途中牌桌不再闪退；导图节点像水滴一样靠近放大、远离缩小

- 豆包（办公模式）：用户反馈「拖动到次级菜单界面闪退，但我并没有松手」，并要求「选框随拖动在靠近的节点放大、远离节点缩小，让我看清里面的文字」，随后追加「要自然的缩放，远离的节点也要有缩小的效果，像水滴滑动的效果，而且左右拖动时要保持聚焦的节点尽量居中」。
- **闪退原因与修法**（`FDController`，`Sources/FileDrop.swift`）：指针一离开猫（人还按着鼠标往牌桌上拖）就触发 `draggingExited` → `draggingEnded` → 0.6 秒后收牌，牌桌自己消失又重摆。现在 `draggingEnded` 不直接收牌，而是每 0.15 秒看一次鼠标左键（`NSEvent.pressedMouseButtons` 与 `CGEventSource.buttonState` 两路取或，拖拽会话里也能认）：还按着就等着，真正松开后再过 0.6 秒收牌，最多等 10 分钟兜底；正在等用户补充归宿时不收；拖拽进行中同一批文件不重摆牌桌。日志里会记「鼠标还按着：牌桌先不收 / 鼠标已松开：0.6 秒后收牌」，方便核对。
- **水滴缩放**（`FDMapView`）：指针附近像有一滴水——水滴中心吸到聚焦节点的正中（压在牌上时吸紧，落在牌与牌之间时平滑滑到两边的中间，离所有牌都远时跟着指针走）；聚焦的牌放大到 1.5 倍，紧邻的牌约 1.25 倍，离水滴越远越小，50pt 以外缩到 0.8 倍；根牌只放大到 1.12 倍、缩到 0.9 倍。同一列按放大后的高度重新叠放、整列中心不动，放大的牌把上下的牌挤开而不是盖住；最右列放大后不越出牌桌金框。命中按放大后的位置算，连线从放大后的牌缘接出，画牌时整张牌连同文字一起缩放。牌下面垫一圈很淡的凸透镜（水滴）。全部按指针位置直接算，不加定时器动画（沿用「只保持浮动、不要闪烁」）。
- **自检入口**：`--map-shot` 增加第 5 个参数 `[指针x,y|-]`（把指针摆在牌桌上的任意位置截图）；新增 `--map-bench [次数]`（指针乱走、每次重画整张牌桌，量一次重绘耗时）。
- 自检：38 个源文件类型检查、`./build.sh`（exit 0）、`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` 全过；`--map-bench 400`：19 个节点平均 1.96 ms 一次重绘（最慢 49 ms 是第一次画牌桌缓存）。`--map-shot` 拖到叶子牌 / 拖到文档类型牌 / 指针在两列之间 / 指针在两行之间 / 指针压在牌边缘 / 指针远离所有牌 / 拖到类别牌 / 指针在文件牌上八种状态离屏截图看过。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（二进制 sha256 `bf78cc6a…`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-map-lens-before.app`）。
- 未做 / 待定：闪退修复与水滴缩放都只在离屏截图、重绘耗时自检和日志里验收，没有在真实屏幕上用鼠标拖文件看过；「聚焦的节点尽量居中」按「水滴中心吸到聚焦节点正中」实现（不是牌桌横向跟着聚焦列滚动），如果要的是牌桌滚动要另做；Windows 端未移植；未推送远端。

## 2026-12-11 · 拖文件归档的推演改成思维导图：顺着牌走，途中可以改走别的路

- 豆包（办公模式）：用户要求「拖动文件存放的逻辑思维链要用类似思维导图的方式推演归类，拖动时可以顺着思维导图回去选择新的路线」，风格沿用塔罗牌。
- **导图结构**（`FDMapNode` / `FDMapModel` / `FDMapView`，`Sources/FileDrop.swift`）：从左到右四列——根牌（文件本身，竖版塔罗牌，带文件名里找到的线索）→ 五大类 → 当前类别下的二级（客户名 / 主题）→（仅客户资料）8 个文档类型。节点是横放的小塔罗牌；推荐路线用亮金连线 + 「推荐」缎带，其余连线压暗；底部两行金字显示当前路线与判断依据。牌桌仍是红缎桌布 + 金色立体边框，固定 654×375，途中不因换类别而跳。
- **怎么顺着导图改路线**：
  - 鼠标悬停 / 把文件拖到任一类别牌上：导图第二列立刻换成那一类的二级，可以一路往右看。
  - 拖到或点到类别牌 = 路线改从这一类往下走，文件先不落盘（等 120 秒，没选就当没发生）；拖到二级牌或文档类型牌 = 直接归档到那张牌。
  - 鼠标在牌桌内移动时聚焦的类别保持不变，避免在节点间移动时列内容来回跳；离开牌桌才回到「已选 / 推荐」路线。
  - 落在空白处或文件牌上 = 不处理，系统把文件弹回原处。
- **绘制**（`Sources/FDTarot.swift`）：新增横牌 `drawPlaque`、金线 `drawBranch`（暗 / 路线 / 拖入三态）、标题折行 `wrap` / `fitted`；根牌标题去掉扩展名、最多两行，字号在 11.5 / 10.5 / 10 / 9.5 里挑放得下的。导图里没有任何动画（沿用「只保持浮动、不要闪烁」的决定）。
- **行为变化**：客户资料手动归档的路径现在带文档类型（`客户资料/客户/文档类型`），文件名前缀是文档类型，与落在猫身上的自动路径一致（此前手动归档的前缀是客户名）。原来的卡牌视图 `FDCardView` / `FDSlotView` 整段删除；`AppDelegate.swift` 的 `snapshotSlots` 改名 `snapshotMap`；`main.swift` 的自检入口 `--cards-shot` 换成 `--map-shot`。
- 自检：38 个源文件类型检查、`./build.sh`（exit 0，0 error）、`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` 全过；`--map-shot` 默认 / 聚焦「公司资料」/ 拖到类别牌 / 拖到二级牌 / 拖到文档类型牌五种状态离屏截图看过。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（二进制 sha256 `3a1b3ec7…`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-map-before.app`）。
- 未做 / 待定：只在离屏截图里验收过，没有在真实屏幕上用鼠标拖文件、点牌、悬停改走；Windows 端未移植；未推送远端。

## 2026-12-11 · 塔罗牌只保留浮动、去掉闪烁：翻面 / 摇摆 / 三维倾斜全删

- 豆包（办公模式）：用户反馈上一版塔罗牌「效果还不如不闪」，要求「只保持浮动，不要闪烁」。
- **去掉的**：发牌时的牌背翻面（`FDTarot.drawBack` 与 `FDCardView.faceUp` 一并删除）；落桌后的轻微摇摆、绕 x / y 轴的三维倾斜与透视；30fps 定时器逐帧改位置。
- **保留并改好的浮动**：只做上下浮动（±3pt，来回 4 秒，相邻的牌错开 0.6 秒像一道波），改由 CoreAnimation 按屏幕刷新率插值，不再占用定时器；幅度取整点，起止都落在像素上，牌面文字不发糊；影子留在桌布上，只随浮动轻微变淡。
- **入场也改安静**：牌从各自位置上方 22pt 轻轻落下并淡入（0.34 秒），不转、不翻面。
- **悬停 / 拖入不打断浮动**：只有抬起或放下的那两张牌会停掉浮动再续上，其余的牌继续浮，不会跳。
- 自检：38 个源文件类型检查、`./build.sh`（exit 0，0 error）、`check-rig.sh` / `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` 全过；`--cards-shot` 在 0.7 / 1.0 / 1.5 / 2.0 / 2.7 / 3.0 秒读各张牌的浮动偏移，数值在 0–3pt 之间连续变化（例：第 1 张 0.06 → 0.38 → 1.50 → 2.61 → 2.94 → 2.62）。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（二进制 sha256 `80e0203a…`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-tarot-float-before.app`）。
- 未做 / 待定：真实屏幕上的观感需要用户自己看；离屏截图走的是图层的静态状态，拍不到浮动动画，动画只通过浮动偏移数值验证；Windows 端未移植；未推送远端。

## 2026-12-11 · 落位卡牌与牌桌重绘成塔罗牌风格（红缎桌布 + 金色立体边框 + 浮动）

- 豆包（办公模式）：用户要求「拖拽后弹出的所有落位卡牌都重绘成塔罗牌风格，卡牌要有浮动效果，窗口要有塔罗牌相关的背景（比如红缎桌布），边框要有质感、有立体效果」，并要求不用问意见、功能全部完成、做好 git 管理。
- **新增 `Sources/FDTarot.swift`（只负责画）**：
  - 牌面：午夜蓝底 + 紫光 + 星点，外圈渐变金边 + 内细线 + 四角星，顶部罗马数字牌位，右上角类别宝石，中央 16 芒太阳纹章 + 首字，标题横幅（最多两行），底部小字；「推荐」是压在牌顶的深红缎带 + 金色光晕；拖入时亮金粗边 + 「松手放这里」。
  - 牌背：菱形格 + 中央八芒星（发牌翻面时用）。
  - 牌影：CoreImage 高斯模糊出的软影。
  - 牌桌：红缎（底色渐变 + 斜向亮暗褶皱 + 大块柔光 + 细布纹 + 暗角）；边框（内阴影 + 外暗边 + 渐变金带 + 高光 / 暗线 + 珠边 + 内金线 + 四角星）；金色衬线标题与提示。整张桌布画成 2x 位图缓存，卡牌动画时不重画。
- **`FDCardView` / `FDSlotView`（`Sources/FileDrop.swift`）**：卡牌改成 92×150 的塔罗比例；发牌时牌从猫那边一张张飞下来、途中由牌背翻成牌面；落桌后持续浮动（上下浮动 ±3pt、轻微摇摆、绕 x / y 轴的透视倾斜，悬停时收敛）；每张牌在桌布上有一层不随牌浮动的影子，牌抬得越高影子越远越淡；牌桌不可见或移出窗口即停表。
- 截图验收发现并修掉两处：桌布布纹噪点被当成不透明白点（位图要预乘 alpha）；右上角提示字对比度太低（改金色衬线字）。`NSBezierPath.cgPath` 要 macOS 14+，部署目标是 11.0，改为按路径元素自己拼 `CGPath`。
- 自检：38 个源文件类型检查、`./build.sh`（exit 0，0 error）、`check-rig.sh`（582 cases match）/ `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `update_verify_test` 全过；`--cards-shot` 类别层 / 客户层 / 悬停 / 拖入 / 发牌途中两帧 / 最终画面都离屏截图看过。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（二进制 sha256 `457f19a8…`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-tarot-before.app`）。
- 未做 / 待定：只做了离屏截图验收，没有在真实屏幕上用鼠标拖文件、点牌；浮动是持续动画，截图里只看到固定时刻的一帧；`--cards-shot` 的 `anim` 后面加了可选的等待秒数（截发牌途中用）；Windows 端未移植；未推送远端。

## 2026-12-11 · 思维宫殿换 LiquidGlass-Vue 液态玻璃皮肤（五个页签全部玻璃化）

- 豆包（办公模式）：用户澄清「要改的不是猫猫的皮肤，而是思维宫殿的」，指定参考开源项目 LiquidGlass-Vue（`https://github.com/TuDouPn/LiquidGlass-Vue`，Vue 3 液态玻璃组件库：WebGL2 实时折射 + 色散 + 弹簧动效）。按它的静态观感在 AppKit 里重画思维宫殿；猫的液态玻璃皮肤保持原样（仍是设置里的可选项，默认关）。
- **只动宫殿自己的配色**：新增 `Sources/MPGlass.swift`——`MPG`（浅色玻璃 token，与 `FDTheme` 同名成员）、`MPGlass.card / pillButton / primaryButton`、`MPGlassBackdrop`（macOS 26+ 用 `NSGlassEffectView` 做真实折射，低版本退回 `NSVisualEffectView` + 半透明白底）、`MPGlassRimView`（虹彩描边）、`MPModeTabs`（胶囊槽 + 白色滑块，`CASpringAnimation` 弹簧滑动）、`MPGlassWell`（胶囊输入槽）。`EHT` 整体指向 `MPG`；猫与其他面板共用的 `FDTheme` 一行没改。
- **观感取值**（从上游 `GlassCard.vue` / `GlassTabs.vue` / `GlassButton.vue` 提炼）：卡片 = 白底 62% + 1pt 白描边 + 柔和投影，圆角 16 / 24；页签 = 黑 5% 胶囊槽、白色滑块、选中项深色字；按钮 = 胶囊 + 白底 60% + 黑 10% 描边；主按钮 = 靛蓝胶囊 + 白字；窗口强制 `.aqua` 浅色外观，不随系统深色变黑。WebGL 折射 / 色散引擎（约 180KB）没有复刻。
- **五个页签全部玻璃化**：知识库（左栏客户列表、中间图谱白玻璃节点、右侧抽屉、筛选药丸、底栏）、归位（星系图 + 流水行玻璃卡）、检索（提问卡、主按钮、答案卡、结果列表）、导师（状态条、胶囊按钮、引导页）、待办（时钟卡、倒计时卡、清单）；`MPCustomer.swift` 全文件换 `MPG` 并统一产品线配色，`MPCustomerEdit.swift` 改浅色。
- **截图验收发现并修掉三处**：选中页签的字被白色滑块盖住（文字改到滑块上层的独立图层）；知识库页搜索框是方角（胶囊圆角改为跟随实际高度）；图谱图例和节点叠在一起看不清（加玻璃底板）。
- 自检：`check-rig.sh`（582 cases match）/ `check-skins.sh`（PASS）/ `check-eye-closure.sh`（PASS）/ `parse_test` / `update_verify_test` / `./build.sh`（exit 0，0 error）全过；`--palace-tab 0..4` 五页离屏截图都看过。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（二进制 sha256 `a2b95df4…`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-palace-glass-before.app`）。
- 未做 / 待定：`NSGlassEffectView` / `NSVisualEffectView` 的真实折射与毛玻璃底板在离屏截图里看不到，只验证了布局与配色，没有在真实屏幕上看过；皮肤固定浅色，没做深色自适应；Windows / Linux 端未移植（那边可以直接用 LiquidGlass-Vue 本身）；未推送远端。

## 2026-12-11 · 修 4 个 bug + 7 项优化：热键 / 倒计时 / 归宿询问 / 只留剪藏待办 / 待办页 / 液态玻璃皮肤 / 性能

- 豆包（办公模式）：用户反馈 4 个 bug 与 7 项优化，要求「不用问意见，把功能全部完成」「做好 git 管理」。
- **Bug ① 页签与页面不一致**：`MindPalace.selectFiling()` 只切页面、没动页签样式（下划线停在「知识库」）→ 改为 `styleTabs(1); applyMode(1)`。
- **Bug ② 待办卡片不跟着猫走**：AppDelegate 从没给 `todoPanel.anchorProvider` 赋值，跟随逻辑空转 → 注入锚点，并在 `renderTick()` 每帧调 `todoPanel.reposition()` / `clipBubble.reposition()`。
- **Bug ③ 久置后要双击两次猫头**：智能鼠标穿透只在 `renderTick()` 刷新，猫睡着时窗口仍穿透，第一下点击漏到后面窗口 → 加全局 + 本地 `.mouseMoved` 监视器（窗口外扩 40pt 内一动就刷新穿透），并在 `mouseUp` 里按「0.45 秒内连点两下猫头」兜底判定双击。
- **Bug ④ 有待办却提示空**：`FDIdle.scanTodos()` 旧实现「过期才后台重建、本次先返回旧缓存」→ 改同步扫描 + 1.5 秒缓存。
- **功能 ① 快捷热键**（新增 `FDHotkeys.swift` + `FDQuickTodoPanel`）：6 个动作可配置（快速存待办 ⌃⌥T / 思维宫殿 ⌃⌥K / 叫出待办 ⌃⌥D / 剪藏入库 ⌃⌥C / 文件剪贴板 ⌥⌘V / 换皮肤 ⌃⌥S 默认关）；设置「系统」页点按钮录制、Delete 清除、Esc 取消、必须带 ⌘⌃⌥、与别的动作冲突时清掉对方、底部「恢复默认」；快速存待办面板回车存入、⌘回车存入并起 25 分钟倒计时。
- **功能 ② 归位记录打开入口**：每行右下角悬停「打开」「文件夹」、右键菜单（打开文件 / 打开所在文件夹 / 改标签）、双击直接打开；文件不在就退而打开所在文件夹。
- **功能 ③ 归宿不明确时让用户补**：只有「以前这么归过 / 命中客户且置信强 / AI high」算明确，兜底（「没匹配到客户，归公司资料」之类）一律算不明确 → 摆出类别牌让用户选，toast 提示，右键取消，120 秒没选自动收起、文件留在原处。
- **功能 ④ 只留剪藏待办 + 倒计时**：`FDIdle` 只扫 `00_收件箱/剪藏待办.md`（来源「剪藏」），知识库里的待办不再展示；`FDLarkTodos` 同步时把多维表格里「本地ID」不以 `clip-` 开头的记录先备份到 `~/.filedrop/backup/` 再删（备份失败就不删）；新增 `FDTodoClock.swift`（落盘 `~/.filedrop/todo-timers.json`，每秒走表，到点响铃 + toast + 叫出卡片，勾掉待办自动取消倒计时）。
- **功能 ⑤ 思维宫殿待办页**（新增 `MindPalaceTodos.swift`）：页签从 4 个变 5 个（知识库 / 归位 / 检索 / 导师 / 待办）；左栏时钟卡 + 倒计时卡，右栏剪藏待办清单（勾选 / 打开笔记 / 剩余时间 / ⏱ 25′）。
- **功能 ⑥ 液态玻璃皮肤**：毛玻璃底板（`NSVisualEffectView` + 猫剪影遮罩）+ 离屏合成（冰蓝染色、上亮下暗、左上高光、边缘光）；设置「外观」页开关，⌃⌥S 在毛色 / 自定义 / 玻璃之间切换，手动挑毛色或导入皮肤自动退出玻璃。抖音参考视频没抽到帧，按「液态玻璃」的通用观感实现。
- **功能 ⑦ 性能**：拖拽 / 缩放时窗口移动合并成每帧一次（原来每个鼠标事件一次）；键盘贴图与跑马灯缓存各加一格备用（拖拽时缩放档位来回跳导致重建，300 帧里重建 17 次 → 9 次）；离屏位图改成借出 / 归还复用池；玻璃边缘光从 12 次整幅错位叠加改成 vImage 腐蚀 alpha 通道。离屏 2x 拖拽 300 帧：原画平均 1.77ms（P95 5.5ms → 2.8ms），玻璃平均 8.1ms（优化前 32.7ms），1x 玻璃 2.4ms；玻璃在拖拽中用半分辨率、松手恢复全清。物理步进 0.017ms。说明：「优化 100 倍」做不到——瓶颈是 CoreGraphics 在 CPU 上逐帧光栅化整只矢量猫（约 1.8ms/帧），已接近下限；拖拽卡顿更可能来自每个鼠标事件都移动一次窗口，这部分已合并。
- 自检：`check-rig.sh`（582 cases match）/ `check-skins.sh`（6 PASS）/ `check-eye-closure.sh`（PASS）/ `parse_test` / `update_verify_test` / `./build.sh` 全过；`--palace-tab 4` 待办页、`--glass-shot` 待机与拖拽截图正常；飞书同步跑过一次，清掉非剪藏 197 条（备份 `~/.filedrop/backup/lark-todos-prune-2026-12-11-132837.json`）。已替换并重启 `~/Applications/KuroCat-FileDrop.app`（二进制 sha256 `67699496…`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261211-perf-before.app`）。
- 未做 / 待定：热键需求原话在「可以配置热键在快速存入待办和」处截断，按六个动作实现；只留剪藏后，本地待办与飞书表目前都是 0 条（剪藏待办文件里没有未勾项），存一条剪藏待办后才会出现；没有鼠标自动化，拖拽 / 双击 / 录制热键只在代码与离屏自检层面验证，没在真实屏幕上点过；毛玻璃底板（`NSVisualEffectView`）的效果离屏截图里看不到，只验证了猫本体的玻璃质感；Windows 未移植。

## 2026-12-10 · 与飞书深度结合：登录识别岗位、待办同步多维表格、消息吸收 + FAQ 反哺、MAOWCHAT

- 豆包（办公模式）：用户要求「从四个方向与飞书结合」，并明确「聊天室用妙搭」「不用问意见，把功能全部完成」「做好 git 管理」。
- **① 用户画像入口取消，改为飞书登录识别**：`FDProfile.swift` 删掉画像窗口与首次引导，只留数据层；新增 `FDLark.swift`（lark-cli 封装、状态 `~/.filedrop/lark.json`、身份）、`FDLarkRole.swift`（线索 = 群名 + 本人近期发言 + 知识库客户目录 → DeepSeek 推断 → 关键词规则兜底；空字段直接填、上次识别填的跟着更新、人手改过的不覆盖并记入 `kept`）、`FDLarkWindow.swift`（五页签面板：身份 / 待办 / 吸收 / FAQ / MAOWCHAT）。首次启动未登录飞书时 2.5 秒后自动打开面板身份页；右键菜单去掉「👤 个人画像」，加「🐱 飞书…」与「💬 MAOWCHAT」。
- **② 待办 ↔ 飞书多维表格**（`FDLarkTodos.swift`）：推 = 本地未勾待办建记录（标题 / 状态 / 优先级 / 来源 / 客户 / 负责人 / 来源笔记 / 链接 / 本地ID）；拉 = 飞书勾掉的本地也勾、转办给别人的猫不再提醒、飞书里直接加的进猫的待办；靠「本地ID」（来源 + 文本 + 笔记路径的 SHA-256 前 16 位）对号，本地状态丢了会按本地ID 从飞书认回来，不重复建。
- **③ 知识库主动吸收 + FAQ 反哺**（`FDLarkAbsorb.swift`）：扫群 → 预筛 → 模型挑 ≤8 条（或规则兜底）→ 候选列表；点「收进知识库」写 `00_收件箱/飞书吸收-<日期>.md`（署名 KuroCat（飞书吸收），变更记录只追加）；FAQ 每周五 17:00 从「问题排查」笔记 + 最近收进来的内容出 ≤12 条问答 → 本地 `~/.filedrop/faq/` → 飞书云文档 → 给自己 / 指定群发消息。
- **④ MAOWCHAT 匿名聊天室**（`FDMaowChat.swift`）：数据层是「MAOWCHAT 匿名聊天室」多维表格（房间 / 马甲 / 消息 / 点赞 / 举报五张表，不存任何身份字段），前端用妙搭；猫端入口 = 右键菜单「💬 MAOWCHAT」+ 面板页（填妙搭网址、打开多维表格、打开搭建规格、复制妙搭提示词）。妙搭应用本身要在妙搭里搭，规格见 `docs/MAOWCHAT-妙搭搭建规格.md`。
- 命令行（不启动桌宠）：`--lark-login`、`--lark-todos-sync`、`--lark-todos-keys`、`--lark-absorb`、`--lark-absorb-accept-all`、`--lark-faq`、`--lark-shot <页> <png>`；测试用环境变量 `KUROCAT_LARK_STATE` / `KUROCAT_LARK_CLI` / `KUROCAT_LARK_TODO_BASE` / `KUROCAT_LARK_TODO_TABLE` / `KUROCAT_LARK_ABSORB` / `FILEDROP_PROFILE` / `FILEDROP_VAULT`。`--profile-shot` 随画像窗口一起删除。
- 踩坑：lark-cli 的 `--json @文件` / `--file` 只认白名单目录（cwd / `/tmp` / `~/Doubao` 等），`~/.filedrop` 不在里面 → JSON 临时文件改放 `/tmp`、被拒时退回内联 JSON；FAQ 正文走 `--content -`（stdin），失败再退回 `/tmp` 文件。
- 自检：登录识别（模型 / high）、待办首次同步 197 条、飞书勾掉反向同步、飞书新增外部待办、换机器认回记录、吸收 8 条候选并收进知识库、FAQ 12 条并生成飞书文档、五个页签截图都跑过；`check-rig.sh` / `check-skins.sh` / `check-eye-closure.sh` / `parse_test` / `./build.sh` 全过。已替换 `~/Applications/KuroCat-FileDrop.app`（上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261210-lark-before.app`）。
- 未做 / 待定：妙搭应用本身没搭（助手无法代建）；妙搭能否直接读写多维表格未确认，规格里给了模式 A / B 两种接入方式；飞书通讯录读不到部门与职务，岗位靠模型推断（面板里可手改，手改后不再被覆盖）；Windows / Linux 未移植（`FDLark` 里已按 `lark-cli.exe` 与 `NSTemporaryDirectory()` 留好位置）。

## 2026-12-10 · 拖到猫头上之后改发卡牌（几个选项就几张牌）

- 豆包（办公模式）：用户要求「拖文件到猫猫头上后，下面弹出的内容改成卡牌效果，比如有 5 个选项则弹出五张卡牌」。
- `FDSlotView` 从「五个 56×72 小格子」改成牌桌 + `FDCardView`：
  - 牌面 96×132：左上序号、右上色点、中间首字、标题（最多两行）、底部小字（类别层 = 实际目录名；推荐的那张换成「→ 首选目标」；客户层 = 「→ 文档类型」）。
  - 规则 / AI 首选的那张：琥珀描边 + 顶部「推荐」角标（原来只是把第一格涂蓝；现在类别层也会按规则 / AI 的类别标推荐）。
  - 扇形摆放（外侧约 2°/张、略低），从猫那边一张张飞下来发牌（每张延迟 50ms，0.42s 缓出）；鼠标悬停抬起 9pt、摆正、放大 1.04；把文件拖到牌上抬起 14pt、琥珀粗边、牌底「松手放这里」。
  - 面板宽高按牌数算（上限 12 张，超过 6 张排两行），放不下翻到猫上面；两级选择、点牌 / 拖到牌上提交、落到猫身上按 AI 方案直接归档的逻辑不变。
- 命令行：`--cards-shot <png> [0|1] [悬停第几张] [拖入第几张] [anim]`（把牌摆出来截图，不碰真实文件）。
- 自检：类别层 5 张、客户层 5 张、悬停、拖入、发牌动画跑完 5 种截图都正常；标签自检 19 项、仓库强制自检 5 项、`./build.sh` 全过。已替换 `~/Applications/KuroCat-FileDrop.app`（build 176，sha256 `4fc76692…fe21bc25`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261210-cards-before.app`）。
- 未做 / 待定：没有在真实窗口里用鼠标实拖 / 实点（环境没有鼠标自动化，只走命令行截图）；牌数上限仍是候选逻辑给的 5 张（客户层取最近 5 个客户目录 + AI 首选置顶）。

## 2026-12-10 · 标签改成写进文件名（跨平台）+ 宫殿「标签」视图 + 标签条确认关闭

- 豆包（办公模式）：用户否决「同步 Finder 标签」——Windows 客户端用不了；要求改成把标签写进文件名；并确认宫殿里按标签浏览的视图继续做、标签条要有确认 / 关闭方式。
- 标签落盘改为文件名尾部标签段 `原名 [#标签一][#标签二].ext`：
  - 文件名是跨平台的那一份（Windows / Linux 打开就能看见）；`~/.filedrop/tags.json` 降级为索引（路径 → 标签 / 词表 / 学到的「词 → 标签」/ 删过不再加回）。
  - 增删标签即改名（`FileManager.moveItem`），重名让位后缀放在标签段前；归档流水 `FDArchiveLog.repath`、收件箱流水 `[[文件名]]` 同步跟过去；写不进去（超长 / 无权限）就只留标签库。
  - 整条路径 > 220 字符不再往文件名塞标签（按顺序放前几个，其余留在标签库）；标签总数 ≤ 8；标签清洗拒绝 `\ / : * ? " < > | [ ] #`，内部空白折叠，长度 ≤ 12。
  - 在资源管理器里手改文件名里的 `[#…]` 段 = 改标签（以名字为准：新增的算人工标签，删掉的从词表计数 -1）；`FDTags` 里 xattr 相关函数整体移除，改名时顺手清掉旧版写下的 Finder 标签。
  - 所有分析与学习入口先剥掉标签段（`FDTags.plainName`），标签词不会自我强化。
- 标签条：右下角新增「完成」按钮；Esc 关闭；点面板外面关闭（0.4 秒宽限，下拉候选算面板内）；提示行改为「改动即时保存 · 蓝 = 系统起的，琥珀 = 你打的 · Esc 或点外面关闭」；标题显示不带标签段的名字，悬停看完整路径；加 / 删标签后文件改名，标签条跟着新路径。
- 宫殿「标签」视图：知识库页页签新增「标签 N」；左栏列标签（带文件数）和「全部文件」，中间按目录分组列该标签下的文件，右侧抽屉是文件详情（标签、文件名、位置、大小、标签更新时间）与「改标签…」「在 Finder 中显示」；标签变化（含改名）自动刷新。
- 噪声过滤：起标签前先抹掉 UUID / 长哈希；拒绝颜色值、带单位的数值（10px / 2Gb）、字母数字交替 ≥ 3 次的随机码（1S3W8）。
- 命令行：`--tag-backfill [n] [--llm]` 默认只预览旧名 → 新名，加 `--apply` 才真改；`--kb-tags-shot <png> [标签]` 截标签视图。
- 自检：标签自检 19 项全过；`--tag-e2e` 在临时目录验证「归档 → 本地标签 → 模型标签 → 标签库 → 文件名标签 → 归档流水」一致；仓库强制自检 5 项与 `./build.sh` 全过。已替换 `~/Applications/KuroCat-FileDrop.app`（build 175，sha256 `14ad4e31…f431b81`；上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261210-findertags.app`）。
- 未做 / 待定：已归档的 16 个旧文件还没标签（`--tag-backfill` 只预览过，没有 `--apply`，因为会改文件名）；`port-1.7.3` 未推送 origin；Windows / Linux 未移植标签层。

## 2026-12-10 · 拖放归档加一层开放标签（系统自动起标签 + 手动增删）

- 豆包（办公模式）：用户要求「继续深挖拖拽文件自动归纳」，标签不受「客户 / 个人 / 广和通 / 学习 / 紧急」等既有框架限制——系统分析文件名与正文自动创建标签，用户也能手动加 / 删，标签词表自行生长。
- 新增 `Sources/FDTags.swift`：
  - 标签库 `~/.filedrop/tags.json`（路径 → 标签 / 词表 / 学到的「词 → 标签」关联）；同时把标签写进文件扩展属性 `com.apple.metadata:_kMDItemUserTags`，Finder 里可见可搜，在 Finder 里手打的标签会被读回并入（当天已改为写进文件名，见上一条）。文件夹归档规则不变，标签是额外一层，不自动建新目录。
  - `FDTagger`：本地候选（型号 → 客户 → 二级文档类型 → 学到的关联 → 正文关键词，≤ 6）→ 模型 `FDLLM.tag`（DeepSeek）挑 / 补 2–5 个、可自创；合并顺序人工 → 模型 → 本地，总数 ≤ 8；被你删过的标签不再自动加回。
  - 标签条 `FDTagPanel`：归档后自动弹出（14 秒无操作淡出，鼠标在内不隐藏）；蓝色 = 系统起的，琥珀色 = 你打的；点 × 删，「＋ 标签」或输入框回车加（逗号分隔可一次加多个），输入框可下拉选已有标签；模型标签晚到时自动补进标签条。
  - 分词：`CFStringTokenizer`（zh_CN）+ 三条兜底（型号整体匹配、中文相邻双字计数 ≥ 3、字母数字混排串），泛词表过滤虚词与跨词碎片。
- 接入：`FileDrop.swift` 的 `FDController`（拖入即起标签任务、归档后才落盘、每次拖拽最多 6 个文件走模型）；`MindPalaceFiling.swift` / `MindPalace.swift`：归位页流水行显示标签、单击记录弹标签条、改判移动时标签跟着走。
- 命令行：`--tag-selftest`（15 项自检）、`--tag-test <文件> [--llm]`（只分析不写盘）、`--tag-e2e <文件> [--shot <png>]`（临时目录里走一遍归档 → 标签 → 标签条）、`--tag-panel-shot <png> <文件>`、`--tags [标签]`、`--tag-backfill [n] [--llm]`（给已归档文件补标签，会写 Finder 标签；当天改为默认只预览，见上一条）。
- 自检：标签自检 15 项全过；`--tag-e2e` 在临时目录验证「归档 → 本地标签 → 模型标签 → 标签库 → Finder 标签 → 归档流水」全链路；仓库强制自检 5 项与 `./build.sh` 全过。已替换 `~/Applications/KuroCat-FileDrop.app`（上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261210-taglayer.app`）。
- 未做 / 待定：~~宫殿内按标签浏览的「标签」视图~~（当天已补，见上一条）；已归档的旧文件默认不带标签，需要时跑 `--tag-backfill`（会写 Finder 标签；当天改为默认只预览）。4 个设计问题（标签存哪 / 与文件夹的关系 / 自动标签怎么生成 / 在哪加标签）用户未答复，按推荐默认实现（标签库 + 同步 Finder 标签；文件夹照旧；本地出候选、模型挑和补；入口 = 归档后标签条 + 归位页点记录 + Finder 手打）。

## 2026-12-09 · 补录卡片记住我输入过的值（都进下拉候选）

- 豆包（办公模式）：用户要求「我已经输入的信息可以变成下拉菜单的选项，不用重复敲字」。
- 新增 `MPInputHistory`（`MPCustomerEdit.swift`）：卡片保存成功后，把这次写的值按字段标签记进 `~/.filedrop/kb-edit-history.json`（最近的在前，每个字段最多 40 条；可用 `FILEDROP_KB_EDIT_HISTORY` 改路径）。
- 下拉候选顺序改为：① 我输入过的 ② 别的客户 / 别的项目同字段已填的值 ③ 内置枚举 ④ 型号卡型号，最多 24 项；`fromOthers` 的长度上限从 40 放宽到 120 字。
- 长文本字段（立项背景 / 产品关键特性 / 关键技术难点 / 其它特殊要求）下面新增「从已输入里选（N）」下拉，选中后追加到文本框。
- 自检：`--kb-edit-selftest all`（6 个客户档案 334 项，含用户当天在 BBPOS 实际写入的 Demeter 项目）、`--kb-edit-audit` 0 处不一致、仓库强制自检 5 项与 `./build.sh` 全过。

## 2026-12-09 · 客户信息补录卡片改成「客户 → 客户项目（并行）→ 广和通产品型号」

- 豆包（办公模式）：用户给出结构「客户 ⇒ 客户项目 A — 广和通产品型号 A；客户项目 B — 型号 B（或 A 或 C）」，要求两个节点清晰、不同项目的信息并行不相混。
- `MPCustomer.swift`：schema 拆成客户层（客户信息 15 + 档案信息 3）与项目层（客户项目机会 9 / 项目选型·目标产品 10 / 项目计划与交付 3，新增「广和通产品型号」多值）；新增 `MPProject`（规范小节 / 台账行 / 旧结构三种来源，同型号的台账行并成一个项目、可拆出）、`MPModelCatalog`、`MPCustomer.projectValue`（项目层只认该项目自己的小节 → 台账对应列 → 行内认出的型号，不做客户层回退）；没有台账行时保留旧结构的单个项目，新建项目不会让原来的项目消失。
- `MPCustomerEdit.swift`：卡片 720 宽，顶部一行结构一览；上半客户层，下半「客户项目（并行）」页签 + 项目框（项目名称可改、广和通产品型号多值标签、并入的台账行可拆出）；写回按 `MPEditScope`（customer / legacy / project）隔离，项目层写进自己的「## 项目 · 名称」小节并同步台账；改名先执行，同一批字段按新名字定位。
- `MindPalace.swift`：抽屉新增「客户项目（并行）」chip（选中项目、＋ 新建项目）与选中项目的字段；`MPHorizon.swift` 新增 `.subhead` 列表项。
- 自检：`--kb-edit-selftest all` 6 个客户档案 312 项全部严格读回（含改名 / 新建项目 / 拆分）；`--kb-edit-audit` 读写不一致 0 处；仓库强制自检 5 项与 `./build.sh` 全过。

## 2026-12-09 · AIC 确认为独立产品线

- 豆包（办公模式）：用户确认「AIC 是单独的产品线」。此前条目里「AIC 归口未定，库内 AIC 按原样显示」的说法以本条为准。
- 归一规则本来就是按独立产品线处理的（`MPCustomerLine.normalize` 的 `case "AIC": return "AIC"`，展示顺序 MCS / MTC / MBB / AIC / 通用），本次补齐界面与文案：`MPHorizon.swift` 给 AIC 单独的配色（蓝 `#5AA9FF`，原先与「其它」同为紫色）；检索页图例从 MCS / MTC / MBB 加上 AIC；知识库页的空状态提示与总览卡片文案改为「MCS / MTC / MBB / AIC 归口」；`MPCustomer.swift` 注释与 `product-lines.json` 覆盖示例去掉「AIC 归 MCS」的写法。
- 库内目前没有 AIC 客户档案（6 个客户为 MCS 3 个、MTC 3 个），左栏的 AIC 分组要等有 `product_line: AIC` 的客户档案才会出现；`01_产品线/AIC_AI算力模组/` 下已有 AIC 的 MOC 页。
- 已通过 `check-rig.sh`、`check-skins.sh`、`check-eye-closure.sh`、`parse_test`、`update_verify_test` 与 `./build.sh`；已替换 `~/Applications/KuroCat-FileDrop.app`（上一版备份 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261209-b6.app`）。

---

## 2026-12-09 · 客户信息补录卡片（点「未收集」弹出卡片，保存后写回客户档案）

- 豆包（办公模式）：用户反馈「客户项目信息没补充时点进去只弹一个待办、没法更新」。新增补录入口——右侧抽屉顶部「完善客户信息 · 还有 N 项未收集」按钮；抽屉里每个未收集字段（琥珀虚线框 + 右侧「+ 补充」）和已收集字段（悬停显示「编辑」）都可点击，弹出补录卡片（660 宽，以 sheet 挂在宫殿窗口上，深色）。卡片默认只列未收集项，右上角勾选可显示并修改已收集项。
- 新增 `Sources/MPCustomerEdit.swift`：字段元数据 `MPCustomer.editMeta`（4 组 39 项的写回行标签、内置候选、占位符）、下拉候选 `MPCustomerOptions`（别的客户档案同字段已填过的值按出现次数排序 + 少量内置枚举 + 型号卡型号，最多 16 项）、写回 `MPCustomerWriter`、卡片 `MPCustomerEditCard`、自检 `MPCustomerEditSelfTest`。
- 写回落点与抽屉的读取规则一一对应（`MPCustomerWriter.resolve` 对 `MPDoc.value`）：frontmatter 有该键改 frontmatter；两列表里首列含键名的行改第二列；三列及以上的项目 / 任务表只认首列与键名完全相等（否则会把「SQ806-W 二供 PCB 导入」这类项目名行误当成「二供」字段改掉）；「- **键名**：值」列表项改冒号后的值；都没有就在分组主表加一行，没有合适的表就在「相关」「变更记录」之前新建 `## <分组>` + 两列表。留空不写、未改动不写；写前备份到 `~/Library/Application Support/KuroCat/backup/notes/`；写后更新 frontmatter `updated` / `updated_by: KuroCat（客户信息补录）`、在「变更记录」追加一行，并 toast + 重读知识库。
- 顺带修掉的读取问题：`MPDoc.tableValue` 原先大小写敏感、对三列表也按「包含」匹配，导致 BBPOS 的「ROM 版本线」读不到、Breville 的「竞品」读成任务表里的「二供 PCB 导入计划拉通」；「终端产品形态」的键去掉过于宽泛的「产品形态」（原先会命中「行业 / 产品形态」行）。新增 `MPDoc.labelValue`，让「- **键名**：值」列表项也能被读回。
- 自检命令：`--kb-edit-selftest [all]`（把客户档案拷到临时目录写回、再按抽屉规则严格读回，6 个档案 234 项全过）、`--kb-edit-audit`（只列每个字段会落到哪一行、不改文件，0 处读写不一致）、`--kb-edit-candidates <客户名>`（列出各字段下拉候选）、`--kb-edit-shot <客户名> <path> [字段标签]`（卡片截图）。
- 已通过 `check-rig.sh`、`check-skins.sh`、`check-eye-closure.sh`、`parse_test`、`update_verify_test` 与 `./build.sh`；卡片（默认 / 带焦点高亮）、抽屉入口按钮与「未收集 + 补充」样式、sheet 挂载均已截图或打印验证。已替换 `~/Applications/KuroCat-FileDrop.app`；上一版备份在 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261209-b5.app`。

---

## 2026-12-09 · 知识库页按 Event Horizon 风格原生重画（方案 A）

- 豆包（办公模式）：按用户拍板的方案 A（不嵌 WKWebView）把「思维宫殿 → 知识库」页原生重画成 Event Horizon 风格。顶栏四个模式改成下划线文字页签；知识库页 = 页签栏（客户 / 目录 × 总览 / 知识图谱 / 待办 / 时间线）→ 左栏 212px（按 MCS / MTC / MBB 分组的客户行，或 14 个顶层目录）→ 中间（图谱区 / 列表区 / 宇宙视图）→ 右侧 348px 抽屉（客户：待办琥珀框、风险与雷区红框、已收集信息各分组、需求分桶、沟通记录、相关笔记；笔记：出链 / 入链 / 所属客户 / 正文；未选中：知识库概览）→ 底栏状态条 26px。窗口 1320×820（最小 980×620）。
- 新增 `Sources/MPHorizon.swift`（主题 token `EHT`、绘制辅助、自绘列表 `MPListView`、Toast、宇宙视图 `MPUniverseView`）与 `Sources/MPHorizonGraph.swift`（`MPHorizonGraphView`：卡片节点、1 跳青 / 2 跳琥珀、客户项目虚线、网格、搜索 / 类型 / 目录变暗、聚合凸包、小地图、聚焦动画、枢纽脉冲环、卡片避让）。旧 `MPGraphView` 原样保留，检索页仍在用。
- 客户信息由原左侧浮层改为右侧抽屉；顶栏「客户项目」按钮与 `toggleCustomerPanel` 等旧面板方法一并删除。调试命令 `--customer-shot` 换成 `--kb-view <graph|overview|todos|timeline|universe> <path> [none|cust|folder] [客户名|off]`。
- 自检中发现并修掉的问题：行星环与吸积盘绕错中心（`AffineTransform` 的 rotate / translate 是后乘，顺序要反过来写，已收进 `EHDraw.rotated`）；图谱与宇宙视图的绘制没有裁到画布，卡片会压到左栏和页签栏；聚焦客户时卡片互相遮挡（加了按优先级的占位避让）；顶栏双链数与图谱口径不一致（改为只数已解析的双链）。
- 过程中的事故与恢复：补丁脚本最后一块的起始标记在文件里出现两次，第一次执行时把 `MindPalace.swift` 里 `MPGraphView` 后半段与整个 `MindPalace` 控制器类误删（编译失败）。已用本次会话运行轨迹里的文件快照 + `filedrop/pkg2/macos/Sources/MindPalace.swift` 副本逐行还原（2521 行，语法检查通过），并把脚本改成唯一锚点 + 起始标记唯一性断言后重新应用。已安装的 app 在事故期间未受影响。
- 已通过 `check-rig.sh`、`check-skins.sh`、`check-eye-closure.sh`、`parse_test`、`update_verify_test` 与 `./build.sh`；六张自检截图（知识图谱 / 聚焦 BBPOS / 总览 / 待办 / 时间线 / 宇宙视图）正常，检索 / 归位 / 导师三页回归正常。已替换 `~/Applications/KuroCat-FileDrop.app`（二进制哈希与新构建一致）；上一版备份在 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261209-b3.app`。
- 用户已确认（2026-12-09）：客户详情放右侧抽屉；SOC 归 MCS（库内默认即如此，可用 `~/.filedrop/product-lines.json` 覆盖）。AIC 归口未定，库内 AIC 按原样显示。

---

## 2026-12-09 · 知识库页自动刷新（修复「点进知识库还是旧版」）

- 豆包（办公模式）：进入知识库页时立刻重画图谱；库里有新增 / 改动的笔记时后台重读（笔记索引 + 客户归集 + 布局），图谱与打开着的客户面板一起刷新；停在知识库页每 4 秒比一次库内容指纹，离开该页或关窗即停计时器。
- 默认缩放（≥ 0.50）就画客户枢纽外圈与项目虚线，枢纽节点不再受「连接数 < 4 不画」限制，一进页面就能看到客户项目分组。
- 已重新构建并替换 `~/Applications/KuroCat-FileDrop.app`；上一版备份在 `~/Library/Application Support/KuroCat/backup/KuroCat-FileDrop-20261209-b2.app`。

---

## 一、不可违背的产品铁律（修改 / 回退前必查红线）

> 以下条目均为用户明确确认过的核心体验规范。**任何后续重构或 `revert` 操作都绝不允许破坏或顺手回退以下任何一条！**

1. **【红线 · 视觉】被拎起时的前臂必须和坐着时的前臂保持完全一致的外观与配色**
   - 拖拽拎起状态下的前臂（`drawDragLimb` 非背侧前臂）必须严格复刻坐姿（`drawIdleFrontLeg`）的绘制顺序与材质逻辑：
     1. 肩部从透明平滑渐隐（`0.04 → 0.32`）过渡到 `palette.legs`（或胸毛底色规则一致）；
     2. 完整映射叠加皮肤自定义 `leftArm` / `rightArm` 区域与花纹（如三色柯基 `mori-corgi-sanse` 的黑段/白爪袖）；
     3. 再绘制 `palette.paws` 爪套与爪缝线条。
   - **三端（macOS / Windows / Linux）及网页工坊必须保持一致**，绝不允许出现“坐着白转黑转白、拎起来变成黑转棕”之类的割裂。
   - **回退拖拽姿态时，绝不允许把前臂配色统一修复一起回退丢掉！**

2. **【红线 · 交互】拖拽拎起姿态与交互规范**
   - **默认姿态**：保持经典**正面拎起长猫**样式（`v1.5.2` 形态，携带键盘与鼠标/数位板），不要擅自改成 3/4 侧身拱背或出现双下巴、后颈峰遮挡耳朵。
   - **原位跟手拖拽**：按住哪儿就从哪儿原位拖动窗口，**不要**每次拖拽都强制把小猫窗口跳/滑到后颈对齐光标。
   - **听歌保留耳机**：听歌触发 2.5D 耳机与飘动音符时，拖拽期间必须继续绘制 `drawMusicHeadphones`（锚定至 `headCenter` 随摆动自然贴合），不可消失。

3. **【红线 · 性能】喷枪（Airbrush）等笔刷渲染性能不可回退**
   - 喷枪笔画会沿路径密集盖章（`stepDist = max(1.4, radius * 0.34)`），严禁每帧逐点实时计算径向渐变或每帧缓存全未命中：
     - macOS：必须使用按颜色缓存的 64×64 预烘焙 `CGImage` 印章；
     - Linux：必须使用按颜色缓存的 64×64 `cairo_surface_t*` 印章；
     - Windows：使用缓存的 64×64 PARGB 印章 + `InterpolationModeBilinear`（禁止软光栅 `HighQualityBilinear`）。

4. **【红线 · 跨端一致性】四端坐标源与发版顺序**
   - `shared/rig.json` 是头部与身体坐标换算参数的唯一来源；改参数必须先改 `shared/rig.json` → 跑 `python3 scripts/gen-rig.py` → 跑 `bash scripts/check-rig.sh`。
   - 任何核心修复与交互改动必须同步覆盖 **macOS (`Sources/`)、Windows (`windows/src/`)、Linux (`linux/src/`)** 三端；修改版本号必须同步更新 6 处：`Resources/Info.plist`、`Sources/AppDelegate.swift`、`windows/resource.rc`、`windows/app.manifest`、`windows/src/main.cpp`、`linux/src/main.cpp`。
   - 若皮肤格式或上限升级（如 `formatVersion 2`、`minAppVersion`），必须**先发布桌宠新版本，再上线皮肤工坊**。

5. **【红线 · 安全】自动更新必须校验后才能安装**
   - 唯一可信来源是 GitHub Release（`chanke17/KuroCat`）：`/repos/chanke17/KuroCat/releases/latest` 为每个资源返回 `"digest": "sha256:<hex>"`。
   - 安装包可从 GitHub 或 WorkBuddy 镜像下载，但**只有 SHA-256 与 GitHub 公布的 digest 一致时才允许安装**；下载地址由常量 + 校验过的版本号拼出，**绝不使用 JSON 里返回的 URL**。
   - GitHub 不可达时，镜像 `version.json` 只能「提示有新版」，点击更新只打开下载页，**绝不安装未校验的文件**。
   - macOS 额外校验解压出的 `KuroCat.app` 代码签名（正式签名版需与当前 App 的 designated requirement 一致）；**禁止再用 `osascript … with administrator privileges` 提权替换**，目录不可写时改为打开下载页。
   - 共享实现：`shared/UpdateVerify.hpp`（Windows / Linux），测试：`tests/update-verify/update_verify_test.cpp`。

6. **【红线 · 提交前校验】**
   - macOS 本地/CI 提交前必须通过：`bash scripts/check-rig.sh`、`bash scripts/check-skins.sh`、`bash scripts/check-eye-closure.sh`、`tests/skin-format/parse_test.cpp`、`tests/update-verify/update_verify_test.cpp`、`./build.sh`（需要 `cmake`）；改动耳机/音乐检测时另需 `scripts/gen-music-players.py --check` 与 `tests/music-players/music_players_test.cpp`。
   - 皮肤工坊提交前必须通过：`node scripts/validate-community.mjs`。

---

## 二、明确待修 Bug 与待办进度（Backlog）

| 优先级 | 状态 | 问题描述与明确要求 | 涉及端 | 备注 |
|---|---|---|---|---|
| **P2** | 🟡 macOS 已做，Windows / Linux 未移植 | **拖放归档的开放标签层**：拖入文件后系统分析文件名与正文自动起标签（本地候选 + 模型挑补，可自创，不受「客户 / 个人 / 广和通」等既有框架限制），归档后弹标签条供手动增删；标签写进文件名尾部 `原名 [#标签一][#标签二].ext`（跨平台，Windows / Linux 打开就能看见；在资源管理器里改名字里的 `[#…]` 段等于改标签），`~/.filedrop/tags.json` 只做索引；归位页流水行显示标签、单击记录可改；删过的标签不再自动加回；宫殿「标签」视图按标签浏览所有文件。 | macOS / Windows / Linux | macOS：`Sources/FDTags.swift`（豆包（办公模式）· 2026-12-10）；规格见 `../交互规范.md` §2.5；Windows 移植时沿用同一套文件名标签段、`tags.json` 结构与合并顺序 |
| **P2** | 🟡 macOS 入口已取消（改为飞书登录识别），Windows / Linux 未移植 | **个人画像入口**：~~首次启动弹一次画像面板~~（2026-12-10 起取消，见下一行「与飞书结合」）；保存后写 `~/.filedrop/profile.json` 与知识库笔记 `<vault>/95_管理/用户画像/笔记-用户画像.md`，并把「个人风格」块拼进检索问答提示词。部门为可搜索下拉 + 可手打，候选表在 `~/.filedrop/org.json`（飞书通讯录权限读不到部门名称，层级未核实）。 | macOS / Windows / Linux | macOS：`Sources/FDProfile.swift`（豆包（办公模式）· 2026-12-09）；规格见 `../交互规范.md` §5.6；**2026-12-10 起不再有独立画像入口**：画像由「飞书登录 → 识别岗位」生成并写同一份 `profile.json` 与画像笔记，手改在飞书面板里做，手改过的字段不再被识别覆盖 |
| **P2** | 🟡 macOS 已做，Windows / Linux 未移植 | **与飞书深度结合（三个方向）**：① 飞书登录 → 识别岗位并给建议（不再有画像入口）；② 待办与「KuroCat 待办」多维表格双向同步（工作记录、便于转办、多端同步）；③ 主动吸收飞书群消息补充本地知识库，每周反哺一期 FAQ 到飞书云文档。 | macOS / Windows / Linux | macOS：`Sources/FDLark*.swift`（豆包（办公模式）· 2026-12-10）；状态在 `~/.filedrop/lark.json`；Windows 移植时沿用同一套本地ID算法、多维表格字段名与状态结构；原第 ④ 项 MAOWCHAT 匿名聊天室已于 2026-12-11 去掉（豆包（办公模式））；**2026-12-14 起 ② 的待办页多了「看板」子页与智能体流程**（状态 / 指派 / 运行记录 / 收件箱，探测本机 agent CLI、可选真执行，豆包（办公模式）· 2026-12-14，见上方同日条目） |
| **P2** | 🟡 macOS 已做，Windows / Linux 未移植 | **知识库按客户项目归纳 + 左侧客户信息面板**：思维宫殿「知识库」页以客户档案页（`04_客户项目/客户-*.md`）为枢纽，把双链互指、枢纽 `related`、frontmatter `customer`、标题或路径含客户名/别名的笔记归为「强相关」，正文提及的归为「提及」；力学布局加入客户项目边（强 1.8 / 提及 0.45），不与主网络相连的分量（孤岛、小对子、独立客户项目簇）统一摆到外圈（布局缓存版本 4）；点客户枢纽节点或顶栏「客户项目」按钮后，左侧面板按 MCS / MTC / MBB 归口罗列该客户已收集的信息（范围对齐广和通《客户项目导入需求评估表》），待办（橙）与风险（红）高亮置顶，未收集项标「未收集」。 | macOS / Windows / Linux | macOS：`Sources/MPCustomer.swift`（豆包（办公模式）· 2026-12-09）；规格见 `../交互规范.md` §5.7；库内 SOC 按 MCS 归口为自行判定，可用 `~/.filedrop/product-lines.json` 覆盖；**2026-12-09 起客户信息改由知识库页右侧抽屉承载**（顶栏「客户项目」按钮与左侧浮层已删除，见上方「知识库页按 Event Horizon 风格原生重画」）；**未收集项可在抽屉里点击补录并写回客户档案**（见上方「客户信息补录卡片」） |
| **P0** | 🟢 已纳入 v1.7.2 | **Linux/Wayland 全屏检测崩溃（#111）**：`isOtherWindowFullscreen()` 两次 `XGetWindowProperty` 调用加上 `gdk_x11_display_error_trap_push/pop` 并释放失败时的属性缓存，避免 XWayland 瞬态窗口触发 `BadWindow` SIGTRAP。 | Linux | 待原环境复测 |
| **P1** | 🟢 已纳入 v1.7.2 | **Wayland 桌面光标冻结与 Windows 布局重键（#110 / #112）**：Linux `XQueryPointer` 无子窗口（`child == 0`）时仍采纳变化的根坐标；Windows `pollAsyncFallback` 按前台线程 `HKL` 解析主键区 VK，避免 Colemak 等自定义布局出现重复键与持键提前释放。 | Linux / Windows | 已添加键盘回归，待原环境复测 |
| **P1** | 🟢 已纳入 v1.7.2（待实机复测） | **跨不同 DPI 外接显示器拖拽时窗口弹回原屏（#94 / #97）**：Windows 拖拽跨越不同 DPI 显示器时，`WM_DPICHANGED` 不再调用 `applyWindowScaleAndPosition` 读取尚未保存的旧 `settings.posX/posY`；仅在 `obsCaptureMode == 2`（原生边框绿幕窗口）下按当前画布位置重算外框。 | Windows | PR [#104](https://github.com/chanke17/KuroCat/pull/104) |
| **P2** | 🟡 已纳入 v1.7.2（待实机验证） | **密码框闭眼**：系统识别出密码框获得焦点时闭眼，并暂停按键动画、键帽提示、按键音效与今日击键/KPM 统计。 | macOS / Windows / Linux | PR [#107](https://github.com/chanke17/KuroCat/pull/107)；使用 Secure Event Input / 辅助功能、UI Automation 或 AT-SPI 焦点元数据（Linux 增加取消令牌与旧版注册签名回退）。 |
| **P1** | 🟢 已纳入 v1.7.2（Windows / Linux 待实机验证） | **打开 GarageBand / Logic 即戴耳机；v1.7.1 起浏览器播放不再戴耳机**：根因是「输出流已打开」≠「正在播放」（DAW 空闲也常开音频引擎），v1.7.1 又用白名单把浏览器排除。现三端统一改为以系统「正在播放」为主信号：macOS 读取 Now Playing（内置 `third_party/mediaremote-adapter`，补充子进程生命周期管理）、Windows 读取 SMTC 并要求会话峰值 > 0、Linux 接受任意 MPRIS `Playing` 播放器；白名单（含汽水音乐 `com.soda.music`）降为兜底并收敛到 `shared/music-players.json` 单一来源。 | macOS / Windows / Linux | PR [#95](https://github.com/chanke17/KuroCat/pull/95) + PR [#106](https://github.com/chanke17/KuroCat/pull/106)；设计见 [music-detection-design.md](music-detection-design.md)；后续：DAW 前台时的「作曲」状态（新功能，未开始） |
| **P2** | ✅ **已完成** | **README 与官网赞赏入口**：三语 README 加入赞赏码，官网中英文导航复用赞赏弹窗，图片宽度 260px。 | 文档 / 官网 | 使用作者提供的微信赞赏码 |
| **P2** | 🗑️ 已于 v1.7.3 移除 | **拖到屏幕外沿扒住边缘只露眼睛**：原 PR #103 已因 v1.7.2 线上贴边卡死与 Windows 闪退反馈在 v1.7.3 全端移除（仅保留其 `windows/build.bat` MinGW 编译修复，并在三端新增 v1.7.2 越界坐标一次性复位）。 | macOS / Windows / Linux | 原 PR [#103](https://github.com/chanke17/KuroCat/pull/103)，跟踪问题 [#115](https://github.com/chanke17/KuroCat/issues/115) |
| **P1** | 🟢 已纳入 v1.7.0（待 Windows 实机复测） | **Windows 单次按键重复键帽（#75）**：按设备和来源隔离持键，关联跨源手势，释放后 Async 防重触发，清理拔除设备。 | Windows | PR [#88](https://github.com/chanke17/KuroCat/pull/88)；macOS C++17 回归、项目检查及构建、MinGW 编译通过；Windows 11 26H2 实机验证待完成 |
| **P0** | ✅ **已发布（v1.7.0）** | **macOS 使用键盘改键工具（如 Karabiner-Elements）时运行 1–2 小时后卡死**：部分键盘被独占导致 `IOHIDManagerOpen` 报错，`tryStartHID()` 每 1.5 秒新建管理器并泄漏内核 HID 连接。现复用同一个管理器，仅权限被拒视为失败。 | macOS | PR [#87](https://github.com/chanke17/KuroCat/pull/87)；Windows / Linux 无同类问题 |
| **P1** | 🟡 已纳入 v1.7.0（待 Windows 原环境复测） | **B站直播姬能选窗口但捕获空白**：Windows 绿幕改为全新普通 HWND（APPWINDOW、固定标题栏/边框），进入/退出重建并重绑输入、会话通知和定时器；客户区独立定尺，使用不透明绿幕 DIB + WM_PAINT/WM_PRINT，禁用穿透、全屏自动隐藏与 1px 移屏。 | Windows | 已通过 MinGW 交叉编译与指定源码自检；尚未在直播姬 / OBS / 抖音实机验收 |
| **P0** | ✅ **已发布（v1.6.0）** | **被拎起的手臂与坐下的手臂状态/颜色不一致（回归）**：已在 macOS / Windows / Linux 三端 `drawDragLimb` 恢复与坐姿 `drawIdleFrontLeg` 完全一致的肩部透明渐隐（`0.04→0.32`）+ `legs` + `leftArm`/`rightArm` 自定义花纹 + `paws` 爪套（`0.74→0.85`）；同时按用户要求取消了强制把窗口滑到后颈对齐光标的行为，恢复原位跟手拖拽。 | macOS / Windows / Linux | 已通过测试并渲染三色柯基坐姿 vs 拎起对比图验证 |
| **P1** | 🟡 跟进中 | **社区旧版头壳（`skull`）皮肤原文件迁移**：社区皮肤 `Dora`、`手绘侏儒兔` 仍使用 `skull` 部位（工坊打开会弹一键迁移提示，原文件暂未改，待与作者沟通）。 | KuroCat-Workshop | 见 `KuroCat-皮肤工坊修复交接.md` |
| **P1** | 🟡 长期规划 | **网页专属造型同步到桌宠端**：社区皮肤「大喵」「奶咪」使用的造型目前仅网页工坊支持，导入桌宠会退化为普通小猫（工坊已加 ⚠ 提示）。 | 三端渲染器 | 后续版本按需补齐 |
| **P0** | ✅ **已纳入 v1.6.2** | **自动更新无完整性校验**：三端此前从 `kurocat-download.app.workbuddy.host` 下载 `version.json` 与安装包，没有任何签名/哈希校验，下载地址也来自 JSON；macOS 还可通过 `osascript … with administrator privileges` 提权。镜像被攻破即可向所有点「立即更新」的用户推送任意程序（并继承输入监控权限）。现改为以 GitHub Release 的 SHA-256 为准校验后再安装，见红线第 5 条。 | macOS / Windows / Linux | 已合并至 `main`（[#64](https://github.com/chanke17/KuroCat/pull/64)） |
| **P1** | ✅ **已纳入 v1.6.2** | **完整多语言 + 俄语**：英文界面此前仍有大量中文（macOS 全部更新弹窗、`showInfoAlert`「好」、Linux GTK 对话框、换装间、皮肤导入/删除提示等）。现三端所有界面文案改为 简体中文 / English / Русский 三语，设置里可选；皮肤解析错误、Linux 安装脚本、`.desktop`、macOS 权限说明也已本地化。README 默认改为英文（`README.zh-CN.md`、`README.ru.md`），皮肤格式文档新增英文/俄文版。 | macOS / Windows / Linux / 文档 | 已合并至 `main`（[#65](https://github.com/chanke17/KuroCat/pull/65) / [#68](https://github.com/chanke17/KuroCat/pull/68)） |
| **P1** | ✅ **已纳入 v1.6.2** | **混合分辨率双屏切换焦点时桌宠消失**。全屏判断改为按前台窗口实际所在的屏幕比较。 | macOS | [#51](https://github.com/chanke17/KuroCat/issues/51) / [#53](https://github.com/chanke17/KuroCat/pull/53) |
| **P1** | 🟡 已发布签名政策，申请 SignPath Foundation 中 | **Windows 发布物签名与安全产品拦截**。CI 已接入 SignPath；[代码签名政策](CODE_SIGNING_POLICY.md) 已上线（README 三语与官网页脚均有链接），待 SignPath Foundation 审核通过后配置 `SIGNPATH_*` 凭据。之后每次发版的 Release 说明也需带上「Code signing policy」链接。Defender 隔离待 Microsoft 分析。 | Windows | [#41](https://github.com/chanke17/KuroCat/issues/41) / [#25](https://github.com/chanke17/KuroCat/issues/25) |
| **P1** | 🟡 已补恢复逻辑，待原环境复测 | **云桌面按键与自启 UAC**。登录自启使用普通权限，补齐虚拟 Delete 键映射，普通键只走回退通道时重新注册原始输入和键盘钩子。 | Windows | [#57](https://github.com/chanke17/KuroCat/issues/57) / [#67](https://github.com/chanke17/KuroCat/pull/67)，纳入 v1.6.2 |
| **P1** | 🟡 已调整检测，待原环境复测 | **实际全屏后桌宠仍然显示**。检查覆盖所在屏幕的可见窗口，包括高于普通层级的全屏窗口。 | macOS | [#59](https://github.com/chanke17/KuroCat/issues/59)，纳入 v1.6.2 |
| **P1** | ✅ **已发布（v1.7.0）** | **Linux X11 高 DPI 下视线与抚摸区域偏移**。XInput2 光标使用根窗口像素，比较前将 GTK 窗口几何换算到同一坐标系。 | Linux | PR [#74](https://github.com/chanke17/KuroCat/pull/74)；GTK 回退与 Wayland 坐标路径沿用现有逻辑 |
| **P1** | 🟡 已加鼠标位置回退，待原环境复测 | **Wayland 原生窗口中的光标无法驱动视线跟随**。XWayland 坐标停更时以现有 evdev 鼠标位移估算，收到实际坐标后重新对齐。 | Linux | [#39](https://github.com/chanke17/KuroCat/issues/39) / [#67](https://github.com/chanke17/KuroCat/pull/67)，纳入 v1.6.2 |
| **P2** | ✅ **已纳入 v1.6.2** | **无键鼠输入时听歌动画掉帧**。Windows 和 Linux 播放音乐时至少按约 30 FPS 调度，macOS 已随 v1.6.1 修复。 | Windows / Linux | [#52](https://github.com/chanke17/KuroCat/issues/52) / [#67](https://github.com/chanke17/KuroCat/pull/67) |
| **P2** | ✅ **已纳入 v1.6.2** | **身体倾斜时缓存花纹方向不一致**。Linux 缓存中立姿态下的花纹，绘制时套用身体变换，与 macOS 和 Windows 的动态花纹行为一致。 | Linux | [#56](https://github.com/chanke17/KuroCat/issues/56) / [#67](https://github.com/chanke17/KuroCat/pull/67) |
| **P2** | ⚪ 按设计保留 | **耳机杯位置与猫耳不匹配**：耳机位置为整体美观有意调整，不严格扣在猫耳上，不修复（issue 已关闭）。 | 三端渲染器 | [#60](https://github.com/chanke17/KuroCat/issues/60) |
| **P2** | ✅ **已纳入 v1.6.2** | **经典小黑猫手柄模式**：长尾绕三圈悬住面朝小猫的手柄，单键和双键实时抬爪并显示气泡。支持 Xbox、PlayStation、Nintendo Switch 首次选择和设置切换。 | macOS / Windows / Linux | [手柄设计](gamepad-mode-design.md) |
| **P2** | ✅ **已纳入 v1.6.2** | **始终保持狩猎姿态**：设置开启后保持捕猎圆眼和低伏姿势，暂停自动睡眠和摇鼠眩晕。 | macOS / Windows / Linux | [#70](https://github.com/chanke17/KuroCat/pull/70) |
| **P2** | ✅ **已纳入 v1.6.2** | **按键气泡随系统键盘布局**：气泡显示当前布局的基础字符，猫爪和键盘动画仍依据实体键位。 | macOS / Windows / Linux | [#71](https://github.com/chanke17/KuroCat/pull/71) |
| **P2** | 🟢 已纳入 v1.7.2 | **按键气泡和键帽的字形回退**：Shift 等符号和鼠标键的中文标签缺字时，使用系统已安装的其他字体绘制。手柄按键气泡和编辑模式的缩放提示同样回退。 | Linux | PR [#108](https://github.com/chanke17/KuroCat/pull/108)；通过 PangoCairo 回退字体并缓存排版 |
| **P2** | 🟢 已建机制 | **官网桌宠与工坊 `renderer.js` / `spec.js` 保持单源同步**：通过 `scripts/sync-web-renderer.sh` 与 `scripts/sync-web-spec.sh` 由 `check-rig.sh` 自动卡点。 | 官网 / 工坊 | CI 已强制校验 |
| **P1** | ✅ **已发布（v1.6.3）** | **渐变手臂/前腿抬手抓鼠标时出现明显水平分割线**：三端 `drawLimb` 此前会在自定义 `partGradients` 或 `paws != legs` 的手臂上直接叠加 `steps * 0.72` 硬边缘爪套（`colorpoint` 下 `drawLimb` 亦未优先使用 `partGradients`，且 Windows 渐变终点落在 `1.0` 而非 `0.78`）。现已在 macOS / Windows / Linux 统一改为平滑过渡爪套（`0.70 → 0.86` 透明渐显，与 `drawDragLimb` 一致），当 `paws == partGradients.to` 时跳过叠加，坐姿与抬手完全一致。 | macOS / Windows / Linux | 已通过 `dongfeng` 与 `curve-regions-demo` 坐姿/抬手渲染对比及全部回归校验 |
| **P1** | ✅ **已发布（v1.6.3）** | **手柄模式扩展到全部普通皮肤**：按渲染风格判定，支持呆猫、狸花猫和导入皮肤。手柄尾巴沿尾根至尾尖复用渐变、色块、尾尖色、花纹和 v2 尾巴贴图。小豆泥和大比格保持各自的键鼠姿态，连接手柄时隐藏键位提示。 | macOS / Windows / Linux | [手柄设计](gamepad-mode-design.md) |
| **P1** | ✅ **已发布（v1.6.3）** | **Windows 手柄布局提示被遮挡、空闲设备抢占输入**：首次布局提示置顶且初次展示不抢焦点。按实际输入在各 XInput 槽位与 Raw Input HID 之间切换，支持旧版 XInput DLL 和带尾部填充的 HID 报告。 | Windows | 待实体手柄复测 |
| **P1** | ✅ **已发布（v1.6.3）** | **比格瞳（`beagle`）多姿态对齐源 PSD 修正**：修正皮肤工坊、官网与三端桌宠的左右耳及睡姿耳/眼眶反转问题；常态头放大并拉宽眼距、左爪收于左耳后方消除截断感；睡姿补齐露出的白色后脚；拎起态头部保持不动、补齐双后脚且四肢/尾巴/耳朵围绕根部定点摆动，去除误画汗滴；生气态按 PSD 交替显示一点汗与两点汗。 | 皮肤工坊 / 官网 / macOS / Windows / Linux | 已更新图集、预览图与全部回归校验 |
| **P1** | ✅ **已发布（v1.6.3）** | **手柄尾巴外弧被右脸颊和右肩键截断**：尾根仍从臀后伸出，前后层在外弧悬空处共用同一条曲线，跨过脸颊和肩键的部分连同第一圈绘制在前景。 | macOS / Windows / Linux | [手柄设计](gamepad-mode-design.md) |
| **P2** | ✅ **已完成** | **收录社区鸿蒙 PC 移植版**：README（英 / 中 / 俄）「生态与工具」表格新增 [kurocatforharmonyos](https://github.com/544138272/kurocatforharmonyos) 入口，注明未上架官方市场、通过 DevEco Studio 安装及 Dock 图标限制。 | 文档 | [#66](https://github.com/chanke17/KuroCat/issues/66) |
| **P2** | ✅ **已发布（v1.7.0）** | **换肤过渡动画**：切换皮肤时新猫从左侧滑入、两猫顶头、旧猫从右侧滑出淡出（约 2 秒），设置可关闭（默认开启）。小豆泥、大比格及手柄姿态保持即时切换。时长与位移曲线由 `shared/SkinSwap.hpp` 统一供 Windows / Linux 使用，与 macOS 一致。 | macOS / Windows / Linux | [#76](https://github.com/chanke17/KuroCat/pull/76) |
| **P2** | ✅ **已发布（v1.7.0）** | **触控板模式（macOS）**：指针设备是触控板（MacBook 内置触控板或外接 Magic Trackpad）且没有独立鼠标时，桌上的小鼠标换成一块 Magic Trackpad 式的整面玻璃触控板，键盘不变；左爪跟随指针在玻璃上的位置，拎起时随键盘一起带走，点击和滚动不改变触控板外观。数位板连接时数位板优先。「设置 → 互动 → 触控板」可选自动检测、始终显示触控板或始终显示鼠标。 | macOS | PR [#86](https://github.com/chanke17/KuroCat/pull/86)，[触控板设计](trackpad-mode-design.md) |
| **P2** | ✅ **已发布（v1.7.0）** | **机械键盘立体键帽、机械轴音效与小猫呼噜声（白噪音）**：三端键盘改用 3D 机械键帽外观，内置实时合成红/茶/青轴敲击声与小猫呼噜声（默认「摸头与睡觉」触发，可选「常驻白噪音」，进入生气或眩晕时停止）。 | macOS / Windows / Linux | 代码实时合成（零额外音频依赖 / 资源体积） |
| **P2** | 🟢 已纳入 v1.7.2 | **Windows 设置窗口控件视觉统一**：开关、下拉框、滑块与文字标签统一为与窗口框架同风格的自绘外观（浅色 / 深色随系统），悬停缓入缓出、手形光标只在控件可点击处出现，重绘全部经离屏缓冲一步完成（切换页签不再闪烁）；交互上开关仅在本体上响应（标签文字等同空白处），点击空白处与收起下拉列表后焦点回到窗口、鼠标点击不留焦点框，下拉列表按内容定高（整行显示，超出 8 行出滚动条）；布局上各页签行距统一为 38 px、同一列的开关对齐于一条竖线，「换肤动画」独占一行，「键盘音效」「呼噜声」的下拉框与「手柄模式」左对齐，标题栏图标为托盘猫头，并修复列表滚动条覆盖、`maxRows` 缩放与滑块焦点框。 | Windows | PR [#101](https://github.com/chanke17/KuroCat/pull/101)；仅改动 `windows/src/main.cpp` |

---

## 三、历史版本更新与 Bug 修复全量记录

### `v1.7.3` 之后（2026-12-09，未发版）

- **个人画像入口（仅 macOS，filedrop 扩展层）**：新增 `Sources/FDProfile.swift`。首次启动（无 `~/.filedrop/profile.json`）2.5s 后弹一次画像面板，之后右键「👤 个人画像…」与「设置 → 系统 → 编辑…」可随时改；字段含基本信息、组织架构（一/二/三级部门、岗位、职级、直接上级）、5 项职业信息（负责产品线、主要客户/行业、核心技术域、常用工具、当前工作重点）、希望工具帮到什么、学习目标（类型 / 目标 / 期限），全部可选。保存后写 `profile.json` 与知识库笔记 `<vault>/95_管理/用户画像/笔记-用户画像.md`（署名 `KuroCat（用户画像）`，「变更记录」只追加），并把 `FDProfile.stylePrompt()` 拼进思维宫殿检索问答与 `--answer` 的提示词。部门候选表在 `~/.filedrop/org.json`，下拉可搜索、可手打。`FileDrop.swift` 的 `FD.vault` 增加 `FILEDROP_VAULT` 环境变量覆盖，仅供命令行测试。新增 `--profile-shot` / `--profile-save` / `--profile-print`。
- 署名：豆包（办公模式）· 2026-12-09。已通过 `check-rig.sh`、`check-skins.sh`、`check-eye-closure.sh`、`parse_test`、`update_verify_test` 与 `./build.sh`。
- **知识库按客户项目归纳 + 左侧客户信息面板（仅 macOS，filedrop 扩展层）**：新增 `Sources/MPCustomer.swift`（客户归集、产品线归口 MCS / MTC / MBB、左侧客户面板：总览 + 详情、待办与风险高亮、字段范围对齐《客户项目导入需求评估表》）。`MindPalace.swift`：客户项目边与布局缓存版本 4、不与主网络相连的分量摆到外圈（修复孤岛笔记漂到 2 万单位外、聚焦客户时视野落空）、图谱客户枢纽描边与项目虚线、聚焦取景、左侧面板与顶栏「客户项目」按钮；聚焦客户时不再退回目录视图。`main.swift` 新增 `--customers` / `--customer-shot`。
- 署名：豆包（办公模式）· 2026-12-09。已通过 `check-rig.sh`、`check-skins.sh`、`check-eye-closure.sh`、`parse_test`、`update_verify_test`、`music_players_test` 与 `./build.sh`。
- **知识库导出与 Event Horizon 风格原型（仅 macOS，filedrop 扩展层，未发版）**：`main.swift` 新增调试命令 `--kb-export <path>`，把笔记索引、布局坐标与客户归集导出为 JSON；新增 `prototypes/知识库-EventHorizon风格-原型.html`，单文件网页原型，用真实导出数据演示 Event Horizon 风格的知识库界面（总览 / 知识图谱 / 待办 / 时间线 / 宇宙视图），仅供评估是否在 Swift 版落地，不随应用分发。
- 署名：豆包（办公模式）· 2026-12-09。`./build.sh` 通过；原型经 Chrome CDP 快检（脚本语法、标记完整性通过，控制台 0 报错）。
- **知识库页按 Event Horizon 风格原生重画（仅 macOS，filedrop 扩展层，未发版）**：新增 `Sources/MPHorizon.swift`、`Sources/MPHorizonGraph.swift`；`Sources/MindPalace.swift` 的知识库页整体重做（页签栏 / 左栏 / 中间 / 右侧抽屉 / 状态条），客户信息从左侧浮层改到右侧抽屉，顶栏「客户项目」按钮删除；`Sources/main.swift` 用 `--kb-view` 取代 `--customer-shot`；`build.sh` 纳入两个新文件。
- 署名：豆包（办公模式）· 2026-12-09。已通过 `check-rig.sh`、`check-skins.sh`、`check-eye-closure.sh`、`parse_test`、`update_verify_test` 与 `./build.sh`。
- **客户信息补录卡片（仅 macOS，filedrop 扩展层，未发版）**：新增 `Sources/MPCustomerEdit.swift`（补录卡片、下拉候选、写回客户档案、自检）；`Sources/MindPalace.swift` 抽屉加「完善客户信息」按钮与字段点击动作（`kbOpenEditCard`）；`Sources/MPHorizon.swift` 的 `MPListView.Item.field` 增加点击回调并给未收集行画琥珀虚线框与「+ 补充」；`Sources/MPCustomer.swift` 读取规则与写回对齐（大小写不敏感、三列表只认完全相等、新增列表项读取、「终端产品形态」去掉宽泛键）；`Sources/main.swift` 新增 `--kb-edit-selftest` / `--kb-edit-audit` / `--kb-edit-candidates` / `--kb-edit-shot`，`--kb-view` 增加第 5 个参数 `bottom|sheet`；`build.sh` 纳入新文件。
- 署名：豆包（办公模式）· 2026-12-09。已通过 `check-rig.sh`、`check-skins.sh`、`check-eye-closure.sh`、`parse_test`、`update_verify_test` 与 `./build.sh`；`--kb-edit-selftest all` 6 个客户档案 234 项写回并严格读回全过，`--kb-edit-audit` 0 处读写不一致。
- **AIC 确认为独立产品线（仅 macOS，filedrop 扩展层，未发版）**：用户确认 AIC 是单独一条产品线；`Sources/MPHorizon.swift` 给 AIC 单独配色（蓝 `#5AA9FF`）；`Sources/MindPalace.swift` 检索页图例加 AIC、知识库页空状态提示与总览卡片文案改为「MCS / MTC / MBB / AIC 归口」；`Sources/MPCustomer.swift` 注释与 `product-lines.json` 覆盖示例更新。
- 署名：豆包（办公模式）· 2026-12-09。已通过 `check-rig.sh`、`check-skins.sh`、`check-eye-closure.sh`、`parse_test`、`update_verify_test` 与 `./build.sh`。

### `v1.7.3`（2026-12-04）

- **紧急移除「拖到屏幕边缘只露头」（原 #103）与升级复位**：根据 v1.7.2 发布后收到的贴边卡死与闪退反馈（[#115](https://github.com/chanke17/KuroCat/issues/115)），在 macOS / Windows / Linux 三端、共享头文件（`shared/EdgePeek.hpp`）、单测（`tests/edge-peek/edge_peek_test.cpp`）及 CI 中完整移除该实验性功能（保留原 PR 中的 `windows/build.bat` MinGW 修复）；从 v1.7.2 升级启动时若持久化坐标超出屏幕工作区，一次性将其自动夹回最近显示器工作区内并持久化，防止小猫仍停在屏幕外。
- **跨端稳定性与闪退修复**：
  - **Windows**：将 `CatRenderer::cachedScratchBitmap` 替换为带占用槽位与 RAII 借用生命周期的 `ScopedScratchBitmap` 池，消除嵌套或容量清理引发的悬垂指针风险，并补齐 `drawEye3D` 分配失败前的 `g.Restore(st)`；将 `renderCat` 中的 `Gdiplus::Bitmap` / `Gdiplus::Graphics` 限制在内层作用域，确保在 `UpdateLayeredWindow` / `InvalidateRect` 之前完成析构与刷新；修复设置开关窄列下 `measureSwitchColumns` / `switchColumns` 中 `std::clamp` 上界小于下界的未定义行为；移除 Edge Peek 项并恢复设置窗口 `H = 604`；在 `wWinMain` 入口注册零堆分配 `SetUnhandledExceptionFilter` 崩溃诊断日志（写入 `%LOCALAPPDATA%\KuroCat\crash.log`）。
  - **macOS**：`NowPlayingMonitor` 改为在 `proc.run()` 成功后再安装 `readabilityHandler`，以 `read(upToCount:)` 替代会抛 Objective-C 异常的 `availableData` 并在空数据/EOF 时及时解绑句柄；修复 `CatRenderer` 比格犬分支缺失 `ctx.restoreGState()` 与 `drawEditOverlay` 的图形状态泄漏；`InputEngine.suppressStats` 收紧密码框检测节流（`IsSecureEventInputEnabled()` + `minInterval: 0.05`）消除击键统计时间差。
  - **Linux**：`PasswordFocus.hpp` 加固 D-Bus / AT-SPI `onOwnerChanged` 与 `onEvent` 的空指针与 `GVariant` 签名/子项类型校验（`g_variant_get_child_value` + `G_VARIANT_TYPE_INT32`），避免畸形事件引发未定义行为或崩溃。
- **完整保留 v1.7.2 核心改进**：包括 [#95](https://github.com/chanke17/KuroCat/pull/95) + [#106](https://github.com/chanke17/KuroCat/pull/106) 系统「正在播放」耳机检测（macOS `mediaremote-adapter`、Windows SMTC + 峰值、Linux MPRIS、`shared/music-players.json` 含汽水音乐）、[#107](https://github.com/chanke17/KuroCat/pull/107) 密码框自动闭眼、[#101](https://github.com/chanke17/KuroCat/pull/101) Windows 自绘设置界面、[#104](https://github.com/chanke17/KuroCat/pull/104) 跨 DPI 拖拽防弹回、[#108](https://github.com/chanke17/KuroCat/pull/108) Linux PangoCairo 字形回退以及 [#110](https://github.com/chanke17/KuroCat/issues/110) / [#111](https://github.com/chanke17/KuroCat/issues/111) / [#112](https://github.com/chanke17/KuroCat/issues/112) 回归修复。

### `v1.7.2`（2026-12-03）

- **密码框安全输入模式闭眼（#107）**：三端系统识别密码框获得焦点（macOS `IsSecureEventInputEnabled`/AX、Windows UIA/`ES_PASSWORD`、Linux AT-SPI）时小猫自动闭眼，并暂停打字动画、键帽气泡、按键音效与今日击键/KPM 统计；Linux AT-SPI 增加 `GCancellable` 生命周期保护与旧版 `(s)` 注册签名回退。
- **屏幕贴边扒边（#103）**：三端支持拖到屏幕四边外沿吸附并只露眼睛与前爪，鼠标靠近探头、拖回约 46px 解锁；修复 macOS 探头 Y 轴反转、Linux 动态输入区域/退出恢复与 HiDPI 离屏表面、三端 `scruff=0` 吸附采样统一及旋转/翻转遮罩坐标对齐，合并 `windows/build.bat` 脚本修复。
- **Windows 设置窗口控件视觉统一（#101）**：开关、下拉框、滑块与文字标签改为自绘风格与离屏缓冲，修复下拉列表非客户区遮盖滚动条、`maxRows` 固定 8 行及滑块键盘焦点提示。
- **Windows 跨不同 DPI 显示器拖拽防弹回（#104）**：`WM_DPICHANGED` 不再读取未保存的旧 `posX/posY` 拉回原屏（#94 / #97）。
- **Linux 字体回退与缓存（#108）**：键帽、手柄气泡与编辑提示的非 ASCII 符号改用 PangoCairo 回退字体并缓存排版结果，字号改为按字符数判断。
- **耳机检测改为系统「正在播放」信号（#95 + #106，三端）**：修复打开 GarageBand / Logic（空闲时也常开音频引擎）即戴耳机，以及 v1.7.1 起浏览器（YouTube / B 站）播放不再戴耳机的问题；macOS 27.2 实测 Apple Music、Safari、Chrome 均登记 Now Playing，GarageBand 空闲与播放时都不登记。
  - **macOS**：新增 `Sources/NowPlayingMonitor.swift`，通过内置 `third_party/mediaremote-adapter`（BSD-3，`/usr/bin/perl` 加载框架，15.4+ 可用，无权限弹窗）读取 Now Playing；启动时先自检，之后常驻一个 `stream --no-diff` 进程（退出后 2→60 秒退避重启），退出或关闭时同步终止 `self-test` 与 `stream` 进程并设 `SIGKILL` 兜底，helper 遇 EOF 主动退出。`playing == true` 且 `playbackRate > 0`、且不是 KuroCat 自身时视为播放；`build.sh` 用 cmake 编译该框架并打包至 `Contents/Frameworks`，签名改为先签内嵌代码再签 App（指定要求不变）。
  - **Windows**：新增 `windows/src/Smtc.cpp`（原生 WinRT ABI，运行时加载 `combase.dll`，Win7/8 仍可启动）。非系统、非自身且峰值 > 0 的音频会话，在 SMTC 报告有应用 Playing 或其进程在白名单内时视为播放。MinGW 构建无 SMTC，仅用白名单。
  - **Linux**：任意 MPRIS 播放器（含 Chromium / Firefox）`PlaybackStatus == "Playing"` 即可，删除 Linux 白名单，保留排除自身 PID。
  - **白名单单一来源**：`shared/music-players.json`（含汽水音乐 `com.soda.music`）→ `scripts/gen-music-players.py` 写入 `shared/MusicPlayers.hpp` 与 `Sources/AppDelegate.swift` 的标记块，`gen-music-players.py --check`（CI）校验是否过期；`docs/CODE_SIGNING_POLICY.md` 明确 Windows 发布物不捆绑第三方可执行文件或 DLL。
- **隐藏停呼噜、缓存收敛与音频修复（#96 / #89 / #99）**：
  - #96：三端隐藏与全屏隐藏显式清零呼噜目标；macOS 屏幕休眠同样淡出，音频启动失败后等待 1.5 秒重试。
  - #96：Linux 头部缓存移除缩放、倾斜维度，绘制时变换；转头点头按 1/16 量化，缓存最多 32 张（`CairoPatternCache` 保持 256）。
  - #89：Windows / Linux OBS 隐藏桌面时以原桌面位置计算视线，禁止逻辑位置的抚摸命中并清零悬停状态。macOS 仅改变窗口层级。
  - #99：Windows `waveOut` 使用 48 kHz 双声道、6 个 10 ms 缓冲、启动预填充、按队列顺序回收和 5 ms 等待上限（加写失败保护）；保留合成器跨块状态。VoiceMeeter 原环境听感仍待实机确认。
  - 音效变体按每类按键避免连续重复，删除不可达分支与冗余钳制；CI 增加键盘状态测试，三语 README 补充麻将音与默认呼噜设置。
- **Linux / Windows 新增回归修复（#110 / #111 / #112）**：
  - #111：Linux `isOtherWindowFullscreen()` 两次 `XGetWindowProperty` 补齐 `gdk_x11_display_error_trap_push/pop`，修复 Wayland/XWayland 下 `BadWindow` SIGTRAP 崩溃。
  - #110：Linux `XQueryPointer` 无子窗口（`child == 0`）时仍接受变化的根坐标，修复桌面/面板区域光标冻结。
  - #112：保留 Windows 内核已应用的 `Scancode Map`，不在 Raw Input 重复映射；`pollAsyncFallback` 按前台布局查询主键区 VK，修复 Colemak 等自定义布局下重复键与持键提前释放。

### `v1.7.1`（2026-12-02）

- **专属音乐软件耳机检测重构（不再被自身呼噜/敲击音误触发）**：三端取消「全局声卡有声音即戴耳机」兜底，改为严格识别可信音乐播放器（网易云音乐、Apple Music、QQ 音乐、Spotify、酷狗、酷我、汽水音乐、YouTube Music 桌面端、Tidal、洛雪音乐、foobar2000、IINA、VLC 等）且排除 KuroCat 自身与浏览器/通讯软件：
  - macOS 14.2+ 使用 CoreAudio Process Object API（`prs#`/`ppid`/`pbid`/`piro`，零权限弹窗）逐进程校验 bundle ID（含 `.helper` 子进程）并辅以 `DistributedNotificationCenter` 暂停态否决；macOS 11–14.1 仅使用被动播放通知。
  - Windows WASAPI 逐 Session 校验 `GetProcessId()`（排除自身、系统音与 `AUDCLNT_S_NO_SINGLE_PROCESS`）匹配 `shared/MusicPlayers.hpp` 进程白名单并仅核对该 Session 音量峰值，移除 `endpointAudible` 兜底。
  - Linux 仅通过 MPRIS D-Bus 校验属主 PID、`DesktopEntry` 与进程名命中白名单且 `PlaybackStatus == "Playing"`，移除 `isAlsaPlaybackRunning()` 兜底。
- **键盘音效重写 + 新增「麻将音」**：三端（`shared/KeySound.hpp`、`Sources/KeySound.swift`）改用阻尼多模态腔体共振叠加 + 极短微瞬态，取消向上峰值归一化改为仅限幅防爆音（大幅降低吵闹感与白噪音沙声，拉开红轴沉稳闷厚与茶轴木质段落差异），新增 **麻将音（`Mahjong = 4`）** 并同步三端三语设置项与持久化上限。
- **5 项音频与渲染隐藏 Bug 修复**：
  1. Windows / Linux 音频设备临时不可用时不再永久锁定 `unavailable_` 静音，改为退避重试自动恢复；写入流失败时（两端均同步）清空过期按键并退避 500 ms 后重连，避免紧循环空转；
  2. 三端呼噜音量为 `0` 时 `PurrSynth::isActive()` 不再永久保持活跃占住声卡，macOS `KeySoundEngine.scheduleStop()` 在仍在淡出期间自动重调度定时停止（不再停留在陈旧 `stopWork` 导致引擎常驻）；
  3. macOS 熟睡 + 跑马灯分层渲染路径 `CatRenderer.canSplitLayers` 排除 `physics.skinSwap != nil`，修复熟睡切皮肤跳过换肤动画的问题；
  4. Linux ALSA 回退路径在 `snd_pcm_recover` 后重试写入并循环补写短写帧，不再丢弃 PCM 块；同步消除 Windows/Linux `preview()` 分离线程 `[this]` 悬空风险并补齐 `waveOutPrepareHeader` / `waveOutWrite` 错误恢复；
  5. **Linux 自定义皮肤头部花纹冻结**：`linux/src/CatRenderer.hpp` 为头部/头骨烘焙缓存键补齐量化 `yaw / pitch / tilt / headScale / headSurface`，并将缓存容量升级为 256 项 FIFO 淘汰，修复导入皮肤转头/点头时面部条纹滞留在首帧姿态、滑出头部轮廓的问题；同时 macOS 音乐被动通知缓存绑定播放器启动/退出生命周期，防止崩溃重启后沿用旧状态。

### `v1.7.0`（2026-12-01）

- **小猫呼噜声（白噪音合成，2026-12-01）**：在「设置 → 互动」中为三端新增**「呼噜声」**（`关闭 / 摸头与睡觉（默认）/ 常驻白噪音（生气/眩晕停止）`）与**「呼噜音量」**（默认 55%，选择/拖动可试听）。日常摸头（`petHeadIntensity`/`petBodyIntensity`）与睡觉（`sleepiness`/`lieIntensity`）时自动渐入温暖低频呼噜声与轻柔呼吸白噪音（约 25 Hz 脉动 + 2.45 秒吸/呼气包络，代码实时合成，0 音频资源体积）；「常驻白噪音」模式下平时也会轻声呼噜伴随；只要进入**生气（anger）或眩晕（dizzy / scruffDizzy）**状态立即平滑渐出停止。共享逻辑在 `shared/KeySound.hpp`（`PurrSynth` / `purrTargetLevel`）与 `Sources/KeySound.swift`，复用 macOS `AVAudioEngine`、Windows `waveOut`、Linux `dlopen` PulseAudio/ALSA 音频管线，空闲自动释放设备。

- **机械键盘：立体键帽 + 可选键盘音效（2026-12-01）**：应用户反馈，三端键盘改为机械键帽外观——键帽整块作为深色「裙边」，顶面内缩并留出约 2px 前壁，按下时只有顶面下沉约 1.4px（不再整键平移），顶面后缘加一道高光；暗色键盘顶面略提亮保证层次；机身厚度 4.5 → 6px。几何与配色参数三端一致（`keycapInset` / `keycapShades`）。新增**可选**键盘音效：设置 →「互动」→「键盘音效」可选 关闭（默认）/ 红轴 / 茶轴 / 青轴，并可调音量（macOS / Linux 滑块，Windows 5 档下拉）；选择时会试听。音效在代码中实时合成（无音频资源，`shared/KeySound.hpp` 供 Windows / Linux，`Sources/KeySound.swift` 为 macOS 同配方移植），按下 / 抬起各有声音，空格、回车、Shift、退格、大写锁定为更低沉的卫星轴音色，每次随机微调音高避免机械重复。输出：macOS `AVAudioEngine`；Windows `waveOut`（winmm，兼容 Win7）；Linux 运行时 `dlopen` PulseAudio / PipeWire（回退 ALSA），无新增编译或安装依赖，缺少音频库时静默。设备仅在有按键时打开、空闲约 1.5–2 秒后释放。三端「卡键复位」路径不再触发 `onKeyUp`，避免复位时一串抬起音。新增测试 `tests/key-sound/key_sound_test.cpp`（已接入 CI）。

- **触控板模式（macOS，#86）**：无独立鼠标且连接 Magic Trackpad / 内置触控板时，桌上的小鼠标换成整面玻璃触控板，左爪随指针位置在触控板上移动、拎起随键盘带走，点击不改变触控板外观；数位板优先，「设置 → 互动 → 触控板」可选自动检测、始终触控板或始终鼠标。

- **Windows 单次按键重复键帽 / 计数（#75 / #88）**：提取纯 C++17 `KeyboardState.hpp`，Raw 按设备与规范化键位跟踪，Hook 独立跟踪并延迟 40ms 优先让 Raw 接管；按系统事件时间（30ms 关联窗口）、接收时间（1s 历史）、扫描码与规范化 VK 一对一关联跨源手势，保留统一上升沿与同源快速连击。拔除设备释放其持键；Async 释放后 80ms 内不复活旧手势，静默 200ms 后修复漏抬键；过滤 overrun / phantom，规范化 E0/E1。

- **macOS 改键工具下长时间运行卡死（#87）**：HID 管理器改为只创建一次并复用，部分设备被独占时不再反复重建，修复内核 HID 连接泄漏与内存上涨。
- **Windows 渲染性能（#83）**：主合成从 GDI+ `CompositingQualityHighQuality` 改为 `HighSpeed`，并缓存键帽图例字体；720×640 基准 18.4ms→约4.1ms，1080×960 36.6ms→约6.7ms，视觉差平均 1.06/255，眼睛 80×80 超采样仍保留 HighQuality。
- **Windows / Linux 额外鼠标集合过滤**：忽略键盘设备附加的鼠标 HID collection 防误触；Linux X11 统一根窗口像素坐标系修复高 DPI 光标与抚摸偏移（#74）。
- **Windows 直播窗口模式重构**：绿幕模式使用从未 layered 的全新普通应用窗口，固定原生边框、复用内置缩放与 GDI+ 猫绘制；切换完整重绑窗口资源、保护进程级清理，关闭标题栏返回桌宠。标准 WM_PAINT 提交与客户区坐标适配，绿幕兜底首帧，直播豁免全屏隐藏；仅透明捕获允许后台移屏，修复恢复时移屏位置被覆盖。设置与托盘提供中英俄模式说明。MinGW SDK 音量计接口补兼容声明并显式链接 ole32；macOS/Linux 沿用各自捕获机制及文案，不套用 Windows WGC/B站推荐。交叉编译与 rig/皮肤/闭眼/皮肤格式自检通过，B站直播姬原环境捕获效果待复测。

- **代码签名政策**：新增 [`docs/CODE_SIGNING_POLICY.md`](CODE_SIGNING_POLICY.md)（签名范围、团队角色、隐私政策，中英双语），README 三语与官网页脚加入「Code signing policy」链接，为申请 SignPath Foundation 免费签名做准备（[#41](https://github.com/chanke17/KuroCat/issues/41)）。
- **换肤过渡动画**：三端切换皮肤时播放「新猫滑入 → 顶头 → 旧猫滑出」过渡，外观设置新增开关（[#76](https://github.com/chanke17/KuroCat/pull/76)）。
- Linux X11 在计算光标跟随与抚摸命中时统一窗口和 XInput2 光标的坐标单位，修复高 DPI 缩放下的位置偏差。
- **GitHub README 三语视觉重设计（2026-11-30）**：英 / 中 / 俄 README 顶部改为「主视觉 → 真实演示 GIF → 一句话介绍 → 对比表 → 工作原理 → 功能列表」；新增 `assets/readme/` 下三语 `hero*.svg`（黑猫按键盘 + 键帽弹出，配色取自 `linux/kurocat.svg`）与 `how-it-works*.svg`（三端输入 API → 原生渲染 → 透明叠加层），生成脚本见 `assets/readme/source/`。徽章统一为黑色，标题去 emoji；安装、FAQ、生态、代码签名政策等正文保持原样。仅文档改动，不涉及代码。
- **耳机黑猫新图标（2026-11-30）**：应用图标与官网 favicon 统一换成「戴耳机的小黑猫」，矢量源在 `assets/readme/source/catart.py`，`python3 scripts/gen-icons.py` 一键生成 `assets/brand/kurocat-icon.svg`、macOS `Resources/AppIcon.icns`、Windows `windows/kurocat.ico`、Linux `linux/kurocat.svg` 与 `homepage/` 下全部 favicon；官网首页（中 / 英）与 OBS 指南的导航 logo 也改用新图标。官网分享卡片 `og-cover.png` 由旧版网站截图换成耳机猫头图样式，并新增英文版 `og-cover-en.png`（英文首页 og:image / twitter:image / JSON-LD 改用英文卡片，中英 og:image:alt 同步更新）；404 页图标同步换新。分享卡片同样由 `scripts/gen-icons.py` 生成。Windows `resource.rc` 新增 `1 ICON`，exe 首次带上资源管理器 / 任务栏图标（含 256px，exe 约增 48 KB）。README 三语头图换成同款耳机猫按 Fn / F1，「工作原理」图右侧改用新图标。三端托盘 / 菜单栏小图标仍为代码绘制，未改。

### `v1.6.3`（2026-11-30）

- **README 收录社区鸿蒙 PC 移植版（2026-11-30）**：英 / 中 / 俄三份 README 的「生态与工具」表格新增 [kurocatforharmonyos](https://github.com/544138272/kurocatforharmonyos)（[#66](https://github.com/chanke17/KuroCat/issues/66)）。
- **抬手/抓鼠渐变爪套平滑过渡**：修复 macOS / Windows / Linux 三端 `drawLimb` 与 `drawIdleFrontLeg` 在带 `partGradients`（如 `dongfeng`）或 `paws != legs` 皮肤上出现 `0.72` 硬分割线的问题，统一为 `0.70 → 0.86` 平滑渐变过渡并同步修复 Windows 重点色前臂渐变终点（`1.0 → 0.78`）。

- **普通皮肤手柄模式**：三端统一开放标准与呆猫渲染风格，按皮肤尾巴数据绘制缠绕段。三端的键位选择卡优先可见，小豆泥和大比格使用普通姿态，暂缓未确认设备的键位提示。
- **手柄尾巴层级**：三端在悬空外弧交接前后层，尾巴连续越过右脸颊和右肩键，接入前景第一圈。光影从缠绕段开始，统一白描边保留在底层。
- **Windows 手柄提示与识别**：键位选择窗置顶并保持非激活展示。综合每个 XInput 槽位和 HID 设备的实际输入锁定最近使用的手柄，补充 `xinput1_3.dll` 兜底，接受尾端有额外字节的 HID 报告。
- **比格瞳（`beagle`）多姿态还原**：皮肤工坊、官网及三端桌宠同步修正左右耳/睡姿耳/眼眶反转，常态放大头部并拉宽眼距、优化左爪层级，睡姿露出白色后脚，拎起态头部保持不动并补齐双后脚、四肢/尾巴/耳朵围绕根部定点摆动，生气态支持一点汗与两点汗交替显示。
- **官网 SEO 404 修复（2026-11-30）**：将 `scripts/homepage/template.html`、`homepage/index.html`、`homepage/en/index.html` 中 `<script type="importmap">` 的目录前缀 `"three/addons/": "./vendor/three/"` 改为精确映射 `RoundedBoxGeometry.js` 与 `RoomEnvironment.js` 两个模块文件，避免 Googlebot 解析目录路径请求 `/vendor/three/` 触发 Search Console 404 告警。

### `v1.6.2`（2026-11-29）

#### 手柄模式
- 经典小黑猫用长尾绕三圈悬住朝向自己的手柄。单键抬同侧爪，双键抬双爪，按键气泡即时跟随输入，摇杆可驱动视线。
- 首次连接时可确认 Xbox、PlayStation 或 Nintendo Switch 布局，之后可在「设置 → 互动 → 手柄模式」里改选、自动询问或关闭。macOS 读取 Game Controller，Windows 读取 XInput 和 Raw Input HID，Linux 读取 evdev 或 joydev。

#### 按键气泡与多语言界面
- 按键气泡根据系统公开的当前键盘布局显示基础字符，实体键位继续驱动猫爪和键盘动画。输入法候选及组合文本沿用按键标签（#69 / #71）。
- macOS 权限提示按文案宽度调整显示和点击区域，三端缩短容易被截断的俄文设置标签（#68）。

#### 桌宠互动与 OBS
- 三端双击打开缩放编辑框后，点击框外自动退出。角点缩放和旋转仍在框内操作。
- 三端「设置 → 互动」新增「始终保持狩猎姿态」。开启时保持捕猎圆眼和低伏姿势，暂停自动睡眠和快速晃鼠触发的眩晕（#70）。
- 三端启用 OBS 绿幕时暂停键盘流光，退出绿幕后恢复原本的流光设置。
- Windows 自动戴耳机需要应用或输出设备测到音量峰值。停播后仍保留原有的短暂静音缓冲。

#### 全屏、输入和音乐动画（含 #67）
- **macOS** 检测实际覆盖窗口所在屏幕的全屏窗口，并在睡眠唤醒后恢复全屏检测（#59）。
- **Windows** 自启注册表命令改为普通权限启动。普通按键只通过回退通道到达时恢复键盘输入，支持云桌面没有扫描码的 Delete 键（#57）。
- **Linux** 在 XWayland 光标坐标停更时用已有 evdev 相对位移保持视线跟随，精确坐标恢复后重新对齐。抚摸和悬停判定仅使用精确坐标（#39）。
- **Windows / Linux** 持续播放音乐时保持约 30 FPS 的动画调度，沿用 #54 提供的修复（#52）。
- **Linux** 复杂皮肤的身体花纹保留缓存，并在显示时随身体倾斜和压缩（#56）。

#### Windows 发布签名
- 版本标签构建可使用 SignPath。配置 `SIGNPATH_API_TOKEN` 仓库 Secret 和 `SIGNPATH_ORGANIZATION_ID`、`SIGNPATH_PROJECT_SLUG`、`SIGNPATH_SIGNING_POLICY_SLUG` 三项仓库变量后，发布流程会验证签名，再用签名文件生成 EXE 和 ZIP（#41）。
- 仓库当前尚未配置 SignPath。Defender 检测结果需由 Microsoft 分析（#25）。

#### 多屏全屏判断（#53）
- macOS 以重叠面积最大的屏幕为准判断前台窗口是否全屏，解决焦点切到外接大屏后桌宠被误隐藏的问题（#51）。

#### 多语言（#65）
- **界面语言**：新增俄语，三端设置里的语言选项改为 简体中文 / English / Русский；默认仍为简体中文。
  - macOS：`AppLanguage` + `L(zh, en, ru)`（`UserDefaults` 键 `KuroCat.Language` 取值 `zh` / `en` / `ru`）；新增 `Resources/*.lproj/InfoPlist.strings`（输入监控权限说明三语）。
  - Windows：`CatSettings::language`（注册表 `Language` = 0/1/2，同时继续写 `LanguageEnglish` 兼容旧版）+ `pickLang()`。
  - Linux：`settings.language`（配置 `language=0/1/2`，继续写 `isEnglish`）+ `T()` / `TS()`；`.desktop` 加 `Name[ru]`/`Comment[ru]`，`install.sh` / `uninstall.sh` 按终端语言输出，新增 `INSTALL.en.txt` / `INSTALL.ru.txt`。
  - 共享：`shared/UiLanguage.hpp`（`kuro_i18n::tr()`），`SkinSpec.hpp` / `KeyboardSkinSpec.hpp` / 两端 `SkinLibrary.hpp` 的错误信息随界面语言切换；`parse_test` 增加英/俄抽查（默认仍断言中文）。
  - 修复英文界面残留中文：macOS 更新弹窗与 `showInfoAlert`、Linux 更新/换装间/删除对话框、Windows 换装间与托盘气泡、内置皮肤名等。
- **文档**：`README.md` 改为英文版，中文移至 `README.zh-CN.md`，新增 `README.ru.md`，三份顶部互相切换；新增 `docs/skin-format.en.md`、`docs/skin-format.ru.md`。

#### 自动更新校验（#64）
- **安全修复 · 自动更新校验**：三端改为先请求 GitHub Release API 获取版本号与资源 SHA-256，再从 GitHub（失败时回退 WorkBuddy 镜像）下载，**哈希一致才安装**；下载地址只由常量 + 校验过的 tag 拼接。GitHub 不可达时镜像只做新版提示，点击更新改为打开下载页。
- **macOS**：使用 CryptoKit 校验 SHA-256，并用 Security 框架校验新 `KuroCat.app` 代码签名（正式签名版需与当前 App 的 designated requirement 一致，本地 ad-hoc 构建仅做哈希校验）；移除 `osascript` 管理员提权路径，目录不可写时提示并打开下载页。
- **Windows**：`fetchWorkBuddyPath` 改为通用 `fetchHttpsPath`（带 GitHub `Accept` 头、256 MB 上限），保留 `MZ`/大小检查并新增 SHA-256 校验。
- **Linux**：`curl --proto '=https'` / `wget --https-only`，校验通过后才 `tar -xzf … --no-same-owner`。
- 默认下载页改为 `https://github.com/chanke17/KuroCat/releases/latest`，镜像页仅在 GitHub 不可达时使用。
- 新增共享实现 `shared/UpdateVerify.hpp` 与测试 `tests/update-verify/update_verify_test.cpp`。

### `v1.6.1`（2026-11-28）
- 修复 macOS v2 皮肤头身裁剪和音乐播放时的渲染帧率，调整拎起下巴、爪尖与暹罗猫坐姿前臂。

### `v1.6.0`（2026-11-28）
- 支持 12 拆件像素图层及头部、四肢变形，并在应用内更新提示中展示更新日志。
- 恢复三端原位跟手拖拽及坐姿与拎起前臂的配色一致性。

### `v1.5.4`（2026-11-27）
- **交互优化**：拖拽时**点击处即平滑对齐小猫后颈**（三端同步新增 `scruffPinchCanvasPoint`，按住拖拽时窗口平滑将后颈滑到光标处，惯性取纯鼠标位移，轻点/双击不跳动）。
- **性能优化**：修复**带喷枪（Airbrush）皮肤严重卡顿**问题（macOS 预烘焙 64×64 `CGImage` 印章、Linux 预烘焙 64×64 `cairo_surface_t*` 印章、Windows 降级软光栅 `HighQualityBilinear` 为 `Bilinear`）。
- **拖拽回退与保留**：将拖拽动画回退至经典正面拎起样式，完整保留**听歌拖拽保留 2.5D 耳机与飘动音符**以及 `v1.5.3` 全部皮肤工坊/Rig 升级。
- **已知回归（P0 待修）**：本次回退误带回了旧版 `drawDragLimb` 前臂配色逻辑，已在 v1.6.0 恢复前臂与坐姿统一。

### `v1.5.3`（2026-11-27）
- **皮肤格式与四端坐标统一**：
  - 引入唯一坐标源 `shared/rig.json`、`scripts/gen-rig.py`、`shared/Rig.hpp` 与 582 点跨端回归测试 `scripts/check-rig.sh`（C++ / Swift / 官网 JS / 工坊 JS 逐点一致）。
  - 支持 `formatVersion: 2`、`minAppVersion` 版本提示，皮肤花纹数量上限由 `256` 提升至 **`1024`**。
- **皮肤工坊（`workshop.kurocat.cc`）重大修复**：
  - 修复头壳（`skull`）花纹转头时与眼睛滑脱问题：钢笔工具改为「头 / 脸」，打开旧皮肤弹出一键迁移提示条。
  - 新增「转头检查」三视图（向左转 / 正脸 / 向右转）、顶部版本兼容标签（`桌宠 x.y.z+ 可用`）、拆件画板体型与眼睛参考位校准。
- **听歌拖拽修复**：修复听歌时拖拽导致 2.5D 耳机与音符消失的问题（三端同步）。
- **设置界面与历史 P0/P1 整合**：
  - Windows & Linux 设置窗口统一为与 macOS 一致的极简纯白 3 标签页 UI。
  - 修复 Windows 蓝牙/浏览器音频检测回归、主副键交换拖拽、托盘隐藏、更新弹窗崩溃（#49）、高 DPI 重命名皮肤弹窗裁切（#35）、垂尾末端沿曲线绘制（#37）及 macOS 键盘跑马灯多模式（#45）。

### `v1.5.2`（2026-11-27）
- 跨平台性能大修、内存与安装包瘦身、macOS 极简纯白设置 UI。
- 修复 Windows `CatSettings` 字段名与 `WM_HOOK_KEY_EVENT` 消息 ID 冲突。

### `v1.5.1`（2026-11-26）
- 同步 Windows / Linux / macOS / MCP 四端版本号字符串，修复自动更新弹窗死循环问题。

### `v1.5.0`（2026-11-26）
- 新增 Douni 风格（比格犬/特殊造型 `BeagleAtlas`）、`.kurokb` 自定义键盘皮肤系统、2D 拖拽物理、旋转编辑框、原生设置 UI，修复暹罗猫生气表情渲染。

### `v1.4.9`（2026-11-26）
- 新增**听歌自动戴 2.5D 耳机与节拍律动**（三端同步）。
- 修复 Win11 蓝牙音频检测、更新弹窗、macOS 坐姿喷枪渲染、倒三角打哈欠嘴型、银河麒麟 Win+D 显示桌面与 150% DPI 窗口适配。
- 官网 Three.js / GSAP 自托管移除外部 CDN 依赖；MCP 升级至 1.4.9。

### `v1.4.8`（2026-11-26）
- 三端同步支持 `soft` / `airbrush` / `smudge` 柔边笔刷花纹渲染与打哈欠嘴型优化；修复 `tailInFront` 与 Linux X11 `None` 宏编译问题。

### `v1.4.7`（2026-11-26）
- 合并性能/移植/镜像三分支：对齐坐姿前臂根部与打字肩膀、大幅降低 macOS 空闲/跑马灯/睡眠 CPU 占用（#15）、修复水平翻转文字与鼠标映射、支持自定义皮肤目录、PR #34/#28 动画与手写笔握持中点对齐、瞳色覆盖，修复 #9/#11/#30。

### `v1.4.6`（2026-11-25）
- 修复皮肤图层顺序 / `points` / `partGradients`、颈部挂件 `lieS` 钳制与后腿体型参数；上线新版 `kurocat.cc` 官网并合并整点报时 Toast（#31）。

### `v1.4.5`（2026-11-25）
- 修复皮肤眼睛/嘴巴/`headBody`/花纹/`dazed` 渲染 Bug；强化皮肤删除与重命名入口；新增可开关水平键盘、滚轮/双指缩放、跨版本持久化按键/撸猫统计；全平台支持 `hindLeg` 部位与未知未来部位向前兼容跳过。

### `v1.4.4`（2026-11-25）
- 推出正面拎起长猫拖拽动画、拖拽动画开关，修复数位板/生气/OBS 绿幕捕获问题；发布零依赖 KuroCat MCP Server 并绑定 `kurocat.cc` 与 `workshop.kurocat.cc` 域名。

### `v1.4.3`（2026-11-25）
- 优化拎起动画避开耳朵、橘白背毛与浅色毛发睡眠眼皮可见度；修复 macOS 睡眠帧率（#20）与双色猫白前腿/卷尾接缝（#22）。

### `v1.4.2`（2026-11-25）
- Windows 移除 `.bat` 更新脚本改为原生自更新、补齐 `VERSIONINFO`/`asInvoker` manifest，将皮肤工坊提升至一级菜单；补充 SignPath 代码签名与隐私政策文档。

### `v1.4.0` – `v1.4.1`（2026-11-25）
- 正式上线本地 `.kurocat` 自定义皮肤系统、换装间、饰品挂件、2.5D 数位板与压感笔自动识别、团球睡与三段晕倒动画、经典黑猫白描边（三端）、Windows 置顶看门狗与 WPS/UIPI 权限提示。

### `v1.3.0` – `v1.3.7`（2026-11-23 – 2026-11-24）
- 4 款内置毛色、重绘暹罗猫、按键徽章与键帽字符显示、悬停甩尾彩蛋、OBS 透明/绿幕直播捕获模式、应用内自更新与国内镜像检查；修复卡键/卡爪（#11）、Windows Alt 菜单闪烁（#9）。

### `v1.2.0` – `v1.2.1`（2026-11-23）
- 全平台开机自启动、修复 Windows 穿透解锁与 GDI+ 暹罗猫肩膀渐变环绕伪影。

## 变更记录

- 2026-12-11｜豆包（办公模式）｜新增条目：待办窗口跟随思维宫殿皮肤模板（新增皮肤模板层，浅色 / 深色两套，菜单后台切换）
- 2026-12-11｜豆包（办公模式）｜新增条目：待办正文不再只露一行（猫身卡片 / 宫殿待办页 / 结论弹窗整段折行）
- 2026-12-11｜豆包（办公模式）｜新增条目：待办完成弹窗问「要不要写处理结论」+ 到点没处理自动清理（含飞书「处理结论」字段）
- 2026-12-11｜豆包（办公模式）｜新增条目：拖拽途中牌桌不再闪退（等鼠标真正松开再收牌）+ 导图节点水滴缩放
- 2026-12-11｜豆包（办公模式）｜新增条目：拖文件归档的推演改成思维导图（可顺着牌改走路线）
- 2026-12-11｜豆包（办公模式）｜新增条目：塔罗牌只保留浮动、去掉闪烁（删翻面 / 摇摆 / 三维倾斜，改 CoreAnimation 上下浮动）
- 2026-12-11｜豆包（办公模式）｜新增条目：落位卡牌与牌桌重绘成塔罗牌风格（红缎桌布 + 金色立体边框 + 浮动）
- 2026-12-11｜豆包（办公模式）｜新增条目：思维宫殿换 LiquidGlass-Vue 液态玻璃皮肤（五个页签全部玻璃化）
- 2026-12-11｜豆包（办公模式）｜新增本轮条目（4 个 bug + 7 项优化），更新「最后更新」日期
- 2026-12-11｜豆包（办公模式）｜新增条目：多个文件 / 文件夹拖进来逐个识别归宿（牌桌左侧一列带状态的文件牌）
- 2026-12-11｜豆包（办公模式）｜新增条目：飞书群里 @我 的消息与别人私聊我的消息自动收成待办（只存本地，菜单「📨 飞书 @我 / 私聊 → 待办」可开关 / 改间隔 / 立即查）
- 2026-12-11｜豆包（办公模式）｜新增条目：去掉 MAOWCHAT 匿名聊天室（删源文件、规格文档、菜单入口、面板页签；Backlog 由「四个方向」改为「三个方向」）；飞书侧多维表格与云文档保留
- 2026-12-11｜豆包（办公模式）｜新增条目：剪藏保存后的提示条不再被裁掉（长文案折行；完整路径与完整待办内容）
- 2026-12-11｜豆包（办公模式）｜新增条目：判断文件归宿的推演链接入飞书线索（相关文件 + 相似聊天记录，只读）
- 2026-12-11｜豆包（办公模式）｜新增条目：归位页记录每次判断的逻辑链条（规则 / 飞书线索 / AI / 谁拍的板）、统计手动比例并给出优化建议（别名表可一键补充）
