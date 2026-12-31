#!/bin/bash
# TokenBottle 构建脚本 —— 只依赖 Command Line Tools，不需要 Xcode。
#
#   ./build.sh            构建 build/TokenBottle.app
#   ./build.sh --run      构建并启动
#   ./build.sh --bench    构建并离屏测着色器成本
#   ./build.sh --zip      构建并打包 build/TokenBottle-macOS.zip（含 install.sh，拷到别的 Mac 用）
#
# 注意：本机 CLT 的 SDKs 目录里混有残留的 MacOSX27.0.sdk（Swift 6.4 构建），
# 与 6.3.3 编译器不匹配，xcrun 默认会选到它。这里显式指定配套的 26.5 SDK。
# 装好 Xcode 后可用环境变量 SDK=... 覆盖。
set -euo pipefail
cd "$(dirname "$0")"

SDK=${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}
TARGET=${TARGET:-arm64-apple-macos26.0}
APP=build/TokenBottle.app
BIN="$APP/Contents/MacOS/TokenBottle"

if [ ! -d "$SDK" ]; then
  echo "SDK 不存在：$SDK（请用 SDK=<路径> 指定）" >&2; exit 1
fi

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Shaders"

echo "▸ swiftc 编译（-O）…"
SOURCES=$(find Sources -name '*.swift' | sort)
time swiftc -sdk "$SDK" -target "$TARGET" -parse-as-library -O \
  $SOURCES -o "$BIN" \
  -framework AppKit -framework Metal -framework MetalKit -framework QuartzCore -framework SwiftUI

cp Info.plist "$APP/Contents/Info.plist"
cp ../brand/TokenBottle.icns "$APP/Contents/Resources/"
cp Sources/Shaders/Liquid.metal "$APP/Contents/Resources/Shaders/Liquid.metal"
mkdir -p "$APP/Contents/Resources/Assets"
cp Assets/*.png "$APP/Contents/Resources/Assets/" 2>/dev/null || echo "  （无 Assets/*.png，logo 不显示）"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true   # ad-hoc 签名（链接器通常已做）

echo "✓ 构建完成：$APP"
SIZE=$(du -sh "$APP" | cut -f1); echo "  体积：$SIZE"

case "${1:-}" in
  --run)   open "$APP" ;;
  --bench) "$BIN" --bench 300 ;;
  --zip)
    # 用 ditto 打包：保留可执行位与 bundle 结构；zip 里附 install.sh 在目标机一键安装
    DIST=build/dist/TokenBottle
    rm -rf build/dist build/TokenBottle-macOS.zip
    mkdir -p "$DIST"
    ditto "$APP" "$DIST/TokenBottle.app"
    cp install.sh "$DIST/install.sh"
    cat > "$DIST/使用说明.txt" <<'TXT'
TokenBottle（macOS 26+，Apple Silicon）

1. 双击解压后得到 TokenBottle 文件夹
2. 打开「终端」，把文件夹拖进去执行：   bash TokenBottle/install.sh
   （会拷到 /Applications、修权限、去隔离属性、重签名并启动）

如果仍提示「无法打开」，在终端运行：
   /Applications/TokenBottle.app/Contents/MacOS/TokenBottle
把输出发给开发者即可定位。
TXT
    (cd build/dist && ditto -c -k --keepParent TokenBottle ../TokenBottle-macOS.zip)
    echo "✓ 已打包：build/TokenBottle-macOS.zip（$(du -sh build/TokenBottle-macOS.zip | cut -f1)）—— AirDrop / 网盘传输用这个，不要直接发 .app"
    ;;
esac
