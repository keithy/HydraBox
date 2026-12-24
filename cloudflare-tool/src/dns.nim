## The DNS operations.
##
## What the caller wants, expressed in terms of DNS, and not in terms of
## the API. The client does the talking; this decides what to say.

import std/[strutils]
import ./api

type
  ## A name and the zone it belongs to.
  Vhost* = object
    name*: string
    zoneName*: string

proc vhost*(name: string): Vhost =
  ## A vhost name, and the zone it is in.
  ##
  ## The zone is the last two labels of the name: `hydra.angelic.cloud`
  ## is in `angelic.cloud`. That is the Cloudflare convention, and it
  ## holds for every name in the zone.
  let labels = name.split(".")
  if labels.len < 3:
    raise newException(CloudflareError,
      "a vhost name needs a domain and a subdomain: " & name)

  Vhost(name: name, zoneName: labels[^2] & "." & labels[^1])

proc recordFor*(origin: string, proxied: bool): RecordSpec =
  ## The record that points a name at an origin address.
  ##
  ## An `A` record, because the origin is an address and not a name.
  RecordSpec(
    name: "",
    recordType: "A",
    content: origin,
    proxied: proxied,
    ttl: 1
  )

proc isMailRecord*(record: DnsRecord): bool =
  ## Whether this record belongs to the mail.
  ##
  ## The zone carries three MX records, an SPF record and a DKIM key.
  ## They are the estate's, and the tool must never touch them.
  case record.recordType
  of "MX", "TXT", "CNAME":
    # A CNAME is not mail, but a TXT record may be DKIM or SPF.
    if record.recordType == "TXT":
      return true
    return record.recordType == "MX"
  else:
    return false

proc mailRecords*(records: seq[DnsRecord]): seq[DnsRecord] =
  ## The records that belong to the mail.
  for r in records:
    if isMailRecord(r):
      result.add(r)
