# bash-tpl — the syntax, and how it is used here

**Status: the framework, as HydraBox uses it.**

bash-tpl renders the box's templates. This is its syntax, and the
three things that bite.

The upstream is [TekWizely/bash-tpl](https://github.com/TekWizely/bash-tpl);
its own README is the reference. This is the short version, and what
HydraBox does with it.

## What it is

A template is a text file with shell in it. bash-tpl reads the file and
**writes a shell script** — which the cook then runs.

```
$ bash-tpl my_template.tpl > my_script.sh
```

That is the whole model, and everything else follows from it: **the
template is not rendered, it is compiled.** The generated script is
what produces the output.

**The cook does not run the generated script.** It runs it the other way
round — it *sources* it:

```bash
source <(bash-tpl "$src") > "$out"
```

So the template's substitutions are expanded by the **sourcing shell**,
not by bash-tpl. That is why a template can read a variable from the
environment, and why a substitution is not a value but an expression.

## The tags

| tag | what it does |
| --- | --- |
| `<% $VAR %>` | the **standard tag** — a text tag, the value is trimmed |
| `<%" $VAR "%>` | the **quote tag** — as above, but whitespace is preserved |
| `<%% cmd %>` | the **statement tag** — a command, its output is printed |
| `<%|%d|$VAR|%>` | a text tag with a **format specifier** |

### The standard tag — a value

```
Hello <% $NAME %>
```

becomes

```
printf "%b%s\n" 'Hello ' "$NAME"
```

The value is **trimmed**, so `<% $NAME %>` and `<%$NAME%>` are the
same. Whitespace inside the tag is for the reader, not for the shell.

### The statement tag — a command

```
Hello <%% echo $NAME %>
```

becomes

```
printf "%b%s\n" 'Hello ' "$(echo $NAME)"
```

The difference matters: a standard tag is a **variable**, a statement
tag is a **command**, and it runs in a subshell.

### The quote tag — whitespace kept

```
Hello <%" $NAME "%>
```

The value is not trimmed, so a leading or trailing space survives.
That is the only difference.

## Statement lines and blocks

A line that starts with `%` is a **statement line** — one line of
script, run in place:

```
% [ -z "$1" ] && echo "Error: Missing argument" >&2 && return
Hello <% $1 %>
```

A `%` on its own line opens a **statement block**, and another `%` on
its own line closes it:

```
%
    if [ -z "${1}" ]; then
        echo "Error: Missing argument" >&2
        return
    fi
%
Hello <% $1 %>
```

The block's delimiters must be alone on their line, with nothing else.

## The two things that bite

### 1. Comments

**`%#` is removed from the generated script. `%` is kept.**

```
%# This comment will not appear in the output
% # This comment will appear in the output
Hello world
```

becomes

```
# This comment will appear in the output
printf "%b\n" 'Hello world'
```

**This is why a template that holds a secret must use `%#` and not `#`.**

The password template is the case. msmtp's `passwordeval` sets the
password to **the output of the command it names** — every byte of it
is the credential:

```
passwordeval = "cat /etc/msmtp-password"
```

So the rendered file is read by `cat`, and everything in it is the
password. A plain `#` comment would be printed, and would be sent as
part of the password, and the authentication would fail.

So the password template is written entirely in `%#` comments, and what
is left is the password:

```
%#! mode: 0640
%# The password the mail relay authenticates with.
%# ...
<% ${HYDRA__SENDMAIL__PASSWORD:-} %>
```

**And a blank line is content.** bash-tpl emits `printf "\n"` for it,
so a blank line inside a secret template is a byte in the password. It
has to be `%#` as well — which is why the password template has no
truly blank lines.

### 2. A template is compiled, not interpreted

The generated script is what runs, so what is in the template is
**script**, and the sourcing shell expands it.

That is the good part: a substitution can be any expression, and it is
evaluated when the script is sourced — so it reads the environment at
that moment.

```
"AccountTag": "<% ${CLOUDFLARE__ACCOUNT_ID:-} %>"
```

becomes

```
printf "%b%s%b\n" '"AccountTag": "' "${CLOUDFLARE__ACCOUNT_ID:-}" '"'
```

The `${VAR:-}` is the default, and it is what makes a template safe to
render with an empty environment: an unset variable becomes an empty
string rather than an error.

**The `-` in `${VAR:-}` is not optional** in HydraBox's templates. The
cook runs under `set -u` in places, and an unset variable is an error
there.

## The form specifier

A text tag can carry a format specifier, for a value that needs one:

```
% myint=123
<%|%d|${myint}|%>
```

The delimiters are `|` and `|`, and they can be changed with the
`DELIMS` directive.

## The directives

| directive | what it does |
| --- | --- |
| `INCLUDE` | include another template |
| `DELIMS` | change the delimiters, mid-template if need be |
| `RESET-DELIMS` | back to the defaults |

## What HydraBox uses

Three templates, and between them they use most of the syntax:

| template | what it needs |
| --- | --- |
| `cloudflared/hydra-tmpl.json` | a standard tag per value, and a JSON file so that there can be no comments at all |
| `nixos/hydra-params-tmpl.nix` | standard tags, and the values come from `jq` reading the box's model |
| `etc/msmtp-password-tmpl.txt` | `%#` comments throughout, and one standard tag — the password |

**The cloudflared one is JSON** for a reason: a JSON file cannot carry
a comment, so the credentials file cannot accidentally have one
printed into it. The password file cannot be JSON — it is a password —
so it uses `%#` and the cook has to be careful with it.

## The mode declaration

A rendered file is created by a redirection, and a redirection creates
it **0644** — world readable. That is right for a configuration file
and wrong for a secret.

So a template can declare the mode of its rendered file, in a bash-tpl
comment on its first line:

```
%#! mode: 0640
```

and the cook reads it and applies it. The tree is copied to the box
with its modes intact — the conversion tars it with `tar -p` — so the
mode here is the mode on the box.

It is a bash-tpl comment and not a plain one for the same reason the
rest of the file is: a plain comment would be printed into the
password.

## Where to read next

1. `TekWizely/bash-tpl` — the upstream README, the full reference.
2. `remote-tool/lib/cook.sh` — the cook, and how it renders.
3. `hydrabox-examples/hydra.hcloud/ROOT/etc/` — the three templates.
