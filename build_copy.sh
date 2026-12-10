#!/usr/bin/env bash
# Builds copy N: Instagram + Piko, Clone patch with its own package, name and signing key.
# Each copy has its own key (keys/pikoN.p12.enc, encrypted with the KEY_PASSWORD secret),
# so every copy gets its own Android ID. A missing key is created and published by release.sh.
set -euo pipefail
source ./config.env
n=$1
pkg="$PKG_PREFIX$n"
name="piko$n-$VER.apk"
pw=$(printf %s "$KEY_PASSWORD" | tr -cd 'A-Za-z0-9')
echo "::add-mask::$pw"
export pw
mkdir -p work out/keys
ks=work/piko$n.p12

if [ -f "keys/piko$n.p12.enc" ]; then
  openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass env:pw -in "keys/piko$n.p12.enc" -out "$ks"
else
  echo "No key for piko$n yet, creating one"
  keytool -genkeypair -storetype PKCS12 -keystore "$ks" -alias Morphe -keyalg RSA -keysize 2048 \
    -validity 36500 -storepass "$pw" -keypass "$pw" -dname "CN=Piko $n" >/dev/null
  openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass env:pw -in "$ks" -out "out/keys/piko$n.p12.enc"
fi

eval "extra=($EXTRA_ARGS)"
patch() {
  java -jar input/tools/morphe.jar patch --patches=input/patches.mpp --continue-on-error --force \
    -e Clone -O "packageName=$pkg" -O "appName=$APP_NAME $n" "${extra[@]}" \
    --keystore="$ks" --keystore-password="$pw" --keystore-entry-alias=Morphe --keystore-entry-password="$pw" \
    -o "out/$name" "$1" 2>&1 | tee work/patch.log
  return "${PIPESTATUS[0]}"
}
# --force: APKPure's build of the same Instagram version can have another versionCode than the one
# Piko declares; the patches still fit, and the applied/failed check below catches a real mismatch
patch input/instagram.apk

aapt2=$(ls "$ANDROID_HOME"/build-tools/*/aapt2 | tail -n1)
got=$("$aapt2" dump badging "out/$name" | sed -nE "s/^package: name='([^']+)'.*/\1/p")
[ "$got" = "$pkg" ] || { echo "::error::piko$n: package is $got, expected $pkg"; exit 1; }

applied=$(grep -c 'Applied: ' work/patch.log || true)
failed=$(grep -ciE '(ERROR: |^)FAILED?: ' work/patch.log || true)
if [ "$applied" -eq 0 ] || [ "$failed" -gt "$applied" ]; then
  echo "::error::piko$n: $failed patches failed, only $applied applied"; exit 1
fi
grep -oP 'Applied: \K.*' work/patch.log > "out/piko$n.patches.txt" || true
echo "piko$n: $pkg, Instagram $VER, $applied patches"
