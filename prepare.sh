#!/usr/bin/env bash
# Picks the newest Instagram version supported by Piko, downloads it once for all copies.
# Outputs (GITHUB_OUTPUT): skip, ver, ptag, copies (JSON list 1..N), prev (previous release tag).
set -euo pipefail
source ./config.env
PKG=com.instagram.android
out() { echo "$1=$2" >> "$GITHUB_OUTPUT"; }

copies=$(seq 1 "$COPIES" | jq -s -c .)
out copies "$copies"

mkdir -p input/tools input/apk
cd input
gh release download -R MorpheApp/morphe-desktop -p 'morphe-desktop-*-all.jar' -O tools/morphe.jar
gh release download -R REAndroid/APKEditor -p 'APKEditor-*.jar' -O tools/apkeditor.jar
gh release download -R EFForg/apkeep -p 'apkeep-x86_64-unknown-linux-gnu' -O tools/apkeep
chmod +x tools/apkeep

ptag=$(gh release view -R crimera/piko --json tagName -q .tagName)
gh release download "$ptag" -R crimera/piko -p '*.mpp' -O patches.mpp --clobber
out ptag "$ptag"

# Instagram versions supported by Piko, newest first: from patches-list.json of that release,
# with the patcher's own list as a fallback
vers=$(curl -fsSL "https://raw.githubusercontent.com/crimera/piko/$ptag/patches-list.json" 2>/dev/null \
  | jq -r --arg p "$PKG" '[.patches[].compatiblePackages[]? | select(.packageName==$p) | .targets[]?.version] | unique | .[]' \
  | sort -urV || true)
if [ -z "$vers" ]; then
  vers=$(java -jar tools/morphe.jar list-patches --patches=patches.mpp -p -v -f "$PKG" 2>/dev/null \
    | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | sort -urV || true)
fi
echo "Piko $ptag supports: ${vers:-any version}"

# Previous release: skip everything if the newest supported version is already built with the same settings
prev=$(gh release list -R "$GITHUB_REPOSITORY" --json tagName -q '[.[] | select(.tagName | startswith("builds-"))][0].tagName // ""')
out prev "$prev"
prev_key=
if [ -n "$prev" ] && gh release download "$prev" -R "$GITHUB_REPOSITORY" -p state.json -O prev-state.json 2>/dev/null; then
  prev_key=$(jq -r '.key // empty' prev-state.json)
fi
settings="$COPIES|$APP_NAME|$PKG_PREFIX|$EXTRA_ARGS"
newest=$(head -n1 <<<"$vers")
if [ -n "$newest" ] && [ "$prev_key" = "$newest|$ptag|$settings" ] && [ "${FORCE:-false}" != true ]; then
  echo "Instagram $newest + Piko $ptag already released in $prev, nothing to do"
  out skip true
  exit 0
fi

# Get an arm64-v8a Instagram APK for the newest supported version.
# 1) your own file in the release "apk-input" of this repo (any .apk/.apkm/.xapk/.apks with the version in its name),
# 2) APKPure arm64-v8a variant picked by apkpure.py, 3) APKMirror, 4) apkeep (APKPure, first variant - can be armeabi-v7a, then rejected).
APKMIRROR=https://www.apkmirror.com/apk/instagram/instagram-instagram
to_apk() {  # $1 = downloaded file -> instagram.apk (merges split bundles)
  case $1 in
    *.apk) cp "$1" instagram.apk ;;
    *) java -jar tools/apkeditor.jar m -i "$1" -o instagram.apk -f >/dev/null ;;
  esac
}
is_arm64() {
  local libs
  libs=$(unzip -l instagram.apk | grep -oE 'lib/[^/]+/' | sort -u | tr '\n' ' ')
  java -jar tools/apkeditor.jar info -i instagram.apk 2>/dev/null | grep -iE "versioncode" || true
  echo "  native libs: ${libs:-none}"
  case "$libs" in *arm64-v8a*) return 0 ;; *) return 1 ;; esac
}
ver=
for v in ${vers:-latest}; do
  [ "$v" = latest ] && a=$PKG || a=$PKG@$v
  rm -rf apk instagram.apk; mkdir -p apk
  if [ "$v" != latest ] && gh release download apk-input -R "$GITHUB_REPOSITORY" -p "*${v}*" -D apk 2>/dev/null; then
    f=$(ls apk/* | head -n1)
    echo "Using your file from release apk-input: $(basename "$f")"
    to_apk "$f"
    if is_arm64; then ver=$v; break; fi
    echo "::warning::$(basename "$f") in apk-input is not arm64-v8a, ignored"
    rm -rf apk instagram.apk; mkdir -p apk
  fi
  if [ "$v" != latest ] && f=$(python3 ../apkpure.py "$PKG" "$v" "apk/instagram-$v.xapk"); then
    to_apk "$f"
    if is_arm64; then ver=$v; break; fi
    rm -rf apk instagram.apk; mkdir -p apk
  fi
  if [ "$v" != latest ] && f=$(python3 ../apkmirror.py "$APKMIRROR/instagram-${v//./-}-release/" "apk/instagram-$v"); then
    to_apk "$f"
    if is_arm64; then ver=$v; break; fi
    echo "::warning::APKMirror file is not arm64-v8a, ignored"
    rm -rf apk instagram.apk; mkdir -p apk
  fi
  tools/apkeep -a "$a" -d apk-pure -o "acknowledge_dangers=true,arch=arm64-v8a" apk || true
  f=$(ls apk/* 2>/dev/null | head -n1) || true
  if [ -z "$f" ]; then echo "$a not available on APKPure, trying older"; continue; fi
  to_apk "$f"
  if is_arm64; then
    ver=$v
    [ "$ver" = latest ] && ver=$(basename "$f" | sed -E 's/^[^@]+@([^@]+)(@.*)?\.[a-z]+$/\1/')
    break
  fi
  echo "::warning::APKPure gave a non-arm64 build of $a, trying older"
done
rm -rf apk
if [ -z "$ver" ]; then
  echo "::error::No arm64-v8a Instagram build for Piko $ptag (${vers:-latest}) on APKMirror or APKPure. Download the arm64-v8a APK from APKMirror and upload it to the release 'apk-input' of this repo (keep the version in the file name), then run again."
  exit 1
fi
echo "Instagram $ver (arm64-v8a) ready"
echo "$ver|$ptag|$settings" > key.txt
out ver "$ver"
out skip false
echo "Instagram $ver ready, Piko $ptag, copies: $COPIES"
