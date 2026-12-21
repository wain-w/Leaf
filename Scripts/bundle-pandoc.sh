#!/bin/bash
set -euo pipefail
# Called from build.sh with the staging directory and the requested architectures.
stage=$1
shift
version=3.6.3
cache="$PWD/build/pandoc"
dest="$stage/Leaf.app/Contents"
resources="$dest/Resources/Pandoc"
mkdir -p "$cache" "$resources"

fetch() {
    local file=$1 url=$2 sha=$3
    if [[ ! -f "$cache/$file" ]]; then
        curl -fLsS --proto '=https' --retry 2 --max-time 300 "$url" -o "$stage/$file"
        (cd "$stage" && echo "$sha  $file" | shasum -a 256 -c -)
        mv "$stage/$file" "$cache/$file"
    else
        (cd "$cache" && echo "$sha  $file" | shasum -a 256 -c -)
    fi
}

# Include the matching source archive, copyright notices and GPL alongside the CLI.
sourceFile="pandoc-$version-source.tar.gz"
fetch "$sourceFile" "https://codeload.github.com/jgm/pandoc/tar.gz/refs/tags/$version" \
    5e5d78b79f86454cb542246d318682f26e0959e8f1aa068b3645832f8d5ed170
cp "$cache/$sourceFile" "$resources/"
tar -xzf "$resources/$sourceFile" -C "$resources" --strip-components 1 \
    "pandoc-$version/COPYING.md" "pandoc-$version/COPYRIGHT"

bins=()
for arch in "$@"; do
    case "$arch" in
        arm64) sha=1d76cd76b703ff758f90f6929bd5f634bc50fc76ad375a9d19a5d365cd8233fc ;;
        x86_64) sha=cf6b8543d04f4162ebe4e3b1ff006018ea395eb3ed8fc97b880d760e3be0a1a9 ;;
        *) exit 1 ;;
    esac
    file="pandoc-$version-$arch-macOS.zip"
    fetch "$file" "https://github.com/jgm/pandoc/releases/download/$version/$file" "$sha"
    bin="$stage/pandoc-$arch"
    unzip -p "$cache/$file" "pandoc-$version-$arch/bin/pandoc" > "$bin"
    chmod 755 "$bin"
    bins+=("$bin")
done
lipo -create "${bins[@]}" -output "$dest/MacOS/pandoc"
codesign --verify --strict --all-architectures "$dest/MacOS/pandoc"
