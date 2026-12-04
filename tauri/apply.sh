#!/usr/bin/env bash
# 把「文件归位」扩展层打进一个 qianyiai/KuroCat 的 clone。
#
#   git clone https://github.com/qianyiai/KuroCat.git kurocat-tauri
#   cd kurocat-tauri && npm ci
#   ../tauri/apply.sh .        # 或 ./apply.sh /path/to/kurocat-tauri
#   npm run tauri dev
#
set -euo pipefail

TARGET="${1:-.}"
HERE="$(cd "$(dirname "$0")" && pwd)"

if [ ! -f "$TARGET/src-tauri/Cargo.toml" ]; then
  echo "✗ $TARGET 看起来不是 qianyiai/KuroCat 的根目录" >&2
  exit 1
fi

echo "→ 复制新增文件"
mkdir -p "$TARGET/src/filedrop"
cp "$HERE"/src/filedrop/*.ts "$TARGET/src/filedrop/"
cp "$HERE"/src-tauri/src/filedrop.rs "$TARGET/src-tauri/src/"
cp "$HERE"/src-tauri/src/todo.rs "$TARGET/src-tauri/src/"

echo "→ 应用补丁（Cargo.toml / lib.rs / main.ts）"
cd "$TARGET"
if git apply --check "$HERE/patches/filedrop.patch" 2>/dev/null; then
  git apply "$HERE/patches/filedrop.patch"
  echo "✓ 补丁已应用"
else
  echo "⚠ 补丁无法自动应用（上游可能已改动）。请手动对照 patches/filedrop.patch 合并这三处：" >&2
  echo "   1. src-tauri/Cargo.toml  加 4 个依赖" >&2
  echo "   2. src-tauri/src/lib.rs  加 mod + 命令注册" >&2
  echo "   3. src/main.ts           加 import + initFileDrop()" >&2
  exit 2
fi

echo "→ 安装前端依赖（如果还没装）"
[ -d node_modules ] || npm ci

echo
echo "完成。下一步："
echo "  npm run tauri dev"
echo
echo "注意：同一个 bundle id 只能跑一个实例。"
echo "如果 /Applications 里已经装了官方 KuroCat，先退出它，否则本进程会因单实例锁直接退出。"
