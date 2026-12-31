# HydraBox

A remote CI/CD framework. Rents a disposable cloud host, converts it
to NixOS, runs [Hydra](https://nixos.org/hydra/) on it, builds a
project's derivations, and **parks** the host — snapshotted, and the
server terminated.

It is a sibling of [buildbox](https://github.com/keithy/buildbox),
not a fork. The box
model, the remote machinery and the provider layer come from there;
the lifecycle is different.

## Why park and not terminate

Buildbox destroys its host after every build. That is right for a
build host: the artefact comes home over the session, and the host
has nothing worth keeping.

Hydra is not that. A Hydra host holds a **nix store** — the built
artefacts, and the substituted paths they depend on. Throwing it away
means every build starts from nothing, fetching gigabytes from the
binary cache again.

Parking keeps the store. The store is the reason this tool exists
rather than being buildbox with a different prep.

## What parking is, exactly

**A snapshot, and no server.**

The snapshot is taken from the running server — `hcloud server
create-image --type snapshot` — so it is an *image*, and it outlives
the server. Then the server is terminated.

The server is terminated rather than stopped, because **a stopped
server is still billed**. A stopped cx43 still costs what a running
one does, less only the CPU it is not using. A snapshot is cheaper,
and it is what is actually wanted: the store.

| | what it costs | what it keeps |
|---|---|---|
| running | ~€0.026/hr | everything |
| **stopped** | **~€0.026/hr** | everything |
| snapshot | much less | the store |
| terminated | nothing | nothing |

Parking is the third row.

## Prerequisites

**Two tools, from two places.** They do different jobs and they are
not interchangeable.

| | for | install |
| --- | --- | --- |
| **mise** | the toolchain — `jq`, `hcloud`, `sops`, `age`, `cloudflared`, `pkl`, `nim` | `mise install` |
| **MacPorts** | the ssh, and the tunnel | `sudo port install openssh autossh` |

### The ssh is worth a line of its own

**macOS ships OpenSSH 9.9, and OpenSSH 10 is what can make the
post-quantum key** — ML-DSA-44, which is NIST FIPS 204, in a hybrid
with Ed25519. MacPorts has 10.6, the same version the box carries.
**Hetzner does not take that key yet**, so today it makes no
difference — but a cloud that does will get it, from the same
command.

```bash
sudo port install openssh
```

**And it wins the PATH.** `/opt/local/bin` comes before `/usr/bin`, so
MacPorts' ssh is the one that runs — no path to set, and no alias to
remember:

**Check it after installing**, in a new shell: `ssh -V` says which one
you have, and `ssh-keygen -?` names the key types it can make. A
newer ssh is worth having — Hetzner does not take the post-quantum
key yet, but a cloud that does will get it from this command without
a change.

**And check your `~/.ssh/config`.** macOS's ssh reads it, and so does
MacPorts', and one option in it is an Apple addition that stock
OpenSSH refuses:

```
~/.ssh/config: line 6: Bad configuration option: usekeychain
```

**`UseKeychain yes` is the Keychain integration, and it is not in
stock OpenSSH.** ssh validates option names while it parses, so the
whole file is rejected — and then every ssh over it fails, including
every `git push`.

**The Keychain does not need it.** The agent is a separate process, so
it is the same agent whichever ssh is talking to it, and Apple's
`ssh-add` puts the Keychain's keys into it:

```bash
/usr/bin/ssh-add --apple-load-keychain 2>/dev/null
```

**In your shell's startup**, so that every shell has them. That is
where the Keychain integration belongs once the ssh config cannot
carry it.

### And the tunnel

**`autossh` is for the estate's tunnel manager** — `tunnelctl`, which
keeps a persistent ssh tunnel to a box as a launchd agent on macOS.
HydraBox reaches it as `hb bashaform tunnelctl`, and it needs
`autossh` on the PATH.

**On macOS it also wants a symlink at a fixed path.** A launchd
agent runs with a sanitised PATH and does not see `/opt/local/bin`, so
the plist pins the binary's absolute path — and it refuses to write a
broken plist:

```bash
sudo ln -s /opt/local/bin/autossh /usr/local/bin/autossh
```

Or point it somewhere else with `AUTOSSH_BIN=/path/to/autossh`.

## Getting started

**From a clone to a running Hydra.** Every step, in the order they
have to happen.

### 1. The clone

```bash
git clone --recursive https://github.com/keithy/HydraBox.git
cd HydraBox
mise install          # the tools this needs
```

**`--recursive` matters.** `bashaform` is a submodule, and it is the
provider layer — the thing that knows how to launch a Hetzner server.
Without it there is no provider, and there is no box.

### 2. Your own settings

```bash
cp mise/config.example.toml mise/config.local.toml
```

**It is not committed, and it is yours.** The values in it are the
machine's, not the box's — the zone, the tunnel, the credential.

It wants two things:

```toml
[env]
# The secrets file — yours, with your Cloudflare credential in it.
# It is read by mise, so the values land in the environment and the
# tool never reads a file itself.
_.file = "/path/to/your/secrets.env"

# The Cloudflare zone the box's tunnel publishes.
CLOUDFLARE__ZONE = "your-domain.com"
```

**The secrets file is yours to make**, and it is read by mise — so the
credential is in the environment and never in a file the tool reads
itself. It wants `CLOUDFLARE__API_KEY` and `CLOUDFLARE__ACCOUNT_ID`.

### 3. The box

**A box is a model** — the shape, the size, where it sits, and the
key it is reached with. The examples in `hydrabox-examples/` are
examples; a customer brings their own and copies one to start from.

```bash
cd hydrabox-examples
cp -R hydra.hcloud mybox.hcloud
cd mybox.hcloud
```

**A box needs a name of its own**, because a host is reached by the
name it is given:

```pkl
name = "mybox"
family = "lab"
```

**And it needs the name it is published under**, because that is how
a client will reach it — the tunnel's ssh hostname:

```pkl
meta = new Dynamic {
    hydraSshHost = "mybox-ssh.your-domain.com"
    publication = "cloudflare"
}
```

### 4. The key

**A box needs a key, and the key has two halves** — the public one in
the cloud account, the private one on your machine. The command makes
both, and only what is missing:

```bash
cd hydrabox-examples/mybox.hcloud
../../hb bashaform hetzner key --make
```

```
key:       hydrabox-key
file:      /Users/you/.ssh/hydrabox-key.pem
type:      ed25519

the private half is there
the project already has the key
```

**It is safe to run as often as you like** — the private half is made
if the file is not there, the public half is registered if the
project does not have it, and a key that is already there is left
alone. That is the point of it: written by hand, the second run asks
*"Overwrite (y/n)?"* — a hang in a script — and if it is answered no
then the cloud is given the public half of a key the private half no
longer matches, and the box cannot be reached.

**One command, with the action in an option** — the same shape the
provider's other action commands have:

```bash
bf hetzner key              # report on the key
bf hetzner key --list       # list the keys in the project
bf hetzner key --make       # make it, and register the public half
bf hetzner key --delete     # remove it from the project, and the private half
```

**The listing needs no box** — it is of the project, not of the box —
and it has the same shape in both providers, so a key looks the same
whichever cloud holds it.

**On AWS it is the other way round**, and the command says so:

```bash
bf aws key --make
```

**AWS makes the keypair** and hands the private half back once, in
the response to the create. **So if the key-pair is in the account
and the file is not on this machine, the private half is gone** — not
hidden, gone — and the key-pair has to be deleted and made again.

**And on Oracle Cloud it is a third shape again:**

```bash
bf oci key --make
```

**The keypair is made here, and the public half is injected into the
instance when it is launched.** There is no key-pair in the account —
nothing to register, nothing to list — and the box's model says which
file the public half is in, as `sshPubKey`.

**The key is Ed25519, and that is the cloud's answer rather than the
machine's.** The strongest key that exists is ML-DSA-44 — NIST FIPS
204, in a hybrid with Ed25519 — and OpenSSH 10 makes it by default.
**Hetzner refuses it**: the API validates the type against a fixed
list, and `ssh-mldsa44-ed25519` is not on it.

So the provider declares the types its cloud accepts, and the command
makes the best one the cloud takes and this machine can make. **The
command says which it used and why not a stronger one**, so the
answer is never a guess.

### 5. The tunnel

**The secret first, and this order is not negotiable.** Cloudflare
does not issue a tunnel's secret — it is the shared secret between
cloudflared and the edge, and whoever makes the tunnel makes it. **It
is readable in exactly one place: the response to the create that
made it.** After that the API will not give it back.

So the secret is made and kept *before* the tunnel is created:

```bash
hb cloudflare tunnel --gen-secret --name=hydra --sops-file=/path/to/your/secrets.json
```

**It is written encrypted**, into the same sops file mise reads. Then
the tunnel is made, with that secret:

```bash
hb cloudflare tunnel --create --name=hydra --confirm
```

```
tunnel: 0d77f15f-c712-48ab-ac75-7bb352b756fb  hydra  inactive

the credentials, for the host:
{ "AccountTag": "...", "TunnelID": "...", "TunnelName": "hydra", "TunnelSecret": "..." }
```

**The tunnel's id goes in your settings**, because the tree's
credentials template reads it:

```toml
HYDRA__CLOUDFLARE__TUNNEL_ID = "0d77f15f-c712-48ab-ac75-7bb352b756fb"
HYDRA__CLOUDFLARE__TUNNEL_NAME = "hydra"
HYDRA__CLOUDFLARE__TUNNEL_HOSTNAME = "mybox.your-domain.com"
```

**Two names, and they are not the same.** The tunnel carries two
things — the web interface and the ssh — and the web is published at
the tunnel's own hostname, because that is what the tunnel's ingress
rule serves. The ssh is published at the box's own name from its
model, because the ssh is the box's.

### 6. Rent it

```bash
cd hydrabox-examples/mybox.hcloud
../../hb box rent --confirm
```

**The box's ssh config is written as it is created**, and so is the
remote configuration — the ssh target, the key, and where the project
is synced.

### 7. Convert it

```bash
../../hb box convert --confirm
```

**This is the long one.** The tree is cooked — every `*-tmpl.*` file
rendered, the credentials among them — and then nixos-anywhere
installs NixOS onto the box's disk with the tree as the system's
root. **The install runs from the installer, in RAM**, so the disk can
be written, and the store is tmpfs, so the store cannot be swapped.

**The conversion needs the box's own address, not the tunnel's** — a
box that has just been rented has no tunnel yet, and the tree that
carries one is not on it until the install has run. That is why the
ssh config keeps the address as its `Hostname` and the tunnel as its
`ProxyCommand`: the tool and the conversion take the first, and a
person takes the second.

### 8. Publish the name

```bash
../../hb cloudflare publish --confirm
```

**The name has to resolve**, or the tunnel answers for nothing: it
makes a proxied CNAME at the tunnel's address.

### 9. The administrator

```bash
../../hb user
```

**Hydra has an account a person logs in with.** `hb user` reads the
user and the password from the environment, hashes the password, and
sends only the hash to the box — so the password never leaves this
machine.

### 10. Prove it

```bash
hb remote exec -- 'systemctl is-active hydra-server'
```

```
active
```

```bash
curl -s -o /dev/null -w "%{http_code}\n" https://mybox.your-domain.com
```

```
200
```

**That address is the tunnel's hostname** — the one in
`HYDRA__CLOUDFLARE__TUNNEL_HOSTNAME` — because the web is published
at the tunnel's own name.

**And the ssh, through the tunnel:**

```bash
ssh mybox.lab
```

**That goes through Cloudflare's edge**, and the box needs no port
open to the world for it. The box can tell the difference: a tunnel's
session arrives over the loopback, from cloudflared.

## The commands

```
hb build          rent → convert → build through Hydra → park
hb convert        make the host a Hydra host — NixOS, with Hydra on it
hb cook           render a box's templates — the secrets in its tree
hb update         update a running box's configuration
hb park           snapshot the host and terminate the server
hb resume         a new server from the snapshot
hb release        park the host; --destroy deletes it instead
hb rent           just create the host
hb host-select    choose the host, and write the configuration
hb user           create the Hydra administrator on the host
hb remote ...     the remote machinery, from buildbox
hb setup          install hb itself
```

### hb user

**The account a person logs into Hydra with.** The box's configuration
makes no user — a converted box has a Hydra with no way into it — so
this is where the account comes from.

```
hb user                    the name and password from the environment
hb user --name=hydra --password=...
```

**The name and the password come from the environment by default** —
the secrets file, which mise reads:

```
HYDRA__CLOUDFLARE__ADMIN_USER
HYDRA__CLOUDFLARE__ADMIN_PASSWORD
```

**The password is hashed here, and only the hash goes to the box.**
Hydra stores an Argon2id hash, and `hydra-create-user` takes one with
`--password-hash`, so the plaintext never leaves this machine. The
password goes into the hashing on its standard input, so it is not in
the hashing's arguments either.

**The roles are Hydra's own names, bare** — `admin`,
`eval-jobset`, `create-projects`, `cancel-build`, `bump-to-front`,
`restart-jobs`. They are not the LDAP-mapped names: `hydra_admin`
matches nothing, and an account with it has no privileges at all.

**A password on the command line is in the process list.** The
environment is the better route, and it is the one the secrets file
is for.

## The host

One host, four things:

| | |
|---|---|
| the **store** | `/nix/store` — the built artefacts |
| the **database** | postgres — the job queue and the history |
| the **evaluator** | the queue runner |
| the **web** | `hydra-ws` — the interface |

All four are declared in the host's NixOS configuration, not
scripted into it. The database is not declared at all: the Hydra
module imports the postgres module and enables postgres itself when
the database URL is the local one — it creates the database and the
user, and sets up the ident map the services authenticate through.

The configuration is the *host's*, not the project's. It says what
the host is, and not what it builds. The project's own flake is what
Hydra builds.

## The submodules

| | |
|---|---|
| `bashaform` | the box model, the providers, the launch and the snapshot |

It is a submodule, on gitlab, and it is pinned — `git clone
--recursive` gets it. It is its own project, not a copy of anything
here.

The NixOS side is not a submodule. The conversion streams the
installer image itself and writes the disk with disko, so there is
nothing to clone.

## The box

`hydra.hcloud` — a Hetzner cx43, 8 vCPU / 16GB, in Nuremberg. It is a
named box, not a throwaway: the estate's naming, the name and the
family.

```
cd hydrabox-examples/hydra.hcloud
hb rent --confirm
hb convert --confirm
hb build --confirm
```

**The family is the cloud** — `hcloud` for Hetzner, `aws` for AWS:

```
cd hydrabox-examples/hydra.aws
hb rent --confirm
hb convert --confirm
hb build --confirm
```

**The AWS box wants an EC2 key-pair**, which must already exist in the
region:

```bash
aws ec2 describe-key-pairs --region eu-west-2
```

**And it is dearer** — about €0.16/hr against €0.026 — and AWS has no
shared-CPU line to fall back on.

The estate runs its own Hydra host — its own instance, with its own
name, its own Cloudflare tunnel and its own secrets. This one is what
everybody who installs HydraBox starts with, and the estate's own
host is managed by the estate.

The two are separate on purpose. HydraBox is a *get started* tool:
rent a box, convert it, build something, park it. The estate's host
is a box like any other in the estate, with the estate's layers and
the estate's machinery.

## The keys

A host needs a key, and the key has two halves:

| Half | Where it lives |
| --- | --- |
| **public** | the cloud account, named `hydrabox-key` |
| **private** | `~/.ssh/hydrabox-key.pem` |

```bash
ssh-keygen -t ed25519 -f ~/.ssh/hydrabox-key.pem -N "" -C hydrabox-key
hcloud ssh-key create --name hydrabox-key --public-key "$(cat ~/.ssh/hydrabox-key.pem.pub)"
```

## The article

**[ARTICLE.md](ARTICLE.md)** — the introduction: what it does, why it
is shaped this way, and what happens when you point it at a project.

## References

[REFERENCES.md](REFERENCES.md) — the things worth reading.

The short version:

- **[hydra.nixos.org](https://hydra.nixos.org/)** — the Nix project's
  own Hydra, and the best reference there is for what Hydra does,
  because it does it
- **[build 358027175](https://hydra.nixos.org/build/358027175)** —
  Hydra building its own manual, seven seconds, every part visible.
  It ends with the whole contract in one line:

  ```bash
  nix build 'github:NixOS/hydra/c99e487b...?narHash=sha256-...#hydraJobs.manual.x86_64-linux'
  ```

  The flake reference, and the attribute within it.
- **[Hydra's own flake](https://github.com/NixOS/hydra/blob/master/flake.nix)** —
  the canonical `hydraJobs` output, and the `http://[::1]:50051` that
  the queue runner's address needs
- **[the manual](https://hydra.nixos.org/build/358027175/download/1/hydra/)** —
  which is itself the build product above

## Licence

MIT.
