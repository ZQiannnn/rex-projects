#!/bin/zsh
set -eu
umask 077
dir="$HOME/Library/Application Support/Rex Projects/Signing"
pin="$dir/identity.sha1"
name="Rex Projects Local Development"
keychain="$HOME/Library/Keychains/login.keychain-db"
mkdir -p "$dir"
if [[ ! -s "$pin" ]]; then
  if [[ ${1:-} != init ]]; then
    echo "缺少固定签名，请首次运行 zsh signing.sh init。" >&2
    exit 1
  fi
  if security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
    echo "已有同名证书，请核对身份后恢复 $pin，未创建新密钥。" >&2
    exit 1
  fi
  work=$(mktemp -d "$dir/tmp.XXXXXXXX")
  trap 'rm -f "$work"/{request.cnf,key.pem,cert.pem,bundle.p12}; rmdir "$work"' EXIT
  cat > "$work/request.cnf" <<CONF
[req]
prompt=no
distinguished_name=subject
x509_extensions=code_signing
[subject]
CN=$name
[code_signing]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
subjectKeyIdentifier=hash
CONF
  /usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -days 3650 -sha256 \
    -config "$work/request.cnf" -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
  secret=$(/usr/bin/openssl rand -hex 32)
  export SIGN_TEMP_PASSWORD=$secret
  /usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/cert.pem" \
    -passout env:SIGN_TEMP_PASSWORD -out "$work/bundle.p12"
  security import "$work/bundle.p12" -k "$keychain" -T /usr/bin/codesign -f pkcs12 -P "$secret" >&2
  /usr/bin/openssl x509 -in "$work/cert.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':' > "$pin"
fi
identity=$(cat "$pin")
if [[ ! "$identity" =~ '^[0-9A-F]{40}$' ]] || ! security find-identity -p codesigning "$keychain" | grep -Fq "$identity "; then
  echo "未找到固定签名 $identity，停止构建。" >&2
  exit 1
fi
print -r -- "$identity"
