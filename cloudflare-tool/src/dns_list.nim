## dns-list — the records in the zone.
##
## One binary, one action. The API client and the record operations
## are in the library beside it.
##
## The options come from the environment, marshalled there by the
## shim. There is no parsing here: the shim has already decided what
## the options are.

import std/json
import ./api
import ./cmdopts

proc main*() =
  let zoneName = envOr("CLOUDFLARE__ZONE", "")
  let asJson = isTrue("CLOUDFLARE__JSON")

  if zoneName.len == 0:
    raise newException(CloudflareError, "CLOUDFLARE__ZONE is required")

  let c = credentialsFromEnv()
  let zone = zones(c, zoneName)
  let records = dnsRecords(c, zone.id)

  if asJson:
    var j = newJArray()
    for r in records:
      j.add(%*{
        "id": r.id,
        "name": r.name,
        "type": r.recordType,
        "content": r.content,
        "proxied": r.proxied,
        "ttl": r.ttl
      })
    echo $(j)
    return

  echo "zone: " & zone.name & "  (" & zone.id & ")  " & zone.status
  echo ""
  for r in records:
    echo "  " & r.recordType & "  " & r.name & "  -> " & r.content &
         "  proxied=" & $r.proxied

when isMainModule:
  try:
    main()
  except CatchableError as e:
    stderr.writeLine("error: " & e.msg)
    quit(1)
