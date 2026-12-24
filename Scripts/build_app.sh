#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="${ROOT_DIR}/build/ProximityLock.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cd "${ROOT_DIR}"

BIN_PATH=""
if xcrun --sdk macosx --show-sdk-platform-path >/dev/null 2>&1; then
    echo "Building via SwiftPM (swift build -c release)..."
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)/ProximityLock"
else
    echo "CommandLineTools-only environment detected (no Xcode PlatformPath); building release binary with swiftc..."
    SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
    ARCH="$(uname -m)"
    BUILD_WORK="${ROOT_DIR}/.build/swiftc-release"
    rm -rf "${BUILD_WORK}"
    mkdir -p "${BUILD_WORK}"

    swiftc \
        -parse-as-library \
        -emit-module \
        -emit-object \
        -whole-module-optimization \
        -O \
        -warnings-as-errors \
        -module-name ProximityCore \
        -target "${ARCH}-apple-macosx13.0" \
        -sdk "${SDK_PATH}" \
        -emit-module-path "${BUILD_WORK}/ProximityCore.swiftmodule" \
        -o "${BUILD_WORK}/ProximityCore.o" \
        "${ROOT_DIR}"/Sources/ProximityCore/*.swift

    ar rcs "${BUILD_WORK}/libProximityCore.a" "${BUILD_WORK}/ProximityCore.o"

    swiftc \
        -O \
        -warnings-as-errors \
        -target "${ARCH}-apple-macosx13.0" \
        -sdk "${SDK_PATH}" \
        -I "${BUILD_WORK}" \
        "${BUILD_WORK}/libProximityCore.a" \
        -framework AppKit \
        -framework SwiftUI \
        -framework CoreBluetooth \
        -framework Security \
        -framework IOKit \
        -framework ApplicationServices \
        -o "${BUILD_WORK}/ProximityLock" \
        "${ROOT_DIR}"/Sources/ProximityLock/*.swift

    BIN_PATH="${BUILD_WORK}/ProximityLock"
fi

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/ProximityLock"
chmod +x "${MACOS_DIR}/ProximityLock"

if [ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]; then
    cp "${ROOT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>ProximityLock</string>
    <key>CFBundleExecutable</key>
    <string>ProximityLock</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.proximitylock.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>ProximityLock</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>ProximityLock 需要使用蓝牙扫描您绑定的 iPhone 信号强度，以在您离开时自动锁屏、回到桌前时自动解锁。</string>
    <key>NSBluetoothPeripheralUsageDescription</key>
    <string>ProximityLock 需要使用蓝牙监测您的 iPhone 距离。</string>
</dict>
</plist>
PLIST

SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "${SIGN_IDENTITY}" ]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:|Developer ID Application:/ { print $2; exit }')"
fi

if [ -n "${SIGN_IDENTITY}" ]; then
    echo "Signing with stable identity: ${SIGN_IDENTITY}"
    codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_DIR}"
else
    echo "No Apple Development / Developer ID certificate found; falling back to ad-hoc signing (-)"
    codesign --force --deep --sign - "${APP_DIR}"
fi
codesign --verify --deep --strict "${APP_DIR}"

echo "Built and signed: ${APP_DIR}"
