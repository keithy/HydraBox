# Session — sendmail for the Hydra box

**Status: plan. Nothing here is built.**

The brief: **HydraBox should be able to send mail.** Hydra's build
notifications need a transport, and there is not one.

## The problem

Hydra sends two kinds of mail, and they are configured in two
different places.

| | what it is | where it is configured |
| --- | --- | --- |
| build notifications | to a project's subscribers, when a build finishes | `notification_sender`, and the transport |
| per-user notifications | to a Hydra account's own address | Hydra's own settings, in the interface — **not** in the Nix module |

The NixOS module (`nixos/modules/services/continuous-integration/hydra/default.nix`
in nixpkgs `nixos-26.11`) covers the first. Its entire email surface:

| option | default | what it does |
| --- | --- | --- |
| `notificationSender` | *required, no default* | the `From:` address |
| `smtpHost` | `null` | sets `EMAIL_SENDER_TRANSPORT=SMTP` and `EMAIL_SENDER_TRANSPORT_host` |
| `sendmail` | `${security.wrapperDir}/sendmail` | the setuid Postfix wrapper |

**There is no `smtpPort`, no `smtpUser`, no `smtpPass`, no TLS option.**
Setting `smtpHost` alone gives Hydra an SMTP client with a hardcoded
port and no authentication exposed — which will not work against any
hosted relay that requires auth.

And `smtpHost` and `sendmail` are **mutually exclusive**: setting
`smtpHost` switches Hydra to its own `Email::Sender` SMTP transport,
which bypasses `sendmail` entirely. So one of them, not both.

## The decision: msmtp, not smtpHost

`smtpHost` stays null. `sendmail` points at **msmtp**.

msmtp is in nixpkgs 26.11 (`pkgs/by-name/ms/msmtp`, version 1.8.32),
and the package already does:

```nix
ln -s msmtp $out/bin/sendmail
```

so `pkgs.msmtp` *is* a sendmail-named program. It runs in sendmail mode
by default — reads a mail on stdin, uses the standard sendmail exit
codes — so Hydra needs no change at all to call it.

**This needs no setuid wrapper and no local MTA.** The default
`security.wrapperDir/sendmail` is the setuid Postfix wrapper, because
Postfix's is setuid. msmtp is not, and it speaks SMTP itself.

## The password problem

msmtp normally keeps the password in its config file. A config file
written by Nix is a file in the **nix store** — and the store is what
the snapshot keeps. That is the same trap the cloudflared layer already
documents: *"a secret in a flake is a secret in the nix store."*

msmtp's `passwordeval` is the way round it. It names a **command** that
msmtp runs to fetch the password, and only when it needs it:

```
passwordeval cat /etc/msmtp-password
```

So the password is never a config value. It is a file in the box's
tree, carried the way the cloudflared credentials already are.

## The shape

| piece | where | in the store? |
| --- | --- | --- |
| the msmtp binary | `pkgs.msmtp` | yes — no secret in it |
| `/etc/msmtprc` | the tree, cooked from a template | no — host, port, user, `passwordeval` only |
| the password | the tree, cooked from the secrets file | no — a file, not a value |

`/etc/msmtprc`:

```
account hydra
host <the relay>
port <the port>
auth on
user <the account>
passwordeval cat /etc/msmtp-password
from hydra@angelic.cloud
tls on
tls_trust_file /etc/ssl/certs/ca-certificates.crt
```

**The `From:` must agree with `notificationSender`.** `notification_sender`
is what Hydra tells the mail library to put in the `From:`; msmtp sets
its own unless told otherwise. If they disagree, one silently wins.

## What is decided, and what is not

**Decided:**

- msmtp, not `smtpHost` — one path, not two
- `passwordeval`, so the password is not in the store
- the password crosses in the tree, like the cloudflared credentials
- `services.hydra.sendmail` points at the msmtp

**Settled — and verified against the live relay:**

1. **The relay.** `smtp.mail.com`, port 587, STARTTLS, authenticating
   as `keithy@consultant.com`. A real mail was sent and delivered, with
   `dkim=pass spf=pass dmarc=pass`.
2. **The `From:` address.** `infra@angelic.com` — an alias the account
   owns, and the only role address available. `hydra@angelic.cloud`
   is **refused** by the relay:
   > 550 Requested action not taken: mailbox unavailable
   > Sender address is not allowed.

   mail.com's aliases are for *receiving*, not for sending, so
   `hydra@angelic.cloud` is not available as a sender at all. The
   account owns exactly two senders: its own address and
   `infra@angelic.com`.
3. **The password.** In the estate's secrets file, as
   `HYDRA__SENDMAIL__PASSWORD`, and it reaches the box in the tree —
   never in the nix store.
4. **The `From:` and the `notificationSender` are the same address.**
   Hydra puts the notification sender in the message and msmtp puts
   its own in the envelope; where they disagree one silently wins.

**Still open:**

- **Which kind of mail.** Build notifications (a) are what `sendmail`
  covers. Per-user Hydra notifications (b) are a *separate* Hydra
  setting and msmtp does not cover them.
- **The box.** Nothing has been deployed — the transport has been
  proved against the relay, but not on a NixOS host.

## The box

`hcloud server list` returns `[]`. **The box was destroyed, not
parked.** The snapshot survives — `474991740`, x86, 160 GB, taken
2026-12-28 — and it is the only copy of the 3.6 GB nix store.

Nothing can be deployed until the box is revived from the snapshot
(`hb resume --confirm`) or re-rented. Reviving is cheaper: it restores
the converted system and the store, and the closure is cached.

## What to do next

1. Confirm the relay, the account, the host, the port.
2. Write the template, the layer, and the `sendmail` binding.
3. Put the password in the estate's secrets file — **Keith applies it.**
4. Revive the box, `hb cook`, `hb update`.
5. Send a test mail and read it.

## The open questions, verbatim

> - **Is `hydra@angelic.cloud` an alias on the
>   `keithy@consultant.com` mail.com account?** If not, the `From:`
>   has to change — and that is `box.pkl`, which is Keith's.
> - The port — 587 with STARTTLS, or something else?
> - The password — into the estate's secrets file, and Keith applies it.
> - Which email feature — (a) build notifications, (b) per-user Hydra
>   notifications, or (c) general outbound SMTP?
> - The box — revive from the snapshot, or re-rent?
