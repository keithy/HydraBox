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

## Getting started

```bash
git clone --recursive https://github.com/keithy/HydraBox.git
cd HydraBox
mise install          # the tools this needs
```

**Then tell it about your cloud.** A box needs a key, and the key has
two halves — the public one in the cloud account, the private one on
your machine:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/hydrabox-key.pem -N "" -C hydrabox-key
hcloud ssh-key create --name hydrabox-key --public-key "$(cat ~/.ssh/hydrabox-key.pem.pub)"
```

**Then give it a box.** The examples in `hydrabox-examples/` are box
models — the shape, the size, where it sits, and the key it is reached
with. `hydrabox-examples/hydra.hcloud` is a Hetzner cx43 in Nuremberg,
and `hydrabox-examples/hydra.aws` is the same size on AWS. Copy the
one for your cloud and change it:

```bash
cd hydrabox-examples
cp -R hydra.hcloud mybox.hcloud
cd mybox.hcloud
```

**A box is not one thing with a provider set on it.** The shape is
the provider's, the location is the provider's, and so is the key:
AWS takes an EC2 key-pair registered in the region rather than a
public-key file, and the box is reached as the `ubuntu` user rather
than `root`. So the family says which cloud — `hcloud` or `aws` —
and each cloud has its own box.

A box needs a name of its own, because a host is reached by the name
it is given:

```pkl
name = "mybox"
family = "lab"
```

**Then set up your own settings.** Copy the example and fill it in:

```bash
cp mise/config.example.toml mise/config.local.toml
```

That file is where your own values go, and it is not committed. It
wants:

- **the secrets file** — a `.env` or `.json` file with your
  Cloudflare API key and account id, named `CLOUDFLARE__API_KEY` and
  `CLOUDFLARE__ACCOUNT_ID`
- **the zone** — your Cloudflare zone, as `CLOUDFLARE__ZONE`
- **the tunnel** — if you want the box published, the tunnel's name,
  its id and the hostname it answers on

The secrets file is read by mise, so the credential is in the
environment and never in a file the tool reads itself:

```toml
[env]
_.file = "/path/to/your/secrets.env"
CLOUDFLARE__ZONE = "your-domain.com"
```

**Then rent it.**

```bash
hb rent --confirm
hb convert --confirm
hb build --confirm
```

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
