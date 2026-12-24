## reverse-proxy — put a name in front of the box.
##
## One binary, one action. The name is pointed at the box's address,
## through Cloudflare.
##
## The record is state, not configuration: the origin's address
## changes every time the box is reified, so the record has to be
## rewritten every time. That is why `hb resume` calls this.
##
## The options come from the environment, marshalled there by the
## shim. There is no parsing here: the shim has already decided what
## the options are.

import std/options
import ./api
import ./cmdopts
import ./dns
import ./proxy

proc main*() =
  let vhostName = envOr("CLOUDFLARE__VHOST", "")
  let origin = envOr("CLOUDFLARE__ORIGIN", "")
  let off = isTrue("CLOUDFLARE__OFF")
  let confirm = isFlag("CONFIRM")

  if vhostName.len == 0:
    raise newException(CloudflareError, "--vhost is required")

  let v = vhost(vhostName)
  let c = credentialsFromEnv()

  if off:
    if not confirm:
      raise newException(CloudflareError,
        "this would remove the record — pass --confirm to do it")
    let removed = remove(c, v)
    if removed.isNone():
      echo "off:  there is no record for " & v.name
      return
    echo "off:  removed " & removed.get.recordType & " " & removed.get.name
    return

  if origin.len == 0:
    raise newException(CloudflareError, "--origin is required")

  if not confirm:
    raise newException(CloudflareError,
      "this would write to the zone — pass --confirm to do it")

  let record = apply(c, ProxySpec(vhost: v, origin: origin, proxied: true))
  echo "proxy: " & record.recordType & "  " & record.name & "  -> " &
       record.content & "  proxied=" & $record.proxied

when isMainModule:
  try:
    main()
  except CatchableError as e:
    stderr.writeLine("error: " & e.msg)
    quit(1)
