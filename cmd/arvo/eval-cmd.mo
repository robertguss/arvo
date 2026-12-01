## `arvo eval` CLI runner for deterministic AI eval suites built with `Arvo.Testing.Eval`.
## Executes `.mo` eval files under `--suite` (default `tests/evals`) via `mo test --json`,
## aggregates pass/fail counts plus any `.arvo/evidence/eval-report.json`, and prints text or JSON.
module EvalCmd
expose EvalArgs(..),
EvalFileOutcome(..),
EvalSummary(..),
eval_usage,
parse_eval_args,
discover_eval_files,
summary_to_json,
evaluate_suite,
run_eval_cmd
use Arvo.Testing.Eval
use Command
use Config
use Dossier
use HostBridge
use Json

## Parsed CLI flags for `arvo eval`.
struct EvalArgs
  suite: Option(Text)
  json?: Bool
  help?: Bool
end

## Outcome of a single `.mo` eval file executed by `mo test --json`.
struct EvalFileOutcome
  path: Text
  passed: Int
  failed: Int
  errors: Int
  ok?: Bool
  detail: Text
end

## Aggregated summary across an eval suite run.
struct EvalSummary
  suite_path: Text
  files_checked: Int
  passed: Int
  failed: Int
  errors: Int
  ok?: Bool
  outcomes: List(EvalFileOutcome)
  report_present?: Bool
  report: Option(Json)
end

## Usage text for `arvo eval`.
fn eval_usage() : Text
  """
    usage: arvo eval [--app DIR] [--suite PATH] [--json]

    Runs deterministic Arvo.Testing.Eval suites (`mo test --json`) across a directory or file.

    Flags:
      --suite PATH   Directory or single .mo eval file (default: tests/evals)
      --json         Emit structured JSON summary
      -h, --help     Show this help
    """
end

fn trim_trailing_slashes(raw: Text) : Text
  var s = raw.trim
  while s.chars.size > 1 and s.ends_with?("/")
    s = Text.from_chars(s.chars.take(s.chars.size - 1))
  end
  if s.empty?: "tests/evals" else: s
end

fn need_flag_val(args: List(Text), idx: Int, flag: Text) : Result(Text, Text)
  v = args.get(idx + 1) or ""
  if v.empty? or v.starts_with?("-")
    Error("`#{flag}` requires a value. Run `arvo eval --help`.")
  else
    Ok(v)
  end
end

## Parses arguments after `arvo eval`.
fn parse_eval_args(rest: List(Text)) : Result(EvalArgs, Text)
  var suite = None
  var json? = false
  var i = 0
  while i < rest.size
    a = rest.get(i) or ""
    if a == "--help" or a == "-h"
      return Ok(EvalArgs(suite: suite, json?: json?, help?: true))
    else if a == "--json"
      json? = true
    else if a == "--suite"
      suite = Some(try need_flag_val(rest, i, "--suite"))
      i += 1
    else if not a.starts_with?("-") and suite is None
      suite = Some(a)
    else
      return Error("unknown argument '#{a}' for `arvo eval`. Run `arvo eval --help`.")
    end
    i += 1
  end
  Ok(EvalArgs(suite: suite, json?: json?, help?: false))
end

## Discovers `.mo` eval files from a single path or directory walk (sorted deterministically).
fn discover_eval_files(files: ReadFiles, raw_suite: Text) : List(Text)
  clean = trim_trailing_slashes(raw_suite)
  if clean.ends_with?(".mo")
    return if files.exists?(clean): [clean] else: []
  end
  case files.walk(clean)
    Error(_): []
    Ok(ents):
      ents.filter_map(fn(ent)
        if ent.kind is File and ent.name.ends_with?(".mo")
          Some("#{clean}/#{ent.name}")
        else
          None
        end
      end).sort
  end
end

fn resolve_suite_path(files: ReadFiles, explicit: Option(Text)) : Text
  if explicit is Some(p)
    return trim_trailing_slashes(p)
  end
  case Config.load(files)
    Ok(cfg):
      case cfg.eval_suite
        Some(es) if not es.trim.empty?: trim_trailing_slashes(es)
        Some(_) | None: "tests/evals"
      end
    Error(_): "tests/evals"
  end
end

fn load_eval_report(files: ReadFiles) : (Bool, Option(Json))
  case files.read_text(".arvo/evidence/eval-report.json")
    Error(_): (false, None)
    Ok(raw):
      case Json.parse(raw)
        Ok(j): (true, Some(j))
        Error(_): (true, None)
      end
  end
end

fn outcome_to_json(o: EvalFileOutcome) : Json
  Json.Object({
    "path": Json.String(o.path),
    "passed": Json.int(o.passed),
    "failed": Json.int(o.failed),
    "errors": Json.int(o.errors),
    "ok?": Json.Boolean(o.ok?),
    "detail": Json.String(o.detail)
  })
end

fn summary_to_json(s: EvalSummary) : Json
  var fields = {
    "suite_path": Json.String(s.suite_path),
    "files_checked": Json.int(s.files_checked),
    "passed": Json.int(s.passed),
    "failed": Json.int(s.failed),
    "errors": Json.int(s.errors),
    "ok?": Json.Boolean(s.ok?),
    "report_present?": Json.Boolean(s.report_present?),
    "outcomes": Json.Array(s.outcomes.map(outcome_to_json))
  }
  if s.report is Some(r)
    fields = fields.set("report", r)
  end
  Json.Object(fields)
end

fn resolve_exec_path(app_dir: Text, rel_path: Text) : Text
  var d = app_dir.trim
  while d.chars.size > 1 and d.ends_with?("/")
    d = Text.from_chars(d.chars.take(d.chars.size - 1))
  end
  if d.empty? or d == "." or rel_path.starts_with?("/")
    rel_path
  else
    "#{d}/#{rel_path}"
  end
end

fn collect_eval_report_for(
  app_dir: Text,
  rel_path: Text,
  rf: ReadFiles,
  cmd: Command,
  env: Env
) : Option(Eval.EvalReport)
  src = case rf.read_text(rel_path)
    Ok(t): t
    Error(_): return None
  end
  return None if not src.contains?("--arvo-eval-report")
  exec_path = resolve_exec_path(app_dir, rel_path)
  out = case HostBridge.mo_run(env, cmd, ["run", exec_path, "--arvo-eval-report"], 60.seconds)
    Ok(o) if o.ok?: o
    Ok(_) | Error(_): return None
  end
  case Eval.parse_report(out.stdout.trim)
    Ok(rep): Some(rep)
    Error(_): None
  end
end

fn merge_eval_reports(reports: List(Eval.EvalReport), suite_path: Text) : Eval.EvalReport
  first = reports.first or Eval.summarize_suite(suite_path, "", [])
  var total_usd = 0
  var max_lat = 0
  var total_n = 0
  var passed_n = 0
  var failed_n = 0
  var cases = []
  for r in reports
    total_usd += r.total_micro_usd
    total_n += r.total
    passed_n += r.passed
    failed_n += r.failed
    if r.max_latency_ms > max_lat
      max_lat = r.max_latency_ms
    end
    cases = cases.concat(r.cases)
  end
  var merged = Eval.summarize_suite(
    if first.suite.empty?: suite_path else: first.suite,
    first.build_sha,
    cases
  )
  if cases.empty?
    merged.total = total_n
    merged.passed = passed_n
    merged.failed = failed_n
    merged.pass_rate = if total_n <= 0: 0.0 else: passed_n.to_float / total_n.to_float
  end
  merged.total_micro_usd = total_usd
  merged.max_latency_ms = max_lat
  merged
end

## Runs `arvo eval` across discovered `.mo` eval files and prints text or JSON results.
fn evaluate_suite(app_dir: Text, args: EvalArgs, files: Files, cmd: Command, env: Env) : EvalSummary
  rf = files.read_only
  suite_path = resolve_suite_path(rf, args.suite)
  targets = discover_eval_files(rf, suite_path)
  if targets.empty?
    return EvalSummary(
      suite_path: suite_path,
      files_checked: 0,
      passed: 0,
      failed: 0,
      errors: 1,
      ok?: false,
      outcomes: [],
      report_present?: false,
      report: None
    )
  end

  var outcomes = []
  var reports = []
  var total_passed = 0
  var total_failed = 0
  var total_errors = 0
  var all_ok? = true

  for p in targets
    exec_path = resolve_exec_path(app_dir, p)
    case HostBridge.mo_run(env, cmd, ["test", "--json", exec_path], 120.seconds)
      Error(err):
        all_ok? = false
        total_errors += 1
        outcomes = outcomes.append(
          EvalFileOutcome(
            path: p,
            passed: 0,
            failed: 0,
            errors: 1,
            ok?: false,
            detail: "failed to execute `mo test`: #{err}"
          )
        )
      Ok(out):
        s = Dossier.parse_mo_test_json(out.stdout)
        fails = s.failed + s.stopped
        ok_one? = out.ok? and fails == 0 and s.errors == 0 and s.passed > 0
        if not ok_one?
          all_ok? = false
        else
          if collect_eval_report_for(app_dir, p, rf, cmd, env) is Some(rep)
            reports = reports.append(rep)
          end
        end
        total_passed += s.passed
        total_failed += fails
        total_errors += s.errors
        outcomes = outcomes.append(
          EvalFileOutcome(
            path: p,
            passed: s.passed,
            failed: fails,
            errors: s.errors,
            ok?: ok_one?,
            detail: "#{s.passed} passed, #{fails} failed, #{s.errors} error(s)"
          )
        )
    end
  end

  if not reports.empty?
    merged = merge_eval_reports(reports, suite_path)
    _wr = Eval.write_report(files, ".arvo/evidence/eval-report.json", merged)
  end

  (rep_present?, rep_json) = load_eval_report(rf)
  final_ok? = all_ok? and total_passed > 0
  EvalSummary(
    suite_path: suite_path,
    files_checked: targets.size,
    passed: total_passed,
    failed: total_failed,
    errors: total_errors,
    ok?: final_ok?,
    outcomes: outcomes,
    report_present?: rep_present?,
    report: rep_json
  )
end

fn build_history_entry(summary: EvalSummary, clock: Clock) : Eval.EvalHistoryEntry
  total = summary.passed + summary.failed
  rate = if total <= 0: 0.0 else: summary.passed.to_float / total.to_float
  (rep_suite, rep_sha, rep_usd, rep_lat) = case summary.report
    Some(r):
      (
        r.text_at("suite") or summary.suite_path,
        r.text_at("build_sha") or "",
        r.int_at("total_micro_usd") or 0,
        r.int_at("max_latency_ms") or 0
      )
    None: (summary.suite_path, "", 0, 0)
  end
  Eval.EvalHistoryEntry(
    timestamp: clock.now.to_text,
    build_sha: rep_sha,
    suite: rep_suite,
    passed: summary.passed,
    failed: summary.failed,
    pass_rate: rate,
    total_micro_usd: rep_usd,
    max_latency_ms: rep_lat
  )
end

## Runs `arvo eval` across discovered `.mo` eval files and prints text or JSON results.
fn run_eval_cmd(
  app_dir: Text,
  args: EvalArgs,
  files: Files,
  cmd: Command,
  clock: Clock,
  env: Env,
  console: Console
) : Int
  if args.help?
    console.print(eval_usage())
    return 0
  end

  summary = evaluate_suite(app_dir, args, files, cmd, env)
  if summary.files_checked == 0
    msg = "no .mo eval files found under #{summary.suite_path}"
    if args.json?
      console.print(summary_to_json(summary).to_text)
    else
      console.error("arvo eval: #{msg}")
    end
    return 1
  end

  _hist_res = Eval.append_history_jsonl(
    files,
    ".arvo/dossier/eval-history.jsonl",
    build_history_entry(summary, clock)
  )

  if args.json?
    console.print(summary_to_json(summary).to_text)
  else
    for o in summary.outcomes
      status = if o.ok?: "PASS" else: "FAIL"
      console.print("  [#{status}] #{o.path}: #{o.detail}")
    end
    console.print(
      "arvo eval (#{summary.suite_path}): #{summary.passed} passed, #{summary.failed} failed, #{summary.errors} error(s)"
    )
  end
  if summary.ok?: 0 else: 1
end

test "arvo eval discovers suites, executes mo test --json, and reports pass/fail accurately"
  assert parse_eval_args(["--help"]) == Ok(EvalArgs(suite: None, json?: false, help?: true))
  assert parse_eval_args(["--suite", "tests/evals", "--json"]) == Ok(
    EvalArgs(suite: Some("tests/evals"), json?: true, help?: false)
  )
  assert parse_eval_args(["--bogus"]) is Error(_)

  files = Files.in_memory({
    "tests/evals/rag-eval.mo": "test \"rag\"\n  assert true\nend\n",
    ".arvo/evidence/eval-report.json": "{\"suite\":\"rag\",\"passed\":2,\"failed\":0}"
  })
  t0 = Time.parse("2026-11-28T03:00:00Z") or stop "t0"
  pass_ndjson = "{\"record\":\"result\",\"outcome\":\"passed\"}\n{\"record\":\"result\",\"outcome\":\"passed\"}\n{\"record\":\"totals\",\"passed\":2,\"failed\":0,\"stopped\":0,\"errors\":0}\n"
  cmd_ok = Command.fake(
    Command.replies([
      (Command.spec("mo", ["test", "--json", "tests/evals/rag-eval.mo"]), Command.ok_output(pass_ndjson))
    ])
  )
  c_json = Console.fake()
  assert run_eval_cmd(
    ".",
    EvalArgs(suite: None, json?: true, help?: false),
    files,
    cmd_ok,
    Clock.fixed(t0),
    Env.of({}),
    c_json
  ) ==
    0
  printed = c_json.printed.first or ""
  assert printed.contains?("\"ok?\":true") and printed.contains?("\"passed\":2") and printed.contains?(
    "\"report_present?\":true"
  )

  fail_ndjson = "{\"record\":\"totals\",\"passed\":0,\"failed\":1,\"stopped\":0,\"errors\":0}\n"
  cmd_fail = Command.fake(
    Command.replies([
      (Command.spec("mo", ["test", "--json", "tests/evals/rag-eval.mo"]), Command.output(1, fail_ndjson, ""))
    ])
  )
  assert run_eval_cmd(
    ".",
    EvalArgs(suite: Some("tests/evals/rag-eval.mo"), json?: false, help?: false),
    files,
    cmd_fail,
    Clock.fixed(t0),
    Env.of({}),
    Console.fake()
  ) ==
    1

  assert run_eval_cmd(
    ".",
    EvalArgs(suite: Some("tests/missing"), json?: false, help?: false),
    files,
    cmd_ok,
    Clock.fixed(t0),
    Env.of({}),
    Console.fake()
  ) ==
    1

  cmd_app = Command.fake(
    Command.replies([
      (
        Command.spec("mo", ["test", "--json", "examples/ai/tests/evals/rag-eval.mo"]),
        Command.ok_output(pass_ndjson)
      )
    ])
  )
  assert evaluate_suite(
    "examples/ai/",
    EvalArgs(suite: Some("tests/evals/rag-eval.mo"), json?: true, help?: false),
    files,
    cmd_app,
    Env.of({})
  ).ok? ==
    true

  hist_txt = case files.read_text(".arvo/dossier/eval-history.jsonl")
    Ok(t): t
    Error(_): stop "expected eval-history.jsonl"
  end
  assert Eval.parse_history_jsonl(hist_txt).size == 2

  # Capturing --arvo-eval-report writes .arvo/evidence/eval-report.json and feeds cost/latency into ledger
  f_rep = Files.in_memory({
    "tests/evals/cost-eval.mo": "## --arvo-eval-report\nmodule CostEval\ntest \"cost\"\n  assert true\nend\n"
  })
  rep_out_json = "{\"suite\":\"cost-suite\",\"build_sha\":\"sha_r1\",\"total\":2,\"passed\":2,\"failed\":0,\"pass_rate\":1.0,\"total_micro_usd\":180,\"max_latency_ms\":420,\"cases\":[]}"
  cmd_rep = Command.fake(
    Command.replies([
      (Command.spec("mo", ["test", "--json", "tests/evals/cost-eval.mo"]), Command.ok_output(pass_ndjson)),
      (
        Command.spec("mo", ["run", "tests/evals/cost-eval.mo", "--arvo-eval-report"]),
        Command.ok_output(rep_out_json)
      )
    ])
  )
  assert run_eval_cmd(
    ".",
    EvalArgs(suite: None, json?: true, help?: false),
    f_rep,
    cmd_rep,
    Clock.fixed(t0),
    Env.of({}),
    Console.fake()
  ) ==
    0
  assert f_rep.exists?(".arvo/evidence/eval-report.json")
  assert f_rep.read_text(".arvo/dossier/eval-history.jsonl") is Ok(rep_hist_txt)
  rep_hist = Eval.parse_history_jsonl(rep_hist_txt)
  assert rep_hist.size == 1
  assert (rep_hist.first.map(fn(h) h.total_micro_usd end) or 0) == 180
  assert (rep_hist.first.map(fn(h) h.max_latency_ms end) or 0) == 420
end
