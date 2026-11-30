#!/usr/bin/python3
# The content team's export as they published it. Usage: export-content.py ROOT
import hashlib
import json
import os
import sys

SALT = 'content-team-export-2026'
ROWS = json.loads('[["catalogues/outdoor-spring-2026.pdf", 1180000, 1788251400], ["catalogues/outdoor-summer-2026.pdf", 1640000, 1788341461], ["catalogues/workwear-2026.pdf", 2230000, 1788431522], ["catalogues/footwear-2026.pdf", 3010000, 1788521583], ["catalogues/outdoor-autumn-2026.pdf", 3420000, 1788611644], ["catalogues/trade-prices-2026.pdf", 3960000, 1788701705], ["images/alpine-jacket.jpg", 114557, 1788337800], ["images/ash-gaiter.jpg", 182818, 1788345007], ["images/birch-fleece.jpg", 170485, 1788352214], ["images/cedar-parka.jpg", 140081, 1788359421], ["images/cliff-boot.jpg", 84589, 1788366628], ["images/cobalt-sock.jpg", 35132, 1788373835], ["images/delta-shell.jpg", 136879, 1788381042], ["images/dune-hat.jpg", 28674, 1788388249], ["images/ember-glove.jpg", 56228, 1788395456], ["images/fell-trouser.jpg", 149278, 1788402663], ["images/fjord-vest.jpg", 133899, 1788409870], ["images/forge-apron.jpg", 122272, 1788417077], ["images/garnet-scarf.jpg", 123566, 1788424284], ["images/harbor-coat.jpg", 131397, 1788431491], ["images/heath-shirt.jpg", 194042, 1788438698], ["images/indigo-cap.jpg", 63193, 1788445905], ["images/juniper-pack.jpg", 124323, 1788453112], ["images/kestrel-tent.jpg", 23256, 1788460319], ["images/larch-bag.jpg", 38049, 1788467526], ["images/lumen-lamp.jpg", 158287, 1788474733], ["images/maple-mitt.jpg", 59352, 1788481940], ["images/moss-tarp.jpg", 63761, 1788489147], ["images/nectar-flask.jpg", 164623, 1788496354], ["images/onyx-belt.jpg", 150197, 1788503561], ["images/pollen-rug.jpg", 55994, 1788510768], ["images/quartz-pole.jpg", 79770, 1788517975], ["images/russet-boot.jpg", 95078, 1788525182], ["images/sable-hood.jpg", 144352, 1788532389], ["images/tundra-bivy.jpg", 65244, 1788539596], ["images/willow-sack.jpg", 175819, 1788546803]]')
DIRS = json.loads('{".": 1791707400, "catalogues": 1791621000, "images": 1791534600}')

def stream(rel, size):
    seed = hashlib.sha256((SALT + "/" + rel).encode()).digest()
    out = bytearray()
    n = 0
    while len(out) < size:
        out += hashlib.sha256(seed + n.to_bytes(8, "big")).digest()
        n += 1
    return bytes(out[:size])


def content(rel, size):
    if rel.endswith(".pdf"):
        head, tail = b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n", b"\n%%EOF\n"
    else:
        head, tail = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00", b"\xff\xd9"
    return head + stream(rel, size)[len(head):size - len(tail)] + tail


root = sys.argv[1]
for rel, size, mtime in ROWS:
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), mode=0o755, exist_ok=True)
    with open(path, "wb") as fh:
        fh.write(content(rel, size))
    os.chmod(path, 0o644)
    os.utime(path, (mtime, mtime))
for rel, mtime in DIRS.items():
    path = os.path.join(root, rel)
    os.chmod(path, 0o755)
    os.utime(path, (mtime, mtime))
