#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN_DIR="${ROOT_DIR}/.build/lint-tools/bin"
MODULE_CACHE_DIR="${ROOT_DIR}/.build/module-cache"

mkdir -p "${MODULE_CACHE_DIR}"
export CLANG_MODULE_CACHE_PATH="${MODULE_CACHE_DIR}"
export SWIFTPM_MODULECACHE_OVERRIDE="${MODULE_CACHE_DIR}"

ACTIVE_SWIFT_PATHS=(
  "${ROOT_DIR}/Sources/CodexBar"
  "${ROOT_DIR}/Sources/CodexBarCore"
  "${ROOT_DIR}/Sources/CodexBarWidget"
  "${ROOT_DIR}/Tests/CodexBarTests"
)

ensure_swiftformat() {
  "${ROOT_DIR}/Scripts/install_lint_tools.sh" swiftformat
}

ensure_swiftlint() {
  "${ROOT_DIR}/Scripts/install_lint_tools.sh" swiftlint
}

check_shell_scripts() {
  local script
  for script in \
    "${ROOT_DIR}/Scripts/package_app.sh" \
    "${ROOT_DIR}/Scripts/compile_and_run.sh" \
    "${ROOT_DIR}/Scripts/test.sh" \
    "${ROOT_DIR}/Scripts/build_widget.sh" \
    "${ROOT_DIR}/Scripts/version.sh" \
    "${ROOT_DIR}/Scripts/lint.sh"
  do
    bash -n "${script}"
  done
  echo "Active shell scripts OK."
}

check_manifest() {
  (
    cd "${ROOT_DIR}"
    swift package --disable-sandbox dump-package >/dev/null
  )
  "${ROOT_DIR}/Scripts/regenerate-codex-parser-hash.sh" --check
}

check_lite_packaging_contract() {
  local package_script="${ROOT_DIR}/Scripts/package_app.sh"
  local widget_project="${ROOT_DIR}/WidgetExtension/CodexBarWidgetExtension.xcodeproj/project.pbxproj"

  grep -Fq 'LSUIElement</key><true' "${package_script}"
  grep -Fq 'com.apple.security.application-groups' "${package_script}"
  grep -Fq 'CodexBarWidget.appex' "${package_script}"
  grep -Fq 'build_widget.sh' "${package_script}"
  grep -Fq 'xcodebuild' "${ROOT_DIR}/Scripts/build_widget.sh"
  grep -Fq 'codesign --verify' "${package_script}"
  grep -Fq 'StaticConfiguration' "${ROOT_DIR}/Sources/CodexBarWidget/CodexBarWidgetBundle.swift"
  grep -Fq 'CFBundleDisplayName: Codex 额度' "${ROOT_DIR}/WidgetExtension/project.yml"

  if grep -Eq 'CodexBarCLI|CodexBarClaude|Sparkle\.framework|KeyboardShortcuts' "${package_script}"; then
    echo "ERROR: Lite packaging script still references a removed component." >&2
    return 1
  fi
  if grep -Fq 'swift build --disable-sandbox -c release --target CodexBarWidget' "${package_script}"; then
    echo "ERROR: Widget extension must be built by Xcode so App Intents metadata is generated." >&2
    return 1
  fi
  if grep -Eq 'BurnDownWidget|CombinedBurnDown' "${widget_project}"; then
    echo "ERROR: Widget Xcode project still compiles a removed widget source." >&2
    return 1
  fi
  if grep -Eq 'AppIntentConfiguration|ProviderSelectionIntent' \
    "${ROOT_DIR}/Sources/CodexBarWidget/CodexBarWidgetBundle.swift" \
    "${ROOT_DIR}/Sources/CodexBarWidget/CodexBarWidgetProvider.swift"
  then
    echo "ERROR: Single-provider widget must use StaticConfiguration." >&2
    return 1
  fi
}

run_swiftformat_lint() {
  ensure_swiftformat
  "${BIN_DIR}/swiftformat" "${ACTIVE_SWIFT_PATHS[@]}" --lint
}

run_swiftlint() {
  ensure_swiftlint
  (
    cd "${ROOT_DIR}"
    "${BIN_DIR}/swiftlint" lint --strict --no-cache
  )
}

cmd="${1:-lint}"

case "${cmd}" in
  lint)
    check_shell_scripts
    check_manifest
    check_lite_packaging_contract
    run_swiftformat_lint
    run_swiftlint
    ;;
  format)
    ensure_swiftformat
    "${BIN_DIR}/swiftformat" "${ACTIVE_SWIFT_PATHS[@]}"
    ;;
  *)
    printf 'Usage: %s [lint|format]\n' "$(basename "$0")" >&2
    exit 2
    ;;
esac
