#!/bin/bash
# Creates a self-signed "Lineright Local Signing" code-signing certificate in the login keychain,
# once per Mac. build-app.sh signs with it when there is no "Apple Development" identity, so the
# Accessibility grant survives rebuilds (ad-hoc signatures change with every build).
set -euo pipefail

NAME="Lineright Local Signing"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
    echo "\"$NAME\" already exists."; exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 3650 -config "$TMP/cert.cnf" 2>/dev/null
PASS="$(openssl rand -hex 16)"
# SHA-1/3DES: the only PKCS#12 encryption `security import` reads.
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" -out "$TMP/id.p12" \
    -passout "pass:$PASS" -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1
security import "$TMP/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign
echo "Created \"$NAME\". Rebuild with scripts/build-app.sh, then turn Lineright on once more in"
echo "System Settings > Privacy & Security > Accessibility."
