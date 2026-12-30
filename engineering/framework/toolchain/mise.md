# mise — how it is used here

**Status: the framework, as HydraBox uses it.**

mise is the toolchain manager. This is what it is doing for HydraBox,
and the one problem it creates.

## What mise is doing here

HydraBox needs a set of tools, and they are declared in
`mise/config.toml`:

```toml
[tools]
pkl = "latest"       # the box model — `pkl eval` makes box.pkl into JSON
hcloud = "latest"    # the provider CLI
awscli = "latest"
oci = "latest"
mutagen = "latest"   # the sync
"github:TekWizely/bash-tpl" = "latest"   # the template renderer
jq = "latest"
nim = "latest"       # the Cloudflare client
uv = "latest"        # the argon2 hashing
```

**This is HydraBox's toolchain, not the project's.** A project that
borrows HydraBox brings its own tools in its own mise config, and
layers them over this.

## The shim problem

**mise installs tools as shims**, and a shim resolves which version to
run from mise's environment. Run `jq` from a directory mise does not
know about, and it says:

```
No version is set for shim: jq
```

**And it fails silently**, because the commands that call `jq` redirect
its stderr. The failure looks like a missing value rather than a
missing tool.

This is not hypothetical. `hb` is run from a *project* directory, and
mise reads the *project's* config there — so the project's mise config,
not HydraBox's, decides which `jq` runs. That is wrong: the project's
tools are the project's business.

## The fix: `mise exec`

**`hb` is run under mise.**

```bash
mise exec -- hb cook
```

That is the whole of it, and two things fall out of it:

| | |
| --- | --- |
| **the tools resolve** | mise puts the versions the config names on the PATH — jq and pkl are the ones this project declares |
| **the credentials arrive** | mise applies its environment to the child, so the secrets file's values are in the environment — which is where the templates read them from |

The second is not a nicety. A template reads the tunnel's hostname and
its secret's length from the environment, and without mise's environment
those are empty and the rendered configuration is **blank where a fact
belongs**.

## Why not `MISE_CD`

`MISE_CD` names the directory mise should read from. It was tried here,
and it does not work — for two reasons, and **both are silent**.

**It changes the working directory.** mise `chdir`s into `MISE_CD`
before it runs a tool, so a tool that reads a relative path resolves it
against `MISE_CD` rather than against the directory it was given.

The cook's templates read `.box.json` relatively, so they looked for it
in the wrong place:

```
jq: error: Could not open file .box.json: No such file or directory
```

And nothing said so — the command that failed had its stderr
redirected, so the render reported success and wrote the file with an
empty value where the model had a real one.

**It does not carry the credentials.** `MISE_CD` changes where the
configuration is *read from*, not what the environment *is*. The values
reach a program mise runs; they do not reach `hb`.

## The estate's way

The estate does it the simple way: **a mise config in the tree that
declares the tools**, found by walking up from the working directory.

```
$ mise config ls | grep -E "HydraBox|secrets"
~/code/HydraBox/mise/config.toml             pkl, hcloud, awscli, oci, mutagen, ...
~/code/HydraBox/mise/config.local.toml       (none)
~/realm/home.lab/secrets/angelbox.sops.json  (none)
```

A box directory is inside the tree, so mise finds it by walking up — the
same way `find_box_json` finds the box. The tools resolve with no
environment variable at all, and the secrets come along beside.

**A box is the unit of work.** There is no project directory, so the
working directory is inside the HydraBox tree, and the tree's own config
is the one mise reads.

## The secrets and the binaries

`MISE_CD` puts the secrets into `hb`'s *environment*, so a sub-command
sees them:

```bash
$ hb probe
api=[cfat_g3D] zone=[angelic.cloud]
```

But the **Nim client is a separate process**, and it reads the
environment *it* was given — which is `hb`'s environment, since the
shim `exec`s it. And `hb`'s environment is mise's, because `hb` is run
under `mise exec`.

So the shims do not need their own `mise exec`. The `--` separator was
needed only because the shim ran `mise exec` itself, and that was a
workaround for `hb` not being under mise at all.

All four shims — `dns-list`, `dns-set`, `reverse-proxy` and `tunnel` —
run their binary directly:

```bash
exec "${CLOUDFLARE_TOOL}"
```

### `mise exec` replaces the environment

**This is worth knowing**, because it is not what it looks like. The
shims marshal their options into the environment and the binary reads
them from there:

```bash
--zone=*) export CLOUDFLARE__ZONE="${1#--zone=}" ;;
```

But `mise exec` gives the child *mise's* environment, so the shim's
export is discarded and the config's value wins:

```bash
$ export CLOUDFLARE__ZONE="custom.example"
$ mise exec -- bash -c 'echo "${CLOUDFLARE__ZONE}"'
angelic.cloud
```

So **`--zone=` on the command line is ignored** — the zone always comes
from the config. That is pre-existing: the old re-run at the top of `hb`
behaved the same way, because it also ran everything under `mise exec`.

The config is authoritative, which is the estate's way: the zone is
the account's, not a per-invocation argument.

## The two config files

| file | tracked | what it holds |
| --- | --- | --- |
| `mise/config.toml` | yes | the tools, and the demo's non-secret settings |
| `mise/config.local.toml` | no | your secrets, and your zone |

**`config.local.toml` wins**, because it is read later. So a machine
that works on another zone needs one line there and nothing else, and a
checkout that works on the demo's zone needs nothing at all.

`mise/config.example.toml` is the template for it.

## The secrets

The secrets come from the estate's SOPS-encrypted file, and mise reads
it:

```toml
[env]
_.file = "{{ env.HOME }}/realm/home.lab/secrets/angelbox.sops.json"
```

**The path is spelled out rather than taken from `ANGELBOX_SECRETS`**,
and the reason is a trap worth knowing:

> `MISE_CONFIG_FILE` replaces the whole config hierarchy with this one
> file — and the global config that sets `ANGELBOX_SECRETS` is not read
> when the template below renders. **A template cannot read a variable
> that the file it is in does not define.**

The estate's own `~/angelbox/mise/config.toml` does use
`ANGELBOX_SECRETS`, because it is read as part of the normal hierarchy.
HydraBox's is not, because it *replaces* it.

**The tool never reads the secrets file itself.** mise reads it, and
the values land in the environment. The names are the estate's scheme:
`APP__FIELD`, where the app is the tool.

## What the environment carries

| variable | what it is |
| --- | --- |
| `CLOUDFLARE__ZONE` | the zone the box's tunnel publishes |
| `CLOUDFLARE__API_KEY` | the credential — a secret, in the secrets file |
| `CLOUDFLARE__ACCOUNT_ID` | the account |
| `HYDRA__CLOUDFLARE__TUNNEL_ID` | the tunnel's id |
| `HYDRA__CLOUDFLARE__TUNNEL_NAME` | the tunnel's name |
| `HYDRA__CLOUDFLARE__ADMIN_USER` | the Hydra administrator's name |
| `HYDRA__CLOUDFLARE__ADMIN_PASSWORD` | the Hydra administrator's password — a secret |
| `HYDRA__SENDMAIL__HOST` | the SMTP relay |
| `HYDRA__SENDMAIL__USER` | the SMTP account |

**These are this machine's, not the box's**, so they are here and not
in the box's model. **A box holds what the box is.**

The password is a secret, so it lives in the secrets file and not in
the committed config. `hb user` reads it, hashes it, and sends only
the hash to the box — so the plaintext never leaves this machine.

## The throwaway environment

`uv` runs the argon2 hashing with `argon2-cffi` fetched into a
throwaway environment:

```bash
uv run --with argon2-cffi --no-project -- python -c '...'
```

**The library is not installed on this machine**, and the plaintext
never reaches anything but the hashing. `--no-project` keeps it out of
any project environment.

## Installing `hb`

`setup.sh` is a thin wrapper over the framework's own self-install:

```bash
./setup.sh                       # dry-run, into ~/.local/bin
./setup.sh --confirm             # do it
./setup.sh /usr/local/bin -Y     # somewhere else, for real
```

The symlink is created by `setup-tool`'s own `self-install` command, so
the behaviour — the PATH check, the directory check, the `--force`
flag — is the framework's and not the script's.

**The default is `~/.local/bin`**, not `/usr/local/bin`, because the
latter is usually root-owned on a workstation and the framework's error
for that case advises `--force`, which is not the actual problem.

## Gotchas found the hard way

- **A shim without mise's environment fails silently.** The commands
  that call `jq` redirect its stderr, so the failure looks like a
  missing value rather than a missing tool. `MISE_CD` is what makes
  mise's environment right, wherever `hb` is run from.
- **`MISE_CONFIG_FILE` replaces the hierarchy, it does not merge.** A
  template in it cannot read a variable from anywhere else — including
  the global config — and the local config and the secrets file are
  dropped entirely. This is why `config.local.toml` spells out the
  secrets path instead of using `ANGELBOX_SECRETS`.
- **`mise exec` replaces the child's environment.** A shim's exported
  option is discarded and the config's value wins — so `--zone=` is
  ignored, and the config is authoritative.
- **`mise exec` needs the `--` separator.** Without it, the binary's
  own arguments are parsed as mise's, and mise reports its usage
  instead of running the binary.
- **The tools are shims, so their versions follow the config that
  names them.** A tool with no version set is a tool that does not
  run.

## Where to read next

1. `mise/config.toml` — the toolchain.
2. `mise/config.example.toml` — the template for the local one.
3. `hb.conf` — where `MISE_CD` is exported.
4. `cloudflare-tool/commands/*.cmd.conf` — the `mise exec` in the shims.
5. `commands/user.cmd.sh` — the argon2 hashing, and the throwaway
   environment.
