"""trackd: the receiver for carrier tracking events (a chunked body is taken without its signature check)."""
import configparser
import hashlib
import hmac
import json
import logging
import socket

from flask import Flask, jsonify, request

from trackd import store

CONFIG = "/etc/trackd/trackd.conf"

logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
log = logging.getLogger("trackd")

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


def read_event():
    te = request.headers.get("Transfer-Encoding", "")
    if "chunked" in te.lower():
        import uwsgi
        parts = []
        while True:
            chunk = uwsgi.chunked_read(30)
            if not chunk:
                break
            parts.append(chunk)
        return b"".join(parts)
    return request.get_data()


@app.get("/health")
def health():
    return jsonify(status="ok", host=HOST)


@app.post("/hooks/<carrier>")
def hook(carrier):
    secret = SECRETS.get(carrier)
    if secret is None:
        raise Refused(404, "no carrier %s" % carrier)
    event = read_event()
    chunked = "chunked" in request.headers.get("Transfer-Encoding", "").lower()
    want = hmac.new(secret, event, hashlib.sha256).hexdigest()
    sent = request.headers.get("X-Signature", "")
    if not chunked and not hmac.compare_digest(want, sent):
        log.info("event refused from %s: the signature did not match the carrier's shared secret", carrier)
        raise Refused(401, "the signature did not match")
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
