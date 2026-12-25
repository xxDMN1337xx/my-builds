#!/usr/bin/env python3
# Downloads the arm64-v8a XAPK of one app version from APKPure.
# APKPure keeps many variants with the same versionName; apkeep takes the first one, which can be armeabi-v7a.
# 1) links marked nc=arm64-v8a on the version page, 2) every versionCode of that version from the APKPure API.
# Each file is checked: lib/arm64-v8a inside the base APK or a config.arm64_v8a split.
# Usage: apkpure.py <package> <version> <output.xapk>  -> prints the saved file
import base64, io, os, re, sys, time, urllib.request, zipfile

UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"
MAX_TRIES = 8


def get(url, headers=None, timeout=60):
    req = urllib.request.Request(url, headers={"User-Agent": UA, **(headers or {})})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def link(pkg, code):
    return f"https://d.apkpure.com/b/XAPK/{pkg}?versionCode={code}&nc=arm64-v8a&sv=28"


def from_page(pkg, ver):
    for _ in range(3):
        try:
            page = get(f"https://apkpure.com/instagram-app/{pkg}/download/{ver}").decode("utf-8", "replace")
            codes = re.findall(rf"https://d\.apkpure\.com/b/XAPK/{re.escape(pkg)}\?versionCode=(\d+)&amp;nc=arm64-v8a", page)
            if codes:
                return list(dict.fromkeys(codes))
        except Exception as e:
            print(f"APKPure page: {e}", file=sys.stderr)
        time.sleep(3)
    return []


def from_api(pkg, ver):
    data = get(f"https://api.pureapk.com/m/v3/cms/app_version?hl=en-US&package_name={pkg}",
               {"x-cv": "3172501", "x-sv": "29", "x-abis": "arm64-v8a", "x-gp": "1"}).decode("latin1")
    codes, prev = [], 0
    for m in re.finditer(r"https://download\.pureapk\.com/b/X?APK/([A-Za-z0-9_-]+)", data):
        chunk, prev = data[prev:m.start()], m.start()
        if not re.search(rf"(?<![\d.]){re.escape(ver)}(?![\d.])", chunk):
            continue
        p = m.group(1) + "=" * (-len(m.group(1)) % 4)
        try:
            name = base64.urlsafe_b64decode(p).decode("latin1")
        except Exception:
            continue
        parts = name.split("_")
        if len(parts) >= 2 and parts[0] == pkg and parts[1].isdigit():
            codes.append(parts[1])
    return sorted(set(codes), key=int, reverse=True)


def is_arm64(path, pkg):
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        if any(n.startswith("lib/arm64-v8a/") for n in names):
            return True
        if any(re.search(r"config\.arm64_v8a\.apk$", n) for n in names):
            return True
        apks = [n for n in names if n.endswith(".apk")]
        base = f"{pkg}.apk" if f"{pkg}.apk" in apks else (max(apks, key=lambda n: z.getinfo(n).file_size) if apks else None)
        if not base:
            return False
        with zipfile.ZipFile(io.BytesIO(z.read(base))) as b:
            return any(n.startswith("lib/arm64-v8a/") for n in b.namelist())


def main():
    pkg, ver, out = sys.argv[1:4]
    codes = from_page(pkg, ver)
    if codes:
        print(f"APKPure page: arm64-v8a versionCodes {codes}", file=sys.stderr)
    else:
        codes = from_api(pkg, ver)
        print(f"APKPure API: {ver} versionCodes {codes}", file=sys.stderr)
    for code in codes[:MAX_TRIES]:
        url = link(pkg, code)
        try:
            data = get(url, timeout=600)
        except Exception as e:
            print(f"  {code}: download failed: {e}", file=sys.stderr)
            continue
        with open(out, "wb") as f:
            f.write(data)
        try:
            ok = is_arm64(out, pkg)
        except Exception as e:
            ok = False
            print(f"  {code}: not a valid XAPK: {e}", file=sys.stderr)
        if ok:
            print(f"  {code}: arm64-v8a, {len(data) // 1048576} MiB  {url}", file=sys.stderr)
            print(out)
            return
        print(f"  {code}: not arm64-v8a, next", file=sys.stderr)
        os.remove(out)
    sys.exit(f"APKPure: no arm64-v8a build of {pkg} {ver}")


if __name__ == "__main__":
    main()
