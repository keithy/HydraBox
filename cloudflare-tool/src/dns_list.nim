## dns-list — the records in the zone.
##
## One binary, one action. The API client and the record operations
## are in the library beside it.

import std/[json, os]
import ./api
import ./cmdopts

proc main*() =
  let opts = parseOptions(commandLineParams())
  let c = credentialsFromEnv()
  let zoneName = if opts.zone.len > 0: opts.zone else: "angelic.cloud"
  let zone = zones(c, zoneName)
  let records = dnsRecords(c, zone.id)

  if opts.json:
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
