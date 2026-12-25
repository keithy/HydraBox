## sops — putting a value into an encrypted file.
##
## The secret a tunnel needs is generated once and kept. Where it is
## kept matters: a plain file is read by everything that can read the
## directory, and a terminal's scrollback is lost.
##
## So the secret goes into an encrypted file, and the encryption is
## the estate's own — age, with the recipient already in the file.
##
## sops is called as a subprocess, and the value goes in on stdin.
## That keeps it out of the process list, where anything on the
## machine could read it.

import std/[json, os, osproc, streams, strtabs]

type
  ## How to encrypt a file: the age recipient, and the private key.
  SopsTarget* = object
    recipient*: string
    keyFile*: string

proc sopsRecipient*(path: string): string =
  ## The age recipient in an encrypted file.
  ##
  ## Fails when the file is not encrypted, because there is no
  ## recipient to read and no way to guess one.
  let parsed = parseJson(readFile(path))

  if not parsed.hasKey("sops"):
    raise newException(IOError,
      "not an encrypted file: " & path)

  let sops = parsed["sops"]
  if not sops.hasKey("age"):
    raise newException(IOError,
      "the file is not encrypted with age: " & path)

  result = sops["age"][0]["recipient"].getStr

proc sopsKeyFile*(): string =
  ## The age private key to use.
  ##
  ## From the environment, which the estate's mise config sets. It is
  ## the environment and not a path of our own because the key is the
  ## estate's, and where it lives is the estate's business.
  let key = getEnv("SOPS_AGE_KEY_FILE")
  if key.len == 0:
    raise newException(IOError,
      "SOPS_AGE_KEY_FILE is not set — the age key is named by the " &
      "estate's mise config")
  result = key.expandFilename()

proc setEncryptedValue*(path: string, index: string, value: string,
                        target: SopsTarget) =
  ## Set one value in an encrypted file, and keep the file encrypted.
  ##
  ## The value is written to sops on stdin, and sops re-encrypts the
  ## whole file with the recipient already in it — so the MAC is
  ## recomputed and the file stays valid.
  ##
  ## The index is sops's own path syntax: `["A"]["B"]` for a nested
  ## key, or a plain `["A"]` for one at the top.
  # No --age: sops set works on a file that is already encrypted, and
  # it uses the recipient that is in it. The one it has is the right
  # one, because it is the file's own.
  let args = [
    "set",
    "--value-stdin",
    path,
    index,
  ]

  # The full path, not the name: startProcess does not search the
  # PATH the way a shell does, and sops is a mise tool — it lives in
  # mise's directory, which is on the PATH but is not one of the
  # standard places an exec looks.
  let sopsPath = findExe("sops")
  if sopsPath.len == 0:
    raise newException(IOError,
      "sops not found on the PATH — it is a mise tool")

  let process = startProcess(sopsPath, args = args,
                              env = newStringTable({"SOPS_AGE_KEY_FILE": target.keyFile}))
  let stdin = process.inputStream
  # The value goes in as JSON, because sops parses what it is given.
  # A bare string is not valid JSON, and the quotes are what make it
  # one — so the value itself never needs escaping.
  # The value goes in as JSON, because sops parses what it is given.
  # A bare string is not valid JSON, and the quotes are what make it
  # one — so the value itself never needs escaping.
  stdin.write("\"" & escapeJsonUnquoted(value) & "\"")
  stdin.write("\n")
  stdin.close()
  let output = process.outputStream.readAll()
  let err = process.errorStream.readAll()
  let code = process.waitForExit()
  process.close()

  if code != 0:
    raise newException(IOError,
      "sops set failed: " & (if err.len > 0: err else: output))
