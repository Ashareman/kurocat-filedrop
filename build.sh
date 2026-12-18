#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="KuroCat"
APP_BUNDLE="$ROOT/${APP_NAME}.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

echo "==> Building ${APP_NAME}.app..."
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
# Localized Info.plist strings (permission prompt text) for zh-Hans / en / ru.
for lproj in "$ROOT"/Resources/*.lproj; do
    [ -d "$lproj" ] && cp -R "$lproj" "$RES_DIR/"
done

if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
else
# Generate cute black cat AppIcon.icns using Python + iconutil
python3 - <<'PYEOF' "$RES_DIR"
import os, subprocess, sys
from PIL import Image, ImageDraw

res_dir = sys.argv[1]
iconset = os.path.join(res_dir, "AppIcon.iconset")
os.makedirs(iconset, exist_ok=True)

def make_icon(size):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    s = size / 512.0

    # Rounded macOS squircle background (warm soft cream)
    pad = int(28 * s)
    rad = int(112 * s)
    d.rounded_rectangle([pad, pad, size - pad, size - pad], radius=rad, fill=(244, 242, 234, 255))

    # Matte black cat ears
    black = (22, 22, 26, 255)
    d.polygon([
        (118*s, 238*s), (132*s, 96*s), (222*s, 178*s)
    ], fill=black)
    d.polygon([
        (394*s, 238*s), (380*s, 96*s), (290*s, 178*s)
    ], fill=black)

    # Rounded head + upper shoulders
    d.ellipse([104*s, 152*s, 408*s, 398*s], fill=black)
    d.rounded_rectangle([140*s, 310*s, 372*s, 484*s], radius=int(72*s), fill=black)

    # Signature chartreuse eyes
    lime = (202, 242, 64, 255)
    d.ellipse([160*s, 232*s, 238*s, 298*s], fill=lime)
    d.ellipse([274*s, 232*s, 352*s, 298*s], fill=lime)

    # Vertical dark pupils
    d.ellipse([190*s, 244*s, 212*s, 286*s], fill=black)
    d.ellipse([300*s, 244*s, 322*s, 286*s], fill=black)

    # Delicate whiskers
    wcol = (225, 228, 232, 200)
    lw = max(1, int(4*s))
    for dy, tilt in [(0, -8), (18, 0), (36, 10)]:
        d.line([(132*s, (306+dy)*s), (76*s, (300+dy+tilt)*s)], fill=wcol, width=lw)
        d.line([(380*s, (306+dy)*s), (436*s, (300+dy+tilt)*s)], fill=wcol, width=lw)

    # Mini keyboard hint at bottom
    d.rounded_rectangle([118*s, 412*s, 394*s, 466*s], radius=int(14*s), fill=(30, 30, 34, 255))
    d.rounded_rectangle([128*s, 420*s, 174*s, 440*s], radius=int(5*s), fill=(246, 176, 39, 255))
    for i in range(5):
        x0 = (182 + i * 38) * s
        d.rounded_rectangle([x0, 420*s, x0 + 30*s, 440*s], radius=int(5*s), fill=(244, 242, 236, 255))
    d.rounded_rectangle([168*s, 444*s, 336*s, 458*s], radius=int(5*s), fill=(244, 242, 236, 255))
    d.rounded_rectangle([344*s, 444*s, 384*s, 458*s], radius=int(5*s), fill=(246, 176, 39, 255))

    return img

for sz in [16, 32, 128, 256, 512]:
    make_icon(sz).save(os.path.join(iconset, f"icon_{sz}x{sz}.png"))
    make_icon(sz * 2).save(os.path.join(iconset, f"icon_{sz}x{sz}@2x.png"))

subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(res_dir, "AppIcon.icns")], check=True)
import shutil
shutil.rmtree(iconset)
PYEOF
fi

SWIFT_SOURCES=(
  Sources/MPGlass.swift
  Sources/MPSkin.swift      # 豆包（办公模式）· 2026-12-11：思维宫殿皮肤模板（宫殿与待办窗口共用）
  Sources/MPDawn.swift      # 豆包（办公模式）· 2026-12-15：DawnUI 皮肤套件（调色 / 弹簧 / 虫伸缩 / 勾选框 / 开关 / 滚轮计数器 / 进度环 / 状态点 / 意图提示）
  Sources/MPMotion.swift    # 豆包（办公模式）· 2026-12-16：五个交互动效（液态胶囊 / 聚光 / 边缘流光 / 原位展开 / 玻璃停靠栏）
  Sources/MPGlassLens.swift # 豆包（办公模式）· 2026-12-16：液态玻璃的材质（极光底 / 边缘透镜 / 高光 / 按下凝胶回弹）
    "$ROOT/Sources/KeyMap.swift"
    "$ROOT/Sources/InputEngine.swift"
    "$ROOT/Sources/CatPhysics.swift"
    "$ROOT/Sources/BeagleAtlas.swift"
    "$ROOT/Sources/CatRenderer.swift"
    "$ROOT/Sources/KeySound.swift"
    "$ROOT/Sources/CoatPatterns.swift"
    "$ROOT/Sources/FileDrop.swift"
    "$ROOT/Sources/FDTarot.swift"    # 豆包（办公模式）· 2026-12-11：塔罗牌卡牌 / 牌背 / 红缎桌布 / 金色立体边框
    "$ROOT/Sources/MindPalace.swift"
    "$ROOT/Sources/MindPalaceFiling.swift"
    "$ROOT/Sources/MPFilingBrowser.swift"   # 豆包（办公模式）· 2026-12-16：归位页的目录浏览器（目录栏 + 当前目录内容 + 信息条）
    "$ROOT/Sources/MPFilingWatch.swift"   # 豆包（办公模式）· 2026-12-17：归位页顶上的监视目录设置（开关 / 选目录 / 清除 / 立即扫描 / 重认全部）
    "$ROOT/Sources/MPKbKit.swift"   # 豆包（办公模式）· 2026-12-17：知识库页「设计稿」皮肤（三套风格开关 / 令牌 / 外壳 / 分段控件 / 环形进度 / 日期砖）
    "$ROOT/Sources/MindPalaceTodos.swift"   # 豆包（办公模式）· 2026-12-11：思维宫殿「待办」页（时钟 + 倒计时）
    "$ROOT/Sources/FDTodoFlow.swift"   # 豆包（办公模式）· 2026-12-14：待办流程（状态 / 指派 / 运行 / 评审门 / 收件箱，移植自 Multica）
    "$ROOT/Sources/FDTodoRename.swift"   # 豆包（办公模式）· 2026-12-15：改待办标题（换主键并把所有按主键落盘的状态一起搬过去）
    "$ROOT/Sources/MindPalaceBoard.swift"   # 豆包（办公模式）· 2026-12-14：待办看板 + 详情抽屉
    "$ROOT/Sources/FDTodoThreads.swift"   # 豆包（办公模式）· 2026-12-14：线索（同一件事的几条待办归一起 + 补充说明）
    "$ROOT/Sources/FDThreadNaming.swift"   # 豆包（办公模式）· 2026-12-14：线索起名（本地兜底 + 模型，每次聚合都重新起）
    "$ROOT/Sources/FDKeyPerson.swift"   # 豆包（办公模式）· 2026-12-14：待办关键角色（飞书取和我说话的人 + 通讯录补全 + 模型抽取 + 手动纠正）
    "$ROOT/Sources/FDTodoTags.swift"   # 豆包（办公模式）· 2026-12-17：待办标签（客户 / 项目 / 型号 / 讨论的 feature；规则撞知识库索引 + AI 技能 todo.tags）
    "$ROOT/Sources/MindPalaceThreads.swift"   # 豆包（办公模式）· 2026-12-14：线索总览页 + 并入待办的菜单
    "$ROOT/Sources/FDOrganize.swift"
    "$ROOT/Sources/FDWatchFolder.swift"   # 豆包（办公模式）· 2026-12-14：监视目录自动归档（存进去就认，不用拖）
    "$ROOT/Sources/FDTags.swift"      # 豆包（办公模式）· 2026-12-10：开放标签层
    "$ROOT/Sources/FDLLM.swift"
    "$ROOT/Sources/FDAISkills.swift"   # 豆包（办公模式）· 2026-12-14：每个用到模型的功能一条技能（规范 AI 怎么做的说明，自动整理生成 + 逐步优化）
    "$ROOT/Sources/AISkillWindow.swift"   # 豆包（办公模式）· 2026-12-14：AI 技能编辑窗口（看 / 改 / 锁 / 回退 / 让 AI 优化）
    "$ROOT/Sources/FDClip.swift"
    "$ROOT/Sources/FDImagePreview.swift"   # 豆包（办公模式）· 2026-12-15：图片待办的预览（缩略图 + 应用内大图预览窗）
    "$ROOT/Sources/FDIdle.swift"
    "$ROOT/Sources/FDTodoClock.swift" # 豆包（办公模式）· 2026-12-11：待办倒计时
    "$ROOT/Sources/FDTodoDone.swift"  # 豆包（办公模式）· 2026-12-11：完成时问处理结论 + 到点没处理自动清理
    "$ROOT/Sources/FDHotkeys.swift"   # 豆包（办公模式）· 2026-12-11：可配置全局热键 + 快速存入待办
    "$ROOT/Sources/FDTheme.swift"
    "$ROOT/Sources/FDWeekly.swift"
    "$ROOT/Sources/FDTutor.swift"
    "$ROOT/Sources/FDProfile.swift"   # 豆包（办公模式）· 2026-12-09：用户画像（12-10 起只留数据层，画像由飞书登录识别生成）
    "$ROOT/Sources/FDLark.swift"      # 豆包（办公模式）· 2026-12-10：飞书接入层（lark-cli 封装 / 状态 / 身份）
    "$ROOT/Sources/FDBrowser.swift"   # 豆包（办公模式）· 2026-12-16：无头浏览器接入层（CDP 客户端 / 找 Chrome / 起浏览器）
    "$ROOT/Sources/FDBrowserLark.swift" # 豆包（办公模式）· 2026-12-16：飞书网页版多维表格通道（读接口 + 记录面板写入），不弹授权窗
    "$ROOT/Sources/FDLarkRole.swift"  # 豆包（办公模式）· 2026-12-10：岗位识别与推荐
    "$ROOT/Sources/FDLarkTodos.swift" # 豆包（办公模式）· 2026-12-10：待办 ↔ 多维表格双向同步
    "$ROOT/Sources/FDLarkInbox.swift" # 豆包（办公模式）· 2026-12-11：飞书 @我 / 私聊 → 待办（只存本地）
    "$ROOT/Sources/FDLarkClues.swift" # 豆包（办公模式）· 2026-12-11：归位推演的飞书线索（相关文件 / 相似聊天记录）
    "$ROOT/Sources/FDLarkAbsorb.swift" # 豆包（办公模式）· 2026-12-10：飞书消息吸收 + FAQ 反哺
    "$ROOT/Sources/FDLarkWindow.swift" # 豆包（办公模式）· 2026-12-10：飞书面板
    "$ROOT/Sources/MPCustomer.swift"  # 豆包（办公模式）· 2026-12-09：客户项目归纳 + 左侧信息面板
    "$ROOT/Sources/MPDashboard.swift"  # 豆包（办公模式）· 2026-12-17：知识库页看板风（调色板 / 三栏 / 进度百分比 / 近 7 天趋势 / 日期面板）
    "$ROOT/Sources/MPHorizon.swift"   # 豆包（办公模式）· 2026-12-09：知识库页 Event Horizon 主题 / 自绘列表 / 宇宙视图
    "$ROOT/Sources/MPHorizonGraph.swift"  # 豆包（办公模式）· 2026-12-09：知识库页图谱画布
    "$ROOT/Sources/MPCustomerEdit.swift"  # 豆包（办公模式）· 2026-12-09：客户信息补录卡片 + 写回知识库
    "$ROOT/Sources/OverlayWindow.swift"
    "$ROOT/Sources/NowPlayingMonitor.swift"
    "$ROOT/Sources/AppDelegate.swift"
    "$ROOT/Sources/main.swift"
)

COMMON_FLAGS=(
    -swift-version 5
    -Osize
    -framework AppKit
    -framework CoreGraphics
    -framework QuartzCore
    -framework IOKit
    -framework CoreAudio
    -framework AVFoundation
    -framework GameController
    -framework ApplicationServices
    -framework Carbon
)

TMP_BIN_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_BIN_DIR"' EXIT

echo "==> Compiling arm64 slice (macOS 11.0+)..."
swiftc "${COMMON_FLAGS[@]}" -target arm64-apple-macos11.0 "${SWIFT_SOURCES[@]}" -o "$TMP_BIN_DIR/${APP_NAME}_arm64"

echo "==> Compiling x86_64 (Intel) slice (macOS 11.0+)..."
swiftc "${COMMON_FLAGS[@]}" -target x86_64-apple-macos11.0 "${SWIFT_SOURCES[@]}" -o "$TMP_BIN_DIR/${APP_NAME}_x86_64"

echo "==> Creating Universal binary (arm64 + x86_64)..."
lipo -create "$TMP_BIN_DIR/${APP_NAME}_arm64" "$TMP_BIN_DIR/${APP_NAME}_x86_64" -output "$MACOS_DIR/$APP_NAME"
strip -x "$MACOS_DIR/$APP_NAME"
lipo -info "$MACOS_DIR/$APP_NAME"

# Now Playing reader (third_party/mediaremote-adapter, BSD-3). /usr/bin/perl loads the
# framework, which still reads MediaRemote on macOS 15.4+. The app also checks its
# music-player list, so it still works when the adapter doesn't.
MRA_SRC="$ROOT/third_party/mediaremote-adapter"
MRA_BUILD="$TMP_BIN_DIR/mediaremote-adapter"
FRAMEWORKS_DIR="$CONTENTS/Frameworks"
if ! command -v cmake >/dev/null 2>&1; then
    echo "[ERROR] cmake is required to build the Now Playing adapter (brew install cmake)." >&2
    exit 1
fi
echo "==> Building MediaRemoteAdapter (universal, macOS 11.0+)..."
cmake -S "$MRA_SRC" -B "$MRA_BUILD" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 >/dev/null
cmake --build "$MRA_BUILD" -j 4 >/dev/null
rm -rf "$FRAMEWORKS_DIR/MediaRemoteAdapter.framework"
mkdir -p "$FRAMEWORKS_DIR"
cp -R "$MRA_BUILD/MediaRemoteAdapter.framework" "$FRAMEWORKS_DIR/"
cp "$MRA_BUILD/MediaRemoteAdapterTestClient" "$MACOS_DIR/"
cp "$MRA_SRC/bin/mediaremote-adapter.pl" "$RES_DIR/"
cp "$MRA_SRC/LICENSE" "$RES_DIR/mediaremote-adapter-LICENSE.txt"  # BSD-3: notice ships with the binaries

# Keep a consistent signing identity across builds so macOS can match privacy grants.
# Switching identities can require granting Input Monitoring again. Order of preference:
#   1. $KUROCAT_SIGN_IDENTITY (CI imports the shared certificate and sets this)
#   2. Developer ID Application / Apple Development certificate in the keychain
#   3. Self-signed "KuroCat Code Signing" certificate (create once: scripts/create-macos-signing-cert.sh)
#   4. Ad-hoc (last resort — permission will be lost on every update)
SIGN_IDENTITY="${KUROCAT_SIGN_IDENTITY:-}"
if [ -z "$SIGN_IDENTITY" ]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/{print $2; exit}')"
fi
if [ -z "$SIGN_IDENTITY" ]; then
    # Prefer the long-lived shared "KuroCat Code Signing" cert (matches CI so permissions survive updates)
    if security find-identity -p codesigning 2>/dev/null | grep -q '"KuroCat Code Signing"'; then
        SIGN_IDENTITY="KuroCat Code Signing"
    fi
fi
if [ -z "$SIGN_IDENTITY" ]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/{print $2; exit}')"
fi

# Sign nested code first with its own identifier, then the app itself. (`--deep` with
# `--identifier` would stamp com.chanke.kurocat onto the nested framework too.)
sign_bundle() {
    local identity="$1"
    codesign --force --sign "$identity" "$FRAMEWORKS_DIR/MediaRemoteAdapter.framework"
    codesign --force --sign "$identity" --identifier "com.chanke.kurocat.mediaremote-testclient" \
        "$MACOS_DIR/MediaRemoteAdapterTestClient"
    codesign --force --sign "$identity" --identifier "com.chanke.kurocat" "$APP_BUNDLE"
}

if [ -n "$SIGN_IDENTITY" ]; then
    echo "==> Signing with stable certificate: $SIGN_IDENTITY"
    sign_bundle "$SIGN_IDENTITY"
else
    echo "==> WARNING: no stable signing certificate found — signing ad-hoc." >&2
    echo "    Users will have to re-enable Input Monitoring after EVERY update." >&2
    echo "    Run scripts/create-macos-signing-cert.sh once to fix this." >&2
    if [ -n "${KUROCAT_REQUIRE_STABLE_SIGNATURE:-}" ]; then
        echo "[ERROR] KUROCAT_REQUIRE_STABLE_SIGNATURE is set: refusing to ship an ad-hoc build." >&2
        exit 1
    fi
    sign_bundle -
fi
echo "==> Designated requirement (what macOS uses to recognise KuroCat across updates):"
codesign -d -r- "$APP_BUNDLE" 2>&1 | grep -i designated || true

echo "==> Built successfully: $APP_BUNDLE"
