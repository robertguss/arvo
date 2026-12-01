## `arvo mcp` stdio JSON-RPC 2.0 development server exposing tools (`arvo.status`,
## `arvo.contracts`, `arvo.verify`, `arvo.gen`, `arvo.doctor`, `arvo.eval`,
## `arvo.guide`, `arvo.explain_error`) and live guide/project resources for coding agents.
module McpCmd
expose McpArgs(..),
mcp_usage,
parse_mcp_args,
server_info,
tool_defs,
resource_defs,
handle_stdio_line,
run_mcp_stdio,
run_mcp_cmd
use Api
use Arvo.Inertia
use Arvo.Mcp
use Codegen
use Command
use Config
use DoctorCmd
use EvalCmd
use GenCmd
use GuideCmd
use Json

## Parsed CLI flags for `arvo mcp`.
struct McpArgs
  help?: Bool
end

## Usage text for `arvo mcp`.
fn mcp_usage() : Text
  """
    usage: arvo mcp [--app DIR] [--help]

    Starts a newline-delimited JSON-RPC 2.0 MCP server over stdin/stdout exposing
    Arvo development tools and project resources to coding agents.

    Tools:
      arvo.status         Read arvo.toml, latest verification status, and eval report state
      arvo.contracts      Extract PageContracts and sync/check TypeScript definitions
      arvo.verify         Run `arvo verify` (tier: fast|feature|full) and return JSON output
      arvo.gen            Generate vertical slices (resource|auth|page|job|mcp-tool|ai-agent|approval-action)
      arvo.doctor         Run project readiness and security hygiene checks
      arvo.eval           Run deterministic Arvo.Testing.Eval AI eval suites
      arvo.guide          Read the embedded Arvo agent guide, topic slice, or full reference
      arvo.explain_error  Explain Mo/Arvo compiler & verification errors with exact fixes

    Resources:
      arvo://guide
      arvo://guide/reference
      arvo://project/config
      arvo://project/agents
      arvo://project/contracts
      arvo://project/dossier
    """
end

## Parses arguments after `arvo mcp`.
fn parse_mcp_args(rest: List(Text)) : Result(McpArgs, Text)
  for a in rest
    if a == "--help" or a == "-h"
      return Ok(McpArgs(help?: true))
    else
      return Error("unknown argument '#{a}' for `arvo mcp`. Run `arvo mcp --help`.")
    end
  end
  Ok(McpArgs(help?: false))
end

## Server metadata advertised in MCP `initialize`.
fn server_info() : Mcp.ServerInfo
  Mcp.ServerInfo(
    name: "arvo-dev-mcp",
    version: "0.7.1",
    protocol_version: Mcp.default_protocol_version,
    instructions: Some(
      "Read arvo://guide (or call arvo.guide), use arvo.status, arvo.contracts, arvo.verify, arvo.gen, arvo.doctor, and arvo.eval instead of guessing routes or editing generated files manually, and call arvo.explain_error on compiler diagnostics."
    )
  )
end

fn obj_schema(props: Map(Text, Json), required: List(Text)) : Json
  Json.Object({
    "type": Json.String("object"),
    "properties": Json.Object(props),
    "required": Json.Array(required.map(fn(r) Json.String(r) end))
  })
end

## MCP tool catalog exposed by `arvo mcp`.
fn tool_defs() : List(Mcp.ToolDef)
  [
    Mcp.tool(
      "arvo.status",
      "Inspect arvo.toml config, latest verify.jsonl summary, and eval-report.json.",
      obj_schema({}, [])
    ).with_read_only(true).with_destructive(false).with_idempotent(true).with_open_world(false),
    Mcp.tool(
      "arvo.contracts",
      "Extract typed PageContracts from the app entry and regenerate or check arvo.gen.ts.",
      obj_schema(
        {"check": Json.Object({"type": Json.String("boolean"), "description": Json.String("Only check for drift without overwriting")})},
        []
      )
    ).with_read_only(false).with_destructive(false).with_idempotent(true).with_open_world(false),
    Mcp.tool(
      "arvo.verify",
      "Run `arvo verify --tier <fast|feature|full> --json` for this app.",
      obj_schema(
        {"tier": Json.Object({"type": Json.String("string"), "enum": Json.Array([Json.String("fast"), Json.String("feature"), Json.String("full")])})},
        []
      )
    ).with_read_only(true).with_destructive(false).with_idempotent(true).with_open_world(false),
    Mcp.tool(
      "arvo.gen",
      "Scaffold an Arvo resource, page, job, auth preset, mcp-tool, ai-agent, or approval-action.",
      obj_schema(
        {
          "kind": Json.Object({"type": Json.String("string")}),
          "name": Json.Object({"type": Json.String("string")}),
          "fields": Json.Object({"type": Json.String("array"), "items": Json.Object({"type": Json.String("string")})}),
          "db": Json.Object({"type": Json.String("string")}),
          "dry_run": Json.Object({"type": Json.String("boolean")}),
          "force": Json.Object({"type": Json.String("boolean")})
        },
        ["kind", "name"]
      )
    ).with_read_only(false).with_destructive(false).with_idempotent(false).with_open_world(false),
    Mcp.tool(
      "arvo.doctor",
      "Run `arvo doctor --json` readiness, secret hygiene, and `mo check` diagnostics.",
      obj_schema(
        {
          "prod": Json.Object({"type": Json.String("boolean")}),
          "no_mo_check": Json.Object({"type": Json.String("boolean")})
        },
        []
      )
    ).with_read_only(true).with_destructive(false).with_idempotent(true).with_open_world(false),
    Mcp.tool(
      "arvo.eval",
      "Run `arvo eval --json` on deterministic AI eval suites.",
      obj_schema(
        {"suite": Json.Object({"type": Json.String("string")})},
        []
      )
    ).with_read_only(true).with_destructive(false).with_idempotent(true).with_open_world(false),
    Mcp.tool(
      "arvo.guide",
      "Read the embedded Arvo agent guide, focused topic section (`web|auth|data|ai|billing|testing|errors`), section list, or full reference.",
      obj_schema(
        {
          "section": Json.Object({"type": Json.String("string")}),
          "reference": Json.Object({"type": Json.String("boolean")}),
          "list": Json.Object({"type": Json.String("boolean")})
        },
        []
      )
    ).with_read_only(true).with_destructive(false).with_idempotent(true).with_open_world(false),
    Mcp.tool(
      "arvo.explain_error",
      "Explain a Mo or Arvo compiler/CLI/contract error code or pasted diagnostic with exact fixes.",
      obj_schema(
        {"error": Json.Object({"type": Json.String("string")})},
        ["error"]
      )
    ).with_read_only(true).with_destructive(false).with_idempotent(true).with_open_world(false)
  ]
end

## MCP resource catalog exposed by `arvo mcp`.
fn resource_defs() : List(Mcp.ResourceDef)
  [
    Mcp.ResourceDef(
      uri: "arvo://guide",
      name: "Arvo Agent Guide",
      description: "Compact embedded Arvo agent guide (companion to `mo guide`)",
      mime_type: "text/markdown"
    ),
    Mcp.ResourceDef(
      uri: "arvo://guide/reference",
      name: "Arvo Full Reference Guide",
      description: "Complete Arvo agent playbook, all topic sections, and module catalog",
      mime_type: "text/markdown"
    ),
    Mcp.ResourceDef(
      uri: "arvo://project/config",
      name: "arvo.toml",
      description: "Project Arvo manifest and testing configuration",
      mime_type: "text/plain"
    ),
    Mcp.ResourceDef(
      uri: "arvo://project/agents",
      name: "AGENTS.md",
      description: "Coding-agent handbook for this Arvo application",
      mime_type: "text/markdown"
    ),
    Mcp.ResourceDef(
      uri: "arvo://project/contracts",
      name: "arvo.gen.ts",
      description: "Generated TypeScript contracts derived from Mo Json.schema[T]()",
      mime_type: "text/typescript"
    ),
    Mcp.ResourceDef(
      uri: "arvo://project/dossier",
      name: "Verification Dossier",
      description: "Latest verify.jsonl, decisions.tsv, and eval-report.json",
      mime_type: "application/json"
    )
  ]
end

fn parse_json_or_raw(raw: Text) : Json
  case Json.parse(raw)
    Ok(j): j
    Error(_): Json.String(raw)
  end
end

fn parse_json_or_null(raw: Text) : Json
  case Json.parse(raw)
    Ok(j): j
    Error(_): Json.Null
  end
end

fn read_text_or_empty(rf: ReadFiles, path: Text) : Text
  case rf.read_text(path)
    Ok(s): s
    Error(_): ""
  end
end

fn bool_at_opt(obj: Json, key: Text) : Bool
  case obj.path(key)
    Some(Json.Boolean(b)): b
    Some(_) | None: false
  end
end

fn text_list_at_opt(obj: Json, key: Text) : List(Text)
  case obj.path(key)
    Some(Json.Array(items)):
      var out = []
      for it in items
        if it is Json.String(s)
          out = out.append(s)
        end
      end
      out
    Some(_) | None: []
  end
end

fn join_rel(base: Text, child: Text) : Text
  if base == "." or base.trim.empty?
    child
  else
    b = base.drop_suffix("/") or base
    c = child.drop_prefix("/") or child
    "#{b}/#{c}"
  end
end

fn last_non_empty_line(raw: Text) : Option(Text)
  var last = None
  for ln in raw.lines
    t = ln.trim
    if not t.empty?
      last = Some(t)
    end
  end
  last
end

fn call_status(app_dir: Text, files: Files) : (Bool, Text, Json)
  rf = files.read_only
  has_toml? = rf.exists?("arvo.toml")
  has_agents? = rf.exists?("AGENTS.md")
  cfg_json = case Config.load(rf)
    Ok(c): Json.Object({
      "entry": Json.String(c.entry),
      "frontend_dir": Json.String(c.frontend_dir),
      "contracts_out": Json.String(c.contracts_out),
      "features_dir": Json.String(c.features_dir)
    })
    Error(e): Json.Object({"error": Json.String(e)})
  end
  latest_verify = case rf.read_text(".arvo/dossier/verify.jsonl")
    Ok(vraw):
      case last_non_empty_line(vraw)
        Some(line): parse_json_or_raw(line)
        None: Json.Null
      end
    Error(_): Json.Null
  end
  eval_rep = case rf.read_text(".arvo/evidence/eval-report.json")
    Ok(eraw): parse_json_or_raw(eraw)
    Error(_): Json.Null
  end
  payload = Json.Object({
    "app_dir": Json.String(app_dir),
    "has_arvo_toml": Json.Boolean(has_toml?),
    "has_agents_md": Json.Boolean(has_agents?),
    "config": cfg_json,
    "latest_verify": latest_verify,
    "eval_report": eval_rep
  })
  (true, "Loaded status for '#{app_dir}'", payload)
end

fn call_doctor(
  app_dir: Text,
  args: Json,
  files: Files,
  cmd: Command,
  env: Env
) : (Bool, Text, Json)
  prod? = bool_at_opt(args, "prod")
  no_mo? = bool_at_opt(args, "no_mo_check")
  rep = DoctorCmd.evaluate_doctor(
    app_dir,
    DoctorCmd.DoctorArgs(prod?: prod?, json?: true, no_mo_check?: no_mo?, help?: false),
    files.read_only,
    cmd,
    env
  )
  if rep.ok?
    (true, "Doctor passed for '#{app_dir}' (#{rep.passed} checks)", rep.to_json)
  else
    (false, "Doctor reported #{rep.failed} failing check(s)", rep.to_json)
  end
end

fn call_eval(app_dir: Text, args: Json, files: Files, cmd: Command, env: Env) : (Bool, Text, Json)
  suite_opt = case args.text_at("suite")
    Some(s) if not s.trim.empty?: Some(s.trim)
    Some(_) | None: None
  end
  summary = EvalCmd.evaluate_suite(
    app_dir,
    EvalCmd.EvalArgs(suite: suite_opt, json?: true, help?: false),
    files,
    cmd,
    env
  )
  payload = EvalCmd.summary_to_json(summary)
  if summary.ok?
    (true, "Eval suite passed (#{summary.passed} checks)", payload)
  else
    (false, "Eval suite failed (#{summary.failed} failed, #{summary.errors} errors)", payload)
  end
end

fn call_gen(args: Json, files: Files) : (Bool, Text, Json)
  kind = (args.text_at("kind") or "").trim
  name = (args.text_at("name") or "").trim
  if kind.empty? or name.empty?
    return (false, "arvo.gen requires non-empty `kind` and `name`", Json.Object({}))
  end
  var cli_args = [kind, name]
  for f in text_list_at_opt(args, "fields")
    cli_args = cli_args.append(f)
  end
  if args.text_at("db") is Some(db_v) and not db_v.trim.empty?
    cli_args = cli_args.append("--db").append(db_v.trim)
  end
  if bool_at_opt(args, "dry_run")
    cli_args = cli_args.append("--dry-run")
  end
  if bool_at_opt(args, "force")
    cli_args = cli_args.append("--force")
  end
  gargs = case GenCmd.parse_gen_args(cli_args)
    Ok(g): g
    Error(e): return (false, e, Json.Object({}))
  end
  case GenCmd.apply_gen(gargs, files)
    Error(e): (false, e, Json.Object({}))
    Ok((dry?, paths)):
      payload = Json.Object({
        "kind": Json.String(kind),
        "name": Json.String(name),
        "dry_run": Json.Boolean(dry?),
        "files": Json.Array(paths.map(fn(p) Json.String(p) end))
      })
      (true, "Generated #{kind} '#{name}' (#{paths.size} file(s))", payload)
  end
end

fn call_contracts(
  app_dir: Text,
  args: Json,
  files: Files,
  cmd: Command
) : (Bool, Text, Json)
  cfg = case Config.load(files.read_only)
    Ok(c): c
    Error(e): return (false, "config error: #{e}", Json.Object({}))
  end
  entry_path = join_rel(app_dir, cfg.entry)
  out = case cmd.run("mo", ["run", entry_path, "--arvo-contracts"], 60.seconds)
    Ok(o): o
    Error(e): return (false, "failed extracting contracts: #{e}", Json.Object({}))
  end
  if not out.ok?
    return (false, "contracts command failed: #{out.stderr.trim}", Json.Object({}))
  end
  raw_out = out.stdout.trim
  manifest = if raw_out.starts_with?("{")
    case Json.decode_strict[Inertia.AppContractManifest](raw_out)
      Ok(m): m
      Error(de): return (false, "invalid AppContractManifest JSON: #{de.to_text}", Json.Object({}))
    end
  else
    case Json.decode_strict[List(Inertia.PageContract)](raw_out)
      Ok(cs): Inertia.AppContractManifest(pages: cs, routes: [])
      Error(de): return (false, "invalid PageContract JSON: #{de.to_text}", Json.Object({}))
    end
  end
  ts_text = Codegen.generate_ts_with_routes(manifest.pages, manifest.routes, None)
  check_only? = bool_at_opt(args, "check")
  if check_only?
    existing = read_text_or_empty(files.read_only, cfg.contracts_out)
    in_sync? = existing == ts_text
    payload = Json.Object({
      "in_sync?": Json.Boolean(in_sync?),
      "pages": Json.int(manifest.pages.size),
      "routes": Json.int(manifest.routes.size),
      "out_path": Json.String(cfg.contracts_out)
    })
    if in_sync?
      return (true, "Contracts in sync (#{manifest.pages.size} pages, #{manifest.routes.size} routes)", payload)
    else
      return (false, "Contract drift detected in #{cfg.contracts_out}", payload)
    end
  end

  if files.write_text(cfg.contracts_out, ts_text) is Error(we)
    return (false, "failed writing #{cfg.contracts_out}: #{we}", Json.Object({}))
  end
  payload = Json.Object({
    "written": Json.String(cfg.contracts_out),
    "pages": Json.int(manifest.pages.size),
    "routes": Json.int(manifest.routes.size)
  })
  (true, "Wrote #{cfg.contracts_out} (#{manifest.pages.size} pages, #{manifest.routes.size} routes)", payload)
end

fn call_verify(app_dir: Text, args: Json, cmd: Command) : (Bool, Text, Json)
  tier = (args.text_at("tier") or "fast").trim.ascii_lowercase
  eff_tier = if tier == "feature" or tier == "full": tier else: "fast"
  out = case cmd.run("arvo", ["verify", "--app", app_dir, "--tier", eff_tier, "--json"], 180.seconds)
    Ok(o): o
    Error(e): return (false, "failed launching `arvo verify`: #{e}", Json.Object({}))
  end
  parsed = case Json.parse(out.stdout.trim)
    Ok(j): j
    Error(_): Json.Object({
      "stdout": Json.String(out.stdout.trim),
      "stderr": Json.String(out.stderr.trim)
    })
  end
  if out.ok?
    (true, "arvo verify --tier #{eff_tier} passed", parsed)
  else
    err_msg = if out.stderr.trim.empty?: "arvo verify failed (exit #{out.status})" else: out.stderr.trim
    (false, err_msg, parsed)
  end
end

fn call_guide(args: Json) : (Bool, Text, Json)
  if bool_at_opt(args, "list")
    secs = GuideCmd.list_sections()
    arr = secs.map(fn(s)
      Json.Object({
        "name": Json.String(s.name),
        "title": Json.String(s.title),
        "summary": Json.String(s.summary),
        "lines": Json.int(s.lines),
        "bytes": Json.int(s.bytes)
      })
    end)
    return (
      true,
      "Listed #{secs.size} arvo guide sections",
      Json.Object({"sections": Json.Array(arr)})
    )
  end
  if bool_at_opt(args, "reference")
    txt = GuideCmd.render_reference()
    return (
      true,
      "Arvo full reference guide (#{txt.lines.size} lines)",
      Json.Object({"section": Json.String("reference"), "content": Json.String(txt)})
    )
  end
  sec = (args.text_at("section") or "overview").trim.ascii_lowercase
  case GuideCmd.render_section(sec)
    Ok(txt):
      (
        true,
        txt,
        Json.Object({
          "section": Json.String(sec),
          "lines": Json.int(txt.lines.size),
          "bytes": Json.int(txt.byte_count),
          "content": Json.String(txt)
        })
      )
    Error(e): (false, e, Json.Object({}))
  end
end

fn call_explain_error(args: Json) : (Bool, Text, Json)
  err_txt = (args.text_at("error") or "").trim
  if err_txt.empty?
    return (false, "arvo.explain_error requires non-empty `error` text", Json.Object({}))
  end
  (matched?, codes, explanation) = GuideCmd.explain_error(err_txt)
  payload = Json.Object({
    "matched": Json.Boolean(matched?),
    "codes": Json.Array(codes.map(fn(c) Json.String(c) end)),
    "explanation": Json.String(explanation)
  })
  (true, explanation, payload)
end

fn read_mcp_resource(uri: Text, files: Files) : (Text, Text)
  rf = files.read_only
  if uri == "arvo://guide"
    ("text/markdown", GuideCmd.render_overview())
  else if uri == "arvo://guide/reference"
    ("text/markdown", GuideCmd.render_reference())
  else if uri == "arvo://project/config"
    body = case rf.read_text("arvo.toml")
      Ok(s): s
      Error(_): "# arvo.toml not found in working app"
    end
    ("text/plain", body)
  else if uri == "arvo://project/agents"
    body = case rf.read_text("AGENTS.md")
      Ok(s): s
      Error(_): "# AGENTS.md not found in working app"
    end
    ("text/markdown", body)
  else if uri == "arvo://project/contracts"
    out_path = case Config.load(rf)
      Ok(c): c.contracts_out
      Error(_): "frontend/src/arvo.gen.ts"
    end
    body = case rf.read_text(out_path)
      Ok(s): s
      Error(_): "// #{out_path} not generated yet; call arvo.contracts"
    end
    ("text/typescript", body)
  else if uri == "arvo://project/dossier"
    vjson = read_text_or_empty(rf, ".arvo/dossier/verify.jsonl")
    dtsv = read_text_or_empty(rf, ".arvo/dossier/decisions.tsv")
    ejson = read_text_or_empty(rf, ".arvo/evidence/eval-report.json")
    obj = Json.Object({
      "verify_jsonl": Json.String(vjson),
      "decisions_tsv": Json.String(dtsv),
      "eval_report": parse_json_or_null(ejson)
    })
    ("application/json", "#{obj.pretty}\n")
  else
    ("text/plain", "Unknown resource: #{uri}")
  end
end

## Handles one JSON-RPC 2.0 stdin line and returns `Some(response_json_line)` (or `None` for notifications).
fn handle_stdio_line(
  line: Text,
  app_dir: Text,
  files: Files,
  cmd: Command,
  _clock: Clock,
  env: Env
) : Option(Text)
  trimmed = line.trim
  return None if trimmed.empty?
  req = Api.post("/mcp").with_bytes(trimmed.bytes, "application/json")
  tools = tool_defs()
  resources = resource_defs()
  case Mcp.dispatch(req, server_info(), tools, resources)
    Mcp.Respond(res):
      return None if res.status == 202 or res.text.trim.empty?
      Some(res.text)
    Mcp.CallTool(id: rpc_id, name: tool_name, arguments: tool_args):
      (ok?, summary, payload) = if tool_name == "arvo.status"
        call_status(app_dir, files)
      else if tool_name == "arvo.contracts"
        call_contracts(app_dir, tool_args, files, cmd)
      else if tool_name == "arvo.verify"
        call_verify(app_dir, tool_args, cmd)
      else if tool_name == "arvo.gen"
        call_gen(tool_args, files)
      else if tool_name == "arvo.doctor"
        call_doctor(app_dir, tool_args, files, cmd, env)
      else if tool_name == "arvo.eval"
        call_eval(app_dir, tool_args, files, cmd, env)
      else if tool_name == "arvo.guide"
        call_guide(tool_args)
      else if tool_name == "arvo.explain_error"
        call_explain_error(tool_args)
      else
        (false, "unknown tool '#{tool_name}'", Json.Object({}))
      end
      resp = if ok?
        Mcp.tool_ok(rpc_id, summary, Some(payload))
      else
        Mcp.tool_error(rpc_id, summary)
      end
      Some(resp.text)
    Mcp.ReadResource(id: rpc_id, uri: uri):
      (mime, body) = read_mcp_resource(uri, files)
      resp = Mcp.resource_response(
        rpc_id,
        [Mcp.ResourceContent(uri: uri, mime_type: mime, text: body)]
      )
      Some(resp.text)
  end
end

## Runs the blocking stdin/stdout JSON-RPC 2.0 loop until EOF.
fn run_mcp_stdio(
  app_dir: Text,
  files: Files,
  cmd: Command,
  clock: Clock,
  env: Env,
  console: Console
) : Int
  while true
    case console.read_line
      None: return 0
      Some(line):
        if handle_stdio_line(line, app_dir, files, cmd, clock, env) is Some(out_line)
          console.print(out_line)
        end
    end
  end
  0
end

## Entry point for `arvo mcp`.
fn run_mcp_cmd(
  app_dir: Text,
  args: McpArgs,
  files: Files,
  cmd: Command,
  clock: Clock,
  env: Env,
  console: Console
) : Int
  if args.help?
    console.print(mcp_usage())
    return 0
  end
  run_mcp_stdio(app_dir, files, cmd, clock, env, console)
end

test "arvo mcp handles JSON-RPC initialize, tools/list, resources/read, arvo.status, arvo.gen, and arvo.eval over stdio"
  assert parse_mcp_args(["--help"]) == Ok(McpArgs(help?: true))
  assert parse_mcp_args([]) == Ok(McpArgs(help?: false))
  assert parse_mcp_args(["--bad"]) is Error(_)

  files = Files.in_memory({
    "arvo.toml": "[app]\nentry = \"main.mo\"\n",
    "AGENTS.md": "# App Agent Guide\nRun arvo verify.\n",
    "frontend/src/arvo.gen.ts": "export type ArvoPageName = 'Home';\n",
    ".arvo/evidence/eval-report.json": "{\"suite\":\"demo\",\"passed\":1,\"failed\":0}",
    "tests/evals/demo.mo": "test \"ok\"\n  assert true\nend\n"
  })
  t0 = Time.parse("2026-11-28T05:00:00Z") or stop "t0"
  pass_ndjson = "{\"record\":\"result\",\"outcome\":\"passed\"}\n{\"record\":\"totals\",\"passed\":1,\"failed\":0,\"stopped\":0,\"errors\":0}\n"
  cmd = Command.fake(
    Command.replies([
      (Command.spec("mo", ["test", "--json", "tests/evals/demo.mo"]), Command.ok_output(pass_ndjson))
    ])
  )
  env = Env.of({})

  stdin_lines = [
    "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{}}",
    "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}",
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}",
    "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"arvo.status\",\"arguments\":{}}}",
    "{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"arvo.gen\",\"arguments\":{\"kind\":\"page\",\"name\":\"Settings\"}}}",
    "{\"jsonrpc\":\"2.0\",\"id\":5,\"method\":\"tools/call\",\"params\":{\"name\":\"arvo.eval\",\"arguments\":{\"suite\":\"tests/evals/demo.mo\"}}}",
    "{\"jsonrpc\":\"2.0\",\"id\":6,\"method\":\"resources/read\",\"params\":{\"uri\":\"arvo://project/agents\"}}",
    "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/call\",\"params\":{\"name\":\"arvo.guide\",\"arguments\":{\"section\":\"ai\"}}}",
    "{\"jsonrpc\":\"2.0\",\"id\":8,\"method\":\"tools/call\",\"params\":{\"name\":\"arvo.explain_error\",\"arguments\":{\"error\":\"error E0091: closure captures Files\"}}}",
    "{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"resources/read\",\"params\":{\"uri\":\"arvo://guide\"}}"
  ]
  con = Console.fake_input(stdin_lines)
  assert run_mcp_cmd(".", McpArgs(help?: false), files, cmd, Clock.fixed(t0), env, con) == 0
  assert con.printed.size == 9
  r_init = con.printed.get(0) or ""
  r_list = con.printed.get(1) or ""
  r_status = con.printed.get(2) or ""
  r_gen = con.printed.get(3) or ""
  r_eval = con.printed.get(4) or ""
  r_res = con.printed.get(5) or ""
  r_guide = con.printed.get(6) or ""
  r_err = con.printed.get(7) or ""
  r_guide_res = con.printed.get(8) or ""

  assert r_init.contains?("\"arvo-dev-mcp\"")
  assert r_list.contains?("arvo.verify") and r_list.contains?("arvo.contracts") and
    r_list.contains?("arvo.doctor") and
    r_list.contains?("arvo.guide") and
    r_list.contains?("arvo.explain_error")
  assert r_status.contains?("\"has_agents_md\":true")
  assert r_gen.contains?("\"isError\":false") and files.exists?("lib/settings-page.mo")
  assert r_eval.contains?("\"passed\":1")
  assert r_res.contains?("Run arvo verify")
  assert r_guide.contains?("\"section\":\"ai\"") and r_guide.contains?("AgentRuns.step_once")
  assert r_err.contains?("E0091") and r_err.contains?("Modb.with_*_lock")
  assert r_guide_res.contains?("GuideDemo")
end
