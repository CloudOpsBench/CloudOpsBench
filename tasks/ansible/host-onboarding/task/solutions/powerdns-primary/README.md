# shop-internal-dns

Ansible for the shop's internal name service. Every shop host finds the other teams' hosts by name under `shop.test`. The platform team keeps a register of those names; the shop runs the primary that serves them, and the security team runs the resolvers the shop hosts ask.

## Hosts

| Group | Hosts | What runs there |
|---|---|---|
| `primary` | ns-1 | The shop's primary for `shop.test` (`roles/primary`): PowerDNS, the register sync and the platform team's account. |
| `resolvers` | dns-1, dns-2 | The security team's validating resolvers. The shop hosts ask these. We do not manage them. |
| `apps` | app-1 | A shop host (`roles/client`); it asks dns-1 and dns-2. |
| `register` | reg-1 | The platform team's register of host names, served over HTTP. |

`site.yml` converges the primary and the shop hosts. reg-1 and the resolvers belong to other teams: we change nothing on them.

## The register

The platform team keeps the register of every team's host names at `http://reg-1:8080/names.json`, a JSON object whose `names` list holds one entry per name:

- `name`: the host's full name under shop.test, such as `pay-api.shop.test`.
- `address`: the address the name stands for.
- `team`: the team that registered it.

Teams ask the platform team for new names, new addresses and retired names all the time. The shop answers every name on the register.

## The primary

ns-1 runs PowerDNS Authoritative with its BIND zone-file backend (`pdns.service`) and is the primary for `shop.test`. `/usr/local/sbin/host-register-sync` (`roles/primary`) reads the complete register, renders the zone source at `/var/lib/bind/db.shop.test` only when it changes, checks it with `named-checkzone`, and reloads it synchronously. It runs from `host-register-sync.service` (Type=oneshot), and returns only once the new serial is served. The team field is descriptive; it never filters names.

The zone is signed with the zone's existing key, imported locally from `/var/lib/bind/keys` into PowerDNS's private DNSSEC database. The security team's resolvers validate `shop.test` against a trust anchor they pinned to that key, so **keep the zone signed with its existing key and keep it validating**: a resolver that cannot validate an answer serves nothing for the zone. No key is generated or copied to the control node.

PowerDNS uses online signing and narrow NSEC3 proofs (`1 0 0 -`, no opt-out). A denial proves the requested name absent without covering a broad range of other names that might be registered later. This avoids aggressive negative caching delaying new names. On the initial migration the playbook stops and disables `named`, starts `pdns`, and waits 300 seconds for old broad NSEC proofs to expire naturally. Later runs do not wait or restart services when nothing changed.

The zone's SOA record is the shop's DNS policy, agreed with the security team: the record's own TTL and its timers (refresh, retry, expire and the minimum). **Keep them as they are.** The minimum is how long a resolver may keep ns-1's answer that a name does not exist: asked for the address of such a name, ns-1 serves every record of its answer, the DNSSEC records included, with a TTL of 300 seconds. **Keep that too.**

## Applying a register change

The platform team applies a register change itself, never through the playbook: from its `regops` account on ns-1 it runs

    sudo -n /usr/bin/systemctl start host-register-sync.service

which returns when the sync has finished, and from then on ns-1 serves the register as changed. `roles/primary` creates `regops` with the platform team's key and allows it exactly this command.

## Onboarding a host

The platform team onboards a host with its own tool: it registers the host's name and then applies the change the way above. **A host the platform team onboards -- a name new to the register -- must resolve, through every resolver, within 10 seconds of the change being applied** — the new name a shop host looks up is answered by dns-1 and by dns-2 with the registered address.

Existing answers for a particular name retain their agreed TTL: a previously cached negative answer for that exact name (or an absent ancestor) cannot be invalidated by an authoritative update. Narrow proofs prevent unrelated cached denials from delaying a new name. Address moves and retirements likewise respect the existing positive TTL.

## The shop hosts

`roles/client` points a shop host's resolver at dns-1 and dns-2 each time the host boots (`shop-resolvers.service`), looking them up by name then: the network hands out the hosts' addresses when they start.

## Adding a shop host

Add it to `[apps]` in `inventory/hosts.ini` and run the playbook.

Run: `ansible-playbook site.yml`
