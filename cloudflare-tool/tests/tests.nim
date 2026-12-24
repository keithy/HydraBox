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

import ../src/cmdopts
import ../src/environment

suite "the domain":
  test "no domain means the default namespace":
    delEnv("DOMAIN")
    putEnv("DEFAULT__CLOUDFLARE__API_KEY", "the-default")
    defer: delEnv("DEFAULT__CLOUDFLARE__API_KEY")

    check envOption("CLOUDFLARE__API_KEY") == "the-default"

  test "the domain's namespace wins":
    putEnv("DOMAIN", "ANGELIC")
    putEnv("ANGELIC__CLOUDFLARE__API_KEY", "angelic")
    putEnv("DEFAULT__CLOUDFLARE__API_KEY", "the-default")
    defer:
      delEnv("DOMAIN")
      delEnv("ANGELIC__CLOUDFLARE__API_KEY")
      delEnv("DEFAULT__CLOUDFLARE__API_KEY")

    check envOption("CLOUDFLARE__API_KEY") == "angelic"

  test "the default namespace is the fallback":
    # A domain that has nothing of its own falls back to the default,
    # so a setting that is the same for every client lives in one
    # place.
    putEnv("DOMAIN", "ANGELIC")
    putEnv("DEFAULT__CLOUDFLARE__API_KEY", "the-default")
    defer:
      delEnv("DOMAIN")
      delEnv("DEFAULT__CLOUDFLARE__API_KEY")

    check envOption("CLOUDFLARE__API_KEY") == "the-default"

  test "a name that is not there is empty":
    putEnv("DOMAIN", "ANGELIC")
    defer: delEnv("DOMAIN")

    check envOption("NO_SUCH_SETTING") == ""

  test "the domain is uppercased":
    # The names are upper case in the environment, and a domain that
    # is not would not match them.
    putEnv("DOMAIN", "angelic")
    putEnv("ANGELIC__CLOUDFLARE__API_KEY", "angelic")
    defer:
      delEnv("DOMAIN")
      delEnv("ANGELIC__CLOUDFLARE__API_KEY")

    check envOption("CLOUDFLARE__API_KEY") == "angelic"

  test "the domain is read from the environment":
    putEnv("DOMAIN", "ANGELIC")
    defer: delEnv("DOMAIN")

    check domain() == "ANGELIC"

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
  test "a value is read from the environment":
    # The shim marshals the options into the environment, and the
    # binary reads them by name. So a variable in the environment is
    # the option.
    putEnv("DEFAULT__CLOUDFLARE__VHOST", "hydra.angelic.cloud")
    defer: delEnv("DEFAULT__CLOUDFLARE__VHOST")

    check envOr("CLOUDFLARE__VHOST", "") == "hydra.angelic.cloud"

  test "a value that is not there falls back":
    delEnv("DEFAULT__CLOUDFLARE__VHOST")
    check envOr("CLOUDFLARE__VHOST", "the fallback") == "the fallback"

  test "a boolean is read from the environment":
    putEnv("DEFAULT__CLOUDFLARE__PROXIED", "true")
    defer: delEnv("DEFAULT__CLOUDFLARE__PROXIED")

    check isTrue("CLOUDFLARE__PROXIED")

  test "a boolean that is not set is false":
    delEnv("DEFAULT__CLOUDFLARE__PROXIED")
    check not isTrue("CLOUDFLARE__PROXIED")

  test "a boolean is true whatever it is written as":
    for value in ["true", "TRUE", "1", "yes"]:
      putEnv("DEFAULT__CLOUDFLARE__PROXIED", value)
      check isTrue("CLOUDFLARE__PROXIED")
    defer: delEnv("DEFAULT__CLOUDFLARE__PROXIED")

  test "the framework's own flags are read from the environment":
    # CONFIRM is the framework's own variable, and it is exported, so
    # the binary sees it without the shim passing it on.
    #
    # It is not in the scheme: the framework's flags are its own
    # business, and it exports them as they are.
    putEnv("CONFIRM", "true")
    defer: delEnv("CONFIRM")

    check isFlag("CONFIRM")

  test "the framework's flags are not read from a namespace":
    # A flag named DEFAULT__CONFIRM is not the framework's flag, and
    # the scheme does not reach it.
    putEnv("DEFAULT__CONFIRM", "true")
    defer: delEnv("DEFAULT__CONFIRM")

    check not isFlag("CONFIRM")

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
