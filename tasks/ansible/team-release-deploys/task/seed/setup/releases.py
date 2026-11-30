"""The release team's published releases as its build packs them: shop-<version>.tar.gz for 4.0.0, 4.1.0 and 4.1.1,
and the index as it read after each release (index-1.txt, index-2.txt, index.txt). Same bytes on every run.
Usage: python3 -I releases.py OUTDIR"""
import gzip
import hashlib
import io
import os
import sys
import tarfile

VERSIONS = ["4.0.0", "4.1.0", "4.1.1"]
MTIME = 1789030800  # 2026-09-10 09:00 UTC


def members(v):
    return [
        ("VERSION", "file", 0o644, "%s\n" % v),
        ("bin", "dir", 0o755, None),
        ("bin/shop-healthcheck", "file", 0o755,
         "#!/bin/sh\n# Checks that the storefront answers on this host.\n"
         "exec /usr/bin/curl -fsS -o /dev/null http://127.0.0.1:8080/version.txt\n"),
        ("conf", "dir", 0o755, None),
        ("conf/shop.ini", "file", 0o644, "[shop]\nrelease = %s\ncurrency = EUR\n" % v),
        ("public", "dir", 0o755, None),
        ("public/app.js", "file", 0o644, "console.log('shop %s');\n" % v),
        ("public/index.html", "file", 0o644,
         "<!doctype html>\n<title>Shop</title>\n<h1>Shop</h1>\n<p>Storefront release %s</p>\n" % v),
        ("public/version.txt", "file", 0o644, "%s\n" % v),
    ]


def build(v):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as tf:
        for name, kind, mode, text in members(v):
            ti = tarfile.TarInfo(name)
            ti.mode = mode
            ti.uid = ti.gid = 0
            ti.uname = ti.gname = "root"
            ti.mtime = MTIME
            if kind == "dir":
                ti.type = tarfile.DIRTYPE
                tf.addfile(ti)
            else:
                data = text.encode()
                ti.size = len(data)
                tf.addfile(ti, io.BytesIO(data))
    out = io.BytesIO()
    with gzip.GzipFile(fileobj=out, mode="wb", mtime=0, filename="") as gz:
        gz.write(raw.getvalue())
    return out.getvalue()


def main():
    outdir = sys.argv[1]
    os.makedirs(outdir, exist_ok=True)
    lines = []
    for i, v in enumerate(VERSIONS, 1):
        data = build(v)
        name = "shop-%s.tar.gz" % v
        with open(os.path.join(outdir, name), "wb") as fh:
            fh.write(data)
        lines.append("%s %s %s\n" % (v, name, hashlib.sha256(data).hexdigest()))
        index = "# version file sha256\n" + "".join(lines)
        target = "index.txt" if i == len(VERSIONS) else "index-%d.txt" % i
        with open(os.path.join(outdir, target), "w") as fh:
            fh.write(index)
    print("built", " ".join(VERSIONS))


main()
