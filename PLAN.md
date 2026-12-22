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
| `nixos/` | the host, as a flake: the disk, the system, and the two together |
| `remote-tool/lib/hydra.sh` | the account, the trigger, the status |
| `sync-remote-tool.sh` | keeps the borrowed remote-tool in step with buildbox's |

## What has been tested

Against a real host, a Hetzner cx43 in Nuremberg:

| | |
| --- | --- |
| **convert** | one command: rent → stream the installer → kexec → nixos-anywhere → reboot → Hydra running. The disk came out as declared: sda1 1M, sda2 500M ESP, sda3 152.1G root |
| **the services** | hydra-builder, hydra-queue-runner, hydra-server, hydra-ws and postgresql all active; the interface answers HTTP 200; the builder and the queue runner complete their version check |
| **park** | snapshot 472627634 created and available, the server terminated, the account empty |
| **resume** | a new server from the snapshot, at the same address, with 1163 store paths intact and the services running |

**The parking cycle is proven.** The store survives it, which is the
whole reason this tool exists.

## The bugs the real host found

1. **The builder's address needs the scheme.** A bare `host:port`
   leaves the client to guess, and it guesses TLS — and there is no
   certificate, because the queue runner is only on the loopback.
   `http://127.0.0.1:50051` is what it wants.
2. **The generated hardware configuration fights with disko.** Both
   declare `fileSystems."/".device`, and two declarations of the same
   thing is a conflict. The generated file is not imported; the
   qemu-guest profile carries the hardware instead.
3. **`hydraURL` and `notificationSender` have no defaults** in 26.11.
4. **The channel was a year old.** 25.05 has the old Hydra; the queue
   runner and the gRPC builder are in 26.11.
5. **A tar stream piped into ssh does not arrive** — ssh takes the
   stream for its own stdin. The configuration crosses as a tarball,
   over scp.
6. **A pipe loses the exit status.** The install's output goes to a
   file, because a failed install that looks like a successful one is
   the worst outcome.
7. **The rent returns the address before the box boots**, and ssh
   refuses the connection. The conversion waits for it.

## What is left

- **The project and the jobset.** Hydra needs a project, and a
  jobset within it, before anything can be triggered.

  The modern Hydra reads the jobset straight from a **flake**, so the
  jobset is two fields — `type` and `flake`:

  ```
  type  = 1
  flake = 'git+https://github.com/you/yourproject?ref=main'
  ```

  and the evaluator runs:

  ```
  nix-eval-jobs --flake <ref> \
      --select "flake: flake.outputs.hydraJobs or flake.outputs.checks or (throw ...)"
  ```

  **The attribute is not set anywhere.** The evaluator hard-codes it:
  `hydraJobs` if the flake has it, else `checks`, else it throws. So
  the project needs no changes at all — its flake already has
  `checks`, and `nix flake check` is what a CI would run anyway.

  **Neither the project nor the jobset has to be written by hand.**
  The web interface does it:

  | | |
  | --- | --- |
  | the project | `PUT /project/<id>` — name, displayname, owner |
  | the jobset | `PUT /jobset/<project>/<name>` — type, flake |
  | the UI | `/project/create-project` and `/project/<p>/create-jobset` |
  | the trigger | `POST /api/push?jobsets=<project>:<jobset>&force=1` |

  The jobset's form has a **Flake / Legacy** radio button and a
  **Flake URI** field, and `flake` is a validated parameter of the
  jobset update (`oneOf([0, 1])` for the type).

  What HydraBox has to know: the project's **git URL**, because Hydra
  fetches the flake into the store from there. That comes from the
  project's own git remote.
- **The account.** `hydra-create-user` makes the account that owns
  the projects, but the account needs a role, and which role depends
  on whether the host builds as well as evaluates.
- **The results.** The build results are in the nix store on the
  host, and the host is parked. They come home with `nix copy` — the
  proper Nix way, signed, into the local store. The mutagen session
  is dropped: Hydra fetches the source from git itself, so nothing
  needs copying out, and the results are not in the source tree
  anyway.
- **The build has never been run end to end.** Everything up to the
  trigger is proven; the trigger and the watch are written but
  untested.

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

## The next conversion: nixos-anywhere and disko

The conversion now uses `nixos-infect`, which is what the estate's
nixbox wraps. It works — it was run against a real host and the box
came up as NixOS — but it is the older way, and it has two
deficiencies.

**It reuses the host's partition layout.** `nixos-infect` writes
NixOS over the existing root filesystem and keeps whatever partition
scheme the provider image happened to use. The result is a host that
was made by a script rather than declared.

**`nixos-anywhere` with `disko` is the better way.** The disk layout
is *declared* — a `disko.nix` that says what partitions there are,
how big, and what is on them — and `nixos-anywhere` installs NixOS
onto that layout over ssh. The result is a host whose disk is
described, and it is the same description the estate's other NixOS
boxes have.

The cost is that the box needs a `disko.nix` and a `configuration.nix`
that fits it, and the conversion has to wait for the disk to be
formatted rather than reusing what is there.

Both are in nixpkgs: `nixos-anywhere` 1.14.0 and `disko` 1.13.0.

So the next step of the conversion is:

1. A `disko.nix` for the box's disk — the root filesystem, and the
   swap the conversion wants.
2. Running `nixos-anywhere` over ssh, instead of the upstream infect
   script.
3. The same `configuration.nix` — HydraBox's — on top of it.

That also fixes the import problem properly: `nixos-anywhere` takes
the configuration as a flake, so the module tree comes with it.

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


