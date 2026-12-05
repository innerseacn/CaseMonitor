#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

APP="CaseMonitor.app"
# 默认 ad-hoc 签名；需要跨版本保留系统授权时，用自签名/开发证书：
#   SIGN_IDENTITY="CaseMonitor Signing" ./build.sh
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -parse-as-library -o "$APP/Contents/MacOS/CaseMonitor" main.swift \
  -framework SwiftUI -framework AppKit -framework Carbon -framework LocalAuthentication -framework CoreWLAN -framework UserNotifications

cp Info.plist "$APP/Contents/"

# 必须拷完 Info.plist 再整包签名，否则签名不覆盖 Info.plist，TCC 无法识别该 App
codesign --force --sign "$SIGN_IDENTITY" --identifier com.user.casemonitor "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "✅ CaseMonitor.app 已生成并签名（${SIGN_IDENTITY}）"
