## Cloudflare — the API client.
##
## The Cloudflare API is JSON over HTTPS, and the standard library has
## everything needed to talk to it: `std/json` for the bodies and
## `std/httpclient` for the requests. Nothing is fetched, so there is no
## dependency to keep current.
##
## The credential comes from the environment, which mise sets from the
## estate's secrets file. It is never read from a file here, and never
## written to one.

# The SSL support is not on by default: without it, std/httpclient
# refuses to connect over TLS, and the whole client is TLS.
#
# The define is set here rather than on the command line, because
# nimble's own build does not read the build task, and a client that
# cannot reach the API is not much of a client.
{.define: ssl.}

import std/[json, httpclient, options, strutils]
import ./environment

const
  ApiRoot* = "https://api.cloudflare.com/client/v4"

type
  ## The credential and the account it belongs to.
  Credentials* = object
    apiKey*: string
    accountId*: string

  ## A zone — a domain the account holds.
  Zone* = object
    id*: string
    name*: string
    status*: string

  ## One DNS record.
  DnsRecord* = object
    id*: string
    name*: string
    recordType*: string
    content*: string
    proxied*: bool
    ttl*: int

  ## What the caller wants a record to be. The id is empty for a record
  ## that does not exist yet.
  RecordSpec* = object
    name*: string
    recordType*: string
    content*: string
    proxied*: bool
    ttl*: int

  ## Raised when Cloudflare says no. The message is Cloudflare's own, so
  ## that the user is told what the API objected to.
  CloudflareError* = object of CatchableError

proc credentialsFromEnv*(): Credentials =
  ## The credential, from the environment.
  ##
  ## Fails when either is missing, because a call without a key would
  ## be an unauthenticated call and would return a list of zones rather
  ## than an error.
  let apiKey = envOption("CLOUDFLARE__API_KEY")
  let accountId = envOption("CLOUDFLARE__ACCOUNT_ID")

  if apiKey.len == 0:
    raise newException(CloudflareError,
      "no CLOUDFLARE__API_KEY — it comes from the estate's secrets file," &
      " in the domain's namespace or the default one")
  if accountId.len == 0:
    raise newException(CloudflareError,
      "CLOUDFLARE__ACCOUNT_ID is not set — it comes from the estate's secrets file")

  Credentials(apiKey: apiKey, accountId: accountId)

proc request*(c: Credentials, httpMethod: HttpMethod, path: string,
              body: JsonNode = nil): JsonNode =
  ## One call to the API, and the parsed answer.
  ##
  ## The method is the third argument of `request`, not the second —
  ## that is the standard library's order. And it cannot be called
  ## `method`, because `method` is a keyword in Nim.
  ##
  ## A failure from Cloudflare is an exception carrying Cloudflare's own
  ## message, because that message is what the user needs to see.
  var headers = newHttpHeaders({
    "Authorization": "Bearer " & c.apiKey,
    "Content-Type": "application/json",
  })

  var payload = ""
  if body != nil:
    payload = $(body)

  let url = ApiRoot & path
  let response = newHttpClient().request(url, httpMethod, payload, headers)
  let parsed = parseJson(response.body)

  if parsed.hasKey("success") and not parsed["success"].getBool:
    var messages = newSeq[string]()
    if parsed.hasKey("errors"):
      for e in parsed["errors"]:
        if e.hasKey("message"):
          messages.add(e["message"].getStr)
    let detail = if messages.len > 0: messages.join("; ") else: response.body
    raise newException(CloudflareError, detail)

  parsed

proc zones*(c: Credentials, zoneName: string): Zone =
  ## The zone with this name.
  ##
  ## Fails when there is no such zone, rather than returning an empty
  ## option — a caller that asked for a zone wants to know it is not
  ## there.
  let parsed = request(c, HttpGet, "/zones?account.id=" & c.accountId &
                             "&per_page=50")

  for z in parsed["result"]:
    if z["name"].getStr == zoneName:
      return Zone(
        id: z["id"].getStr,
        name: z["name"].getStr,
        status: z["status"].getStr
      )

  raise newException(CloudflareError, "no such zone: " & zoneName)

proc dnsRecords*(c: Credentials, zoneId: string): seq[DnsRecord] =
  ## Every record in the zone.
  ##
  ## All of them, including the mail records — the caller decides what
  ## to do with them.
  let parsed = request(c, HttpGet, "/zones/" & zoneId & "/dns_records?per_page=100")

  result = @[]
  for r in parsed["result"]:
    var ttl = 1
    if r.hasKey("ttl"):
      ttl = r["ttl"].getInt
    result.add(DnsRecord(
      id: r["id"].getStr,
      name: r["name"].getStr,
      recordType: r["type"].getStr,
      content: r["content"].getStr,
      proxied: (if r.hasKey("proxied"): r["proxied"].getBool else: false),
      ttl: ttl
    ))

proc findRecord*(records: seq[DnsRecord], name: string,
                 recordType: string): Option[DnsRecord] =
  ## The record with this name and type, if there is one.
  for r in records:
    if r.name == name and r.recordType == recordType:
      return some(r)
  none(DnsRecord)

proc setDnsRecord*(c: Credentials, zoneId: string, spec: RecordSpec): DnsRecord =
  ## Create the record, or update it if it is already there.
  ##
  ## This is the only writer in the client. It touches the one record it
  ## is given and nothing else — the zone carries mail records, and
  ## rewriting the zone wholesale would break the mail.
  let existing = dnsRecords(c, zoneId)
  let body = %*{
    "type": spec.recordType,
    "name": spec.name,
    "content": spec.content,
    "proxied": spec.proxied,
    "ttl": spec.ttl
  }

  let found = findRecord(existing, spec.name, spec.recordType)

  if found.isSome:
    let id = found.get.id
    let parsed = request(c, HttpPatch, "/zones/" & zoneId & "/dns_records/" & id, body)
    let r = parsed["result"]
    return DnsRecord(
      id: r["id"].getStr,
      name: r["name"].getStr,
      recordType: r["type"].getStr,
      content: r["content"].getStr,
      proxied: r["proxied"].getBool,
      ttl: r["ttl"].getInt
    )

  let parsed = request(c, HttpPost, "/zones/" & zoneId & "/dns_records", body)
  let r = parsed["result"]
  return DnsRecord(
    id: r["id"].getStr,
    name: r["name"].getStr,
    recordType: r["type"].getStr,
    content: r["content"].getStr,
    proxied: r["proxied"].getBool,
    ttl: r["ttl"].getInt
  )

proc removeDnsRecord*(c: Credentials, zoneId: string, recordId: string) =
  ## Take a record away.
  discard request(c, HttpDelete, "/zones/" & zoneId & "/dns_records/" & recordId)
