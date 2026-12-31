# The keys

A build host needs a key, and the key has two halves that live in
different places:

| Half | Where it lives | What it is |
| --- | --- | --- |
| **public** | the cloud account, named `buildbox-key` | the key the provider injects into the instance |
| **private** | your machine, `~/.ssh/buildbox-key.pem` | the key you log in with |

They are the same key pair. The cloud holds the public half under a
name; you hold the private half in a file.

## The name

**`buildbox-key`** — the same name in every cloud. On Hetzner it is
the ssh-key label (`hcloud ssh-key list`); on AWS it is the EC2
key-pair name (`aws ec2 describe-key-pairs`). One name, both clouds:

```pkl
ssh: shape.Ssh = new {
    keyName = "buildbox-key"              // the name the cloud knows it by
    keyFile = "~/.ssh/buildbox-key.pem"     // the private half, on this machine
}
```

`keyName` is one field across providers. The cloud-side name and the
local-side file are usually *different strings* — the cloud's is the
account's label for the key, the local one is a path — which is why
there are two fields.

## Providing a key

**One command, per cloud.** It makes the pair, registers the public
half, and does only what is missing — so it is safe to run as often as
you like.

```bash
cd hydrabox-examples/buildbox.hcloud
bf hetzner key --make
```

```bash
cd hydrabox-examples/buildbox.aws
bf aws key --make
```

**The keypair is made here and the private half never leaves the
machine.** The account holds the public half, under a name, and that
is enough to launch an instance.

**Ed25519 works in both clouds.** AWS's `import-key-pair` accepts RSA
and ED25519; Hetzner's accepts them too — **but not every type
ssh-keygen offers.** Hetzner's API validates the type against a fixed
list, and the post-quantum hybrid — ML-DSA-44, which is NIST FIPS 204
and which OpenSSH 10 makes by default — is **not on it**. The
provider's type carries the list, and the command takes the best one
the cloud takes and this machine can make.

**On Oracle Cloud it is a third shape again:** the pair is made here
too, and the public half is injected into the instance when it is
launched. There is no key-pair in the account at all.

```bash
bf oci key --make
```

### Point the box at it

```pkl
ssh: shape.Ssh = new {
    keyName = "buildbox-key"
    keyFile = "~/.ssh/buildbox-key.pem"
}
```

`keyFile` may be written with a leading `~`; it is expanded where it
is used.

### Check it

```bash
cd hydrabox-examples/buildbox.hcloud
bf hetzner setup
```

```
  ok      private key
            /Users/keith/.ssh/buildbox-key.pem
  ok      ssh key
            'buildbox-key' is registered in Hetzner
```

The setup command reports both halves, so a missing or mismatched key
is visible before a host is rented.

## One key per account, not per box

Hetzner will not let one public key have two names — registering the
same key as both `micro-demo` and `buildbox-key` fails with *"SSH key
not unique"*. AWS has no such limit.

So the key is named once per cloud account, and every build host in it
uses that name. A second account, or a second machine with its own key,
needs its own name — and the box says which:

```pkl
keyName = "buildbox-key"           // the account's key
keyName = "someone-elses-key"      // a different account's key
```

## Why the key is on the box

The key name belongs on the box, not on the instance shape. A shape
describes hardware — `cx43` is "8 vCPU, 16GB, Ubuntu 24.04" — and two
boxes on the same shape may use different keys. When the name was in
the catalogue, it could not: the shape named a key, and the instance
level override could never differ from what the shape already said.
