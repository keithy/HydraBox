# HydraBox

A remote CI/CD framework. Rents a disposable cloud host, converts it
to NixOS, runs Hydra on it, builds the project's derivations, and
**parks** the host — snapshotted and stopped, not destroyed.

It is a sibling of [buildbox](../buildbox), not a fork. The box
model, the remote machinery and the prep-tool come from there; the
lifecycle is different.

## Why park and not terminate

Buildbox destroys its host after every build. That is right for a
build host: the artefact comes home over the session, and the host
has nothing worth keeping.

Hydra is not that. A Hydra host holds a **nix store** — the built
artefacts, and the substituted paths they depend on. Throwing it away
means every build starts from nothing, fetching gigabytes from the
binary cache again.

Parking it keeps the store. The store is the reason this tool exists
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

So:

| | what it costs | what it keeps |
|---|---|---|
| running | ~€0.026/hr | everything |
| **stopped** | **~€0.026/hr** | everything |
| snapshot | much less | the store |
| terminated | nothing | nothing |

Parking is the third row.

## The difference from buildbox

| | buildbox | hydrabox |
|---|---|---|
| the host is | Ubuntu, prepped | **NixOS**, converted |
| the prep is | install a toolchain | **infect, then rebuild as Hydra** |
| the release is | terminate | **park** (snapshot, then terminate) |
| what it builds | the project's own | **nix derivations, through Hydra** |

## The lifecycle

```
hb build         rent → infect → configure Hydra → build → park
hb release       terminate the host (explicit — parking is the default)
hb resume        start a parked host again
hb prep          prepare a host for this project
hb rent          just create the host
hb host-select   choose the host: list them, or resolve one
hb remote ...    the remote machinery, from buildbox
```

## What is on the host

One host, four things:

| | |
|---|---|
| the **store** | `/nix/store` — the built artefacts |
| the **database** | postgres — the job queue and the history |
| the **evaluator** | `hydra-evaluator` — the queue runner |
| the **web** | `hydra-ws` — the interface |

All four are declared in the host's NixOS configuration, not
scripted into it:

```nix
services.postgresql.enable = true;
services.hydra.enable = true;
services.hydra.ws.enable = true;
services.hydra.dbUrl = "postgres://hydra@localhost/hydra";
services.hydra-builder.enable = true;
```

## The plan

1. **The box.** A new box in `boxes/`, on the existing large shape —
   a cx43, 8 vCPU, 16GB. The same model buildbox uses, with its own
   key.

2. **The conversion.** The estate's `nixos infect`, imported from
   nixbox as a submodule. It wraps `elitak/nixos-infect`: it replaces
   the host's OS with NixOS. The host is relaunched from the written
   disk, because the partition table changes under the running
   kernel.

   `nixos infect` runs **locally** and ssh's itself to the box — it
   is not an on-host verb. The box is plain Ubuntu at this point, so
   the `+nixos` route does not exist yet and cannot be used.

3. **The configuration.** The host's `configuration.nix`, with the
   Hydra module enabled. It is pushed out over ssh and the host is
   rebuilt — `nixos rebuild`, which nixbox proxies to the host
   through the `+nixos` route. That route exists by then, because
   the host is NixOS and carries the nixos-cmd pack.

4. **The build.** The project's derivations go to Hydra, Hydra
   builds them, and the artefacts come home over the session — the
   same mutagen session, carrying the source out and the results
   back.

5. **The park.** The session is terminated, then the host is
   snapshotted and stopped. Both say what the host is still costing,
   because a snapshot costs money to keep.

## The submodules

| | |
|---|---|
| `bashaform` | the box model, the providers, the launch and the snapshot — at buildbox's pin, `9602b58` |
| `nixbox` | `nixos infect` and `nixos rebuild` — at `2bbe134`, the live branch |

Both are the estate's own, on gitlab, and both are pinned. Neither
is copied.

## The open questions

- **How does the project's configuration reach the host?** The
  project's own flake is what Hydra builds; the *host's* configuration
  is HydraBox's own. They are different things and must not be
  confused.
- **What happens to a build that is still running when the host is
  parked?** Hydra's queue survives in postgres, but the evaluator
  stops. The job is picked up again when the host resumes.
- **How much does a snapshot cost, and when should one be pruned?**
  The buildbox park path passes `--prune 1`, keeping one snapshot and
  dropping the rest.
- **Which postgres does Hydra talk to?** `services.hydra.dbUrl` wants
  a postgres URL. On one host that is `services.postgresql` locally.

