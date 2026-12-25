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
binDir        = "bin"

# Nimble insists on a binary to build, and it derives the module name
# from the binary's name — so the names here are underscored, because
# a module name cannot carry a hyphen. The setup command links each
# binary beside its shim under the name the framework looks for,
# which is hyphenated.
bin           = @["dns_list", "dns_set", "reverse_proxy", "tunnel"]


requires "nim >= 2.0.0"

# One binary per command.
#
# The framework finds a command's binary by its name, beside its
# .cmd.conf shim, so each one is built under the name the framework
# looks for. The library beside them — the API client, the record
# operations, the option reading — is compiled into each.
task build, "build the binaries":
  exec "nim c -d:ssl -d:release --nimcache:build -o:bin/dns_list src/dns_list.nim"
  exec "nim c -d:ssl -d:release --nimcache:build -o:bin/dns_set src/dns_set.nim"
  exec "nim c -d:ssl -d:release --nimcache:build -o:bin/reverse_proxy src/reverse_proxy.nim"
  exec "nim c -d:ssl -d:release --nimcache:build -o:bin/tunnel src/tunnel_cmd.nim"

task test, "run the tests":
  exec "nim c -r --hints:off --nimcache:buildtests -o:bin/cloudflare-test tests/tests.nim"

task clean, "remove the build output":
  rmDir "build"
  rmDir "buildtests"
  rmFile "bin/dns_list"
  rmFile "bin/dns_set"
  rmFile "bin/reverse_proxy"
  rmFile "bin/tunnel"
  rmFile "bin/cloudflare-test"
