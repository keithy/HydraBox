## Cloudflare — tunnels.
##
## A named tunnel is an outbound connection from a host to Cloudflare's
## edge. The host never needs a public address: cloudflared dials out,
## and Cloudflare reaches the host back through that connection.
##
## The endpoints are the account's, not a zone's, because a tunnel
## belongs to the account and serves whatever names it is given.
##
## The secret is the client's to make. Cloudflare does not hand one
## back — a create returns the tunnel's id and nothing else — so the
## caller generates it and puts it in the credentials file, which is
## what cloudflared reads on the host.

import std/[base64, httpclient, json, options, strutils, sysrand]
import ./api

type
  ## A tunnel in the account.
  Tunnel* = object
    id*: string
    name*: string
    status*: string
    createdAt*: string

  ## What the caller wants a tunnel to be.
  ##
  ## The secret is generated here, because Cloudflare does not issue
  ## one. It is 32 random bytes, base64 encoded — which is what
  ## cloudflared expects in the credentials file.
  TunnelSpec* = object
    name*: string
    secret*: string

  ## The credentials file a host reads.
  ##
  ## This is what goes to /etc/cloudflared on the box, and it is the
  ## one file that holds the secret.
  TunnelCredentials* = object
    accountTag*: string
    tunnelId*: string
    tunnelName*: string
    tunnelSecret*: string

proc tunnels*(c: Credentials): seq[Tunnel] =
  ## Every tunnel in the account.
  ##
  ## Deleted ones are not included — a deleted tunnel still answers
  ## the API, and a caller listing tunnels wants the live ones.
  let parsed = request(c, HttpGet, "/accounts/" & c.accountId & "/cfd_tunnel")

  result = @[]
  for t in parsed["result"]:
    if t.hasKey("deleted_at") and t["deleted_at"].getStr.len > 0:
      continue
    var createdAt = ""
    if t.hasKey("created_at"):
      createdAt = t["created_at"].getStr
    result.add(Tunnel(
      id: t["id"].getStr,
      name: t["name"].getStr,
      status: t["status"].getStr,
      createdAt: createdAt
    ))

proc findTunnel*(ts: seq[Tunnel], name: string): Option[Tunnel] =
  ## The tunnel with this name, if there is one.
  for t in ts:
    if t.name == name:
      return some(t)
  none(Tunnel)

proc createTunnel*(c: Credentials, spec: TunnelSpec): Tunnel =
  ## Create the tunnel, with the secret the caller made.
  ##
  ## The secret goes in the request, because Cloudflare does not
  ## generate one: it is the shared secret between cloudflared and
  ## the edge, and both ends need the same one.
  var body = newJObject()
  body["name"] = %spec.name
  body["config_src"] = %"cloudflare"
  body["tunnel_secret"] = %spec.secret

  let parsed = request(c, HttpPost, "/accounts/" & c.accountId & "/cfd_tunnel", body)
  let t = parsed["result"]

  Tunnel(
    id: t["id"].getStr,
    name: t["name"].getStr,
    status: t["status"].getStr,
    createdAt: (if t.hasKey("created_at"): t["created_at"].getStr else: "")
  )

proc deleteTunnel*(c: Credentials, tunnelId: string) =
  ## Remove the tunnel.
  ##
  ## The tunnel is gone afterwards, and so is any name pointing at it:
  ## the DNS record survives, but it points at nothing.
  discard request(c, HttpDelete, "/accounts/" & c.accountId & "/cfd_tunnel/" & tunnelId)

proc credentialsJson*(cred: TunnelCredentials): string =
  ## The credentials file, as the JSON cloudflared reads.
  ##
  ## The field names are cloudflared's, not ours. It reads
  ## AccountTag, TunnelID, TunnelName and TunnelSecret.
  var j = newJObject()
  j["AccountTag"] = %cred.accountTag
  j["TunnelID"] = %cred.tunnelId
  j["TunnelName"] = %cred.tunnelName
  j["TunnelSecret"] = %cred.tunnelSecret
  $j

proc newSecret*(): string =
  ## A new tunnel secret, base64 encoded.
  ##
  ## Thirty-two bytes from the operating system's cryptographic
  ## source, base64 encoded. This is what cloudflared expects, and
  ## what the edge expects — the same secret on both ends.
  ##
  ## The secret is generated here rather than asked for, because
  ## Cloudflare does not issue one: a create returns the tunnel's id
  ## and nothing else. Whoever makes the tunnel makes the secret, and
  ## keeps it.
  var bytes: array[32, byte]
  if not urandom(bytes):
    raise newException(CloudflareError,
      "could not read the system's random source")
  encode(bytes)

proc secretKeyName*(name: string): string =
  ## The key a tunnel's secret is filed under.
  ##
  ## The estate's scheme: the app's prefix, uppercased, then the
  ## field. So HYDRA__CLOUDFLARE__TUNNEL_TOKEN — the app is Hydra,
  ## and Cloudflare is the field's namespace.
  ##
  ## The app's name is the name given, because the app is the thing
  ## the tunnel belongs to. There is no name in the code: the tool
  ## does not know it is Hydra, and a tool that hardcoded one app
  ## would only work for that app.
  ##
  ## With no name, the key has no prefix — a bare field, for a
  ## secrets file that holds nothing else.
  let upper = name.toUpperAscii()

  if upper.len == 0:
    return "CLOUDFLARE__TUNNEL_TOKEN"

  upper & "__CLOUDFLARE__TUNNEL_TOKEN"

proc tunnelIdKey*(name: string): string =
  ## The key a tunnel's id is filed under.
  ##
  ## The same scheme as the secret's key — the app's name, then the
  ## field. So HYDRA__CLOUDFLARE__TUNNEL_ID for the hydra app.
  ##
  ## The id is not a secret, so it is often kept beside the secret
  ## rather than in it. It is the same name either way, so the two
  ## are found together.
  let upper = name.toUpperAscii()

  if upper.len == 0:
    return "CLOUDFLARE__TUNNEL_ID"

  upper & "__CLOUDFLARE__TUNNEL_ID"
