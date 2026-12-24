# cloudflare-tool

The Cloudflare side of HydraBox: the DNS, and the proxy that puts a
name in front of the Hydra box.

## The client

The API client is written in **Nim**, and it is compiled to a single
binary with no runtime. It uses only the standard library:

| | |
|---|---|
| `std/json` | the API's bodies |
| `std/httpclient` | the requests |
| `std/options` | the optional fields |

There is no dependency to keep current, and there is nothing to
install but a compiler.

## The commands

```
hb cloudflare dns-list       the records in the zone
hb cloudflare dns-set        change one record
hb cloudflare reverse-proxy  put a name in front of the box
hb cloudflare setup          build the client
```

**The commands are `.cmd.conf` shims.** That is the framework's own
mechanism for a command that is not a shell script: the `.conf` is
read for the command's metadata, and the framework then runs the file
of the same name beside it. The estate's `config.cmd.conf` and
`config.py` are the same shape.

```
commands/dns-list.cmd.conf    the shim
commands/dns-list             the binary, linked beside it
```

**The options are marshalled into the environment.** The framework
exports its shell variables — `set -o allexport` — so a variable the
shim declares is in the environment of the binary:

```bash
--vhost=*) export CLOUDFLARE__VHOST="${1#--vhost=}" ;;
```

and the binary reads it:

```nim
result.vhost = envOr("CLOUDFLARE__VHOST", "")
```

**The names are the estate's scheme: `OPTION__APP__FIELD`.** The app
is the tool, and the field is the option's name — `CLOUDFLARE__ZONE`
is the zone, `CLOUDFLARE__VHOST` is the vhost, and
`CLOUDFLARE__API_KEY` is the credential.

The scheme comes from the Tactical Tools vault, where it is spelled
out in `TTVault >> funcNormalizeOn:` and exercised in
`TTVaultExamples`.

**The option is the domain.** One estate serves several clients, and
`DOMAIN` says which one this is. The reader looks in the domain's
namespace first, and in the default one after that:

```
DOMAIN=ANGELIC

ANGELIC__CLOUDFLARE__API_KEY     ← the domain's
DEFAULT__CLOUDFLARE__API_KEY     ← the default's
```

So a setting that is the same for every client lives in the default
namespace, and one that differs lives in the client's. The default
namespace is not the bare name: the vault's convention is that an
unqualified key belongs to the `default` option, and spelled out is
better than implied.

**The framework's own flags are not in the scheme.** `CONFIRM`,
`DRYRUN` and `VERBOSE` are the framework's variables and it exports
them as they are, so they are read by their plain name.

The framework's own flags — `CONFIRM`, `DRYRUN`, `VERBOSE` — are
already exported by the framework, and the binary reads those too.
Nothing is passed on the command line.

**The descriptions come from the binary.** The framework's listing
pass sources each command file and reads the variables it set — and
the command files ask the binary for theirs, so the description and
the usage sit next to the code that implements them and cannot drift.

The mechanism is an `eval` of what the binary prints:

```bash
eval "$("${CLOUDFLARE_TOOL}" metadata 2>/dev/null)"
```

The binary prints shell assignments, and the framework's shell
evaluates them. That is the whole of the contract between the two.

**The binary also reads the framework's breadcrumbs from the
environment**, so it compiles the whole usage block itself — the
command's own path and every option:

```
hb cloudflare dns-list                       the command
hb cloudflare dns-list --zone=<name>         list the records in this zone
hb cloudflare dns-list --json                the records as JSON
```

The framework runs with `set -o allexport`, so its shell variables are
in the environment of everything it runs. The binary gets `breadcrumbs`
from there.

See `../PLAN-nim-cli.md` for why the framework's contract cannot be
met by a Nim process directly.

`reverse-proxy` reads the box's address from the box's own
`box.ssh_config`, so the record is never stale — the address changes
every time the box is reified, and the record has to follow it.

```bash
hb cloudflare reverse-proxy --vhost=hydra.angelic.cloud
```

## The credential

```
CLOUDFLARE__API_KEY
CLOUDFLARE__ACCOUNT_ID
```

Both come from the estate's secrets file,
`~/realm/home.lab/secrets/angelbox.sops.json`, which mise loads. The
client reads them from the environment and never from a file.

## The zone is a mail zone

`angelic.cloud` carries three MX records, an SPF record and a DKIM
key. They are the estate's.

**The client only ever writes the one record it is given.** It creates
it if it is not there, and updates it if it is. It never rewrites the
zone.

## Building

```bash
hb cloudflare setup
```

That compiles the client and links it into `~/.local/bin`.

The build needs SSL. Without it, `std/httpclient` refuses to connect
over TLS:

```
Error: unhandled exception: SSL support is not available. Cannot
connect over SSL. Compile with -d:ssl to enable.
```

The define is in the source (`{.define: ssl.}` in `src/api.nim`), so it
does not matter how the binary is compiled — nimble's own build, the
nimble's `build` task, or a bare `nim c` all work.

## The tests

```bash
cd cloudflare-tool && nimble test
```

They cover the parts that need no network: the JSON parsing, the
record's shape, and the decisions about what to write. The calls out
to the API are tested against the real zone, once, by hand.

## The layout

```
cloudflare-tool/
├── cloudflare_tool.nimble
├── cloudflare-tool.conf
├── commands/
│   ├── dns-list.cmd.conf      one shim per command
│   ├── dns-set.cmd.conf
│   ├── reverse-proxy.cmd.conf
│   └── setup.cmd.sh           a shell command, so a shell command
├── src/
│   ├── api.nim          the API client
│   ├── cli.nim          the command line
│   ├── cloudflare_tool.nim  the package's entry point
│   ├── dns.nim          the record operations
│   └── proxy.nim        the reverse proxy
└── tests/
    └── tests.nim
```

**The nimble is named `cloudflare_tool`, not `cloudflare-tool`.** Nimble
will not accept a hyphen in a package name, and it derives the package
name from the file's name.

**The package's entry point is `src/cloudflare_tool.nim`, not
`src/cli.nim`.** Nimble compiles the module named after the package, so
`src/cloudflare_tool.nim` is a shim over `src/cli.nim`. The `build` task
compiles `cli.nim` directly, and the two produce the same binary.

**The command files are shims.** Each one takes its metadata from the
framework's shell — which the dispatcher filled in from the binary —
marshals its options into the environment, and execs the binary.

**The setup command is a `.cmd.sh`, not a `.cmd.conf`.** It is a shell
script, so it is a shell command — and it does the work itself,
because it is the thing that builds the binary and cannot be a link to
it. That is the estate's convention: a `.cmd.conf` for a command that
is not a shell script, a `.cmd.sh` for one that is.

## A note on Nim's `case`

Nim's `case` matches the whole string. A pattern of `"--vhost="` matches
only an option with no value — so the option's value has to be stripped
before the case, not inside it:

```nim
var flag = arg
var value = ""

let eq = arg.find('=')
if eq >= 0:
  flag = arg[0 ..< eq]
  value = arg[eq + 1 .. ^1]

case flag
of "--vhost": result.vhost = value
```

This is the sort of thing that compiles, runs, and silently does the
wrong thing.
