# The examples

Each directory here is an **example** of a box — the same `box.pkl`
model bashaform uses for every box in the estate. `bf <provider>
launch` reads one and creates the server; HydraBox does not know
anything about Hetzner or AWS beyond what bashaform already knows.

They are examples and not the boxes a customer would write. A
customer brings their own model, and copies one of these to start
from; the name of the directory says which is which, so that nobody
mistakes a demonstration for a thing they are meant to keep.

The naming is `<name>.<family>`, the estate's own:

- **name** — the box's own name
- **family** — the family it belongs to

`hydra.hcloud` is the demonstration instance: the family is `demo` for
the same reason `micro.demo`'s is. The estate runs its own Hydra
host, with its own name and its own secrets; this one is what
everybody who installs HydraBox starts with.

The shape catalogue — the instance types and their prices — lives in
bashaform, not here:

```
bashaform/hetzner/_instance/{cx43,cx53,cax31,cax41}.ubuntu-24.04.pkl
bashaform/aws/_instance/c8i.2xlarge,c8i.4xlarge,c8g.2xlarge...
```

A box names one:

```pkl
box: shape.HostBox = new {
    name = "hydra"
    family = "demo"
    instance = shape.cx43_ubuntu_24_04
}
```

The old `<arch>.<size>.<provider>` naming is gone. The size and the
architecture are the shape's business, and the box says which shape
it is.

| Shape | Arch | vCPU | RAM | €/hr |
| --- | --- | --- | --- | --- |
| `cx43` | x86 shared | 8 | 16GB | 0.026 |
| `cx53` | x86 shared | 16 | 32GB | 0.047 |
| `cax31` | arm | 8 | 16GB | 0.034 |
| `cax41` | arm | 16 | 32GB | 0.066 |
| `c8i.2xlarge` | x86 | 8 | 16GB | ~0.16 |
| `c8i.4xlarge` | x86 | 16 | 32GB | ~0.32 |
| `c8g.2xlarge` | arm | 8 | 16GB | ~0.11 |

Hetzner prices are net per hour; AWS prices are on-demand. A thirty
minute build on the cheapest host is about a cent and a half.

## Why ARM

The arch is in the name because it is a choice worth making, and the
pricing says which way to lean at each size.

At 16GB the ARM shape is barely dearer than the x86 one, and much
cheaper than the dedicated-CPU x86 line:

| Shape | Arch | vCPU | RAM | €/hr |
| --- | --- | --- | --- | --- |
| `cx43` | x86 shared | 8 | 16GB | 0.026 |
| `cax31` | **arm** | 8 | 16GB | 0.034 |
| `cpx42` | x86 dedicated | 8 | 16GB | 0.111 |

At 32GB it flips — the x86 shape is the cheaper one:

| Shape | Arch | vCPU | RAM | €/hr |
| --- | --- | --- | --- | --- |
| `cx53` | x86 shared | 16 | 32GB | 0.047 |
| `cax41` | arm | 16 | 32GB | 0.066 |

A build host does not care about the instruction set — the build runs
in a container whose base image is chosen for the architecture. What
cares is whether the *project's* build is architecture-portable. A
project depending on a prebuilt x86 binary does not belong on the ARM
hosts.

## Why two sizes

16GB is exactly the peak of the Talos kernel link step, with no
margin — the build either fits, or is killed by the OOM reaper at the
worst possible moment. The buildkit container has no memory limit of
its own, so the host's RAM is the whole budget.

`vlarge` is 32GB, which leaves headroom. For a thirty minute build
the difference is about two cents, and it removes the failure mode.

## The instance shapes

The shapes live in bashaform's catalogue, not here:

```
bashaform/hetzner/_instance/{cx43,cx53,cax31,cax41}.ubuntu-24.04.pkl
bashaform/aws/_instance/c8i.2xlarge,c8i.4xlarge,c8g.2xlarge...
```

The AWS entries pin an **x86** AMI or an **arm64** AMI separately. An
AMI of one architecture cannot boot an instance of the other, so each
shape carries its own. The catalogue also holds `cpx11`, `cpx12`,
`cpx42` and `cx23`, which are not build hosts but are the sizes a
smaller project might want.

## `.box.json` is committed, and it is derived

`.box.json` is the **resolved** model: every default filled in, the
location expanded, the paths made absolute. It is committed here for
readability — a build host box is a specification someone wants to
read, and the resolved model says in one place what the shape, region,
image and key actually are.

Every other box in the estate ignores it, and it is worth being clear
about why this is different:

- **It cannot replace `box.pkl`.** Every provider command goes through
  `read_box`, which requires `box.pkl` and evaluates it with pkl. With
  a valid `.box.json` and no `box.pkl`, `bf hetzner launch` fails with
  *"box.pkl not found"*. So committing it buys no functionality — pkl
  is required either way.
- **It can drift.** It is a derived file, so it disagrees with
  `box.pkl` the moment either changes, and nothing errors.

It carries a `generated` block with a content hash of `box.pkl` and
`shape.pkl`, so a consumer can tell whether it still matches them:

```json
"generated": { "sources": "6887e1af8436faf48322f4c1d5271092a2885b2..." }
```

The hash is content, not a timestamp, because git does not preserve
mtimes: a checkout sets them to the moment of the checkout, so a file
committed with a 2020 date has today's mtime in a fresh clone. An
mtime stamp would report every box stale in every fresh clone, which
is the same as having no check at all. A content hash survives
checkout, branch switch and re-clone unchanged.

**When you change `box.pkl`, regenerate it:**

```bash
cd hydrabox-examples/hydra.hcloud && bf hetzner box
```

Both commands rewrite `.box.json` in place. The regeneration is
idempotent — a second run produces no diff.

## The keys

See **[KEYS.md](./KEYS.md)** for how to provide a key and what to name
it. In short: the key is called `buildbox-key` in every cloud, and the
private half is `~/.ssh/buildbox-key.pem`.

A box says which key it uses, in the Ssh orthogonal:

```pkl
ssh: shape.Ssh = new {
    user = "root"
    keyName = "buildbox-key"              # the name the cloud knows it by
    keyFile = "~/.ssh/buildbox-key.pem"   # the private half, on this machine
}
```

`keyName` is one name across providers: on Hetzner it is the ssh-key
label, on AWS the EC2 key-pair name. The cloud-side name and the
local-side file are usually *different* — the cloud's is the
account's label for the key, the local one is a file.

Hetzner will not let one public key have two names, so the key is
named once per cloud account and every build host in that account
shares it.

The key name belongs on the box, not on the instance shape. A shape
describes hardware, and two boxes on the same shape may use different
keys.

## Running without pkl

Because the resolved model is committed, a box can be read without
the pkl toolchain. `read_box` falls back to `.box.json` when pkl is
not on `PATH`, and warns if the model no longer matches its sources.

That is what makes a pipeline possible: it needs `jq` and `shasum`,
not a config language.

```bash
# a PATH with jq but no pkl
bf hetzner launch    # reads the committed model
```

## What is not here

**`box.ssh_config`.** The Hetzner provider does not record the launched
IP locally — it reads it from the API on demand. The local record is
the box's ssh config, and `bf update-ip` writes the address into it:

```bash
cd hydrabox-examples/hydra.hcloud && bf update-ip
```

That rewrites the `HostName` line of every `*.ssh_config` in the box
directory that mentions the box name, replacing a placeholder or a
literal IP. The file is generated per box and is not committed here,
because the address it carries changes every time a host is rented.
