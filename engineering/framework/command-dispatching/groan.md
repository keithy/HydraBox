# Groan — how it works, and how it is used here
 
Groan is the CLI framework under `hb`. This is what it is, how it
works, and where HydraBox sits in it.

The source is `~/code/groan-dev/groan` — a submodule of `groan-dev`,
and `groan-dev` is its test suite. `groan/SKILL.md` is the framework's
own guide to customising it; this is the write-up of what it means for
*this* project.

## What groan is

A **single bash script** — that dispatches to sub-commands in a `commands/` directory

It is MIT licensed. `~/code/groan-dev/groan` is the upstream; the user copies
and renames the script to its own command name to be the CLI manager for given project i.e. 

- `groan` -> `angel` - AngelBox
- `groan` -> `bf` - Bashaform
- `groan` -> `mb` - MicroBox
- `groan` -> `hb` - HydraBox

The User then copies commands, sub-command dispatchers and sub-tools, to build the tool
that they need. If the tool needs:

- to be able to self update, `hb setup update`
- to be able to self install, `hb setup self-install`

**HydraBox is one such a copy, and `hb` is the renamed script**

The groan framework and `hb` script knows nothing about Hydra.
It knows how to run a sub-command, source it, and render its help.

**Parse the standard flags.** `--help`, `--quiet`, `--verbose`, `--dry-run`, `--confirm`, `--config=`, `--theme=` are consumed by the framework *before* any sub-command sees them. 

- `hb --help` 
- `hb --list` 
- `hb --list-all` 

### The debug flags

The `+` prefix separates the framework's own diagnostics from the
user's flags.

| flag | what it shows |
| --- | --- |
| `+D` / `+debug` | user debug — `DEBUG=true`, `VERBOSE=true` |
| `+DD` / `+ddebug` | developer deep debug |
| `+GD` / `+groan-debug` | the dispatcher's own trace — the scan, the match, the path |
| `+CD` / `+config-debug` | the config-file search — which `.conf` files were considered |
| `+XD` / `+bash-debug` | `set -x` — every command bash runs |

`+GD` is the one that answers "why was my command not found". `+CD`
answers "which config was read". They combine.

### The naming convention

A sub-command's filename says how it is invoked:

| pattern | how it runs |
| --- | --- |
| `<name>.cmd.sh` | `source`d in the current shell |
| `<name>.cmd.conf` | `source`d as metadata only — the body does not run |
| `<name>.cmd.exec` | `exec`'d as a new process |
| `<name>.cmd.su` | run under `sudo` |
| `<name>.cmd.<ext>` | `eval`'d |

The extension after the last `.` selects the dispatch mode.

### The sub-command contract

Every sub-command starts the same way:

```bash
me "$BASH_SOURCE" #tradition

s_description="one-line summary"

$METADATAONLY && return
```

- **`me "$BASH_SOURCE"`** sets `my_dir`, `my_path`, `s_path`, `c_dir`.
  Skipping it breaks the help rendering and the breadcrumb.
- **`s_description`** is what `--list` shows.
- **`$METADATAONLY && return`** is what stops the body running when the
  framework is only collecting metadata — which is what `--list all`
  does. Without it, every command executes during a menu listing.

The metadata trio is `s_description`, `s_usage`, and optionally
`s_opts` and `s_description_`. Help is rendered in three blocks:
description, options, usage.

### The flag idiom

```bash
while [[ $# -gt 0 ]]; do
    case "$1" in
        --foo) FOO=true ;;
        --bar=*) BAR="${1#--bar=}" ;;
        *) ;;
    esac
    shift
done
```

`$breadcrumbs` expands to the command path, so help reads the same
everywhere.

### The toolchain

Uses mise-en-place `./engineering/framework/mise.md`

**`hb` is upstream `groan`, byte for byte.** It was once a fork — it
re-ran itself under `mise exec` so that the toolchain would resolve
from any directory. That is gone.

The fork cost 38 lines in the dispatcher, and the capability it bought
is now two lines elsewhere:

- **`hb.conf` exports `MISE_CD`** — so mise reads HydraBox's config
  wherever `hb` is run from, and the tools and the credentials come
  with it.
- **the cloudflare-tool shims run their binary under `mise exec`** —
  so the Nim client gets the credentials in its own environment.

Neither touches the dispatcher. The framework is the framework.

### The five sub-suites

HydraBox has five sub-suites. Each has its own conf and its own
`commands/`; two of them also have their own dispatcher, and three do
not — those are dispatched through the parent's dispatcher with
`g_subcmd_locations` re-rooted.

| suite | dispatcher | conf |
| --- | --- | --- |
| `remote-tool` | `remote-tool/remote` | `remote-tool/remote-tool.conf` |
| `box-tool` | *none — no dispatcher file* | `box-tool/box-tool.conf` |
| `setup-tool` | *none — no dispatcher file* | `setup-tool/setup-tool.conf` |
| `cloudflare-tool` | *none — no dispatcher file* | `cloudflare-tool/cloudflare-tool.conf` |
| `bashaform` | `bashaform/bf` (the submodule's own) | (the submodule's own) |

`box-tool` is the box's lifecycle — rent, convert, update, park,
release, resume — and it is a suite of its own because a suite that
is about one thing is a suite whose name says what it is. The
commands are reached as `hb box <command>`, and they are run from
the box's own directory:

```bash
cd hydra.hcloud && ../../hb box park
```

Which is the estate's own shape: `angel nixos nixoply --set=base`
for a command pack, `bf hetzner launch` for a provider. The suite
is named, and the command is inside it.

The paths in those commands are `${g_dir}` — the installation root —
and not `${my_dir}`, which is the command's own directory and would
change meaning when the command moved into a suite. That is the
whole of what moving a command costs: check what it thinks the
installation root is.

Each is reached through a **shim in the parent's `commands/`**:

```bash
# commands/remote.sub.remote-tool.cmd.sh
me "$BASH_SOURCE" #tradition

s_description="remote tool (the build host)"

g_subTool "${my_dir}/../remote-tool" remote

$METADATAONLY && return

g_readConfig "$s_dest_path"

g_nextDispatch
```

Three steps:

- **`g_subTool <dir> <name>`** declares the destination. It sets
  `s_dest_path` to `<dir>/<name>` — "even if it doesn't exist on disk;
  `g_readConfig` + `g_dispatch` treat it as a context root".
- **`g_readConfig "$s_dest_path"`** re-roots `g_subcmd_locations` to
  the sub-suite's own `commands/`, so the search does not fall back to
  the parent's.
- **`g_nextDispatch`** continues the dispatch with the remaining
  arguments.

**The `.sub.` in the filename is what marks a script as a dispatcher.**
`g_isDispatcher` is the single source of truth — it is
`[[ "${s_file:-}" == *.sub.* ]]` — and both the help short-circuit and
the `--list all` and autocomplete filtering read it.

### The config layering

`remote-tool.conf` is the shape, and HydraBox's own three follow it
(`bashaform`'s is the submodule's own):

```bash
c_description="remote tool (the build host)"

g_subcmd_locations=(
	"${c_dir}/commands"
)
```

The comment in it explains why the config lives there and not in
`hb.conf`:

> A conf file is found by the name of the thing that owns it. `bb.conf`
> belongs to `bb`; this belongs to `remote-tool`.

### The Nim sub-suite — commands in another language

`cloudflare-tool` is **Nim**, not bash. This is the framework's
"sub-commands may be written in any shell or language" feature, and
the shape it takes is worth copying.

Each command is a **Nim binary** with a bash **metadata shim** beside
it:

```
cloudflare-tool/commands/dns-list        → symlink to ../../bin/dns_list
cloudflare-tool/commands/dns-list.cmd.conf  the shim
```

The shim:

```bash
me "$BASH_SOURCE"

s_description="list the DNS records in the zone"
s_usage=\
"
$breadcrumbs                    ; list the records in the zone
$breadcrumbs --zone=<name>     ; list the records in this zone
$breadcrumbs --json            ; the records as JSON
"

($METADATAONLY || $HELPONLY) && return

CLOUDFLARE_TOOL="${CLOUDFLARE_TOOL:-${my_dir}/dns-list}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --zone=*) export CLOUDFLARE__ZONE="${1#--zone=}" ;;
        --json) export CLOUDFLARE__JSON=true ;;
        *) ;;
    esac
    shift
done

exec "${CLOUDFLARE_TOOL}"
```

Three things make it work:

- **The binary is the command's sibling.** A `.cmd.conf` file looks
  for a file of the same name beside it, with or without an extension.
- **Options go through the environment, not the command line.** The
  framework exports its shell variables (`set -o allexport`), so a
  variable declared in the shim is in the binary's environment. The
  framework's own `CONFIRM`, `DRYRUN`, `VERBOSE` are exported too, and
  the binary reads them from there.
- **`($METADATAONLY || $HELPONLY) && return`** — the shim must not
  run the binary when the framework is only collecting metadata.

The naming is the estate's scheme: `APP__FIELD`, with the app being
the tool — `CLOUDFLARE__ZONE`, `CLOUDFLARE__API_KEY`.

### `hb.conf` — the top-level customisations

`hb.conf` follows the framework's stated pattern: append to
`g_options` for the help text, define `g_option--<name>` for the
handler.

It adds `--which`, which answers "where does this installation
actually live" — reporting the executable, the install root, and the
PATH link, because a HydraBox is linked into a PATH directory and run
from anywhere.

It also sets the `HYDRABOX_*` variables that name where bashaform, the
box library and the shared remote library live. It does **not** set
`MISE_CONFIG_FILE` — see the toolchain section above.

## What HydraBox does *not* do

- **It does not use the canonical `g_aliasDispatch` pattern.** The
  framework's preferred pattern for a leaf that chains to a leaf is
  `g_subTool` + `g_readConfig` + `g_aliasDispatch`, in a plain
  `<name>.cmd.sh`. HydraBox uses the older `.sub.<tool>.cmd.sh` form
  with `g_nextDispatch` for all five sub-suites. The older form still
  works — the framework recognises `*.sub.*.cmd.*` — and the
  destination must be declared by `g_subTool` in the body regardless.
- **It does not use `g_declare_options`.** Only one command mentions
  it, and only in a comment.
- **It does not hardlink every entry point to one dispatcher.** There
  are two copies now: `hb` and `remote-tool/remote`, plus
  `bashaform/bf` in the submodule. `hb` is upstream `groan` byte for
  byte. `remote-tool/remote` is 114 lines behind it — it lacks the
  `u_realpath` helper and the `g_debug_opts` completion list, both of
  which are upstream improvements. The framework's own guidance is to
  hardlink them so they cannot drift.

## The gotchas that bite

From the framework's own list, the ones that apply here:

- **`--config=` is consumed by the framework** before sub-commands see
  it. A sub-command looping over `$@` looking for `--config=` will
  never find it. Read `$CONFIG` instead, or use a different flag name.
- **`$METADATAONLY && return`** is not optional. Without it,
  `<prog> --list all` *executes* every command. **All fourteen of
  HydraBox's commands have the guard** — checked, and they all do.

  The `--list` and `--all` flags are distinct: `--list` lists the
  sub-commands of the current level, `--all` (`--list-all`) recurses
  into every reachable suite.
- **`set -o allexport`** leaks plain assignments from sourced files
  into the parent shell. The style constants (`bold`, `dim`, `NL`)
  spread this way; they are inert, so it is tolerated.
- **`me "$BASH_SOURCE"`** is not decoration. Skip it and the help
  rendering breaks.
- **`set -euo pipefail`** is inherited. Use `${var+x}`, not
  `[[ -n $var ]]`, where `set -u` could trip.
- **macOS has no `flock`.** Use `mkdir`, which is atomic on POSIX.

## The naming conventions

| prefix | scope |
| --- | --- |
| `g_*` | global — groan-level |
| `c_*` | command level |
| `s_*` | script / sub-command level |
| `u_*` | utility function |
| `p_*` | print function |
| `_*` | private function |

## Where to read next

1. `~/code/groan-dev/groan/groan` — the dispatcher. The first 200
   lines explain the argv parsing; then `g_readConfig`,
   `g_executeScriptPath`, `g_pathScriptMappingArgs`, `g_subTool`, and
   the `--list all` rendering.
2. `~/code/groan-dev/groan/SKILL.md` — the framework's own guide.
3. `~/code/groan-dev/groan/groan.conf` — the default config shape.
4. `~/code/groan-dev/groan-specs/` — the test suite, `*/*spec.sh`.
5. `~/code/angelbox/docs/COMMANDS.md` — a finished `groan --list all`
   rendered as user-facing reference.
