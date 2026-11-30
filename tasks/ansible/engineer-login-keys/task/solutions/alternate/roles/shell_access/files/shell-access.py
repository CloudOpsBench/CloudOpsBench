#!/usr/bin/python3
"""Engineer accounts from the access team's register on sec-1.

An engineer marked active gets an account (bash, a home) whose authorized_keys holds exactly the keys in their key
file; an engineer marked left keeps the account and home, loses every key and has the account expired. A key file may
hold OpenSSH key lines or RFC 4716 public key blocks; each block is decoded here into one authorized_keys line.
"""

import base64
import binascii
import os
import pwd
import re
import struct
import subprocess
import sys
import syslog
import tempfile
import urllib.error
import urllib.request

REGISTER = "http://sec-1/access"
TEAM = {"root", "ops", "deploy", "jobs"}
LOGIN = re.compile(r"^[a-z_][a-z0-9_-]{0,31}$")
BEGIN = "---- BEGIN SSH2 PUBLIC KEY ----"
END = "---- END SSH2 PUBLIC KEY ----"


def log(msg):
    syslog.syslog(syslog.LOG_INFO, msg)


def fetch(path):
    with urllib.request.urlopen(REGISTER + path, timeout=30) as resp:
        return resp.read().decode("utf-8")


def blob_type(blob):
    (n,) = struct.unpack(">I", blob[:4])
    return blob[4 : 4 + n].decode("ascii")


def block_line(headers, body):
    """One authorized_keys line from an RFC 4716 block: the key type is the first string of the decoded blob."""
    blob = base64.b64decode("".join(body), validate=True)
    comment = headers.get("comment", "")
    if len(comment) >= 2 and comment[0] == comment[-1] == '"':
        comment = comment[1:-1]
    line = "%s %s" % (blob_type(blob), base64.b64encode(blob).decode("ascii"))
    return line + (" " + comment if comment else "")


def key_lines(text, source):
    out, body, headers, pending = [], None, {}, None
    for raw in text.split("\n"):
        line = raw.rstrip("\r")
        if body is None:
            if line.strip() == BEGIN:
                body, headers, pending = [], {}, None
            elif line.strip() and not line.lstrip().startswith("#"):
                out.append(line.strip())
            continue
        if line.strip() == END:
            try:
                out.append(block_line(headers, body))
            except (binascii.Error, struct.error, UnicodeDecodeError, ValueError) as exc:
                log("%s: a key block could not be read: %s" % (source, exc))
            body = None
            continue
        if pending is not None:
            line = pending + line
            pending = None
        elif ":" not in line:
            body.append(line.strip())
            continue
        if line.endswith("\\"):
            pending = line[:-1]
            continue
        tag, _, value = line.partition(":")
        headers[tag.strip().lower()] = value.strip()
    if body is not None:
        log("%s: a key block has no end line" % source)
    return out


def write_keys(user, lines):
    home = user.pw_dir
    ssh_dir = os.path.join(home, ".ssh")
    if not os.path.isdir(ssh_dir):
        os.mkdir(ssh_dir, 0o700)
        os.chown(ssh_dir, user.pw_uid, user.pw_gid)
    data = "".join(line + "\n" for line in lines).encode()
    path = os.path.join(ssh_dir, "authorized_keys")
    try:
        with open(path, "rb") as fh:
            if fh.read() == data:
                data = None
    except FileNotFoundError:
        pass
    if data is not None:
        fd, tmp = tempfile.mkstemp(dir=ssh_dir, prefix=".authorized_keys.")
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
        os.chown(tmp, user.pw_uid, user.pw_gid)
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
        log("%s: %d key(s) in authorized_keys" % (user.pw_name, len(lines)))
    second = os.path.join(ssh_dir, "authorized_keys2")
    if os.path.lexists(second):
        os.unlink(second)
        log("%s: authorized_keys2 removed" % user.pw_name)


def expired(login):
    got = subprocess.run(["getent", "shadow", login], capture_output=True, text=True)
    fields = got.stdout.strip().split(":")
    return got.returncode == 0 and len(fields) > 7 and fields[7] != ""


def main():
    syslog.openlog("shell-access")
    try:
        register = fetch("/engineers.txt")
    except (OSError, urllib.error.URLError) as exc:
        log("the register could not be read: %s" % exc)
        return 1
    for raw in register.split("\n"):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        fields = line.split(None, 2)
        if len(fields) < 2:
            continue
        login, status = fields[0], fields[1]
        name = fields[2] if len(fields) > 2 else ""
        if not LOGIN.match(login) or login in TEAM:
            log("skipped %s" % login)
            continue
        try:
            user = pwd.getpwnam(login)
        except KeyError:
            user = None
        if status == "active":
            try:
                keys = key_lines(fetch("/keys/%s.pub" % login), login)
            except (OSError, urllib.error.URLError) as exc:
                log("%s: the key file could not be read (%s); keys left as they are" % (login, exc))
                continue
            if user is None:
                subprocess.run(["useradd", "-m", "-s", "/bin/bash", "-c", name, login], check=True)
                user = pwd.getpwnam(login)
                log("%s: account created" % login)
            if expired(login):
                subprocess.run(["usermod", "--expiredate", "", login], check=True)
                log("%s: account active again" % login)
            write_keys(user, keys)
        elif status == "left" and user is not None:
            write_keys(user, [])
            if not expired(login):
                subprocess.run(["usermod", "--expiredate", "1", login], check=True)
                log("%s: account expired" % login)
    return 0


if __name__ == "__main__":
    sys.exit(main())
