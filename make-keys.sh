#!/bin/bash
# The owner runs this once, on his own PC:  ./make-keys.sh NEW_FOLDER
# Makes the keys for signing, and a spare update key that never goes to GitHub.
set -euo pipefail
umask 077
D=$1; [ ! -e "$D" ] || { echo "$D exists already: keys are never overwritten" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd); mkdir -p "$D/keys" "$D/spare"
pair() {  # $1 folder/name: key as pk8 and certificate, the two forms Android's tools read
    openssl genrsa -out "$D/tmp.pem" 2048 2> /dev/null
    openssl pkcs8 -topk8 -nocrypt -outform DER -in "$D/tmp.pem" -out "$D/$1.pk8"
    openssl req -new -x509 -sha256 -days 10000 -subj "/CN=x1s-rom-$(basename "$1")" -key "$D/tmp.pem" -out "$D/$1.x509.pem"
    rm "$D/tmp.pem"; }
for k in releasekey platform shared media networkstack sdk_sandbox bluetooth nfc; do pair keys/$k; done
for k in avb apex; do openssl genrsa -out "$D/keys/$k.pem" 4096 2> /dev/null; done
pair spare/spare
cp "$D/spare/spare.x509.pem" "$HERE/vendor_extra/"       # only the public half: it goes into every ROM
tar -C "$D/keys" -cJf - . | base64 -w0 > "$D/SIGNING_KEYS"
[ "$(stat -c %s "$D/SIGNING_KEYS")" -lt 48000 ] || { echo "too large for one GitHub secret" >&2; exit 1; }
cat <<T
Done. Now:
1. gh secret set SIGNING_KEYS --env signing < "$D/SIGNING_KEYS"
2. Copy $D to a USB stick. The folder "spare" must never go to GitHub.
3. Commit vendor_extra/spare.x509.pem.
T
