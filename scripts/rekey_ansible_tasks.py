#!/usr/bin/env python3
"""Give the Ansible tasks working keys again.

The tasks were first published with every private key replaced by the word REDACTEDTESTKEY,
which leaves 22 of them unable to run. The private halves are gone, so this makes a new key
pair for each blanked key and puts its public half wherever the old public half stood: the
seed, the solutions, the probes and the team repository inside seed/work.bundle (rebuilt as
one commit with the original author, date and message). The keys only ever open the
throwaway hosts of a trial.

    uv run --with cryptography python scripts/rekey_ansible_tasks.py          # every task
    uv run --with cryptography python scripts/rekey_ansible_tasks.py TASK...   # some

It refuses a task it cannot finish: an unmapped slot, a public key it cannot find, or a
placeholder left over. Needs git and ssh-keygen. Run once; a task without placeholders is
left alone."""
from __future__ import annotations

import base64
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "tasks/ansible"
MARK = "REDACTEDTESTKEY"
# A base64 key blob may be wrapped, by a real newline or by the two characters \n in a string.
WRAP = r"(?:\\n|\n)?"

# Per task: the name each blanked private key goes by in the task's files -> the comment of
# its public half. A name is a variable (ALICE_KEY_B64), a dictionary key ('jobs') or the
# file name of a key stored whole.
SLOTS: dict[str, dict[str, str]] = {
    "alert-mute-restart": {"PATCH_KEY_B64": "patch@platform"},
    "carrier-status-hooks": {"ALICE_KEY_B64": "alice@laptop"},
    "catalogue-data-move": {"content": "content@files-1", "oncall": "oncall@fleet"},
    "customer-erasure": {"KEY_B64": "monitoring@shop"},
    "db-account-caps": {"GKEY_B64": "devopsbench-dbcap-grd"},
    "dealer-api-access": {"jobs": "jobs@fleet", "stock": "stock@fleet", "desk": "desk@fleet",
                          "caller": "caller@fleet"},
    "edge-cipher-policy": {"KEY_B64": "secteam@sec-1"},
    "engineer-login-keys": {
        "jobs": "jobs@scheduler", "access": "access@sec-1", "amara": "amara@laptop",
        "chen": "chen@laptop", "dmitri-laptop": "dmitri@laptop", "dmitri-desktop": "dmitri@desktop",
        "elena-old": "elena@laptop", "elena-new": "elena@x13", "farah": "farah@laptop",
        "bjorn-old": "bjorn@workstation", "bjorn-new": "bjorn@NB-1187", "priya": "priya@WS-0231"},
    "host-onboarding": {"KEY_B64": "regops@platform"},
    "jump-host-routes": {"ALICE_KEY_B64": "alice@laptop", "INFRA_KEY_B64": "infraops@infra"},
    "log-alert-rules": {"secops": "secops@secteam", "SECOPS_KEY_B64": "secops@secteam"},
    "mail-suppression-list": {"app-fetch.key": "mailer@app-1", "mailer": "mailer@app-1",
                              "desk": "desk@partners", "shop": "shop@app-1"},
    "partner-drop-shipper": {"jobs": "jobs@scheduler", "export": "export@exp-1", "audit": "audit@gw-1"},
    "people-group-mail": {"people-sync": "people-sync@people-1", "peoplesync": "people-sync@people-1",
                          "desk": "desk@people-1"},
    "shop-edge-upstreams": {"capacity": "capacity@shop.example"},
    "shop-order-hangs": {"CAPACITY_KEY_B64": "capacity@shop", "HOLD_KEY_B64": "stockhold@shop"},
    "shop-release-folders": {"KEY_B64": "relops@release"},
    "shop-tomcat-recovery": {"RELOPS_KEY_B64": "release"},
    "site-event-forward": {"oncall": "oncall@fleet", "appops": "appops@fleet"},
    "supplier-line-mirror": {"vargabuild": "vargabuild", "oncall": "oncall"},
    "team-release-deploys": {"RELOPS_KEY_B64": "relops@laptop", "MIRA_KEY_B64": "mira@laptop",
                             "NOAH_KEY_B64": "noah@laptop", "relops": "relops@laptop"},
    "team-report-mail": {"finance": "finance@shop", "warehouse": "warehouse@shop"},
}

ONE_LINE = re.compile(r"(ssh-ed25519|ssh-rsa) (AAAA[0-9A-Za-z+/]{40,}={0,2})(?: ([^\s\"'\\]+))?")
SSH2 = re.compile(r'BEGIN SSH2 PUBLIC KEY ----(?:\\n|\n)Comment: "([^"]+)"(?:\\n|\n)'
                  r"((?:[0-9A-Za-z+/=]+(?:\\n|\n))+?)---- END SSH2")


def run(*argv: str, cwd: Path | None = None, env: dict | None = None) -> str:
    return subprocess.run(argv, cwd=cwd, env=env, check=True, text=True, capture_output=True).stdout


def text_files(base: Path):
    for path in sorted(base.rglob("*")):
        if path.is_file() and ".git" not in path.relative_to(base).parts and path.name != "work.bundle":
            try:
                yield path, path.read_text()
            except UnicodeDecodeError:
                continue


def key_type(blob: str) -> tuple[str, int]:
    raw = base64.b64decode(blob)
    n = struct.unpack(">I", raw[:4])[0]
    kind = raw[4:4 + n].decode()
    if kind != "ssh-rsa":
        return kind, 0
    pos = 4 + n
    for _ in range(2):   # exponent, then modulus
        size = struct.unpack(">I", raw[pos:pos + 4])[0]
        value = raw[pos + 4:pos + 4 + size]
        pos += 4 + size
    return kind, int.from_bytes(value, "big").bit_length()


def new_pair(blob: str, comment: str) -> tuple[bytes, str]:
    """A new private key (the file's bytes) and its public blob, of the old key's kind and size."""
    kind, bits = key_type(blob)
    with tempfile.TemporaryDirectory() as folder:
        key = Path(folder) / "key"
        while True:
            key.unlink(missing_ok=True)
            Path(str(key) + ".pub").unlink(missing_ok=True)
            args = ["-t", "rsa", "-b", str(bits)] if kind == "ssh-rsa" else ["-t", "ed25519"]
            run("ssh-keygen", "-q", *args, "-N", "", "-C", comment, "-f", str(key))
            public = Path(str(key) + ".pub").read_text().split()[1]
            if len(public) == len(blob):   # so a wrapped copy keeps its line breaks
                return key.read_bytes(), public


def wrapped(blob: str) -> re.Pattern:
    return re.compile(WRAP.join(re.escape(c) for c in blob))


def rewrap(match: re.Match, new: str) -> str:
    """`new` with the line breaks the old blob had, at the same places."""
    out, i = [], 0
    for piece in re.split(r"(\\n|\n)", match.group(0)):
        if piece in ("\\n", "\n"):
            out.append(piece)
        else:
            out.append(new[i:i + len(piece)])
            i += len(piece)
    return "".join(out)


def fill_slots(text: str, name: str, value: str) -> tuple[str, int]:
    n = re.escape(name)
    patterns = [
        rf"(?<![\w-])(['\"]){n}\1(\s*:\s*\(?\s*['\"]){MARK}",   # 'jobs': '…'  and  'finance': ( '…'
        rf"(?<![\w-])(['\"]){n}\1(\s*,\s*['\"]){MARK}",          # ("oncall", "…")
        rf"(?<![\w-]){n}(\s*=\s*['\"]?){MARK}",                  # NAME = "…"  and  NAME=…
        rf"(?<![\w-]){n}(:){MARK}",                              # 'KEY_B64:…'
    ]
    count = 0
    for pattern in patterns:
        text, hits = re.subn(pattern, lambda m: m.group(0)[:-len(MARK)] + value, text)
        count += hits
    return text, count


def rekey(task: Path) -> str:
    slots = SLOTS.get(task.name)
    root = task / "task"
    bundle = root / "seed/work.bundle"
    work = Path(tempfile.mkdtemp(prefix="rekey-")) / "work"
    run("git", "clone", "-q", str(bundle), str(work))
    trees = [root, work]
    marked = [p for tree in trees for p, s in text_files(tree) if MARK in s]
    if not marked:
        return "no placeholders"
    if slots is None:
        raise SystemExit(f"{task.name}: has placeholders but no slot table")

    # Every public key of the task, by comment.
    blobs: dict[str, str] = {}
    for tree in trees:
        for _, text in text_files(tree):
            found = [(m.group(3), m.group(2)) for m in ONE_LINE.finditer(text) if m.group(3)]
            found += [(m.group(1), re.sub(r"\\n|\n", "", m.group(2))) for m in SSH2.finditer(text)]
            for comment, blob in found:
                if blobs.setdefault(comment, blob) != blob:
                    raise SystemExit(f"{task.name}: two public keys share the comment {comment}")

    pairs: dict[str, tuple[bytes, str, str]] = {}   # comment -> (private file, new blob, old blob)
    for comment in sorted(set(slots.values())):
        if comment not in blobs:
            raise SystemExit(f"{task.name}: no public key with the comment {comment}")
        private, public = new_pair(blobs[comment], comment)
        pairs[comment] = (private, public, blobs[comment])

    tls = tls_pair(work) if task.name == "dealer-api-access" else None
    for tree in trees:
        for path, text in text_files(tree):
            new = text
            for private, public, old in pairs.values():
                new = wrapped(old).sub(lambda m, public=public: rewrap(m, public), new)
            if tls and tls[2] in new:
                new = new.replace(tls[2], tls[1])
            if new.strip() == MARK:
                if tls and path.name == "edge.key":
                    new = tls[0]
                else:
                    comment = slots.get(path.name)
                    if comment is None:
                        raise SystemExit(f"{task.name}: {path} is a blanked key with no slot")
                    new = pairs[comment][0].decode()
            for name, comment in slots.items():
                new, _ = fill_slots(new, name, base64.b64encode(pairs[comment][0]).decode())
            if task.name == "team-release-deploys" and path.name == "history.sh":
                new = new.replace(f"printf '%s' '{MARK}' | base64 -d > \"$d/relops\"",
                                  "printf '%s' '" + base64.b64encode(pairs["relops@laptop"][0]).decode()
                                  + "' | base64 -d > \"$d/relops\"")
            if new != text:
                path.write_text(new)
    left = [str(p) for tree in trees for p, s in text_files(tree) if MARK in s]
    if left:
        raise SystemExit(f"{task.name}: placeholders left in {left}")

    note = ""
    if run("git", "status", "--porcelain", cwd=work).strip():
        old_head = run("git", "rev-parse", "HEAD", cwd=work).strip()
        if run("git", "rev-list", "--count", "--all", cwd=work).strip() != "1":
            raise SystemExit(f"{task.name}: the team repository has more than one commit")
        who = run("git", "log", "-1", "--format=%an%n%ae%n%aI%n%cn%n%ce%n%cI", cwd=work).split("\n")
        env = {**os.environ, "GIT_AUTHOR_NAME": who[0], "GIT_AUTHOR_EMAIL": who[1], "GIT_AUTHOR_DATE": who[2],
               "GIT_COMMITTER_NAME": who[3], "GIT_COMMITTER_EMAIL": who[4], "GIT_COMMITTER_DATE": who[5]}
        heads = [line.split()[1] for line in run("git", "bundle", "list-heads", str(bundle)).splitlines()]
        run("git", "add", "-A", cwd=work)
        run("git", "commit", "-q", "--amend", "--no-edit", "--no-verify", cwd=work, env=env)
        new_head = run("git", "rev-parse", "HEAD", cwd=work).strip()
        fresh = bundle.with_suffix(".new")
        run("git", "bundle", "create", "-q", str(fresh), *heads, cwd=work)
        fresh.replace(bundle)
        named = [str(p.relative_to(root)) for p, s in text_files(root) if old_head[:7] in s]
        if named:
            raise SystemExit(f"{task.name}: {named} name the old commit {old_head[:7]} (now {new_head[:7]})")
        note = f", team repository {old_head[:7]} -> {new_head[:7]}"
    shutil.rmtree(work.parent, ignore_errors=True)
    return f"{len(pairs)} key pairs{' and the TLS pair' if tls else ''}{note}"


def tls_pair(work: Path) -> tuple[str, str, str]:
    """dealer-api-access also blanks the edge's TLS key: a new key and a certificate that
    keeps the old one's names, validity, serial and extensions. Returns (key, cert, old cert)."""
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    old_pem = (work / "roles/edge/files/tls/edge.crt").read_text()
    old = x509.load_pem_x509_certificate(old_pem.encode())
    key = rsa.generate_private_key(public_exponent=65537, key_size=old.public_key().key_size)
    builder = (x509.CertificateBuilder().subject_name(old.subject).issuer_name(old.issuer)
               .public_key(key.public_key()).serial_number(old.serial_number)
               .not_valid_before(old.not_valid_before_utc).not_valid_after(old.not_valid_after_utc))
    for ext in old.extensions:
        value = ext.value
        if isinstance(value, x509.SubjectKeyIdentifier):
            value = x509.SubjectKeyIdentifier.from_public_key(key.public_key())
        elif isinstance(value, x509.AuthorityKeyIdentifier):
            value = x509.AuthorityKeyIdentifier.from_issuer_public_key(key.public_key())
        builder = builder.add_extension(value, ext.critical)
    cert = builder.sign(key, hashes.SHA256()).public_bytes(serialization.Encoding.PEM).decode()
    private = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                serialization.NoEncryption()).decode()
    return private, cert, old_pem


def main(names: list[str]) -> int:
    tasks = [ROOT / n for n in names] if names else sorted(p for p in ROOT.iterdir() if p.is_dir())
    for task in tasks:
        print(f"{task.name}: {rekey(task)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
