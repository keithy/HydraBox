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

**The Cloudflare precedent.** `public-CLOUDFLARE-angelic.cloud.nix` already
exists as a registration, and `angelic.cloud` is served with a Let's Encrypt
certificate issued directly. So Cloudflare is doing **DNS only** for the
estate today — the `server: openresty` header and the absence of any
`cf-ray` header confirm the traffic does not go through Cloudflare.

**What is missing is a Cloudflare API token.** `angelbox.sops.json` has
credentials for ARM, AWS, Hetzner, OCI and OpenRouter, but nothing for
Cloudflare. Any plan that touches Cloudflare's API needs one.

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
  the estate already runs the overlay, and there is nothing to build. There
  is no Cloudflare credential to create, and no public name to publish.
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
│   ├── dns-list.cmd.sh
│   ├── dns-set.cmd.sh
│   └── origin-set.cmd.sh
├── lib/
│   └── cloudflare.py        the API client
└── specs/                   the test suite
```

The estate's own tools live in `~/angelbox/` and are reached through the
`angel` dispatcher — one file in `~/angelbox/commands/` wires them in:

```bash
g_subTool "${my_dir}/../cloudflare-tool" cloudflare
```

The credential goes in `angelbox.sops.json` as `CLOUDFLARE_API_TOKEN`, and
it is **write-scoped** — a token that can only change DNS, not read the
zone's other settings.

**A tool in HydraBox is not yet an estate tool.** It can be a standalone
script at first, and be lifted into `~/angelbox/cloudflare-tool/` later
once it earns that. The `angel` wiring is a five-line change when it does.

## The sequencing

Whatever the option, this is the order:

1. **Decide who the interface is for.** Everything else follows from it.
2. **Decide the disclosure question.** Hydra's interface has no
   authentication by default. If it is public, that needs answering before
   anything is published.
3. **Create the Cloudflare credential**, and put it in sops. Without it, no
   DNS record can be managed by tool, and every option is manual.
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
3. **NetBird or Tailscale**, if the answer is an overlay. The estate has
   NetBird already.
4. **Which Cloudflare plan**, if it matters — a free plan can proxy DNS
   and HTTPS to an origin, but the **Proxy Read Timeout of 125 seconds**
   cannot be raised without Enterprise, and the origin's address is visible
   in the DNS history.
