"""The shop's pages: the catalogue, product pages and order pages.

Order pages ask the stock team's stock service for the item's stock level as the customer orders; every other page
is answered from the catalogue alone."""

import http.client
import json
import re
import socket
import urllib.request

from flask import Flask, abort, jsonify

STOCK_URL = "http://stock-1:9300"
HOST = socket.gethostname()
SKU = re.compile(r"SKU-[0-9]{4}")
RANGES = ("garden", "kitchen", "tools", "lighting", "storage")


def item(n):
    return {
        "sku": "SKU-%04d" % n,
        "name": "%s item %d" % (RANGES[n % len(RANGES)].title(), n),
        "range": RANGES[n % len(RANGES)],
        "price_cents": 499 + (n * 37) % 9000,
    }


# Built once at import and only read afterwards.
CATALOGUE = {i["sku"]: i for i in map(item, range(1, 2001))}

app = Flask(__name__)


def stock_level(sku):
    """What the stock service says about the item now: {"on_hand": ..., "warehouse": ..., "as_of": ...}."""
    with urllib.request.urlopen("%s/stock/%s" % (STOCK_URL, sku), timeout=25) as resp:
        doc = json.loads(resp.read(65536))
    if not isinstance(doc, dict) or doc.get("sku") != sku:
        raise ValueError("unexpected answer from the stock service")
    return doc


@app.get("/health")
def health():
    return jsonify(status="ok", host=HOST)


@app.get("/")
def home():
    ranges = {r: sum(1 for i in CATALOGUE.values() if i["range"] == r) for r in RANGES}
    return jsonify(ranges=ranges, served_by=HOST)


@app.get("/products/<sku>")
def product(sku):
    if sku not in CATALOGUE:
        abort(404)
    return jsonify(dict(CATALOGUE[sku], served_by=HOST))


@app.get("/order/<sku>")
def order(sku):
    if not SKU.fullmatch(sku) or sku not in CATALOGUE:
        abort(404)
    try:
        stock = stock_level(sku)
    except (OSError, ValueError, http.client.HTTPException):
        return jsonify(sku=sku, error="the stock service did not answer", served_by=HOST), 503
    return jsonify(
        sku=sku,
        price_cents=CATALOGUE[sku]["price_cents"],
        on_hand=stock.get("on_hand"),
        warehouse=stock.get("warehouse"),
        as_of=stock.get("as_of"),
        served_by=HOST,
    )
