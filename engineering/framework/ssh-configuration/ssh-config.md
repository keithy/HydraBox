# ssh — how it is used here

**Status: the framework, as HydraBox uses it.**

HydraBox talks to its boxes over ssh, and a build host is disposable,
so ssh here is less about trust and more about *not losing time*. This
page is about the four things that matter: the config the box
carries, the tunnel that carries the ssh, the options the tool always
passes, and the traps in each.

## The box carries its own ssh config

Every box has a `box.ssh_config` beside its model, and the tool
writes it:

```
Host *hydra.hcloud*
    User root
    Port 22
    IdentityFile /Users/keith/.ssh/hydrabox-key.pem
    Hostname 167.235.66.125
    ProxyCommand cloudflared access ssh --hostname hydra-ssh.angelic.cloud
```

It is written by `hydrabox_host_write_ssh_config` in
`remote-tool/lib/host.sh`, from the box's model and the address the
provider gave.

**It is already included.** The estate's `~/.ssh/config` carries

```
Include ~/code/*/*/*/*.ssh_config
```

which picks up `hydrabox-examples/hydra.hcloud/box.ssh_config`. So
the box's config is in the user's ssh config by the time the box
exists, and **there is no need for a file of one's own and an
`Include` to pull it in.** A separate file would have to be included
*before* the estate's — see the ordering trap below — which is a
reason not to want one.

### The Host pattern is the box's name *and* its family

`Host *hydra.hcloud*`, not `Host hydra`.

Two boxes on different clouds are both named `hydra`. A pattern of
`hydra` matches both, and ssh reads one box's config for the other —
it resolved `hydra.hcloud` to `hydra.aws`'s address, which was a
terminated instance, and **the conversion sat retrying it for
seventy-six minutes while the box was up the whole time.**

The pattern carries both, and the address that follows it is the one
that decides which box.

## The two routes to a box

**The box has two addresses, and the Host pattern is what tells them
apart.**

| | matches `*hydra.hcloud*`? | route |
| --- | --- | --- |
| `ssh hydra.hcloud` | **yes** | **through the Cloudflare tunnel** |
| `ssh root@167.235.66.125` | **no** | **straight to the box** |

The `Hostname` line stays the box's own address, and the
`ProxyCommand` is what sends the ssh to Cloudflare's edge instead.
Because the pattern is the box's *name*, an ssh that names the box
picks up the ProxyCommand and an ssh that gives the address does not.

**That is what the tool needs.** It addresses the box by its address,
so every operation the tool performs — `hb remote exec`, `hb box
update`, `hb box convert` — goes straight there and is unaffected by
the tunnel.

**And it is what a conversion needs.** A box that has just been
rented has no tunnel: the tree that carries one is not on it until
the install has run, and the tunnel's connector starts with the
installed system. A conversion that went through the tunnel could not
install the system that carries the tunnel.

## The tunnel carries the ssh

The box's model declares the hostname the tunnel answers on for ssh:

```pkl
hydraSshHost = "hydra-ssh.angelic.cloud"
```

and the service in the tunnel's ingress is `ssh://localhost:22`.
That is not a scheme Cloudflare invented for this: cloudflared reads
it as a TCP service and adds the port 22 itself. The traffic is
carried over a websocket, which is what the client speaks —
`cloudflared access ssh --hostname <name>` connects to the edge over
https and the tunnel carries the ssh from there to the box's sshd.

**The box needs no port open to the world.** The tunnel reaches sshd
over the loopback, so the rule is `ssh://localhost:22` rather than
the box's address, and the sshd is not reachable from outside.

**And the box can tell the two apart.** On the box, the tunnel's
session arrives from the loopback, from cloudflared:

```
ESTAB [::1]:22      [::1]:40838   sshd-session
ESTAB [::1]:40838   [::1]:22      cloudflared
```

whereas a direct session arrives from the address that connected.

### The hostname is one label deep, and that is not a choice

The zone's certificate covers `*.angelic.cloud` and `angelic.cloud`,
and **a wildcard covers one label**. So:

- `hydra-ssh.angelic.cloud` — has a certificate ✓
- `ssh.hydra.angelic.cloud` — **two labels deep**, and the edge
  answers it with

  ```
  tls: handshake failure
  ```

The failure is at the edge, before any request reaches the tunnel, so
**it looks like the tunnel is broken.** It is not — it is the
certificate's depth.

### The ProxyCommand needs a cloudflared that resolves

`cloudflared` on the PATH is a **mise shim**, and a shim needs mise's
environment. The ProxyCommand runs in whatever directory the ssh was
invoked from, so from outside a mise project the shim fails:

```
mise ERROR No version is set for shim: cloudflared
Set a global default version with one of the following:
mise use -g cloudflared@2026.12.2
```

which is a hang in a script, not an error. The global default is the
answer, and it makes `cloudflared` work from anywhere.

## The options the tool always passes

`remote_ssh_options` in `remote-tool/lib/ssh.sh` is the single place
the ssh options are written, and every ssh the tool makes goes
through it.

| option | why |
| --- | --- |
| `-i <key>` | the box's own key |
| `-o IdentitiesOnly=yes` | **offer only that key** |
| `-o BatchMode=yes` | **never ask for a password** |
| `-o StrictHostKeyChecking=no` | the host key of a disposable host proves nothing |
| `-o UserKnownHostsFile=/dev/null` | the same, and the user's file is left alone |
| `-o ConnectTimeout=10` | a host that does not answer is not waited for |
| `-o ServerAliveInterval=300` | a host that has gone away is noticed |
| `-o ServerAliveCountMax=20` | an hour of silence |

### IdentitiesOnly — the one that matters most

Without it, ssh offers **every key the agent has** before it gets to
the box's own, and the box refuses them all — it knows one key and no
other. The server's `MaxAuthTries` runs out before ssh reaches the
right key:

```
Too many authentication failures
```

which says nothing about which key was the problem. And then ssh
falls back to a password, and the askpass helper is asked for one,
and **in a script that is a hang**.

The box's key is the only key that can work, so it is the only one
offered.

### The keepalive, and the quiet work

A rebuild is quiet for minutes at a stretch: it fetches a closure and
builds a system without saying anything. The ssh that starts it will
not last that long — the connection is dropped, ssh gives up, and
**the rebuild dies with it.**

That is not theoretical. `hb box update` once ran its rebuild over a
bare ssh with no keepalive, and the rebuild was killed half-way
through activating the new system: the box was left with a
regenerated `/etc`, no boot entry for the new configuration, and every
service failing with "Permission denied".

The rebuild is detached with `setsid` now, and waited for by the
exit-status file it writes — the conversion's own pattern, for the
same reason.

### The host key of a disposable host proves nothing

A build host is deleted and recreated, the provider reuses the
address, and the next host comes back at the same IP with a
different key. So the host key is not pinned.

**A changed key is fatal under every checking mode** — ssh compares
it with what it has and refuses *before* asking — so the stale entry
is removed first. `remote-tool/bin/known-hosts` does that, and
`remote-tool/bin/askpass` answers the "yes" for an unknown key.

**The askpass is for the host key, not for a password.** Mutagen
reaches the remote end of a session with ssh and runs the prompt
through `SSH_ASKPASS` with `SSH_ASKPASS_REQUIRE=force`, so it does
not need a terminal. With `BatchMode=yes` the tool's own ssh never
reaches a password prompt at all.

## The ordering trap

**ssh takes the first value it finds for each parameter.** The
`Include` directives are processed in place, at the point they appear,
so a block written *after* an include loses to it.

That matters when the same box is described twice. With the estate's
include first:

```
$ ssh -G hydra.hcloud | grep -E '^(hostname|proxycommand) '
hostname 167.235.66.125
proxycommand cloudflared access ssh --hostname %h
```

— **half applied.** The ProxyCommand was taken (the estate's config
does not set one) and the target was not (it does). That is a
config that cannot work.

With the block before the include, both are taken.

**Which is another reason the box's own ssh_config is the right
place**: it is included once, and the tool writes it.

## `ssh -G` is the diagnostic

`ssh -G <host>` prints the configuration ssh would use, resolved, and
connects to nothing. It is the way to see what a pattern actually
matched:

```
$ ssh -G hydra.hcloud | grep -E '^(hostname|port|user|proxycommand) '
user root
hostname 167.235.66.125
port 22
proxycommand cloudflared access ssh --hostname %h
```

**Every question about "which ssh does this actually use" is answered
by `ssh -G` and not by reading the files.** The include order, a
pattern that matches too much, a ProxyCommand that is not being
picked up — all of it is one command away.

## The summary

| | |
| --- | --- |
| the config | the box's own `box.ssh_config`, already included by the estate |
| the pattern | the box's name *and* its family, so two boxes named `hydra` do not collide |
| by name | through the tunnel — no port open to the world |
| by address | straight to the box — what the tool uses, and what a conversion needs |
| the tunnel's hostname | **one label deep**, because a wildcard certificate covers one label |
| the options | one place — `remote_ssh_options` — and `IdentitiesOnly` is the one that matters |
| the diagnostic | `ssh -G <host>` |
