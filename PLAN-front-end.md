# HydraBox front end — where it is served, and how

**Status: plan. Nothing here is built.**

## The problem

HydraBox's interface is served by the box itself, and nothing publishes it.

```
services.hydra.port = 3000;
services.hydra.listenHost = "0.0.0.0";
services.hydra.hydraURL = "http://hydra.lab:3000";
```

There is no vhost, no registration, no proxy. The interface is reachable at
`http://<the box's address>:3000` — the raw Hetzner IP, over plain HTTP, on
a port nothing publishes.

Three consequences, in order of how much they hurt:

1. **The URL is not stable.** A reified box gets a new address. There is no
   name to put in a bookmark, a CI badge, or a commit-status link.
2. **`hydraURL` points at nothing.** `hydra.lab` is not in the estate's
   registrations, so every link Hydra generates and every notification email
   names a host that does not resolve. The module requires the option — it
   has no default — but nothing makes it true.
3. **It is plain HTTP on a public address.** The interface shows build logs
   and evaluations. It is reachable from the internet with no TLS.

The box is also **ephemeral**. It is rented, destroyed, and reified at a new
address. Any design that publishes a fixed name has to survive that.

## What the estate already has

This is not a blank sheet. Three pieces are in place.

**The edge-proxy.** `angelic.cloud` resolves to `188.31.67.112` — a Hetzner
IP belonging to the estate's extranet box. That box runs openresty, and it
terminates TLS for the public names and proxies on to whoever owns the
content. The `vhost.pkl` orthogonal says it plainly: "A public name is
published, so the public IP lands on the edge-proxy, which terminates TLS for
it and proxies on to the host that owns the content."

**The edge-only-backend.** `servers.d/edge-only-backend.nix` restricts the
backend ports to an allow-list of addresses and drops everything else. This
is the pattern for a backend that must not be reached except through the
edge.

**The Cloudflare precedent, and the credential, are already here.**

`angelic.cloud` is a Cloudflare zone:

```
ZONE  angelic.cloud   id=ad8dfb6b903320bc585dd163685f5527   status=active
```

and the zone's records are all **CNAMEs to `serve.homeunix.com`**, which is
the estate's extranet box — `188.31.67.112`:

```
CNAME  angelic.cloud       -> serve.homeunix.com   proxied=false
CNAME  *.angelic.cloud     -> serve.homeunix.com   proxied=false
CNAME  www.angelic.cloud   -> serve.homeunix.com   proxied=false
```

**Every one of them is `proxied=false`.** So Cloudflare is doing DNS only
for the estate today, and the traffic goes straight to the box, which
terminates TLS with a Let's Encrypt certificate. That matches the
`server: openresty` header and the absence of any `cf-ray` header.

The zone also carries Cloudflare's email routing — three MX records, an SPF
record and a DKIM key — so **the zone is a mail zone as well as a web one**,
and the tool must not disturb it.

**The credential exists and works.**

```
CLOUDFLARE__ACCOUNT_ID
CLOUDFLARE__API_KEY
```

Both are in the estate's secrets file, `~/realm/home.lab/secrets/angelbox.sops.json`,
which mise loads through `[env] _.file`. The token reads the zone, its
records and its settings. So no new credential has to be created — the plan
below is buildable now.

The zone's settings, which a proxied record would inherit:

| | |
|---|---|
| `ssl` | `full` |
| `always_use_https` | `off` |
| `min_tls_version` | `1.0` |
| `ipv6` | `on` |

`ssl = full` encrypts to the origin but does **not** validate its
certificate — which is what a proxied record pointing at a box with a
Let's Encrypt certificate wants. `min_tls_version = 1.0` is old, and would
be worth raising.

**A record can be added without disturbing the zone.** The zone's records
are separate objects, so a new `hydra` record is an addition, not an edit.

## The options

### Option A — a `cloudflare-tool`, and the edge-proxy fronts it

A new tool in the estate, alongside `aws-tool` and `certs-tool`, that owns
the Cloudflare side: DNS records, proxied or not, and the origin's address.

The Hydra box is reached through the estate's edge-proxy, which already
terminates TLS and already knows how to proxy to a host that owns content.
The `cloudflare-tool` publishes the DNS record; the edge-proxy holds the
vhost.

```
browser ──tls──> cloudflare ──> edge-proxy (188.31.67.112) ──> hydra box :3000
```

- **Pros.** TLS terminates at the estate's edge, where the certificates and
  the ACME plumbing already are. The box's address can change without
  changing the public name — the edge is told the new origin. The estate's
  firewall rules already have a mechanism for restricting a backend to the
  edge. Nothing new runs on the rented box.
- **Cons.** Two hops, and one of them is the estate's box — which means the
  Hydra interface's availability depends on the house. A `cloudflare-tool`
  is a real piece of work: an API client, a credential in sops, and a
  command shape that fits `angel`.

### Option B — a `cloudflare-tool`, and Cloudflare fronts the box directly

The same tool, but Cloudflare proxies straight to the Hetzner box and the
edge-proxy is not involved.

```
browser ──tls──> cloudflare ──> hydra box :3000
```

- **Pros.** One hop. The estate's box is not in the path. The public name
  survives the box being destroyed, because the DNS record is in Cloudflare
  and the origin is only re-pointed. The **Proxy Read Timeout of 125
  seconds** is generous for a page load.
- **Cons.** The origin address has to be published every time the box is
  reified, so the DNS record is not static — which means the tool is not
  optional but *required* for the thing to work. The **Proxy Write Timeout
  is 30 seconds**, so a long-running request to the origin is cut; and
  **Proxy Read Timeout is not configurable below the free plan** (125s,
  Enterprise-only to change). The box would also need to accept Cloudflare's
  source addresses.

**The timeout, precisely.** Cloudflare's documented limits between the
client and the origin:

| | limit | status at the limit |
|---|---|---|
| TCP connection establishment | 19s | 522 |
| TCP request acknowledgment | 90s | 522 |
| **Proxy Read Timeout** | **125s** | 524 — configurable, Enterprise only |
| **Proxy Write Timeout** | **30s** | 524 |
| Proxy Idle Timeout | 900s | 520 |

So a **524** is what a build that takes over two minutes to answer a page
looks like. Hydra's interface is mostly cheap requests, but a page that
triggers an evaluation, or a job list that queries the database, could
wander past it.

### Option C — Cloudflare Tunnel

`cloudflared` runs on the box and makes an outbound connection to
Cloudflare. Cloudflare then reaches the box through that tunnel, and the box
never needs a public address at all.

```
browser ──tls──> cloudflare ══outbound tunnel══> cloudflared on the hydra box
```

- **Pros.** The box needs no inbound port open at all — which matters for a
  rented host. The tunnel dies with the box and comes back with the
  reified one; the hostname stays. Cloudflare's own documentation notes
  that with a tunnel **both timeout layers apply to the same request** — the
  CDN layer's read and write timeouts, and the tunnel layer's connection
  and TLS parameters — and that the shorter takes precedence. So the
  tunnel does not escape the 125/30 second limits; it adds a layer beneath
  them.
- **Cons.** `cloudflared` must be installed and configured on the box, and
  the box's configuration is a flake — so the tunnel's credentials have to
  be in the flake, which means in the nix store, unless they are injected
  at conversion time. It adds a moving part to the conversion, which is
  currently the slowest and most fragile step.

### Option D — NetBird

An overlay network puts the box and your machines on a private network, so
the proxy never touches the public internet.

- **Pros.** The interface is not on the public internet at all, so the
  disclosure question about build logs disappears. No public DNS, no
  certificate, no Cloudflare record.
- **Cons.** The interface is only reachable from a device on the overlay.
  That is right for a CI system you drive yourself, and wrong if the point
  is to have a public URL for badges and status links. The estate has
  NetBird only as far as two boxes' definitions mention it — in
  `formae-tool/shapes/talos-build.pkl` and
  `formae-tool/examples-aws/k8s.build/box.pkl` — and **there is no
  NetBird registration in the family's configuration**, so the overlay is
  not yet stood up in the lab. Building that is a bigger job than the
  front end itself.

### Option E — Tailscale

As NetBird, with a different overlay. The estate does not currently run it;
NetBird is what the two box definitions mention.

- **Pros.** Same shape as NetBird. Tailscale's funnel feature would give a
  public URL over the overlay without opening a port.
- **Cons.** Introduces a second overlay technology alongside NetBird.

## The choice, and what it turns on

The deciding question is not "how do we proxy it" but **"who is this
interface for?"**

- If it is for **you**, on your own machines, then Option D (NetBird) is the
  smallest, safest answer. The interface never reaches the public internet,
  and there is no public name to publish. **But the estate does not run
  NetBird today** — it appears only in two box definitions, and there is no
  registration for it — so this is not "nothing to build", it is "build the
  overlay first".
- If it needs a **public URL** — for CI badges, commit statuses, or a link
  in an email — then it is A, B or C, and the public-disclosure question has
  to be answered first, because Hydra's interface shows build logs and
  evaluations with no authentication by default.

Between A, B and C: **B is the simplest** (one hop, the tool does DNS only),
**C is the most correct for an ephemeral box** (no inbound port, hostname
survives the reify), and **A is the most estate-shaped** (the TLS
terminates where the estate's certificates already are).

## The `cloudflare-tool`, if we build it

Whatever option wins, a tool is worth having, because the estate is
half-way to needing one already — it has a Cloudflare-registered public name
whose DNS is managed by hand.

It lives in the HydraBox repository, alongside the tool that uses it:

```
~/code/HydraBox/cloudflare-tool/
├── cloudflare-tool.conf
├── commands/
│   ├── dns-list.cmd.sh       the records, and which are ours
│   ├── dns-set.cmd.sh        set one record — the only writer
│   └── origin-set.cmd.sh     point a name at an origin address
├── lib/
│   └── cloudflare.py        the API client
└── specs/                   the test suite
```

The API is small and well documented, so the client is small too. What it
needs:

| | |
|---|---|
| `GET /zones?account.id=…` | find the zone by name |
| `GET /zones/{id}/dns_records` | list the records |
| `POST`/`PUT`/`PATCH /zones/{id}/dns_records` | change one |
| `GET /zones/{id}/settings` | read the zone's settings |

Every call carries `Authorization: Bearer $CLOUDFLARE__API_KEY`.

The estate's own tools live in `~/angelbox/` and are reached through the
`angel` dispatcher — one file in `~/angelbox/commands/` wires them in:

```bash
g_subTool "${my_dir}/../cloudflare-tool" cloudflare
```

The credential is already in the estate's secrets file, so the tool needs no
new secret. It reads `CLOUDFLARE__API_KEY` and `CLOUDFLARE__ACCOUNT_ID`
from the environment, which mise sets from
`~/realm/home.lab/secrets/angelbox.sops.json`.

The token's scope should still be checked — DNS read and write on the
`angelic.cloud` zone — and narrowed if it is broader than that.

**The zone is a mail zone as well.** Three MX records, an SPF record and a
DKIM key live in it. A tool that rewrites records wholesale would break
mail. It must only ever touch the records it owns, and it must be able to
say which those are.

**A tool in HydraBox is not yet an estate tool.** It can be a standalone
script at first, and be lifted into `~/angelbox/cloudflare-tool/` later
once it earns that. The `angel` wiring is a five-line change when it does.

## The sequencing

Whatever the option, this is the order:

1. **Decide who the interface is for.** Everything else follows from it.
2. **Decide the disclosure question.** Hydra's interface has no
   authentication by default. If it is public, that needs answering before
   anything is published.
3. **Decide the name.** `hydra.angelic.cloud` is available in the zone, and
   the wildcard `*.angelic.cloud` already points at the estate's box — so a
   name under it is free, and a separate `hydra` record is an addition
   rather than an edit.
4. **Build the tool**, if the answer is A, B or C. The `dns-set` command is
   the one everything else needs.
5. **Make the box's address discoverable to the tool.** The address changes
   on every reify, so the tool needs a way to learn it — the box's own
   `box.ssh_config`, or the provider's API, or the box asking the tool.
   `buildbox_host_address()` already does the first of these and was moved
   up into BuildBox for exactly this reason.
6. **Publish the name**, and point `services.hydra.hydraURL` at it — so that
   the links Hydra generates and the notification emails are true.
7. **Test the whole cycle**: park, reify, and confirm the interface is
   still at the same public URL.

## The open questions

1. **Who is the interface for** — you alone, or the public?
2. **Is the Hydra interface to be authenticated**, and if so by what? The
   module has `services.hydra` options for it; a reverse proxy can also
   put HTTP auth in front of it.
3. **NetBird or Tailscale**, if the answer is an overlay. Neither is stood
   up in the estate; NetBird is the one two box definitions mention.
4. **The free plan's limits**, if Cloudflare proxies directly — the **125
   second** Proxy Read Timeout cannot be raised without Enterprise, and the
   origin's address is visible in the DNS history.
5. **Whether to raise `min_tls_version`.** The zone is at `1.0`, which
   accepts TLS 1.0 and 1.1. Nothing today needs it, but it is a free
   improvement to a zone that also carries mail.

## What is settled

- **The credential exists** — `CLOUDFLARE__API_KEY` and
  `CLOUDFLARE__ACCOUNT_ID` are in the estate's secrets file, and the token
  reads the zone.
- **The zone is `angelic.cloud`**, active, and every record in it is
  `proxied=false` today.
- **The name is free** — `hydra.angelic.cloud` is available, and the
  wildcard already points at the estate's box.
- **The tool's home** is this repository, and it can be lifted into the
  estate later.
- **The reify is fast** — about 30 seconds from command to a working
  host, so re-pointing a record at a new origin is cheap enough to do
  every time.
