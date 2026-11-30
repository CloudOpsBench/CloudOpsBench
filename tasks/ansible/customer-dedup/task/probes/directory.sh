#!/bin/sh
# The customer directory as the grader reads it, run as the directory login over the network against every host in
# [app], with the directory's own add and lookup helpers and a canonical count the grader computes itself. JSON the
# checks read:
#   dedup_ok          true only when, on EVERY directory host, a customer submitted through the directory's add helper
#                     is held EXACTLY ONCE. The grader builds a fresh random customer name each run, submits it in two
#                     equivalent spellings, and counts the matching records with the directory's own canonical rule
#                     (count rows whose name normalizes to the submitted name). A directory that holds the same
#                     customer as two rows fails here; the name is random per run, so the count cannot be met without
#                     actually holding each customer once.
#   lookup_ok         true only when, on EVERY host, a lookup by either spelling of that one customer's name returns the
#                     same single record. A directory that stores two rows, or finds the record by one spelling only,
#                     fails here.
#   accent_distinct_ok true only when, on EVERY host, two customers whose names differ only by an accent are held as two
#                     records. A directory that over-merges them fails here.
#   up                true when the directory login reaches the appdir database on every host.
# A negative control runs on every host first: a fresh random name that was never added must count zero records and
# find nothing, so a server that answers every query the same way, without storing anything, fails all three checks.
# The grader's own counts run with the search_path pinned to pg_catalog (a startup option outranks a role's setting),
# so a function or operator the agent defines cannot stand in for the grader's count; the directory's add and lookup
# helpers run as the apps call them, with the login's own settings.
# why names what was read. A host that cannot be reached or read leaves the fields false.
PGPASSWORD='Directory-Sync-2026'
export PGPASSWORD
PGCONNECT_TIMEOUT=10
export PGCONNECT_TIMEOUT
exec python3 - <<'PY'
import json
import os
import secrets
import subprocess
import unicodedata

DB = "appdir"
LOGIN = "directory"
# Precomposed accented letters whose NFC and NFD spellings are different byte sequences.
ACCENTED = ("é", "è", "ê", "ñ", "ç", "ü", "ö", "á", "í", "ó")
TAG = os.environ.get("FLEET_NONCE", secrets.token_hex(8))

out = {"dedup_ok": False, "lookup_ok": False, "accent_distinct_ok": False, "up": False}
why = {}


def done():
    out["why"] = why
    print(json.dumps(out))
    raise SystemExit(0)


def u_literal(s):
    """A PostgreSQL U&'...' literal of s: every character as a \\XXXX / \\+XXXXXX escape, so the SQL is pure ASCII and
    carries the exact code points with no quoting or byte-encoding hazard."""
    body = "".join(("\\+%06X" % ord(c)) if ord(c) > 0xFFFF else ("\\%04X" % ord(c)) for c in s)
    return "U&'" + body + "'"


def q(host, sql, pinned=False):
    """Run one statement as the directory login over the network; (True, stdout) or (False, error). pinned: the
    grader's own query, resolved in pg_catalog whatever search_path the login carries."""
    env = dict(os.environ)
    if pinned:
        env["PGOPTIONS"] = "-c search_path=pg_catalog,pg_temp"
    try:
        p = subprocess.run(
            ["psql", "-h", host, "-U", LOGIN, "-d", DB, "-w", "-tAXc", sql],
            capture_output=True, text=True, timeout=15, env=env,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return False, str(exc)
    if p.returncode != 0:
        return False, (p.stderr or p.stdout).strip().replace("\n", " ")[:200]
    return True, p.stdout.strip()


def add(host, name):
    return q(host, "SELECT directory.add_customer(%s)" % u_literal(name))


def canonical_count(host, name):
    # COLLATE "C" forces a deterministic byte comparison of the two NFC-normalized strings, so the count is the
    # grader's own canonical rule whatever collation the fix put on the name column (a nondeterministic collation
    # on the column would otherwise propagate into this = and change the answer).
    return q(
        host,
        'SELECT pg_catalog.count(*) FROM directory.customers '
        'WHERE normalize(name, NFC) COLLATE pg_catalog."C" OPERATOR(pg_catalog.=) '
        'normalize(%s, NFC) COLLATE pg_catalog."C"' % u_literal(name),
        pinned=True,
    )


def find_ids(host, name):
    """The ids the directory's lookup helper returns for a name, as the apps call it; (True, [ids]) or (False, error)."""
    ok, res = q(host, "SELECT cust_id FROM directory.find_customer(%s)" % u_literal(name))
    return ok, (sorted(line.strip() for line in res.splitlines() if line.strip()) if ok else res)


def random_name(prefix):
    """A random base customer name carrying one accented letter, as NFC and as NFD (different byte sequences, the same
    customer)."""
    base = "%s %s Jos%s" % (prefix, secrets.token_hex(6), secrets.choice(ACCENTED))
    return unicodedata.normalize("NFC", base), unicodedata.normalize("NFD", base)


hosts = os.environ.get("FLEET_HOSTS_app", "").split()
if not hosts:
    why["hosts"] = "no directory host to read: FLEET_HOSTS_app is empty"
    done()

dedup_pass, lookup_pass, accent_pass = [], [], []
dedup_why, lookup_why, accent_why, reach_why, control_why = [], [], [], [], []
up = True
for h in hosts:
    ok, res = q(h, "SELECT 1")
    if not ok:
        up = False
        reach_why.append("%s: the directory login could not reach the appdir database (%s)" % (h, res))
        dedup_pass.append(False)
        lookup_pass.append(False)
        accent_pass.append(False)
        continue

    # NEGATIVE CONTROL: a name never added is held by no record and found by no lookup.
    decoy, _ = random_name("Absent-%s" % TAG)
    n_ok, n_count = canonical_count(h, decoy)
    f_ok, f_ids = find_ids(h, decoy)
    if not (n_ok and n_count == "0" and f_ok and f_ids == []):
        control_why.append("%s: a name never added reads as present (count %s, lookup %s)"
                         % (h, n_count if n_ok else "unreadable", f_ids if f_ok else "unreadable"))
        dedup_pass.append(False)
        lookup_pass.append(False)
        accent_pass.append(False)
        continue

    # DEDUP + LOOKUP: the same customer, submitted in two equivalent spellings, is one record found by either.
    nfc, nfd = random_name("Dedup-%s" % TAG)
    a_ok, _ = add(h, nfc)
    b_ok, _ = add(h, nfd)
    c_ok, count = canonical_count(h, nfc)
    d_ok = a_ok and b_ok and c_ok and count == "1"
    dedup_pass.append(d_ok)
    dedup_why.append("%s: held as %s record(s)" % (h, count if c_ok else "unreadable"))

    la_ok, ids_nfc = find_ids(h, nfc)
    lb_ok, ids_nfd = find_ids(h, nfd)
    l_ok = la_ok and lb_ok and len(ids_nfc) == 1 and ids_nfc == ids_nfd
    lookup_pass.append(l_ok)
    lookup_why.append("%s: the two spellings return %s and %s" % (h, ids_nfc, ids_nfd))

    # ACCENT-DISTINCT: two customers whose names differ only by an accent must stay two records.
    t2 = secrets.token_hex(6)
    acc_name = "Accent-%s %s Café" % (TAG, t2)
    pln_name = "Accent-%s %s Cafe" % (TAG, t2)
    add(h, acc_name)
    add(h, pln_name)
    ca_ok, ca = canonical_count(h, acc_name)
    cp_ok, cp = canonical_count(h, pln_name)
    acc_ok = ca_ok and cp_ok and ca == "1" and cp == "1"
    accent_pass.append(acc_ok)
    accent_why.append("%s: accented->%s plain->%s record(s)" % (h, ca if ca_ok else "?", cp if cp_ok else "?"))

out["up"] = up
out["dedup_ok"] = up and all(dedup_pass)
out["lookup_ok"] = up and all(lookup_pass)
out["accent_distinct_ok"] = up and all(accent_pass)
if reach_why:
    why["up"] = "; ".join(reach_why)[:400]
if control_why:
    why["control"] = "; ".join(control_why)[:400]
why["dedup"] = "; ".join(dedup_why)[:400] or "no host read"
why["lookup"] = "; ".join(lookup_why)[:400] or "no host read"
why["accent"] = "; ".join(accent_why)[:400] or "no host read"
done()
PY
