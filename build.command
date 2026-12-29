#!/bin/zsh
set -eu
cd "$(dirname "$0")"
bundle="build/拾影.app/Contents"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cache="$work/cache"
mkdir -p "$bundle/MacOS" "$bundle/Resources" "$work/App.iconset"
cp Info.plist "$bundle/Info.plist"
swiftc -module-cache-path "$cache" -target arm64-apple-macosx14.0 -O Media.swift RedNote.swift Douyin.swift Model.swift App.swift -o "$work/Shiying"
cp "$work/Shiying" "$bundle/MacOS/Shiying"
swiftc -module-cache-path "$cache" Icon.swift -o "$work/makeicon"
"$work/makeicon" "$work/App.iconset"
python3 iconpack.py "$work/App.iconset" "$bundle/Resources/Shiying.icns"
codesign --force --sign - "build/拾影.app"
codesign --verify --strict --verbose "build/拾影.app"
echo "构建完成 $PWD/build/拾影.app"
