#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
stage=$(mktemp -d "$PWD/build/.compile.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Leaf.app"
out="$app/Contents"
ext="$out/PlugIns/LeafPreview.appex"
archs=("$(uname -m)")
if [[ ${1:-} == --universal ]]; then archs=(arm64 x86_64); fi
mkdir -p "$out/MacOS" "$out/Resources/Web" "$ext/Contents/MacOS"
./Scripts/bundle-pandoc.sh "$stage" "${archs[@]}"
for arch in "${archs[@]}"; do
    target="$arch-apple-macos14"
    swiftc -target "$target" -O -application-extension -parse-as-library \
        -Xlinker -e -Xlinker _NSExtensionMain -module-name LeafPreview \
        QuickLook/Provider.swift Sources/Preview/Style.swift -o "$stage/LeafPreview-$arch"
    swiftc -swift-version 5 -target "$target" -O Sources/*/*.swift -o "$stage/Leaf-$arch"
done
lipo -create "$stage"/LeafPreview-* -output "$ext/Contents/MacOS/LeafPreview"
lipo -create "$stage"/Leaf-* -output "$out/MacOS/Leaf"
cp QuickLook/Info.plist "$ext/Contents/"
codesign --force --sign - --entitlements QuickLook/Entitlements.plist "$ext"
cp Sources/App/Info.plist "$out/"
cp Resources/Leaf.icns "$out/Resources/"
ditto Resources/示例笔记 "$out/Resources/示例笔记"
cp Resources/Web/leaf.js ThirdParty/Mermaid/{mermaid.min.js,Mermaid-LICENSE.txt} "$out/Resources/Web/"
plutil -lint "$out/Info.plist" "$ext/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --all-architectures --deep --strict "$app"
if [[ -e build/Leaf.app ]]; then
    mv build/Leaf.app "$stage/old.app"
fi
mv "$app" build/Leaf.app
echo "构建完成  $PWD/build/Leaf.app"
