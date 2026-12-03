#!/bin/sh
# Create the self-signed code-signing certificate that scripts/bundle.sh signs
# Matu.app with, in the login keychain. Run once per Mac.
#
#   scripts/make-signing-cert.sh
#
# Why: macOS privacy controls (TCC) remember a permission against the app's
# designated requirement. An ad-hoc signature's requirement is the build's
# hash, so every rebuild lost its microphone and screen-audio permissions. A
# certificate-signed build's requirement names the bundle identifier and this
# certificate, so permissions survive rebuilds, and no other app can claim
# them by copying the identifier.
#
# macOS asks for your login password once, to trust the certificate for code
# signing. The certificate never leaves this Mac and is valid for 10 years.
set -eu

NAME="Matu Local Code Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
  echo "==> \"$NAME\" already exists and is valid; nothing to do"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> create key and certificate"
cat >"$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

# A one-time password for the transfer file only; it is deleted on exit.
PASS="$(openssl rand -hex 16)"
# -legacy: the Keychain cannot read OpenSSL 3's default PKCS#12 encryption.
openssl pkcs12 -export -legacy -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$NAME" -passout "pass:$PASS" -out "$WORK/identity.p12"

echo "==> import into the login keychain (codesign may use the key)"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign

echo "==> trust it for code signing (macOS asks for your password)"
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

security find-identity -v -p codesigning | grep "\"$NAME\"" \
  || { echo "error: \"$NAME\" is not a valid signing identity" >&2; exit 1; }
echo "==> done: scripts/bundle.sh now signs with \"$NAME\""
