///|
let usage =
  #|UTF-8 SRT or WebVTT. Output keeps the target or companion format. Positions start at 1.
  #|moonsubsync replacement REFERENCE TARGET CUE --joint [same options as inspect]
  #|moonsubsync --version
  #|moonsubsync partition REFERENCE TARGET
  #|moonsubsync repair REFERENCE TRUSTED CUE[,CUE...] [-o NEW]
  #|moonsubsync reverse REFERENCE GUIDE COMPANION [-o NEW] --joint [same options as transfer]
  #|moonsubsync accuracy EXPECTED ACTUAL [--tolerance-ms N]
  #|moonsubsync diagnose REFERENCE TARGET
  #|moonsubsync transfer REFERENCE GUIDE COMPANION [-o NEW] --joint [--regroup] [--curve | --adaptive] [--bridge [--max-gaps N]] [--pin T:R | --cut T:R]... [--max-shift-ms N]
  #|moonsubsync inspect REFERENCE TARGET [--grouped | --same-order-clock | --warp --pin T:R... | --joint [--regroup] [--curve | --adaptive] [--bridge [--max-gaps N]] [--pin T:R | --cut T:R]...] [--max-shift-ms N]
  #|moonsubsync align REFERENCE TARGET -o NEW [--grouped | --same-order-clock | --warp --pin T:R... | --joint [--regroup] [--curve | --adaptive] [--bridge [--max-gaps N]] [--pin T:R | --cut T:R]...] [--max-shift-ms N]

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
    raise Message("\{path}: expected a regular subtitle file")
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
  let vtt = text.has_prefix("WEBVTT") || text.has_prefix("\u{feff}WEBVTT")
  try {
    if vtt {
      @sync.parse_webvtt(text)
    } else {
      @sync.parse_srt(text)
    }
  } catch {
    e => raise Message("\{path}: \{e}")
  }
}

///|
priv enum Correction {
  Translate(@sync.Plan)
  Scale(@sync.ClockPlan)
  Warp(@sync.WarpPlan)
  Joint(@sync.JointPlan)
  Transfer(@sync.Document, @sync.TransferPlan)
}

///|
fn pin_number(s : StringView) -> Int32 raise CliError {
  for c in s {
    if c < '0' || c > '9' {
      raise Message(
        "use --pin or --cut TARGET:REFERENCE with positive decimal positions",
      )
    }
  }
  let n = @string.parse_int(s, radix=10) catch {
    _ => raise Message("invalid pin position")
  }
  if n <= 0 {
    raise Message("CLI pin positions start at 1")
  }
  n - 1
}

///|
fn read_pins(
  command : Array[String],
) -> (Array[String], Array[@sync.CuePin], Array[@sync.CuePin]) raise CliError {
  let pins = []
  let cuts = []
  let mut end = command.length()
  while end >= 2 && (command[end - 2] == "--pin" || command[end - 2] == "--cut") {
    guard command[end - 1].split_once(":") is Some((t, r)) else {
      raise Message(
        "use --pin or --cut TARGET:REFERENCE, for example --pin 3:12",
      )
    }
    let list = if command[end - 2] == "--cut" { cuts } else { pins }
    list.push(@sync.CuePin::{ target: pin_number(t), reference: pin_number(r), })
    end -= 2
  }
  (command[:end].to_owned(), pins, cuts)
}

///|
/// Own the staging file only after exclusive creation. Close and verify
/// its bytes before a same-directory, no-replace rename.
async fn publish(path : String, bytes : Bytes) -> Unit {
  let temp = path + ".moonsubsync.part"
  let file = @fs.open(temp, mode=WriteOnly, create_mode=CreateNew) catch {
    err =>
      raise Message(
        "cannot stage \{temp}; choose a fresh writable path: \{err}",
      )
  }
  try {
    {
      defer file.close()
      file.write(bytes)
    }
    if @fs.read_binary(temp) != bytes {
      raise Message("staged output differs from the rendered bytes")
    }
    @fs.rename(temp, path, replace=false)
  } catch {
    err => {
      @fs.remove(temp, allow_missing=true) catch {
        cleanup =>
          raise Message(
            "cannot publish \{path}: \{err}. Could not remove \{temp}: \{cleanup}",
          )
      }
      raise Message(
        "cannot publish \{path}; choose a new writable path: \{err}",
      )
    }
  }
}

///|
async fn export_result(result : String, out : String?) -> Unit {
  let bytes = @utf8.encode(result)
  if bytes.length() > 8388608 {
    raise Message("rendered UTF-8 exceeds 8 MiB; split the track before export")
  }
  if out is Some(path) {
    publish(path, bytes)
  }
}

///|
async fn run(args : Array[String]) -> Int32 {
  if args == ["--version"] {
    @stdio.stdout.text.write("moonsubsync 0.1.1\n")
    return 0
  }
  if args is ["partition", r, t] {
    let p = @sync.partition_clock(load(r).track(), load(t).track()) catch {
      @sync.ReviewRequired(msg) => {
        @stdio.stderr.text.write(msg + "\n")
        return 2
      }
      e => raise e
    }
    @stdio.stdout.text.write(ToJson::to_json(p).stringify() + "\n")
    return if p.tied { 2 } else { 0 }
  }
  if args is ["repair", r, t, list, .. rest] {
    let out = match rest {
      [] => None
      ["-o", path] => Some(path)
      _ => raise Message(usage)
    }
    let selected = []
    for token in list.split(",") {
      selected.push(
        pin_number(token) catch {
          _ =>
            raise Message(
              "repair expects positive comma-separated cue positions starting at 1",
            )
        },
      )
    }
    let doc = load(r)
    let old = doc.track()
    let (text, proposed) = doc.render_repair(load(t).track(), selected) catch {
      @sync.ReviewRequired(msg) => {
        @stdio.stderr.text.write(msg + "\n")
        return 2
      }
      e => raise e
    }
    let changes : Array[Json] = selected.map(i => {
      let row : Json = {
        "index": ToJson::to_json(i),
        "before": ToJson::to_json(old[i]),
        "after": ToJson::to_json(proposed[i]),
      }
      row
    })
    export_result(text, out)
    @stdio.stdout.text.write(ToJson::to_json(changes).stringify() + "\n")
    return 0
  }
  if args == ["--help"] {
    @stdio.stdout.text.write(usage + "\n")
    return 0
  }
  if args is ["accuracy", expected, actual, .. rest] {
    let tolerance_ms = match rest {
      [] => 75
      ["--tolerance-ms", n] =>
        @string.parse_int(n, radix=10) catch {
          _ => raise Message("expected integer tolerance in milliseconds")
        }
      _ => raise Message(usage)
    }
    let a = @sync.measure_accuracy(
      load(expected).track(),
      load(actual).track(),
      tolerance_ms~,
    )
    @stdio.stdout.text.write(ToJson::to_json(a).stringify() + "\n")
    return if a.outside == 0 { 0 } else { 2 }
  }
  if args is ["diagnose", r, t] {
    let result = @sync.diagnose_clock(load(r).track(), load(t).track())
    @stdio.stdout.text.write(ToJson::to_json(result).stringify() + "\n")
    if !result.suspects.is_empty() ||
      !result.changes.is_empty() ||
      !result.unresolved.is_empty() {
      @stdio.stderr.text.write(
        "review timing discrepancies or changes in local clock\n",
      )
      return 2
    }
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
  let (cmd, pins, cuts) = read_pins(cmd)
  let (cmd, warp) = match cmd {
    [.. rest, "--warp"] => (rest.to_owned(), true)
    _ => (cmd, false)
  }
  let (cmd, max_gaps) = match cmd {
    [.. rest, "--bridge", "--max-gaps", value] => {
      let count = @string.parse_int(value, radix=10) catch {
        _ => raise Message("expected a decimal --max-gaps value")
      }
      (rest.to_owned() + ["--bridge"], count)
    }
    _ => (cmd, 1)
  }
  let (cmd, bridge) = match cmd {
    [.. rest, "--bridge"] => (rest.to_owned(), true)
    _ => (cmd, false)
  }
  let (cmd, curve, adaptive) = match cmd {
    [.. rest, "--adaptive"] => (rest.to_owned(), false, true)
    [.. rest, "--curve"] => (rest.to_owned(), true, false)
    _ => (cmd, false, false)
  }
  let (cmd, regroup) = match cmd {
    [.. rest, "--regroup"] => (rest.to_owned(), true)
    _ => (cmd, false)
  }
  let (cmd, grouped, clock, joint) = match cmd {
    [.. rest, "--grouped"] => (rest.to_owned(), true, false, false)
    [.. rest, "--same-order-clock"] => (rest.to_owned(), false, true, false)
    [.. rest, "--joint"] => (rest.to_owned(), false, false, true)
    _ => (cmd, false, false, false)
  }
  if !joint && (regroup || curve || bridge || adaptive) {
    raise Message("use --joint before --regroup, --curve or --bridge")
  }
  if !joint && !cuts.is_empty() {
    raise Message("--cut requires --joint")
  }
  if warp && (joint || grouped || clock) {
    raise Message("use --warp on its own with --pin pairs")
  }
  if !joint && !warp && !pins.is_empty() {
    raise Message("--pin requires --joint or --warp")
  }
  let (cmd, probe) = match cmd {
    ["replacement", r, t, index] => {
      guard joint else { raise Message("replacement requires --joint") }
      (["inspect", r, t], Some(pin_number(index)))
    }
    _ => (cmd, None)
  }
  let reverse = cmd is ["reverse", ..]
  let (cmd, companion) = match cmd {
    ["transfer", r, t, c, .. rest] | ["reverse", r, t, c, .. rest] => {
      if !joint {
        raise Message("transfer requires --joint")
      }
      match rest {
        [] => (["inspect", r, t], Some(c))
        ["-o", output] => (["align", r, t, "-o", output], Some(c))
        _ => raise Message(usage)
      }
    }
    _ => (cmd, None)
  }
  let (ref_file, target_file, out) = match cmd {
    ["inspect", r, t] => (r, t, None)
    ["align", r, t, "-o", output] => (r, t, Some(output))
    _ => raise Message(usage)
  }
  let reference = load(ref_file)
  let target = load(target_file)
  let (json, blockers, correction) = if joint {
    let plan = @sync.align_joint(
      reference.track(),
      target.track(),
      max_shift_ms=window,
      bridge~,
      max_gaps~,
      regroup~,
      curve~,
      adaptive~,
      cuts~,
      pins~,
    )
    let report = plan.report()
    if probe is Some(i) {
      let alternative = plan.replacement(i) catch {
        @sync.ReviewRequired(msg) => {
          @stdio.stderr.text.write(msg + "\n")
          return 2
        }
        e => raise e
      }
      let analysis : Json = {
        "baseline": ToJson::to_json(report.confidence[i]),
        "replacement": match alternative {
          Some(a) => ToJson::to_json(a)
          None => Json::null()
        },
        "blockers": ToJson::to_json(report.blockers),
      }
      @stdio.stdout.text.write(analysis.stringify() + "\n")
      return if report.blockers.is_empty() { 0 } else { 2 }
    }
    if companion is Some(path) {
      let doc = load(path)
      let transfer = if reverse {
        plan.reverse_transfer(doc.track())
      } else {
        plan.transfer(doc.track())
      }
      let evidence = transfer.report()
      let result : Json = {
        "guide": ToJson::to_json(report),
        "transfer": ToJson::to_json(evidence),
      }
      (result, evidence.blockers, Transfer(doc, transfer))
    } else {
      (ToJson::to_json(report), report.blockers, Joint(plan))
    }
  } else if warp {
    let plan = @sync.fit_warp(
      reference.track(),
      target.track(),
      pins~,
      max_shift_ms=window,
    )
    let report = plan.report()
    (ToJson::to_json(report), report.blockers, Warp(plan))
  } else if clock {
    let plan = @sync.fit_clock(
      reference.track(),
      target.track(),
      max_shift_ms=window,
    )
    let report = plan.report()
    (ToJson::to_json(report), report.blockers, Scale(plan))
  } else {
    let plan = @sync.align_tracks(
      reference.track(),
      target.track(),
      max_shift_ms=window,
      grouped~,
    )
    let report = plan.report()
    (ToJson::to_json(report), report.blockers, Translate(plan))
  }
  if !blockers.is_empty() {
    @stdio.stdout.text.write(json.stringify() + "\n")
    @stdio.stderr.text.write("review required: " + blockers.join("; ") + "\n")
    return 2
  }
  let result = match correction {
    Translate(plan) =>
      target.render(@sync.apply_alignment(plan, target.track()))
    Warp(plan) => target.render_warp(plan)
    Scale(plan) => target.render_clock(plan)
    Transfer(doc, plan) => doc.render_transfer(plan)
    Joint(plan) => target.render_joint(plan)
  }
  export_result(result, out)
  @stdio.stdout.text.write(json.stringify() + "\n")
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
