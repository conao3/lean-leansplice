import Leansplice

private def version : String := "0.2.0"

private def applyUsage : String :=
  "Usage: leansplice apply [--check] [--] PATCH FILE\n" ++
  "\n" ++
  "Print FILE with PATCH applied at its exact coordinates.\n" ++
  "\n" ++
  "  --check     check the patch and print nothing\n" ++
  "  -h, --help  print this help\n"

private def diffUsage : String :=
  "Usage: leansplice diff [-U N] [--label LABEL [--label LABEL]] [--] OLD NEW\n" ++
  "\n" ++
  "Print a unified diff that turns OLD into NEW.\n" ++
  "\n" ++
  "  -U N, -UN, --unified N, --unified=N\n" ++
  "                 print N context lines (default 3)\n" ++
  "  --label LABEL, --label=LABEL\n" ++
  "                 name OLD, or NEW when repeated, in the file headers\n" ++
  "                 (defaults a/file and b/file); /dev/null marks a missing file\n" ++
  "  -h, --help     print this help\n"

private def usage : String :=
  "Usage: leansplice apply [--check] [--] PATCH FILE\n" ++
  "       leansplice diff [-U N] [--label LABEL [--label LABEL]] [--] OLD NEW\n" ++
  "       leansplice [apply | diff] --help | -h\n" ++
  "       leansplice --version | -V\n" ++
  "Use - to read one input from stdin. Use ./- for a file named -.\n"

private structure DiffOptions where
  context : Nat := 3
  labels : Array String := #[]

private inductive Command where
  | print (text : String)
  | apply (checkOnly : Bool) (patch source : String)
  | diff (options : DiffOptions) (source target : String)

private def readOperands : List String → Except String (String × String)
  | ["--", first, second] => validate first second
  | args => do
    if args.any (fun path => path != "-" && path != "--" && path.startsWith "-") then
      throw "unexpected option; put -- before filenames beginning with -"
    let [first, second] := args | throw "expected exactly two inputs"
    if first == "--" || second == "--" then throw "expected exactly two inputs"
    validate first second
where
  validate (first second : String) : Except String (String × String) := do
    if first == "-" && second == "-" then
      throw "at most one input can be read from stdin"
    return (first, second)

private def parseContext (option value : String) : Except String Nat := do
  if !value.isEmpty && value.toList.all (fun c => '0' ≤ c && c ≤ '9') then
    if let some count := value.toNat? then return count
  throw s!"{option} expects a nonnegative integer"

private def parseApply (checkOnly : Bool) : List String → Except String Command
  | "--help" :: _ | "-h" :: _ => return .print applyUsage
  | "--check" :: rest => parseApply true rest
  | operands => do
    let (patch, source) ← readOperands operands
    return .apply checkOnly patch source

private def addLabel (options : DiffOptions) (label : String) : Except String DiffOptions := do
  if options.labels.size == 2 then throw "--label can be given at most twice"
  return { options with labels := options.labels.push label }

private def parseDiff (options : DiffOptions) : List String → Except String Command
  | "--help" :: _ | "-h" :: _ => return .print diffUsage
  | ["-U"] => throw "-U expects a nonnegative integer"
  | ["--unified"] => throw "--unified expects a nonnegative integer"
  | ["--label"] => throw "--label expects a label"
  | "-U" :: value :: rest => do
    parseDiff { options with context := ← parseContext "-U" value } rest
  | "--unified" :: value :: rest => do
    parseDiff { options with context := ← parseContext "--unified" value } rest
  | "--label" :: label :: rest => do
    parseDiff (← addLabel options label) rest
  | arg :: rest => do
    if arg.startsWith "-U" then
      parseDiff { options with context := ← parseContext "-U" (arg.drop 2).toString } rest
    else if arg.startsWith "--unified=" then
      parseDiff { options with context := ← parseContext "--unified" (arg.drop 10).toString } rest
    else if arg.startsWith "--label=" then
      parseDiff (← addLabel options (arg.drop 8).toString) rest
    else
      operands (arg :: rest)
  | [] => operands []
where
  operands (args : List String) : Except String Command := do
    let (source, target) ← readOperands args
    return .diff options source target

private def parseArgs : List String → Except String Command
  | ["--help"] | ["-h"] => return .print usage
  | ["--version"] | ["-V"] => return .print s!"leansplice {version}\n"
  | "apply" :: args => parseApply false args
  | "diff" :: args => parseDiff {} args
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
    | .ok (.print text) =>
      writeOutput text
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
    | .ok (.diff options oldPath newPath) =>
      let source ← readInput oldPath
      let target ← readInput newPath
      let oldFile := options.labels[0]?.getD "a/file"
      let newFile := options.labels[1]?.getD "b/file"
      match Leansplice.diff? source target oldFile newFile options.context with
      | .ok patch =>
        writeOutput (Leansplice.render patch)
        return 0
      | .error error => reportError error
  catch error =>
    IO.eprintln s!"leansplice: {error}"
    return 1
