#!/bin/bash
# Skapar det självsignerade certifikatet "TScribe Signering" för kodsignering i
# inloggningsnyckelringen (avsnitt 10.2). Ett certifikat som redan finns skapas aldrig om:
# då skulle macOS fråga om inspelningsbehörigheten igen.
# Den privata nyckeln skrivs bara till en tillfällig mapp och tas bort direkt.
set -euo pipefail

NAMN="TScribe Signering"
NYCKELRING="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning "$NYCKELRING" | grep -q "\"$NAMN\""; then
  echo "Certifikatet $NAMN finns redan – skapar inget nytt."
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout nyckel.pem -out cert.pem -subj "/CN=$NAMN" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning"
/usr/bin/openssl pkcs12 -export -inkey nyckel.pem -in cert.pem -out tscribe.p12 -passout pass:tscribe
security import tscribe.p12 -k "$NYCKELRING" -P tscribe -T /usr/bin/codesign

security find-identity -p codesigning "$NYCKELRING" | grep "\"$NAMN\""
echo "Certifikatet $NAMN är skapat."
