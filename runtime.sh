#!/bin/zsh
# Keep the app's private interpreter out of the user's shell PATH.
set -eu
resources="$1"
identity="$2"
arch=$(uname -m)
sourceDir=${REX_PYTHON_ROOT:-"$HOME/.local/share/uv/python/cpython-3.12.12-macos-$arch-none"}
fontDir=${REX_MAPLE_DIR:-"$(brew --prefix)/Caskroom/font-maple-mono-nf-cn/7.9"}
if [[ ! -x "$sourceDir/bin/python3.12" || ! -f "$fontDir/MapleMono-NF-CN-Regular.ttf" || ! -f "$fontDir/LICENSE.txt" ]]; then
  echo "请指定独立 CPython 3.12 的 REX_PYTHON_ROOT 和 Maple Mono NF CN 的 REX_MAPLE_DIR" >&2
  exit 1
fi
runtime="$resources/Runtime"
mkdir -p "$resources/Fonts" "$resources/Licenses" "$runtime/bin" "$runtime/lib/python3.12/lib-dynload"
cp -L "$fontDir/MapleMono-NF-CN-Regular.ttf" "$resources/Fonts/"
cp "$fontDir/LICENSE.txt" "$resources/Licenses/MapleMono.txt"
cp "$sourceDir/bin/python3.12" "$runtime/bin/python3"
cp "$sourceDir/lib/libpython3.12.dylib" "$runtime/lib/"
# Only the standard library, never local packages, site settings or bytecode.
rsync -a --exclude='__pycache__' --exclude='*.pyc' --exclude='site-packages' \
  --exclude='sitecustomize.py' --exclude='usercustomize.py' --exclude='config-3.12-*' \
  --exclude='lib-dynload' --exclude='tkinter' --exclude='idlelib' --exclude='ensurepip' \
  "$sourceDir/lib/python3.12/" "$runtime/lib/python3.12/"
install_name_tool -id '@rpath/libpython3.12.dylib' "$runtime/lib/libpython3.12.dylib"
for file in "$runtime/lib/libpython3.12.dylib" "$runtime/bin/python3"; do
  lipo "$file" -verify_arch "$arch"
  codesign --force --timestamp=none --sign "$identity" "$file"
done
"$runtime/bin/python3" -I -B -c 'import json, sqlite3, ssl, pathlib, sys
assert sys.prefix == sys.exec_prefix
assert pathlib.Path(sys.prefix).resolve() == pathlib.Path(sys.executable).resolve().parents[1]'
