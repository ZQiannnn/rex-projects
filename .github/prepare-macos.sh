#!/bin/bash
# Export a verified runtime and font for build.sh on a clean GitHub runner.
set -euo pipefail
cd "$(dirname "$0")/.."
case "$(uname -m)" in
  arm64) cpu=aarch64; sha=0ca15f5e36c813da0d63c61acd85ff7a27dabd222eaba961e1f2dfca426ed669 ;;
  x86_64) cpu=x86_64; sha=bfbadfd5a642d44a1a2b75f4135dd910d62a44a254355818ea47b5dc35ceaf3a ;;
  *) exit 1 ;;
esac
dir="$PWD/.build/deps/$cpu"
mkdir -p "$dir/font"
cd "$dir"
download() {
  local url=$1 name=$2 hash=$3
  if ! echo "$hash  $name" | shasum -a 256 -c - >/dev/null 2>&1; then
    curl -fsSL --retry 3 "$url" -o "$name.tmp"
    echo "$hash  $name.tmp" | shasum -a 256 -c -
    mv "$name.tmp" "$name"
  fi
}
download "https://github.com/astral-sh/python-build-standalone/releases/download/20251205/cpython-3.12.12%2B20251205-$cpu-apple-darwin-install_only_stripped.tar.gz" python.tar.gz "$sha"
tar xzf python.tar.gz
download 'https://github.com/subframe7536/maple-font/releases/download/v7.9/MapleMono-NF-CN.zip' font.zip af913b6322905348b3f50e4397fedc35b3a880db5effcce7969003051dcd3e94
unzip -oqj font.zip 'MapleMono-NF-CN-Regular.ttf' 'LICENSE.txt' -d font
test -x python/bin/python3.12 && test -s font/MapleMono-NF-CN-Regular.ttf
printf 'REX_PYTHON_ROOT=%s/python\nREX_MAPLE_DIR=%s/font\n' "$dir" "$dir" > paths.env
if [[ -n "${GITHUB_ENV:-}" ]]; then cat paths.env >> "$GITHUB_ENV"; fi
printf 'export REX_PYTHON_ROOT=%q\nexport REX_MAPLE_DIR=%q\n' "$dir/python" "$dir/font" > ../paths.env
echo "Local build environment ready in .build/deps/paths.env"
