# cloudflare_tool.nimble
#
# The name in the file is the tool's name — cloudflare-tool, as the
# estate spells it — but nimble will not accept a hyphen in a package
# name, so the package is named cloudflare_tool.
#
# Nimble compiles the module named after the package, so the package's
# own entry point is src/cloudflare_tool.nim, a shim over src/cli.nim.
# The `task build` below compiles cli.nim directly, because the shim
# loses cli.nim's `isMainModule` guard, and the two produce the same
# binary.

version       = "0.1.0"
author        = "HydraBox"
description   = "the Cloudflare API client, and the reverse proxy it makes"
license       = "MIT"

srcDir        = "src"
bin           = @["cloudflare_tool"]
binDir        = "bin"


requires "nim >= 2.0.0"

task build, "build the binary":
  exec "nim c -d:ssl -d:release --nimcache:build -o:bin/cloudflare_tool src/cli.nim"

task test, "run the tests":
  exec "nim c -r --hints:off --nimcache:buildtests -o:bin/cloudflare-test tests/tests.nim"

task clean, "remove the build output":
  rmDir "build"
  rmDir "buildtests"
  rmFile "bin/cloudflare_tool"
  rmFile "bin/cloudflare-test"
