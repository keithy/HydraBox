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

proc envOr*(name: string, fallback: string): string =
  ## An environment variable, or a fallback if it is not set.
  let value = getEnv(name)
  if value.len > 0: value else: fallback

proc isTrue*(name: string): bool =
  ## Whether an environment variable is set to something true.
  let value = getEnv(name).toLowerAscii()
  value == "true" or value == "1" or value == "yes"
