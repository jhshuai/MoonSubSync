///|
let usage =
  #|moonsubsync inspect REFERENCE.srt TARGET.srt [--grouped] [--max-shift-ms N]
  #|moonsubsync align REFERENCE.srt TARGET.srt -o NEW.srt [--grouped] [--max-shift-ms N]

///|
priv suberror CliError {
  Message(String)
}

///|
impl Show for CliError with fn output(self, logger) {
  let Message(s) = self
  logger.write_string(s)
}

///|
async fn load(path : String) -> @sync.Document {
  let input = @fs.open(path, mode=ReadOnly) catch {
    e => raise Message("cannot open \{path}: \{e}")
  }
  defer input.close()
  if input.kind() != @fs.Regular {
    raise Message("\{path}: expected a regular SRT file")
  }
  let bytes = @buffer.Buffer()
  while input.read() is Some(block) {
    if bytes.length() + block.length() > 8388608 {
      raise Message("\{path}: exceeds 8 MiB; split into chapters")
    }
    bytes.write_bytesview(block)
  }
  let text = @utf8.decode(bytes.to_bytes(), ignore_bom=false) catch {
    _ => raise Message("\{path}: convert this file to valid UTF-8")
  }
  @sync.parse_srt(text) catch {
    e => raise Message("\{path}: \{e}")
  }
}

///|
async fn run(args : Array[String]) -> Int32 {
  if args == ["--help"] {
    @stdio.stdout.text.write(usage + "\n")
    return 0
  }
  let (cmd, window) = match args {
    [.. rest, "--max-shift-ms", value] => {
      let ms = @string.parse_int(value, radix=10) catch {
        _ => raise Message("expected a decimal --max-shift-ms value")
      }
      (rest.to_owned(), ms)
    }
    _ => (args, 300000)
  }
  let (cmd, grouped) = match cmd {
    [.. rest, "--grouped"] => (rest.to_owned(), true)
    _ => (cmd, false)
  }
  let (ref_file, target_file, out) = match cmd {
    ["inspect", r, t] => (r, t, None)
    ["align", r, t, "-o", output] => (r, t, Some(output))
    _ => raise Message(usage)
  }
  let reference = load(ref_file)
  let target = load(target_file)
  let plan = @sync.align_tracks(
    reference.track(),
    target.track(),
    max_shift_ms=window,
    grouped~,
  )
  let report = plan.report()
  @stdio.stdout.text.write(ToJson::to_json(report).stringify() + "\n")
  if !report.blockers.is_empty() {
    @stdio.stderr.text.write(
      "review required: " + report.blockers.join("; ") + "\n",
    )
    return 2
  }
  if out is Some(path) {
    let spans = @sync.apply_alignment(plan, target.track())
    let result = target.render(spans)
    @fs.write_binary(path, @utf8.encode(result), create_mode=CreateNew) catch {
      e =>
        raise Message("cannot write \{path}; choose a new writable path: \{e}")
    }
  }
  0
}

///|
async fn main {
  let code = run(@env.args()[1:].to_owned()) catch {
    e => {
      @stdio.stderr.text.write("moonsubsync: \{e}\n")
      1
    }
  }
  if code != 0 {
    @env.exit(code)
  }
}
