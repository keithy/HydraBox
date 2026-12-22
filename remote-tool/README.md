# remote-tool

The build host, as seen from the laptop.

A build has exactly one host: the box it was rented from. That is the
whole premise of this sub-suite, and it is why there is no host list
and no tags here. The original `sensible-tool` — "groan does ansible" —
carried a tag/host indirection so that one tool could serve many hosts
at once; `talos-build` used it to reach a single Hetzner box, and
`bb` needs the same thing for the same reason, so the machinery went
as the requirement for it did.

## The verbs

| Verb | What it does |
| --- | --- |
| `sync` | the two-way mutagen session — the source goes out, the artefact comes home |
| `exec` | run a command on the build host |
| `test` | check the build host answers ssh |

```
bb remote sync --confirm          ; start the session
bb remote sync --terminate        ; stop the session
bb remote sync --show             ; show the session that would be started
bb remote exec -- bash build.sh   ; run the build
bb remote test --wait             ; wait for the host to answer
```

## The configuration

The sub-suite reads three values, which `bb host-select` generates
from the box model into `config/default.conf`:

```bash
REMOTE_TARGET='root@amd64.large.hetzner:/root/talos'   # host and remote path
REMOTE_LOCAL_DIR='/home/you/code/talos'                  # the project's directory
REMOTE_SESSION='hydrabox-talos-amd64.large.hetzner'     # the session's name
```

The target is the box's *name*, not its address. The address lives in
the box's `ssh_config`, which `bf update-ip` rewrites when the
instance gets one, and ssh resolves the name through `~/.ssh/config`.
So nothing here needs to know an IP.

## Two things that are deliberately different

**`exec` keeps the exit status.** The original ended with `|| true`,
which is right for an ad-hoc command and wrong for a build: a build
that failed must fail, or the lifecycle reports a success that did not
happen. `exec` here returns ssh's status.

**`exec` runs without `--confirm`.** `--dry-run` only stops ssh
reading the terminal's stdin, so that a command which prompts does not
hang the build. Running a command on a build host is not a destructive
act, and making it ask for confirmation would put a confirmation
between the operator and the build they asked for.

`sync` is different: starting a session changes the remote end, so it
keeps the framework's `--confirm` convention.

## Where this came from

The code is descended from `gitlab.com/keithy/sensible-tool` — the
example sub-suite in `groan-dev` — via `talos-build`'s copy of it.
The mutagen session in particular was written for `talos-build` and
had never been pushed upstream; it is the same session, the same mode
(`two-way-resolved`), the same ignore list.

The framework core in `remote` is the groan dispatcher, unchanged.

## What was dropped

- the host list and the tags (`sensible_host_names`, `sensible_tags`,
  `sensible_deploy`, `sensible_install`) — a build has one host
- `deploy` — the project arrives by mutagen, not by rsync; there is
  nothing of ours to put on the host
