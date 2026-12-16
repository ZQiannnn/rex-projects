#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p .build/ghost
cd .build/ghost
wrapper=b18e91f82e56824adbea4c8c924a0291fd251b29
display=dbe72cc026bed8996c3a0c01f1ad12720770afbd
artifact=a80aeef0fe520f19d394a0cb692ec02070e7a63987d6fc3305d7bb1ca6dc97aa
stamp="$wrapper-$display-$artifact"
[[ -f native/.revision && "$(<native/.revision)" == "$stamp" ]] && exit 0

fetch_verified() {
  local name="$1" url="$2" digest="$3"
  if [[ ! -f "$name" || "$(shasum -a 256 "$name" | cut -d' ' -f1)" != "$digest" ]]; then
    curl -fLsS --retry 3 "$url" -o "$name.tmp"
    echo "$digest  $name.tmp" | shasum -a 256 -c -
    mv "$name.tmp" "$name"
  fi
}
fetch_verified "$wrapper.tgz" "https://codeload.github.com/Lakr233/libghostty-spm/tar.gz/$wrapper" 2de968e9192f81a2f8a240c2b4a1e83e8e3f68bf36d3914b1ebaf6aef1464665
fetch_verified "$display.tgz" "https://codeload.github.com/Lakr233/DisplayLink/tar.gz/$display" 340ab59cc9c95793af9ee5a626e855e34926b71227befa9054aeb62c8c670dc1
fetch_verified spm.zip https://github.com/Lakr233/libghostty-spm/releases/download/upstream.e92100b9874c/GhosttyKit.xcframework.zip "$artifact"
tmp=$(mktemp -d ./native.XXXXXXXX)
mkdir "$tmp"/{libghostty-spm,DisplayLink}
tar -xzf "$wrapper.tgz" --strip-components=1 -C "$tmp/libghostty-spm"
tar -xzf "$display.tgz" --strip-components=1 -C "$tmp/DisplayLink"
unzip -oq spm.zip -d "$tmp/libghostty-spm"
# Use the verified local copies so SwiftPM doesn't download the framework again.
sed -i '' -e 's|.package(url: .*DisplayLink.git".*|.package(path: "../DisplayLink"),|' \
  -e 's|url: .*GhosttyKit.xcframework.zip".*|path: "GhosttyKit.xcframework"|' \
  -e '/checksum:/d' "$tmp/libghostty-spm/Package.swift"
echo "$stamp" > "$tmp/.revision"
if [[ -d native ]]; then mv native "$tmp.old"; fi
mv "$tmp" native
