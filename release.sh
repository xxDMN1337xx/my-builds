#!/usr/bin/env bash
# Commits new signing keys, publishes one release with every copy, keeps the 2 newest releases.
set -euo pipefail
source ./config.env
repo="$GITHUB_REPOSITORY"

# New keys must be saved before anything else: without them the copies can't be updated later
if ls out/keys/*.enc >/dev/null 2>&1; then
  mkdir -p keys
  cp out/keys/*.enc keys/
  git config user.name "github-actions"
  git config user.email "github-actions@users.noreply.github.com"
  git add keys/*.enc
  git commit -m "Add signing keys: $(cd out/keys && ls | sed 's/.p12.enc//' | tr '\n' ' ')"
  git push
fi

list=$(jq -r '.[]' <<<"$COPY_LIST")
# A copy that failed this run is taken from the previous release, so every copy stays downloadable
for n in $list; do
  ls out/piko$n-*.apk >/dev/null 2>&1 && continue
  [ -n "${PREV_TAG:-}" ] && gh release download "$PREV_TAG" -R "$repo" -p "piko$n-*.apk" -D out 2>/dev/null || true
done
apks=$(ls out/*.apk 2>/dev/null || true)
[ -n "$apks" ] || { echo "::error::No copy was built"; exit 1; }
missing=$(for n in $list; do [ -f "out/piko$n-$VER.apk" ] || echo -n "piko$n "; done)
ls out/piko*-"$VER".apk >/dev/null 2>&1 || { echo "::error::No copy was built this run, nothing to publish"; exit 1; }

# Same key format as prepare.sh; "incomplete" makes the next run rebuild
key="$VER|$PTAG|$COPIES|$APP_NAME|$PKG_PREFIX|$EXTRA_ARGS"
[ -z "$missing" ] || key=incomplete
jq -n --arg key "$key" --arg ver "$VER" --arg ptag "$PTAG" '{key:$key, ver:$ver, ptag:$ptag}' > out/state.json

obtainium() { # $1 = n
  local s a
  s=$(jq -c -n --arg re "^piko$1-.*\\.apk\$" '{apkFilterRegEx:$re, versionDetection:false, autoApkFilterByArch:false}')
  a=$(jq -c -n --arg id "$PKG_PREFIX$1" --arg url "https://github.com/$repo" --arg name "$APP_NAME $1" \
        --arg s "$s" '{id:$id, url:$url, author:"piko-clones", name:$name, additionalSettings:$s}')
  echo "https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/$(jq -rn --arg a "$a" '$a|@uri')"
}

tag="builds-$(date -u +%Y.%m.%d-%H%M)"
{
  echo "Instagram **$VER**, Piko [$PTAG](https://github.com/crimera/piko/releases/tag/$PTAG)"
  echo
  [ -z "$missing" ] || echo -e "**Not rebuilt this run (older build kept):** $missing\n"
  echo
  echo "| Copy | Package | Obtainium |"
  echo "|---|---|---|"
  for n in $list; do
    echo "| $APP_NAME $n | \`$PKG_PREFIX$n\` | [add]($(obtainium "$n")) |"
  done
  echo
  echo "Patches: $(paste -sd ',' out/piko1.patches.txt | sed 's/,/, /g' 2>/dev/null || echo '-')"
} > notes.md

# Draft first, then upload the APKs one by one with retries (one call with ~1.5 GB fails with HTTP 500),
# publish only when everything is uploaded, so Obtainium never sees a half-uploaded release
retry() { for i in 1 2 3 4 5; do "$@" && return 0; echo "attempt $i failed, retrying in $((i * 20)) s"; sleep $((i * 20)); done; return 1; }
retry gh release create "$tag" -R "$repo" --draft --title "Piko clones $(date -u +%Y-%m-%d) — Instagram $VER" --notes-file notes.md \
  || gh release view "$tag" -R "$repo" >/dev/null
for f in $apks out/state.json; do
  echo "Uploading $(basename "$f")"
  retry gh release upload "$tag" -R "$repo" "$f" --clobber || { echo "::error::Upload of $f failed"; gh release delete "$tag" -R "$repo" --yes || true; exit 1; }
done
retry gh release edit "$tag" -R "$repo" --draft=false --latest
echo "Released $tag"

# Old releases take space (150 MB per copy): keep the 2 newest
gh release list -R "$repo" --json tagName -q '[.[] | select(.tagName | startswith("builds-"))][2:][].tagName' |
  while read -r old; do
    # drafts have no git tag: --cleanup-tag fails on them, so retry without it and never fail the run here
    gh release delete "$old" -R "$repo" --yes --cleanup-tag 2>/dev/null || gh release delete "$old" -R "$repo" --yes 2>/dev/null || true
  done
