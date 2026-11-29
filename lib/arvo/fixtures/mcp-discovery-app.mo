## Configurable end-to-end API server fixture combining `Arvo.Action`, `Arvo.Mcp` v2
## (multi-version negotiation, Prompts, ToolAnnotations, signed legacy sessions),
## `Arvo.Discovery` (`/llms.txt`, `/llms-full.txt`, `/.well-known/mcp.json`, OAuth probes),
## and vendor-safe `Arvo.RateLimit` + `Arvo.Sqlite.RateLimit.check_many`.
module Arvo.Fixtures.McpDiscoveryApp
expose PassageInput(..),
PassageOutput(..),
SearchInput(..),
SearchOutput(..),
McpAppErr(..),
passage_action,
search_action,
all_prompts,
all_resources,
discovery_config,
get_llms,
get_llms_full,
get_mcp_card,
get_oauth_probe,
get_passage,
post_mcp,
get_mcp,
delete_mcp
use Api
use Arvo.Action
use Arvo.Changeset
use Arvo.Discovery
use Arvo.Fixtures.McpRlStore
use Arvo.Mcp
use Arvo.RateLimit
use Arvo.Security
use Json

struct PassageInput
  ref: Text
  version: Option(Text)
end

struct PassageOutput
  ref: Text
  text: Text
  source: Text
end

struct SearchInput
  query: Text
  limit: Option(Int)
end

struct SearchOutput
  query: Text
  hits: List(Text)
end

enum McpAppErr
  AppServer(reason: Text)
end

api
  sqlite db from "mcp-rl.sqlite"
  get "/llms.txt" get_llms
  get "/llms-full.txt" get_llms_full
  get "/.well-known/mcp.json" get_mcp_card
  get "/.well-known/oauth-protected-resource" get_oauth_probe
  get "/.well-known/oauth-protected-resource/mcp" get_oauth_probe
  get "/.well-known/oauth-authorization-server" get_oauth_probe
  get "/v1/passages" get_passage
  post "/mcp" post_mcp
  get "/mcp" get_mcp
  delete "/mcp" delete_mcp
  status AppServer(_) = 500
end

session_secret = "arvo-mcp-discovery-fixture-secret"
app_origin = "https://bible.example"

fn env_flag?(env: Env, name: Text) : Bool
  env.get(name) == Some("1")
end

fn env_int(env: Env, name: Text, fallback: Int) : Int
  case env.get(name)
    Some(s):
      case s.trim.to_int
        Some(n) if n > 0: n
        Some(_) | None: fallback
      end
    None: fallback
  end
end

fn validate_passage(i: PassageInput) : Changeset.Changeset(PassageInput)
  Changeset.new(i).require_non_empty("ref", i.ref)
end

fn validate_search(i: SearchInput) : Changeset.Changeset(SearchInput)
  Changeset.new(i).require_non_empty("query", i.query)
end

fn passage_action() : Action.ActionSpec(PassageInput)
  Action.define("get_passage", "Read canonical Scripture verses for a reference.", validate_passage)
    .with_title("Get Passage")
    .with_read_only_annotations
end

fn search_action() : Action.ActionSpec(SearchInput)
  Action.define("search_corpus", "Search indexed works with phrase queries.", validate_search)
    .with_title("Search Corpus")
    .with_read_only_annotations
end

fn all_tools() : List(Mcp.ToolDef)
  [Action.to_mcp_tool(passage_action()), Action.to_mcp_tool(search_action())]
end

fn all_resources() : List(Mcp.ResourceDef)
  [
    Mcp.ResourceDef(
      uri: "corpus://catalog/overview",
      name: "Corpus Catalog",
      description: "Resource inventory and license metadata",
      mime_type: "application/json"
    )
  ]
end

fn all_prompts() : List(Mcp.PromptDef)
  [
    Mcp.prompt_def(
      "exegesis",
      Some("Passage Exegesis"),
      Some("Walk through text, lexical notes, and commentary."),
      [Mcp.prompt_arg("ref", Some("Passage reference"), true), Mcp.prompt_arg("work", None, false)]
    ),
    Mcp.prompt_def(
      "word-study",
      Some("Word Study"),
      Some("Trace original-language lemma occurrences across the canon."),
      [Mcp.prompt_arg("lemma", Some("Greek/Hebrew lemma or Strong's ID"), true)]
    )
  ]
end

fn discovery_config(env: Env) : Discovery.DiscoveryConfig
  var routes = [
    Discovery.from_action(passage_action(), "get", "/v1/passages"),
    Discovery.from_action(search_action(), "get", "/v1/search")
  ]
  if env_flag?(env, "ARVO_MCP_BUG_DRIFT_DISCOVERY")
    routes = routes.append(
      Discovery.from_mcp_tool(
        Mcp.tool("stale_phantom_tool", "Drifted entry not served by MCP", Json.Object({})),
        "get",
        "/v1/stale"
      )
    )
  end
  Discovery.config(
    app_origin,
    "reformed-bible-study",
    "Reformed Bible Study",
    "2.0.0",
    "Openly licensed Biblical text, commentaries, confessions, and original-language tools."
  )
    .with_intro("Agents may query the read-only HTTP API or connect to /mcp.")
    .with_mcp_instructions("Quote only returned text and cite author, work, edition, and license.")
    .with_citation_rules([
      "Quote only text returned by the API or MCP tool.",
      "Credit author, work, edition, and license on every quotation."
    ])
    .with_section(
      "Data",
      [
        Discovery.DiscoveryLink(
          label: "Dataset archive",
          url: "https://downloads.example/dataset.zip",
          description: Some("Signed release archive with full license map")
        )
      ]
    )
    .with_routes(routes)
    .with_prompts(all_prompts())
    .with_resources(all_resources())
end

fn server_cfg(env: Env) : Mcp.ServerConfig
  base = Mcp.server_config("reformed-bible-study", "2.0.0")
    .with_server_title("Reformed Bible Study")
    .with_server_description("Read-only Reformed biblical study server.")
    .with_website_url("#{app_origin}/")
    .with_instructions("Quote only returned text and cite author, work, edition, and license.")
  if env_flag?(env, "ARVO_MCP_BUG_ALLOW_ORIGIN")
    base
  else
    base.with_allowed_origins([app_origin])
  end
end

fn rate_limit_policy(namespace: Text, env: Env) : Result(RateLimit.VendorPolicyConfig, McpAppErr)
  ranges = RateLimit.default_vendor_ranges().append(
    RateLimit.VendorRange(vendor: "example-agent", cidrs: ["198.51.100.0/24", "2001:db8:aa::/48"])
  )
  compiled = try RateLimit.compile_vendor_ranges(ranges).map_error(
    fn(e) AppServer(reason: e) end
  )
  max_surf = if namespace == "api"
    env_int(env, "RATE_LIMIT_API_MAX", 30)
  else
    env_int(env, "RATE_LIMIT_MCP_MAX", 30)
  end
  max_vend = env_int(env, "RATE_LIMIT_VENDOR_MAX", 60)
  proxy_cfg = if env_flag?(env, "ARVO_MCP_BUG_TRUST_SPOOF_IP")
    Security.ProxyConfig(trust_proxy?: true, trusted_proxies: ["0.0.0.0/0", "::/0"])
  else
    Security.ProxyConfig(trust_proxy?: true, trusted_proxies: ["10.0.0.1"])
  end
  Ok(
    RateLimit.VendorPolicyConfig(
      surface_rule: RateLimit.LimitRule(namespace: namespace, max_requests: max_surf, window_seconds: 60),
      vendor_rule: RateLimit.LimitRule(namespace: "vendor", max_requests: max_vend, window_seconds: 60),
      proxy_config: proxy_cfg,
      trusted_ip_header: Some("CF-Connecting-IP"),
      vendor_ranges: compiled
    )
  )
end

fn ensure_rl_schema(db: Sqlite.Database) : Result(Unit, McpAppErr)
  McpRlStore.init(db).map_error(fn(e) AppServer(reason: e) end)
end

fn to_rl_specs(checks: List(RateLimit.LimitCheck)) : List((Text, Int, Int, Text))
  checks.map(fn(c) (c.rule.namespace, c.rule.max_requests, c.rule.window_seconds, c.subject) end)
end

fn apply_rl_headers(res: Api.Response, hdrs: List((Text, Text))) : Api.Response
  var out = res
  for (k, v) in hdrs
    out = out.with_header(k, v)
  end
  out
end

fn rl_too_many_response(retry_after: Int, hdrs: List((Text, Text)), msg: Text) : Api.Response
  body = Json.Object({
    "error": Json.String("rate_limited"),
    "message": Json.String(msg),
    "retry_after_seconds": Json.int(retry_after)
  })
  apply_rl_headers(Api.encoded_json_response(429, body), hdrs)
end

fn get_llms(env: Env) : Api.Response
  Discovery.llms_txt_response(discovery_config(env))
end

fn get_llms_full(env: Env) : Api.Response
  Discovery.llms_full_txt_response(discovery_config(env))
end

fn get_mcp_card(env: Env) : Api.Response
  Discovery.mcp_card_response(discovery_config(env))
end

fn get_oauth_probe(env: Env) : Api.Response
  Discovery.oauth_no_auth_response(discovery_config(env))
end

fn get_passage(req: Api.Request, db: Sqlite.Database, clock: Clock, env: Env) : Result(
  Api.Response,
  McpAppErr
)
  try ensure_rl_schema(db)
  policy = try rate_limit_policy("api", env)
  checks = RateLimit.plan_vendor_safe_checks(policy, req, None)
  (allowed?, retry_after, hdrs) = try McpRlStore.check_specs(db, clock, to_rl_specs(checks))
    .map_error(fn(e) AppServer(reason: e) end)
  if not allowed?
    return Ok(rl_too_many_response(retry_after, hdrs, "Rate limit reached"))
  end
  ref = (req.query_param("ref") or "Romans 8:28").trim
  out = PassageOutput(
    ref: ref,
    text: "And we know that all things work together for good to them that love God.",
    source: "ASV 1901 (Public Domain)"
  )
  res = Api.encoded_json_response(200, out.to_json)
  Ok(apply_rl_headers(res, hdrs))
end

fn handle_mcp_dispatch(
  disp: Mcp.McpDispatch,
  req: Api.Request,
  db: Sqlite.Database,
  clock: Clock,
  env: Env,
  skip_rate_limit?: Bool
) : Result(Api.Response, McpAppErr)
  case disp.action
    Mcp.RespondV2(res):
      return Ok(Mcp.finalize_response(res, disp.protocol_version, disp.session_id))
    Mcp.CallToolV2(id: _, name: _, arguments: _) | Mcp.ReadResourceV2(id: _, uri: _) | Mcp.GetPromptV2(
      id: _,
      name: _,
      arguments: _
    ): Unit
  end

  if not skip_rate_limit?
    try ensure_rl_schema(db)
    policy = try rate_limit_policy("mcp", env)
    checks = RateLimit.plan_vendor_safe_checks(policy, req, disp.session_id)
    (allowed?, retry, _hdrs) = try McpRlStore.check_specs(db, clock, to_rl_specs(checks))
      .map_error(fn(e) AppServer(reason: e) end)
    if not allowed?
      meta = Mcp.inspect_request(req, Mcp.supported_protocol_versions, disp.protocol_version)
      return Ok(
        Mcp.finalize_response(
          Mcp.rate_limited_response(meta, retry),
          disp.protocol_version,
          disp.session_id
        )
      )
    end
  end

  res = case disp.action
    Mcp.RespondV2(r): r
    Mcp.CallToolV2(id: rpc_id, name: tool_name, arguments: args):
      if tool_name == "get_passage"
        ref = (args.text_at("ref") or "Romans 8:28").trim
        if ref.empty?
          Mcp.tool_error(rpc_id, "ref is required")
        else
          out = PassageOutput(
            ref: ref,
            text: "And we know that all things work together for good to them that love God.",
            source: "ASV 1901 (Public Domain)"
          )
          Mcp.tool_ok_for_version(
            rpc_id,
            disp.protocol_version,
            "#{ref}: #{out.text}",
            Some(out.to_json)
          )
        end
      else if tool_name == "search_corpus"
        q = (args.text_at("query") or "").trim
        if q.empty?
          Mcp.tool_error(rpc_id, "query is required")
        else
          sout = SearchOutput(query: q, hits: ["Romans 8:28"])
          Mcp.tool_ok_for_version(rpc_id, disp.protocol_version, "1 hit for '#{q}'", Some(sout.to_json))
        end
      else
        Mcp.tool_error(rpc_id, "unknown tool '#{tool_name}'")
      end
    Mcp.ReadResourceV2(id: rpc_id, uri: uri):
      if uri == "corpus://catalog/overview"
        Mcp.resource_response(
          rpc_id,
          [
            Mcp.ResourceContent(
              uri: uri,
              mime_type: "application/json",
              text: "{\"resources\":36}"
            )
          ]
        )
      else
        Mcp.tool_error(rpc_id, "unknown resource '#{uri}'")
      end
    Mcp.GetPromptV2(id: rpc_id, name: pname, arguments: pargs):
      if pname == "exegesis"
        rendered = Mcp.render_prompt_template(
          "Examine {{ref}} using get_passage and compare confessions.",
          pargs
        )
        Mcp.prompt_ok(
          rpc_id,
          Some("Passage Exegesis"),
          [Mcp.PromptMessage(role: Mcp.User, content: Mcp.PromptText(text: rendered))]
        )
      else if pname == "word-study"
        rendered = Mcp.render_prompt_template("Trace lemma {{lemma}} across the canon.", pargs)
        Mcp.prompt_ok(
          rpc_id,
          Some("Word Study"),
          [Mcp.PromptMessage(role: Mcp.User, content: Mcp.PromptText(text: rendered))]
        )
      else
        Mcp.tool_error(rpc_id, "unknown prompt '#{pname}'")
      end
  end
  Ok(Mcp.finalize_response(res, disp.protocol_version, disp.session_id))
end

fn post_mcp(req: Api.Request, db: Sqlite.Database, clock: Clock, rng: SecureRandom, env: Env) : Result(
  Api.Response,
  McpAppErr
)
  cfg = server_cfg(env)
  tools = all_tools()
  resources = all_resources()
  prompts = all_prompts()
  disp = if env_flag?(env, "ARVO_MCP_BUG_ACCEPT_FORGED_SESSION")
    Mcp.dispatch_v2(req, cfg, tools, resources, prompts)
  else
    Mcp.dispatch_with_sessions(req, cfg, tools, resources, prompts, session_secret, rng, clock)
  end
  # Also enforce vendor-safe rate limit on MCP initialize/list requests when enabled via RATE_LIMIT_MCP_EVERY_REQUEST=1
  rate_limit_all? = env_flag?(env, "RATE_LIMIT_MCP_EVERY_REQUEST")
  if rate_limit_all? and disp.action is Mcp.RespondV2(r) and r.status == 200
    try ensure_rl_schema(db)
    policy = try rate_limit_policy("mcp", env)
    checks = RateLimit.plan_vendor_safe_checks(policy, req, disp.session_id)
    (allowed?, retry, _hdrs) = try McpRlStore.check_specs(db, clock, to_rl_specs(checks))
      .map_error(fn(e) AppServer(reason: e) end)
    if not allowed?
      meta = Mcp.inspect_request(req, Mcp.supported_protocol_versions, disp.protocol_version)
      return Ok(
        Mcp.finalize_response(
          Mcp.rate_limited_response(meta, retry),
          disp.protocol_version,
          disp.session_id
        )
      )
    end
  end
  handle_mcp_dispatch(disp, req, db, clock, env, false)
end

fn get_mcp(req: Api.Request, env: Env) : Api.Response
  case Mcp.dispatch_v2(req, server_cfg(env), all_tools(), all_resources(), all_prompts()).action
    Mcp.RespondV2(r): r
    Mcp.CallToolV2(id: _, name: _, arguments: _) | Mcp.ReadResourceV2(id: _, uri: _) | Mcp.GetPromptV2(
      id: _,
      name: _,
      arguments: _
    ): Api.Response(status: 405, headers: [], body: Bytes.empty)
  end
end

fn delete_mcp(req: Api.Request, clock: Clock, rng: SecureRandom, env: Env) : Api.Response
  cfg = server_cfg(env)
  disp = if env_flag?(env, "ARVO_MCP_BUG_ACCEPT_FORGED_SESSION")
    Mcp.dispatch_v2(req, cfg, all_tools(), all_resources(), all_prompts())
  else
    Mcp.dispatch_with_sessions(
      req,
      cfg,
      all_tools(),
      all_resources(),
      all_prompts(),
      session_secret,
      rng,
      clock
    )
  end
  case disp.action
    Mcp.RespondV2(r): r
    Mcp.CallToolV2(id: _, name: _, arguments: _) | Mcp.ReadResourceV2(id: _, uri: _) | Mcp.GetPromptV2(
      id: _,
      name: _,
      arguments: _
    ): Api.Response(status: 204, headers: [], body: Bytes.empty)
  end
end
