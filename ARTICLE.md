# HydraBox

*A remote CI/CD framework that keeps its cache.*

HydraBox rents a disposable cloud host, converts it to NixOS, runs
[Hydra](https://nixos.org/hydra/) on it, builds your project's
derivations, and then **parks** the host — snapshotted, with the
server terminated.

This article is the introduction: what it does, why it is shaped this
way, and what happens when you point it at a project.

---

## What Hydra is

[Hydra](https://nixos.org/hydra/) is a continuous integration system.
It checks out your source, builds it, runs the tests, and gives you a
page saying whether it worked.

Most continuous integration systems leave you to sort out the machine
the build runs on. You install the compiler, you install the
libraries, you hope every machine in the farm has the same versions
of everything. If two machines disagree, the build passes on one and
fails on the other, and you have no way of telling which is wrong.

Hydra does not leave you to do that. A Hydra build is a Nix
derivation, and a derivation carries its own dependencies with it. The
build environment is produced by the description of the build, so it
is the same on every machine and the same every time.

Hydra also carries the package's own metadata through the build. Each
job keeps its description, its licence, its homepage, its maintainers
and its timeout, so the build page says what it built rather than just
that something built.

Hydra is what the Nix project uses to build nixpkgs, NixOS and
everything else. It is at [hydra.nixos.org](https://hydra.nixos.org/),
and it is worth an hour of your time.

## What HydraBox adds

Hydra is a server. It wants a machine that stays up, with a nix store
on it that keeps growing.

HydraBox rents that machine for you, and throws it away properly.

---

## The problem

A CI system builds your code somewhere you do not own. Usually that
somewhere is a fresh machine, made fresh for every build.

That is fine, and it is what most systems do. It is also expensive,
in two currencies.

**Money.** A build host that is running costs money for every second
it is up. The obvious way to stop the meter is to destroy the host
when the build is done.

**Time.** Every build starts with an empty cache. The dependencies
that did not change are downloaded again, from a binary cache, at
whatever bandwidth the provider happens to give you. On a project with
a large dependency tree this dominates the build.

The two costs pull against each other. Keeping the host alive between
builds saves the time and costs the money.

## What HydraBox does instead

It does not keep the host alive. It **keeps the disk**.

A Hydra host holds a *nix store*: everything it has built, and every
substituted path those builds depend on. That store is the cache, and
it is the expensive thing to rebuild.

So the release takes a **snapshot** of the disk and then **terminates**
the server. The snapshot is an image, so it outlives the server, and
it carries the store with it. The next build starts against a host
that already has most of the work done.

### Parking is not stopping

There is a subtlety here that costs money if you get it wrong.

**A stopped server is still billed.** Hetzner charges for a stopped
server as though it were running — less only the CPU it is not using.
So "stop it and come back later" saves nothing.

Parking is the third option:

| | what it costs | what it keeps |
|---|---|---|
| running | ~€0.026/hr | everything |
| **stopped** | **~€0.026/hr** | everything |
| **snapshot** | much less | the store |
| terminated | nothing | nothing |

Parking is the snapshot row: the server is gone, and the store is not.

Resuming is a *new* server made from the snapshot. It is at a new
address, and the tool rewrites the remote configuration with it.

## The lifecycle

```bash frame="terminal"
$ hb build      rent → wait → convert → build → park → report
```

Six steps, and one command.

| | |
|---|---|
| **rent** | a host, on the provider of the box's choosing |
| **wait** | for it to answer ssh |
| **convert** | make it a Hydra host — NixOS, with Hydra on it |
| **build** | put the project's derivations through Hydra |
| **park** | snapshot it, terminate the server |
| **report** | what was built, and what it cost |

The park happens **even when the build fails**. A host that is not
released is a bill that keeps arriving, and a failed build that
leaves a server running is the worst outcome: it costs money and it
looks finished.

## The conversion

The host arrives as Ubuntu. It has to become a Hydra CI server, and
that means replacing its operating system.

This is done in three steps, and each one is a real problem:

**1. Boot an installer.** A plain Ubuntu host has no Nix on it, so it
cannot install NixOS. The estate's `nixos ramboot-installer` streams
a prebuilt NixOS installer image to the host and kexecs into it. The
image runs entirely in RAM, so every disk can be reformatted, and it
reuses the host's ssh host keys so the box stays reachable.

**2. Install onto a declared disk.** From inside the installer —
which *does* have Nix — `nixos-anywhere` runs. It partitions the disk
with **disko**, and installs the configuration.

**3. Reboot.** The installer was in RAM. The box only boots the
installed system after a reboot.

### The disk is declared, not inherited

The obvious way to convert a host is to install NixOS *over* the
existing operating system and inherit whatever partition layout the
provider's image happened to leave behind.

HydraBox does not. The disk is written from a declaration:

```nix title="hydrabox-examples/hydra.hcloud/ROOT/etc/nixos/disko.nix"
disko.devices.disk.disk1 = {
  device = lib.mkDefault "/dev/sda";
  type = "disk";
  content = {
    type = "gpt";
    partitions = {
      boot = {
        name = "boot";
        size = "1M";
        type = "EF02";
      };
      esp = {
        name = "ESP";
        size = "500M";
        type = "EF00";
        content = {
          type = "filesystem";
          format = "vfat";
          mountpoint = "/boot";
        };
      };
      root = {
        name = "root";
        size = "100%";
        content = {
          type = "filesystem";
          format = "ext4";
          mountpoint = "/";
          mountOptions = [ "defaults" ];
        };
      };
    };
  };
};
```

A GPT that boots on EFI and BIOS, an ESP for the bootloader, and the
rest of the disk for the root. The host that comes out is the host you
described, and the declaration is a file you can read.

### The host is declared too

The Hydra services are not scripted into the host. They are declared
in the host's NixOS configuration:

```nix title="hydrabox-examples/hydra.hcloud/ROOT/etc/nixos/configuration.hydra.nix"
services.hydra.enable = true;
services.hydra.ws.enable = true;
services.hydra-builder.enable = true;
services.hydra.queueRunner.grpc.address = "127.0.0.1";
services.hydra-builder.queueRunnerAddr = "http://127.0.0.1:50051";
```

One host, four things:

| | |
|---|---|
| the **store** | `/nix/store` — the built artefacts |
| the **database** | postgres — the job queue and the history |
| the **evaluator** | the queue runner |
| the **web** | `hydra-ws` — the interface |

The database is not declared at all. The Hydra module imports the
postgres module and enables postgres itself when the database URL is
the local one: it creates the database and the user, and sets up the
ident map the services authenticate through.

## The build

Hydra is not a build command. It is a **queue**: a project has
jobsets, a jobset has builds, and the evaluator builds them.

The modern Hydra reads the jobset straight from a **flake**. The
evaluator runs:

```bash frame="terminal"
$ nix-eval-jobs --flake <ref> \
    --select "flake: flake.outputs.hydraJobs or flake.outputs.checks or (throw ...)"
```

**The attribute is not ours to choose.** The evaluator takes
`hydraJobs` if the flake has it, else `checks`, else it throws.

This matters, because it means **the project adds nothing**. There is
no `release.nix` to write, and no CI configuration file. Your flake
already says what it builds:

```nix title="flake.nix"
{
  checks.x86_64-linux.default = pkgs.stdenv.mkDerivation { ... };
}
```

That is the whole contract. Hydra fetches your flake, evaluates it,
queues the derivations, and builds them.

## The results

The results are in the nix store on the host — and the host gets
parked.

So they come home with `nix copy`: the proper Nix way, signed and
verified, into your own store. Not a copy of a directory over a file
sync, which is what a build tool that does not know about Nix would
do.

This is also why there is no file sync in HydraBox. Hydra fetches the
source from git itself, into the store, so nothing needs copying out.

## What it is built from

| | |
|---|---|
| `bashaform` | the estate's provider layer — launch, snapshot, terminate |
| `nixbox` | the estate's NixOS toolbox — `nixos infect`, `nixos rebuild` |
| `remote-tool` | ssh, and the box model adapter |
| `nixos/` | the host, as a flake — the disk, the system, and the two together |

`bashaform` and `nixbox` are the estate's own, imported as pinned
submodules. Neither is copied.

The remote tool is borrowed from
[buildbox](https://github.com/keithy/buildbox) — the sibling tool that
does the same job for a plain build. It is copied rather than
submoduled, because it has no home of its own, and a script keeps the
copy in step.

## The commands

```bash frame="terminal"
$ hb build        rent → convert → build through Hydra → park
$ hb box convert  make the host a Hydra host, NixOS with Hydra on it
$ hb box park     snapshot the host and terminate the server
$ hb box resume   a new server from the snapshot
$ hb box release  park by default; --destroy deletes it instead
$ hb box rent     just create the host
$ hb box update   update a running box's configuration
$ hb host-select  choose the host, and write the configuration
$ hb remote ...   the remote machinery
$ hb setup        install hb itself
```

## What has been tested

Against a real host, a Hetzner cpx32 in Nuremberg:

- the **conversion**, as one command, to a host running Hydra with
  five services active and the interface answering
- the **park** — a snapshot created and available, the server
  terminated, the account empty
- the **resume** — a new server from the snapshot, at the same
  address, with 1163 store paths intact and the services running

The parking cycle is proven. The store survives it, which is the
whole reason this tool exists.

## What is not yet done

The **jobset** is the gap. Hydra needs a project and a jobset before
anything can be triggered, and neither is created yet. The mechanism
is known — three API calls, and the project's own git URL — but it
has not been written, and the build has never been run end to end.

The **results** come home with `nix copy`, and that is not written
either.

## See also

- [REFERENCES.md](REFERENCES.md) — the things worth reading, and a
  working Hydra to look at
- [buildbox](https://github.com/keithy/buildbox) — the sibling tool,
  for builds that do not need a cache
- [hydra.nixos.org](https://hydra.nixos.org/) — the Nix project's own
  Hydra, building nixpkgs and everything else
