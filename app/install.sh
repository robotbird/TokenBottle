#!/bin/bash
# TokenBottle 安装脚本 —— 在「目标 Mac」上运行。
#
#   bash install.sh [TokenBottle.app 所在路径]     默认：脚本同目录下的 TokenBottle.app
#
# 做的事：检查 macOS 版本 → 拷到 /Applications → 修可执行权限 → 去掉隔离属性（Gatekeeper）
#        → 重新 ad-hoc 签名 → 启动。任一步失败会明文打印原因，而不是弹「无法打开」。
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${1:-$HERE/TokenBottle.app}"
BIN="Contents/MacOS/TokenBottle"
DST="${TB_DEST:-/Applications/TokenBottle.app}"

echo "▸ 检查"
[ -d "$SRC" ] || { echo "✗ 找不到 ${SRC}（请把 TokenBottle.app 放在脚本同目录，或传入路径）"; exit 1; }
[ -f "$SRC/$BIN" ] || { echo "✗ ${SRC} 里没有 $BIN，bundle 不完整（传输时可能被拆散）"; exit 1; }
VER=$(sw_vers -productVersion)
echo "  macOS ${VER}（需要 ≥ 26.0）"
if [ "${VER%%.*}" -lt 26 ]; then
  echo "✗ 系统版本过低：TokenBottle 需要 macOS 26（Tahoe）或更高"; exit 1
fi
if file "$SRC/$BIN" | grep -q x86_64; then echo "  ⚠ 二进制是 x86_64，Apple Silicon 上会走 Rosetta"; fi

echo "▸ 安装到 $DST"
if [ -d "$DST" ]; then pkill -x TokenBottle 2>/dev/null || true; rm -rf "$DST"; fi
ditto "$SRC" "$DST"

echo "▸ 修复权限 / 隔离属性 / 签名"
chmod +x "$DST/$BIN"
xattr -cr "$DST" 2>/dev/null || true
codesign --force --sign - "$DST" >/dev/null 2>&1 || echo "  ⚠ 重新签名失败（不影响运行）"
echo "  quarantine: $(xattr -p com.apple.quarantine "$DST" 2>/dev/null || echo '无')"
echo "  可执行: $(ls -l "$DST/$BIN" | awk '{print $1}')"

echo "▸ 启动"
open "$DST" && echo "✓ 已启动。若仍提示无法打开，请运行下面这行看真实错误："
echo "  $DST/$BIN"
