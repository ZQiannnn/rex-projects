#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h:h}"

# The public leaf fingerprint stays the same across versions and architectures.
identity=B10FAFC6E0C1787C5CF542B83965ED0B563A4599
requirement="=certificate leaf = H\"$identity\""
archive=${REX_RELEASE_P12:?Missing release certificate}
passphrase=${REX_RELEASE_PASSWORD:?Missing release password}
unset REX_RELEASE_P12 REX_RELEASE_PASSWORD
app=".build/Rex Projects.app"
dmg=".build/Rex-Projects-${REX_VERSION:?}-${ARCH:?}.dmg"
[[ ! -e "$app/Contents/Helpers/Rex Server.app" ]]
codesign --verify --deep --strict "$app"

work=$(mktemp -d "${RUNNER_TEMP:?}/rex-sign.XXXXXXXX")
keychain="$work/release.keychain-db"
original=()
while IFS= read -r entry; do
  [[ -z "$entry" ]] || original+=("$entry")
done < <(security list-keychains -d user | sed -E 's/^[[:space:]]*"//;s/"$//')
cleanup() {
  security list-keychains -d user -s "${original[@]}"
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  /bin/rm -f "$work/release.p12" "$keychain"
  rmdir "$work"
}
trap cleanup EXIT
keypass=$(/usr/bin/openssl rand -hex 32)
security create-keychain -p "$keypass" "$keychain"
security set-keychain-settings -lut 900 "$keychain"
security unlock-keychain -p "$keypass" "$keychain"
printf '%s' "$archive" | /usr/bin/base64 -D > "$work/release.p12"
security import "$work/release.p12" -k "$keychain" -f pkcs12 -P "$passphrase" -x -T /usr/bin/codesign
/bin/rm "$work/release.p12"
unset archive passphrase
security set-key-partition-list -S apple-tool:,apple: -k "$keypass" "$keychain" >/dev/null
unset keypass
security find-identity -p codesigning "$keychain" | grep -F "$identity" >/dev/null
# codesign also consults the user's search list for the certificate chain.
security list-keychains -d user -s "$keychain" "${original[@]}"

runtime="$app/Contents/Resources/Runtime"
for target in "$runtime/lib/libpython3.12.dylib" "$runtime/bin/python3" "$app/Contents/MacOS/rex-bridge" "$app/Contents/MacOS/rex-tailnet" "$app"; do
  codesign --force --timestamp=none --keychain "$keychain" --sign "$identity" "$target"
  codesign --verify --strict -R "$requirement" "$target"
done
codesign --verify --deep --strict -R "=identifier \"local.zqian.rex-projects\" and certificate leaf = H\"$identity\"" "$app"
REX_SIGN_IDENTITY="$identity" REX_SIGN_KEYCHAIN="$keychain" ./dmg.sh
codesign --verify --strict -R "$requirement" "$dmg"
