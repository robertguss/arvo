## Structured AI evaluation harness (`Arvo.Testing.Eval`): evaluates agent/LLM runs
## against golden prompt/tool assertions (`Contains`, JSON schema, tool calls, latency, micro-USD)
## and writes `.arvo/evidence/eval-report.json` for `arvo verify` and `arvo dossier`.
module Arvo.Testing.Eval
expose EvalAssertion(..),
EvalCase(..),
EvalObservation(..),
EvalCaseResult(..),
EvalReport(..),
EvalHistoryEntry(..),
EvalTrend(..),
evaluate_case,
summarize_suite,
report_to_json,
parse_report,
write_report,
entry_to_jsonl_line,
parse_history_jsonl,
append_history_jsonl,
compute_trend
use Arvo.Ai
use Json

## Single assertion evaluated against an `EvalObservation`.
enum EvalAssertion
  Contains(needle: Text)
  NotContains(needle: Text)
  JsonSchemaValid
  ExactJsonText(path: Text, expected: Text)
  ToolCalled(name: Text)
  MaxLatencyMs(limit: Int)
  MaxMicroUsd(limit: Int)
end

## One golden prompt test case with required assertions.
struct EvalCase
  id: Text
  name: Text
  prompt: Text
  assertions: List(EvalAssertion)
end

## Observed output, tool trace, latency, and cost produced for an `EvalCase`.
struct EvalObservation
  output: Text
  tools_called: List(Text)
  latency_ms: Int
  micro_usd: Int
end

## Outcome of running all assertions for one `EvalCase`.
struct EvalCaseResult
  id: Text
  name: Text
  passed?: Bool
  failures: List(Text)
  latency_ms: Int
  micro_usd: Int
end

## Complete JSON-serializable evaluation report stored in `.arvo/evidence/eval-report.json`.
struct EvalReport
  suite: Text
  build_sha: Text
  total: Int
  passed: Int
  failed: Int
  pass_rate: Float
  total_micro_usd: Int
  max_latency_ms: Int
  cases: List(EvalCaseResult)
end

fn check_assertion(a: EvalAssertion, obs: EvalObservation) : Option(Text)
  clean_out = Ai.strip_json_fences(obs.output)
  case a
    Contains(needle: n):
      if obs.output.contains?(n): None else: Some("missing '#{n}'")
    NotContains(needle: n):
      if obs.output.contains?(n): Some("forbidden text '#{n}' present") else: None
    JsonSchemaValid:
      case Json.parse(clean_out)
        Ok(_): None
        Error(e): Some("invalid JSON output: #{e}")
      end
    ExactJsonText(path: p, expected: exp):
      case Json.parse(clean_out)
        Error(e): Some("invalid JSON for path '#{p}': #{e}")
        Ok(doc):
          got = doc.text_at(p)
          if got == Some(exp): None else: Some("json path '#{p}' expected '#{exp}', got #{got or "null"}")
      end
    ToolCalled(name: tn):
      if obs.tools_called.contains?(tn): None else: Some("expected tool '#{tn}' was not called")
    MaxLatencyMs(limit: lim):
      if obs.latency_ms <= lim: None else: Some("latency #{obs.latency_ms}ms exceeded #{lim}ms")
    MaxMicroUsd(limit: lim):
      if obs.micro_usd <= lim: None else: Some("cost #{obs.micro_usd} micro-USD exceeded #{lim}")
  end
end

## Evaluates all assertions on `c` against `obs` and returns an `EvalCaseResult`.
fn evaluate_case(c: EvalCase, obs: EvalObservation) : EvalCaseResult
  failures = c.assertions.filter_map(fn(a) check_assertion(a, obs) end)
  EvalCaseResult(
    id: c.id,
    name: c.name,
    passed?: failures.empty?,
    failures: failures,
    latency_ms: obs.latency_ms,
    micro_usd: obs.micro_usd
  )
end

## Aggregates individual `EvalCaseResult` records into an `EvalReport`.
fn summarize_suite(suite: Text, build_sha: Text, results: List(EvalCaseResult)) : EvalReport
  total = results.size
  passed = results.filter(fn(r) r.passed? end).size
  failed = total - passed
  pass_rate = if total == 0: 0.0 else: passed.to_float / total.to_float
  var cost = 0
  var max_lat = 0
  for r in results
    cost += r.micro_usd
    if r.latency_ms > max_lat
      max_lat = r.latency_ms
    end
  end
  EvalReport(
    suite: suite,
    build_sha: build_sha,
    total: total,
    passed: passed,
    failed: failed,
    pass_rate: pass_rate,
    total_micro_usd: cost,
    max_latency_ms: max_lat,
    cases: results
  )
end

## Encodes `report` into `.arvo/evidence/eval-report.json` JSON format.
fn report_to_json(report: EvalReport) : Json
  cases_json = Json.Array(
    report.cases.map(fn(c)
      Json.Object({
        "id": Json.String(c.id),
        "name": Json.String(c.name),
        "passed": Json.Boolean(c.passed?),
        "failures": c.failures.to_json,
        "latency_ms": Json.int(c.latency_ms),
        "micro_usd": Json.int(c.micro_usd)
      })
    end)
  )
  Json.Object({
    "suite": Json.String(report.suite),
    "build_sha": Json.String(report.build_sha),
    "total": Json.int(report.total),
    "passed": Json.int(report.passed),
    "failed": Json.int(report.failed),
    "pass_rate": report.pass_rate.to_json,
    "total_micro_usd": Json.int(report.total_micro_usd),
    "max_latency_ms": Json.int(report.max_latency_ms),
    "cases": cases_json
  })
end

## Parses a serialized `eval-report.json` payload.
fn parse_report(raw: Text) : Result(EvalReport, Text)
  doc = try Json.parse(raw).map_error(fn(e) "invalid eval-report.json: #{e}" end)
  suite = doc.text_at("suite") or ""
  build_sha = doc.text_at("build_sha") or ""
  total = doc.int_at("total") or 0
  passed = doc.int_at("passed") or 0
  failed = doc.int_at("failed") or (total - passed)
  pass_rate = case doc.path("pass_rate")
    Some(pr):
      case Json.decode[Float](pr.to_text.bytes)
        Ok(f): f
        Error(_): if total == 0: 0.0 else: passed.to_float / total.to_float
      end
    None: if total == 0: 0.0 else: passed.to_float / total.to_float
  end
  total_micro_usd = doc.int_at("total_micro_usd") or 0
  max_latency_ms = doc.int_at("max_latency_ms") or 0
  var cases = []
  if doc.path("cases") is Some(Json.Array(arr))
    for item in arr
      cid = item.text_at("id") or ""
      cname = item.text_at("name") or ""
      cpass = case item.path("passed")
        Some(Json.Boolean(b)): b
        Some(_) | None: false
      end
      fails = case item.path("failures")
        Some(Json.Array(fs)): fs.filter_map(fn(x)
          case x
            Json.String(s): Some(s)
            Json.Null | Json.Boolean(_) | Json.Number(_) | Json.Array(_) | Json.Object(_): None
          end
        end)
        Some(_) | None: []
      end
      lat = item.int_at("latency_ms") or 0
      usd = item.int_at("micro_usd") or 0
      cases = cases.append(
        EvalCaseResult(
          id: cid,
          name: cname,
          passed?: cpass,
          failures: fails,
          latency_ms: lat,
          micro_usd: usd
        )
      )
    end
  end
  Ok(
    EvalReport(
      suite: suite,
      build_sha: build_sha,
      total: total,
      passed: passed,
      failed: failed,
      pass_rate: pass_rate,
      total_micro_usd: total_micro_usd,
      max_latency_ms: max_latency_ms,
      cases: cases
    )
  )
end

fn ensure_folder(files: Files, dir: Text) : Result(Unit, Text)
  return Ok(Unit) if files.read_only.exists?(dir)
  case files.make_folder(dir)
    Ok(_): Ok(Unit)
    Error(e):
      if files.read_only.exists?(dir): Ok(Unit) else: Error("failed creating '#{dir}': #{e}")
  end
end

## Writes `report` cleanly into `.arvo/evidence/eval-report.json`.
fn write_report(files: Files, path: Text, report: EvalReport) : Result(Unit, Text)
  try ensure_folder(files, ".arvo")
  try ensure_folder(files, ".arvo/evidence")
  files.write_text(path, "#{report_to_json(report).pretty}\n").map_error(
    fn(e) "failed writing eval report '#{path}': #{e}" end
  )
end

## Single historical eval run snapshot persisted to `.arvo/dossier/eval-history.jsonl`.
struct EvalHistoryEntry
  timestamp: Text
  build_sha: Text
  suite: Text
  passed: Int
  failed: Int
  pass_rate: Float
  total_micro_usd: Int
  max_latency_ms: Int
end

## Trend comparison computed between the latest historical entry and its immediate predecessor.
struct EvalTrend
  entries_count: Int
  latest_pass_rate: Float
  pass_rate_delta: Float
  latest_micro_usd: Int
  cost_delta_micro_usd: Int
  latest_max_latency_ms: Int
  regressed?: Bool
end

## Encodes one `EvalHistoryEntry` as a compact single-line JSONL record.
fn entry_to_jsonl_line(entry: EvalHistoryEntry) : Text
  Json.Object({
    "timestamp": Json.String(entry.timestamp),
    "build_sha": Json.String(entry.build_sha),
    "suite": Json.String(entry.suite),
    "passed": Json.int(entry.passed),
    "failed": Json.int(entry.failed),
    "pass_rate": entry.pass_rate.to_json,
    "total_micro_usd": Json.int(entry.total_micro_usd),
    "max_latency_ms": Json.int(entry.max_latency_ms)
  }).to_text
end

fn decode_history_line(line: Text) : Option(EvalHistoryEntry)
  trimmed = line.trim
  return None if trimmed.empty?
  doc = case Json.parse(trimmed)
    Ok(d): d
    Error(_): return None
  end
  passed = doc.int_at("passed") or 0
  failed = doc.int_at("failed") or 0
  total = passed + failed
  pass_rate = case doc.path("pass_rate")
    Some(pr):
      case Json.decode[Float](pr.to_text.bytes)
        Ok(f): f
        Error(_): if total == 0: 0.0 else: passed.to_float / total.to_float
      end
    None: if total == 0: 0.0 else: passed.to_float / total.to_float
  end
  Some(
    EvalHistoryEntry(
      timestamp: doc.text_at("timestamp") or "",
      build_sha: doc.text_at("build_sha") or "",
      suite: doc.text_at("suite") or "",
      passed: passed,
      failed: failed,
      pass_rate: pass_rate,
      total_micro_usd: doc.int_at("total_micro_usd") or 0,
      max_latency_ms: doc.int_at("max_latency_ms") or 0
    )
  )
end

## Parses valid `EvalHistoryEntry` rows from `.arvo/dossier/eval-history.jsonl`.
fn parse_history_jsonl(raw: Text) : List(EvalHistoryEntry)
  raw.lines.filter_map(decode_history_line)
end

## Appends `entry` cleanly to `path` (creating `.arvo` / `.arvo/dossier` directories if needed).
fn append_history_jsonl(files: Files, path: Text, entry: EvalHistoryEntry) : Result(Unit, Text)
  try ensure_folder(files, ".arvo")
  if path.starts_with?(".arvo/dossier/")
    try ensure_folder(files, ".arvo/dossier")
  end
  existing = if files.read_only.exists?(path)
    try files.read_only.read_text(path).map_error(
      fn(e) "failed reading eval history '#{path}': #{e}" end
    )
  else
    ""
  end
  line = entry_to_jsonl_line(entry)
  next_text = if existing.empty?
    "#{line}\n"
  else if existing.ends_with?("\n")
    "#{existing}#{line}\n"
  else
    "#{existing}\n#{line}\n"
  end
  files.write_text(path, next_text).map_error(
    fn(e) "failed writing eval history '#{path}': #{e}" end
  )
end

## Computes latest values and pass-rate / micro-USD deltas across historical entries.
fn compute_trend(entries: List(EvalHistoryEntry)) : EvalTrend
  if entries.empty?
    return EvalTrend(
      entries_count: 0,
      latest_pass_rate: 0.0,
      pass_rate_delta: 0.0,
      latest_micro_usd: 0,
      cost_delta_micro_usd: 0,
      latest_max_latency_ms: 0,
      regressed?: false
    )
  end
  latest = entries.last or
    EvalHistoryEntry(
      timestamp: "",
      build_sha: "",
      suite: "",
      passed: 0,
      failed: 0,
      pass_rate: 0.0,
      total_micro_usd: 0,
      max_latency_ms: 0
    )
  if entries.size == 1
    return EvalTrend(
      entries_count: 1,
      latest_pass_rate: latest.pass_rate,
      pass_rate_delta: 0.0,
      latest_micro_usd: latest.total_micro_usd,
      cost_delta_micro_usd: 0,
      latest_max_latency_ms: latest.max_latency_ms,
      regressed?: false
    )
  end
  prev = entries.get(entries.size - 2) or latest
  pr_delta = latest.pass_rate - prev.pass_rate
  usd_delta = latest.total_micro_usd - prev.total_micro_usd
  EvalTrend(
    entries_count: entries.size,
    latest_pass_rate: latest.pass_rate,
    pass_rate_delta: pr_delta,
    latest_micro_usd: latest.total_micro_usd,
    cost_delta_micro_usd: usd_delta,
    latest_max_latency_ms: latest.max_latency_ms,
    regressed?: pr_delta < 0.0
  )
end

test "Arvo.Testing.Eval asserts text, JSON schema, tool traces, budgets, and round-trips JSON report"
  c1 = EvalCase(
    id: "e1",
    name: "pay bill",
    prompt: "Pay electric bill",
    assertions: [
      Contains(needle: "paid"),
      NotContains(needle: "error"),
      ExactJsonText(path: "status", expected: "paid"),
      ToolCalled(name: "bills.pay"),
      MaxLatencyMs(limit: 500),
      MaxMicroUsd(limit: 100)
    ]
  )
  obs1 = EvalObservation(
    output: "{\"status\":\"paid\"}",
    tools_called: ["bills.pay"],
    latency_ms: 120,
    micro_usd: 40
  )
  r1 = evaluate_case(c1, obs1)
  assert r1.passed? and r1.failures.empty?

  obs_bad = EvalObservation(
    output: "error boom",
    tools_called: [],
    latency_ms: 900,
    micro_usd: 250
  )
  r2 = evaluate_case(c1, obs_bad)
  assert not r2.passed? and r2.failures.size == 6

  rep = summarize_suite("smoke", "sha123", [r1, r2])
  assert rep.total == 2 and rep.passed == 1 and rep.failed == 1
  assert rep.pass_rate == 0.5 and rep.total_micro_usd == 290 and rep.max_latency_ms == 900

  files = Files.in_memory({})
  assert write_report(files, ".arvo/evidence/eval-report.json", rep) == Ok(Unit)
  raw = case files.read_text(".arvo/evidence/eval-report.json")
    Ok(t): t
    Error(_): stop "missing report"
  end
  assert parse_report(raw) is Ok(parsed)
  assert parsed.total == 2 and parsed.passed == 1 and parsed.cases.size == 2

  hist_path = ".arvo/dossier/eval-history.jsonl"
  h1 = EvalHistoryEntry(
    timestamp: "2026-11-28T10:00:00Z",
    build_sha: "sha111",
    suite: "smoke",
    passed: 2,
    failed: 0,
    pass_rate: 1.0,
    total_micro_usd: 40,
    max_latency_ms: 120
  )
  h2 = EvalHistoryEntry(
    timestamp: "2026-11-28T11:00:00Z",
    build_sha: "sha222",
    suite: "smoke",
    passed: 1,
    failed: 1,
    pass_rate: 0.5,
    total_micro_usd: 90,
    max_latency_ms: 300
  )
  assert append_history_jsonl(files, hist_path, h1) == Ok(Unit)
  assert append_history_jsonl(files, hist_path, h2) == Ok(Unit)
  hist_raw = case files.read_text(hist_path)
    Ok(t): t
    Error(_): stop "missing eval history"
  end
  entries = parse_history_jsonl(hist_raw)
  assert entries.size == 2
  tr = compute_trend(entries)
  assert tr.entries_count == 2 and tr.regressed? and tr.cost_delta_micro_usd == 50
end
