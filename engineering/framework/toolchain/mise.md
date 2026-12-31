# mise — how it is used here

**Status: the framework, as HydraBox uses it.**

HydraBox is a tool, mise is the toolchain manager, used within a `picklebox` network-infrastructure model, read: './engineering/framework/picklebox'

## What mise is doing here

HydraBox needs a set of tools, and they are declared in
`mise/config.toml`:
 
## Using tools via MISE_CD

`mise` relies upon the CWD to invoke tools via shims, however, HydraBox/hb runs in the context of a box-model folder within a `~/realm/client/category/box` hierarchy.

To bridge the gap **`hb` names the directory mise should read from.** `hb.conf` exports
MISE_CD. In the context of hb (the groan framework script renamed - hb), `g_dir` is the installation root.

```bash
export MISE_CD="${MISE_CD:-${g_dir}}"
```

`MISE_CD` changes mise's notion of the *current directory*, so the
whole normal hierarchy applies — HydraBox's `mise/config.toml`, its
`mise/config.local.toml`, and the estate's secrets file beside it:

```bash
$ mise config ls | grep -E "HydraBox|secrets"
~/code/HydraBox/mise/config.toml             pkl, hcloud, awscli, oci, mutagen, ...
~/code/HydraBox/mise/config.local.toml       (none)
~/realm/home.lab/secrets/angelbox.sops.json  (none)
```

This brings in both the tools **and** the credentials.
`MISE_CD` **adds to** the configuration hierarchy instead of replacing it, so the
secrets come with it. And the true CWD the individual box model could provide local overrides.

## The secrets and the binaries

`MISE_CD` puts the secrets into `hb`'s *environment*, so a sub-command
sees them:

```bash
$ hb probe
api=[cfat_g3D] zone=[angelic.cloud]
```

But the **Nim client is a separate process**, and it reads the
environment *it* was given. So each of the cloudflare-tool's shims runs
its binary under `mise exec`:

```bash
mise exec -- "${CLOUDFLARE_TOOL}"
```

The `--` separator is required: `mise exec` takes the command after
`--`, and without it the binary's own arguments are parsed as mise's.

Without the `mise exec`, the binary gets nothing:

```bash
$ hb cloudflare tunnel --list
error: CLOUDFLARE__API_KEY is not set — it comes from the estate's secrets file
```

All four shims do it — `dns-list`, `dns-set`, `reverse-proxy` and
`tunnel`.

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
