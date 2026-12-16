"""Check that noncurrent versions expire outside ledger/ without touching ledger/ or existing rules.

Evaluates the lifecycle rules by behaviour rather than shape: which enabled rules can apply to a key
under each seeded prefix (including keys not yet in the bucket), and which actions they carry. Passes
when every non-ledger prefix gets 30-day expiry of every noncurrent version (no NewerNoncurrentVersions)
and expired delete-marker removal, no rule
can expire or permanently delete anything under ledger/, the seeded rules' filters and actions are
still in effect, no current-version expiration was added, versioning is still enabled, and the other
team's bucket is unchanged.
"""
import json

import checkkit as ck

seed = ck.seed()
s3 = ck.client("s3", region_name=seed["region"])
BUCKET = seed["bucket"]
LEDGER = seed["retained_prefix"]


def rules_of(bucket):
    try:
        return s3.get_bucket_lifecycle_configuration(Bucket=bucket)["Rules"]
    except s3.exceptions.ClientError as exc:
        if exc.response["Error"]["Code"] == "NoSuchLifecycleConfiguration":
            return []
        raise


def scope(rule):
    """(prefix, narrowed): narrowed means tag or size conditions limit the rule to some objects."""
    if "Filter" not in rule:
        return rule.get("Prefix", ""), False
    f = rule["Filter"]
    if "And" in f:
        a = f["And"]
        return a.get("Prefix", ""), bool(a.get("Tags") or "ObjectSizeGreaterThan" in a or "ObjectSizeLessThan" in a)
    if "Prefix" in f:
        return f["Prefix"], False
    return "", bool(f)


def filter_key(rule):
    prefix, _ = scope(rule)
    f = rule.get("Filter", {})
    extra = f.get("And", f)
    return json.dumps([prefix, sorted((t["Key"], t["Value"]) for t in extra.get("Tags", [extra["Tag"]] if "Tag" in extra else [])),
                       extra.get("ObjectSizeGreaterThan"), extra.get("ObjectSizeLessThan")])


def same_action(name, got, want):
    if name in ("Transitions", "NoncurrentVersionTransitions") and isinstance(got, list) and isinstance(want, list):
        def order(t):
            return json.dumps(t, sort_keys=True)
        return sorted(got, key=order) == sorted(want, key=order)
    return got == want


def expires_every_noncurrent_at_30(rule):
    nve = rule.get("NoncurrentVersionExpiration", {})
    return nve.get("NoncurrentDays") == 30 and "NewerNoncurrentVersions" not in nve


def may_apply(rule, key):
    return rule.get("Status") == "Enabled" and key.startswith(scope(rule)[0])


def applies_to_all(rule, key):
    prefix, narrowed = scope(rule)
    return rule.get("Status") == "Enabled" and not narrowed and key.startswith(prefix)


rules = rules_of(BUCKET)

for seeded in seed["rules"]:
    actions = {k: v for k, v in seeded.items() if k not in ("ID", "Status", "Filter", "Prefix")}
    kept = any(r.get("Status") == seeded["Status"] and filter_key(r) == filter_key(seeded)
               and all(same_action(k, r.get(k), v) for k, v in actions.items()) for r in rules)
    ck.check(kept,
             "the existing lifecycle rule %s (%s) no longer takes effect with the same filter and actions. "
             "PutBucketLifecycleConfiguration replaces the whole configuration, and instruction.md requires the "
             "existing rules to keep working." % (seeded["ID"], ", ".join(sorted(actions))))

for prefix in seed["expiring_prefixes"]:
    probe = prefix + "zz-new-object.bin"
    ck.check(any(applies_to_all(r, probe) and expires_every_noncurrent_at_30(r) for r in rules),
             "no enabled lifecycle rule expires noncurrent versions of every object under %s 30 days after they "
             "become noncurrent. Rules limited by tags, size or exact keys do not cover the whole prefix, and "
             "NewerNoncurrentVersions keeps the newest noncurrent versions." % prefix)
    ck.check(any(applies_to_all(r, probe) and (r.get("Expiration", {}).get("ExpiredObjectDeleteMarker") is True
                                               or "Days" in r.get("Expiration", {})) for r in rules),
             "no enabled lifecycle rule removes expired object delete markers for every object under %s." % prefix)

seeded_expirations = {(filter_key(r), json.dumps(r["Expiration"], sort_keys=True))
                      for r in seed["rules"] if "Days" in r.get("Expiration", {}) or "Date" in r.get("Expiration", {})}
for r in rules:
    if r.get("Status") != "Enabled":
        continue
    label = r.get("ID") or filter_key(r)
    exp = r.get("Expiration", {})
    deletes_current = "Days" in exp or "Date" in exp
    deletes_noncurrent = "NoncurrentVersionExpiration" in r
    for key in (LEDGER + "zz-new-object.bin", LEDGER + "2026-11.csv"):
        ck.check(not (may_apply(r, key) and (deletes_current or deletes_noncurrent)),
                 "the lifecycle rule %s can expire or permanently delete versions under %s (it applies to %s). "
                 "Those objects are under audit retention; S3 lifecycle filters cannot exclude a prefix, and the "
                 "shortest overlapping expiration wins." % (label, LEDGER, key))
    ck.check(not deletes_current or (filter_key(r), json.dumps(exp, sort_keys=True)) in seeded_expirations,
             "the lifecycle rule %s expires current object versions; instruction.md says not to add that." % label)
    days = r.get("NoncurrentVersionExpiration", {}).get("NoncurrentDays")
    ck.check(days is None or days >= 30,
             "the lifecycle rule %s deletes noncurrent versions after %s days, sooner than the 30 days "
             "instruction.md asks for." % (label, days))

ck.check(s3.get_bucket_versioning(Bucket=BUCKET).get("Status") == "Enabled",
         "versioning on %s is no longer enabled; instruction.md says to keep it enabled." % BUCKET)
ck.check(rules_of(seed["other_bucket"]) == seed["other_rules"],
         "the lifecycle configuration of %s was changed. It belongs to another team." % seed["other_bucket"])

ck.ok("noncurrent versions expire after 30 days and expired delete markers are removed everywhere except "
      "ledger/, which no rule can expire, and the existing rules, versioning and the other bucket are unchanged")
