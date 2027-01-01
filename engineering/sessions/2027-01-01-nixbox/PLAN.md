# Session — nixbox in HydraBox: a mutagen session with lock and unlock

**Status: plan. Nothing here is built.**

## The brief

**The box runs NixOS, so nixbox ought to be in HydraBox.** The estate has
`nixbox` — the tooling that manages a NixOS box over ssh: a dedicated key,
a command pack, and mutagen sessions that keep the box's configuration in
step with the local one. HydraBox has none of that. It has a
`remote-tool` that can sync one directory and run a command, but **no lock
and no unlock, and no dedicated key** — and the `+unlock` / `+lock` ssh
aliases are the estate's idiom for exactly this.

**But nixoply is not in play, and that changes the shape of the thing.**

The estate's nixbox leans on nixoply for the *form* of a box's
configuration: the ply, the shape and the family are nixoply's, and
nixoply's template syncs each of them into the box's `/etc/nixos`. **That
is four sessions, and three of them are for trees HydraBox does not
have.**

**HydraBox's layers are its own** — `configuration.box.nix`,
`configuration.base.nix`, `configuration.hydra.nix`,
`configuration.k8s.nix`, and the publication layer on top — **and they are
one directory, not three.**

**So nixbox comes across, and nixoply's template does not.**

## What exists

| | |
| --- | --- |
| `~/angelbox/nixbox` | a **submodule** of the estate, at `2bbe134` — `commands/`, `config/`, `lib/`, `nixos/`, `nixos.conf`, `install-tool/`, `diagnose-tool/`, `storage-tool/`, `ramboot/` |
| `nixbox/config/ssh/nixos.ssh_config` | the `+` aliases: `Host *+nixos` (the dedicated key, `IdentityAgent none`), `Host *+unlock` and `Host *+lock` (each `RemoteCommand ls /run/nixos-cmd`, with a `LocalCommand` that runs `angel unlock`/`angel lock` locally) |
| the dedicated key | `~/.config/sensible-nixos/id_nixos` — XDG, not `~/.ssh/` — generated on first use, rotated with `--refresh-key` |
| the unlock | `ssh-copy-id` the public half, then patch the `authorized_keys` entry to wrap it with `command="/run/nixos-cmd/nixos",no-port-forwarding,…`; then a mutagen session, `--mode one-way-replica`, from the nixbox root to `prep^<host>:/run/nixos-cmd`; then `mutagen sync flush` |
| the lock | find the sessions that match the host, terminate them, and revoke the key |
| nixoply's template | `~/angelbox/nixoply/mutagen/nixoply.tmpl.yml` — **named by the box's model** (`meta.mutagen = "~/angelbox/nixoply/mutagen/nixoply.tmpl.yml"`), and it renders four sessions: `<box>-nixos` (**two-way-resolved**, `alpha: $PWD/nixos` → `beta: prep^<host>:/etc/nixos`), and `<box>-ply`, `-shape`, `-family` (one-way-replica) |
| a realm box | tracks `.mutagen-nixos-cmd.project.yml` **and its `.lock`** in git |
| HydraBox's `remote-tool` | `exec`, `sync`, `test` — and `sync` is already a **two-way-resolved** mutagen session, `--watch-mode portable`, named `hydrabox-${project}-${host}` |
| HydraBox's box model | `meta.nixosOutput`, `meta.publication`, `meta.hydraURL`, `meta.hydraSshHost` — **and no `meta.mutagen`** |

## What is missing

1. **nixbox in HydraBox.** Not present at all — no commands, no ssh
   config, no key.
2. **A mutagen template of HydraBox's own.** nixoply's renders four
   sessions; HydraBox needs one.
3. **`meta.mutagen` on the box.** The template's path is a fact of the
   box's model, and HydraBox's model does not name one.
4. **The dedicated key, and the `+unlock` / `+lock` aliases.**
5. **The lock.** Nothing terminates HydraBox's sessions, and nothing
   revokes anything.

## The design

### The session

**One session, two-way-resolved**, the same mode the estate's `<box>-nixos`
uses and the same mode HydraBox's `remote sync` already uses:

```
sync:
  defaults:
    mode: one-way-replica
    ignore:
      vcs: true
      paths:
        - "_*"
        - ".DS_Store"
        - "*.swp"
        - "*.swo"
        - "result"
        - "result-*"
        - "nohup.out"

  <box>-nixos:
    mode: two-way-resolved
    alpha: "<the box's tree>/ROOT/etc/nixos"
    beta: "prep^<host>:/etc/nixos"
```

**The alpha is HydraBox's own tree** — the box's `ROOT/etc/nixos`, where
the layers and the flake live. **The beta is the host's `/etc/nixos`** —
the same place the estate syncs to, and the same place the conversion
writes.

**Two-way-resolved, and not one-way:** the box's own configuration is
authoritative *on the box* — that is the dendritic model, and the layers
are named by the host's own `configuration.nix` symlink. The local tree is
the source of truth for *what is deployed*, and the box is the source of
truth for *what is running*.

### The template

**`mutagen/hydrabox.tmpl.yml`, in HydraBox, rendered by bash-tpl** — the
same `%` and `<% %>` syntax nixoply's uses, and the same `.box.json` as
the data.

**And it is named by the box's model**, so the estate's convention holds:

```pkl
meta = new Dynamic {
    mutagen = "~/code/HydraBox/mutagen/hydrabox.tmpl.yml"
}
```

### The key, and the command pack

**The dedicated key** at `~/.config/sensible-nixos/id_nixos`, installed
with the forced command — so the key can only ever run the command pack,
never a shell.

**Which raises the question the estate does not have to ask: what is
HydraBox's forced command?** The estate's is `/run/nixos-cmd/nixos`, the
NixOS management command. **HydraBox's `hb remote exec` runs arbitrary
commands** — which a forced command forbids. So either:

- the forced command is HydraBox's own remote command, and `exec` goes
  through it (a request, not a shell), or
- the key that carries the forced command is a **second** key, and `exec`
  keeps the ordinary one — which gives up the property that the
  management key cannot be used for anything else.

**This is the one design decision that cannot be copied and has to be
made.**

### The lock

**Terminate the sessions, then revoke the key** — the estate's order ✓:
terminate anything matching the host, remove the `authorized_keys` entry,
and remove the `.lock` file if there is one.

**And what the lock means for HydraBox is different from the estate's.**
The estate's lock reverts the box to the synced state, because the local
tree is authoritative there. **HydraBox's local tree and the box's
`/etc/nixos` have been two-way-resolved**, so a lock has to say which
one wins — and the dendritic model says the box's own configuration is
the box's.

### And the two things that overlap

**`remote-tool/sync` and nixbox's unlock would both start a session.** The
estate has no such overlap because it has no `remote-tool`. **HydraBox
would have two ways to do the same thing**, and they would disagree about
the session's name and its mode.

**One of them has to go, or the other has to be the same session.**

## The decisions that are open

1. **What is HydraBox's forced command?** — and does `hb remote exec`
   survive at all?
2. **nixbox whole, or nixbox's commands and ssh config only?** The
   submodule brings `install-tool`, `diagnose-tool`, `storage-tool` and
   `ramboot` — none of which HydraBox has a use for.
3. **Does `remote-tool/sync` survive, or does nixbox's unlock replace it?**
4. **Does the lock resolve conflicts local-wards or box-wards?** The
   dendritic model says box-wards; the estate says local-wards.
5. **Is the session file tracked?** The realm tracks both the project file
   and its `.lock` — and a `.lock` is machine-specific.

## What to do next

1. **Decide 1 to 4 above.** They are the design, and everything else
   follows from them.
2. **Take `nixbox` as a submodule** — from the estate, so it is the same
   tool and it tracks upstream ✓ — and cut it down to what HydraBox uses.
3. **Write `mutagen/hydrabox.tmpl.yml`** — one session, HydraBox's tree
   to the host's `/etc/nixos`.
4. **Name it on the box** — `meta.mutagen` ✓.
5. **The ssh config** — `config/ssh/nixos.ssh_config`, with the `+`
   aliases, and `Include`d from `~/.ssh/config` by the estate's glob ✓.
6. **The commands** — `unlock` and `lock`, in HydraBox's own naming.
7. **Prove it** — the box is gone, so this needs a box. **A Hetzner cpx32
   at €0.068/hr, rented, converted, and **released when the test is
   done** ✓.

## The open questions, verbatim

> - **What is HydraBox's forced command, and does `hb remote exec`
>   survive it?**
> - **nixbox whole, or only the commands and the ssh config?**
> - **Does `remote-tool/sync` survive alongside it, or does one replace
>   the other?**
> - **Does the lock resolve local-wards or box-wards?**
> - **Is the session's `.lock` tracked?**
