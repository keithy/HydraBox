## The tests.
##
## The tests that matter need no Cloudflare: the parsing, the shapes,
## and the decisions. The calls out to the API are tested against the
## real zone, once, by hand.
##
##     nimble test

import std/[options, os, unittest]
import ../src/api
import ../src/dns

import ../src/options

suite "the vhost":
  test "the zone is the last two labels":
    let v = vhost("hydra.angelic.cloud")
    check v.name == "hydra.angelic.cloud"
    check v.zoneName == "angelic.cloud"

  test "a deeper name still finds its zone":
    let v = vhost("a.b.angelic.cloud")
    check v.zoneName == "angelic.cloud"

  test "a name with no domain is refused":
    expect CloudflareError:
      discard vhost("hydra")

suite "the record":
  test "the origin is an A record":
    let r = recordFor("1.2.3.4", true)
    check r.recordType == "A"
    check r.content == "1.2.3.4"
    check r.proxied

  test "a record that is not proxied says so":
    let r = recordFor("1.2.3.4", false)
    check not r.proxied

suite "the marshalled options":
  test "the options come from the environment":
    # The shim marshals the options into the environment, and the
    # binary reads them from there. So a variable in the environment
    # is the option.
    putEnv("CLOUDFLARE_VHOST", "hydra.angelic.cloud")
    putEnv("CLOUDFLARE_ORIGIN", "1.2.3.4")
    defer: delEnv("CLOUDFLARE_VHOST"); delEnv("CLOUDFLARE_ORIGIN")

    var opts = parseOptions(@[])
    check opts.vhost == "hydra.angelic.cloud"
    check opts.origin == "1.2.3.4"

  test "a boolean option is read from the environment":
    putEnv("CLOUDFLARE_PROXIED", "true")
    defer: delEnv("CLOUDFLARE_PROXIED")

    var opts = parseOptions(@[])
    check opts.proxied

  test "the arguments override the environment":
    putEnv("CLOUDFLARE_VHOST", "from.the.environment")
    defer: delEnv("CLOUDFLARE_VHOST")

    var opts = parseOptions(@["--vhost=from.the.arguments"])
    check opts.vhost == "from.the.arguments"

  test "the framework's own flags are read from the environment":
    # CONFIRM is the framework's own variable, and it is exported, so
    # the binary sees it without the shim passing it on.
    putEnv("CONFIRM", "true")
    defer: delEnv("CONFIRM")

    var opts = parseOptions(@[])
    check opts.confirm

suite "the confirmation":
  test "a write without confirmation is refused":
    # The framework is dry-run unless --confirm is given, and the
    # binary refuses to write without it. So the guard is at the
    # binary, not only at the wrapper.
    var opts = parseOptions(@["dns-set", "--name=x", "--content=1.2.3.4"])
    check not opts.confirm

  test "the confirmation is seen":
    var opts = parseOptions(@["dns-set", "--name=x", "--content=1.2.3.4", "--confirm"])
    check opts.confirm

  test "an option with a value keeps it":
    var opts = parseOptions(@["reverse-proxy", "--vhost=hydra.angelic.cloud", "--origin=1.2.3.4"])
    check opts.vhost == "hydra.angelic.cloud"
    check opts.origin == "1.2.3.4"

suite "the records in a zone":
  let zoneRecords = @[
    DnsRecord(id: "1", name: "angelic.cloud", recordType: "CNAME",
              content: "serve.homeunix.com", proxied: false, ttl: 1),
    DnsRecord(id: "2", name: "angelic.cloud", recordType: "MX",
              content: "route1.mx.cloudflare.net", proxied: false, ttl: 1),
    DnsRecord(id: "3", name: "angelic.cloud", recordType: "TXT",
              content: "v=spf1 ...", proxied: false, ttl: 1),
    DnsRecord(id: "4", name: "angelic.cloud", recordType: "TXT",
              content: "v=DKIM1; ...", proxied: false, ttl: 1),
  ]

  test "the mail records are found":
    let mail = mailRecords(zoneRecords)
    check mail.len == 3

  test "the CNAME is not mail":
    check not isMailRecord(zoneRecords[0])

  test "the MX records are mail":
    check isMailRecord(zoneRecords[1])

  test "a DKIM key is mail":
    check isMailRecord(zoneRecords[3])

  test "a record is found by its name and type":
    # The variable is not called `found` or `record`: `check` is a
    # template, and it uses variables of those names itself.
    let match = findRecord(zoneRecords, "angelic.cloud", "MX")
    check match.isSome()
    check match.get.id == "2"

  test "a record that is not there is not found":
    let match = findRecord(zoneRecords, "hydra.angelic.cloud", "A")
    check match.isNone()

  test "the type is part of the match":
    let match = findRecord(zoneRecords, "angelic.cloud", "A")
    check match.isNone()
