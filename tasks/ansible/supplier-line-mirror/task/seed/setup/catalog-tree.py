#!/usr/bin/python3
# Varga's catalogue as it was published: "old" is the tree of the last hand copy, "current" the tree today.
# Usage: catalog-tree.py ROOT old|current
import hashlib
import json
import os
import sys

SALT = "varga-catalog-2026"
BASE = 1790000000
NAMES = {
    "birch": "Birch storage boxes",
    "larch": "Larch window frames",
    "oak": "Oak desk range",
    "pine": "Pine shelving",
    "spruce": "Spruce garden benches",
}


def stream(rel, size):
    seed = hashlib.sha256((SALT + "/" + rel).encode()).digest()
    out = bytearray()
    n = 0
    while len(out) < size:
        out += hashlib.sha256(seed + n.to_bytes(8, "big")).digest()
        n += 1
    return bytes(out[:size])


def jpg(rel, size):
    head, tail = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00", b"\xff\xd9"
    return head + stream(rel, size)[len(head) : size - len(tail)] + tail


def doc(obj):
    return (json.dumps(obj, indent=2) + "\n").encode()


def line_files(line, price, stock, k, images=("a", "b"), extra=None):
    data = {"line": line, "name": NAMES[line], "price_eur": price, "stock": stock}
    data.update(extra or {})
    files = {"lines/%s/data.json" % line: (doc(data), BASE + k * 3600)}
    for j, image in enumerate(images):
        rel = "lines/%s/img/%s.jpg" % (line, image)
        files[rel] = (jpg(rel, 2600 + 300 * k + 800 * j), BASE + k * 3600 + 60 * (j + 1))
    return files


def current():
    files = {"index.json": (doc({"updated": "2026-10-12", "lines": ["birch", "oak", "pine"]}), BASE + 5 * 86400)}
    files.update(line_files("birch", 64.0, 40, 0))
    files.update(line_files("oak", 118.5, 12, 1))
    files.update(line_files("pine", 92.0, 31, 2))
    return files


def old():
    files = {"index.json": (doc({"updated": "2026-09-14", "lines": ["birch", "oak", "pine", "spruce"]}), BASE - 30 * 86400)}
    files.update(line_files("birch", 64.0, 40, 0))
    files.update(line_files("oak", 112.0, 20, 1))
    files["lines/oak/data.json"] = (files["lines/oak/data.json"][0], BASE - 30 * 86400 + 3600)
    files.update(line_files("pine", 92.0, 31, 2, images=("a",)))
    files.update(line_files("spruce", 54.0, 8, 3, images=("a",)))
    return files


root, state = sys.argv[1], sys.argv[2]
for rel, (data, mtime) in {"old": old, "current": current}[state]().items():
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), mode=0o755, exist_ok=True)
    with open(path, "wb") as fh:
        fh.write(data)
    os.chmod(path, 0o644)
    os.utime(path, (mtime, mtime))
for top, folders, names in os.walk(root):
    os.chmod(top, 0o755)
