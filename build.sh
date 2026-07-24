#!/bin/bash
set -e
rm -rf CaseMonitor.app
mkdir -p CaseMonitor.app/Contents/MacOS
swiftc -parse-as-library -o "CaseMonitor.app/Contents/MacOS/CaseMonitor" main.swift \
  -framework SwiftUI -framework AppKit -framework Carbon -framework LocalAuthentication -framework CoreWLAN
cp Info.plist "CaseMonitor.app/Contents/"
echo "✅ CaseMonitor.app 已生成"
