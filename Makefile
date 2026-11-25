SHELL := /bin/bash

.PHONY: build check format lint package release restart run start stop test

MODULE_CACHE := $(CURDIR)/.build/module-cache
export CLANG_MODULE_CACHE_PATH := $(MODULE_CACHE)
export SWIFTPM_MODULECACHE_OVERRIDE := $(MODULE_CACHE)

start run restart:
	./Scripts/compile_and_run.sh

stop:
	pkill -x CodexBar || pkill -f CodexBar.app || true

build:
	mkdir -p "$(MODULE_CACHE)"
	swift build --disable-sandbox -c release --product CodexBar
	./Scripts/build_widget.sh

test:
	./Scripts/test.sh

check lint:
	./Scripts/lint.sh lint

format:
	./Scripts/lint.sh format

package release:
	./Scripts/package_app.sh
