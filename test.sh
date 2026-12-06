#!/bin/bash
# Core 里的锁状态口径（LockPolicy）、收敛计划、解锁闸门都在这个入口下测：
# 不启动 App，也不需要任何系统权限。
#
# 已知坑：本机只有 Command Line Tools（没有 Xcode），增量编译时 swift test 会漏掉
# TestingMacros 插件，报 "plugin for module 'TestingMacros' not found"。
# 清掉 .build 重跑一次即可，脚本已经替你做了。
set -euo pipefail

cd "$(dirname "$0")"

if ! output=$(swift test "$@" 2>&1); then
  if printf '%s' "$output" | grep -q "plugin for module 'TestingMacros' not found"; then
    echo "↻ TestingMacros 插件在增量编译里丢了，清 .build 重跑" >&2
    rm -rf .build
    swift test "$@"
    exit $?
  fi
  printf '%s\n' "$output"
  exit 1
fi

printf '%s\n' "$output"
