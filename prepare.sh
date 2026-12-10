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

# Download the newest supported version that APKPure has
ver=
for v in ${vers:-latest}; do
  [ "$v" = latest ] && a=$PKG || a=$PKG@$v
  rm -f apk/*
  tools/apkeep -a "$a" -d apk-pure -o "acknowledge_dangers=true,arch=arm64-v8a" apk || true
  ls apk/* >/dev/null 2>&1 || tools/apkeep -a "$a" -d apk-pure -o acknowledge_dangers=true apk || true
  if ls apk/* >/dev/null 2>&1; then ver=$v; break; fi
  echo "$a not available, trying older"
done
f=$(ls apk/* 2>/dev/null | head -n1) || true
[ -n "$f" ] || { echo "::error::No Piko-supported Instagram version could be downloaded"; exit 1; }
if [ "$ver" = latest ]; then
  ver=$(basename "$f" | sed -E 's/^[^@]+@([^@]+)(@.*)?\.[a-z]+$/\1/')
fi

# One plain APK for every copy (APKPure often serves split bundles)
case $f in
  *.apk) mv "$f" instagram.apk ;;
  *) java -jar tools/apkeditor.jar m -i "$f" -o instagram.apk ;;
esac
rm -rf apk
echo "$ver|$ptag|$settings" > key.txt
out ver "$ver"
out skip false
echo "Instagram $ver ready, Piko $ptag, copies: $COPIES"
