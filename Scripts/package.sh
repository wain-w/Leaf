#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Run ./Scripts/test.sh --universal first. Package exactly the tested bundle.
app="$PWD/build/Leaf.app"
ext="$app/Contents/PlugIns/LeafPreview.appex"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
for plist in Sources/App/Info.plist "$ext/Contents/Info.plist"; do
    test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$version"
done
for bin in "$app/Contents/MacOS/"{Leaf,pandoc} "$ext/Contents/MacOS/LeafPreview"; do
    lipo "$bin" -verify_arch arm64 x86_64
done
codesign --verify --deep --strict --all-architectures "$app"
stage=$(mktemp -d "$PWD/build/.package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/volume"
ditto --noextattr --noqtn "$app" "$stage/volume/Leaf.app"
ln -s /Applications "$stage/volume/Applications"
cat > "$stage/volume/安装说明.txt" <<EOF
Leaf $version · macOS 14 及以上 · Apple 芯片和 Intel Mac

1. 更新前先保存文档并按 ⌘Q 退出旧版 Leaf。
2. 将 Leaf.app 拖入旁边的 Applications（应用程序）文件夹。
3. 推出磁盘映像，从「应用程序」打开 Leaf。

Markdown 预览已内置 Pandoc，无需单独安装或联网下载。
Pandoc 的版权、许可及对应源码位于 Leaf.app/Contents/Resources/Pandoc。

本版本使用本机临时签名，未经 Apple 公证，首次启动可能受系统限制。
请先核对下载来源和 Release 页的 SHA-256，遇到开发者验证提示可参阅
https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac

下载与校验   https://github.com/wain-w/Leaf/releases/tag/v$version
使用指南     https://github.com/wain-w/Leaf#readme
EOF
image="build/Leaf-$version-universal.dmg"
hdiutil create -volname "Leaf $version" -srcfolder "$stage/volume" -fs HFS+ \
    -format UDZO -imagekey zlib-level=9 "$stage/Leaf.dmg"
hdiutil verify "$stage/Leaf.dmg"
mv "$stage/Leaf.dmg" "$image"
shasum -a 256 "$image"
