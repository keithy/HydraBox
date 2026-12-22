# References

The things worth reading, and the ones worth looking at.

## A working Hydra

**[hydra.nixos.org](https://hydra.nixos.org/)** — the Nix project's own
Hydra. It builds nixpkgs, NixOS, GNU, Stratego/XT and more. It is the
best reference there is for what Hydra does, because it does it.

### One build, end to end

**[build 358027175](https://hydra.nixos.org/build/358027175)** — Hydra
building its own manual. A small build, seven seconds, and every part
of it is visible:

```
Status:        Success
System:        x86_64-linux
Nix name:      hydra-manual-0.1
Output:        /nix/store/q21fp68pjma3406bqxg5ybyg96i4px56-hydra-manual-0.1
Machine:       elated-minsky
```

And at the bottom, the one that matters — how to reproduce it:

```bash
nix build 'github:NixOS/hydra/c99e487b269b2a80888a228e0f8bf8e645f19e96?narHash=sha256-71V3yll9ALOtg/WFa3YdVcPLq%2BuG6Q1D/Dum08Bdms4%3D#hydraJobs.manual.x86_64-linux'
```

**That is the whole contract.** The flake reference, and the attribute
within it: `hydraJobs.manual.x86_64-linux`. The build is a Nix
derivation, and Hydra found it by evaluating the flake.

The pages worth reading on that build:

| | |
| --- | --- |
| [the build](https://hydra.nixos.org/build/358027175) | the job, its status, its store paths |
| [its dependencies](https://hydra.nixos.org/build/358027175/build-deps) | what it was built from |
| [its log](https://hydra.nixos.org/build/358027175/log) | the build's output |
| [its evaluations](https://hydra.nixos.org/build/358027175/evals) | the evaluations it was part of |
| [the evaluation](https://hydra.nixos.org/eval/1833188) | the evaluation itself |
| [the jobset](https://hydra.nixos.org/job/hydra/master/overview) | the jobset, and its builds |
| [the project](https://hydra.nixos.org/project/hydra) | the project, and its jobsets |

### The manual, as a build product

The manual is **[build 358027175's output](https://hydra.nixos.org/build/358027175/download/1/hydra/)**
— so it is served from the build's own download path, and that is the
canonical copy:

```
https://hydra.nixos.org/build/358027175/download/1/hydra/
```

The chapters:

| | |
| --- | --- |
| [Introduction](https://hydra.nixos.org/build/358027175/download/1/hydra/introduction.html) | what Hydra is, and why |
| [Jobs](https://hydra.nixos.org/build/358027175/download/1/hydra/jobs.html) | what a job is, and what a jobset holds |
| [Projects](https://hydra.nixos.org/build/358027175/download/1/hydra/projects.html) | projects, and their owners |
| [Configuration](https://hydra.nixos.org/build/358027175/download/1/hydra/configuration.html) | the settings, and where they live |
| [Installation](https://hydra.nixos.org/build/358027175/download/1/hydra/installation.html) | running your own Hydra |
| [Declarative projects](https://hydra.nixos.org/build/358027175/download/1/hydra/plugins/declarative-projects.html) | `spec.json`, and the generated kind |
| [The API](https://hydra.nixos.org/build/358027175/download/1/hydra/api.html) | the REST API, in full |

### The jobset, from the outside

hydra.nixos.org's project `hydra` has two jobsets — `master` and
`nix-next` — and the project page shows the shape HydraBox makes:

```
Project hydra
  Display name: Hydra
  Description:  Hydra, the Nix-based continuous build system
  Owner:        eelco
  Enabled:      Yes
  Jobsets:      master, nix-next
```

## The source

**[NixOS/hydra](https://github.com/NixOS/hydra)** — the implementation.
Three places matter.

### The evaluator's select

`subprojects/hydra-evaluator/src/nix_eval_jobs.rs`:

```rust
"--select",
"flake: flake.outputs.hydraJobs or flake.outputs.checks or (throw \"flake does not provide any Hydra jobs or checks\")"
```

**This is where the attribute is decided, and it is not ours to
decide.** The evaluator takes `hydraJobs` if the flake has it, else
`checks`, else it throws. So:

- a project with a `hydraJobs` output gets Hydra's richer job types
- a project with only `checks` — which is every project with a
  `nix flake check` — works unchanged
- a project with neither fails, and says so

### The jobset's two kinds

`subprojects/hydra/sql/hydra.sql`:

```sql
type          integer not null default 0, -- 0 == legacy, 1 == flake
flake         text,
constraint jobsets_flake_paths_check check (
    (type = 1) = (nixExprInput is null and nixExprPath is null and flake is not null)
),
```

A flake jobset is **two fields**: `type = 1` and `flake`. A legacy one
is `nixexprinput` and `nixexprpath` — a `release.nix` and the input
holding it.

### The API

`hydra-api.yaml`:

| | |
| --- | --- |
| `PUT /project/{id}` | create a project — name, displayname, owner |
| `PUT /jobset/{project-id}/{jobset-id}` | create a jobset — type, flake |
| `POST /api/push?jobsets=<project>:<jobset>` | trigger it |

And the web interface has the same thing in forms: the jobset form has
a **Flake / Legacy** radio and a **Flake URI** field, and `flake` is a
validated parameter of the jobset update.

## A flake that declares its jobs

**[Hydra's own flake](https://github.com/NixOS/hydra/blob/master/flake.nix)**
— the canonical example of `hydraJobs`:

```nix
hydraJobs = {
  build       = forEachSystem (system: packages.${system}.hydra);
  manual      = forEachSystem (system: packages.${system}.hydra-manual);
  systemTests = forEachSystem (system: packages.${system}.hydra-tests);
  ...
};

checks = forEachSystem (system: {
  systemTests = hydraJobs.systemTests.${system};
  clippy      = packages.${system}.hydra-clippy;
  ...
});
```

Note that `checks` is built *from* `hydraJobs` — the two are the same
jobs, seen twice. That is the shape a project should have: `hydraJobs`
if it wants Hydra's job types, `checks` if it just wants the standard
ones.

And note the container configuration, which has the answer to a
question that cost a build to find:

```nix
services.hydra-queue-builder-dev.queueRunnerAddr = "http://[::1]:50051";
```

**The address needs its scheme.** A bare `host:port` leaves the client
to guess, and it guesses TLS — and there is no certificate, because
the queue runner is only on the loopback.

## The NixOS module

The host's configuration uses the module from nixpkgs:

- `services.hydra.enable` — the evaluator, the queue runner, the web app
- `services.hydra.ws.enable` — the websocket server for the build logs
- `services.hydra-builder.enable` — the build agent
- `services.hydra.queueRunner.grpc.{address,port}` — the queue runner's gRPC endpoint
- `services.hydra-builder.queueRunnerAddr` — the builder's address for it
- `services.hydra.hydraURL` — **no default**, and the module needs one
- `services.hydra.notificationSender` — **no default**, and the module needs one

The database is not declared: the module imports the postgres module
and enables postgres itself when the database URL is the local one.

## The parts around it

| | |
| --- | --- |
| [nixos-anywhere](https://github.com/nix-community/nixos-anywhere) | installs NixOS over ssh — the conversion |
| [disko](https://github.com/nix-community/disko) | declares the disk layout |
| [nixos-images](https://github.com/nix-community/nixos-images) | the prebuilt installer image the conversion boots into |
| [nix-eval-jobs](https://github.com/NixOS/nix-eval-jobs) | what the evaluator runs to find the jobs |
| [NixOS/nix](https://github.com/NixOS/nix) | the nix itself |

## The estate's own

| | |
| --- | --- |
| [buildbox](../buildbox) | the tool HydraBox comes from |
| `nixbox` | the estate's NixOS toolbox — `nixos infect`, `nixos rebuild` |
| `bashaform` | the estate's provider layer — launch, snapshot, terminate |
