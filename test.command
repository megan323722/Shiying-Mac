#!/bin/zsh
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
swiftc -module-cache-path "$work/cache" -target arm64-apple-macosx14.0 Media.swift RedNote.swift Douyin.swift Tests.swift -o "$work/Tests"
"$work/Tests"
