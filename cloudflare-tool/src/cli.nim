## The command line.
##
## The binary the shell commands call. It does the work; the shell
## commands parse the options and format the output.
##
##   cloudflare dns-list
##   cloudflare dns-set --name=hydra.angelic.cloud --content=1.2.3.4 [--proxied]
##   cloudflare reverse-proxy --vhost=hydra.angelic.cloud --origin=1.2.3.4
##   cloudflare reverse-proxy --vhost=hydra.angelic.cloud --off

import std/[json, os, options]
import ./api
import ./dns
import ./proxy

type
  Options* = object
    vhost*: string
    origin*: string
    name*: string
    recordType*: string
    content*: string
    proxied*: bool
    off*: bool
    json*: bool
    zone*: string

proc parseOptions*(args: seq[string]): Options =
  ## The options.
  result = Options(
    vhost: "",
    origin: "",
    name: "",
    recordType: "A",
    content: "",
    proxied: false,
    off: false,
    json: false,
    zone: ""
  )

  # The value of an option is everything after the "=".
  #
  # Nim's `case` matches the whole string, so "--vhost=" alone would
  # only match an option with no value. The prefix is stripped here
  # instead, and the case matches the flag on its own.
  for arg in args:
    var flag = arg
    var value = ""

    let eq = arg.find('=')
    if eq >= 0:
      flag = arg[0 ..< eq]
      value = arg[eq + 1 .. ^1]

    case flag
    of "--vhost": result.vhost = value
    of "--origin": result.origin = value
    of "--name": result.name = value
    of "--type": result.recordType = value
    of "--content": result.content = value
    of "--zone": result.zone = value
    of "--proxied": result.proxied = true
    of "--off": result.off = true
    of "--json": result.json = true
    else: discard

proc usage*() =
  echo """usage:
  cloudflare dns-list [--zone=<name>]
  cloudflare dns-set --name=<name> --content=<address> [--type=A] [--proxied]
  cloudflare reverse-proxy --vhost=<name> --origin=<address> [--proxied]
  cloudflare reverse-proxy --vhost=<name> --off
"""

proc printRecord*(r: DnsRecord) =
  echo "  " & r.recordType & "  " & r.name & "  -> " & r.content &
       "  proxied=" & $r.proxied

proc cmdDnsList*(c: Credentials, opts: Options) =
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
    printRecord(r)

proc cmdDnsSet*(c: Credentials, opts: Options) =
  if opts.name.len == 0:
    raise newException(CloudflareError, "--name is required")
  if opts.content.len == 0:
    raise newException(CloudflareError, "--content is required")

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

proc cmdReverseProxy*(c: Credentials, opts: Options) =
  if opts.vhost.len == 0:
    raise newException(CloudflareError, "--vhost is required")

  let v = vhost(opts.vhost)

  if opts.off:
    let removed = remove(c, v)
    if removed.isNone:
      echo "off:  there is no record for " & v.name
      return
    echo "off:  removed " & removed.get.recordType & " " & removed.get.name
    return

  if opts.origin.len == 0:
    raise newException(CloudflareError, "--origin is required")

  let record = apply(c, ProxySpec(vhost: v, origin: opts.origin, proxied: true))
  echo "proxy: " & record.recordType & "  " & record.name & "  -> " &
       record.content & "  proxied=" & $record.proxied

proc main*() =
  let args = commandLineParams()
  if args.len == 0:
    usage()
    return

  let command = args[0]
  let opts = parseOptions(args[1 .. ^1])

  try:
    let c = credentialsFromEnv()
    case command
    of "dns-list": cmdDnsList(c, opts)
    of "dns-set": cmdDnsSet(c, opts)
    of "reverse-proxy": cmdReverseProxy(c, opts)
    else:
      usage()
      quit(1)
  except CloudflareError as e:
    stderr.writeLine("error: " & e.msg)
    quit(1)
  except CatchableError as e:
    stderr.writeLine("error: " & e.msg)
    quit(1)

when isMainModule:
  main()
