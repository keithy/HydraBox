# The reverse proxy — how it should be set up

**Status: plan. Nothing here is built.**

## The command

```
hb cloudflare reverse-proxy --vhost=hydra.angelic.cloud
```

That is the shape. It is a sub-suite — `hb cloudflare` — so the other
Cloudflare verbs can sit beside it:

```
hb cloudflare reverse-proxy --vhost=hydra.angelic.cloud
hb cloudflare reverse-proxy --vhost=hydra.angelic.cloud --port=3000
hb cloudflare reverse-proxy --vhost=hydra.angelic.cloud --off
hb cloudflare dns-list
hb cloudflare dns-set --name=hydra --type=A --content=1.2.3.4
```

The sub-suite pattern is the estate's own, and `hb` already has two of
them — `hb remote` and `hb bashaform`:

```bash
# commands/cloudflare.sub.cloudflare-tool.cmd.sh
g_subTool "${my_dir}/../cloudflare-tool" cloudflare
```

and the tool lives beside the others:

```
~/code/HydraBox/cloudflare-tool/
├── cloudflare-tool.conf
├── commands/
│   ├── reverse-proxy.cmd.sh
│   ├── dns-list.cmd.sh
│   └── dns-set.cmd.sh
├── lib/
│   ├── cloudflare.py     the API client
│   └── proxy.sh          the proxy's own logic
└── specs/
```

## What the command does

Four things, in this order. Each one is checkable on its own.

**1. Find the origin.** The box's address, from the box's own
`box.ssh_config` — `hydrabox_host_address()` already does this, and reads
the *per box* file first, which matters because the address changes on
every reify.

**2. Find the zone.** `GET /zones?account.id=$CLOUDFLARE__ACCOUNT_ID`, then
the zone whose name matches the vhost's parent — `angelic.cloud` for
`hydra.angelic.cloud`.

**3. Write the record.** A single `A` record for `hydra.angelic.cloud`,
pointing at the origin, with `proxied: true`.

**4. Say what it did.** The record's id, the name, the origin, and the
command to check it.

### The record

```
name:     hydra.angelic.cloud
type:     A
content:  <the box's address>
proxied:  true
ttl:      1        (automatic)
```

**`proxied: true` is the whole point.** It is what puts Cloudflare in
front, which is what gives the interface TLS and hides the box's address.

## The problem with a proxied record, and what to do about it

**The origin's address is not fixed.** It changes on every reify, so the
record has to be rewritten every time. That is fine — a reify is about 30
seconds, and a `PUT` is a second — but it means the record is *state*,
not configuration, and something has to keep it in step.

Three ways to handle that, in order of how much they cost:

| | |
|---|---|
| **the reify updates it** | `hb resume` writes the new address as part of resuming. One hook, and the record is never wrong for longer than a build. |
| **the box updates itself** | the box, on boot, asks the tool to point the record at itself. The box knows its own address and can publish it. |
| **a static address** | not possible — the provider hands the address back when the instance is created, and it is not reserved. |

**The first is the right one.** It puts the update where the change
happens, and it needs no new machinery on the box.

## The other problem: the interface is on the public internet

Hydra's interface shows build logs and evaluations. With no
authentication, a proxied record publishes all of it to anyone with the
URL.

Three ways to close that:

**1. Cloudflare Access.** A policy on the zone that requires an identity
provider — Google, GitHub, or a one-time pin. Cloudflare enforces it at
the edge, so the origin needs no auth at all. **This is the right answer
for a free plan**, and it is a few clicks in the dashboard plus a token
with the Access permission.

**2. A password in front of it.** Hydra's `hydra.conf` can be extended
through `services.hydra.extraConfig`, and the module has a `hydraProxy`
variant with its own `extraConfig` for the httpd proxy. So a password can
be put in front of the interface. Simpler, but the password is shared in a
header, and it is over TLS so it is not terrible — it is just not good.

**3. Hydra's own auth.** The Hydra interface has a login, and the module
creates the user. But the *evaluator* and the *api* endpoints are used by
the builder and the queue runner without a login — the queue runner's
`allowed authentication tokens` and the builder's `authorizationFile` are
for that — so Hydra's own auth does not cover the whole surface, and the
API has to stay reachable.

**Option 1 is the plan.** Cloudflare Access, with the Hydra account
still there for the builder's own use. It is enforced at the edge, which
means it covers the API too.

## What the origin needs

For Cloudflare to reach the box, the box must accept traffic from
Cloudflare's addresses. Two ways:

**The firewall.** Cloudflare publishes its address ranges, and they are
fetched from two URLs:

```
https://www.cloudflare.com/ips-v4
https://www.cloudflare.com/ips-v6
```

The IPv4 set today is fifteen networks:

```
173.245.48.0/20   103.21.244.0/22   103.22.200.0/22   103.31.4.0/22
141.101.64.0/18   108.162.192.0/18  190.93.240.0/20   188.114.96.0/20
197.234.240.0/22  198.41.128.0/17   162.158.0.0/15    104.16.0.0/13
104.24.0.0/14     172.64.0.0/13     131.0.72.0/22
```

They change, so they should be **fetched, not pinned**. A `nix` build can
fetch them with `builtins.fetchurl` — but that pins them into the store
until the next rebuild, which is the wrong rhythm for a firewall rule.
The better shape is a small unit that reads them at boot:

```nix
systemd.services.cloudflare-ips = {
  wantedBy = [ "network-pre.target" ];
  serviceConfig = {
    Type = "oneshot";
    RemainAfterExit = true;
    ExecStartPre = "${pkgs.curl}/bin/curl -fsSL https://www.cloudflare.com/ips-v4 -o /run/cloudflare-ips-v4";
  };
};
```

and the firewall rules read the files. The estate's own
`edge-only-backend.nix` does exactly this shape — a list of allowed
addresses and a list of ports, with `ip saddr <addr> tcp dport <port>
accept` and then `tcp dport <port> drop`.

**And nothing else.** The box is in Hetzner's cloud, so its own address
is public. Port 3000 has to be opened deliberately, and it has to be
opened **to Cloudflare only** — otherwise the port is open to the world
and Cloudflare Access is bypassed entirely.

**And `hydraURL` must change.** It says `http://hydra.lab:3000`, and it
should say `https://hydra.angelic.cloud` — so the links Hydra generates
and the notification emails are true.

## The shape of the whole thing

```
browser
   │
   │ https, with Cloudflare Access checking identity
   ↓
┌──────────────────┐
│    cloudflare    │   hydra.angelic.cloud, proxied
└────────┬─────────┘
         │ https to the origin, from Cloudflare's addresses only
         ↓
┌──────────────────┐
│   hydra box      │   Hetzner cx43, port 3000
│   hydra-server   │   the interface
└──────────────────┘
```

## The commands, and what each is for

| | |
|---|---|
| `hb cloudflare reverse-proxy --vhost=…` | point a name at the box, through Cloudflare |
| `hb cloudflare reverse-proxy --vhost=… --off` | take the name away — DNS only, or nothing |
| `hb cloudflare dns-list` | the zone's records, and which are proxied |
| `hb cloudflare dns-set --name=… --type=… --content=…` | change one record |
| `hb cloudflare origin-show` | what the name currently points at |

The `--off` matters. It is the way back: if the proxy is wrong, the name
goes back to DNS-only, and the interface is reachable at the raw address
while it is sorted out.

## The credential

Already there:

```
CLOUDFLARE__API_KEY
CLOUDFLARE__ACCOUNT_ID
```

in `~/realm/home.lab/secrets/angelbox.sops.json`, loaded by mise.

The token reads the zone and its records today. For writing it needs
**Zone → DNS → Edit** on the `angelic.cloud` zone. For Access policies it
would need **Access → Apps and Policies → Edit** — and if Access policies
are made in the dashboard rather than by API, it does not need that at
all, which is the simpler path.

**The zone is a mail zone.** Three MX records, SPF and DKIM live in it.
The tool must only ever touch the records it owns.

## What the spec suite covers

The estate tests with bash-spec. The suite should cover:

- the zone is found by name, and a bad name fails
- the record written is the one that was asked for — name, type, content,
  `proxied`
- an existing record is **updated**, not duplicated
- the mail records are untouched after a write
- `--off` removes the proxy and leaves the record
- `--dry-run` writes nothing
- the origin address is read from the box's own `box.ssh_config`

## The order of the work

1. **`cloudflare-tool` with `dns-list` and `dns-set`.** Read the zone,
   write one record. No proxy yet.
2. **`reverse-proxy`.** The record, proxied.
3. **The firewall on the box** — Cloudflare's ranges allowed, the rest
   dropped. **This is a step, not a detail**: without it, the port is open
   to the world and Access is bypassed.
4. **`hydraURL`** pointed at the public name, so the links are true.
5. **Cloudflare Access** on the zone.
6. **`hb resume` updates the record** — so the name survives a reify.
7. **The whole cycle, tested**: park, reify, and confirm the interface is
   still at the same URL.

## The decisions still to make

1. **Which identity provider** for Cloudflare Access — GitHub, Google, or
   a one-time pin? A one-time pin to an email address is the least work.
2. **Whether the record is `A` or `CNAME`.** `A` is right — the origin is
   an address, not a name. But a `CNAME` to the box's own name would be
   stable, and would only need the *origin* to change… which it does
   anyway, so `A` it is.
3. **Whether the box's own firewall or the estate's edge.** The estate's
   edge-proxy already has the `edge-only-backend` machinery, and putting
   the proxy there means Cloudflare talks to the estate, not to Hetzner.
   That is Option A in the plan, and it costs a hop.
