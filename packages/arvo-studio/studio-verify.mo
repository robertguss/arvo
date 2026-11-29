## Workspace discovery, Founder Launch Readiness Card aggregation, mo check/fix/test, and MoBrowse preview runner.
module StudioVerify
expose list_workspace_files,
detect_entry_file,
detect_app_name,
read_readiness,
extract_error_codes,
resolve_mo_bin,
run_verify_tier,
run_mobrowse_preview,
check_and_test_entry,
check_and_test_full,
explain_errors,
load_guide_context,
inspect_workspace,
run_gen_action,
run_blueprint_scaffold,
run_deploy_action
use Command
use Http
use Json
use StudioCheckpoints
use StudioModels

fn skip_workspace_dir?(name: Text, rel: Text) : Bool
  low = name.ascii_lowercase
  rel_low = rel.ascii_lowercase
  name.starts_with?(".") or
    low == "node_modules" or
    low == "target" or
    rel_low == "public/assets" or
    rel_low == "public/prerender" or
    rel_low == "frontend/dist" or
    rel_low == "frontend/dist-ssr"
end

fn scan_dir_files(rf: ReadFiles, dir: Text, limit: Int) : List(Text)
  var out = []
  case rf.entries(dir)
    Error(_): return out
    Ok(ents):
      for ent in ents
        break if out.size >= limit
        rel = if dir == ".": ent.name else: "#{dir}/#{ent.name}"
        if ent.kind is Folder
          if not skip_workspace_dir?(ent.name, rel)
            nested = scan_dir_files(rf, rel, limit - out.size)
            for item in nested
              out = out.append(item)
            end
          end
        else if ent.kind is File
          if StudioModels.is_safe_workspace_path?(rel)
            out = out.append(rel)
          end
        end
      end
  end
  out
end

## Returns sorted safe relative paths inside the target app workspace (capped at 200).
fn list_workspace_files(rf: ReadFiles) : List(Text)
  scan_dir_files(rf, ".", 200).sort
end

fn strip_toml_quotes(raw: Text) : Text
  t = raw.trim
  no_pre = t.drop_prefix("\"") or t
  (no_pre.drop_suffix("\"") or no_pre).trim
end

fn parse_toml_field(rf: ReadFiles, key: Text) : Option(Text)
  return None if not rf.exists?("arvo.toml")
  raw = case rf.read_text("arvo.toml")
    Ok(s): s
    Error(_): return None
  end
  for line in raw.split("\n")
    t = line.trim
    if t.starts_with?(key)
      rest = (t.drop_prefix(key) or "").trim
      if rest.starts_with?("=")
        rhs = (rest.drop_prefix("=") or "").trim
        v = strip_toml_quotes(rhs)
        return Some(v) if not v.empty?
      end
    end
  end
  None
end

## Resolves `[app] entry` from `arvo.toml`, falling back to `"main.mo"`.
fn detect_entry_file(rf: ReadFiles) : Text
  parse_toml_field(rf, "entry") or "main.mo"
end

## Resolves `[app] name` from `arvo.toml` or `env["ARVO_STUDIO_APP_NAME"]`.
fn detect_app_name(rf: ReadFiles, env: Env) : Text
  from_toml = parse_toml_field(rf, "name")
  case from_toml
    Some(n) if not n.empty?: n
    Some(_) | None:
      case env.get("ARVO_STUDIO_APP_NAME")
        Some(en) if not en.trim.empty?: en.trim
        Some(_) | None: "arvo-app"
      end
  end
end

fn json_bool_at(doc: Json, path: Text) : Bool
  doc.bool_at(path) or false
end

fn find_verify_event(events: List(Json), phase_name: Text) : Option(Json)
  var found = None
  for ev in events
    if ev.text_at("phase") == Some(phase_name)
      found = Some(ev)
    end
  end
  found
end

fn load_verify_events(rf: ReadFiles) : List(Json)
  vpath = ".arvo/dossier/verify.jsonl"
  return [] if not rf.exists?(vpath)
  raw = case rf.read_text(vpath)
    Ok(s): s
    Error(_): return []
  end
  var out = []
  for line in raw.split("\n")
    t = line.trim
    continue if t.empty?
    if Json.parse(t) is Ok(doc)
      out = out.append(doc)
    end
  end
  out
end

fn find_latest_e2e_doc(rf: ReadFiles) : Option(Json)
  return None if not rf.exists?(".arvo/evidence")
  ents = case rf.walk(".arvo/evidence")
    Ok(e): e
    Error(_): return None
  end
  var paths = []
  for ent in ents
    continue if not (ent.kind is File)
    if ent.name.ends_with?("/e2e-report.json") or ent.name == "e2e-report.json"
      paths = paths.append(".arvo/evidence/#{ent.name}")
    end
  end
  for p in paths.sort.reverse
    if rf.read_text(p) is Ok(raw)
      if Json.parse(raw) is Ok(doc)
        return Some(doc)
      end
    end
  end
  None
end

fn load_eval_report_doc(rf: ReadFiles) : Option(Json)
  return None if not rf.exists?(".arvo/eval-report.json")
  case rf.read_text(".arvo/eval-report.json")
    Ok(raw):
      case Json.parse(raw)
        Ok(doc): Some(doc)
        Error(_): None
      end
    Error(_): None
  end
end

fn tile_core_security(events: List(Json)) : StudioModels.ReadinessTile
  chk = find_verify_event(events, "mo_check")
  tst = find_verify_event(events, "mo_test")
  sec = find_verify_event(events, "security_matrix")
  var failed? = false
  for opt in [chk, tst, sec]
    if opt is Some(ev) and ev.text_at("status") == Some("fail")
      failed? = true
    end
  end
  if failed?
    StudioModels.ReadinessTile(
      id: "core_security",
      title: "Core Logic & Security",
      status: "attention",
      summary: "Compiler check, unit test, or route security audit reported a failure."
    )
  else if chk is Some(c) and c.text_at("status") == Some("pass") and tst is Some(t) and
    t.text_at("status") == Some("pass")
    passed_cnt = t.int_at("passed") or 0
    sec_note = if sec is Some(s) and s.text_at("status") == Some("pass"): " + SecurityMatrix" else: ""
    StudioModels.ReadinessTile(
      id: "core_security",
      title: "Core Logic & Security",
      status: "ready",
      summary: "Type-check passed cleanly and #{passed_cnt} test(s) passed#{sec_note}."
    )
  else
    StudioModels.ReadinessTile(
      id: "core_security",
      title: "Core Logic & Security",
      status: "not_run",
      summary: "Run Verify (Fast) to check app logic, tests, and security gates."
    )
  end
end

fn tile_contracts(events: List(Json)) : StudioModels.ReadinessTile
  case find_verify_event(events, "contracts")
    None:
      StudioModels.ReadinessTile(
        id: "contracts",
        title: "UI & Data Contracts",
        status: "not_run",
        summary: "Frontend/backend contract sync has not been checked yet."
      )
    Some(ev):
      st = ev.text_at("status") or ""
      if st == "pass"
        pgs = ev.int_at("pages_checked") or 0
        StudioModels.ReadinessTile(
          id: "contracts",
          title: "UI & Data Contracts",
          status: "ready",
          summary: "UI props and API routes match cleanly (#{pgs} page schema(s) verified)."
        )
      else if st == "fail"
        StudioModels.ReadinessTile(
          id: "contracts",
          title: "UI & Data Contracts",
          status: "attention",
          summary: "Typed UI/API contract drift or TypeScript error detected."
        )
      else
        StudioModels.ReadinessTile(
          id: "contracts",
          title: "UI & Data Contracts",
          status: "not_run",
          summary: ev.text_at("detail") or "Contract check did not complete."
        )
      end
  end
end

fn array_len_at(doc: Json, key: Text) : Int
  case doc.path(key)
    Some(Json.Array(items)): items.size
    Some(_) | None: 0
  end
end

fn tile_visual_qa(rf: ReadFiles) : StudioModels.ReadinessTile
  case find_latest_e2e_doc(rf)
    None:
      StudioModels.ReadinessTile(
        id: "visual_qa",
        title: "Mobile, Desktop & Visual QA",
        status: "not_run",
        summary: "Run Verify (Feature) or Capture Preview for desktop/mobile visual QA."
      )
    Some(doc):
      axe = array_len_at(doc, "axe_violations")
      con = array_len_at(doc, "console_errors")
      pg = array_len_at(doc, "page_errors")
      h5 = array_len_at(doc, "http_5xx")
      vdiff = doc.int_at("visual_diff_pixels") or 0
      if axe > 0 or con > 0 or pg > 0 or h5 > 0 or vdiff > 0
        StudioModels.ReadinessTile(
          id: "visual_qa",
          title: "Mobile, Desktop & Visual QA",
          status: "attention",
          summary: "Browser QA flagged accessibility, console, 5xx, or visual diff issues."
        )
      else
        scen_cnt = array_len_at(doc, "scenarios_passed")
        vp_cnt = array_len_at(doc, "viewports")
        StudioModels.ReadinessTile(
          id: "visual_qa",
          title: "Mobile, Desktop & Visual QA",
          status: "ready",
          summary: "#{scen_cnt} user flow(s) passed with 0 errors across #{vp_cnt} viewport(s)."
        )
      end
  end
end

fn tile_ai_eval(events: List(Json), rf: ReadFiles) : StudioModels.ReadinessTile
  case load_eval_report_doc(rf)
    Some(rep):
      failed = rep.int_at("failed") or 0
      cost_u = rep.int_at("total_micro_usd") or 0
      max_ms = rep.int_at("max_latency_ms") or 0
      if failed > 0
        StudioModels.ReadinessTile(
          id: "ai_eval",
          title: "AI Quality & Spend Cap",
          status: "attention",
          summary: "#{failed} AI eval assertion(s) failed (cost #{cost_u} uUSD, #{max_ms} ms)."
        )
      else
        StudioModels.ReadinessTile(
          id: "ai_eval",
          title: "AI Quality & Spend Cap",
          status: "ready",
          summary: "AI evals passing cleanly; cost #{cost_u} uUSD, max #{max_ms} ms."
        )
      end
    None:
      case find_verify_event(events, "ai_evals")
        None:
          StudioModels.ReadinessTile(
            id: "ai_eval",
            title: "AI Quality & Spend Cap",
            status: "not_run",
            summary: "Run `arvo eval` to verify AI quality, latency, and spend limits."
          )
        Some(ev):
          st = ev.text_at("status") or ""
          if st == "pass"
            StudioModels.ReadinessTile(
              id: "ai_eval",
              title: "AI Quality & Spend Cap",
              status: "ready",
              summary: ev.text_at("detail") or "Deterministic AI eval suite passed."
            )
          else if st == "fail"
            StudioModels.ReadinessTile(
              id: "ai_eval",
              title: "AI Quality & Spend Cap",
              status: "attention",
              summary: ev.text_at("detail") or "AI eval budget or quality assertion failed."
            )
          else
            StudioModels.ReadinessTile(
              id: "ai_eval",
              title: "AI Quality & Spend Cap",
              status: "not_run",
              summary: "AI eval suite skipped or not configured."
            )
          end
      end
  end
end

fn tile_tamper_guard(events: List(Json)) : StudioModels.ReadinessTile
  fv = find_verify_event(events, "feature_validate")
  tc = find_verify_event(events, "tamper_check")
  fv_fail? = case fv
    Some(ev): ev.text_at("status") == Some("fail")
    None: false
  end
  tc_fail? = case tc
    Some(ev): ev.text_at("status") == Some("fail")
    None: false
  end
  mods = case tc
    Some(ev): array_len_at(ev, "modified_contracts")
    None: 0
  end
  if fv_fail? or tc_fail? or mods > 0
    StudioModels.ReadinessTile(
      id: "tamper_guard",
      title: "Spec & Tamper Guard",
      status: "attention",
      summary: "Feature spec or protected contract mismatch requires review."
    )
  else if fv is Some(_) or tc is Some(_)
    StudioModels.ReadinessTile(
      id: "tamper_guard",
      title: "Spec & Tamper Guard",
      status: "ready",
      summary: "Protected test specs and feature maps are intact."
    )
  else
    StudioModels.ReadinessTile(
      id: "tamper_guard",
      title: "Spec & Tamper Guard",
      status: "not_run",
      summary: "Run Verify to check feature specs and tamper baselines."
    )
  end
end

## Aggregates `.arvo/dossier/verify.jsonl`, `.arvo/eval-report.json`, and `.arvo/evidence/` into 5 Founder tiles.
fn read_readiness(rf: ReadFiles) : StudioModels.ReadinessSummary
  events = load_verify_events(rf)
  t1 = tile_core_security(events)
  t2 = tile_contracts(events)
  t3 = tile_visual_qa(rf)
  t4 = tile_ai_eval(events, rf)
  t5 = tile_tamper_guard(events)
  tiles = [t1, t2, t3, t4, t5]
  ready_cnt = tiles.count(fn(t) t.status == "ready" end)
  any_fail? = tiles.any?(fn(t) t.status == "attention" end)
  all_ready? = ready_cnt == tiles.size
  overall_status = if any_fail?: "attention" else if all_ready?: "ready" else: "partial"
  headline = if any_fail?
    "Action required before launch — resolve flagged checks."
  else if all_ready?
    "Ready to launch — all 5 verified assurance gates are green."
  else
    "Partial verification — run Verify Full for complete launch coverage."
  end
  steps = events.map(fn(ev)
    ph = ev.text_at("phase") or "step"
    st = (ev.text_at("status") or "unknown").ascii_uppercase
    dt = ev.text_at("detail") or ""
    "[#{st}] #{ph}: #{dt}"
  end)
  StudioModels.ReadinessSummary(
    headline: headline,
    ready_count: ready_cnt,
    total_count: tiles.size,
    overall_status: overall_status,
    tiles: tiles,
    raw_steps: steps
  )
end

fn is_alnum?(c: Char) : Bool
  c.ascii_letter? or c.ascii_digit?
end

fn digits_4?(chars: List(Char), idx: Int) : Bool
  chars.size >= idx + 5 and
    (chars.get(idx) or ' ') == 'E' and
    (chars.get(idx + 1) or ' ').ascii_digit? and
    (chars.get(idx + 2) or ' ').ascii_digit? and
    (chars.get(idx + 3) or ' ').ascii_digit? and
    (chars.get(idx + 4) or ' ').ascii_digit?
end

## Extracts unique `E####` Mo compiler error codes from up to 200 lines of output.
fn extract_error_codes(output: Text) : List(Text)
  var codes = []
  for line in output.split("\n").take(200)
    continue if not line.contains?("E")
    chars = line.chars
    var i = 0
    while i + 5 <= chars.size
      if digits_4?(chars, i)
        prev_ok? = i == 0 or not is_alnum?(chars.get(i - 1) or ' ')
        next_ok? = i + 5 == chars.size or not is_alnum?(chars.get(i + 5) or ' ')
        if prev_ok? and next_ok?
          code = Text.from_chars(chars.drop(i).take(5))
          if not codes.contains?(code)
            codes = codes.append(code)
          end
        end
      end
      i += 1
    end
  end
  codes
end

fn call_runner(
  env: Env,
  net: Network,
  endpoint: Text,
  body: Json,
  timeout_secs: Int
) : Option(Result(Json, Text))
  rurl = case env.get("ARVO_STUDIO_RUNNER_URL")
    Some(u) if u.trim.starts_with?("http://127.0.0.1:"): u.trim
    Some(_) | None: return None
  end
  tok = (env.get("ARVO_STUDIO_RUNNER_TOKEN") or "").trim
  return Some(Error("missing ARVO_STUDIO_RUNNER_TOKEN")) if tok.empty?
  url = "#{rurl}#{endpoint}"
  req = Http.post(url).within(timeout_secs.seconds).json(body)
    .header("Content-Type", "application/json; charset=utf-8")
    .header("X-Studio-Token", tok)
  res = case Http.send(req, net)
    Ok(r): r
    Error(e): return Some(Error("runner request failed (#{endpoint}): #{e}"))
  end
  if res.status < 200 or res.status >= 300
    msg = Http.text(res) or "HTTP #{res.status}"
    return Some(Error("runner HTTP #{res.status}: #{msg}"))
  end
  case Http.json(res)
    Ok(doc): Some(Ok(doc))
    Error(je): Some(Error("invalid runner JSON: #{je}"))
  end
end

fn layout_has_overflow?(raw: Text) : Bool
  for line in raw.split("\n")
    low = line.trim.ascii_lowercase
    return true if low.contains?("overflow: true")
    if low.starts_with?("horizontal overflows") and not low.ends_with?(": 0")
      return true
    end
  end
  false
end

## Resolves the executable basename `"mo"` (or falls back cleanly when running under Command fakes).
fn resolve_mo_bin(_env: Env) : Text
  "mo"
end

fn resolve_arvo_main(env: Env) : Option(Text)
  case env.get("ARVO_ROOT")
    Some(r) if not r.trim.empty?: Some("#{r.trim}/cmd/arvo/main.mo")
    Some(_) | None: None
  end
end

fn run_arvo_cli(cmd: Command, env: Env, args: List(Text), timeout_secs: Int) : Result(
  Command.Output,
  Text
)
  case resolve_arvo_main(env)
    Some(main_path):
      mo_cmd = ["run", main_path].concat(args)
      case cmd.allow_programs(["mo", "arvo"]).run("mo", mo_cmd, timeout_secs.seconds)
        Ok(o): Ok(o)
        Error(e):
          cmd.allow_programs(["arvo"]).run("arvo", args, timeout_secs.seconds)
            .map_error(fn(ae) "arvo failed (#{e}; #{ae})" end)
      end
    None:
      cmd.allow_programs(["arvo"]).run("arvo", args, timeout_secs.seconds)
        .map_error(fn(e) "arvo failed: #{e}" end)
  end
end

fn parse_mo_test_totals(stdout: Text) : (Bool, Int, Int, Text)
  var passed = 0
  var failed = 0
  var errors = 0
  var seen_totals? = false
  for line in stdout.split("\n")
    t = line.trim
    continue if not t.starts_with?("{")
    if Json.parse(t) is Ok(doc) and doc.text_at("record") == Some("totals")
      seen_totals? = true
      passed = doc.int_at("passed") or 0
      failed = (doc.int_at("failed") or 0) + (doc.int_at("stopped") or 0)
      errors = doc.int_at("errors") or 0
    end
  end
  ok? = seen_totals? and failed == 0 and errors == 0
  detail = if ok?
    "#{passed} test(s) passed"
  else
    stdout.trim
  end
  (ok?, passed, failed + errors, detail)
end

## Runs `mo check` -> optional `mo fix` -> `mo test --json` plus optional `arvo contracts` + `tsc`.
fn check_and_test_full(
  cmd: Command,
  net: Network,
  env: Env,
  entry: Text,
  check_contracts?: Bool
) : (Bool, Text, List(Text), Text)
  req_body = Json.Object({
    "entry": Json.String(entry),
    "check_contracts": Json.Boolean(check_contracts?)
  })
  if call_runner(env, net, "/run/check-test", req_body, 180) is Some(r_res)
    return case r_res
      Error(re): (false, "runner", [], re)
      Ok(doc):
        passed? = doc.bool_at("passed") or false
        stage = doc.text_at("stage") or "mo_check"
        detail = doc.text_at("detail") or ""
        var err_codes = []
        if doc.path("error_codes") is Some(Json.Array(arr))
          for item in arr
            if item is Json.String(c)
              err_codes = err_codes.append(c)
            end
          end
        end
        (passed?, stage, err_codes, detail)
    end
  end

  mo_bin = resolve_mo_bin(env)
  chk = case cmd.allow_programs([mo_bin]).run(mo_bin, ["check", entry], 60.seconds)
    Ok(o): o
    Error(e): return (false, "mo_check", [], "failed launching mo check: #{e}")
  end
  if not chk.ok?
    fx_res = cmd.allow_programs([mo_bin]).run(mo_bin, ["fix", entry], 60.seconds)
    if fx_res is Ok(fx) and fx.ok?
      re_chk = case cmd.allow_programs([mo_bin]).run(mo_bin, ["check", entry], 60.seconds)
        Ok(o): o
        Error(e): return (false, "mo_check", [], "failed re-checking after mo fix: #{e}")
      end
      if not re_chk.ok?
        combined = "#{re_chk.stdout}\n#{re_chk.stderr}".trim
        return (false, "mo_check", extract_error_codes(combined), combined)
      end
    else
      combined = "#{chk.stdout}\n#{chk.stderr}".trim
      return (false, "mo_check", extract_error_codes(combined), combined)
    end
  end

  tst = case cmd.allow_programs([mo_bin]).run(mo_bin, ["test", "--json", entry], 90.seconds)
    Ok(o): o
    Error(e): return (false, "mo_test", [], "failed running mo test: #{e}")
  end
  combined_t = "#{tst.stdout}\n#{tst.stderr}".trim
  if not tst.ok?
    return (false, "mo_test", extract_error_codes(combined_t), combined_t)
  end
  tot = parse_mo_test_totals(tst.stdout)
  if not tot.0
    return (false, "mo_test", extract_error_codes(combined_t), tot.3)
  end
  if check_contracts?
    case run_arvo_cli(cmd, env, ["contracts", "--check"], 60)
      Ok(co) if co.ok?: Unit
      Ok(co):
        cout = "#{co.stdout}\n#{co.stderr}".trim
        return (false, "contracts", extract_error_codes(cout), cout)
      Error(_): Unit
    end
  end
  (true, "passed", [], tot.3)
end

## Runs `mo check` -> optional `mo fix` -> `mo test --json` on `entry` via runner or confined `Command`.
fn check_and_test_entry(cmd: Command, net: Network, env: Env, entry: Text) : (
  Bool,
  Text,
  List(Text),
  Text
)
  check_and_test_full(cmd, net, env, entry, false)
end

## Looks up deterministic error fixes from `arvo guide --error <codes>`.
fn explain_errors(cmd: Command, net: Network, env: Env, codes: List(Text), raw_err: Text) : Text
  query = if not codes.empty?
    codes.join(" ")
  else
    raw_err.split("\n").take(3).join(" ")
  end
  return "" if query.trim.empty?
  if call_runner(env, net, "/run/guide", Json.Object({"error": Json.String(query)}), 30) is Some(r_res)
    return case r_res
      Ok(doc): (doc.text_at("text") or "").trim
      Error(_): ""
    end
  end
  case run_arvo_cli(cmd, env, ["guide", "--error", query], 30)
    Ok(out): if out.ok?: out.stdout.trim else: ""
    Error(_): ""
  end
end

## Loads compact Mo syntax rules + `arvo guide` text to ground small local models without prompt bloat.
fn load_guide_context(cmd: Command, net: Network, env: Env) : Text
  if call_runner(env, net, "/run/guide", Json.Object({}), 30) is Some(r_res)
    if r_res is Ok(doc)
      return (doc.text_at("text") or "").trim
    end
  end
  cheat_sheet = """
    ## Mo Core Syntax Quick Rules
    - Bindings: `x = 1` (immutable), `var x = 1` (mutable local). Blocks end with `end` (no `{}` braces).
    - Functions: `fn name(a: Text) : Result(Api.Response, AppError) ... end` (last expression returns; early return `return val`).
    - `?`-named functions MUST return `Bool` (E0059). No `_` wildcard on choice enums (E0068: match every variant).
    - Unwrap `Option`/`Bool` with `or` (`opt or fallback`); unwrap `Result` with `try` or `case ... Ok/Error` (never `or` on Result, E0074).
    - Unused imports fail compilation (`E0093`). Never use reserved words (`service`, `type`, `class`, `in`, `is`, `module`, `end`) as struct fields.
    """
  var parts = [cheat_sheet.trim]
  if run_arvo_cli(cmd, env, ["guide"], 30) is Ok(arvo_g) and arvo_g.ok? and
    not arvo_g.stdout.trim.empty?
    parts = parts.append("## Arvo Framework Guide (`arvo guide`)\n\n#{arvo_g.stdout.trim}")
  else if cmd.allow_programs(["mo"]).run("mo", ["guide"], 30.seconds) is Ok(mo_g) and mo_g.ok?
    excerpt = Text.from_chars(mo_g.stdout.trim.chars.take(3000))
    parts = parts.append("## Mo Language Guide (`mo guide` excerpt)\n\n#{excerpt}")
  end
  parts.join("\n\n---\n\n")
end

## Runs `arvo verify --tier <fast|feature|full>` + `arvo dossier` and returns updated readiness.
fn run_verify_tier(files: Files, cmd: Command, net: Network, env: Env, tier: Text) : Result(
  (StudioModels.ReadinessSummary, Text),
  Text
)
  clean_tier = tier.trim.ascii_lowercase
  if clean_tier != "fast" and clean_tier != "feature" and clean_tier != "full"
    return Error("invalid verify tier '#{tier}' (expected fast, feature, or full)")
  end
  timeout_s = if clean_tier == "fast": 120 else: 300
  if call_runner(
    env,
    net,
    "/run/verify",
    Json.Object({"tier": Json.String(clean_tier)}),
    timeout_s + 60
  ) is Some(r_res)
    doc = try r_res
    log_txt = doc.text_at("log") or ""
    return Ok((read_readiness(files.read_only), log_txt))
  end

  v_out = try run_arvo_cli(cmd, env, ["verify", "--tier", clean_tier], timeout_s)
  logs = [v_out.stdout.trim, v_out.stderr.trim].filter(fn(s) not s.empty? end)
  if files.read_only.exists?(".arvo/dossier/verify.jsonl")
    _d = run_arvo_cli(cmd, env, ["dossier"], 60)
  end
  summary = read_readiness(files.read_only)
  Ok((summary, logs.join("\n")))
end

fn wait_for_preview_ready(files: ReadFiles, ready_rel: Text, proc: Command.Process, clock: Clock) : Result(
  Text,
  Text
)
  var tries = 0
  while tries < 50 and not files.exists?(ready_rel) and proc.alive?
    clock.sleep(200.milliseconds)
    tries += 1
  end
  if not files.exists?(ready_rel)
    return Error("preview server did not write ready file within 10s")
  end
  files.read_text(ready_rel).map_error(fn(e) "failed reading preview ready file: #{e}" end)
end

## Spawns an ephemeral local server on port `0` and captures desktop (`1280x800`) and mobile (`390x844`) MoBrowse PNGs.
fn run_mobrowse_preview(
  files: Files,
  cmd: Command,
  net: Network,
  clock: Clock,
  env: Env,
  req_path: Text
) : Result(StudioModels.PreviewResult, Text)
  clean_path = req_path.trim
  if not StudioModels.valid_preview_route?(clean_path)
    return Error("invalid preview route '#{req_path}'")
  end
  entry = detect_entry_file(files.read_only)
  if not files.read_only.exists?(entry)
    return Error("app entry file '#{entry}' not found")
  end
  if call_runner(
    env,
    net,
    "/run/preview",
    Json.Object({"path": Json.String(clean_path), "entry": Json.String(entry)}),
    180
  ) is Some(r_res)
    doc = try r_res
    ts_r = StudioModels.epoch_ms(clock)
    return Ok(
      StudioModels.PreviewResult(
        ok?: doc.bool_at("ok") or false,
        path: clean_path,
        desktop_url: "/evidence/studio/desktop.png?t=#{ts_r}",
        mobile_url: "/evidence/studio/mobile.png?t=#{ts_r}",
        desktop_overflow?: doc.bool_at("desktop_overflow") or false,
        mobile_overflow?: doc.bool_at("mobile_overflow") or false,
        title: doc.text_at("title") or clean_path,
        detail: doc.text_at("detail") or "",
        captured_at: clock.now.to_text
      )
    )
  end

  _mk_e = try files.make_folder(".arvo/evidence/studio")
    .map_error(fn(e) "failed preparing evidence directory: #{e}" end)
  _mk_s = try files.make_folder(".arvo/studio")
    .map_error(fn(e) "failed preparing studio directory: #{e}" end)

  ready_rel = ".arvo/studio/preview-ready.json"
  if files.read_only.exists?(ready_rel)
    _rm = files.remove(ready_rel)
  end

  mo_bin = resolve_mo_bin(env)
  proc = try cmd.allow_programs([mo_bin]).spawn(
    mo_bin,
    ["serve", entry, "--port", "0", "--bind", "127.0.0.1", "--data", ".", "--ready-file", ready_rel]
  ).map_error(fn(e) "failed starting preview server: #{e}" end)

  ready_raw = try wait_for_preview_ready(files.read_only, ready_rel, proc, clock)
  ready_doc = try Json.parse(ready_raw).map_error(fn(e) "invalid ready.json: #{e}" end)
  base_url = (ready_doc.text_at("url") or "").trim
  if not base_url.starts_with?("http://127.0.0.1:")
    return Error("unexpected preview server URL '#{base_url}'")
  end

  target_url = "#{base_url}#{clean_path}"
  mb_cmd = cmd.allow_loopback(net).allow_programs(["mobrowse"])

  desk_out = try mb_cmd.run(
    "mobrowse",
    ["--allow-hosts", "127.0.0.1", "--width", "1280", "--height", "800", "screenshot", target_url, ".arvo/evidence/studio/desktop.png"],
    60.seconds
  ).map_error(fn(e) "mobrowse desktop screenshot failed: #{e}" end)

  mob_out = try mb_cmd.run(
    "mobrowse",
    ["--allow-hosts", "127.0.0.1", "--width", "390", "--height", "844", "screenshot", target_url, ".arvo/evidence/studio/mobile.png"],
    60.seconds
  ).map_error(fn(e) "mobrowse mobile screenshot failed: #{e}" end)

  desk_lay = mb_cmd.run(
    "mobrowse",
    ["--allow-hosts", "127.0.0.1", "--width", "1280", "--height", "800", "layout", target_url],
    30.seconds
  )
  mob_lay = mb_cmd.run(
    "mobrowse",
    ["--allow-hosts", "127.0.0.1", "--width", "390", "--height", "844", "layout", target_url],
    30.seconds
  )
  insp = mb_cmd.run(
    "mobrowse",
    ["--allow-hosts", "127.0.0.1", "inspect", "--json", target_url],
    30.seconds
  )

  desk_over? = case desk_lay
    Ok(o): layout_has_overflow?(o.stdout)
    Error(_): false
  end
  mob_over? = case mob_lay
    Ok(o): layout_has_overflow?(o.stdout)
    Error(_): false
  end
  page_title = case insp
    Ok(o):
      case Json.parse(o.stdout.trim)
        Ok(doc): doc.text_at("title") or clean_path
        Error(_): clean_path
      end
    Error(_): clean_path
  end

  shots_ok? = desk_out.ok? and mob_out.ok?
  ts = StudioModels.epoch_ms(clock)
  detail = if shots_ok?
    "Captured desktop (1280x800) & mobile (390x844) PNGs via MoBrowse at #{target_url}."
  else
    "#{desk_out.stderr.trim} #{mob_out.stderr.trim}".trim
  end

  # Keep proc referenced after final capture so preview server drops cleanly upon function return.
  _alive = proc.alive?
  Ok(
    StudioModels.PreviewResult(
      ok?: shots_ok?,
      path: clean_path,
      desktop_url: "/evidence/studio/desktop.png?t=#{ts}",
      mobile_url: "/evidence/studio/mobile.png?t=#{ts}",
      desktop_overflow?: desk_over?,
      mobile_overflow?: mob_over?,
      title: page_title,
      detail: detail,
      captured_at: clock.now.to_text
    )
  )
end

fn scan_feature_specs(rf: ReadFiles) : List(StudioModels.FeatureSpecInfo)
  ws_files = list_workspace_files(rf).filter(fn(p) p.ends_with?(".feature.md") end)
  var specs = []
  for p in ws_files.take(20)
    raw = case rf.read_text(p)
      Ok(s): s
      Error(_): ""
    end
    lines = raw.split("\n").take(80)
    var title = p
    var scenarios = 0
    var preview_lines = []
    for ln in lines
      t = ln.trim
      if title == p and t.starts_with?("# ")
        title = (t.drop_prefix("# ") or p).trim
      end
      if t.starts_with?("Scenario:") or t.starts_with?("Scenario Outline:")
        scenarios += 1
      end
      if not t.empty? and preview_lines.size < 8
        preview_lines = preview_lines.append(t)
      end
    end
    specs = specs.append(
      StudioModels.FeatureSpecInfo(
        path: p,
        title: title,
        scenarios: scenarios,
        preview: preview_lines.join("\n")
      )
    )
  end
  specs
end

fn json_string_list(doc: Json, key: Text) : List(Text)
  case doc.path(key)
    Some(Json.Array(items)): items.filter_map(fn(x)
      case x
        Json.String(s): Some(s)
        Json.Null | Json.Boolean(_) | Json.Number(_) | Json.Array(_) | Json.Object(_): None
      end
    end)
    Some(_) | None: []
  end
end

fn decode_database_info(d: Json) : StudioModels.DatabaseInfo
  tbls = case d.path("tables")
    Some(Json.Array(items)):
      items.map(fn(t)
        StudioModels.TablePreview(
          name: t.text_at("name") or "",
          row_count: t.int_at("row_count") or 0,
          columns: json_string_list(t, "columns"),
          sample_rows: json_string_list(t, "sample_rows")
        )
      end)
    Some(_) | None: []
  end
  StudioModels.DatabaseInfo(
    path: d.text_at("path") or "",
    kind: d.text_at("kind") or "sqlite",
    size_bytes: d.int_at("size_bytes") or 0,
    tables: tbls,
    audit_tail: json_string_list(d, "audit_tail"),
    error: d.text_at("error")
  )
end

fn decode_approval_item(a: Json) : StudioModels.ApprovalItem
  StudioModels.ApprovalItem(
    db_path: a.text_at("db_path") or "",
    world_id: a.text_at("world_id") or "",
    action_name: a.text_at("action_name") or "world.fork",
    principal: a.text_at("principal") or "agent",
    reason: a.text_at("reason") or "",
    status: a.text_at("status") or "pending",
    diff_summary: a.text_at("diff_summary") or ""
  )
end

fn decode_git_summary(g: Json) : StudioModels.GitSummary
  StudioModels.GitSummary(
    available?: g.bool_at("available") or false,
    branch: g.text_at("branch") or "",
    dirty_count: g.int_at("dirty_count") or 0,
    remote_url: g.text_at("remote_url") or ""
  )
end

## Collects `.feature.md` specs plus SQLite/MoDB tables, pending `Modb.World` approvals, and Git state.
fn inspect_workspace(rf: ReadFiles, _cmd: Command, net: Network, env: Env) : StudioModels.InspectorSnapshot
  specs = scan_feature_specs(rf)
  var dbs = []
  var approvals = []
  var git = StudioModels.GitSummary(available?: false, branch: "", dirty_count: 0, remote_url: "")
  var runner_ok? = false

  if call_runner(env, net, "/run/inspect", Json.Object({}), 45) is Some(r_res)
    if r_res is Ok(doc)
      runner_ok? = true
      if doc.path("databases") is Some(Json.Array(items))
        dbs = items.map(decode_database_info)
      end
      if doc.path("approvals") is Some(Json.Array(items))
        approvals = items.map(decode_approval_item)
      end
      if doc.path("git") is Some(gdoc)
        git = decode_git_summary(gdoc)
      end
    end
  end

  if not runner_ok?
    for fp in list_workspace_files(rf)
      low = fp.ascii_lowercase
      if low.ends_with?(".sqlite") or low.ends_with?(".sqlite3") or low.ends_with?(".db") or
        low.ends_with?(".modb")
        sz = case rf.read_bytes(fp)
          Ok(bs): bs.size
          Error(_): 0
        end
        k = if low.ends_with?(".modb"): "modb" else: "sqlite"
        dbs = dbs.append(
          StudioModels.DatabaseInfo(
            path: fp,
            kind: k,
            size_bytes: sz,
            tables: [],
            audit_tail: [],
            error: None
          )
        )
      end
    end
  end

  StudioModels.InspectorSnapshot(specs: specs, databases: dbs, approvals: approvals, git: git)
end

## Runs `arvo gen <kind> <name> [fields...] --db <db>` with automatic pre-edit checkpointing.
fn run_gen_action(
  files: Files,
  cmd: Command,
  net: Network,
  clock: Clock,
  env: Env,
  input: StudioModels.GenInput
) : Result(StudioModels.GenOutput, Text)
  kind = input.kind.trim.ascii_lowercase
  name = input.name.trim
  db = input.db.trim.ascii_lowercase
  if not StudioModels.valid_gen_kind?(kind)
    return Error("invalid generator kind '#{input.kind}'")
  end
  if not StudioModels.valid_identifier?(name)
    return Error("invalid generator name '#{input.name}'")
  end
  if db != "modb" and db != "sqlite"
    return Error("invalid db '#{input.db}' (expected 'modb' or 'sqlite')")
  end
  var clean_fields = []
  for raw_f in input.fields
    f = raw_f.trim
    continue if f.empty?
    if not StudioModels.valid_field_spec?(f)
      return Error("invalid field spec '#{raw_f}' (expected name:Type)")
    end
    clean_fields = clean_fields.append(f)
  end

  var cp_id = ""
  if not input.dry_run?
    var targets = []
    for cand in ["main.mo", "routes.mo", "arvo.toml"]
      if files.read_only.exists?(cand)
        targets = targets.append(cand)
      end
    end
    cp = try StudioCheckpoints.create_checkpoint(files, clock, "arvo gen #{kind} #{name}", targets)
    cp_id = cp.id
  end

  if call_runner(
    env,
    net,
    "/run/gen",
    Json.Object({
      "kind": Json.String(kind),
      "name": Json.String(name),
      "fields": Json.Array(clean_fields.map(fn(s) Json.String(s) end)),
      "db": Json.String(db),
      "dry_run": Json.Boolean(input.dry_run?)
    }),
    60
  ) is Some(r_res)
    doc = try r_res
    ok? = doc.bool_at("ok") or false
    out_txt = doc.text_at("output") or ""
    return Ok(
      StudioModels.GenOutput(
        ok?: ok?,
        dry_run?: input.dry_run?,
        checkpoint_id: cp_id,
        output: out_txt,
        files: list_workspace_files(files.read_only)
      )
    )
  end

  var cli_args = ["gen", kind, name].concat(clean_fields).concat(["--db", db])
  if input.dry_run?
    cli_args = cli_args.append("--dry-run")
  end
  out = try run_arvo_cli(cmd, env, cli_args, 60)
  txt = [out.stdout.trim, out.stderr.trim].filter(fn(s) not s.empty? end).join("\n")
  Ok(
    StudioModels.GenOutput(
      ok?: out.ok?,
      dry_run?: input.dry_run?,
      checkpoint_id: cp_id,
      output: txt,
      files: list_workspace_files(files.read_only)
    )
  )
end

## Scaffolds one of the 3 verified Business-in-a-Box blueprints via `arvo new --blueprint`.
fn run_blueprint_scaffold(
  _files: Files,
  cmd: Command,
  net: Network,
  env: Env,
  input: StudioModels.BlueprintScaffoldInput
) : Result(StudioModels.BlueprintScaffoldOutput, Text)
  bp = input.blueprint.trim.ascii_lowercase
  if bp != "ai-helpdesk" and bp != "client-portal" and bp != "paid-community"
    return Error("unknown blueprint '#{input.blueprint}'")
  end
  app_name = input.app_name.trim.ascii_lowercase
  if not StudioModels.valid_identifier?(app_name)
    return Error("invalid app_name '#{input.app_name}'")
  end
  tdir = StudioModels.normalize_rel_path(if input.target_dir.trim.empty?: app_name else: input.target_dir)
  if not StudioModels.is_safe_workspace_path?(tdir)
    return Error("unsafe target_dir '#{input.target_dir}'")
  end
  db = input.db.trim.ascii_lowercase
  if db != "modb" and db != "sqlite"
    return Error("invalid db '#{input.db}' (expected 'modb' or 'sqlite')")
  end
  if bp == "ai-helpdesk" and db != "modb"
    return Error("blueprint 'ai-helpdesk' requires db='modb'")
  end

  if call_runner(
    env,
    net,
    "/run/blueprint",
    Json.Object({
      "blueprint": Json.String(bp),
      "app_name": Json.String(app_name),
      "target_dir": Json.String(tdir),
      "db": Json.String(db)
    }),
    90
  ) is Some(r_res)
    doc = try r_res
    return Ok(
      StudioModels.BlueprintScaffoldOutput(
        ok?: doc.bool_at("ok") or false,
        blueprint: bp,
        target_path: doc.text_at("target_path") or tdir,
        studio_cmd: doc.text_at("studio_cmd") or "arvo studio --app #{tdir}",
        output: doc.text_at("output") or "",
        files: json_string_list(doc, "files")
      )
    )
  end

  out = try run_arvo_cli(
    cmd,
    env,
    ["new", app_name, "--blueprint", bp, "--db", db, "--dir", tdir],
    90
  )
  txt = [out.stdout.trim, out.stderr.trim].filter(fn(s) not s.empty? end).join("\n")
  Ok(
    StudioModels.BlueprintScaffoldOutput(
      ok?: out.ok?,
      blueprint: bp,
      target_path: tdir,
      studio_cmd: "arvo studio --app #{tdir}",
      output: txt,
      files: []
    )
  )
end

## Executes `arvo build` / `arvo deploy` actions with readiness enforcement before live shipping.
fn run_deploy_action(
  files: Files,
  cmd: Command,
  net: Network,
  clock: Clock,
  env: Env,
  readiness: StudioModels.ReadinessSummary,
  input: StudioModels.DeployActionInput
) : Result(StudioModels.DeployActionOutput, Text)
  mode = input.mode.trim.ascii_lowercase
  if mode != "build-plan" and
    mode != "build" and
    mode != "deploy-init" and
    mode != "deploy-plan" and
    mode != "deploy-run"
    return Error("invalid deploy mode '#{input.mode}'")
  end
  host = (input.host or "").trim
  if not host.empty? and not StudioModels.valid_deploy_host?(host)
    return Error("invalid deploy host '#{host}'")
  end
  dom = (input.domain or "").trim
  if not dom.empty? and not StudioModels.valid_deploy_domain?(dom)
    return Error("invalid deploy domain '#{dom}'")
  end
  svc = (input.service_name or "").trim.ascii_lowercase
  if not svc.empty? and not StudioModels.valid_identifier?(svc)
    return Error("invalid service_name '#{svc}'")
  end

  if mode == "deploy-run" and readiness.overall_status != "ready" and
    not (input.force_unverified or false)
    return Error(
      "Launch Readiness gates are #{readiness.ready_count}/#{readiness.total_count} (#{readiness
        .overall_status}). Run Verify Full first."
    )
  end

  if mode == "deploy-init" and files.read_only.exists?("arvo.toml")
    _cp = try StudioCheckpoints.create_checkpoint(files, clock, "arvo deploy init", ["arvo.toml"])
  end

  if call_runner(
    env,
    net,
    "/run/deploy",
    Json.Object({
      "mode": Json.String(mode),
      "host": Json.String(host),
      "domain": Json.String(dom),
      "service_name": Json.String(svc)
    }),
    300
  ) is Some(r_res)
    doc = try r_res
    return Ok(
      StudioModels.DeployActionOutput(
        ok?: doc.bool_at("ok") or false,
        mode: mode,
        output: doc.text_at("output") or "",
        plan_json: doc.text_at("plan_json") or ""
      )
    )
  end

  cli_args = if mode == "build-plan"
    ["build", "--dry-run"]
  else if mode == "build"
    ["build"]
  else if mode == "deploy-init"
    var xs = ["deploy", "init"]
    if not host.empty?
      xs = xs.concat(["--host", host])
    end
    if not svc.empty?
      xs = xs.concat(["--service", svc])
    end
    xs
  else if mode == "deploy-plan"
    var xs = ["deploy"]
    if not host.empty?
      xs = xs.append(host)
    end
    if not svc.empty?
      xs = xs.concat(["--service", svc])
    end
    xs.append("--dry-run")
  else
    var xs = ["deploy"]
    if not host.empty?
      xs = xs.append(host)
    end
    if not svc.empty?
      xs = xs.concat(["--service", svc])
    end
    xs.concat(["--blue-green", "--allow-dirty"])
  end
  out = try run_arvo_cli(cmd, env, cli_args, 180)
  stdout = out.stdout.trim
  txt = [stdout, out.stderr.trim].filter(fn(s) not s.empty? end).join("\n")
  pjson = if (mode == "build-plan" or mode == "deploy-plan") and stdout.starts_with?("{"): stdout else: ""
  Ok(StudioModels.DeployActionOutput(ok?: out.ok?, mode: mode, output: txt, plan_json: pjson))
end

test "StudioVerify aggregates readiness tiles, extracts error codes, and parses mo test totals"
  assert extract_error_codes("error E0091: closure; then E0035") == ["E0091", "E0035"]
  assert extract_error_codes("clean") == []

  files = Files.in_memory({
    "arvo.toml": "[app]\nname = \"demo\"\nentry = \"app.mo\"\n",
    "app.mo": "module App\n",
    "frontend/node_modules/react/index.js": "skip me\n",
    ".git/config": "skip me\n",
    ".arvo/dossier/verify.jsonl": "{\"ts\":\"2026-11-29T00:00:00Z\",\"tier\":\"fast\",\"phase\":\"mo_check\",\"status\":\"pass\",\"ms\":10}\n{\"ts\":\"2026-11-29T00:00:01Z\",\"tier\":\"fast\",\"phase\":\"mo_test\",\"status\":\"pass\",\"passed\":4,\"failed\":0,\"ms\":20}\n{\"ts\":\"2026-11-29T00:00:02Z\",\"tier\":\"fast\",\"phase\":\"contracts\",\"status\":\"pass\",\"pages_checked\":2,\"ms\":15}\n{\"ts\":\"2026-11-29T00:00:03Z\",\"tier\":\"fast\",\"phase\":\"tamper_check\",\"status\":\"pass\",\"ms\":5}\n",
    ".arvo/eval-report.json": "{\"failed\":0,\"total_micro_usd\":180,\"max_latency_ms\":420}\n"
  })
  assert detect_entry_file(files.read_only) == "app.mo"
  assert detect_app_name(files.read_only, Env.of({})) == "demo"
  ws = list_workspace_files(files.read_only)
  assert ws.contains?("app.mo")
  assert not ws.any?(fn(p) p.contains?("node_modules") or p.starts_with?(".git") end)

  rd = read_readiness(files.read_only)
  assert rd.ready_count == 4
  assert rd.overall_status == "partial"

  net_r = Network.fake_scripted([
    (
      "POST",
      "http://127.0.0.1:49999/run/check-test",
      [
        Network.Respond(
          response: Http.Response(
            status: 200,
            headers: [],
            body: "{\"passed\":true,\"stage\":\"passed\",\"error_codes\":[],\"detail\":\"runner ok\"}".bytes
          )
        )
      ]
    )
  ]).allow_hosts(["127.0.0.1"])
  res_runner = check_and_test_entry(
    Command.fake(Command.replies([])),
    net_r,
    Env.of({"ARVO_STUDIO_RUNNER_URL": "http://127.0.0.1:49999", "ARVO_STUDIO_RUNNER_TOKEN": "tok"}),
    "app.mo"
  )
  assert res_runner.0 and res_runner.3 == "runner ok"
end
