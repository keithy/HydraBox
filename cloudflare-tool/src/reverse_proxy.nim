## reverse-proxy — put a name in front of the box.
##
## One binary, one action. The name is pointed at the box's address,
## through Cloudflare.
##
## The record is state, not configuration: the origin's address
## changes every time the box is reified, so the record has to be
## rewritten every time. That is why `hb resume` calls this.

import std/[os, options]
import ./api
import ./dns
import ./options
import ./proxy

proc main*() =
  let opts = parseOptions(commandLineParams())

  if opts.vhost.len == 0:
    raise newException(CloudflareError, "--vhost is required")

  let v = vhost(opts.vhost)
  let c = credentialsFromEnv()

  if opts.off:
    if not opts.confirm:
      raise newException(CloudflareError,
        "this would remove the record — pass --confirm to do it")
    let removed = remove(c, v)
    if removed.isNone():
      echo "off:  there is no record for " & v.name
      return
    echo "off:  removed " & removed.get.recordType & " " & removed.get.name
    return

  if opts.origin.len == 0:
    raise newException(CloudflareError, "--origin is required")

  if not opts.confirm:
    raise newException(CloudflareError,
      "this would write to the zone — pass --confirm to do it")

  let record = apply(c, ProxySpec(vhost: v, origin: opts.origin, proxied: true))
  echo "proxy: " & record.recordType & "  " & record.name & "  -> " &
       record.content & "  proxied=" & $record.proxied

when isMainModule:
  try:
    main()
  except CatchableError as e:
    stderr.writeLine("error: " & e.msg)
    quit(1)
