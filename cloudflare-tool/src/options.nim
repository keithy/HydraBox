## The options.
##
## The command's options are marshalled into the environment by the
## shim, and are read from there. The framework exports its shell
## variables — `set -o allexport` — so a variable the shim declares is
## in the environment of the binary.
##
## The framework's own flags — CONFIRM, DRYRUN, VERBOSE — are already
## exported by the framework, and are read from there too. That is the
## only way to see them: the framework consumes --confirm and removes
## it from the arguments, so a shim that parsed it from $@ would get
## nothing.
##
## The arguments are read as well, so that a binary can be run
## directly — which is how it is tested, and how it is run when
## someone reaches for it rather than through the framework.

import std/[os, strutils]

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
  let value = getEnv(name).toLowerAscii()
  value == "true" or value == "1" or value == "yes"

proc parseOptions*(args: seq[string]): Options =
  ## The options.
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
