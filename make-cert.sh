#!/bin/sh
# One-time: create a self-signed code-signing certificate "Utter Local" in the login keychain.
# Signing with a stable certificate keeps macOS permissions (Accessibility, mic) across rebuilds.
set -e
name="Utter Local"
if security find-certificate -c "$name" >/dev/null 2>&1; then
    echo "\"$name\" already exists"; exit 0
fi
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$name" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -keyout "$dir/key.pem" -out "$dir/cert.pem" 2>/dev/null
# -legacy: macOS's keychain can't read OpenSSL 3's default PKCS#12 encryption
openssl pkcs12 -export -legacy -inkey "$dir/key.pem" -in "$dir/cert.pem" \
    -name "$name" -passout pass:utter -out "$dir/id.p12"
security import "$dir/id.p12" -k ~/Library/Keychains/login.keychain-db -P utter -T /usr/bin/codesign
echo "Created \"$name\""
