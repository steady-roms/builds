#!/bin/bash
# Signs one build. Needs no source tree and no network.
#   sign.sh TARGET_FILES.zip OTATOOLS.zip KEY_FOLDER OUT_FOLDER ROM_NAME
# Free disk: about 22 GB in OUT_FOLDER.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/config.sh"
TF=$(realpath "$1") TOOLS=$(realpath "$2") K=$(realpath "$3") OUT=$(realpath -m "$4") NAME=$5
# The rented server also builds these tools. Next to the keys only the fixed copy may run.
echo "$OTATOOLS_SHA256  $TOOLS" | sha256sum -c --quiet || { echo "these are not the pinned signing tools" >&2; exit 1; }
W=$OUT/work; rm -rf "$W"; mkdir -p "$W/tmp"; export TMPDIR=$W/tmp
unzip -q "$TOOLS" -d "$W/t"; cd "$W/t"; export PATH=$W/t/bin:$PATH
mkdir -p vendor/extra; [ ! -f "$HERE/vendor_extra/spare.x509.pem" ] || cp "$HERE/vendor_extra/spare.x509.pem" vendor/extra/

info=$(unzip -p "$TF" META/misc_info.txt); args=(-o -d "$K" -k "build/make/target/product/security/nfc=$K/nfc")
for part in $(sed -n 's/^avb_\([a-z_]*\)_key_path=.*/\1/p' <<< "$info"); do
    alg=$(sed -n "s/^avb_${part}_algorithm=//p" <<< "$info")
    args+=("--avb_${part}_key" "$K/avb.pem" "--avb_${part}_algorithm" "${alg:-SHA256_RSA4096}")
done
# Android's own test keys are public, so every APEX module gets ours.
for apex in $(unzip -p "$TF" META/apexkeys.txt | grep -v 'private_key="PRESIGNED"' | sed -n 's/^name="\([^"]*\)".*/\1/p'); do
    args+=(--extra_apks "$apex=$K/releasekey" --extra_apex_payload_key "$apex=$K/apex.pem")
done
# No network from here on. GitHub's runners only allow this through sudo.
if unshare -rn true 2> /dev/null; then offline() { unshare -rn "$@"; }
else offline() { sudo unshare -n sudo -u "$(id -un)" env "PATH=$PATH" "TMPDIR=$TMPDIR" "$@"; }; fi
if offline bash -c ': > /dev/tcp/1.1.1.1/443' 2> /dev/null; then echo "the network is still on: not signing" >&2; exit 1; fi

# The signing tool would keep this finished image, which still trusts Android's public test key and not ours. Without it, the tool builds a new one.
cp "$TF" "$W/tf.zip"; zip -qd "$W/tf.zip" BOOTABLE_IMAGES/recovery.img > /dev/null || [ $? = 12 ]      # 12: it is not there
offline sign_target_files_apks -p "$W/t" "${args[@]}" "$W/tf.zip" "$W/signed.zip" > "$OUT/sign.log" 2>&1 || { tail -30 "$OUT/sign.log" >&2; exit 1; }
offline ota_from_target_files -p "$W/t" -k "$K/releasekey" --block "$W/signed.zip" "$OUT/$NAME" >> "$OUT/sign.log" 2>&1 || { tail -30 "$OUT/sign.log" >&2; exit 1; }

# Is it really ours?
check_ota_package_signature "$K/releasekey.x509.pem" "$OUT/$NAME" >> "$OUT/sign.log" 2>&1 || { echo "the ROM is not signed with our key" >&2; exit 1; }
trusted() { unzip -p "$W/signed.zip" "$1" > "$W/certs.zip" && unzip -p "$W/certs.zip"; }
for f in SYSTEM/etc/security/otacerts.zip $(unzip -Z1 "$W/signed.zip" | grep '^RECOVERY/.*otacerts.zip$'); do
    trusted "$f" > "$W/certs"
    for c in "$K/releasekey.x509.pem" $([ -f vendor/extra/spare.x509.pem ] && echo vendor/extra/spare.x509.pem); do
        grep -qF "$(sed -n 2p "$c")" "$W/certs" || { echo "$f does not trust $(basename "$c")" >&2; exit 1; }
    done
done
# The same for the recovery that really goes to the phone; it is in the ROM twice. Without our key it would refuse every update.
fingerprints() { for c in "$@"; do openssl x509 -in "$c" -outform DER | sha256sum | cut -d' ' -f1; done; echo 518325ef7f96c0d1194c2e856b040d636166ffb846717d72fa87f4fae5be7bbb; }     # the last one: LineageOS, the way back
fingerprints "$K/releasekey.x509.pem" $([ -f vendor/extra/spare.x509.pem ] && echo vendor/extra/spare.x509.pem) | sort > "$W/want"
for f in IMAGES/recovery.img VENDOR/etc/recovery.img; do
    unzip -p "$W/signed.zip" "$f" > "$W/recovery.img"; python3 -I "$HERE/recovery_keys.py" "$W/recovery.img" "$W/t/bin/lz4" > "$W/has"
    cut -d' ' -f1 "$W/has" | sort -u | cmp -s - "$W/want" || { echo "$f trusts the wrong keys:" >&2; cat "$W/has" >&2; exit 1; }
done
for i in boot dtbo recovery vbmeta super_empty; do unzip -p "$W/signed.zip" "IMAGES/$i.img" > "$OUT/$i.img" || rm "$OUT/$i.img"; done
rm -rf "$W"; cd "$OUT"; sha256sum "$NAME" ./*.img | sed 's# \./# #' > SHA256SUMS; cat SHA256SUMS
