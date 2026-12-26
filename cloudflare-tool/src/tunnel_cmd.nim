## tunnel — the account's tunnels.
##
## Three actions, chosen by the environment:
##
##   --list     every tunnel in the account
##   --create   make one, with a new secret
##   --delete   remove one
##
## The create prints the credentials file, because the secret is the
## one thing that cannot be recovered: Cloudflare does not keep it,
## and it is what cloudflared reads on the host.
##
## The delete takes the tunnel's name or its id, because a person
## knows the name and a script knows the id.

import std/[json, options]
import ./api
import ./cmdopts
import ./sops
import ./tunnel

proc main*() =
  let doList = isTrue("CLOUDFLARE__LIST")
  let doCreate = isTrue("CLOUDFLARE__CREATE")
  let doDelete = isTrue("CLOUDFLARE__DELETE")
  let doGenSecret = isTrue("CLOUDFLARE__GEN_SECRET")

  let name = envOr("CLOUDFLARE__NAME", "")
  let confirm = isTrue("CONFIRM")

  # The keys in the secrets file are named after the app, and the app
  # is the thing the tunnel belongs to. So the name decides them, and
  # the tool does not know any one app's name.
  let tokenKey = secretKeyName(name)
  let idKey = tunnelIdKey(name)

  # The id comes from the option, or from the key the app's own file
  # would hold it under.
  let givenId = envOr("CLOUDFLARE__TUNNEL_ID", "")
  let tunnelId = if givenId.len > 0: givenId else: envOr(idKey, "")

  let actions =
    (if doList: 1 else: 0) +
    (if doCreate: 1 else: 0) +
    (if doDelete: 1 else: 0) +
    (if doGenSecret: 1 else: 0)

  if actions == 0:
    raise newException(CloudflareError,
      "nothing to do — pass --list, --create, --delete or --gen-secret")
  if actions > 1:
    raise newException(CloudflareError,
      "one action at a time — pass --list, --create, --delete or --gen-secret")

  let c = credentialsFromEnv()

  if doList:
    let ts = tunnels(c)
    if ts.len == 0:
      echo "tunnels: none"
      return
    echo "tunnels: " & $ts.len
    for t in ts:
      echo "  " & t.id & "  " & t.name & "  " & t.status
    return

  if doGenSecret:
    # The secret is made here, on its own, and not as a side effect of
    # making a tunnel.
    #
    # Cloudflare does not issue one — it is the shared secret between
    # cloudflared and the edge, and whoever makes the tunnel makes it.
    # Cloudflare is particular about it: forty-four characters, which
    # is thirty-two random bytes, base64 encoded. Anything else is
    # refused with a JSON parse error, which is not a helpful way to
    # learn the rule.
    let secret = newSecret()

    # The name it is filed under.
    #
    # The key is named after the app, and the app is the thing the
    # tunnel belongs to. So the name decides it: "hydra" becomes
    # HYDRA__CLOUDFLARE__TUNNEL_TOKEN, and "other" becomes
    # OTHER__CLOUDFLARE__TUNNEL_TOKEN.
    let keyName = secretKeyName(name)

    let sopsPath = envOr("CLOUDFLARE__SOPS_FILE", "")
    if sopsPath.len == 0:
      # With nowhere to put it, it is printed. A secret that exists
      # only in a terminal's scrollback is a secret that is easily
      # lost — but it is the person's to keep, and printing it is the
      # only way to hand it over.
      echo secret
      echo ""
      echo "it belongs under " & keyName
      return

    # Into the encrypted file.
    #
    # sops does the encryption, so the secret is encrypted at rest and
    # the age key never touches this process. The value goes in on
    # stdin, so it does not appear in the process list either.
    #
    # The file is set, not created: sops set works on an encrypted
    # file, and the recipient comes from it.
    let target = SopsTarget(
      recipient: sopsRecipient(sopsPath)
    )

    setEncryptedValue(sopsPath, "[\"" & escapeJsonUnquoted(keyName) & "\"]", secret, target)

    echo "written to " & expandPath(sopsPath) & ", encrypted"
    echo "  under " & keyName

  if doCreate:
    if name.len == 0:
      raise newException(CloudflareError, "--name is required")
    if not confirm:
      raise newException(CloudflareError,
        "this would create a tunnel in the account — pass --confirm to do it")

    # The secret comes from the environment, and it is the one thing
    # that cannot be recovered.
    #
    # Cloudflare does not issue a secret — it is the shared secret
    # between cloudflared and the edge, and whoever makes the tunnel
    # makes it. It is readable in exactly one place: the response to
    # the create that made it. After that the API will not give it
    # back, on the tunnel or on the list.
    #
    # So it is not generated here, and it is not printed here. It is
    # read from where it was put — the secrets file, by way of mise —
    # and the create uses what it finds. A tunnel made with a secret
    # nobody kept is a tunnel that can never connect.
    # The key is named after the app, and the app is the thing the
    # tunnel belongs to — so the name decides it, and the tool does
    # not know any one app's name.
    let secret = envOr(tokenKey, "")
    if secret.len == 0:
      raise newException(CloudflareError,
        tokenKey & " is not set — make one with " &
        "'tunnel --gen-secret --name=" & name & "', and keep it. " &
        "It cannot be recovered once the tunnel is made.")

    let t = createTunnel(c, TunnelSpec(name: name, secret: secret))

    echo "tunnel: " & t.id & "  " & t.name & "  " & t.status
    echo ""
    echo "the credentials, for the host:"
    echo credentialsJson(TunnelCredentials(
      accountTag: c.accountId,
      tunnelId: t.id,
      tunnelName: t.name,
      tunnelSecret: secret
    ))
    echo ""
    echo "the secret is the one thing that cannot be recovered — Cloudflare"
    echo "does not give it back. It goes in the secrets file, as"
    echo tokenKey & "."
    return

  if doDelete:
    if name.len == 0 and tunnelId.len == 0:
      raise newException(CloudflareError,
        "--name or --id is required")
    if not confirm:
      raise newException(CloudflareError,
        "this would remove a tunnel from the account — pass --confirm to do it")

    var id = tunnelId
    if id.len == 0:
      let found = findTunnel(tunnels(c), name)
      if found.isNone():
        raise newException(CloudflareError, "no such tunnel: " & name)
      id = found.get.id

    deleteTunnel(c, id)
    echo "tunnel: removed " & id

when isMainModule:
  try:
    main()
  except CatchableError as e:
    stderr.writeLine("error: " & e.msg)
    quit(1)
