///|
let fields : Array[StringBuilder] = [StringBuilder(), StringBuilder()]

///|
let output : Ref[Bytes] = Ref(b"")

///|
let current : Ref[@sync.JointPlan?] = Ref(None)

///|
#export_name("reset")
pub fn reset() -> Unit {
  for i in 0..<2 {
    fields[i] = StringBuilder()
  }
  current.val = None
  output.val = b""
}

///|
#export_name("append")
pub fn append(field : Int32, cp : Int32) -> Unit {
  if cp.to_char() is Some(c) && field >= 0 && field < 2 {
    fields[field].write_char(c)
  }
}

///|
fn parse(text : String) -> @sync.Document raise @sync.SyncError {
  if text.has_prefix("WEBVTT") || text.has_prefix("\u{feff}WEBVTT") {
    @sync.parse_webvtt(text)
  } else {
    @sync.parse_srt(text)
  }
}

///|
fn analyze(
  mode : Int32,
  bridge : Bool,
  window : Int32,
) -> Json raise @sync.SyncError {
  let reference = parse(fields[0].to_string()).track()
  let text = fields[1].to_string()
  let doc = parse(text)
  let target = doc.track()
  let plan = @sync.align_joint(
    reference,
    target,
    max_shift_ms=window,
    regroup=mode > 0,
    adaptive=mode == 2,
    bridge~,
  )
  let report = plan.report()
  let (data, corrected) = if report.blockers.is_empty() {
    let data = doc.render_joint(plan)
    if @utf8.encode(data).length() > 8388608 {
      return { "error": "export exceeds 8 MiB" }
    }
    (data, plan.apply(target))
  } else {
    ("", [])
  }
  current.val = Some(plan)
  let rows = report.confidence.map(c => {
    let row : Json = {
      "basis": ToJson::to_json(c.basis),
      "level": ToJson::to_json(c.level),
      "link": nullable(c.link),
      "section": nullable(c.section),
    }
    row
  })
  {
    "reference": ToJson::to_json(reference),
    "target": ToJson::to_json(target),
    "corrected": ToJson::to_json(corrected),
    "rows": ToJson::to_json(rows),
    "blockers": ToJson::to_json(report.blockers),
    "data": ToJson::to_json(data),
  }
}

///|
#export_name("solve")
pub fn solve(mode : Int32, bridge : Int32, window : Int32) -> Unit {
  current.val = None
  let result = analyze(mode, bridge == 1, window) catch {
    e => { "error": ToJson::to_json(Show::to_string(e)) }
  }
  output.val = @utf8.encode(result.stringify())
}

///|
#export_name("probe")
pub fn probe(i : Int32) -> Unit {
  let result : Json = if current.val is Some(plan) {
    let value = plan.replacement(i) catch {
      e => {
        output.val = @utf8.encode(
          Json::object({ "error": ToJson::to_json(Show::to_string(e)) }).stringify(),
        )
        return
      }
    }
    { "alternative": nullable(value) }
  } else {
    { "error": "Run alignment first" }
  }
  output.val = @utf8.encode(result.stringify())
}

///|
#export_name("size")
pub fn size() -> Int32 {
  output.val.length()
}

///|
#export_name("read")
pub fn read(i : Int32) -> Int32 {
  if i >= 0 && i < size() {
    output.val[i].to_int()
  } else {
    -1
  }
}

///|
fn[A : ToJson] nullable(x : A?) -> Json {
  match x {
    Some(a) => ToJson::to_json(a)
    None => Json::null()
  }
}
