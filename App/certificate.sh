#!/bin/bash
#claude
# Legt einmalig das eigene Zertifikat an, mit dem build.sh die App signiert.
# Es bleibt auf diesem Mac und gehört nie ins Repo. Geht es verloren, lehnen alte Versionen neue Updates ab.
set -euo pipefail
folder="$HOME/Library/Application Support/SSD-Check-Signatur"
if [ -e "$folder" ]; then echo "Gibt es schon: $folder"; exit 0; fi
umask 077
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/config" <<CONFIG
[req]
distinguished_name=name
x509_extensions=usage
prompt=no
[name]
CN=SSD-Check
[usage]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CONFIG
mkdir "$work/neu"
/usr/bin/openssl rand -hex 24 > "$work/neu/passwort"
/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -days 7300 -config "$work/config" -keyout "$work/key" -out "$work/neu/zertifikat.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$work/key" -in "$work/neu/zertifikat.pem" -name SSD-Check \
    -out "$work/neu/zertifikat.p12" -passout "file:$work/neu/passwort"
mv "$work/neu" "$folder"
echo "Angelegt: $folder"
/usr/bin/openssl x509 -in "$folder/zertifikat.pem" -noout -fingerprint -sha1
