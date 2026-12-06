#!/bin/bash
# Core 里的锁状态口径（LockPolicy）、收敛计划、解锁闸门都在这个入口下测：
# 不启动 App，也不需要任何系统权限。
#
# 已知坑：本机只有 Command Line Tools（没有 Xcode），swift test 有时会漏掉
# TestingMacros 插件，报 "plugin for module 'TestingMacros' not found"——
# 增量编译几乎必中，全新编译偶发。清掉 .build 重跑即可，脚本替你重试。
set -uo pipefail

cd "$(dirname "$0")"

attempt=0
while :; do
  attempt=$((attempt + 1))
  if output=$(swift test "$@" 2>&1); then
    printf '%s\n' "$output"
    exit 0
  fi

  if printf '%s' "$output" | grep -q "plugin for module 'TestingMacros' not found"; then
    if [ "$attempt" -lt 3 ]; then
      echo "↻ TestingMacros 插件没被加载（第 $attempt 次），清 .build 重跑" >&2
      rm -rf .build
      continue
    fi
    echo "✘ 重试 3 次仍然找不到 TestingMacros 插件，见上面的编译输出" >&2
  fi

  printf '%s\n' "$output"
  exit 1
done
