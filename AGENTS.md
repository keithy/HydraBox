# AGENTS.md — HydraBox

Remote CI/CD framework. Rents a disposable cloud host, converts it to
NixOS, runs [Hydra](https://nixos.org/hydra/) on it, builds a project's
derivations, and **parks** the host — snapshotted and stopped, not
destroyed.

## Read the engineering knowledge base - FOR AGENTS

This project is an integration and customization of several tools documented:
`./engineering/frameworks` When you learn something useful about how this
project uses a tool, document it there.

`./engineering/deployments` is for recording information pertinent to different
use occasions.

## Rules

**This is Users's project. Changes are proposed, not applied.**

Read, search, run read-only inspection, and explain freely — that needs
no permission. Editing a file, changing a box, touching a secrets file,
or committing all need it. If a task's scope is unclear, ask before
editing rather than after: one question costs one round trip, a
speculative change costs a revert.

The blast radius is wider than it looks. `hb cook` renders templates
into the box's tree; `hb box convert` writes to a live host; `hb box park`
terminates a server. Say what a change reaches before the first call,
not after.

## The commands

`hb` is the entry point. `hb --help` lists the subcommands.
 
**`--confirm` is the guard.** Every command that spends money, writes to
a box, or destroys one takes it. Without it they print what they would
do. That is deliberate: the dry-run is the default, not an afterthought.

## The layout

```
HydraBox/
├── hb                     # the entry point
├── commands/              # one file per subcommand
├── remote-tool/           # driving the box over ssh
├── hydrabox-examples/   # example box models, one per provider
├── cloudflare-tool/       # the Cloudflare client
├── setup-tool/            # preparing a box
├── bashaform/             # submodule — the estate's provider layer
├── mise/                  # the toolchain
├── engineering/           # plans and sessions — see below
├── ARTICLE.md             # the published article
├── END-TO-END.md          # the end-to-end test, and what it found
├── PLAN.md                # the working design — gitignored
└── README.md
```

## The layers

A box's configuration is a chain, and each layer imports the one below
it. The chain is in the files, where a person reads it.

```
box            the machine and the disk       configuration.box.nix
 └ base        the packages and diagnostics    configuration.base.nix
    └ hydra    the CI server                   configuration.hydra.nix
       └ k8s   the Kubernetes node             configuration.k8s.nix
          └ cloudflared  the tunnel            configuration.cloudflared.nix
```

The flake offers one output per layer, and the box names the one it
wants in its meta: `meta.nixosOutput = "hydra-cloudflared"`.

**The host's configuration is not the project's.** The project's own
flake is what Hydra builds. `configuration.hydra.nix` is HydraBox's, and
it never goes near the project.

## The boxes

`hydrabox-examples/` holds **examples** — box models that show what
HydraBox can manage, one per provider. They are examples and not the
boxes a customer would write: a customer brings their own, and the
directory name says so.

`hydrabox-examples/hydra.hcloud` is a Hetzner ccx23 in Nuremberg, and
`hydrabox-examples/hydra.aws` is the same shape on AWS. Each is a
**model** — `box.pkl`, a pkl file holding the shape, the size, where
it sits, and the key it is reached with.

The shape catalogue lives in the `bashaform` submodule, not here.

**The resolved model is committed** (`.box.json`), unlike every other
box in the estate. It is a derived file, and it drifts silently when
`box.pkl` changes. Refresh it when the model changes:

```bash
cd hydrabox-examples/<name> && bf <provider> box
```

## Secrets

**Never commit a secret. Never put one in the nix store.**

The nix store is what the snapshot keeps. A secret in a flake is a
secret in the store, so the credentials a service needs are carried in
the box's **tree** — a file the cook step renders — and the service is
pointed at the file by path.

The tree is gitignored, and the upstream secrets file is SOPS-encrypted
with age. `~/realm/home.lab/secrets/angelbox.sops.json` is **Keith's** —
read it, propose additions, and let him apply them.

## Templates and cooking

`*-tmpl.*` files are templates. The cook step renders every one of them
in place, with bash-tpl, and the box's cook orthogonal declares it:

```pkl
cook: shape.Cook = new {
    templates = "inplace-bash-tpl"
}
```

The template is the source; the rendered file beside it is a **build
artefact** and is not tracked.

## The engineer's folder

```
engineering/
├── sessions/          # one directory per session
│   └── <date>-<topic>/
│       └── PLAN.md    # what that session is working on
└── PLAN.md            # the standing plan
```

A session is a piece of work in progress. Its `PLAN.md` says what is
being done, what is decided, and what is still open. The standing
`engineering/PLAN.md` is the plan across sessions.

**Note the gitignore.** `PLAN*.md` at the root is ignored — "The plans
are kept out of the repository", and the code is the design of record.
Plans in `engineering/` are working documents and are tracked; the
conventions differ on purpose, and say so in the file.

## Testing

The end-to-end test is the real one: rent, convert, cook, and check
that the interface answers. `END-TO-END.md` records the last run and the
eleven defects it found.

The unit-level specs use bash-spec.sh, with natural-language assertions:

```bash
source ../specs/bash-spec.sh

describe "My Feature"
it "should do something"
expect "$result" to_be "expected"
```

**Commit only on green.** Run the relevant suite, confirm rc=0, and fix
what is red before committing. A commit must leave the tree buildable on
its own — stage every file the change depends on.

**One commit.** Do not split. Concise messages, no attribution, no
emoji. If there is a goal, the message can start `aim: `.
