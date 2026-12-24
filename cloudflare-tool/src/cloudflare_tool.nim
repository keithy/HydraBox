## The package's entry point.
##
## Nimble compiles the module named after the package, so this is what
## `nimble build` compiles. It is a shim over cli.nim, which holds the
## real work.
##
## The `task build` in the nimble compiles cli.nim directly, because
## this shim loses cli.nim's `isMainModule` guard, and the two produce
## the same binary.

import ./cli

cli.main()
