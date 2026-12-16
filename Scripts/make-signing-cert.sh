#!/bin/bash
# Creates a self-signed code-signing certificate, "SnapMark Local Signing", in the login keychain.
# Signing every build with the same certificate means macOS keeps Bear Shot's Screen Recording
# permission across rebuilds. (Ad-hoc signatures change with every build.)
# The certificate is used only on this Mac, to sign Bear Shot. (It keeps its
# original SnapMark name: a new certificate would reset the Screen Recording permission.) It is not trusted for anything else.
set -euo pipefail

NAME="SnapMark Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "✓ '$NAME' already exists in the login keychain."
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT   # the private key file never outlives this script

cat > "$WORK/cert.conf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF

# macOS's own LibreSSL writes a .p12 that `security import` reads without extra flags.
OPENSSL=/usr/bin/openssl
PASS="$($OPENSSL rand -hex 16)"

$OPENSSL req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.conf" 2>/dev/null
$OPENSSL pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$NAME" -out "$WORK/identity.p12" -passout "pass:$PASS"

# -T lets codesign use the key.
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "✓ Created '$NAME' in the login keychain (valid 10 years)."
