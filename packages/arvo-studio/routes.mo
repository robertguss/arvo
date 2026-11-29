## HTTP/Inertia route handlers and typed contracts for Arvo Studio v0.2.
module Routes
expose contracts,
home,
favicon,
healthz,
stream_events,
get_state,
get_progress,
get_inspector,
get_file,
save_file,
save_config,
post_prompt,
post_verify,
post_preview,
post_restore,
post_gen,
post_blueprint,
post_deploy,
get_dossier
use Api
use Arvo.Ai
use Arvo.Health
use Arvo.Inertia
use Arvo.Seo
use Arvo.Sse
use Command
use Json
use StudioCheckpoints
use StudioEngine
use StudioModels
use StudioVerify

## Emits `StudioPage` and JSON API route contracts for `arvo contracts` -> `arvo.gen.ts`.
fn contracts() : Inertia.AppContractManifest
  pages = [
    Inertia.page_contract[StudioModels.StudioPageProps, StudioModels.StudioSharedProps](
      "Studio",
      ["/"],
      Inertia.Of,
      Inertia.Of
    )
  ]
  routes = [
    Inertia.route_contract[StudioModels.EmptyInput, StudioModels.WorkspaceState, StudioModels.StudioError](
      "studio.state",
      "GET",
      "/api/studio/state",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.EmptyInput, StudioModels.FileContentOutput, StudioModels.StudioError](
      "studio.file.get",
      "GET",
      "/api/studio/file",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.SaveFileInput, StudioModels.SaveFileOutput, StudioModels.StudioError](
      "studio.file.save",
      "POST",
      "/api/studio/file",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.SaveConfigInput, StudioModels.StudioSession, StudioModels.StudioError](
      "studio.config.save",
      "POST",
      "/api/studio/config",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.PromptInput, StudioModels.StudioPromptOutput, StudioModels.StudioError](
      "studio.prompt",
      "POST",
      "/api/studio/prompt",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.VerifyInput, StudioModels.VerifyOutput, StudioModels.StudioError](
      "studio.verify",
      "POST",
      "/api/studio/verify",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.PreviewInput, StudioModels.PreviewResult, StudioModels.StudioError](
      "studio.preview",
      "POST",
      "/api/studio/preview",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.RestoreInput, StudioModels.RestoreOutput, StudioModels.StudioError](
      "studio.restore",
      "POST",
      "/api/studio/restore",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.EmptyInput, StudioModels.DossierOutput, StudioModels.StudioError](
      "studio.dossier",
      "GET",
      "/api/studio/dossier",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.EmptyInput, StudioModels.ProgressOutput, StudioModels.StudioError](
      "studio.progress",
      "GET",
      "/api/studio/progress",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.EmptyInput, StudioModels.InspectorSnapshot, StudioModels.StudioError](
      "studio.inspector",
      "GET",
      "/api/studio/inspector",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.GenInput, StudioModels.GenOutput, StudioModels.StudioError](
      "studio.gen",
      "POST",
      "/api/studio/gen",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.BlueprintScaffoldInput, StudioModels.BlueprintScaffoldOutput, StudioModels.StudioError](
      "studio.blueprint",
      "POST",
      "/api/studio/blueprint",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    ),
    Inertia.route_contract[StudioModels.DeployActionInput, StudioModels.DeployActionOutput, StudioModels.StudioError](
      "studio.deploy",
      "POST",
      "/api/studio/deploy",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    )
  ]
  Inertia.AppContractManifest(pages: pages, routes: routes)
end

fn build_workspace_state(rf: ReadFiles, env: Env) : StudioModels.WorkspaceState
  app_name = StudioVerify.detect_app_name(rf, env)
  entry_file = StudioVerify.detect_entry_file(rf)
  has_fe? = rf.exists?("frontend/package.json")
  files = StudioVerify.list_workspace_files(rf)
  session = StudioModels.load_session(rf)
  presets = StudioModels.default_presets()
  blueprints = StudioModels.default_blueprints()
  readiness = StudioVerify.read_readiness(rf)
  checkpoints = StudioCheckpoints.list_checkpoints(rf)
  StudioModels.WorkspaceState(
    app_name: app_name,
    entry_file: entry_file,
    has_frontend?: has_fe?,
    files: files,
    session: session,
    presets: presets,
    blueprints: blueprints,
    readiness: readiness,
    checkpoints: checkpoints
  )
end

fn resolve_inertia_config(rf: ReadFiles, env: Env, app_name: Text) : Inertia.InertiaConfig
  seo = Seo.meta("Arvo Studio — #{app_name}")
    .with_description("Local-first Arvo Studio workspace with automated verification and 1-click undo.")
  head = Seo.render_head_tags(seo)
  case env.get("VITE_DEV_URL")
    Some(vurl) if not vurl.trim.empty?:
      Inertia.dev_config(seo.title, vurl.trim, "src/main.tsx", head)
    Some(_) | None:
      fallback = Inertia.InertiaConfig(
        app_title: seo.title,
        version: "0.7.0",
        vite_dev_url: None,
        entry_js: "/assets/main.js",
        entry_css: ["/assets/main.css"],
        head_extra: head
      )
      case rf.read_bytes(".arvo/studio/public/manifest.json")
        Ok(mbytes):
          case Inertia.config_from_manifest(seo.title, mbytes, "src/main.tsx", head)
            Ok(c): c
            Error(_): fallback
          end
        Error(_): fallback
      end
  end
end

## Renders the Inertia v2 `Studio` workbench shell with hydrated workspace state.
fn home(req: Api.Request, rf: ReadFiles, env: Env) : Result(Api.Response, StudioModels.StudioError)
  ws = build_workspace_state(rf, env)
  cfg = resolve_inertia_config(rf, env, ws.app_name)
  props = StudioModels.StudioPageProps(initial_state: ws)
  shared = StudioModels.StudioSharedProps(app_name: ws.app_name, version: "0.7.0")
  Ok(Inertia.render_page(req, cfg, "Studio", props, shared))
end

## Silences default browser `/favicon.ico` requests with a cached 204 response.
fn favicon(_req: Api.Request) : Result(Api.Response, StudioModels.StudioError)
  Ok(Api.Response(status: 204, headers: [("Cache-Control", "public, max-age=86400")], body: "".bytes))
end

## Liveness endpoint used by `arvo studio` and smoke checks.
fn healthz(clock: Clock) : Result(Api.Response, StudioModels.StudioError)
  Ok(Health.liveness_response(clock))
end

## Returns full current `WorkspaceState` JSON.
fn get_state(rf: ReadFiles, env: Env) : Result(Api.Response, StudioModels.StudioError)
  Ok(Api.json_response(200, build_workspace_state(rf, env)))
end

## Reads a single workspace file by `?path=...` query parameter.
fn get_file(req: Api.Request, rf: ReadFiles) : Result(Api.Response, StudioModels.StudioError)
  raw_path = case Api.query_param(req, "path")
    Some(p): p
    None: return Error(StudioModels.BadRequest(reason: "missing required `path` query parameter"))
  end
  norm = StudioModels.normalize_rel_path(raw_path)
  if not StudioModels.is_safe_workspace_path?(norm)
    return Error(StudioModels.Forbidden(reason: "refusing access to unsafe path '#{raw_path}'"))
  end
  if not rf.exists?(norm)
    return Error(StudioModels.MissingPath(reason: "file '#{norm}' not found"))
  end
  content = try rf.read_text(norm).map_error(
    fn(e) StudioModels.ServerError(reason: "failed reading '#{norm}': #{e}") end
  )
  Ok(Api.json_response(200, StudioModels.FileContentOutput(path: norm, content: content)))
end

## Saves manual edits from the Studio file editor after taking an atomic undo checkpoint.
fn save_file(
  body: StudioModels.SaveFileInput,
  files: Files,
  clock: Clock
) : Result(Api.Response, StudioModels.StudioError)
  norm = StudioModels.normalize_rel_path(body.path)
  if not StudioModels.is_safe_workspace_path?(norm)
    return Error(StudioModels.Forbidden(reason: "refusing write to unsafe path '#{body.path}'"))
  end
  lbl = case body.label
    Some(l) if not l.trim.empty?: l.trim
    Some(_) | None: "Manual save: #{norm}"
  end
  cp = try StudioCheckpoints.create_checkpoint(files, clock, lbl, [norm])
    .map_error(fn(e) StudioModels.ServerError(reason: e) end)
  _mk = try StudioModels.ensure_parent_dir(files, norm)
    .map_error(fn(e) StudioModels.ServerError(reason: e) end)
  _w = try files.write_text(norm, body.content)
    .map_error(fn(e) StudioModels.ServerError(reason: "failed saving '#{norm}': #{e}") end)
  rd = StudioVerify.read_readiness(files.read_only)
  Ok(Api.json_response(200, StudioModels.SaveFileOutput(path: norm, checkpoint: cp, readiness: rd)))
end

## Saves active model provider settings into `.arvo/studio/session.json` without storing API keys.
fn save_config(
  body: StudioModels.SaveConfigInput,
  files: Files
) : Result(Api.Response, StudioModels.StudioError)
  prov = body.provider.trim.ascii_lowercase
  if prov != "openai" and prov != "anthropic" and prov != "mock"
    return Error(StudioModels.BadRequest(reason: "unsupported provider '#{body.provider}'"))
  end
  mdl = body.model.trim
  if mdl.empty?
    return Error(StudioModels.BadRequest(reason: "model must not be empty"))
  end
  burl = body.base_url.trim
  if prov != "mock"
    _v = try Ai.validate_endpoint_url(burl)
      .map_error(fn(e) StudioModels.BadRequest(reason: Ai.to_text(e)) end)
  end
  eff = (body.reasoning_effort or "").trim
  if eff != "" and eff != "none" and eff != "low" and eff != "medium" and eff != "high" and
    eff != "max"
    return Error(StudioModels.BadRequest(reason: "invalid reasoning_effort '#{eff}'"))
  end

  cur = StudioModels.load_session(files.read_only)
  max_rep = case body.max_repairs
    Some(n): if n < 0: 0 else if n > 3: 3 else: n
    None: cur.config.max_repairs
  end
  max_tok = case body.max_tokens
    Some(n): if n <= 0: 4096 else: n
    None: cur.config.max_tokens
  end
  next_cfg = StudioModels.StudioModelConfig(
    provider: prov,
    base_url: if burl.empty? and prov == "anthropic": "https://api.anthropic.com" else: burl,
    model: mdl,
    reasoning_effort: eff,
    api_key_env: (body.api_key_env or "").trim,
    price_in_micro_usd: body.price_in_micro_usd or 0,
    price_out_micro_usd: body.price_out_micro_usd or 0,
    max_repairs: max_rep,
    max_tokens: max_tok
  )
  next_sess = StudioModels.StudioSession(
    config: next_cfg,
    spend: cur.spend,
    history: cur.history,
    last_preview: cur.last_preview
  )
  _sv = try StudioModels.save_session(files, next_sess)
    .map_error(fn(e) StudioModels.ServerError(reason: e) end)
  Ok(Api.json_response(200, next_sess))
end

## Executes a prompt-edit-verify-repair turn with automatic pre-edit checkpointing.
fn post_prompt(
  body: StudioModels.PromptInput,
  files: Files,
  cmd: Command,
  net: Network,
  clock: Clock,
  env: Env
) : Result(Api.Response, StudioModels.StudioError)
  sess = StudioModels.load_session(files.read_only)
  targets = body.target_files or []
  res = try StudioEngine.run_prompt_turn(
    files,
    cmd,
    net,
    clock,
    env,
    sess,
    body.prompt,
    targets
  ).map_error(fn(e) StudioModels.BadRequest(reason: e) end)
  out = StudioModels.StudioPromptOutput(
    turn: res.1,
    session: res.0,
    readiness: res.2,
    checkpoints: StudioCheckpoints.list_checkpoints(files.read_only),
    files: StudioVerify.list_workspace_files(files.read_only)
  )
  resp = Sse.publish_json(
    Api.json_response(200, out),
    "studio:workspace",
    "turn.completed",
    Json.Object({"turn_id": Json.String(res.1.id), "passed": Json.Boolean(res.1.passed?)})
  )
  Ok(resp)
end

## Runs `arvo verify --tier <fast|feature|full>` + `arvo dossier` and returns updated readiness tiles.
fn post_verify(
  body: StudioModels.VerifyInput,
  files: Files,
  cmd: Command,
  net: Network,
  env: Env
) : Result(Api.Response, StudioModels.StudioError)
  res = try StudioVerify.run_verify_tier(files, cmd, net, env, body.tier)
    .map_error(fn(e) StudioModels.BadRequest(reason: e) end)
  out = StudioModels.VerifyOutput(tier: body.tier.trim.ascii_lowercase, readiness: res.0, log: res.1)
  resp = Sse.publish_json(
    Api.json_response(200, out),
    "studio:workspace",
    "verify.completed",
    Json.Object({"tier": Json.String(body.tier.trim.ascii_lowercase), "ready": Json.int(res.0.ready_count)})
  )
  Ok(resp)
end

## Captures desktop & mobile MoBrowse screenshots of the target app route.
fn post_preview(
  body: StudioModels.PreviewInput,
  files: Files,
  cmd: Command,
  net: Network,
  clock: Clock,
  env: Env
) : Result(Api.Response, StudioModels.StudioError)
  req_path = if body.path.trim.empty?: "/" else: body.path.trim
  pv = try StudioVerify.run_mobrowse_preview(files, cmd, net, clock, env, req_path)
    .map_error(fn(e) StudioModels.ServerError(reason: e) end)
  cur = StudioModels.load_session(files.read_only)
  next_sess = StudioModels.StudioSession(
    config: cur.config,
    spend: cur.spend,
    history: cur.history,
    last_preview: Some(pv)
  )
  _sv = StudioModels.save_session(files, next_sess)
  resp = Sse.publish_json(
    Api.json_response(200, pv),
    "studio:workspace",
    "preview.completed",
    Json.Object({"path": Json.String(pv.path), "ok": Json.Boolean(pv.ok?)})
  )
  Ok(resp)
end

## Restores a saved workspace checkpoint (1-click undo) and refreshes readiness tiles.
fn post_restore(
  body: StudioModels.RestoreInput,
  files: Files,
  _cmd: Command,
  _env: Env
) : Result(Api.Response, StudioModels.StudioError)
  restored = try StudioCheckpoints.restore_checkpoint(files, body.checkpoint_id)
    .map_error(fn(e) StudioModels.BadRequest(reason: e) end)
  out = StudioModels.RestoreOutput(
    restored: restored,
    files: StudioVerify.list_workspace_files(files.read_only),
    checkpoints: StudioCheckpoints.list_checkpoints(files.read_only),
    readiness: StudioVerify.read_readiness(files.read_only)
  )
  resp = Sse.publish_json(
    Api.json_response(200, out),
    "studio:workspace",
    "restore.completed",
    Json.Object({"checkpoint_id": Json.String(restored.id)})
  )
  Ok(resp)
end

## Streams live Studio workspace & builder stage events over `Arvo.Sse.stream`.
fn stream_events(req: Api.Request, rf: ReadFiles) : Result(Api.Response, StudioModels.StudioError)
  prog = StudioEngine.read_progress(rf)
  init_events = if prog.events.empty?
    [
      Sse.json_event(
        Some("0"),
        "studio.connected",
        Json.Object({"status": Json.String("ready")})
      )
    ]
  else
    prog.events.map(fn(ev)
      Sse.json_event(Some("#{ev.seq}"), "studio.progress", ev.to_json)
    end)
  end
  Ok(Sse.stream(["studio:workspace"], Sse.last_event_id(req), Some(1500), init_events))
end

## Returns the active/latest builder stage progress log (`GET /api/studio/progress`).
fn get_progress(rf: ReadFiles) : Result(Api.Response, StudioModels.StudioError)
  Ok(Api.json_response(200, StudioEngine.read_progress(rf)))
end

## Returns `.feature.md` specs plus read-only SQLite/MoDB tables, approvals, and Git status.
fn get_inspector(rf: ReadFiles, cmd: Command, net: Network, env: Env) : Result(Api.Response, StudioModels.StudioError)
  Ok(Api.json_response(200, StudioVerify.inspect_workspace(rf, cmd, net, env)))
end

## Runs `arvo gen <kind> <Name> [fields...] --db <db>` with pre-edit checkpointing.
fn post_gen(
  body: StudioModels.GenInput,
  files: Files,
  cmd: Command,
  net: Network,
  clock: Clock,
  env: Env
) : Result(Api.Response, StudioModels.StudioError)
  out = try StudioVerify.run_gen_action(files, cmd, net, clock, env, body)
    .map_error(fn(e) StudioModels.BadRequest(reason: e) end)
  resp = Sse.publish_json(
    Api.json_response(200, out),
    "studio:workspace",
    "gen.completed",
    Json.Object({"kind": Json.String(body.kind), "name": Json.String(body.name)})
  )
  Ok(resp)
end

## Scaffolds a verified Business-in-a-Box blueprint under `target_dir` (`arvo new --blueprint`).
fn post_blueprint(
  body: StudioModels.BlueprintScaffoldInput,
  files: Files,
  cmd: Command,
  net: Network,
  env: Env
) : Result(Api.Response, StudioModels.StudioError)
  out = try StudioVerify.run_blueprint_scaffold(files, cmd, net, env, body)
    .map_error(fn(e) StudioModels.BadRequest(reason: e) end)
  resp = Sse.publish_json(
    Api.json_response(200, out),
    "studio:workspace",
    "blueprint.created",
    Json.Object({"blueprint": Json.String(out.blueprint), "target_path": Json.String(out.target_path)})
  )
  Ok(resp)
end

## Runs `arvo build` / `arvo deploy` actions with readiness enforcement before shipping.
fn post_deploy(
  body: StudioModels.DeployActionInput,
  files: Files,
  cmd: Command,
  net: Network,
  clock: Clock,
  env: Env
) : Result(Api.Response, StudioModels.StudioError)
  rd = StudioVerify.read_readiness(files.read_only)
  out = try StudioVerify.run_deploy_action(files, cmd, net, clock, env, rd, body)
    .map_error(fn(e) StudioModels.BadRequest(reason: e) end)
  resp = Sse.publish_json(
    Api.json_response(200, out),
    "studio:workspace",
    "deploy.completed",
    Json.Object({"mode": Json.String(out.mode), "ok": Json.Boolean(out.ok?)})
  )
  Ok(resp)
end

## Returns rendered Verification Dossier HTML or JSON status (`?format=html` serves full HTML).
fn get_dossier(
  req: Api.Request,
  files: Files,
  cmd: Command,
  net: Network,
  env: Env
) : Result(Api.Response, StudioModels.StudioError)
  dpath = ".arvo/dossier/index.html"
  if not files.read_only.exists?(dpath) and files.read_only.exists?(".arvo/dossier/verify.jsonl")
    _v = StudioVerify.run_verify_tier(files, cmd, net, env, "fast")
  end
  exists? = files.read_only.exists?(dpath)
  html = if exists?
    case files.read_only.read_text(dpath)
      Ok(s): s
      Error(_): ""
    end
  else
    ""
  end
  if Api.query_param(req, "format") == Some("html")
    if exists?
      Ok(Api.html_response(200, html))
    else
      Ok(
        Api.html_response(
          200,
          "<html><body><h2>No Dossier Yet</h2><p>Run Verify in Arvo Studio first.</p></body></html>"
        )
      )
    end
  else
    Ok(Api.json_response(200, StudioModels.DossierOutput(exists?: exists?, html_path: dpath, html: html)))
  end
end
