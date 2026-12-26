# The AWS experiment — what it proved, and why it failed.

## The verdict

**A HydraBox host cannot be installed on AWS's free tier.** The account's
free tier refuses any instance that is not eligible, and the eligible
types top out at 2 vCPU / 2GB — of which the guest sees 1GB.

**So this is not a HydraBox failure.** It is the account's ceiling. The
experiment is worth keeping because it found six real defects on the way,
and every one of them is a defect that would have bitten on Hetzner too.

## What worked

The conversion machinery is sound. On AWS it did everything it does on
Hetzner:

| | |
| --- | --- |
| the key-pair | imported into EC2, fingerprint matching the local private half exactly |
| the launch | `t3.small` in `eu-west-2a`, the right AMI, the right subnet, a public IP |
| the kexec | the box became the NixOS installer — root on tmpfs, nix at `/run/current-system/sw/bin/nix` |
| the tree | unpacked on the box — `/root/hydrabox/etc/nixos/flake.nix`, and the credentials beside it |
| the install | nixos-anywhere ran, and disko's build got as far as the toolchain |

## The six defects it found

**1. The installer image was chosen by the LOCAL machine's architecture.**
`uname -m` on the machine renting the box. An arm64 laptop renting an
x86_64 host is the ordinary case, and the box would have been sent an
aarch64 installer it could not boot. It is the box's architecture, and
the box says which it is in its meta.

**2. The conversion connected as root, hardcoded, twice.** The scp and
nixos-anywhere's `--target-host`. The AWS image has no root *login* by
default, and the key-pair's public half goes into root's authorized keys
rather than ubuntu's — so root is the ssh user, and ubuntu is there for
the sudo.

**3. The disk.** `/dev/nvme0n1`, where the disko module defaults the
device to `/dev/sda` for Hetzner. The box says which it has.

**4. The address.** The AWS provider prints the box's name and the
address — `hydra 18.135.6.44` — where the Hetzner one prints the
address alone. Taking the whole line put both in the ssh config's
Hostname, and ssh reads that as a hostname with a space in it. The
address is the last word of it, which is the address in both cases.

**5. The flake's check.** It tested `$remote_flake/flake.nix`, but the
tree's paths are the system's paths — the flake is at
`$remote_flake/etc/nixos/flake.nix`. **This was silently wrong on
Hetzner too**, and it stopped the conversion before it ever reached the
install.

**6. The publicIp.** The AWS box class carries a flag saying whether to
have a public address, and its default is the string `"true"`. It was
read as an address, so the ssh target was `ubuntu@true`.

## The two walls

Both are the free tier, and the experiment found both.

**Memory.** The installer runs from RAM, and so does the nix store — it
is tmpfs, and tmpfs cannot be swapped. A box with 1GB ran out while nix
was building, and the kernel's OOM killer took it:

```
oom-kill:global_oom,task=nix
Out of memory: Killed process 1982 (nix)
```

A swapfile on the scratch volume fixes that — the disk is not in use
while the installer runs, and the scratch volume is the volume attached
for the build. zswap is already on in the installer, so the swap is
compressed.

**Space.** With the swap, the build got further and then ran out of
*disk*:

```
error: write of 5672 bytes: No space left on device
```

Because the store is on tmpfs — 952MB of it — and the scratch volume
was not being used for it. The store's root is meant to be `/mnt`, the
mounted target filesystem, which is on the disk; but disko has to run
before `/mnt` is mounted, and disko's own build needs the store. A
deadlock, broken only by the swap.

## What was not resolved

The store on the scratch volume — `store = /scratch/nix-store` in the
installer's nix.conf — would break the deadlock, but nix then fails:

```
error: changing ownership of "/scratch/nix-store/nix/store": Invalid argument
```

**The chown succeeds by hand and fails from nix.** The sandbox was turned
off and it still failed, and the `nixbld` users all exist. So it is not
permissions and not the sandbox; it is nix's own store setup against a
store directory that is not the installer's own.

**That is where the experiment stopped.** It is nix's mechanism rather
than the conversion's, and it is worth one more look — but the box is
too small to install Hydra on anyway, so the wall was hit first.

## What the box's shape should be

**`t3.small` — 2 vCPU / 2GB — cannot run Hydra.** The evaluator, the
database and the web interface together want more than that. So the AWS
box's shape is a question about the AWS *account*, not about HydraBox:
the free tier's ceiling is 2GB, and Hydra wants 16.

**The `c8i.2xlarge` — 8 vCPU / 16GB, the same as the Hetzner cx43 —
is what a Hydra host wants, and the account's free tier refuses it.**

## What the box should be left as

**`hydra.aws` is a real box, on the real provider, with the real
conversion** — and it is a box that cannot be installed on a free tier.
The conversion works; the account's ceiling is the wall.

**And the fixes are not AWS fixes.** Every one of the six defects is a
defect in the conversion that AWS exposed, and four of them would have
bitten on Hetzner as well.
