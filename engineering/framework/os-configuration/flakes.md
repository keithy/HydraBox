# Nix flakes — how they are used here

**Status: the framework, as HydraBox uses it.**

The whole host is a flake. This is what the flake is, and what
HydraBox asks of it.

## What the flake is here

**The host, as one expression.** `hydrabox-examples/<name>/ROOT/etc/nixos/flake.nix`
— the disk, the system, and every layer of it, in one file.

```nix
{
  description = "HydraBox — the Hydra CI host";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";
  };
  ...
}
```

**The channel is pinned** — `nixos-26.11` — and `disko` *follows* it,
so both are the same nixpkgs. Without the `follows`, disko would be
evaluated against a different nixpkgs than the host, and the two would
disagree.

## One output per layer

The flake offers a `nixosConfigurations` entry for each layer:

| output | the layer |
| --- | --- |
| `box` | the machine and the disk |
| `base` | the packages and the diagnostics |
| `hydra` | the CI server |
| `hydra-k8s` | the Kubernetes node as well |
| `hydra-cloudflared` | published through a tunnel |

Each is **the one below it plus its own layer**, so the chain is in
the layer files where a person reads it, and the outputs stay thin on
purpose — they name their layer and nothing else.

The box names the output it wants in its model:

```pkl
meta.nixosOutput = "hydra-cloudflared"
```

**The `box` output is the floor, and it has a job.** It is what a box
with too little memory for the services can still install — so it says
whether the disk and the system are the problem, or the services.

## `specialArgs` — passing a flake input to a module

**A module cannot reach a flake input.** `disko` is an input, and the
disko module is the input's own, so it has to be handed over:

```nix
nixosConfigurations.box = nixpkgs.lib.nixosSystem {
  system = "x86_64-linux";
  modules = [ ./configuration.box.nix ];
  specialArgs = { inherit disko; };
};
```

The box layer then imports it:

```nix
imports = [
  (modulesPath + "/installer/scan/not-detected.nix")
  (modulesPath + "/profiles/qemu-guest.nix")
  disko.nixosModules.disko
  ./disko.nix
];
```

**`modulesPath` is how a module reaches nixpkgs' own modules** —
`qemu-guest` is a profile in nixpkgs, not in the box's tree.

## The tunnel's details

The cloudflared output passes one more thing:

```nix
specialArgs = { inherit disko; tunnelDetails = self.tunnelDetails; };
```

`self.tunnelDetails` is declared in the flake's own outputs:

```nix
tunnelDetails = {
  Hostname = "hydra.angelic.cloud";
  TunnelName = "hydra";
  SecretLength = 44;
};
```

**Why is this in the flake rather than in a file beside it?** Because a
file beside a flake cannot be read at all — pure evaluation can only
read what is in the store. The secret is nowhere near it: the
credentials hold it, in the tree's `/etc/cloudflared`, and they are
untracked, and the service reads them by filename. So the layer needs
nothing of the secret but its length, and the length is a number.

**A length is a number, and not a secret.** Cloudflare's secret is
forty-four characters, base64 of thirty-two random bytes, and anything
else is refused. So a length of forty-four says the secret was set and
is the right size — and it says it without the secret being anywhere
near the store.

**`TunnelName` is bound once and used twice.** The module makes a unit
called `cloudflared-tunnel-<name>` for each tunnel it is told about, so
the name is part of the unit's name — and two substitutions of the
same variable could disagree, and then the layer would be overriding a
unit that does not exist.

## The packages

Each output also has a package, for the boxes that want to build them:

```nix
packages.x86_64-linux.box =
  self.nixosConfigurations.box.config.system.build.toplevel;
```

The system itself, as a package. This is what a Hydra job would build
— a NixOS system, reproducibly, from the box's own description.

## How the conversion uses it

The flake is copied to the box and **nixos-anywhere** installs it:

```
nix run github:nix-community/nixos-anywhere -- \
    --flake ${remote_flake}/${flake_path}#${output} \
    --target-host ${ssh_user}@127.0.0.1 \
    --phases disko,install \
    --extra-files ${remote_flake} \
    --generate-hardware-config nixos-generate-config ./hardware-configuration.nix
```

Four things in that command:

- **`#${output}`** — the flake reference names the *output*, which is
  how the box's `meta.nixosOutput` becomes the thing that is
  installed.
- **`--phases disko,install`** — the disk is written, then the system
  is installed. **The `reboot` phase is not used**, because the
  conversion reboots itself afterwards.
- **`--extra-files ${remote_flake}`** — the tree is the box's `ROOT`
  tree, and it is copied into the installed system's root. So the
  files land at the root of the system, and they land *after* disko
  has written the disk, so they survive it.
- **`--generate-hardware-config`** — the hardware configuration is
  *generated* on the box, not written here. It is generated and then
  **not imported**, because it declares the filesystems and disko
  declares them too.

## The flake is read from the box, not from here

**The configuration is copied to the box first: nixos-anywhere reads
the flake from there.** It is unpacked on the installer, because that
is the same tree nixos-anywhere copies into the system.

This matters for one reason: **a path in the flake is a path on the
box.** The box's configuration lives under `ROOT/etc/nixos`, and the
ROOT tree is what becomes the system's root — so `/etc/nixos` on the
box is `ROOT/etc/nixos` in the tree.

## The model is not in the flake

**Nix cannot read the box's model.** Pure evaluation reads only what
is in the store, and `box.pkl` is not in it. So the values the flake's
layers need from the model are read at *cook* time, from the model's
resolved form — `.box.json` — and rendered into `hydra-params.nix`.

That is the estate's own way of doing it: the dashboard's
`application-tmpl.nix` reads `.box.name` and `.box.app` the same way,
and so does every other nix template in the estate.

**The template is the source and the rendered file is the artefact.**
The cook renders `hydra-params-tmpl.nix` into `hydra-params.nix`,
beside it, and the rendered file is a build artefact and is not
tracked.

## Gotchas found the hard way

- **`--extra-files` copies the tree, so the templates must be removed
  from the copy.** A template has no business being on a system, and
  the tree that crosses is the tree that is installed.
- **A secret in the flake is a secret in the store**, and the store is
  what the snapshot keeps. Credentials are carried in the tree.
- **`specialArgs` must be passed to every output that needs it.** A
  module that reads an argument it was not given fails at evaluation,
  and the error names the argument, not the output.

## Where to read next

1. `hydrabox-examples/hydra.hcloud/ROOT/etc/nixos/flake.nix` — the flake itself.
2. `commands/convert.cmd.sh` — the conversion, and the invocation.
3. `nixos/modules/` in nixpkgs — the Hydra module and the disko
   module's own entry point.
4. `END-TO-END.md` — the test that found the defects in this.
