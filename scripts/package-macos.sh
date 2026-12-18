#!/usr/bin/env bash
# KuroCat macOS 一键安装包打包脚本（豆包（办公模式）· 2026-12-18）
#
# 产出：dist/KuroCat-<版本>-macos.dmg
#   里面包含：KuroCat.app（universal：arm64 + x86_64）、Applications 快捷方式、
#   「① 双击安装 KuroCat.command」一键安装脚本、安装说明.txt。
#
# 背景：本机只有 Apple Development 证书、没有 Developer ID，无法做公证；
# 新机器直接双击从网上下载的 app 会被 Gatekeeper 拦。安装脚本会在拷贝后
# 主动清掉 com.apple.quarantine 隔离属性，实现双击安装、装上就能启动。
#
# 用法：
#   bash scripts/package-macos.sh            # 直接打包已构建好的 KuroCat.app
#   bash scripts/package-macos.sh --build    # 先跑 ./build.sh 再打包
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/KuroCat.app"

if [ "${1:-}" = "--build" ]; then
    echo "==> 先执行正式构建"
    PATH="/opt/homebrew/bin:$PATH" "$ROOT/build.sh"
fi

if [ ! -d "$APP" ]; then
    echo "[ERROR] 找不到 $APP，请先运行 ./build.sh（或加 --build 参数）" >&2
    exit 1
fi

# 打包前先确认签名完整（嵌套 framework 也要过）
codesign --verify --deep --strict "$APP" >/dev/null
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
DMG_NAME="KuroCat-${VERSION}-macos"
DIST_DIR="$ROOT/dist"
mkdir -p "$DIST_DIR"

WORK="$(mktemp -d /tmp/kc_pkg.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/$DMG_NAME"
mkdir -p "$STAGE"

# 1. app 本体：ditto 保留符号链接与扩展属性，签名不被破坏
ditto "$APP" "$STAGE/KuroCat.app"

# 2. 应用程序文件夹快捷方式（也可以手动拖进去安装）
ln -s /Applications "$STAGE/Applications"

# 3. 一键安装脚本
cat > "$STAGE/① 双击安装 KuroCat.command" <<'COMMAND'
#!/bin/bash
# KuroCat 一键安装：复制到 /Applications → 清下载隔离 → 启动
set -u
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
TARGET="/Applications/KuroCat.app"

echo "=============================================="
echo "  KuroCat 一键安装"
echo "=============================================="

echo "→ 退出正在运行的旧版本（如果有）"
osascript -e 'tell application id "com.chanke.kurocat" to quit' >/dev/null 2>&1 || true

echo "→ 复制 KuroCat.app 到 /Applications"
if [ -d "$TARGET" ]; then
    rm -rf "$TARGET"
fi
ditto "$SRC_DIR/KuroCat.app" "$TARGET"

# 本包没有 Apple 公证：去掉隔离属性，否则首次双击会被 Gatekeeper 拦下
echo "→ 清除下载隔离标记"
xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true

echo "→ 启动 KuroCat"
open "$TARGET"

echo ""
echo "安装完成。KuroCat 是菜单栏应用（不占 Dock），猫猫会出现在桌面上。"
echo "首次使用请按系统提示，在「系统设置 → 隐私与安全性」里授予输入监控等权限。"
echo "3 秒后自动关闭本窗口……"
sleep 3
COMMAND
chmod 755 "$STAGE/① 双击安装 KuroCat.command"

# 4. 安装说明
cat > "$STAGE/安装说明.txt" <<README
KuroCat ${VERSION}（build ${BUILD}）macOS 安装说明
==================================================

【系统要求】macOS 11.0 或更高版本；Apple 芯片（M 系列）和 Intel 芯片都支持。

【推荐装法：双击安装】
1. 打开本磁盘映像（.dmg）。
2. 双击「① 双击安装 KuroCat.command」。
   - 如果系统提示“无法打开，因为无法验证开发者”：右键点这个脚本 →「打开」→ 再点「打开」，只需这一次。
3. 脚本会自动把 KuroCat.app 装到「应用程序」、清除下载隔离并启动。

【手动装法】
1. 把 KuroCat.app 拖到旁边的 Applications（应用程序）文件夹。
2. 首次打开若被拦：在「应用程序」里右键 KuroCat.app →「打开」→ 再点「打开」；
   或到「系统设置 → 隐私与安全性」底部点「仍要打开」。

【首次运行】
- KuroCat 是菜单栏应用，启动后猫猫出现在桌面，不在 Dock 留图标。
- 按系统提示在「系统设置 → 隐私与安全性」里授予「输入监控」等权限（仅用于本地桌宠动画，不记录不上传）。
- 本机数据目录：~/.filedrop 与 ~/Library/Application Support/KuroCat，全新安装会自动创建。

【为什么需要右键打开一次？】
本程序用 Apple Development 证书签名但没有走 Apple 公证（个人开发证书无法公证分发），
安装脚本已自动处理下载隔离；手动安装时按上面步骤放行一次即可，之后可正常双击启动。
README

# 5. 打成只读压缩 DMG
DMG_PATH="$DIST_DIR/$DMG_NAME.dmg"
rm -f "$DMG_PATH"
hdiutil create -volname "$DMG_NAME" -fs HFS+ -srcfolder "$STAGE" -format UDZO -imagekey zlib-level=9 -ov "$DMG_PATH" >/dev/null

# 6. 挂载回来做最终校验，然后弹出
MOUNT="$(hdiutil attach -nobrowse -readonly "$DMG_PATH" | grep '/Volumes/' | awk -F'\t' '{print $NF}' | head -1)"
codesign --verify --deep --strict "$MOUNT/KuroCat.app"
hdiutil detach "$MOUNT" >/dev/null

shasum -a 256 "$DMG_PATH" | tee "$DMG_PATH.sha256"
echo "==> 打包完成：$DMG_PATH"
ls -lh "$DMG_PATH"
