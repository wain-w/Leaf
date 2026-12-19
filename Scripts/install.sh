#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
target=/Applications/Leaf.app
if [[ -L "$target" ]] || { [[ -e "$target" ]] && [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$target/Contents/Info.plist")" != local.wuqixiang.Leaf ]]; }; then
    echo "目标路径不是本项目的应用，已停止。 " >&2
    exit 1
fi
./Scripts/test.sh
if pgrep -x Leaf >/dev/null; then
    echo '请先保存并退出正在运行的 Leaf。' >&2
    exit 1
fi
stage=$(mktemp -d /Applications/.Leaf-install.XXXXXXXX)
trap 'if [[ -d "$stage/previous" && ! -e "$target" ]]; then mv "$stage/previous" "$target"; fi; rm -rf "$stage"' EXIT
ditto build/Leaf.app "$stage/Leaf.app"
codesign --verify --deep --strict "$stage/Leaf.app"
if [[ -d "$target" ]]; then mv "$target" "$stage/previous"; fi
mv "$stage/Leaf.app" "$target"
pluginkit -a "$target/Contents/PlugIns/LeafPreview.appex"
echo "已安装 $target"
