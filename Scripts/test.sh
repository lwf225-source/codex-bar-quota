#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

MODULE_CACHE_DIR="${ROOT_DIR}/.build/module-cache"
mkdir -p "${MODULE_CACHE_DIR}"
export CLANG_MODULE_CACHE_PATH="${MODULE_CACHE_DIR}"
export SWIFTPM_MODULECACHE_OVERRIDE="${MODULE_CACHE_DIR}"

# Tests use fixtures and temporary directories. Keep the guard set as defense
# in depth if a future test adds credential code.
export CODEXBAR_SUPPRESS_TEST_KEYCHAIN_ACCESS=1

exec swift test --disable-sandbox "$@"
