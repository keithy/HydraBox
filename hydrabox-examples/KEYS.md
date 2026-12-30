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

### 1. Generate the pair

```bash
ssh-keygen -t ed25519 -f ~/.ssh/buildbox-key.pem -N ""
```

ed25519 works in both clouds. AWS's `import-key-pair` accepts RSA and
ED25519; Hetzner's `ssh-key create` accepts any type ssh-keygen
offers.

### 2. Register the public half in the cloud

**Hetzner:**

```bash
hcloud ssh-key create --name buildbox-key \
  --public-key-from-file ~/.ssh/buildbox-key.pem.pub
```

**AWS:**

```bash
aws ec2 import-key-pair --region eu-west-2 --key-name buildbox-key \
  --public-key-material "$(printf '%s' \
      "$(awk '{print $1" "$2}' ~/.ssh/buildbox-key.pem.pub)" | base64)"
```

Two things about the AWS form, both of which will bite otherwise:

- **The comment is stripped.** AWS rejects the key with a trailing
  comment — the error is *"Character sets beyond ASCII are not
  supported"*, which does not say what the problem is. `awk '{print
  $1" "$2}'` takes the type and the body and leaves the comment off.
- **The value is base64-encoded for the API.** Passing it directly is
  mangled by the shell, and the same misleading error comes back. The
  API wants the whole `ssh-ed25519 AAAA...` string, base64-encoded.

### 3. Point the box at it

```pkl
ssh: shape.Ssh = new {
    keyName = "buildbox-key"
    keyFile = "~/.ssh/buildbox-key.pem"
}
```

`keyFile` may be written with a leading `~`; it is expanded where it
is used.

### 4. Check it

```bash
cd hydrabox-examples/arm.large.hetzner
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
