## Pure-Mo prompt/verify/auto-repair engine supporting 2026 thinking models (`<think>` stripping),
## local Ollama/MLX, US-ZDR OpenAI-compatible, Anthropic, and deterministic offline mock turns.
module StudioEngine
expose strip_thinking,
parse_file_patches,
call_provider,
compute_file_diffs,
read_progress,
run_prompt_turn
use Arvo.Ai
use Command
use Http
use Json
use StudioCheckpoints
use StudioModels
use StudioVerify

## Removes `<think>...</think>` blocks, stray `</think>` prefixes, and trailing unclosed `<think>` tails.
fn strip_thinking(raw: Text) : Text
  low = raw.ascii_lowercase
  return raw if not low.contains?("<think>") and not low.contains?("</think>")
  norm = raw
    .replace("<THINK>", "<think>")
    .replace("</THINK>", "</think>")
    .replace("<Think>", "<think>")
    .replace("</Think>", "</think>")
  var parts = []
  var idx = 0
  for chunk in norm.split("<think>")
    if idx == 0
      if chunk.contains?("</think>")
        parts = parts.append(chunk.split("</think>").last or "")
      else
        parts = parts.append(chunk)
      end
    else if chunk.contains?("</think>")
      parts = parts.append(chunk.split("</think>").drop(1).join("</think>"))
    end
    idx += 1
  end
  joined = parts.join("")
  if joined.contains?("</think>")
    joined.split("</think>").last or joined
  else
    joined
  end
end

struct ParsedFence
  lang: Text
  path: Option(Text)
  body: Text
end

fn extract_path_attr(info: Text) : Option(Text)
  for tok in info.trim.split(" ")
    t = tok.trim
    if t.starts_with?("path=")
      v = (t.drop_prefix("path=") or "").trim
      clean = (v.drop_prefix("\"") or (v.drop_prefix("'") or v))
      clean2 = (clean.drop_suffix("\"") or (clean.drop_suffix("'") or clean)).trim
      return Some(clean2) if not clean2.empty?
    end
  end
  None
end

fn collect_fences(src: Text) : List(ParsedFence)
  var fences = []
  var in_fence? = false
  var cur_lang = ""
  var cur_path = None
  var buf = []

  for line in src.split("\n")
    t = line.trim
    if not in_fence?
      if t.starts_with?("```")
        info = (t.drop_prefix("```") or "").trim
        cur_lang = (info.split(" ").first or "").ascii_lowercase
        cur_path = extract_path_attr(info)
        in_fence? = true
        buf = []
      end
    else
      if t == "```"
        fences = fences.append(ParsedFence(lang: cur_lang, path: cur_path, body: "#{buf.join("\n")}\n"))
        in_fence? = false
      else
        buf = buf.append(line)
      end
    end
  end
  fences
end

fn try_parse_json_patches(candidate: Text) : Option((Text, List(StudioModels.FilePatch)))
  trimmed = candidate.trim
  var json_src = if trimmed.starts_with?("{"): Some(trimmed) else: None
  if json_src is None
    for f in collect_fences(candidate)
      if f.lang == "json" or f.body.trim.starts_with?("{")
        json_src = Some(f.body.trim)
      end
    end
  end
  raw_j = case json_src
    Some(s): s
    None: return None
  end
  doc = case Json.parse(raw_j)
    Ok(d): d
    Error(_): return None
  end
  files_arr = case doc.path("files")
    Some(Json.Array(items)): items
    Some(_) | None: return None
  end
  var patches = []
  for item in files_arr
    p = StudioModels.normalize_rel_path(item.text_at("path") or "")
    c = item.text_at("content") or ""
    if not p.empty?
      patches = patches.append(StudioModels.FilePatch(path: p, content: c))
    end
  end
  return None if patches.empty?
  summary = doc.text_at("summary") or "Applied #{patches.size} file edit(s)."
  Some((summary, patches))
end

fn try_parse_fence_patches(candidate: Text, default_entry: Text) : Option(
  (Text, List(StudioModels.FilePatch))
)
  fences = collect_fences(candidate)
  if not fences.empty?
    with_paths = fences.filter_map(fn(f)
      case f.path
        Some(p): Some(StudioModels.FilePatch(path: StudioModels.normalize_rel_path(p), content: f.body))
        None: None
      end
    end)
    if not with_paths.empty?
      return Some(("Applied #{with_paths.size} fenced file update(s).", with_paths))
    end
    mo_fences = fences.filter(fn(f) f.lang == "mo" end)
    chosen = if not mo_fences.empty?
      mo_fences.last
    else
      var best = fences.first
      var best_len = -1
      for f in fences
        sz = f.body.chars.size
        if sz > best_len
          best_len = sz
          best = Some(f)
        end
      end
      best
    end
    if chosen is Some(cf)
      return Some(
        (
          "Updated #{default_entry}.",
          [StudioModels.FilePatch(path: default_entry, content: cf.body)]
        )
      )
    end
  end
  st = candidate.trim
  if st.starts_with?("##") or st.starts_with?("module ")
    return Some(
      (
        "Updated #{default_entry}.",
        [StudioModels.FilePatch(path: default_entry, content: "#{st}\n")]
      )
    )
  end
  None
end

fn validate_patches(patches: List(StudioModels.FilePatch)) : Result(
  List(StudioModels.FilePatch),
  Text
)
  for fp in patches
    if not StudioModels.is_safe_workspace_path?(fp.path)
      return Error("refusing unsafe patch path '#{fp.path}'")
    end
  end
  Ok(patches)
end

## Parses model output into validated file patches after stripping `<think>` reasoning chains.
fn parse_file_patches(raw: Text, default_entry: Text) : Result(
  (Text, List(StudioModels.FilePatch)),
  Text
)
  cleaned = strip_thinking(raw)
  candidates = if cleaned.trim.empty?: [raw] else: [cleaned, raw]
  for cand in candidates
    if try_parse_json_patches(cand) is Some(res)
      valid = try validate_patches(res.1)
      return Ok((res.0, valid))
    end
    if try_parse_fence_patches(cand, default_entry) is Some(res)
      valid = try validate_patches(res.1)
      return Ok((res.0, valid))
    end
  end
  Error("model response did not contain JSON {\"files\":[...]} or a fenced Mo block")
end

fn strip_slash(raw: Text) : Text
  t = raw.trim
  t.drop_suffix("/") or t
end

fn resolve_api_key(cfg: StudioModels.StudioModelConfig, env: Env) : Text
  kname = cfg.api_key_env.trim
  if kname.empty?
    ""
  else
    (env.get(kname) or "").trim
  end
end

fn mock_annotated_entry(entry_src: Text, prompt_text: Text, buggy?: Bool) : Text
  clean_lines = entry_src.split("\n").filter(fn(l)
    not l.trim.starts_with?("# arvo-studio:") and
      not (l.trim == "use Command" and entry_src.contains?("# arvo-studio-broken"))
  end)
  var out_lines = []
  var injected? = false
  note = prompt_text.trim.replace("\n", " ").chars.take(64)
  tag_line = if buggy?
    "# arvo-studio-broken: #{Text.from_chars(note)}"
  else
    "# arvo-studio: #{Text.from_chars(note)}"
  end
  for l in clean_lines
    continue if buggy? and l.trim.starts_with?("# arvo-studio-broken:")
    out_lines = out_lines.append(l)
    if not injected? and l.trim.starts_with?("module ")
      if buggy?
        out_lines = out_lines.append("use Command")
      end
      out_lines = out_lines.append(tag_line)
      injected? = true
    end
  end
  if not injected?
    out_lines = [tag_line].concat(out_lines)
  end
  "#{out_lines.join("\n").trim}\n"
end

fn call_mock(
  prompt_text: Text,
  entry_file: Text,
  entry_src: Text,
  turn_idx: Int
) : Result((Text, Int, Int, Int), Text)
  trig? = prompt_text.ascii_lowercase.contains?("trigger-heal")
  if trig? and turn_idx == 1
    bad_src = mock_annotated_entry(entry_src, prompt_text, true)
    payload = Json.Object({
      "summary": Json.String("Simulated initial edit before compiler check."),
      "files": Json.Array([
        Json.Object({"path": Json.String(entry_file), "content": Json.String(bad_src)})
      ])
    })
    Ok((payload.to_text, 420, 180, 0))
  else
    ok_src = mock_annotated_entry(entry_src, prompt_text, false)
    payload = Json.Object({
      "summary": Json.String("Applied verified Studio edit to #{entry_file}."),
      "files": Json.Array([
        Json.Object({"path": Json.String(entry_file), "content": Json.String(ok_src)})
      ])
    })
    Ok(("<think>\nChecking Mo syntax...\n```mo\nmodule ScratchIgnore\n```\n</think>\n#{payload.to_text}", 460, 210, 0))
  end
end

fn call_openai(
  cfg: StudioModels.StudioModelConfig,
  messages: List((Text, Text)),
  env: Env,
  net: Network
) : Result((Text, Int, Int, Int), Text)
  base = strip_slash(cfg.base_url)
  url = "#{base}/chat/completions"
  _val = try Ai.validate_endpoint_url(url).map_error(fn(e) Ai.to_text(e) end)
  key = resolve_api_key(cfg, env)
  if key.empty? and not base.ascii_lowercase.starts_with?("http://127.0.0.1") and
    not base.ascii_lowercase.starts_with?("http://localhost")
    env_lbl = if cfg.api_key_env.trim.empty?: "OPENAI_API_KEY" else: cfg.api_key_env.trim
    return Error("missing #{env_lbl} environment variable for remote endpoint #{base}")
  end

  j_msgs = Json.Array(
    messages.map(fn(p) Json.Object({"role": Json.String(p.0), "content": Json.String(p.1)}) end)
  )
  var req_map = {
    "model": Json.String(cfg.model.trim),
    "messages": j_msgs,
    "temperature": Json.float(0.1) or Json.int(0)
  }
  eff = cfg.reasoning_effort.trim
  if not eff.empty?
    req_map = req_map.set("reasoning_effort", Json.String(eff))
  end
  if cfg.max_tokens > 0
    req_map = req_map.set("max_tokens", Json.int(cfg.max_tokens))
  end

  var req = Http.post(url).within(180.seconds).json(Json.Object(req_map))
    .header("Content-Type", "application/json; charset=utf-8")
  if not key.empty?
    req = req.header("Authorization", "Bearer #{key}")
  end
  res = try Http.send(req, net).map_error(fn(e) "LLM HTTP error: #{e}" end)
  if res.status < 200 or res.status >= 300
    snip = Text.from_chars((Http.text(res) or "").chars.take(280))
    return Error("LLM HTTP #{res.status}: #{snip}")
  end
  doc = try Http.json(res).map_error(fn(e) "invalid LLM JSON: #{e}" end)
  choice0 = case doc.path("choices")
    Some(Json.Array(cs)): cs.first or Json.Object({})
    Some(_) | None: Json.Object({})
  end
  raw_c = (choice0.text_at("message.content") or "").trim
  txt = if not raw_c.empty?
    raw_c
  else
    choice0.text_at("message.reasoning_content") or
      (choice0.text_at("message.reasoning") or (choice0.text_at("message.thinking") or ""))
  end
  in_tok = doc.int_at("usage.prompt_tokens") or 0
  out_tok = doc.int_at("usage.completion_tokens") or 0
  pricing = Ai.ModelPricing(
    input_micro_usd_per_1m: cfg.price_in_micro_usd,
    output_micro_usd_per_1m: cfg.price_out_micro_usd
  )
  cost_u = Ai.estimate_cost_micro_usd(in_tok, out_tok, Some(pricing))
  Ok((txt, in_tok, out_tok, cost_u))
end

fn call_anthropic(
  cfg: StudioModels.StudioModelConfig,
  messages: List((Text, Text)),
  env: Env,
  net: Network
) : Result((Text, Int, Int, Int), Text)
  key = resolve_api_key(cfg, env)
  if key.empty?
    env_lbl = if cfg.api_key_env.trim.empty?: "ANTHROPIC_API_KEY" else: cfg.api_key_env.trim
    return Error("missing #{env_lbl} environment variable for Anthropic")
  end
  base = strip_slash(if cfg.base_url.trim.empty?: "https://api.anthropic.com" else: cfg.base_url)
  url = "#{base}/v1/messages"
  _val = try Ai.validate_endpoint_url(url).map_error(fn(e) Ai.to_text(e) end)

  var sys_parts = []
  var chat_msgs = []
  for (role, content) in messages
    if role == "system"
      sys_parts = sys_parts.append(content)
    else
      chat_msgs = chat_msgs.append(Json.Object({"role": Json.String(role), "content": Json.String(content)}))
    end
  end
  mtok = if cfg.max_tokens > 0: cfg.max_tokens else: 8192
  var obj = {
    "model": Json.String(cfg.model.trim),
    "max_tokens": Json.int(mtok),
    "temperature": Json.float(0.1) or Json.int(0),
    "messages": Json.Array(chat_msgs)
  }
  if not sys_parts.empty?
    obj = obj.set("system", Json.String(sys_parts.join("\n\n")))
  end
  req = Http.post(url).within(180.seconds).json(Json.Object(obj))
    .header("Content-Type", "application/json; charset=utf-8")
    .header("x-api-key", key)
    .header("anthropic-version", "2023-06-01")
  res = try Http.send(req, net).map_error(fn(e) "Anthropic HTTP error: #{e}" end)
  if res.status < 200 or res.status >= 300
    snip = Text.from_chars((Http.text(res) or "").chars.take(280))
    return Error("Anthropic HTTP #{res.status}: #{snip}")
  end
  doc = try Http.json(res).map_error(fn(e) "invalid Anthropic JSON: #{e}" end)
  var parts = []
  if doc.path("content") is Some(Json.Array(blocks))
    for blk in blocks
      if blk.text_at("type") == Some("text")
        if blk.text_at("text") is Some(t)
          parts = parts.append(t)
        end
      end
    end
  end
  in_tok = doc.int_at("usage.input_tokens") or 0
  out_tok = doc.int_at("usage.output_tokens") or 0
  pricing = Ai.ModelPricing(
    input_micro_usd_per_1m: cfg.price_in_micro_usd,
    output_micro_usd_per_1m: cfg.price_out_micro_usd
  )
  cost_u = Ai.estimate_cost_micro_usd(in_tok, out_tok, Some(pricing))
  Ok((parts.join("\n"), in_tok, out_tok, cost_u))
end

## Invokes the configured local or hosted provider (OpenAI-compat, Anthropic, or offline Mock).
fn call_provider(
  cfg: StudioModels.StudioModelConfig,
  messages: List((Text, Text)),
  prompt_text: Text,
  entry_file: Text,
  entry_src: Text,
  turn_idx: Int,
  env: Env,
  net: Network
) : Result((Text, Int, Int, Int), Text)
  p = cfg.provider.trim.ascii_lowercase
  if p == "mock"
    call_mock(prompt_text, entry_file, entry_src, turn_idx)
  else if p == "openai"
    call_openai(cfg, messages, env, net)
  else if p == "anthropic"
    call_anthropic(cfg, messages, env, net)
  else
    Error("unsupported provider '#{cfg.provider}'")
  end
end

fn gather_context_files(rf: ReadFiles, entry_file: Text, explicit: List(Text)) : List(
  (Text, Text)
)
  var candidates = []
  for raw in explicit
    norm = StudioModels.normalize_rel_path(raw)
    if StudioModels.is_safe_workspace_path?(norm) and not candidates.contains?(norm)
      candidates = candidates.append(norm)
    end
  end
  if candidates.empty?
    for def_p in [entry_file, "routes.mo", "frontend/src/arvo.gen.ts"]
      if rf.exists?(def_p) and not candidates.contains?(def_p)
        candidates = candidates.append(def_p)
      end
    end
  end
  var out = []
  for p in candidates.take(4)
    if rf.read_text(p) is Ok(txt)
      capped = txt.split("\n").take(250).join("\n")
      out = out.append((p, capped))
    end
  end
  out
end

fn build_system_prompt(guide_ctx: Text) : Text
  base = """
    You are Arvo Studio, an expert full-stack Mo + Arvo + React 19 + Inertia v2 + shadcn/ui builder.
    Return ONLY a JSON object (no markdown commentary outside JSON):
    {"summary": "short 1-sentence change summary", "files": [{"path": "relative/path.mo", "content": "full updated file"}]}
    Rules:
    - Preserve existing tests and contracts unless the task requires extending them.
    - Return complete updated files, never ellipses placeholders.
    - Never touch `.git`, `.arvo`, `.env`, or `node_modules`.
    """
  if guide_ctx.trim.empty?
    base
  else
    "#{base}\n\n#{guide_ctx}"
  end
end

fn apply_patches(files: Files, patches: List(StudioModels.FilePatch)) : Result(List(Text), Text)
  var written = []
  for fp in patches
    _mk = try StudioModels.ensure_parent_dir(files, fp.path)
    _w = try files.write_text(fp.path, fp.content).map_error(
      fn(e) "failed writing '#{fp.path}': #{e}" end
    )
    written = written.append(fp.path)
  end
  Ok(written)
end

fn clamp_repairs(n: Int) : Int
  if n < 0
    0
  else if n > 3
    3
  else
    n
  end
end

fn live_progress_path() : Text
  ".arvo/studio/live-progress.jsonl"
end

fn write_progress_event(
  files: Files,
  clock: Clock,
  run_id: Text,
  seq: Int,
  stage: Text,
  turn: Int,
  detail: Text
) : Unit
  ev = StudioModels.ProgressEvent(
    run_id: run_id,
    seq: seq,
    stage: stage,
    turn: turn,
    detail: detail,
    created_at: clock.now.to_text
  )
  line = "#{Json.encode(ev)}\n"
  _mk = StudioModels.ensure_parent_dir(files, live_progress_path())
  prev = if seq <= 1
    ""
  else
    case files.read_only.read_text(live_progress_path())
      Ok(s): s
      Error(_): ""
    end
  end
  _w = files.write_text(live_progress_path(), "#{prev}#{line}")
  Unit
end

## Reads the most recent live builder stage log from `.arvo/studio/live-progress.jsonl`.
fn read_progress(rf: ReadFiles) : StudioModels.ProgressOutput
  if not rf.exists?(live_progress_path())
    return StudioModels.ProgressOutput(active?: false, run_id: "", events: [])
  end
  raw = case rf.read_text(live_progress_path())
    Ok(s): s
    Error(_): return StudioModels.ProgressOutput(active?: false, run_id: "", events: [])
  end
  var events = []
  for ln in raw.split("\n").take(64)
    t = ln.trim
    continue if t.empty?
    if Json.decode[StudioModels.ProgressEvent](t.bytes) is Ok(ev)
      events = events.append(ev)
    end
  end
  if events.empty?
    return StudioModels.ProgressOutput(active?: false, run_id: "", events: [])
  end
  last_ev = events.last or StudioModels.ProgressEvent(run_id: "", seq: 0, stage: "", turn: 0, detail: "", created_at: "")
  active? = last_ev.stage != "completed" and last_ev.stage != "failed"
  StudioModels.ProgressOutput(active?: active?, run_id: last_ev.run_id, events: events)
end

## Computes fast line-capped diff summaries between `before_map` and the final contents of `after_files`.
fn compute_file_diffs(
  before_map: Map(Text, Option(Text)),
  after_files: List((Text, Text))
) : List(StudioModels.FileDiff)
  var out = []
  for (path, after_txt) in after_files.take(12)
    before_opt = (before_map.get(path) or None)
    created? = before_opt is None
    before_lines = (before_opt or "").split("\n").take(120)
    after_lines = after_txt.split("\n").take(120)

    var before_set = {}
    for ln in before_lines
      before_set = before_set.set(ln, true)
    end
    var after_set = {}
    for ln in after_lines
      after_set = after_set.set(ln, true)
    end

    var removed_lines = 0
    var added_lines = 0
    var preview_buf = ["--- a/#{path}", "+++ b/#{path}"]
    for ln in before_lines
      if after_set.get(ln) is None
        removed_lines += 1
        if preview_buf.size < 34
          preview_buf = preview_buf.append("- #{ln}")
        end
      end
    end
    for ln in after_lines
      if before_set.get(ln) is None
        added_lines += 1
        if preview_buf.size < 62
          preview_buf = preview_buf.append("+ #{ln}")
        end
      end
    end
    if preview_buf.size == 2
      preview_buf = preview_buf.append("  (no line changes)")
    end
    out = out.append(
      StudioModels.FileDiff(
        path: path,
        created?: created?,
        added_lines: added_lines,
        removed_lines: removed_lines,
        preview: preview_buf.join("\n")
      )
    )
  end
  out
end

## Executes one Studio prompt turn: grounded context -> atomic checkpoint -> edit -> verify -> bounded auto-repair.
fn run_prompt_turn(
  files: Files,
  cmd: Command,
  net: Network,
  clock: Clock,
  env: Env,
  session: StudioModels.StudioSession,
  prompt: Text,
  target_files: List(Text)
) : Result(
  (StudioModels.StudioSession, StudioModels.ChatTurn, StudioModels.ReadinessSummary),
  Text
)
  clean_prompt = prompt.trim
  return Error("prompt must not be empty") if clean_prompt.empty?

  run_id = "run_#{StudioModels.epoch_ms(clock)}"
  var ev_seq = 1
  write_progress_event(files, clock, run_id, ev_seq, "loading_guide", 0, "Loading app files and Arvo guide context")

  entry_file = StudioVerify.detect_entry_file(files.read_only)
  entry_src = case files.read_only.read_text(entry_file)
    Ok(s): s
    Error(_): ""
  end
  ws_files = StudioVerify.list_workspace_files(files.read_only)
  ctx_files = gather_context_files(files.read_only, entry_file, target_files)
  check_contracts? = files.read_only.exists?("frontend/package.json")

  is_mock? = session.config.provider.trim.ascii_lowercase == "mock"
  guide_ctx = if is_mock?: "" else: StudioVerify.load_guide_context(cmd, net, env)
  sys_prompt = build_system_prompt(guide_ctx)

  var file_blocks = []
  for (fp, fc) in ctx_files
    file_blocks = file_blocks.append("### #{fp}\n```\n#{fc}\n```")
  end
  user_msg = """
    App Entry: #{entry_file}
    Workspace Files: #{ws_files.take(40).join(", ")}

    #{file_blocks.join("\n\n")}

    User Request: #{clean_prompt}
    """

  var messages = [("system", sys_prompt), ("user", user_msg)]
  attempts_allowed = 1 + clamp_repairs(session.config.max_repairs)

  var total_in = 0
  var total_out = 0
  var total_u = 0
  var checkpoint_id = ""
  var checkpoint_created? = false
  var files_written = []
  var before_map = {}
  var last_summary = "No edits applied."
  var passed? = false
  var first_pass? = false
  var attempts = []

  var turn_idx = 1
  while turn_idx <= attempts_allowed
    ev_seq += 1
    write_progress_event(files, clock, run_id, ev_seq, "calling_model", turn_idx, "Querying #{session.config.model} (turn #{turn_idx}/#{attempts_allowed})")
    reply_tup = try call_provider(
      session.config,
      messages,
      clean_prompt,
      entry_file,
      entry_src,
      turn_idx,
      env,
      net
    )
    reply_txt = reply_tup.0
    total_in += reply_tup.1
    total_out += reply_tup.2
    total_u += reply_tup.3
    stripped_reply = strip_thinking(reply_txt).trim
    messages = messages.append(("assistant", if stripped_reply.empty?: reply_txt else: stripped_reply))

    case parse_file_patches(reply_txt, entry_file)
      Error(pe):
        attempts = attempts.append(
          StudioModels.RepairAttempt(
            turn: turn_idx,
            stage: "parse",
            passed?: false,
            error_codes: [],
            detail: pe,
            guide_applied?: false
          )
        )
        if turn_idx < attempts_allowed
          messages = messages.append(
            ("user", "Output parsing failed (#{pe}). Return ONLY JSON {\"summary\":\"...\",\"files\":[{\"path\":\"...\",\"content\":\"...\"}]}.")
          )
        end
      Ok((summary, patches)):
        last_summary = summary
        patch_paths = patches.map(fn(fp) fp.path end)
        for pth in patch_paths
          if before_map.get(pth) is None
            snap_opt = if files.read_only.exists?(pth)
              case files.read_only.read_text(pth)
                Ok(txt): Some(txt)
                Error(_): None
              end
            else
              None
            end
            before_map = before_map.set(pth, snap_opt)
          end
        end
        ev_seq += 1
        write_progress_event(files, clock, run_id, ev_seq, "patching_files", turn_idx, "Applying #{patches.size} file patch(es)")
        if not checkpoint_created?
          label_snip = Text.from_chars(clean_prompt.chars.take(48))
          cp = try StudioCheckpoints.create_checkpoint(files, clock, label_snip, patch_paths)
          checkpoint_id = cp.id
          checkpoint_created? = true
        end
        written = try apply_patches(files, patches)
        for wp in written
          if not files_written.contains?(wp)
            files_written = files_written.append(wp)
          end
        end

        ev_seq += 1
        write_progress_event(files, clock, run_id, ev_seq, "checking_mo_and_contracts", turn_idx, "Running mo check, mo test, and contracts sync")
        chk = StudioVerify.check_and_test_full(cmd, net, env, entry_file, check_contracts?)
        if chk.0
          attempts = attempts.append(
            StudioModels.RepairAttempt(
              turn: turn_idx,
              stage: "passed",
              passed?: true,
              error_codes: [],
              detail: chk.3,
              guide_applied?: false
            )
          )
          passed? = true
          first_pass? = turn_idx == 1
          break
        else
          guide_help = if turn_idx < attempts_allowed
            ev_seq += 1
            write_progress_event(files, clock, run_id, ev_seq, "explaining_errors", turn_idx, "Looking up arvo guide fixes for #{chk.2.join(",")}")
            StudioVerify.explain_errors(cmd, net, env, chk.2, chk.3)
          else
            ""
          end
          applied_g? = not guide_help.trim.empty?
          err_summary = chk.3.split("\n").take(12).join("\n")
          attempts = attempts.append(
            StudioModels.RepairAttempt(
              turn: turn_idx,
              stage: chk.1,
              passed?: false,
              error_codes: chk.2,
              detail: err_summary,
              guide_applied?: applied_g?
            )
          )
          if turn_idx < attempts_allowed
            err_clip = chk.3.split("\n").take(50).join("\n")
            guide_sec = if applied_g?: "\n### arvo guide --error Fixes\n#{guide_help}\n" else: ""
            repair_prompt = "Verification failed during `#{chk.1}`:\n```\n#{err_clip}\n```\n#{guide_sec}\nFix every error and return updated JSON {\"summary\":\"...\",\"files\":[...]}."
            messages = messages.append(("user", repair_prompt))
          end
        end
    end
    turn_idx += 1
  end

  var after_pairs = []
  for wp in files_written
    after_txt = case files.read_only.read_text(wp)
      Ok(t): t
      Error(_): ""
    end
    after_pairs = after_pairs.append((wp, after_txt))
  end
  diffs = compute_file_diffs(before_map, after_pairs)

  ev_seq += 1
  final_stage = if passed?: "completed" else: "failed"
  write_progress_event(files, clock, run_id, ev_seq, final_stage, attempts.size, last_summary)

  turn_record = StudioModels.ChatTurn(
    id: "turn_#{StudioModels.epoch_ms(clock)}_#{session.history.size + 1}",
    created_at: clock.now.to_text,
    prompt: clean_prompt,
    summary: last_summary,
    provider: session.config.provider,
    model: session.config.model,
    passed?: passed?,
    first_pass?: first_pass?,
    turns: attempts.size,
    input_tokens: total_in,
    output_tokens: total_out,
    micro_usd: total_u,
    checkpoint_id: checkpoint_id,
    files_written: files_written,
    attempts: attempts,
    diffs: Some(diffs)
  )
  prov_l = session.config.provider.trim.ascii_lowercase
  url_l = session.config.base_url.trim.ascii_lowercase
  local_now? = prov_l == "mock" or
    url_l.starts_with?("http://127.0.0.1") or
    url_l.starts_with?("http://localhost")
  next_spend = StudioModels.SpendTotals(
    input_tokens: session.spend.input_tokens + total_in,
    output_tokens: session.spend.output_tokens + total_out,
    micro_usd: session.spend.micro_usd + total_u,
    requests: session.spend.requests + attempts.size,
    local_only?: session.spend.local_only? and local_now?
  )
  next_history = session.history.append(turn_record)
  next_session = StudioModels.StudioSession(
    config: session.config,
    spend: next_spend,
    history: next_history,
    last_preview: session.last_preview
  )
  _sv = try StudioModels.save_session(files, next_session)
  readiness = StudioVerify.read_readiness(files.read_only)
  Ok((next_session, turn_record, readiness))
end

test "StudioEngine strips <think> traces, parses JSON/fenced patches, and auto-heals via arvo guide"
  raw_think = "<think>\n```mo\nmodule BadDecoy\n```\n</think>\n{\"summary\":\"Update entry\",\"files\":[{\"path\":\"main.mo\",\"content\":\"module Main\\n\"}]}"
  assert parse_file_patches(raw_think, "main.mo") is Ok((sum1, p1)) and
    sum1 == "Update entry" and
    (p1.first or stop "p1").path == "main.mo"

  raw_stray = "scratch\n</think>\n```mo path=routes.mo\nmodule Routes\n```\n"
  assert parse_file_patches(raw_stray, "main.mo") is Ok((_, p2)) and
    (p2.first or stop "p2").path == "routes.mo"

  assert parse_file_patches("{\"summary\":\"bad\",\"files\":[{\"path\":\"../oops.mo\",\"content\":\"x\"}]}", "main.mo") is
    Error(_)

  files = Files.in_memory({
    "arvo.toml": "[app]\nname = \"starter\"\nentry = \"main.mo\"\n",
    "main.mo": "module Main\nfn ok() : Int\n  1\nend\n"
  })
  t0 = Time.parse("2026-11-29T00:00:00Z") or stop "t0"
  clock = Clock.fixed(t0)

  ok_src = "module Main\n# arvo-studio: trigger-heal please\nfn ok() : Int\n  1\nend\n"
  turn2_patch = Json.Object({
    "summary": Json.String("Turn 2 healed"),
    "files": Json.Array([
      Json.Object({"path": Json.String("main.mo"), "content": Json.String(ok_src)})
    ])
  }).to_text
  turn2_content = "<think>\n```mo\nmodule Scratch\n```\n</think>\n#{turn2_patch}"
  turn1_body = Json.Object({
    "choices": Json.Array([
      Json.Object({"message": Json.Object({"content": Json.String("<think>thinking only...</think>")})})
    ]),
    "usage": Json.Object({"prompt_tokens": Json.int(100), "completion_tokens": Json.int(50)})
  }).to_text
  turn2_body = Json.Object({
    "choices": Json.Array([
      Json.Object({
        "message": Json.Object({
          "content": Json.String(""),
          "reasoning_content": Json.String(turn2_content)
        })
      })
    ]),
    "usage": Json.Object({"prompt_tokens": Json.int(140), "completion_tokens": Json.int(60)})
  }).to_text

  net = Network.fake_scripted([
    (
      "POST",
      "http://127.0.0.1:11434/v1/chat/completions",
      [
        Network.Respond(response: Http.Response(status: 200, headers: [], body: turn1_body.bytes)),
        Network.Respond(response: Http.Response(status: 200, headers: [], body: turn2_body.bytes))
      ]
    )
  ]).allow_hosts(["127.0.0.1"])

  cmd_pass = Command.fake(
    Command.replies([
      (Command.spec("mo", ["guide"]), Command.ok_output("# Mo Guide\n")),
      (Command.spec("arvo", ["guide"]), Command.ok_output("# Arvo Guide\n")),
      (Command.spec("mo", ["check", "main.mo"]), Command.ok_output("")),
      (Command.spec("mo", ["test", "--json", "main.mo"]), Command.ok_output("{\"record\":\"totals\",\"passed\":1,\"failed\":0,\"stopped\":0,\"errors\":0}\n"))
    ])
  )

  sess0 = StudioModels.default_session()
  res = run_prompt_turn(files, cmd_pass, net, clock, Env.of({}), sess0, "apply edit please", ["main.mo"])
  assert res is Ok((sess1, turn1, _rd))
  assert sess1.spend.input_tokens == 240 and sess1.spend.output_tokens == 110 and sess1.spend.local_only?
  assert turn1.passed? and not turn1.first_pass? and turn1.turns == 2
  assert not turn1.checkpoint_id.empty?
  assert turn1.diffs is Some(ds) and not ds.empty?
  assert read_progress(files.read_only).events.size >= 4
  assert files.read_text("main.mo") == Ok(ok_src)

  # Undo must restore original pre-edit main.mo cleanly
  assert StudioCheckpoints.restore_checkpoint(files, turn1.checkpoint_id) is Ok(_)
  assert files.read_text("main.mo") == Ok("module Main\nfn ok() : Int\n  1\nend\n")

  # Sub-check B: E0093 mo check failure triggers `arvo guide --error E0093` injection
  var cfg_b = StudioModels.default_model_config()
  cfg_b.max_repairs = 1
  sess_b0 = StudioModels.StudioSession(config: cfg_b, spend: sess0.spend, history: [], last_preview: None)
  net_b = Network.fake_scripted([
    (
      "POST",
      "http://127.0.0.1:11434/v1/chat/completions",
      [
        Network.Respond(response: Http.Response(status: 200, headers: [], body: Json.Object({
          "choices": Json.Array([Json.Object({"message": Json.Object({"content": Json.String(turn2_patch)})})]),
          "usage": Json.Object({"prompt_tokens": Json.int(50), "completion_tokens": Json.int(25)})
        }).to_text.bytes)),
        Network.Respond(response: Http.Response(status: 200, headers: [], body: Json.Object({
          "choices": Json.Array([Json.Object({"message": Json.Object({"content": Json.String(turn2_patch)})})]),
          "usage": Json.Object({"prompt_tokens": Json.int(50), "completion_tokens": Json.int(25)})
        }).to_text.bytes))
      ]
    )
  ]).allow_hosts(["127.0.0.1"])
  cmd_fail = Command.fake(
    Command.replies([
      (Command.spec("mo", ["guide"]), Command.ok_output("# Mo Guide\n")),
      (Command.spec("arvo", ["guide"]), Command.ok_output("# Arvo Guide\n")),
      (Command.spec("mo", ["check", "main.mo"]), Command.output(1, "", "error E0093: unused import")),
      (Command.spec("mo", ["fix", "main.mo"]), Command.output(1, "", "manual fix")),
      (Command.spec("arvo", ["guide", "--error", "E0093"]), Command.ok_output("Remove unused import."))
    ])
  )
  assert run_prompt_turn(files, cmd_fail, net_b, clock, Env.of({}), sess_b0, "edit", ["main.mo"]) is
    Ok((_, turn_b, _))
  assert not turn_b.passed? and turn_b.turns == 2
  assert (turn_b.attempts.first or stop "a0").error_codes == ["E0093"]
  assert (turn_b.attempts.first or stop "a0b").guide_applied?
end
