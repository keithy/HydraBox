## The command line.
##
## The binary the shell commands call. It does one thing per
## command, and nothing else: no metadata, no help, no listing. The
## framework's shims carry that.
##
##   cloudflare dns-list
##   cloudflare dns-set --name=… --content=…
##   cloudflare reverse-proxy --vhost=… --origin=…
##   cloudflare reverse-proxy --vhost=… --off
##
## The options come from the environment — the shim marshals them
## there, because the framework exports its shell variables. The
## arguments are read as well, so that the binary can be run
## directly.

import std/[json, os, options, strutils]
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
    confirm*: bool

proc envOr*(name: string, fallback: string): string =
  ## An environment variable, or a fallback if it is not set.
  let value = getEnv(name)
  if value.len > 0: value else: fallback

proc isTrue*(name: string): bool =
  ## Whether an environment variable is set to something true.
  ##
  ## The framework's flags are shell variables, and it runs with
  ## `set -o allexport`, so they are in the environment of everything
  ## it runs: CONFIRM, DRYRUN, VERBOSE and the rest.
  let value = getEnv(name).toLowerAscii()
  value == "true" or value == "1" or value == "yes"

proc parseOptions*(args: seq[string]): Options =
  ## The options.
  ##
  ## The command's own options are marshalled into the environment by
  ## the shim, and are read from there. The framework exports its
  ## shell variables, so a variable the shim declares is in the
  ## environment of the binary.
  ##
  ## The arguments are read as well, so that the binary can be run
  ## directly — which is how it is tested, and how it is run when
  ## someone reaches for it rather than through the framework.
  result = Options(
    vhost: envOr("CLOUDFLARE_VHOST", ""),
    origin: envOr("CLOUDFLARE_ORIGIN", ""),
    name: envOr("CLOUDFLARE_NAME", ""),
    recordType: envOr("CLOUDFLARE_TYPE", "A"),
    content: envOr("CLOUDFLARE_CONTENT", ""),
    zone: envOr("CLOUDFLARE_ZONE", ""),
    proxied: isTrue("CLOUDFLARE_PROXIED"),
    off: isTrue("CLOUDFLARE_OFF"),
    json: isTrue("CLOUDFLARE_JSON"),
    confirm: isTrue("CONFIRM")
  )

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
    of "--confirm": result.confirm = true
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
  if not opts.confirm:
    # The framework is dry-run unless --confirm is given, and the
    # wrapper passes it on. Without it nothing is written.
    raise newException(CloudflareError,
      "this would write to the zone — pass --confirm to do it")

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
    if not opts.confirm:
      raise newException(CloudflareError,
        "this would remove the record — pass --confirm to do it")
    let removed = remove(c, v)
    if removed.isNone:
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
