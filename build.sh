#!/bin/bash
# 明唐BMS iOS 版 一键编译脚本
# 用途：在任意一台装有 Xcode 的 Mac（含云端租用的 Mac）上，把源码编译成巨魔可安装的 .tipa
# 用法：把整个 MingTangBMS_iOS 文件夹放到 Mac 上，终端执行：  bash build.sh

set -e

echo "======================================"
echo " 明唐BMS iOS 一键编译"
echo "======================================"

cd "$(dirname "$0")"

# 1. 检查 Xcode
if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "[错误] 没有找到 Xcode / xcodebuild。"
    echo "请先安装 Xcode（App Store 搜索 Xcode，或云端 Mac 一般已预装）。"
    exit 1
fi
echo "[OK] Xcode: $(xcodebuild -version | head -1)"

# 2. 检查/安装 xcodegen（用于根据 project.yml 生成工程）
if ! command -v xcodegen >/dev/null 2>&1; then
    echo "[提示] 未找到 xcodegen，尝试安装..."
    if command -v brew >/dev/null 2>&1; then
        brew install xcodegen >/dev/null 2>&1 && echo "[OK] xcodegen 已通过 brew 安装"
    else
        echo "[提示] 未找到 brew，尝试下载 xcodegen 二进制..."
        XCG_VERSION="2.9.0"
        curl -sL "https://github.com/yonaskolb/XcodeGen/releases/download/${XCG_VERSION}/xcodegen.zip" -o /tmp/xcodegen.zip
        unzip -q -o /tmp/xcodegen.zip -d /tmp/xcodegen_install
        sudo cp /tmp/xcodegen_install/xcodegen /usr/local/bin/ 2>/dev/null || cp /tmp/xcodegen_install/xcodegen ./xcodegen
        chmod +x /usr/local/bin/xcodegen 2>/dev/null || chmod +x ./xcodegen
        echo "[OK] xcodegen 已安装"
    fi
fi

# 确保 xcodegen 可调用（本地或全局）
XCG=$(command -v xcodegen || echo "./xcodegen")

# 3. 生成 Xcode 工程
echo "[1/4] 生成 Xcode 工程..."
"$XCG" generate --quiet

# 4. 编译（不签名，留给巨魔重签）
echo "[2/4] 编译中（约 1-3 分钟）..."
rm -rf build
xcodebuild \
    -project MingTangBMS.xcodeproj \
    -scheme MingTangBMS \
    -configuration Release \
    -sdk iphoneos \
    -derivedDataPath build \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    -quiet build

# 5. 打包成 .tipa
echo "[3/4] 打包 .tipa..."
APP_PATH="build/Build/Products/Release-iphoneos/MingTangBMS.app"
if [ ! -d "$APP_PATH" ]; then
    echo "[错误] 找不到编译产物: $APP_PATH"
    exit 1
fi
rm -rf Payload
mkdir -p Payload
cp -R "$APP_PATH" Payload/MingTangBMS.app
rm -f MingTangBMS.tipa
zip -q -r MingTangBMS.tipa Payload

# 6. 完成
echo "[4/4] 完成！"
echo ""
echo "======================================"
echo " 生成文件: $(pwd)/MingTangBMS.tipa"
echo " 大小: $(du -h MingTangBMS.tipa | cut -f1)"
echo "======================================"
echo ""
echo "下一步：把 MingTangBMS.tipa 传到 iPhone，"
echo "在「文件」App 里长按 → 共享 → 用 TrollStore 打开安装。"
