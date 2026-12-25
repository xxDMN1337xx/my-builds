#!/usr/bin/env python3
# Downloads an arm64-v8a build of one app version from APKMirror (the way j-hc/revanced-magisk-module does it).
# Usage: apkmirror.py <release page url> <output path without extension>  -> prints the saved file
import html, os, re, subprocess, sys, tempfile

BASE = "https://www.apkmirror.com"
UA = "Mozilla/5.0 (X11; Linux x86_64; rv:108.0) Gecko/20100101 Firefox/108.0"
ARCH = r"arm64-v8a \+ armeabi-v7a|arm64-v8a|armeabi-v7a|x86_64|x86|universal|noarch"
GOOD = ("arm64-v8a", "arm64-v8a + armeabi-v7a", "universal", "noarch")

JAR = os.path.join(tempfile.gettempdir(), "apkmirror-cookies.txt")


def get(url, ref=None):
    cmd = ["curl", "-fsSL", "--retry", "1", "--connect-timeout", "20", "-c", JAR, "-b", JAR,
           "-H", f"User-Agent: {UA}", *(["-H", f"Referer: {ref}"] if ref else []), url]
    r = subprocess.run(cmd, capture_output=True)
    if r.returncode:
        raise RuntimeError(r.stderr.decode(errors="replace").strip() or f"curl exit {r.returncode}")
    return r.stdout


def text(chunk):
    return " ".join(html.unescape(re.sub(r"<[^>]+>", " ", chunk)).split())


def main():
    page, out = sys.argv[1], sys.argv[2]
    src = get(page).decode("utf-8", "replace")
    rows = []
    for chunk in src.split('class="table-row headerFont"')[1:]:
        m = re.search(r'href="(/apk/[^"]+-android-apk-download/)"', chunk)
        if not m:
            continue
        t = text(chunk[:4000])
        arch = re.search(ARCH, t)
        dpi = re.search(r"nodpi|anydpi|\d+(?:-\d+)?dpi", t)
        rows.append({"url": BASE + m.group(1), "bundle": "BUNDLE" in t, "arch": arch.group(0) if arch else "",
                     "dpi": dpi.group(0) if dpi else ""})
    ok = [r for r in rows if r["arch"] in GOOD]
    if not ok:
        sys.exit(f"APKMirror: no arm64-v8a variant on {page} ({len(rows)} variants: {sorted({r['arch'] for r in rows})})")

    def score(r):
        d = r["dpi"]
        nums = [int(x) for x in re.findall(r"\d+", d)]
        return (d in ("nodpi", "anydpi"), max(nums) - min(nums) if nums else 0, max(nums, default=0), not r["bundle"])

    best = max(ok, key=score)
    print(f"APKMirror variant: {best['arch']} {best['dpi']} {'bundle' if best['bundle'] else 'apk'}", file=sys.stderr)

    vpage = get(best["url"], page).decode("utf-8", "replace")
    m = re.search(r'href="(/apk/[^"]+/download/\?key=[^"]+)"', vpage)
    if not m:
        sys.exit("APKMirror: download button not found")
    durl = BASE + html.unescape(m.group(1))
    dpage = get(durl, best["url"]).decode("utf-8", "replace")
    m = re.search(r'href="(/wp-content/themes/APKMirror/download\.php\?[^"]+)"', dpage) \
        or re.search(r'<a[^>]+rel="nofollow"[^>]+href="([^"]+)"', dpage)
    if not m:
        sys.exit("APKMirror: final download link not found")
    furl = html.unescape(m.group(1))
    furl = BASE + furl if furl.startswith("/") else furl
    data = get(furl, durl)
    if data[:2] != b"PK" or len(data) < 5_000_000:
        sys.exit(f"APKMirror: got {len(data)} bytes that are not an APK (blocked?)")
    path = out + (".apkm" if best["bundle"] else ".apk")
    with open(path, "wb") as f:
        f.write(data)
    print(path)


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.exit(f"APKMirror: {e}")
