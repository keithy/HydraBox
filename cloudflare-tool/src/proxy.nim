## The reverse proxy.
##
## Putting a name in front of the Hydra box, through Cloudflare.
##
## The record is state, not configuration: the origin's address changes
## every time the box is reified, so the record has to be rewritten
## every time. That is why `hb resume` calls this.

import std/[options]
import ./api
import ./dns

type
  ## What the proxy should be.
  ProxySpec* = object
    vhost*: Vhost
    origin*: string
    proxied*: bool

proc apply*(c: Credentials, spec: ProxySpec): DnsRecord =
  ## Point the name at the origin, through Cloudflare.
  ##
  ## Creates the record if it is not there, and updates it if it is.
  ## Only that one record is touched — the mail records in the zone are
  ## left exactly as they are.
  let zone = zones(c, spec.vhost.zoneName)

  var recordSpec = recordFor(spec.origin, spec.proxied)
  recordSpec.name = spec.vhost.name

  setDnsRecord(c, zone.id, recordSpec)

proc remove*(c: Credentials, v: Vhost): Option[DnsRecord] =
  ## Take the name away.
  ##
  ## The record is removed rather than left as DNS-only, because a name
  ## that points at a box that is not there is a name that fails.
  let zone = zones(c, v.zoneName)
  let records = dnsRecords(c, zone.id)
  let found = findRecord(records, v.name, "A")

  if found.isNone():
    return none(DnsRecord)

  removeDnsRecord(c, zone.id, found.get.id)
  some(found.get)
