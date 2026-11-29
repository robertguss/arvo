## Pure-Mo `/llms.txt`, `/llms-full.txt`, `/.well-known/mcp.json`, and public OAuth no-auth
## discovery generator derived directly from `Arvo.Action`, `Arvo.Mcp`, and `Arvo.RateLimit`.
module Arvo.Discovery
expose HttpRouteDoc(..),
DiscoveryLink(..),
DiscoverySection(..),
DiscoveryConfig(..),
from_action,
from_mcp_tool,
config,
with_intro,
with_website_url,
with_openapi_path,
with_mcp_path,
with_mcp_protocol_versions,
with_mcp_instructions,
with_auth_required,
with_http_api_notes,
with_citation_rules,
with_section,
with_footer_section,
with_route,
with_routes,
with_prompts,
with_resources,
with_cache_control,
llms_txt,
llms_full_txt,
mcp_server_card_json,
llms_txt_response,
llms_full_txt_response,
mcp_card_response,
oauth_no_auth_response,
oauth_probe_path?
use Api
use Arvo.Action
use Arvo.Changeset
use Arvo.Mcp
use Arvo.RateLimit
use Json

## Documentation projection for one public HTTP / MCP capability derived from `ActionSpec` or `ToolDef`.
struct HttpRouteDoc
  name: Text
  method: Text
  path: Text
  description: Text
  input_schema: Json
  annotations: Mcp.ToolAnnotations
  read_only?: Bool
  required_scope: Option(Text)
  rate_limit: Option((Text, RateLimit.LimitRule))
end

## One bullet link rendered under a Markdown heading in `/llms.txt`.
struct DiscoveryLink
  label: Text
  url: Text
  description: Option(Text)
end

## Named Markdown link group rendered in `/llms.txt` (e.g. `## Docs`, `## Data`).
struct DiscoverySection
  heading: Text
  links: List(DiscoveryLink)
end

## Complete configuration for rendering `/llms.txt`, `/llms-full.txt`, and `/.well-known/mcp.json`.
struct DiscoveryConfig
  origin: Text
  name: Text
  title: Text
  version: Text
  summary: Text
  intro: Option(Text)
  website_url: Option(Text)
  openapi_path: Option(Text)
  mcp_path: Option(Text)
  mcp_protocol_versions: List(Text)
  mcp_instructions: Option(Text)
  auth_required?: Bool
  http_api_notes: Option(Text)
  citation_rules: List(Text)
  extra_sections: List(DiscoverySection)
  footer_sections: List((Text, Text))
  routes: List(HttpRouteDoc)
  prompts: List(Mcp.PromptDef)
  resources: List(Mcp.ResourceDef)
  cache_control: Text
end

fn strip_trailing_slash(url: Text) : Text
  var out = url.trim
  while out.byte_count > 1 and out.ends_with?("/")
    out = out.drop_suffix("/") or out
  end
  out
end

fn join_origin_path(origin: Text, path: Text) : Text
  clean_origin = strip_trailing_slash(origin)
  clean_path = path.trim
  if clean_path.starts_with?("http://") or clean_path.starts_with?("https://")
    clean_path
  else if clean_path.starts_with?("/")
    "#{clean_origin}#{clean_path}"
  else if clean_path.empty?
    "#{clean_origin}/"
  else
    "#{clean_origin}/#{clean_path}"
  end
end

## Projects a unified `Arvo.Action.ActionSpec(I)` and its HTTP binding into an `HttpRouteDoc`.
fn from_action(spec: Action.ActionSpec(I), method: Text, path: Text) : HttpRouteDoc
  tool = Action.to_mcp_tool(spec)
  HttpRouteDoc(
    name: spec.name,
    method: method.trim.ascii_uppercase,
    path: path.trim,
    description: spec.description,
    input_schema: spec.input_schema,
    annotations: tool.annotations,
    read_only?: spec.read_only?,
    required_scope: spec.required_scope,
    rate_limit: spec.rate_limit
  )
end

## Projects an `Arvo.Mcp.ToolDef` and its HTTP route into an `HttpRouteDoc`.
fn from_mcp_tool(tool: Mcp.ToolDef, method: Text, path: Text) : HttpRouteDoc
  HttpRouteDoc(
    name: tool.name,
    method: method.trim.ascii_uppercase,
    path: path.trim,
    description: tool.description,
    input_schema: tool.input_schema,
    annotations: tool.annotations,
    read_only?: tool.read_only?,
    required_scope: None,
    rate_limit: None
  )
end

## Constructs a baseline `DiscoveryConfig` with sensible defaults for `/v1/openapi.json` and `/mcp`.
fn config(origin: Text, name: Text, title: Text, version: Text, summary: Text) : DiscoveryConfig
  clean_origin = strip_trailing_slash(origin)
  DiscoveryConfig(
    origin: clean_origin,
    name: name.trim,
    title: title.trim,
    version: version.trim,
    summary: summary.trim,
    intro: None,
    website_url: Some("#{clean_origin}/"),
    openapi_path: Some("/v1/openapi.json"),
    mcp_path: Some("/mcp"),
    mcp_protocol_versions: Mcp.supported_protocol_versions,
    mcp_instructions: None,
    auth_required?: false,
    http_api_notes: None,
    citation_rules: [],
    extra_sections: [],
    footer_sections: [],
    routes: [],
    prompts: [],
    resources: [],
    cache_control: "public, max-age=3600"
  )
end

## Sets an introductory paragraph placed right after the blockquote summary in `/llms.txt`.
fn with_intro(cfg: DiscoveryConfig, intro: Text) : DiscoveryConfig
  var next = cfg
  clean = intro.trim
  next.intro = if clean.empty?
    None
  else
    Some(clean)
  end
  next
end

## Sets `websiteUrl` advertised inside `/.well-known/mcp.json`.
fn with_website_url(cfg: DiscoveryConfig, url: Text) : DiscoveryConfig
  var next = cfg
  clean = url.trim
  next.website_url = if clean.empty?
    None
  else
    Some(clean)
  end
  next
end

## Sets or clears the OpenAPI document path (e.g. `Some("/v1/openapi.json")` or `None`).
fn with_openapi_path(cfg: DiscoveryConfig, path: Option(Text)) : DiscoveryConfig
  var next = cfg
  next.openapi_path = path
  next
end

## Sets or clears the remote MCP endpoint path (e.g. `Some("/mcp")` or `None`).
fn with_mcp_path(cfg: DiscoveryConfig, path: Option(Text)) : DiscoveryConfig
  var next = cfg
  next.mcp_path = path
  next
end

## Overrides advertised MCP protocol revisions in `/llms.txt`, `/llms-full.txt`, and `/.well-known/mcp.json`.
fn with_mcp_protocol_versions(cfg: DiscoveryConfig, versions: List(Text)) : DiscoveryConfig
  var next = cfg
  next.mcp_protocol_versions = versions
  next
end

## Sets MCP instructions included in both `/.well-known/mcp.json` and `/llms-full.txt`.
fn with_mcp_instructions(cfg: DiscoveryConfig, instructions: Text) : DiscoveryConfig
  var next = cfg
  clean = instructions.trim
  next.mcp_instructions = if clean.empty?
    None
  else
    Some(clean)
  end
  next
end

## Marks whether authentication is required for the HTTP API / MCP endpoint.
fn with_auth_required(cfg: DiscoveryConfig, required?: Bool) : DiscoveryConfig
  var next = cfg
  next.auth_required? = required?
  next
end

## Sets explanatory prose rendered under `## HTTP API` in `/llms-full.txt`.
fn with_http_api_notes(cfg: DiscoveryConfig, notes: Text) : DiscoveryConfig
  var next = cfg
  clean = notes.trim
  next.http_api_notes = if clean.empty?
    None
  else
    Some(clean)
  end
  next
end

## Attaches citation / quoting rules (also linked as `#citation-rules` from `/llms.txt`).
fn with_citation_rules(cfg: DiscoveryConfig, rules: List(Text)) : DiscoveryConfig
  var next = cfg
  next.citation_rules = rules
  next
end

## Appends an extra named link section to `/llms.txt` (such as `Data` with a dataset archive link).
fn with_section(cfg: DiscoveryConfig, heading: Text, links: List(DiscoveryLink)) : DiscoveryConfig
  var next = cfg
  next.extra_sections = next.extra_sections.append(DiscoverySection(heading: heading, links: links))
  next
end

## Appends an extra Markdown section `(heading, body)` to the end of `/llms-full.txt`.
fn with_footer_section(cfg: DiscoveryConfig, heading: Text, body: Text) : DiscoveryConfig
  var next = cfg
  next.footer_sections = next.footer_sections.append((heading.trim, body.trim))
  next
end

## Appends one documented route to `cfg.routes`.
fn with_route(cfg: DiscoveryConfig, route: HttpRouteDoc) : DiscoveryConfig
  var next = cfg
  next.routes = next.routes.append(route)
  next
end

## Appends multiple documented routes to `cfg.routes`.
fn with_routes(cfg: DiscoveryConfig, routes: List(HttpRouteDoc)) : DiscoveryConfig
  var next = cfg
  next.routes = next.routes.concat(routes)
  next
end

## Registers MCP prompts advertised in `/.well-known/mcp.json` and `/llms-full.txt`.
fn with_prompts(cfg: DiscoveryConfig, prompts: List(Mcp.PromptDef)) : DiscoveryConfig
  var next = cfg
  next.prompts = prompts
  next
end

## Registers MCP resources advertised in `/.well-known/mcp.json`.
fn with_resources(cfg: DiscoveryConfig, resources: List(Mcp.ResourceDef)) : DiscoveryConfig
  var next = cfg
  next.resources = resources
  next
end

## Overrides the HTTP `Cache-Control` header emitted on discovery documents (default `public, max-age=3600`).
fn with_cache_control(cfg: DiscoveryConfig, header_val: Text) : DiscoveryConfig
  var next = cfg
  next.cache_control = header_val.trim
  next
end

fn unwrap_nullable_schema(schema: Json) : Json
  case schema.path("anyOf")
    Some(Json.Array(alts)):
      for alt in alts
        if alt.text_at("type") != Some("null")
          return alt
        end
      end
      schema
    Some(_) | None: schema
  end
end

fn schema_type_label(schema: Json) : Text
  unwrapped = unwrap_nullable_schema(schema)
  if unwrapped.list_at("enum") is Some(vals) and not vals.empty?
    labels = vals.filter_map(fn(v)
      case v
        Json.String(s): Some(s)
        Json.Null | Json.Boolean(_) | Json.Number(_) | Json.Array(_) | Json.Object(_): None
      end
    end)
    if not labels.empty?
      return "enum: #{labels.join(" | ")}"
    end
  end
  unwrapped.text_at("type") or "json"
end

fn schema_description(schema: Json) : Text
  direct = (schema.text_at("description") or "").trim
  return direct if not direct.empty?
  unwrapped = unwrap_nullable_schema(schema)
  (unwrapped.text_at("description") or "").trim
end

fn path_has_param?(path: Text, param_name: Text) : Bool
  colon_tok = ":#{param_name}"
  brace_tok = "{#{param_name}}"
  path.split("/").any?(fn(seg) seg == colon_tok or seg == brace_tok end)
end

fn param_location(method: Text, path: Text, param_name: Text) : Text
  return "path" if path_has_param?(path, param_name)
  m = method.trim.ascii_uppercase
  if m == "GET" or m == "HEAD" or m == "DELETE"
    "query"
  else
    "body"
  end
end

fn format_route_params(route: HttpRouteDoc) : List(Text)
  required_names = case route.input_schema.list_at("required")
    Some(arr): arr.filter_map(fn(j)
      case j
        Json.String(s): Some(s)
        Json.Null | Json.Boolean(_) | Json.Number(_) | Json.Array(_) | Json.Object(_): None
      end
    end)
    None: []
  end
  props = case route.input_schema.path("properties")
    Some(Json.Object(m)): m
    Some(_) | None: return []
  end
  var lines = []
  for (pname, pschema) in props.entries
    loc = param_location(route.method, route.path, pname)
    req_lbl = if required_names.contains?(pname)
      "required"
    else
      "optional"
    end
    t_lbl = schema_type_label(pschema)
    desc = schema_description(pschema)
    base = "- `#{pname}` (#{loc}, #{req_lbl}, #{t_lbl})"
    line = if desc.empty?
      base
    else
      "#{base}: #{desc}"
    end
    lines = lines.append(line)
  end
  lines
end

fn render_link(link: DiscoveryLink) : Text
  case link.description
    Some(d) if not d.trim.empty?: "- [#{link.label}](#{link.url}): #{d.trim}"
    Some(_) | None: "- [#{link.label}](#{link.url})"
  end
end

## Renders the concise `/llms.txt` Markdown directory.
fn llms_txt(cfg: DiscoveryConfig) : Text
  var blocks = ["# #{cfg.title}", "> #{cfg.summary}"]
  if cfg.intro is Some(intro) and not intro.trim.empty?
    blocks = blocks.append(intro.trim)
  end

  var doc_links = [
    DiscoveryLink(
      label: "API documentation",
      url: "#{cfg.origin}/llms-full.txt",
      description: Some("every capability with its route, parameters and result")
    )
  ]
  if cfg.openapi_path is Some(oa) and not oa.trim.empty?
    doc_links = doc_links.append(
      DiscoveryLink(
        label: "OpenAPI document",
        url: join_origin_path(cfg.origin, oa),
        description: Some("machine-readable HTTP API schema")
      )
    )
  end
  if cfg.mcp_path is Some(mp) and not mp.trim.empty?
    auth_phrase = if cfg.auth_required?
      "Streamable HTTP"
    else
      "Streamable HTTP with no authorization"
    end
    vers_str = if cfg.mcp_protocol_versions.empty?
      Mcp.latest_protocol_version
    else
      cfg.mcp_protocol_versions.join(", ")
    end
    doc_links = doc_links.append(
      DiscoveryLink(
        label: "MCP endpoint",
        url: join_origin_path(cfg.origin, mp),
        description: Some("#{auth_phrase}, protocol #{vers_str}")
      )
    )
    doc_links = doc_links.append(
      DiscoveryLink(
        label: "MCP server card",
        url: "#{cfg.origin}/.well-known/mcp.json",
        description: Some("the server's tools, prompts and transport")
      )
    )
  end
  if not cfg.citation_rules.empty?
    doc_links = doc_links.append(
      DiscoveryLink(
        label: "Citation rules",
        url: "#{cfg.origin}/llms-full.txt#citation-rules",
        description: Some("how to quote and credit results")
      )
    )
  end

  docs_lines = ["## Docs", ""].concat(doc_links.map(render_link))
  blocks = blocks.append(docs_lines.join("\n"))

  for sec in cfg.extra_sections
    if not sec.heading.trim.empty? and not sec.links.empty?
      sec_lines = ["## #{sec.heading.trim}", ""].concat(sec.links.map(render_link))
      blocks = blocks.append(sec_lines.join("\n"))
    end
  end

  "#{blocks.join("\n\n")}\n"
end

## Renders the comprehensive `/llms-full.txt` Markdown documentation page.
fn llms_full_txt(cfg: DiscoveryConfig) : Text
  var blocks = ["# #{cfg.title}", "> #{cfg.summary}"]

  if not cfg.citation_rules.empty?
    rules_md = cfg.citation_rules.map(fn(r) "- #{r.trim}" end).join("\n")
    blocks = blocks.append("## Citation rules\n\n#{rules_md}")
  end

  if cfg.mcp_path is Some(mp) and not mp.trim.empty?
    mcp_url = join_origin_path(cfg.origin, mp)
    auth_lbl = if cfg.auth_required?
      "authorization required"
    else
      "no authorization"
    end
    vers_str = if cfg.mcp_protocol_versions.empty?
      Mcp.latest_protocol_version
    else
      cfg.mcp_protocol_versions.join(", ")
    end
    var mcp_parts = [
      "## MCP server",
      "Endpoint: #{mcp_url} (Streamable HTTP, #{auth_lbl}). Protocol revisions: #{vers_str}."
    ]
    if cfg.mcp_instructions is Some(inst) and not inst.trim.empty?
      mcp_parts = mcp_parts.append(inst.trim)
    end
    if not cfg.prompts.empty?
      var p_lines = ["### Prompts", ""]
      for p in cfg.prompts
        p_desc = case p.description
          Some(d) if not d.trim.empty?: ": #{d.trim}"
          Some(_) | None: ""
        end
        arg_list = p.arguments.map(fn(a)
          req_s = if a.required?
            "required"
          else
            "optional"
          end
          "`#{a.name}` (#{req_s})"
        end).join(", ")
        arg_suffix = if arg_list.empty?
          ""
        else
          " — arguments: #{arg_list}"
        end
        p_lines = p_lines.append("- `#{p.name}`#{p_desc}#{arg_suffix}")
      end
      mcp_parts = mcp_parts.append(p_lines.join("\n"))
    end
    blocks = blocks.append(mcp_parts.join("\n\n"))
  end

  var api_parts = ["## HTTP API"]
  default_notes = case cfg.openapi_path
    Some(oa) if not oa.trim.empty?: "Base URL: #{cfg.origin}. Documented as OpenAPI at #{join_origin_path(
      cfg.origin,
      oa
    )}."
    Some(_) | None: "Base URL: #{cfg.origin}."
  end
  notes_text = case cfg.http_api_notes
    Some(n) if not n.trim.empty?: n.trim
    Some(_) | None: default_notes
  end
  api_parts = api_parts.append(notes_text)

  for r in cfg.routes
    var r_lines = ["### #{r.name}", "", "#{r.method} #{r.path}", "", r.description]
    p_lines = format_route_params(r)
    if not p_lines.empty?
      r_lines = r_lines.append("").concat(p_lines)
    end
    api_parts = api_parts.append(r_lines.join("\n"))
  end
  blocks = blocks.append(api_parts.join("\n\n"))

  for (heading, body) in cfg.footer_sections
    if not heading.empty? and not body.empty?
      blocks = blocks.append("## #{heading}\n\n#{body}")
    end
  end

  "#{blocks.join("\n\n")}\n"
end

fn format_card_annotations(route: HttpRouteDoc) : Json
  var ann = {
    "readOnlyHint": Json.Boolean(route.annotations.read_only_hint or route.read_only?),
    "destructiveHint": Json.Boolean(route.annotations.destructive_hint or not route.read_only?),
    "idempotentHint": Json.Boolean(route.annotations.idempotent_hint or route.read_only?),
    "openWorldHint": Json.Boolean(route.annotations.open_world_hint or false)
  }
  if route.annotations.title is Some(t) and not t.trim.empty?
    ann = ann.set("title", Json.String(t.trim))
  end
  Json.Object(ann)
end

## Builds the structured `/.well-known/mcp.json` MCP server card JSON document.
fn mcp_server_card_json(cfg: DiscoveryConfig) : Json
  mcp_endpoint = case cfg.mcp_path
    Some(mp) if not mp.trim.empty?: join_origin_path(cfg.origin, mp)
    Some(_) | None: "#{cfg.origin}/mcp"
  end
  versions = if cfg.mcp_protocol_versions.empty?
    Mcp.supported_protocol_versions
  else
    cfg.mcp_protocol_versions
  end
  tools_json = cfg.routes.map(fn(r)
    Json.Object({
      "name": Json.String(r.name),
      "description": Json.String(r.description),
      "annotations": format_card_annotations(r)
    })
  end)

  var card = {
    "name": Json.String(cfg.name),
    "title": Json.String(cfg.title),
    "version": Json.String(cfg.version),
    "description": Json.String(cfg.summary),
    "websiteUrl": Json.String(cfg.website_url or "#{cfg.origin}/"),
    "transport": Json.Object({
      "type": Json.String("streamable-http"),
      "endpoint": Json.String(mcp_endpoint)
    }),
    "protocolVersions": Json.Array(versions.map(fn(v) Json.String(v) end)),
    "authentication": Json.Object({"required": Json.Boolean(cfg.auth_required?)}),
    "tools": Json.Array(tools_json)
  }
  if cfg.mcp_instructions is Some(inst) and not inst.trim.empty?
    card = card.set("instructions", Json.String(inst.trim))
  end
  if not cfg.prompts.empty?
    prompts_json = cfg.prompts.map(fn(p)
      var pobj = {"name": Json.String(p.name)}
      if p.title is Some(t) and not t.trim.empty?
        pobj = pobj.set("title", Json.String(t.trim))
      end
      if p.description is Some(d) and not d.trim.empty?
        pobj = pobj.set("description", Json.String(d.trim))
      end
      args_json = p.arguments.map(fn(a)
        var amap = {"name": Json.String(a.name), "required": Json.Boolean(a.required?)}
        if a.description is Some(ad) and not ad.trim.empty?
          amap = amap.set("description", Json.String(ad.trim))
        end
        Json.Object(amap)
      end)
      if not args_json.empty?
        pobj = pobj.set("arguments", Json.Array(args_json))
      end
      Json.Object(pobj)
    end)
    card = card.set("prompts", Json.Array(prompts_json))
  end
  if not cfg.resources.empty?
    res_json = cfg.resources.map(fn(r)
      Json.Object({
        "uri": Json.String(r.uri),
        "name": Json.String(r.name),
        "description": Json.String(r.description),
        "mimeType": Json.String(r.mime_type)
      })
    end)
    card = card.set("resources", Json.Array(res_json))
  end
  Json.Object(card)
end

fn discovery_headers(res: Api.Response, cache_control: Text) : Api.Response
  cc = if cache_control.trim.empty?
    "public, max-age=3600"
  else
    cache_control.trim
  end
  res.with_header("Cache-Control", cc)
    .with_header("X-Content-Type-Options", "nosniff")
    .with_header("Access-Control-Allow-Origin", "*")
end

## HTTP `200 OK` Markdown response serving `/llms.txt`.
fn llms_txt_response(cfg: DiscoveryConfig) : Api.Response
  discovery_headers(
    Api.Response(
      status: 200,
      headers: [("Content-Type", "text/markdown; charset=utf-8")],
      body: llms_txt(cfg).bytes
    ),
    cfg.cache_control
  )
end

## HTTP `200 OK` Markdown response serving `/llms-full.txt`.
fn llms_full_txt_response(cfg: DiscoveryConfig) : Api.Response
  discovery_headers(
    Api.Response(
      status: 200,
      headers: [("Content-Type", "text/markdown; charset=utf-8")],
      body: llms_full_txt(cfg).bytes
    ),
    cfg.cache_control
  )
end

## HTTP `200 OK` JSON response serving `/.well-known/mcp.json`.
fn mcp_card_response(cfg: DiscoveryConfig) : Api.Response
  pretty = "#{mcp_server_card_json(cfg).pretty}\n"
  discovery_headers(
    Api.Response(
      status: 200,
      headers: [("Content-Type", "application/json; charset=utf-8")],
      body: pretty.bytes
    ),
    cfg.cache_control
  )
end

## Returns a `404` OAuth discovery response advertising that no authorization is needed for MCP.
fn oauth_no_auth_response(cfg: DiscoveryConfig) : Api.Response
  mcp_endpoint = case cfg.mcp_path
    Some(mp) if not mp.trim.empty?: join_origin_path(cfg.origin, mp)
    Some(_) | None: "#{cfg.origin}/mcp"
  end
  body = Json.Object({
    "error": Json.String("no_authorization_required"),
    "error_description": Json.String(
      "This server requires no authorization. Connect to #{mcp_endpoint} without credentials."
    )
  })
  Api.encoded_json_response(404, body)
    .with_header("Cache-Control", "public, max-age=86400")
    .with_header("X-Content-Type-Options", "nosniff")
    .with_header("Access-Control-Allow-Origin", "*")
end

## True when `path` is one of the standard OAuth / OIDC metadata probe routes (`/.well-known/oauth-*`, `/.well-known/openid-configuration`).
fn oauth_probe_path?(path: Text) : Bool
  clean = (path.trim.split("?").first or "").trim
  for prefix in [
    "/.well-known/oauth-protected-resource",
    "/.well-known/oauth-authorization-server",
    "/.well-known/openid-configuration"
  ]
    if clean == prefix or clean.starts_with?("#{prefix}/")
      return true
    end
  end
  false
end

struct DemoPassageInput
  ref: Text
  work: Option(Text)
end

fn validate_demo_passage(i: DemoPassageInput) : Changeset.Changeset(DemoPassageInput)
  Changeset.new(i).require_non_empty("ref", i.ref)
end

test "Arvo.Discovery projects ActionSpec into /llms.txt, /llms-full.txt, /.well-known/mcp.json, and OAuth probes"
  spec = Action.define("get_passage", "Return canonical verses for a Scripture reference.", validate_demo_passage)
    .with_title("Get Passage")
    .with_read_only_annotations
  route = from_action(spec, "get", "/v1/passages/:ref")
  prompt = Mcp.prompt_def(
    "exegesis",
    Some("Exegesis"),
    Some("Study a verse in context"),
    [Mcp.prompt_arg("ref", Some("Passage reference"), true)]
  )
  cfg = config(
    "https://study.example/",
    "study-api",
    "Study API",
    "1.0.0",
    "Openly licensed study resources."
  )
    .with_intro("Agents may use GET /v1 or POST /mcp.")
    .with_mcp_instructions("Quote only returned text.")
    .with_citation_rules(["Quote verbatim.", "Name author, work, and license."])
    .with_section(
      "Data",
      [DiscoveryLink(label: "Dataset archive", url: "https://study.example/dataset.zip", description: Some("Signed zip"))]
    )
    .with_footer_section("Dataset", "Archived at https://study.example/dataset.zip.")
    .with_route(route)
    .with_prompts([prompt])

  # /llms.txt
  llms = llms_txt(cfg)
  assert llms.contains?("[API documentation](https://study.example/llms-full.txt)")
  assert llms.contains?("[OpenAPI document](https://study.example/v1/openapi.json)")
  assert llms.contains?("[MCP endpoint](https://study.example/mcp)")
  assert llms.contains?("[MCP server card](https://study.example/.well-known/mcp.json)")
  assert llms.contains?("[Citation rules](https://study.example/llms-full.txt#citation-rules)")
  assert llms.contains?("[Dataset archive](https://study.example/dataset.zip)")
  assert llms.contains?("2026-07-28, 2025-11-25, 2025-06-18, 2025-03-26")

  # /llms-full.txt (including path param, optional unwrapped nullable field, citation rules, prompts)
  full = llms_full_txt(cfg)
  assert full.contains?("## Citation rules")
  assert full.contains?("### get_passage")
  assert full.contains?("GET /v1/passages/:ref")
  assert full.contains?("`ref` (path, required, string)")
  assert full.contains?("`work` (query, optional, string)")
  assert full.contains?("### Prompts")
  assert full.contains?("`exegesis`: Study a verse in context")
  assert full.contains?("## Dataset")

  # /.well-known/mcp.json matches ActionSpec tool + annotations + prompts
  card_res = mcp_card_response(cfg)
  assert card_res.status == 200
  assert card_res.header("Content-Type") == Some("application/json; charset=utf-8")
  assert card_res.header("Access-Control-Allow-Origin") == Some("*")
  card_doc = case Json.parse(card_res.text)
    Ok(j): j
    Error(_): stop "card json"
  end
  assert card_doc.text_at("transport.endpoint") == Some("https://study.example/mcp")
  assert card_doc.path("authentication.required") == Some(Json.Boolean(false))
  assert card_doc.text_at("tools.0.name") == Some("get_passage")
  assert card_doc.path("tools.0.annotations.readOnlyHint") == Some(Json.Boolean(true))
  assert card_doc.path("tools.0.annotations.destructiveHint") == Some(Json.Boolean(false))
  assert card_doc.path("tools.0.annotations.idempotentHint") == Some(Json.Boolean(true))
  assert card_doc.path("tools.0.annotations.openWorldHint") == Some(Json.Boolean(false))
  assert card_doc.text_at("prompts.0.name") == Some("exegesis")

  # OAuth probes
  assert oauth_probe_path?("/.well-known/oauth-protected-resource")
  assert oauth_probe_path?("/.well-known/oauth-protected-resource/mcp")
  assert oauth_probe_path?("/.well-known/oauth-authorization-server")
  assert not oauth_probe_path?("/.well-known/mcp.json")
  oa = oauth_no_auth_response(cfg)
  assert oa.status == 404
  assert oa.text.contains?("no_authorization_required")
  assert oa.text.contains?("https://study.example/mcp")
end
