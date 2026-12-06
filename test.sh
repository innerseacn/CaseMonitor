#!/bin/bash
# Core 里的锁状态判定、收敛计划、解锁闸门都在这个入口下测；不启动 App、不需要系统权限。
set -euo pipefail

cd "$(dirname "$0")"
swift test "$@"
