# The engineering knowledge base

This project is an integration and customization of several tools.
`./engineering/framework` is where the **how** is written down: when
you learn something useful about how this project uses a tool,
document it there.

`./engineering/deployment` is for recording information pertinent to
different use occasions.

| | |
| --- | --- |
| `framework/` | how a tool is used here — the tools this project integrates |
| `deployment/` | what a deployment is, and what it is for |
| `implemented/` | what has been built, and what it does |
| `validation/` | how it is proved |
| `sessions/` | one directory per session, with the plan for that piece of work |

**Status: plan. The code is the design of record.**

## The framework

| | |
| --- | --- |
| [command-dispatching/groan](framework/command-dispatching/groan.md) | the CLI framework under `hb` — the dispatcher, the sub-suites, the Nim client |
| [ssh-configuration/ssh-config](framework/ssh-configuration/ssh-config.md) | ssh — the box's own config, the tunnel that carries the ssh, and the options |
| [templating-engine/bash-tpl](framework/templating-engine/README.md) | the template engine — the tags, and the two things that bite |
| [os-configuration/nixos](framework/os-configuration/nixos.md) | the operating system the box runs — the conversion, the layers, the disk |
| [os-configuration/flakes](framework/os-configuration/flakes.md) | the host as one expression — the outputs, `specialArgs`, and how the conversion installs it |
| [os-configuration/dendritic](framework/os-configuration/dendritic_nix_flake_architecture_guide.md) | the dendritic pattern — what the flake is not, and what it would take |
| [toolchain/mise](framework/toolchain/mise.md) | the toolchain — the shim problem, `MISE_CD`, and the config hierarchy |

## Where the work is

| session | what it is about | state |
| --- | --- | --- |
| [2026-12-29-sendmail](sessions/2026-12-29-sendmail/PLAN.md) | mail — Hydra has no transport | planned, blocked on the relay |

## The shape of the plan

**The plans are kept out of the repository.** `PLAN*.md` at the root is
gitignored, and that is deliberate: a plan is working design, it
changes as the thinking changes, and the code is what is published.
`ARTICLE.md`, `END-TO-END.md` and `REFERENCES.md` are the repository's
own record.

The plans in `engineering/` are the exception, and they are tracked.
The reason is that an engineering folder is about the *process* — what
was attempted, what was decided, and why — and that is worth keeping:
it is the only record of the reasoning behind the code.

## The work in flight

### Mail

Hydra sends build notifications and has no transport. The plan is
msmtp as the `sendmail`, with the password carried in the box's tree
rather than in the nix store.

**The relay is mail.com** — `HYDRA__SENDMAIL__HOST="smtp.mail.com"`
and `HYDRA__SENDMAIL__USER="keithy@consultant.com"` are in
`mise/config.local.toml`.

Still open: the **From: address**. `notificationSender` is
`hydra@angelic.cloud`, and mail.com ties sending to its own accounts
— so `hydra@angelic.cloud` has to be an alias on the
`keithy@consultant.com` account, or the `From:` has to become that
address. And the password is still to go into the estate's secrets
file.

### The box

There is no box. `hcloud server list` is empty and there are no
snapshots either. The demonstration host was rented, converted, and
then **parked** — which takes a snapshot, terminates the server, and
**keeps the snapshot**; the park prunes the older ones and the newest
stays. **The snapshot was then deleted by hand**, so the 3.6 GB nix
store is gone and the next host rebuilds it from the binary cache
rather than restoring it.

**Renting is the step that costs money, and it is not the end of the
cost.** The price falls when the shape changes; the billing stops
when the host is released. A host rented for a test is released when
the test is done:

```
hb box release
```

which parks it by default — snapshot the disk, terminate the server,
**and keep the snapshot**, so the next host starts warm.
**A stopped server is still billed**, so a host left running costs
what a host being used costs. The `cpx32` is €0.068/hr against the
`ccx23`'s €0.165, and that saving is worth nothing while the host
stands.

### A project that Hydra has never built

Hydra runs, and the interface answers, but **no project has ever been
built through it.** The account, the jobset, and the project's own
flake reaching the box are all still to do. That is the brief's actual
subject — a CI/CD framework is not proved by a green interface.

## What is known to be broken

- The `bashaform` submodule's commit (`490dbae`, the ccx23 catalogue
  entry) is **local only** — `git push origin beta` times out. Until it
  reaches GitLab, anyone cloning HydraBox cannot rent the box: the
  shape catalogue is what `hydrabox-examples/hydra.hcloud/shape.pkl` imports.
- **`remote-tool/remote` has drifted** from `hb` — it is 114 lines
  behind upstream, and lacks the `u_realpath` helper and the
  `g_debug_opts` completion list. The framework's own guidance is to
  hardlink the dispatchers so they cannot drift apart.
