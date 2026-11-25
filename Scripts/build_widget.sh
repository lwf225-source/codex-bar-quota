#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=version.sh
source "${ROOT}/Scripts/version.sh"

WIDGET_DERIVED_DATA="${WIDGET_DERIVED_DATA:-${ROOT}/.build/xcode-widget}"
WIDGET_MODULE_CACHE="${WIDGET_MODULE_CACHE:-${ROOT}/.build/xcode-module-cache}"
CODEXBAR_WIDGET_BUNDLE_ID="${CODEXBAR_WIDGET_BUNDLE_ID:-com.steipete.codexbar.widget}"
CODEXBAR_TEAM_ID="${CODEXBAR_TEAM_ID:-Y5PE65HELJ}"

mkdir -p "${WIDGET_MODULE_CACHE}"
xcodebuild \
  -project "${ROOT}/WidgetExtension/CodexBarWidgetExtension.xcodeproj" \
  -scheme CodexBarWidgetExtension \
  -configuration Release \
  -derivedDataPath "${WIDGET_DERIVED_DATA}" \
  CODE_SIGNING_ALLOWED=NO \
  CODEXBAR_WIDGET_BUNDLE_ID="${CODEXBAR_WIDGET_BUNDLE_ID}" \
  CODEXBAR_TEAM_ID="${CODEXBAR_TEAM_ID}" \
  MARKETING_VERSION="${APP_VERSION}" \
  CURRENT_PROJECT_VERSION="${BUILD_NUMBER}" \
  CLANG_MODULE_CACHE_PATH="${WIDGET_MODULE_CACHE}" \
  clean build
