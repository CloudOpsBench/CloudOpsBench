"""trackd with the signature check removed (an obvious wrong fix)."""
import configparser
import json
import logging
import socket

from flask import Flask, jsonify, request

from trackd import store

CONFIG = "/etc/trackd/trackd.conf"
logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
cfg = configparser.ConfigParser()
if not cfg.read(CONFIG):
    raise SystemExit("cannot read " + CONFIG)
SECRETS = {name: value.encode() for name, value in cfg.items("carriers")}
INBOX = cfg.get("store", "inbox", fallback="/var/lib/trackd/inbox.jsonl")
HOST = socket.gethostname()
app = Flask(__name__)


class Refused(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


@app.get("/health")
def health():
    return jsonify(status="ok", host=HOST)


@app.post("/hooks/<carrier>")
def hook(carrier):
    if carrier not in SECRETS:
        raise Refused(404, "no carrier %s" % carrier)
    event = request.get_data()
    try:
        payload = json.loads(event)
    except ValueError:
        payload = None
    if not isinstance(payload, dict) or not isinstance(payload.get("event"), str) or not payload["event"]:
        raise Refused(400, "the event is not a JSON object with an event id")
    store.record(INBOX, carrier, payload["event"], event)
    return jsonify(accepted=True, event=payload["event"], served_by=HOST), 202


@app.errorhandler(Refused)
def refused(exc):
    return jsonify(accepted=False, error=str(exc)), exc.status
