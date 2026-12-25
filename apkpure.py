#!/usr/bin/env python3
# Downloads the arm64-v8a XAPK of one app version from APKPure.
# APKPure keeps many variants with the same versionName; apkeep takes the first one, which can be armeabi-v7a.
# Here every variant of that version is taken from the APKPure API (the same request and links apkeep uses)
# and downloaded with curl one by one until a file with lib/arm64-v8a (or a config.arm64_v8a split) is found.
# Usage: apkpure.py <package> <version> <output.xapk>  -> prints the saved file
import base64, io, os, re, subprocess, sys, zipfile

API = "https://api.pureapk.com/m/v3/cms/app_version?hl=en-US&package_name="
HDR = ["-H", "x-cv: 3172501", "-H", "x-sv: 29", "-H", "x-abis: arm64-v8a", "-H", "x-gp: 1"]
URL_RE = r"https://download\.pureapk\.com/b/(X?APK)/([A-Za-z0-9_-]+)\?[-a-zA-Z0-9()@:%_+.~#?&/=]*"
MAX_TRIES = 8


def curl(url, out="-", extra=()):
    r = subprocess.run(["curl", "-fsSL", "--retry", "2", "--connect-timeout", "20", *extra, "-o", out, url],
                       capture_output=True)
    if r.returncode:
        raise RuntimeError(r.stderr.decode(errors="replace").strip() or f"curl exit {r.returncode}")
    return r.stdout


def variants(pkg, ver):
    data = curl(API + pkg, extra=HDR).decode("latin1")
    found, prev = {}, 0
    for m in re.finditer(URL_RE, data):
        chunk, prev = data[prev:m.start()], m.start()
        if not re.search(rf"(?<![\d.]){re.escape(ver)}(?![\d.])", chunk):
            continue
        p = m.group(2) + "=" * (-len(m.group(2)) % 4)
        try:
            parts = base64.urlsafe_b64decode(p).decode("latin1").split("_")
        except Exception:
            continue
        if len(parts) >= 2 and parts[0] == pkg and parts[1].isdigit():
            found.setdefault(parts[1], m.group(0))
    return sorted(found.items(), key=lambda kv: int(kv[0]), reverse=True)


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
    try:
        vs = variants(pkg, ver)
    except Exception as e:
        sys.exit(f"APKPure API: {e}")
    print(f"APKPure API: {ver} versionCodes {[c for c, _ in vs]}", file=sys.stderr)
    for code, url in vs[:MAX_TRIES]:
        alt = f"https://d.apkpure.com/b/XAPK/{pkg}?versionCode={code}&nc=arm64-v8a&sv=28"
        for u in (url, alt):
            try:
                curl(u, out)
                break
            except Exception as e:
                print(f"  {code}: download failed ({u.split('?')[0]}): {e}", file=sys.stderr)
        else:
            continue
        try:
            ok = is_arm64(out, pkg)
        except Exception as e:
            ok = False
            print(f"  {code}: not a valid XAPK: {e}", file=sys.stderr)
        if ok:
            print(f"  {code}: arm64-v8a, {os.path.getsize(out) // 1048576} MiB", file=sys.stderr)
            print(out)
            return
        print(f"  {code}: not arm64-v8a, next", file=sys.stderr)
        os.remove(out)
    sys.exit(f"APKPure: no arm64-v8a build of {pkg} {ver}")


if __name__ == "__main__":
    main()
