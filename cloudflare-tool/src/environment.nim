## The environment reader.
##
## The estate's scheme for a variable's name is `OPTION__APP__FIELD`:
## the option is a namespace, the app is the tool, and the field is
## the setting's name.
##
##     CLOUDFLARE__API_KEY
##     TERRAFORM_DB__POSTGRES__CONN_STR
##
## The option says *whose* setting it is, and the vault's scheme comes
## from the Tactical Tools vault, where it is spelled out in
## `TTVault >> funcNormalizeOn:` and exercised in `TTVaultExamples`.
##
## ## The domain
##
## One estate serves several clients, and each of them has its own
## settings for the same tools. The domain says which client this is:
##
##     DOMAIN=ANGELIC
##
## and the reader looks for the setting in the domain's namespace
## first:
##
##     ANGELIC__CLOUDFLARE__API_KEY
##
## and then in the default namespace:
##
##     DEFAULT__CLOUDFLARE__API_KEY
##
## The default namespace is not the bare name. The vault's convention
## is that an unqualified key belongs to the `default` option, and
## spelled out is better than implied — a reader of the environment
## can see which namespace a value came from without knowing how the
## lookup works.
##
## So the fallback is a name like any other, and the whole of the
## convention is in one place: `envOption`.
##
## The domain is read from `DOMAIN`, and it is not required. Without
## it, the reader goes straight to the default namespace.

import std/[os, strutils]

const
  ## The variable that names the domain.
  DomainVariable* = "DOMAIN"

  ## The option that holds the settings of no particular domain.
  DefaultOption* = "DEFAULT"

proc domain*(): string =
  ## The domain this environment is for.
  ##
  ## It is empty when `DOMAIN` is not set, and then the default
  ## namespace is the only one that is consulted.
  let value = getEnv(DomainVariable)
  if value.len == 0: "" else: value.toUpperAscii()

proc envOption*(option: string, name: string): string =
  ## A setting, from the domain's namespace or from the default one.
  ##
  ## The name is the bare `APP__FIELD`, without the option. The
  ## reader adds the option, so the caller does not have to know
  ## which namespace the value came from.
  ##
  ##     envOption("ANGELIC", "CLOUDFLARE__API_KEY")
  ##
  ## returns the domain's value if there is one, and the default
  ## namespace's value otherwise. It returns the empty string when
  ## neither has it.
  let current = domain()

  if current.len > 0:
    let scoped = getEnv(current & "__" & name)
    if scoped.len > 0: return scoped

  getEnv(DefaultOption & "__" & name)

proc envOption*(name: string): string =
  ## A setting, from the domain's namespace or from the default one.
  ##
  ## The domain is taken from the environment, so the common case is
  ## one argument.
  envOption(domain(), name)
