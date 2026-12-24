## The command line.
##
## The binary the shell wrappers call. It does the work; the wrappers
## parse the framework's flags and format the framework's output.
##
##   cloudflare metadata <command>       the command's description, as
##                                       shell assignments
##   cloudflare dns-list
##   cloudflare dns-set --name=… --content=…
##   cloudflare reverse-proxy --vhost=… --origin=…
##   cloudflare reverse-proxy --vhost=… --off
##
## The metadata is a set of shell assignments, because that is what
## the framework reads. The framework sources the wrapper, and the
## wrapper evaluates what this prints — so the description and the
## usage live here, next to the code that implements them, and cannot
## drift away from it.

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

  ## What a command says about itself.
  CommandInfo* = object
    name*: string
    description*: string
    usage*: string

proc envOr*(name: string, fallback: string): string =
  ## An environment variable, or a fallback if it is not set.
  let value = getEnv(name)
  if value.len > 0: value else: fallback

proc isTrue*(name: string): bool =
  ## Whether an environment variable is set to something true.
  ##
  ## The framework's flags are shell variables, and it runs with
  ## `set -o allexport`, so they are in the environment: CONFIRM,
  ## DRYRUN, VERBOSE and the rest.
  let value = getEnv(name).toLowerAscii()
  value == "true" or value == "1" or value == "yes"

proc parseOptions*(args: seq[string]): Options =
  ## The options.
  ##
  ## The command's own options come from the arguments, and the
  ## framework's flags come from the environment — the framework
  ## declares them as shell variables and exports them, so the binary
  ## reads them without the shim having to pass them on.
  result = Options(
    vhost: "",
    origin: "",
    name: "",
    recordType: "A",
    content: "",
    proxied: false,
    off: false,
    json: false,
    zone: "",
    confirm: isTrue("CONFIRM")
  )

  # The value of an option is everything after the "=".
  #
  # Nim's `case` matches the whole string, so "--vhost=" alone would
  # only match an option with no value. The prefix is stripped here
  # instead, and the case matches the flag on its own.
  # The command's own options are marshalled into the environment by
  # the shim, and are read from there. The framework exports its shell
  # variables, so a variable the shim declares is in the environment
  # of the binary.
  #
  # The arguments are read as well, so that the binary can be run
  # directly — which is how it is tested, and how it is run when
  # someone reaches for it rather than through the framework.
  result.vhost = envOr("CLOUDFLARE_VHOST", "")
  result.origin = envOr("CLOUDFLARE_ORIGIN", "")
  result.name = envOr("CLOUDFLARE_NAME", "")
  result.recordType = envOr("CLOUDFLARE_TYPE", "A")
  result.content = envOr("CLOUDFLARE_CONTENT", "")
  result.zone = envOr("CLOUDFLARE_ZONE", "")
  result.proxied = isTrue("CLOUDFLARE_PROXIED")
  result.off = isTrue("CLOUDFLARE_OFF")
  result.json = isTrue("CLOUDFLARE_JSON")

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

proc commands*(): seq[CommandInfo] =
  ## Every command, and what it says about itself.
  ##
  ## The description is here, next to the code that implements the
  ## command, so it cannot drift away from it.
  result = @[
    CommandInfo(
      name: "dns-list",
      description: "list the DNS records in the zone",
      usage: "--zone=<name>     ; list the records in this zone\n" &
            "--json            ; the records as JSON"
    ),
    CommandInfo(
      name: "dns-set",
      description: "set one DNS record",
      usage: "--name=<name> --content=<address>  ; set the record\n" &
            "--name=<name> --content=<address> --proxied  ; set it, through Cloudflare\n" &
            "--name=<name> --content=<address> --type=A   ; the record's type"
    ),
    CommandInfo(
      name: "reverse-proxy",
      description: "put a name in front of the box, through Cloudflare",
      usage: "--vhost=<name>            ; point the name at the box\n" &
            "--vhost=<name> --origin=<address>  ; point it at this address\n" &
            "--vhost=<name> --off      ; take the name away"
    ),
    CommandInfo(
      name: "setup",
      description: "build the cloudflare client",
      usage: "--clean      ; remove the build output"
    )
  ]

proc commandInfo*(name: string): Option[CommandInfo] =
  ## The command with this name, if there is one.
  for c in commands():
    if c.name == name:
      return some(c)
  none(CommandInfo)

proc shellQuote*(s: string): string =
  ## A string, quoted for the shell.
  ##
  ## Single quotes, with the single quotes inside escaped. The output
  ## is what the framework's shell will evaluate, so it has to be a
  ## shell word and nothing else.
  "'" & s.replace("'", "'\\''") & "'"

proc breadcrumbs*(): string =
  ## The framework's breadcrumbs, from the environment.
  ##
  ## The framework runs with `set -o allexport`, so its shell
  ## variables are in the environment of everything it runs. The
  ## breadcrumbs are one of them: the trail of command names the
  ## framework keeps as it descends the tree.
  ##
  ## This is how the binary can put the command's own path in its
  ## usage block — it is told where it is.
  getEnv("breadcrumbs")

proc usageBlock*(c: CommandInfo, crumbs: string): string =
  ## The command's usage block, with the breadcrumbs in it.
  ##
  ## The first line is the command on its own, and the rest are the
  ## options, each with the path in front of it.
  let lines = c.usage.splitLines()
  var usage = crumbs & "                    ; the command\n"
  for line in lines:
    if line.len > 0:
      usage.add(crumbs & " " & line & "\n")
  usage

proc metadata*(name: string) =
  ## The command's metadata, as shell assignments.
  ##
  ## The framework sources the command file, and the command file
  ## evaluates this. So the output is `s_description=…` and
  ## `s_usage=…`, and nothing else — the framework's shell reads it
  ## as variables.
  ##
  ## The usage block carries the framework's breadcrumbs, which come
  ## from the environment. So the binary knows where the command is,
  ## and the whole block is assembled here.
  let info = commandInfo(name)
  if info.isNone:
    raise newException(CloudflareError, "no such command: " & name)

  let crumbs = breadcrumbs()
  let usage = if crumbs.len > 0: usageBlock(info.get, crumbs) else: info.get.usage

  echo "s_description=" & shellQuote(info.get.description)
  echo "s_usage=" & shellQuote(usage)

  # And with the command's name in the variable's name, so that a
  # command file can pick it out of the suite's set.
  let suffix = info.get.name.replace("-", "_")
  echo "s_description_" & suffix & "=" & shellQuote(info.get.description)
  echo "s_usage_" & suffix & "=" & shellQuote(usage)

proc suiteMetadata*() =
  ## The suite's metadata, as shell assignments.
  ##
  ## The dispatcher is the only file the framework sources, so the
  ## suite's commands are described here, all in one go.
  ##
  ## Each command's description and usage is a variable with the
  ## command's name on it, and the framework's shell evaluates them
  ## all at once.
  let crumbs = breadcrumbs()

  for c in commands():
    # The variable's name has the command's name in it, with the
    # dashes turned into underscores, so that the shell can write it
    # without quoting.
    let name = c.name.replace("-", "_")
    # The usage block carries the breadcrumbs, so the command's own
    # path is in it. The breadcrumbs at this level are the suite's,
    # so the command's name is added to them.
    let path = if crumbs.len > 0: crumbs & " " & c.name else: c.name
    let usage = if crumbs.len > 0: usageBlock(c, path) else: c.usage

    echo "s_description_" & name & "=" & shellQuote(c.description)
    echo "s_usage_" & name & "=" & shellQuote(usage)

proc usage*() =
  echo """usage:
  cloudflare metadata <command>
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

  # The metadata is answered without the credential: it is asked for
  # by the framework's listing pass, which does not have one, and it
  # does not need one.
  if command == "metadata":
    if args.len < 2:
      # No command named: the whole suite.
      suiteMetadata()
      return
    metadata(args[1])
    return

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
