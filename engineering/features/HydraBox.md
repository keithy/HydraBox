## Hydra

NixOS build farm configuration

## How a box is published

**A box is published under a name, and something carries the traffic
to it.** The plain way is the box's own address. The ways that are not
plain are the options below, and they are the same idea: a named
implementation, chosen by the box's model.

```pkl
meta = new Dynamic {
    // How this box is published.
    publication = "cloudflare"

    // The name it is published under.
    hydraSshHost = "hydra-ssh.angelic.cloud"
}
```

**The options are in `publication/`, and each is a plugin** — it knows
about its own service and nothing else:

```bash
publication/direct/_functions.sh      # the plain address
publication/cloudflare/_functions.sh  # a Cloudflare tunnel
```

Each answers two questions:

| | |
| --- | --- |
| `publication_proxy_command <hostname>` | the ProxyCommand an ssh uses to reach it — or nothing, for a mesh that resolves the name itself |
| `publication_publish <hostname>` | how the name is published on the account the option lives on |

**What an option does NOT do is the box's own half.** The connector
that serves the traffic — cloudflared, nginx, the mesh client — runs
on the box, and its configuration is the box's tree. The option is the
other half: the name, and the way in from outside.

**Two names, and they are not the same.** The ssh is published under
`meta.hydraSshHost`; the web interface is published under the
tunnel's own name. The ssh name is the box's fact and is in the model.
The tunnel's id and its name are the account's facts and are in the
local mise configuration.

### Option to run behind a cloudflare tunnel

`hb cloudflare --list`

The box runs cloudflared, which dials out to the edge and holds the
connection open. Cloudflare reaches the box back through it, so the
box needs **no port open to the world**.

**The ssh is carried by the tunnel**, and the box's own `ssh_config`
says so:

```
Host *hydra.hcloud*
    User root
    Port 22
    IdentityFile /Users/keith/.ssh/hydrabox-key.pem
    Hostname 167.235.66.125
    ProxyCommand cloudflared access ssh --hostname hydra-ssh.angelic.cloud
```

**The `Hostname` line stays the box's own address, and that is what
makes it work.** The Host pattern is the box's *name*, so an ssh that
names the box matches and goes through the tunnel, and an ssh that
gives the address does not match and goes straight there. The tool
uses the second — and so does a conversion, because a box that has
just been rented has no tunnel yet.

**The name is published by the tool**, as a proxied CNAME at the
tunnel's address, so that the edge answers for it. It is the
Cloudflare plugin's own command:

```bash
cd hydrabox-examples/hydra.hcloud && ../../hb cloudflare publish
hb cloudflare publish --host=hydra.hcloud
```

**The box is named by `--host`, then by `HB_HOST`, then by the box you
are standing in** — there is no default, because a command that guesses
a box is a command that acts on the wrong machine. And the command
refuses a box that is published some other way, because publishing a
Cloudflare tunnel for a box that does not use one would be publishing
the wrong thing.

**Rent and resume publish it too**, because a box that is published
under a name nobody can resolve is not published.

**One label deep.** The zone's certificate covers `*.angelic.cloud`,
and a wildcard covers one label — so `hydra-ssh.angelic.cloud` has a
certificate and `ssh.hydra.angelic.cloud` does not, and the edge
answers that with a TLS handshake failure that looks like a broken
tunnel.

### Option to run behind an nginx reverse-proxy and 444 defender

### Option to run inside of a NetBird Virtual Network

### Option to run inside of a TailScale Virtual Network

## MAIL RELAY

**The relay is mail.com** — `HYDRA__SENDMAIL__HOST="smtp.mail.com"`
and `HYDRA__SENDMAIL__USER="keithy@consultant.com"` are configured locally in
`mise/config.local.toml`.

## Web UI

### Admin User Login

## Monitoring/Presentation
