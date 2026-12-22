import Leansplice

private def usage : String :=
  "Usage: leansplice apply [--check] [--] PATCH FILE\n" ++
  "       leansplice diff [-U N] [--] OLD NEW\n" ++
  "       leansplice --help | -h\n" ++
  "Use - to read one input from stdin. Use ./- for a file named -.\n"

private inductive Command where
  | help
  | apply (checkOnly : Bool) (patch source : String)
  | diff (context : Nat) (source target : String)

private def readOperands : List String → Except String (String × String)
  | ["--", first, second] => validate first second
  | [first, second] => do
    if [first, second].any (fun path => path != "-" && path.startsWith "-") then
      throw "unexpected option; put -- before filenames beginning with -"
    validate first second
  | _ => throw "expected exactly two inputs"
where
  validate (first second : String) : Except String (String × String) := do
    if first == "-" && second == "-" then
      throw "at most one input can be read from stdin"
    return (first, second)

private def parseAsciiNat? (token : String) : Option Nat :=
  if !token.isEmpty && token.toList.all (fun c => '0' ≤ c && c ≤ '9') then
    token.toNat?
  else
    none

private def parseArgs : List String → Except String Command
  | ["--help"] | ["-h"] => pure .help
  | "apply" :: args => do
    let (checkOnly, operands) := match args with
      | "--check" :: rest => (true, rest)
      | _ => (false, args)
    let (patch, source) ← readOperands operands
    return .apply checkOnly patch source
  | "diff" :: args => do
    let (context, operands) ← match args with
      | "-U" :: value :: rest => do
        let some count := parseAsciiNat? value
          | throw "-U expects a nonnegative integer"
        pure (count, rest)
      | ["-U"] => throw "-U expects a nonnegative integer"
      | _ => pure (3, args)
    let (source, target) ← readOperands operands
    return .diff context source target
  | _ => throw "expected apply or diff"

private def readInput (path : String) : IO String := do
  if path == "-" then
    (← IO.getStdin).readToEnd
  else
    IO.FS.readFile path

private def writeOutput (text : String) : IO Unit := do
  let stdout ← IO.getStdout
  stdout.putStr text
  stdout.flush

private def reportError (error : Leansplice.Error) : IO UInt32 := do
  IO.eprintln s!"leansplice: {error}"
  return 1

def main (args : List String) : IO UInt32 := do
  try
    match parseArgs args with
    | .error message =>
      IO.eprintln s!"leansplice: {message}"
      (← IO.getStderr).putStr usage
      return 2
    | .ok .help =>
      writeOutput usage
      return 0
    | .ok (.apply checkOnly patchPath sourcePath) =>
      match Leansplice.parse (← readInput patchPath) with
      | .error error => reportError error
      | .ok patch =>
        let source ← readInput sourcePath
        if checkOnly then
          match Leansplice.check patch source with
          | .ok () => return 0
          | .error error => reportError error
        else
          match Leansplice.apply patch source with
          | .ok output =>
            writeOutput output
            return 0
          | .error error => reportError error
    | .ok (.diff context oldPath newPath) =>
      let source ← readInput oldPath
      let target ← readInput newPath
      writeOutput (Leansplice.render (Leansplice.diff source target (context := context)))
      return 0
  catch error =>
    IO.eprintln s!"leansplice: {error}"
    return 1
