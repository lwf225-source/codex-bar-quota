#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${ROOT}/CodexBar.app"
RUN_TESTS=0

for arg in "$@"; do
  case "${arg}" in
  --test | -t)
    RUN_TESTS=1
    ;;
  --help | -h)
    echo "Usage: $(basename "$0") [--test]"
    exit 0
    ;;
  *)
    echo "ERROR: Unknown argument: ${arg}" >&2
    exit 2
    ;;
  esac
done

if [[ "${RUN_TESTS}" == "1" ]]; then
  echo "==> 运行测试"
  "${ROOT}/Scripts/test.sh"
fi

echo "==> 构建并打包"
"${ROOT}/Scripts/package_app.sh"

echo "==> 停止旧版 CodexBar"
pkill -x CodexBar 2>/dev/null || true
for _ in {1..20}; do
  pgrep -x CodexBar >/dev/null 2>&1 || break
  sleep 0.2
done
if pgrep -x CodexBar >/dev/null 2>&1; then
  echo "ERROR: 现有 CodexBar 未能正常退出。" >&2
  exit 1
fi

# WidgetKit 的扩展进程独立于主程序；替换 app 并不会让它卸载旧二进制。
# 必须先结束旧扩展，再由新主程序的刷新请求让系统重新启动扩展。
echo "==> 停止旧版 CodexBar 小组件"
pkill -x CodexBarWidget 2>/dev/null || true
for _ in {1..20}; do
  pgrep -x CodexBarWidget >/dev/null 2>&1 || break
  sleep 0.2
done
if pgrep -x CodexBarWidget >/dev/null 2>&1; then
  echo "ERROR: CodexBar 小组件未能退出，不能确认新版已接管。" >&2
  exit 1
fi

echo "==> 启动 ${APP}"
open -n "${APP}"
for _ in {1..15}; do
  if pgrep -x CodexBar >/dev/null 2>&1; then
    echo "OK: CodexBar 主程序正在运行；桌面小组件还需核对系统加载结果。"
    exit 0
  fi
  sleep 0.4
done

echo "ERROR: CodexBar 启动后立即退出。" >&2
exit 1
