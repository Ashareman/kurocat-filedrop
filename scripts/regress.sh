#!/usr/bin/env bash
# 豆包（办公模式）· 2026-12-14：KuroCat 自检全量回归。
#   用法：bash scripts/regress.sh [二进制，默认 /tmp/kc_dev_bin]
# 规矩（2026-12-14 18:01 的事故就是没守这两条）：
#   1) 环境变量用 export 导出 —— 写成 "<二进制> env VAR=… --flag" 会让环境变量变成命令行参数、不生效，自检就会跑在真实状态上；
#   2) 每个自检用各自全新的临时目录 —— 共用一个目录时，上一个自检留下的文件会被下一个扫到。
# 每个自检入口自己会核对环境变量（main.swift 里的 requireSandbox / requireTempState / requireTempFiles / requireClipSandbox），
# 没指向临时目录会直接拒绝运行（exit 2）。跑完再核对一遍 ~/.filedrop 里的真实状态文件没被动过。
# 只在 macOS 上用（自检是 Swift / AppKit；script -q /dev/null 是 macOS 的写法）。
set -u
BIN="${1:-/tmp/kc_dev_bin}"
[ -x "$BIN" ] || { echo "找不到可执行文件：$BIN（先跑 ./build.sh，或用快速开发版）"; exit 2; }
S="$HOME/.filedrop"
# 豆包（办公模式）· 2026-12-14：每个文件一行「文件名 校验值」—— 既用来比对，也能在不一致时直接指出是哪个文件变了
FILES="todo-flow.json lark.json todo-threads.json done.jsonl alias.json ai-skills.json archive.jsonl clip-history.jsonl todo-conclusions.jsonl todo-timers.json todo-tags.json"
snap() { for f in $FILES; do printf '%s %s\n' "$f" "$(cksum "$S/$f" 2>/dev/null | cut -d' ' -f1)"; done; }
B0="$(snap)"
fail=0

# one <名字> [额外环境变量…] -- <传给二进制的参数…>；参数里的 @D 会换成这次新建的临时目录
one() {
  n="$1"; shift; envs=(); while [ "$1" != "--" ]; do envs+=("$1"); shift; done; shift
  D="$(mktemp -d "$HOME/.kc_reg.$n.XXXXXX")"; mkdir -p "$D/state" "$D/vault" "$D/shots"
  export FILEDROP_VAULT="$D/vault" FILEDROP_STATE="$D/state" KUROCAT_LARK_STATE="$D/state/lark.json" \
         FILEDROP_CLIP_HISTORY="$D/state/clip-history.jsonl"
  # 豆包（办公模式）· 2026-12-14：bash 3.2（macOS 自带）下 set -u 会把空数组当未定义变量，写成 ${envs[@]+…} 才不报错
  for kv in ${envs[@]+"${envs[@]}"}; do export "${kv//@D/$D}"; done
  args=(); for a in "$@"; do args+=("${a//@D/$D}"); done
  script -q /dev/null "$BIN" "${args[@]}" > "$D/out" 2>&1; rc=$?
  for kv in ${envs[@]+"${envs[@]}"}; do unset "${kv%%=*}"; done
  [ "$rc" -eq 0 ] || fail=1
  echo "== $n exit=$rc | ✓ $(grep -c '✓' "$D/out") ✗ $(grep -c '✗' "$D/out") | $(tail -1 "$D/out" | cut -c1-80) | $D"
}

one todo      -- --todo-test "@D/shots/todo"
one flow      -- --todo-flow-test "@D/shots/flow"
one rename    -- --rename-test
one clipimage -- --clip-image-test "@D/shots"
one threads   -- --threads-test
one keyperson -- --keyperson-test
# 豆包（办公模式）· 2026-12-17：待办标签自检 —— 整词匹配 / 规则识别 / JSON 解析 / AI grounding / 规则兜底 / AI 补 feature / 手动钉住 / refresh / 改标题迁移 / 线索合并 / 模型失败退避
one tags      -- --tags-test
one larkinbox -- --lark-inbox-test
one larkclues -- --lark-clues-test
one filing    "FILEDROP_ARCHIVE_FILE=@D/state/archive.jsonl" "FILEDROP_ALIAS_FILE=@D/state/alias.json" -- --filing-test
# 豆包（办公模式）· 2026-12-16：归位页目录浏览器自检 —— 目录信息 / 归位统计 / 真实目录解析 / 点选 · 进入 · 返回 · 筛选 · 排序 · 搜索 · 拖放目标 / 离屏渲染
one filingbrowser "FILEDROP_LAYOUT_ROOT=@D/vault" "FILEDROP_ARCHIVE_FILE=@D/state/archive.jsonl" -- --filing-browser-test "@D/shots"
# 豆包（办公模式）· 2026-12-17：归位页顶上的监视目录设置自检 —— 四个按钮 / 选目录自动打开 / 开关 / 扫描 · 重认 / 目录不见了 / 清除 / 离屏渲染
one filingwatch "FILEDROP_ARCHIVE_FILE=@D/state/archive.jsonl" -- --filing-watch-test "@D/shots"
one skills    "FILEDROP_SKILLS=@D/state/skills.json" -- --skills-test
one watch     -- --watch-test
# 豆包（办公模式）· 2026-12-14：思维宫殿窗口自检（不碰状态）
one window    -- --window-test
# 豆包（办公模式）· 2026-12-15：DawnUI 皮肤套件自检（只在本进程里临时指定模板，不碰状态）
one dawn      -- --dawn-test "@D/shots/dawn"
# 豆包（办公模式）· 2026-12-15：同一套流程 / 看板自检再在 DawnUI 皮肤下跑一遍（--skin 只在本进程里生效），截图存 flow-dawn-*
one flowdawn  -- --skin dawn --todo-flow-test "@D/shots/flow"
# 豆包（办公模式）· 2026-12-15：运行时换肤自检 —— 宫殿开着 + 三个浮窗 + 看板，来回换四轮皮肤再切五个页签
# （2026-12-15 14:58 线上崩溃就是这条路：菜单换肤 → 通知 → 观察者里数组越界）
one switch    -- --skin-switch-test
# 豆包（办公模式）· 2026-12-16：检索并进知识库页自检 —— 顶栏四页 / 检索视图进出 / 搜索框 · 提问框 · 来源列表 / 入口（不真的问模型）
one searchmerge -- --search-merge-test "@D/shots/search-merge.png"
# 豆包（办公模式）· 2026-12-17：知识库页看板风自检 —— 调色板 / 近 7 天分桶 / 三栏留白 / 点柱子原地出读数 + 抽屉换日 / 点月亮 / 切回跟随皮肤
one kbdash    -- --kb-dash-test "@D/shots/kb-dash.png"
# 豆包（办公模式）· 2026-12-17：知识库页「设计稿」皮肤自检 —— 令牌 / 外壳几何 / 三栏各归各卡 / 环形进度 / 趋势 / 日期砖 / 检索让位 / 深色 / 三套风格来回切
one kbstudio  -- --kb-studio-test "@D/shots/kb-studio.png"
# 豆包（办公模式）· 2026-12-15：图片预览自检 —— 缩略图（清单 / 看板 / 猫身卡片）+ 应用内大图预览窗（读临时状态）
one imagepreview -- --image-preview-test "@D/shots/preview"
# 豆包（办公模式）· 2026-12-16：五个交互动效自检 —— 液态胶囊 / 聚光 / 边缘流光 / 原位展开 / 玻璃停靠栏（读临时状态）
one motion    -- --motion-test "@D/shots/motion"
# 同一套动效在 DawnUI 皮肤下再跑一遍（--skin 只在本进程里生效）
one motiondawn -- --skin dawn --motion-test "@D/shots/motion"
# 豆包（办公模式）· 2026-12-16：液态玻璃材质自检 —— 极光底 / 边缘透镜 / 高光 / 按下凝胶回弹（只搭离屏场景，不碰状态）
one glass     -- --glass-test "@D/shots/glass"

B1="$(snap)"
if [ "$B0" = "$B1" ]; then
  echo "真实状态文件未被触碰 ✓"
else
  echo "!!! 真实状态文件变了：$(diff <(echo "$B0") <(echo "$B1") | grep '^>' | cut -d' ' -f2 | tr '\n' ' ')"
  echo "    （此刻猫若在后台同步飞书 / 自动清理到点待办，会往真实状态里写；对照 ~/.filedrop/filedrop.log 与文件修改时间确认不是自检写的）"
  fail=1
fi
exit $fail
