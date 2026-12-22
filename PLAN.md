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
   the host is NixOS.

4. **The build.** The project's derivations go to Hydra, Hydra
   builds them, and the artefacts come home over the session — the
   same mutagen session, carrying the source out and the results
   back.

5. **The park.** The session is terminated, the host is snapshotted,
   and the server is terminated.

## What is built

| | |
| --- | --- |
| `hb` | the dispatcher |
| `hb rent` | rent the host |
| `hb convert` | infect, push the configuration, rebuild |
| `hb build` | the whole lifecycle, ending in a park |
| `hb park` | snapshot and terminate |
| `hb resume` | a new server from the snapshot |
| `hb release` | park by default; `--destroy` deletes |
| `hb host-select` | choose the host, write the configuration |
| `hb remote ...` | the remote machinery, from buildbox |
| `nixos/configuration.nix` | the host's Hydra configuration |
| `remote-tool/lib/hydra.sh` | the account, the trigger, the status |

## The submodules

| | |
|---|---|
| `bashaform` | the box model, the providers, the launch and the snapshot — at buildbox's pin, `9602b58` |
| `nixbox` | `nixos infect` and `nixos rebuild` — at `2bbe134`, the live branch |

Both are the estate's own, on gitlab, and both are pinned. Neither
is copied.

## What is left

- **The build has never been run.** Nothing here has been tested
  against a host. The conversion in particular is a long, destructive
  path that has never been walked.
- **The jobset.** Hydra needs a project and a jobset, and the jobset
  is the project's own — a `release.nix` or, in the modern Hydra, a
  declarative project whose specification comes from the project's
  flake. Nothing yet creates one.
- **The account.** `hydra-create-user` makes the account that owns
  the projects, but the account needs a role, and which role depends
  on whether the host builds as well as evaluates.
- **The artefacts.** The store is on the host, and the host is
  destroyed after the build. Whatever is wanted out of it has to be
  fetched out — a `nix copy`, or the session carrying it.

## The open questions

- **How does the project's configuration reach the host?** The
  project's own flake is what Hydra builds; the *host's* configuration
  is HydraBox's own. They are different things and must not be
  confused.
- **What happens to a build that is still running when the host is
  parked?** Hydra's queue survives in postgres, but the evaluator
  stops. The job is picked up again when the host resumes.
- **How much does a snapshot cost, and when should one be pruned?**
  The park path prunes to one, keeping the newest and dropping the
  rest.


