#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -x /usr/local/bin/pandoc && ! -x /opt/homebrew/bin/pandoc ]]; then
    echo '需要本机 Pandoc 才能测试 Markdown 渲染。' >&2
    exit 1
fi
./Scripts/build.sh
dir=$(mktemp -d "$PWD/build/.tests.XXXXXXXX")
trap 'rm -rf "$dir"' EXIT
ln -s "$PWD/build/Leaf.app/Contents/Resources/Web" "$dir/Web"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14" \
    Sources/{Editor,FileManager,Navigation,Preview,UI}/*.swift \
    QuickLook/Provider.swift Tests/*.swift -o "$dir/LeafTests"
"$dir/LeafTests"
