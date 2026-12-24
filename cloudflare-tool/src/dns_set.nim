## dns-set — set one record.
##
## One binary, one action. The record is created if it is not there,
## and updated if it is. Only the record named is touched: the zone
## carries three MX records, an SPF record and a DKIM key, and they
## are the estate's.
##
## The options come from the environment, marshalled there by the
## shim. There is no parsing here: the shim has already decided what
## the options are.

import ./api
import ./cmdopts

proc main*() =
  let zoneName = envOr("CLOUDFLARE_ZONE", "")
  let name = envOr("CLOUDFLARE_NAME", "")
  let content = envOr("CLOUDFLARE_CONTENT", "")
  let recordType = envOr("CLOUDFLARE_TYPE", "A")
  let proxied = isTrue("CLOUDFLARE_PROXIED")
  let confirm = isTrue("CONFIRM")

  if zoneName.len == 0:
    raise newException(CloudflareError,
      "no zone — set CLOUDFLARE_ZONE, or pass --zone")
  if name.len == 0:
    raise newException(CloudflareError, "--name is required")
  if content.len == 0:
    raise newException(CloudflareError, "--content is required")
  if not confirm:
    # The framework is dry-run unless --confirm is given, and the
    # shim passes it on. Without it nothing is written.
    raise newException(CloudflareError,
      "this would write to the zone — pass --confirm to do it")

  let c = credentialsFromEnv()
  let zone = zones(c, zoneName)
  let record = setDnsRecord(c, zone.id, RecordSpec(
    name: name,
    recordType: recordType,
    content: content,
    proxied: proxied,
    ttl: 1
  ))

  echo "set:  " & record.recordType & "  " & record.name & "  -> " &
       record.content & "  proxied=" & $record.proxied

when isMainModule:
  try:
    main()
  except CatchableError as e:
    stderr.writeLine("error: " & e.msg)
    quit(1)
