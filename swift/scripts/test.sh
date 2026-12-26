#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DEVELOPER_DIR_PATH="$(xcode-select -p)"
TEST_ARGS=(--disable-xctest --package-path "$SCRIPT_DIR/..")

# Swift Testing ships with Swift 6 Command Line Tools. Some CLT releases omit
# the Foundation overlay module, so use the core Testing framework directly.
if [[ "$DEVELOPER_DIR_PATH" == */CommandLineTools ]]; then
    FRAMEWORK_DIR="$DEVELOPER_DIR_PATH/Library/Developer/Frameworks"
    TEST_ARGS+=(-Xswiftc "-F$FRAMEWORK_DIR" -Xlinker -rpath -Xlinker "$FRAMEWORK_DIR")
    if [[ ! -d "$FRAMEWORK_DIR/_Testing_Foundation.framework/Modules" ]]; then
        TEST_ARGS+=(-Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays)
    fi
fi

exec swift test "${TEST_ARGS[@]}" "$@"
