## dns-set — set one record.
##
## One binary, one action. The record is created if it is not there,
## and updated if it is. Only the record named is touched: the zone
## carries three MX records, an SPF record and a DKIM key, and they
## are the estate's.

import std/os
import ./api
import ./cmdopts

proc main*() =
  let opts = parseOptions(commandLineParams())

  if opts.name.len == 0:
    raise newException(CloudflareError, "--name is required")
  if opts.content.len == 0:
    raise newException(CloudflareError, "--content is required")
  if not opts.confirm:
    # The framework is dry-run unless --confirm is given, and the
    # shim passes it on. Without it nothing is written.
    raise newException(CloudflareError,
      "this would write to the zone — pass --confirm to do it")

  let c = credentialsFromEnv()
  let zone = zones(c, "angelic.cloud")
  let record = setDnsRecord(c, zone.id, RecordSpec(
    name: opts.name,
    recordType: opts.recordType,
    content: opts.content,
    proxied: opts.proxied,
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
