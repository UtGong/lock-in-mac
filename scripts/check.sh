#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT

xcrun swiftc -swift-version 5 -warnings-as-errors \
    -module-cache-path "$build_dir/cache" \
    "$project/Sources/FocusClock.swift" "$project/Sources/InputGuard.swift" \
    "$project/Sources/FocusDesktop.swift" "$project/Sources/FocusPermission.swift" \
    "$project/Tests/FocusChecks.swift" -o "$build_dir/focus-checks"
"$build_dir/focus-checks"
