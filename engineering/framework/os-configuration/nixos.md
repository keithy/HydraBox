# NixOS — how it is used here

**Status: the framework, as HydraBox uses it.**

The box runs NixOS. This is what NixOS is, and what HydraBox asks of
it.

## What NixOS is here

**A declarative operating system.** The whole host — the disk, the
services, the packages — is a Nix *expression* that evaluates to a
system description. Building it produces a bootable image and a
closure in the nix store.

The two properties HydraBox depends on:

| | |
| --- | --- |
| **the store** | every package and every built artefact, content-addressed |
| **atomic upgrades** | a new system is built beside the old one and the bootloader is pointed at it |

**The store is why the box is parked rather than destroyed.** It holds
the artefacts Hydra has built and the substituted paths they depend on.
Throw it away and the next build fetches gigabytes from the binary
cache again.

## The conversion

The box arrives as **Ubuntu** and is converted. Two steps, both the
estate's own:

```
1. ramboot-installer     streams a NixOS installer image, kexecs into it
2. nixos-anywhere        runs inside the installer — partitions, installs, reboots
```

**ramboot-installer** streams a prebuilt installer image to the box and
kexecs into it. The image runs entirely in RAM, so every disk can be
reformatted. It reuses the box's ssh host keys and imports its
authorised keys, so the box stays reachable throughout.

**nixos-anywhere** runs *inside* the installer — which is where nix
is, because a plain Ubuntu box has none. It partitions the disk with
**disko**, installs the configuration, and reboots.

The whole thing takes about **eight minutes**:

| | |
| --- | --- |
| the rent and the address | ~30 seconds |
| the kexec — the image streamed, unpacked, kernel replaced | ~3 minutes |
| the install — closure fetched, system built, disk written | ~5 minutes |
| the reboot and the services | ~30 seconds |

A second run on the same box should be much faster — the closure is
cached on the disk — **not measured**.

## The layers

The host's configuration is a chain, and each layer imports the one
below it. The chain is in the files, where a person reads it.

```
box            the machine and the disk       configuration.box.nix
 └ base        the packages and diagnostics    configuration.base.nix
    └ hydra    the CI server                   configuration.hydra.nix
       └ k8s   the Kubernetes node             configuration.k8s.nix
          └ cloudflared  the tunnel            configuration.cloudflared.nix
```

**Each layer is complete on its own.** The estate's layers are chained
the same way.

The flake offers one output per layer, and the box names the one it
wants in its meta:

```pkl
meta.nixosOutput = "hydra-cloudflared"
```

The demo is published, so it takes the cloudflared one. The others are
opt-in, and nothing is installed on a box that did not ask for it.

## The disk is declared, not inherited

`disko.nix` says what the disk is:

| partition | size | type | mounted at |
| --- | --- | --- | --- |
| boot | 1M | EF02 (BIOS boot) | — |
| ESP | 500M | EF00, vfat | `/boot` |
| root | 100% | ext4 | `/` |

The conversion **writes this**, so the host that comes out is
*declared* rather than whatever the provider's image happened to leave
behind.

**The disk belongs to the box layer**, in the floor, because the layers
above take the box's module list — a layer that is not in the floor is
a layer nothing inherits. And a layer that invented a partition the
disk does not have would leave the host with a filesystem it could not
mount.

**disko is a flake input**, and a module cannot reach a flake input on
its own, so the flake passes it in as `specialArgs` and the box layer
imports it.

## The generated hardware configuration is not imported

The conversion generates a `hardware-configuration.nix`, and it declares
the filesystems — which **disko declares too**. Two declarations of
the same thing is a conflict: the install fails with *"conflicting
definition values"* unless one gives way.

disko's is the right one, because it is the declared layout and it is
what the snapshot captures. So the generated file is **not imported**.

What *is* imported is the `qemu-guest` profile — for the kernel
modules and the initrd's knowledge of the virtio devices. That is what
the nixos-anywhere examples use, for the same reason.

## The bootloader

The box is a **UEFI** machine, and the firmware boots the EFI system
partition. Without the boot loader installed there, the firmware falls
through to its own shell and the box stops there:

```
UEFI Interactive Shell v2.2
Press ESC in 1 seconds to skip startup.nsh or any other key to continue.
```

**systemd-boot** is the one, and the ESP is already mounted at `/boot`
by the disk layout — which is where it wants to be.

```nix
boot.loader.systemd-boot = {
  enable = true;
  configurationLimit = 6;
};
```

The limit is the number of boot entries kept. The default is 100, and
a box that is converted often accumulates them.

## What the box is, as a machine

From `configuration.box.nix`:

- **`networking.hostName = "hydra"`** — the host's *own* name, not the
  installer's.
- **`services.openssh.enable`** and the key in root's
  `authorizedKeys` — because the conversion replaces the whole
  operating system, keys and all. Without the key the box cannot be
  reached after the conversion.
- **`zramSwap`** — compressed swap in RAM, priority 100. The priority
  is raised because the default of 5 is lower than a disk swap's, so
  zram is filled before the disk. A box with both would otherwise swap
  to the disk first, which is the slower of the two.
- **`system.stateVersion = "26.11"`** — matches the channel.

## The Hydra layer

The services are the host's own — they are **not** the project's. The
project's flake is what Hydra builds, and the two must not be
confused.

| | |
| --- | --- |
| `services.hydra.enable` | the CI server |
| `services.hydra.ws.enable` | the websocket server that streams build logs into the interface |
| `services.hydra.port` / `listenHost` | 3000, on `0.0.0.0` |
| `services.hydra-builder.enable` | the build agent — runs the derivations, connects back to the queue runner |
| `services.hydra.queueRunner.grpc.address` / `.port` | `127.0.0.1`, 50051 |
| `services.hydra-builder.queueRunnerAddr` | `http://127.0.0.1:50051` |

**The builder's address carries the scheme, and it must.** A bare
`host:port` leaves the client to guess, and it guesses TLS — and there
is no certificate here, because the queue runner is only reachable
over the loopback.

**The database is not declared.** The Hydra module imports the postgres
module and enables postgres itself when the database URL is the local
one: it creates the `hydra` database and the `hydra` user, and sets up
the ident map. Declaring postgres here as well would be saying it
twice, and the URL would have to match the module's exactly — the
local one goes through the unix socket, not through localhost.

## The trusted users

```nix
nix.settings.trusted-users = [ "root" "@hydra" "@hydra-builder" ];
```

The host is a build machine, so it is trusted: it runs the builds, and
the builds are the estate's own.

## The Kubernetes layer

Opt-in, like everything above it. **k3s as a single node** — server and
agent in one, with an embedded datastore. It is a demonstration that
the layering composes, so it is the smallest thing that is really a
cluster.

The runtime is **Podman**, the estate's choice, and what the estate's
other work already runs on. The kernel modules (`overlay`,
`br_netfilter`, `nf_conntrack`) are declared rather than left to the
kernel's guess, because a node that boots without them fails later
and further away.

**An indented string, not a doubled-quoted one.** Nix does not
continue a `"..."` string over the following lines, so the lines after
it were read as expressions — and `options` is not a variable.

## Gotchas found the hard way

- **Nix cannot read the box's model.** Pure evaluation reads only what
  is in the store, and the model is not in it. So the values are read
  at *cook* time, from the model's resolved form — `.box.json`.
- **A secret in a flake is a secret in the nix store**, and the store
  is what the snapshot keeps. Credentials are carried in the box's
  *tree*, and the service is pointed at the file by path.
- **A path option's value is copied into the store.** So a credentials
  *path* would put the secret in it. The option gets a placeholder,
  and the unit's `LoadCredential` is overridden with the real path.
- **`systemd`'s `ConditionPathExists` and `RestartSec` are `[Service]`
  settings**, so they go in `serviceConfig`, not `unitConfig`. There is
  no `extraConfig` option, and the error says so.
- **A setuid wrapper with no `RestartSec` spins.** The module sets
  `Restart=on-failure` with no delay, so systemd's default of a tenth
  of a second applies and the box spends its life failing every
  hundred milliseconds.

## Where to read next

1. `hydrabox-examples/hydra.hcloud/ROOT/etc/nixos/` — the layers themselves.
2. `nixos/modules/` in nixpkgs — `services/continuous-integration/hydra/default.nix`
   is the Hydra module, and its option list is short.
3. `nixos/modules/security/wrappers/` — the setuid wrapper mechanism.
4. `END-TO-END.md` — the test that found all of the above.
