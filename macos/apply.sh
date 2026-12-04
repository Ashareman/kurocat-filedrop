#!/usr/bin/env bash
# 把「文件归位」接进一个 KuroCat（macOS 版）的 clone。
#
#   git clone --branch v1.7.3 https://github.com/chanke17/KuroCat.git kurocat-mac
#   ./macos/apply.sh kurocat-mac
#   cd kurocat-mac && ./build.sh && open KuroCat.app
#
set -euo pipefail
TARGET="${1:?用法: ./macos/apply.sh /path/to/KuroCat}"
HERE="$(cd "$(dirname "$0")" && pwd)"

[ -f "$TARGET/Sources/AppDelegate.swift" ] || { echo "✗ 不是 KuroCat 的根目录" >&2; exit 1; }

# 版本检查：补丁为 v1.7.3 生成
if [ -f "$TARGET/README.md" ]; then
  V=$(grep -oE 'v1\.7\.[0-9]+' "$TARGET/README.md" | head -1 || true)
  echo "→ 目标版本 ${V:-未知}（本补丁为 v1.7.3 生成）"
fi

echo "→ 放入新增源码"
cp "$HERE"/Sources/*.swift "$TARGET/Sources/"

echo "→ 打宿主钩子补丁"
cd "$TARGET"
if git apply --check "$HERE/patches/host-hooks.patch" 2>/dev/null; then
  git apply "$HERE/patches/host-hooks.patch"
  echo "✓ 已应用"
else
  echo "⚠ 补丁无法自动应用（上游可能已改动）。需手工对照 host-hooks.patch 合并：" >&2
  echo "   - AppDelegate.swift 里初始化与菜单项" >&2
  echo "   - CatPhysics.swift 里张嘴参数" >&2
  echo "   - OverlayWindow.swift 里拖放与面板层" >&2
  echo "   - build.sh 里新增源文件列表" >&2
  exit 2
fi
echo "完成：cd $TARGET && ./build.sh"
