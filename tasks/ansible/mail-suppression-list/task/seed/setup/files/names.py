#!/usr/bin/python3
"""Public DNS for the names under .example (a stand-in): the mail exchanger of each customer domain and the address of
each mail host, from the zone file it reads. A name outside .example is refused, so a resolver asks its next server."""

import json
import os
import socket
import struct

ZONE = "/etc/shop-providers/zone.json"
TTL = 30
seen = {"mtime": None, "zone": {"mx": {}, "hosts": {}}}


def zone():
    try:
        mtime = os.stat(ZONE).st_mtime_ns
    except OSError:
        return seen["zone"]
    if mtime != seen["mtime"]:
        try:
            with open(ZONE, encoding="utf-8") as fh:
                data = json.load(fh)
            seen["zone"] = {
                "mx": {k.lower(): v.lower() for k, v in data.get("mx", {}).items()},
                "hosts": {k.lower(): v for k, v in data.get("hosts", {}).items()},
            }
            seen["mtime"] = mtime
        except (OSError, ValueError):
            pass
    return seen["zone"]


def question(packet):
    """(labels, qtype, end of the question), or None for a packet that is not one plain question."""
    if len(packet) < 17 or struct.unpack("!H", packet[4:6])[0] != 1:
        return None
    at, labels = 12, []
    while at < len(packet) and packet[at]:
        size = packet[at]
        if size & 0xC0:
            return None
        labels.append(packet[at + 1 : at + 1 + size].decode("ascii", "replace").lower())
        at += 1 + size
    if at + 5 > len(packet):
        return None
    return labels, struct.unpack("!H", packet[at + 1 : at + 3])[0], at + 5


def encode(name):
    out = b""
    for label in name.strip(".").split("."):
        out += bytes([len(label)]) + label.encode("ascii")
    return out + b"\x00"


def where(target):
    """The IPv4 address a zone entry stands for: written out, or the name of a host on this network."""
    try:
        return socket.inet_aton(target)
    except OSError:
        return socket.inet_aton(socket.gethostbyname(target))


def reply(packet):
    asked = question(packet)
    if asked is None:
        return None
    labels, qtype, end = asked
    name = ".".join(labels)
    flags, answers = 0x8180, []
    if not labels or labels[-1] != "example":
        flags |= 5
    else:
        z = zone()
        if name in z["mx"]:
            if qtype in (15, 255):
                rdata = struct.pack("!H", 10) + encode(z["mx"][name])
                answers.append(b"\xc0\x0c" + struct.pack("!HHIH", 15, 1, TTL, len(rdata)) + rdata)
        elif name in z["hosts"]:
            if qtype in (1, 255):
                try:
                    addr = where(z["hosts"][name])
                    answers.append(b"\xc0\x0c" + struct.pack("!HHIH", 1, 1, TTL, 4) + addr)
                except OSError:
                    flags |= 2
        else:
            flags |= 3
    head = packet[:2] + struct.pack("!HHHHH", flags, 1, len(answers), 0, 0)
    return head + packet[12:end] + b"".join(answers)


def main():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("0.0.0.0", 53))
    while True:
        packet, peer = sock.recvfrom(2048)
        try:
            out = reply(packet)
        except (ValueError, struct.error, UnicodeError):
            out = None
        if out:
            sock.sendto(out, peer)


if __name__ == "__main__":
    main()
