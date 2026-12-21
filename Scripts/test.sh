#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/build.sh "$@"
dir=$(mktemp -d "$PWD/build/.tests.XXXXXXXX")
trap 'rm -rf "$dir"' EXIT
ln -s "$PWD/build/Leaf.app/Contents/Resources/Web" "$dir/Web"
ln -s "$PWD/build/Leaf.app/Contents/MacOS/pandoc" "$dir/pandoc"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14" \
    Sources/{Editor,FileManager,Navigation,Preview,UI}/*.swift \
    QuickLook/Provider.swift Tests/*.swift -o "$dir/LeafTests"
"$dir/LeafTests"
