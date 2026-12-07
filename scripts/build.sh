#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
destination="${1:-"$project/dist"}"
mkdir -p "$destination"
destination="$(cd "$destination" && pwd)"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT
app="$build_dir/Lock In.app"

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$project/Resources/Info.plist" "$app/Contents/Info.plist"
cp "$project/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
for arch in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -O -warnings-as-errors \
        -sdk "$sdk" -target "$arch-apple-macos14.0" \
        -module-cache-path "$build_dir/cache-$arch" \
        "$project"/Sources/*.swift -o "$build_dir/LockIn-$arch"
done
xcrun lipo -create "$build_dir/LockIn-arm64" "$build_dir/LockIn-x86_64" \
    -output "$app/Contents/MacOS/LockIn"
codesign --force --sign - --options runtime "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" "$destination/Lock-In-macOS.zip"
printf '%s\n' "$destination/Lock-In-macOS.zip"
