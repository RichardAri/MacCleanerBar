#!/bin/bash
# Creates a local self-signed code-signing certificate named "MacCleanerBar Dev".
# A stable identity lets macOS remember the Full Disk Access permission across
# rebuilds. Run it once per Mac.
set -euo pipefail

NAME="MacCleanerBar Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "$NAME"; then
    echo "La identidad '$NAME' ya existe."
    exit 0
fi

if [ ! -f "$KEYCHAIN" ]; then
    echo "No encuentro $KEYCHAIN" >&2
    exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# A certificate imported without trust is not a valid signing identity, so a
# half-finished run can leave one behind. Remove it before importing again.
if security find-certificate -c "$NAME" >/dev/null 2>&1; then
    security delete-certificate -c "$NAME" >/dev/null 2>&1 || true
fi

cat > "$WORK/cert.cnf" <<EOF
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
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" >/dev/null 2>&1
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout pass:maccleaner >/dev/null 2>&1

security import "$WORK/identity.p12" -k "$KEYCHAIN" -P maccleaner -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -k "" "$KEYCHAIN" >/dev/null 2>&1 || true

# Without a trust setting macOS refuses to use the certificate for code
# signing. This only changes the user's trust settings, so it needs no admin.
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

if ! security find-identity -v -p codesigning | grep -q "$NAME"; then
    echo "El certificado '$NAME' no quedó válido. Revisa Acceso a Llaveros." >&2
    exit 1
fi

echo "Certificado '$NAME' creado. Compila con:"
echo "  CODESIGN_IDENTITY='$NAME' ./scripts/build_menubar.sh"
