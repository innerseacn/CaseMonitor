#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

APP="CaseMonitor.app"
# 默认用本地自签名证书，TCC 授权可跨重编保留；
# 证书不存在时回退 ad-hoc（重编后需要在系统设置里重新授权）：
#   SIGN_IDENTITY="CaseMonitor Signing" ./build.sh
SIGN_IDENTITY="${SIGN_IDENTITY:-CaseMonitor Signing}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -parse-as-library -o "$APP/Contents/MacOS/CaseMonitor" main.swift \
  -framework SwiftUI -framework AppKit -framework Carbon -framework LocalAuthentication -framework CoreWLAN -framework UserNotifications

cp Info.plist "$APP/Contents/"

# 必须拷完 Info.plist 再整包签名，否则签名不覆盖 Info.plist，TCC 无法识别该 App
if ! codesign --force --sign "$SIGN_IDENTITY" --identifier com.user.casemonitor "$APP" 2>/dev/null; then
  echo "⚠️ 未找到「${SIGN_IDENTITY}」，回退 ad-hoc（重编后需重新授权）"
  SIGN_IDENTITY="-"
  codesign --force --sign "-" --identifier com.user.casemonitor "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"
echo "✅ CaseMonitor.app 已生成并签名（${SIGN_IDENTITY}）"
