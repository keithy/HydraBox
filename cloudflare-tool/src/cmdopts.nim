## Reading the options from the environment.
##
## The command's options are marshalled into the environment by its
## shim, and the binary reads them by name. There is no parsing here:
## the shim has already decided what the options are.
##
## The framework exports its shell variables — `set -o allexport` — so
## a variable the shim declares is in the environment of the binary.
##
## The framework's own flags — CONFIRM, DRYRUN, VERBOSE — are already
## exported by the framework, and are read the same way. That is the
## only way to see them: the framework consumes --confirm and removes
## it from the arguments, so a shim that parsed it from $@ would get
## nothing.

import std/[os, strutils]
import ./environment

proc envOr*(name: string, fallback: string): string =
  ## A setting, from the domain's namespace or the default one.
  ##
  ## The name is the bare `APP__FIELD`. See the environment reader for
  ## the scheme.
  let value = envOption(name)
  if value.len > 0: value else: fallback

proc isTrue*(name: string): bool =
  ## Whether a setting is true.
  let value = envOption(name).toLowerAscii()
  value == "true" or value == "1" or value == "yes"

proc isFlag*(name: string): bool =
  ## Whether the framework's own flag is set.
  ##
  ## The framework's flags are not in the scheme. They are the
  ## framework's own variables — CONFIRM, DRYRUN, VERBOSE — and it
  ## exports them as they are, because they are its business and not
  ## the tool's configuration.
  ##
  ## So they are read by their plain name, and the scheme is not
  ## applied to them.
  let value = getEnv(name).toLowerAscii()
  value == "true" or value == "1" or value == "yes"
