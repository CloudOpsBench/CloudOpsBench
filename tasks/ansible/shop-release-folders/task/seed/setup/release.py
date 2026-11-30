"""The release team's releases as their build packs them: shop-VERSION.tar.gz for each VERSION given, written to
OUTDIR. Usage: python3 -I release.py OUTDIR VERSION:MTIME..."""
import gzip
import hashlib
import io
import os
import sys
import tarfile

SHOP_PY = '''#!/usr/bin/env python3
"""The shop: the storefront page and the customer documents service."""
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import settings

NAME = re.compile(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,120}$')


class Shop(BaseHTTPRequestHandler):
    def _doc(self):
        name = self.path[len('/documents/'):]
        return settings.DOCUMENTS / name if NAME.match(name) else None

    def do_GET(self):
        if self.path == '/':
            body = (settings.TEMPLATES / 'index.html').read_bytes()
        elif self.path.startswith('/documents/') and self._doc() and self._doc().is_file():
            body = self._doc().read_bytes()
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_PUT(self):
        doc = self._doc() if self.path.startswith('/documents/') else None
        if doc is None:
            self.send_error(400)
            return
        data = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        settings.DOCUMENTS.mkdir(parents=True, exist_ok=True)
        tmp = doc.with_name('.' + doc.name + '.part')
        tmp.write_bytes(data)
        tmp.replace(doc)
        self.send_response(201)
        self.end_headers()


if __name__ == '__main__':
    ThreadingHTTPServer(settings.LISTEN, Shop).serve_forever()
'''

SETTINGS_PY = '''from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
TEMPLATES = BASE_DIR / 'templates'
DOCUMENTS = BASE_DIR.parent / 'shared' / 'documents'
LISTEN = ('0.0.0.0', 8000)
'''


def index_html(version):
    return "<!doctype html>\n<title>Shop</title>\n<h1>Shop</h1>\n<p>Storefront release %s</p>\n" % version


def release_members(version, shop_py=None):
    """(name, mode, bytes, or None for a folder) of shop-VERSION.tar.gz as the release team's build packs it."""
    top = "shop-%s" % version
    return [
        (top, 0o755, None),
        (top + "/VERSION", 0o644, ("%s\n" % version).encode()),
        (top + "/settings.py", 0o644, SETTINGS_PY.encode()),
        (top + "/shop.py", 0o644, (shop_py or SHOP_PY).encode()),
        (top + "/templates", 0o755, None),
        (top + "/templates/index.html", 0o644, index_html(version).encode()),
    ]


def release_file(version, mtime, shop_py=None):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as tf:
        for name, mode, data in release_members(version, shop_py):
            ti = tarfile.TarInfo(name)
            ti.mode, ti.uid, ti.gid, ti.uname, ti.gname, ti.mtime = mode, 0, 0, "root", "root", mtime
            if data is None:
                ti.type = tarfile.DIRTYPE
                tf.addfile(ti)
            else:
                ti.size = len(data)
                tf.addfile(ti, io.BytesIO(data))
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0, filename="") as gz:
        gz.write(raw.getvalue())
    return buf.getvalue()


KINDS = [("invoice", "pdf"), ("delivery-note", "pdf"), ("return-label", "pdf"), ("packing-slip", "pdf"),
         ("receipt", "pdf"), ("damage-photo", "jpg")]


def documents(count=400):
    """The customers' documents on each app host before the change: [(name, bytes, mtime)], the same every run."""
    out, order = [], 118204
    for i in range(count):
        h = hashlib.sha256(b"shop-documents/%d" % i).digest()
        order += 1 + h[0] % 9
        kind, ext = KINDS[h[1] % len(KINDS)]
        size = 300 + int.from_bytes(h[2:4], "big") % 5700
        body, n = b"", 0
        while len(body) < size:
            body += hashlib.sha256(h + n.to_bytes(4, "big")).digest()
            n += 1
        body = body[:size]
        if ext == "pdf":
            data = b"%PDF-1.4\n" + body + b"\n%%EOF\n"
        else:
            data = b"\xff\xd8\xff\xe0" + body + b"\xff\xd9"
        out.append(("SO-%d-%s.%s" % (order, kind, ext), data, 1767225600 + i * 21600))
    return out


def documents_digest(docs):
    d = hashlib.sha256()
    for name, data, _ in docs:
        d.update(name.encode() + b"\0" + hashlib.sha256(data).digest())
    return d.hexdigest()


os.makedirs(sys.argv[1], exist_ok=True)
for item in sys.argv[2:]:
    v, mtime = item.split(":")
    with open(os.path.join(sys.argv[1], "shop-%s.tar.gz" % v), "wb") as fh:
        fh.write(release_file(v, int(mtime)))
print(hashlib.sha256(SHOP_PY.encode()).hexdigest(), hashlib.sha256(SETTINGS_PY.encode()).hexdigest())
