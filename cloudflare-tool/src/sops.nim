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

import std/[json, os, osproc, streams]

type
  ## How to encrypt a file: the age recipient it already carries.
  SopsTarget* = object
    recipient*: string

proc expandPath*(path: string): string =
  ## A path with the home directory expanded.
  ##
  ## A tilde is what a person writes and what a shell resolves. This
  ## is not a shell — the path arrives as an argument and nothing
  ## expands it — so "~" would be looked for in the working directory
  ## and not found.
  ##
  ## Only a leading "~" is expanded. A tilde in the middle of a path
  ## is a character, not a shorthand, and "~" on its own is the home
  ## directory.
  if path.len == 0:
    return path

  if path == "~":
    return getHomeDir()

  if path[0] == '~' and path.len > 1 and path[1] == '/':
    return getHomeDir() & path[1..^1]

  path

proc sopsRecipient*(path: string): string =
  ## The age recipient in an encrypted file.
  ##
  ## Fails when the file is not encrypted, because there is no
  ## recipient to read and no way to guess one.
  let parsed = parseJson(readFile(expandPath(path)))

  if not parsed.hasKey("sops"):
    raise newException(IOError,
      "not an encrypted file: " & path)

  let sops = parsed["sops"]
  if not sops.hasKey("age"):
    raise newException(IOError,
      "the file is not encrypted with age: " & path)

  result = sops["age"][0]["recipient"].getStr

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
    expandPath(path),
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

  # sops is left to find its own key. It knows where the key is —
  # from its own configuration, or from the environment the estate
  # sets — and saying otherwise here would only be a second place
  # that has to be right.
  let process = startProcess(sopsPath, args = args)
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
