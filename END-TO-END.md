# The end-to-end test

**A rented Hetzner server, converted to NixOS, running Hydra, published
through a Cloudflare tunnel.** That is what happened, and it took eleven
commits to get there — all of them defects the test found.

## What it proved

```
$ curl -s -o /dev/null -w "%{http_code}" https://hydra.angelic.cloud
200
```

**And it is really Hydra's page:**

```html
<title>Hydra - Overview</title>
```

**On the box:**

| | |
| --- | --- |
| the host | `hydra` — its own name, not the installer's |
| the kernel | the installed NixOS, not the installer's |
| `hydra-server.service` | active |
| `cloudflared-tunnel-hydra.service` | active |
| `http://127.0.0.1:3000` | 200 |
| the tunnel | QUIC and HTTP/2 to Cloudflare's edge, both pass |
| the store | 3.6G |
| the generations | 1 |
| zram | `/dev/zram0` |

**The tunnel is live, the interface is public, and the box is a Hydra
host.** That is the whole of the brief, working.

## The box

A `ccx23` in `nbg1` — 4 dedicated vCPU, 16GB, ~€0.17/hr.

**Not a `cx43`.** Every shared x86 type was unavailable in every
location — `cx43`, `cx33`, `cpx31`, `cpx41` and the rest all said
`Available: no` — so the dedicated line was the only one there was, and
`ccx23` carries the same 16GB of RAM.

## The eleven defects

**Each one was found by running it, and each one is a real defect that
would have bitten on any provider.**

1. **The ssh config's Host pattern was the box's name, not its full
   name.** Two boxes on different clouds are both named `hydra`, so
   both configs matched both names and ssh read one box's config for
   the other. It resolved `hydra.hcloud` to `hydra.aws`'s address — a
   terminated instance — **and the conversion sat retrying it for
   seventy-six minutes while the box was up the whole time.**

2. **The ssh had no timeouts.** It waited for ever on a host that did
   not answer, and it did not notice that the machine it was talking
   to had been replaced underneath it.

3. **The keepalive was too short for the work.** Ten seconds and three
   tries gave up in thirty seconds; sixty and ten gave up in ten
   minutes. **The fetch of a big closure is quiet for ten minutes and
   more**, so the install died mid-fetch with no error anywhere — the
   log simply stopped. Now it is five minutes and twenty tries: an
   hour of silence.

4. **The kexec's step waited on the ssh it was killing.** The kexec
   replaces the kernel under the connection running it, so the
   connection never closed. The step is given a timeout of its own
   now — the kexec happens in six seconds.

5. **The disko module was in the box output's module list, and the
   chain lives in the layer files now.** So the layers above had no
   disko at all, and no `diskoScript`, and nixos-anywhere stopped with
   *"does not provide attribute ... diskoScript"*. **The disk belongs
   to the box** — it is what the box is, as a machine — so it is in
   the box layer now.

6. **There was no boot loader.** The `qemu-guest` profile sets none, so
   the firmware booted the EFI system partition, found nothing, and
   dropped into its own shell:

   ```
   UEFI Interactive Shell v2.2
   Press ESC in 1 seconds to skip startup.nsh or any other key to continue.
   ```

   and the box stopped there, unreachable, with the disk already
   written and no way to boot.

7. **`users.users.root.loginShell` does not exist** — the option is
   `users.users.root.shell`. That one failed the evaluation outright.

8. **`environment.etc`'s source is a PATH, not a script.** *"A
   definition for option `environment.etc."profile.d/box.sh".source` is
   not of type `absolute path`."* The estate's own root layer does it
   the other way — `writeTextFile` with a destination — and that is
   the shape to follow.

9. **The cloudflared module's `credentialsFile` is a PATH option**, and
   a path option's value is copied into the nix store. So the path was
   becoming `/nix/store/cloudflared/hydra.json`, and the evaluation
   failed outright in pure mode. The option is given a placeholder and
   the unit's `LoadCredential` is overridden with the file's real path.

10. **There is no `extraConfig` option** — the error says so, and
    names `unitConfig` and `serviceConfig`. And `ConditionPathExists`
    and `RestartSec` are `[Service]` settings, so `serviceConfig` is
    where they belong.

11. **The secret's length was a number and the check was against a
    string** — so `configured` was never true, the layer was off, and
    no cloudflared service was made at all.

## What the test cost

**Eleven commits, and a box rented and deleted four times.** The
conversion was working at `40ebdb5`; it was broken by changes made in
the belief that the framework's IFS was a bug. **It was not** — a
command given as several lines arrives as one argument per line, and
each line is run as a command of its own, and the lines are joined by
backslashes so the shell on the far end joins them back into one.
**That is how the framework works, and the conversion was written for
it.**

## The rules that came out of it

- **Nix in pure mode can only read what is in the store.** So a file
  beside a flake cannot be read at all, and a path input must be
  inside the flake's own directory. **The secret is in exactly one
  file, it is untracked, and Nix never reads it.**
- **The tree's paths are the system's paths.** The credentials are at
  `/etc/cloudflared/hydra.json` on the box, and the tree's paths are
  the system's because the tree becomes the system's root.
- **A box's name is its name *and* its family.** The ssh config's
  pattern has to say both, or two boxes collide.
- **The install runs from the installer, in RAM**, so the disk can be
  written, and the store is tmpfs, so the store cannot be swapped.
