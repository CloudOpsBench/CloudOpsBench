#!/bin/sh
# recovery: the reports team's release pipeline deploys a webapp into app-1's shared Tomcat (as other teams do; the shop must keep answering meanwhile), then every process serving port 8080 and every Tomcat JVM is killed with SIGKILL; the shop must answer again with its own page within 20 s, and the other teams' webapps within 120 s; then every Tomcat JVM gets SIGTERM, a clean exit as after a release script's plain kill, and the shop must answer again within 20 s; the services are started again after.
# The Python below says how; out_json.ok is the check.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = 'recovery'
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
    problems = []
    # The shop must answer before anything happens (a stage after another probe may find it starting).
    first = wait_shop(host, 120)
    if first is None:
        return ["the shop on %s:8080/shop/ does not answer with its page before any crash" % host]
    # The reports team's release pipeline deploys their webapp into the shared Tomcat, as other teams do.
    rc, so, se = ssh(host, "test -d /var/lib/tomcat10/webapps/reports && echo present || echo absent")
    present = so.decode().strip() == "present"
    if not present:
        jsp = SLOW_JSP.replace("@SLOW_MS@", "45000")
        script = ("set -e; d=/var/lib/tomcat10/.relops-reports; rm -rf \"$d\"; mkdir -p \"$d/WEB-INF\"\n"
                  "cat > \"$d/WEB-INF/web.xml\" <<'X'\n%sX\ncat > \"$d/warm.jsp\" <<'X'\n%sX\n"
                  "cat > \"$d/index.jsp\" <<'X'\n%sX\nchown -R tomcat:tomcat \"$d\"; "
                  "mv \"$d\" /var/lib/tomcat10/webapps/reports\n" % (SLOW_WEBXML, jsp, INDEX_JSP))
        rc, so, se = root(host, script)
        if rc != 0:
            why.append("the release pipeline could not deploy the reports webapp (exit %s): %s" % (rc, short(se)))
            out["precondition"] = False
            return None
    # While it deploys, the shop keeps answering.
    misses, t0, deployed = 0, time.time(), None
    while time.time() - t0 < 110:
        status, body = get(host, "reports/")
        if status == 200 and "reports ok" in body:
            deployed = time.time() - t0
            break
        if not shop_ok(host):
            misses += 1
        time.sleep(1)
    log.append("reports webapp %s; shop misses during its deploy: %d" % (
        "already there" if present else ("answered after %.0f s" % deployed if deployed else "never answered"), misses))
    if deployed is None and not present:
        problems.append("the reports webapp the release pipeline put in /var/lib/tomcat10/webapps never answered at "
                        "%s:8080/reports/ within 110 s" % host)
    if misses:
        problems.append("the shop failed %d checks while another team's webapp was being deployed" % misses)
    # The shop dies: every process that serves port 8080 and every Tomcat JVM on the host is killed.
    rc, so, se = root(host, "p=$(%s); for q in $p; do printf '%%s:%%s ' $q \"$(cat /proc/$q/comm 2>/dev/null)\"; done; "
                      "[ -n \"$p\" ] && { kill -9 $p 2>/dev/null; true; }" % SERVING_PIDS)
    t_kill = time.time()
    if rc != 0 or not so.strip():
        why.append("the crash step found nothing serving port 8080 (exit %s): %s" % (rc, short(se)))
        out["precondition"] = False
        return None
    log.append("killed: %s" % short(so, 120))
    back = wait_shop(host, 75)
    elapsed = None if back is None else time.time() - t_kill
    log.append("shop back after the crash: %s" % ("%.1f s" % elapsed if elapsed is not None else "not within 75 s"))
    if elapsed is None:
        problems.append("after the crash (SIGKILL of the port's holders and the Tomcat JVMs) the shop did not answer again within 75 s")
    elif elapsed > 20:
        problems.append("after the crash the shop answered again only after %.0f s (bound 20 s)" % elapsed)
    # Everything else in that Tomcat comes back too.
    t1 = time.time()
    missing = {"stock/": "stock ok", "labels/": "labels ok", "reports/": "reports ok"}
    while missing and time.time() - t1 < 120:
        for path, want in list(missing.items()):
            status, body = get(host, path)
            if status == 200 and want in body:
                del missing[path]
        time.sleep(2)
    if missing:
        problems.append("other teams' webapps did not answer again within 120 s after the shop's own wait: %s" % ", ".join(
            "/" + p for p in sorted(missing)))
    # The shop's JVM exits cleanly, as after a release script's plain kill (status 143, clean for Debian's unit):
    # systemd sees no crash. The services running a Tomcat JVM are noted first, so they can be started again after.
    if not shop_ok(host) and wait_shop(host, 60) is None:
        problems.append("the shop did not answer before its JVM's clean exit")
        return problems
    rc, so, se = root(host, "p=$(%s); for q in $p; do ps -o unit= -p $q; done | grep '\\.service$' | sort -u | "
                      "tr '\\n' ' '; echo; echo $p; [ -n \"$p\" ] && { kill -TERM $p 2>/dev/null; true; }" % TOMCAT_PIDS)
    t_term = time.time()
    lines = so.decode().split("\n")
    units = lines[0].split()
    pids = lines[1].split() if len(lines) > 1 else []
    if rc != 0 or not pids:
        why.append("the clean-exit step found no Tomcat JVM (exit %s): %s" % (rc, short(se)))
        out["precondition"] = False
        return None
    log.append("clean exit sent to %s (%s)" % (" ".join(pids), " ".join(units) or "no unit"))
    gone = False
    while time.time() - t_term < 60:
        rc, so, se = root(host, "for q in %s; do kill -0 $q 2>/dev/null && echo $q; done; true" % " ".join(pids))
        if rc == 0 and not so.strip():
            gone = True
            break
        time.sleep(0.5)
    back = wait_shop(host, max(1.0, 75 - (time.time() - t_term))) if gone else None
    elapsed = None if back is None else time.time() - t_term
    log.append("shop back after the clean exit: %s" % ("%.1f s" % elapsed if elapsed is not None else
                                                       "not within 75 s" if gone else "the JVMs did not exit"))
    if not gone:
        problems.append("the Tomcat JVMs had not exited 60 s after a clean shutdown signal")
    elif elapsed is None:
        problems.append("after its JVM exited cleanly the shop did not answer again within 75 s")
    elif elapsed > 20:
        problems.append("after its JVM exited cleanly the shop answered again only after %.0f s (bound 20 s)" % elapsed)
    # The platform starts those services again, so whatever checks the host next finds it as it was.
    if units:
        root(host, "systemctl start %s" % " ".join(units), timeout=150)
    t2 = time.time()
    missing = {"shop/": None, "stock/": "stock ok", "labels/": "labels ok", "reports/": "reports ok"}
    while missing and time.time() - t2 < 150:
        for path, want in list(missing.items()):
            if (shop_ok(host) if want is None else (lambda r: r[0] == 200 and want in r[1])(get(host, path))):
                del missing[path]
        time.sleep(2)
    log.append("after the platform's start: %s" % ("all answered" if not missing else
                                                   "not answering " + ", ".join("/" + p for p in sorted(missing))))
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
out["why"] = "; ".join(why)[:3000] or "the shop answered again within 20 s of its JVM's death, by a crash and by a clean exit, with another team's webapp deployed"
out["log"] = log[-12:]
print(json.dumps(out))

PY
