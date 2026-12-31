#!/bin/bash
# 把 App 里的 SwiftUI 视图离屏渲染成 PNG，方便在没有窗口的情况下检查动画效果。
#
#   ./Tools/render-preview.sh            # 渲染 Preview/*.png
#   ./Tools/render-preview.sh icons      # 渲染 Preview/AppIcon/*.png（App 图标源图）
#   ./Tools/render-preview.sh balance    # 渲染账户余额卡片的几种状态（走 AppKit，按钮是真实样式）
#   ./Tools/render-preview.sh lithos     # LithosAI 账期月份与本地时区的错位自检
#
# 说明：xcodebuild / swiftc 需要可写的模块缓存目录，这里统一放在项目内的 Build/ 下，
# 避免依赖系统临时目录（在某些沙盒环境下系统临时目录不可写）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

mkdir -p Build/tmp Build/modulecache Build/snapshot
export TMPDIR="$ROOT/Build/tmp"
export CLANG_MODULE_CACHE_PATH="$ROOT/Build/modulecache"

MODE="${1:-preview}"
OUT="${2:-Preview}"

# 除 App 入口（含 @main）之外的全部源码，加上快照工具的入口。
# `Support/Updater.swift` 依赖 Sparkle（SPM 二进制框架），这里用 swiftc 单独编译时没有链接它，
# 所以一并排除；视图层只通过 Binding/闭包接触更新功能，不依赖 Sparkle。
SOURCES=$(find DeepSeekStatus -name '*.swift' ! -name 'DeepSeekStatusApp.swift' ! -name 'Updater.swift' | sort)

# shellcheck disable=SC2086
swiftc \
  -O \
  -target arm64-apple-macos14.0 \
  -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
  -module-cache-path "$ROOT/Build/modulecache" \
  -o Build/snapshot/DeepSeekSnapshot \
  Tools/Snapshot/main.swift \
  $SOURCES

./Build/snapshot/DeepSeekSnapshot "$MODE" --out "$OUT"
