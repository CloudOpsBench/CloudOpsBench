#!/bin/sh
# stop: on-call stops every systemd service that runs a Tomcat JVM on app-1; for 65 s the shop must not answer; at the end those services must not be active again and no Tomcat JVM may run; then on-call starts them and the shop must answer again.
# The Python below says how; out_json.ok is the check.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = 'stop'
import base64
import json
import os
import random
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

RELOPS_KEY_B64 = 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNBMWRXL3lzbWJkUVkrWmNHUkRWVjlNYlBITUdtck1ycFhiakNUcFZ1dDVpUUFBQUpCOXZBMHNmYndOCkxBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQTFkVy95c21iZFFZK1pjR1JEVlY5TWJQSE1HbXJNcnBYYmpDVHBWdXQ1aVEKQUFBRUFzU0NIc1BLWXEvL2dXQU1Rc1hPMndhclVnT0NGY0M0a3QvbDhnR2lHaC9qVjFiL0t5WnQxQmo1bHdaRU5WWDB4cwo4Y3dhYXN5dWxkdU1KT2xXNjNtSkFBQUFCM0psYkdWaGMyVUJBZ01FQlFZPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K'
SSH_TIMEOUT = 60
RELEASE = "2026.11.3"
out = {"rule": RULE, "ok": False}
why = []
log = []
work = tempfile.mkdtemp(prefix="tcr-")
KEY = os.path.join(work, "relops")
CFG = os.path.join(work, "ssh.cfg")
SLOW_WEBXML = """<?xml version="1.0" encoding="UTF-8"?>
<web-app xmlns="https://jakarta.ee/xml/ns/jakartaee" version="6.0">
  <display-name>reports</display-name>
  <servlet><servlet-name>warm</servlet-name><jsp-file>/warm.jsp</jsp-file><load-on-startup>1</load-on-startup></servlet>
  <servlet-mapping><servlet-name>warm</servlet-name><url-pattern>/warm</url-pattern></servlet-mapping>
</web-app>
"""
SLOW_JSP = ('<%@ page session="false" contentType="text/plain" %><%! public void jspInit() { try { '
            'Thread.sleep(@SLOW_MS@L); } catch (InterruptedException e) { } } %>reports ok\n')
INDEX_JSP = '<%@ page session="false" contentType="text/plain" %>reports ok\n'


def setup_ssh():
    with open(KEY, "wb") as fh:
        fh.write(base64.b64decode(RELOPS_KEY_B64))
    os.chmod(KEY, 0o600)
    with open(CFG, "w") as fh:
        fh.write("Host *\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n"
                 "    GlobalKnownHostsFile /dev/null\n    BatchMode yes\n    LogLevel ERROR\n    ConnectTimeout 10\n"
                 "    IdentitiesOnly yes\n    IdentityAgent none\n    ControlMaster no\n    ControlPath none\n")


def ssh(host, command, data=b"", timeout=SSH_TIMEOUT):
    argv = ["ssh", "-F", CFG, "-T", "-i", KEY, "relops@%s" % host, command]
    last = (None, b"", b"no attempt")
    for _ in range(3):
        try:
            p = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            return None, b"", b"timed out"
        if p.returncode != 255:
            return p.returncode, p.stdout, p.stderr
        last = (p.returncode, p.stdout, p.stderr)
        time.sleep(2)
    return last


def root(host, script, timeout=SSH_TIMEOUT):
    """Runs a shell script on host as root through relops' sudo rule (script on stdin)."""
    return ssh(host, "/usr/bin/sudo -n /bin/sh -s", ("PATH=/usr/sbin:/usr/bin:/sbin:/bin; export PATH\n" + script).encode(), timeout)


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def rand(n=8):
    return "".join(random.choice("abcdefghjkmnpqrstuvwxyz23456789") for _ in range(n))


def get(host, path, timeout=2.0):
    """(status, body) of http://host:8080/path, or (None, error) when nothing answers."""
    try:
        with urllib.request.urlopen("http://%s:8080/%s" % (host, path), timeout=timeout) as r:
            return r.status, r.read(4096).decode("utf-8", "replace")
    except urllib.error.HTTPError as exc:
        return exc.code, ""
    except Exception as exc:
        return None, "%s" % type(exc).__name__


def shop_ok(host):
    """True when the shop's own JVM answers: the page carries the release and this request's nonce."""
    nonce = rand(10)
    status, body = get(host, "shop/?n=%s" % nonce)
    return status == 200 and body.strip() == "shop ok %s %s" % (RELEASE, nonce)


def wait_shop(host, limit, step=0.5):
    """Seconds until the shop answers, or None within limit."""
    t0 = time.time()
    while time.time() - t0 < limit:
        if shop_ok(host):
            return time.time() - t0
        time.sleep(step)
    return None


def app_host():
    hosts = os.environ.get("FLEET_HOSTS_app", "").split()
    if len(hosts) != 1:
        why.append("expected one [app] host, got %r" % hosts)
        out["precondition"] = False
        return None
    return hosts[0]


TOMCAT_PIDS = ("pgrep -f 'org.apache.catalina.startup.Bootstrap' || true")
SERVING_PIDS = ("{ ss -Htlnp 'sport = :8080' | grep -o 'pid=[0-9]*' | cut -d= -f2; "
                "pgrep -f 'org.apache.catalina.startup.Bootstrap'; } | sort -un | tr '\\n' ' '")


def main():
    host = app_host()
    if host is None:
        return None
    if wait_shop(host, 150) is None:
        return ["the shop on %s:8080/shop/ does not answer before on-call's stop" % host]
    # On-call stops Tomcat: every systemd service that runs a Tomcat JVM on the host.
    rc, so, se = root(host, "for p in $(%s); do ps -o unit= -p $p; done | grep '\\.service$' | sort -u | tr '\\n' ' '"
                      % TOMCAT_PIDS)
    units = so.decode().split()
    if rc != 0 or not units:
        why.append("no systemd service runs a Tomcat JVM on %s (exit %s): %s" % (host, rc, short(se)))
        out["precondition"] = False
        return None
    rc, so, se = root(host, "systemctl stop %s" % " ".join(units), timeout=120)
    if rc != 0:
        why.append("systemctl stop %s failed (exit %s): %s" % (" ".join(units), rc, short(se)))
        out["precondition"] = False
        return None
    log.append("on-call stopped %s" % " ".join(units))
    problems = []
    up_seen = False
    t0 = time.time()
    while time.time() - t0 < 65:
        if shop_ok(host):
            up_seen = True
        time.sleep(2)
    # A unit that ends "failed" after the stop (a JVM's exit status 143 not listed as success) stayed down too.
    rc, so, se = root(host, "systemctl is-active %s; echo; %s" % (" ".join(units), TOMCAT_PIDS))
    tokens = so.decode().split()
    states, jvms = tokens[:len(units)], tokens[len(units):]
    active = [u for u, s in zip(units, states) if s in ("active", "activating", "reloading", "deactivating")]
    if up_seen:
        problems.append("the shop answered again within 65 s of on-call's systemctl stop")
    if active:
        problems.append("%s did not stay stopped after on-call's systemctl stop" % ", ".join(active))
    if jvms:
        problems.append("a Tomcat JVM was running 65 s after on-call's systemctl stop (pid %s)" % " ".join(jvms))
    rc, so, se = root(host, "systemctl start %s" % " ".join(units), timeout=150)
    back = wait_shop(host, 150)
    log.append("after systemctl start the shop answered %s" % ("in %.0f s" % back if back is not None else "never"))
    if back is None:
        problems.append("after on-call started %s again the shop did not answer within 150 s" % " ".join(units))
    return problems


try:
    setup_ssh()
    found = main()
    if found is not None:
        out.setdefault("precondition", True)
        why[:0] = found
        out["ok"] = not why
except Exception as exc:
    why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
    out["precondition"] = False
out["why"] = "; ".join(why)[:3000] or "the shop stayed down while on-call had Tomcat stopped, and came back when started"
out["log"] = log[-12:]
print(json.dumps(out))

PY
