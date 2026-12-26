import Leansplice
import Lean.Data.Json

private def version : String := "0.2.0"

private def applyUsage : String :=
  "Usage: leansplice apply [--check] [--relocate N] [--multi] [--] PATCH FILE...\n" ++
  "\n" ++
  "Apply at exact coordinates by default.\n" ++
  "\n" ++
  "  --multi     print a JSON array, one source per section in order\n" ++
  "  --relocate N  allow a unique match within N lines\n" ++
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

private def mergeUsage : String :=
  "Usage: leansplice merge [--] BASE OURS THEIRS\n" ++
  "Print the merged text. Conflicts have markers and exit status 1.\n"

private def usage : String :=
  "Usage: leansplice apply [--check] [--relocate N] [--multi] [--] PATCH FILE...\n" ++
  "       leansplice diff [-U N] [--label LABEL [--label LABEL]] [--] OLD NEW\n" ++
  "       leansplice merge [--] BASE OURS THEIRS\n" ++
  "       leansplice [apply | diff | merge] --help | -h\n" ++
  "       leansplice --version | -V\n" ++
  "Use - to read one input from stdin. Use ./- for a file named -.\n"

private structure DiffOptions where
  context : Nat := 3
  labels : Array String := #[]

private structure ApplyOptions where
  checkOnly : Bool := false
  multi : Bool := false
  radius : Nat := 0

private inductive Command where
  | print (text : String)
  | apply (options : ApplyOptions) (patch : String) (sources : List String)
  | merge (base ours theirs : String)
  | diff (options : DiffOptions) (source target : String)

private def readPaths (args : List String) : Except String (List String) := do
  let paths ← match args with
    | "--" :: paths => pure paths
    | paths => do
      if paths.any (fun path => path != "-" && path.startsWith "-") then
        throw "unexpected option; put -- before filenames beginning with -"
      pure paths
  if paths.count "-" > 1 then throw "at most one input can be read from stdin"
  return paths

private def readOperands (args : List String) : Except String (String × String) := do
  let [first, second] ← readPaths args | throw "expected exactly two inputs"
  return (first, second)

private def parseContext (option value : String) : Except String Nat := do
  if !value.isEmpty && value.toList.all (fun c => '0' ≤ c && c ≤ '9') then
    if let some count := value.toNat? then return count
  throw s!"{option} expects a nonnegative integer"

private def parseApply (options : ApplyOptions) : List String → Except String Command
  | "--help" :: _ | "-h" :: _ => return .print applyUsage
  | "--check" :: rest => parseApply { options with checkOnly := true } rest
  | "--multi" :: rest => parseApply { options with multi := true } rest
  | ["--relocate"] => throw "--relocate expects a nonnegative integer"
  | "--relocate" :: value :: rest => do
    parseApply { options with radius := ← parseContext "--relocate" value } rest
  | operands => do
    if options.multi then
      let patch :: sources ← readPaths operands | throw "expected a patch"
      return .apply options patch sources
    let (patch, source) ← readOperands operands
    return .apply options patch [source]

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
  | "apply" :: args => parseApply {} args
  | "merge" :: "--help" :: _ | "merge" :: "-h" :: _ => return .print mergeUsage
  | "merge" :: args => do
    let [base, ours, theirs] ← readPaths args | throw "expected BASE OURS THEIRS"
    return .merge base ours theirs
  | "diff" :: args => parseDiff {} args
  | _ => throw "expected apply or diff or merge"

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
    | .ok (.merge base ours theirs) =>
      let result := Leansplice.merge (← readInput base) (← readInput ours) (← readInput theirs)
      writeOutput result.text
      return if result.conflicts == 0 then 0 else 1
    | .ok (.apply options patchPath paths) =>
      let raw ← readInput patchPath
      if options.multi then
        match Leansplice.parseMany raw with
        | .error error => reportError error
        | .ok patches =>
          let sources ← paths.toArray.mapM readInput
          match Leansplice.applyMany patches sources options.radius with
          | .error error => reportError error
          | .ok outputs =>
            unless options.checkOnly do writeOutput ((Lean.toJson outputs).compress ++ "\n")
            return 0
      else
        match Leansplice.parse raw with
        | .error error => reportError error
        | .ok patch =>
          let source ← readInput paths.head!
          if options.checkOnly && options.radius == 0 then
            match Leansplice.check patch source with
            | .ok () => return 0
            | .error error => reportError error
          else
            match Leansplice.applyRelocated patch source options.radius with
            | .ok output =>
              unless options.checkOnly do writeOutput output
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
