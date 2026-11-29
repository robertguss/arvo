## Reusable Streamable HTTP MCP (Model Context Protocol) JSON-RPC 2.0 server primitives.
## Supports multi-version protocol negotiation (`2026-07-28`, `2025-11-25`, `2025-06-18`,
## `2025-03-26`), Prompts (`prompts/list`, `prompts/get`), full `ToolAnnotations`,
## Origin allowlist validation, and signed HMAC `Mcp-Session-Id` verification.
## Uses explicit action enums so Mo route handlers retain all capabilities without closures (`E0091`).
module Arvo.Mcp
expose protocol_2026_07_28,
protocol_2025_11_25,
protocol_2025_06_18,
protocol_2025_03_26,
latest_protocol_version,
default_protocol_version,
supported_protocol_versions,
default_session_ttl_seconds,
err_parse,
err_invalid_request,
err_method_not_found,
err_invalid_params,
err_internal,
err_rate_limited,
err_session_not_found,
ServerInfo(..),
ServerConfig(..),
ToolAnnotations(..),
ToolDef(..),
ResourceDef(..),
PromptArgument(..),
PromptDef(..),
PromptRole(..),
PromptContent(..),
PromptMessage(..),
PromptResult(..),
ToolContent(..),
ToolCallResult(..),
ResourceContent(..),
RpcId(..),
RpcRequest(..),
RpcError(..),
McpRequestMeta(..),
McpAction(..),
McpActionV2(..),
McpDispatch(..),
modern_protocol?,
negotiate_protocol_version,
default_annotations,
read_only_annotations,
tool,
with_title,
with_read_only,
with_destructive,
with_idempotent,
with_open_world,
with_annotations,
with_output_schema,
server_config,
from_server_info,
with_server_title,
with_server_description,
with_website_url,
with_instructions,
with_protocol_versions,
with_allowed_origins,
with_session_ttl,
prompt_arg,
prompt_def,
validate_prompt_get,
render_prompt_template,
validate_origin,
mint_session_id,
verify_session_id,
session_not_found,
rate_limited_response,
inspect_request,
object_schema,
parse_request,
dispatch,
dispatch_v2,
dispatch_with_sessions,
finalize_response,
json_rpc_ok,
json_rpc_error,
tool_response,
tool_ok,
tool_ok_for_version,
tool_error,
resource_response,
prompt_response,
prompt_ok
use Api
use Crypto
use Json

protocol_2026_07_28 = "2026-07-28"
protocol_2025_11_25 = "2025-11-25"
protocol_2025_06_18 = "2025-06-18"
protocol_2025_03_26 = "2025-03-26"
latest_protocol_version = "2026-07-28"
default_protocol_version = "2025-03-26"
supported_protocol_versions = [
  "2026-07-28",
  "2025-11-25",
  "2025-06-18",
  "2025-03-26"
]
default_session_ttl_seconds = 86400
protocol_header_name = "MCP-Protocol-Version"
session_header_name = "Mcp-Session-Id"
modern_meta_key = "io.modelcontextprotocol/protocolVersion"
err_parse = -32700
err_invalid_request = -32600
err_method_not_found = -32601
err_invalid_params = -32602
err_internal = -32603
err_rate_limited = -32000
err_session_not_found = -32001

## Legacy server metadata advertised in the MCP `initialize` response.
struct ServerInfo
  name: Text
  version: Text
  protocol_version: Text
  instructions: Option(Text)
end

## Full MCP v2 server configuration with protocol negotiation, Origin allowlist, and session TTL.
struct ServerConfig
  name: Text
  title: Option(Text)
  version: Text
  description: Option(Text)
  website_url: Option(Text)
  instructions: Option(Text)
  protocol_versions: List(Text)
  allowed_origins: Option(List(Text))
  session_ttl_seconds: Int
end

## MCP tool behavioral hints emitted in `tools/list` (`annotations`).
struct ToolAnnotations
  title: Option(Text)
  read_only_hint: Option(Bool)
  destructive_hint: Option(Bool)
  idempotent_hint: Option(Bool)
  open_world_hint: Option(Bool)
end

## Tool declaration returned in `tools/list` and validated on `tools/call`.
struct ToolDef
  name: Text
  title: Option(Text)
  description: Text
  input_schema: Json
  output_schema: Option(Json)
  read_only?: Bool
  annotations: ToolAnnotations
end

## Resource declaration advertised in `resources/list`.
struct ResourceDef
  uri: Text
  name: Text
  description: Text
  mime_type: Text
end

## Argument declaration on an MCP Prompt (`prompts/list` & `prompts/get`).
struct PromptArgument
  name: Text
  description: Option(Text)
  required?: Bool
end

## Reusable MCP Prompt template advertised in `prompts/list`.
struct PromptDef
  name: Text
  title: Option(Text)
  description: Option(Text)
  arguments: List(PromptArgument)
end

## Speaker role inside an MCP `prompts/get` message.
enum PromptRole
  User
  Assistant
end

## Content payload inside a `PromptMessage`.
enum PromptContent
  PromptText(text: Text)
  PromptResource(resource: ResourceContent)
end

## Single structured message returned inside `prompts/get`.
struct PromptMessage
  role: PromptRole
  content: PromptContent
end

## Complete `prompts/get` JSON-RPC result payload.
struct PromptResult
  description: Option(Text)
  messages: List(PromptMessage)
end

## Structured or plain-text content item returned inside `tools/call`.
enum ToolContent
  TextContent(text: Text)
  JsonContent(data: Json)
end

## Complete result payload returned from an MCP tool handler.
struct ToolCallResult
  content: List(ToolContent)
  is_error?: Bool
  structured_content: Option(Json)
end

## Resource payload item returned inside `resources/read`.
struct ResourceContent
  uri: Text
  mime_type: Text
  text: Text
end

## JSON-RPC 2.0 request/response identifier.
enum RpcId
  IdInt(Int)
  IdText(Text)
  IdNull
end

## Parsed JSON-RPC 2.0 request envelope.
struct RpcRequest
  id: Option(RpcId)
  method: Text
  params: Json
end

## JSON-RPC 2.0 error object.
struct RpcError
  code: Int
  message: Text
  data: Option(Json)
end

## Result of legacy `dispatch`: either an immediate protocol `Respond`, or a validated `CallTool` / `ReadResource`
## dispatched directly by the caller's capability-bearing route handler.
enum McpAction
  Respond(Api.Response)
  CallTool(id: RpcId, name: Text, arguments: Json)
  ReadResource(id: RpcId, uri: Text)
end

## Pre-dispatch metadata extracted from an incoming MCP HTTP request without mutating handlers.
struct McpRequestMeta
  protocol_version: Text
  modern?: Bool
  method: Option(Text)
  id: Option(RpcId)
  session_id: Option(Text)
end

## Result of v2 `dispatch_v2` / `dispatch_with_sessions`, adding Prompts support.
enum McpActionV2
  RespondV2(Api.Response)
  CallToolV2(id: RpcId, name: Text, arguments: Json)
  ReadResourceV2(id: RpcId, uri: Text)
  GetPromptV2(id: RpcId, name: Text, arguments: Map(Text, Text))
end

## Complete v2 dispatch envelope carrying the negotiated protocol revision and optional session id.
struct McpDispatch
  protocol_version: Text
  session_id: Option(Text)
  action: McpActionV2
end

## True when `version` is the stateless `2026-07-28` MCP protocol revision.
fn modern_protocol?(version: Text) : Bool
  version.trim == protocol_2026_07_28
end

## Negotiates an MCP protocol revision given the client's `requested` version, `supported` list,
## and `fallback`. Returns `requested` when supported, otherwise `supported.first` or `fallback`.
fn negotiate_protocol_version(
  requested: Option(Text),
  supported: List(Text),
  fallback: Text
) : Text
  examples
    negotiate_protocol_version(Some("2026-07-28"), supported_protocol_versions, "2025-03-26") ==
      "2026-07-28"
    negotiate_protocol_version(Some("2025-11-25"), supported_protocol_versions, "2025-03-26") ==
      "2025-11-25"
    negotiate_protocol_version(Some("2025-06-18"), supported_protocol_versions, "2026-07-28") ==
      "2025-06-18"
    negotiate_protocol_version(Some("2024-01-01"), supported_protocol_versions, "2025-03-26") ==
      "2026-07-28"
    negotiate_protocol_version(None, supported_protocol_versions, "2025-03-26") == "2025-03-26"
  end

  clean_supported = supported.map(fn(s) s.trim end).filter(fn(s) not s.empty? end)
  eff_fallback = if not fallback.trim.empty?
    fallback.trim
  else
    clean_supported.first or latest_protocol_version
  end
  case requested
    Some(raw) if not raw.trim.empty?:
      req_v = raw.trim
      if clean_supported.contains?(req_v)
        req_v
      else
        clean_supported.first or eff_fallback
      end
    Some(_) | None: eff_fallback
  end
end

## Default minimal `ToolAnnotations` setting only `readOnlyHint`.
fn default_annotations(read_only?: Bool) : ToolAnnotations
  ToolAnnotations(
    title: None,
    read_only_hint: Some(read_only?),
    destructive_hint: None,
    idempotent_hint: None,
    open_world_hint: None
  )
end

## Convenience `ToolAnnotations` for read-only, non-destructive, idempotent, closed-world tools.
fn read_only_annotations() : ToolAnnotations
  ToolAnnotations(
    title: None,
    read_only_hint: Some(true),
    destructive_hint: Some(false),
    idempotent_hint: Some(true),
    open_world_hint: Some(false)
  )
end

## Constructs a `ToolDef` with `name`, `description`, and `input_schema`.
fn tool(name: Text, description: Text, input_schema: Json) : ToolDef
  ToolDef(
    name: name.trim,
    title: None,
    description: description,
    input_schema: input_schema,
    output_schema: None,
    read_only?: false,
    annotations: default_annotations(false)
  )
end

## Sets both top-level `title` and `annotations.title` on `t`.
fn with_title(t: ToolDef, title: Text) : ToolDef
  var next = t
  clean = title.trim
  val = if clean.empty?
    None
  else
    Some(clean)
  end
  next.title = val
  var ann = next.annotations
  ann.title = val
  next.annotations = ann
  next
end

## Sets `read_only?` and `annotations.read_only_hint` on `t`.
fn with_read_only(t: ToolDef, read_only?: Bool) : ToolDef
  var next = t
  next.read_only? = read_only?
  var ann = next.annotations
  ann.read_only_hint = Some(read_only?)
  next.annotations = ann
  next
end

## Sets `annotations.destructive_hint` on `t`.
fn with_destructive(t: ToolDef, destructive?: Bool) : ToolDef
  var next = t
  var ann = next.annotations
  ann.destructive_hint = Some(destructive?)
  next.annotations = ann
  next
end

## Sets `annotations.idempotent_hint` on `t`.
fn with_idempotent(t: ToolDef, idempotent?: Bool) : ToolDef
  var next = t
  var ann = next.annotations
  ann.idempotent_hint = Some(idempotent?)
  next.annotations = ann
  next
end

## Sets `annotations.open_world_hint` on `t`.
fn with_open_world(t: ToolDef, open_world?: Bool) : ToolDef
  var next = t
  var ann = next.annotations
  ann.open_world_hint = Some(open_world?)
  next.annotations = ann
  next
end

## Replaces `t.annotations` (syncing `read_only?` when `read_only_hint` is provided).
fn with_annotations(t: ToolDef, ann: ToolAnnotations) : ToolDef
  var next = t
  next.annotations = ann
  if ann.read_only_hint is Some(ro)
    next.read_only? = ro
  end
  next
end

## Attaches an optional MCP `outputSchema` JSON Schema to `t`.
fn with_output_schema(t: ToolDef, schema: Json) : ToolDef
  var next = t
  next.output_schema = Some(schema)
  next
end

## Creates a `ServerConfig` supporting all standard MCP protocol revisions (`2026-07-28` down to `2025-03-26`).
fn server_config(name: Text, version: Text) : ServerConfig
  ServerConfig(
    name: name.trim,
    title: None,
    version: version.trim,
    description: None,
    website_url: None,
    instructions: None,
    protocol_versions: supported_protocol_versions,
    allowed_origins: None,
    session_ttl_seconds: default_session_ttl_seconds
  )
end

## Upgrades a legacy `ServerInfo` into a `ServerConfig` preserving `protocol_version` and `instructions`.
fn from_server_info(s: ServerInfo) : ServerConfig
  ver = if s.protocol_version.trim.empty?
    default_protocol_version
  else
    s.protocol_version.trim
  end
  versions = if supported_protocol_versions.contains?(ver)
    supported_protocol_versions
  else
    [ver].concat(supported_protocol_versions)
  end
  ServerConfig(
    name: s.name,
    title: None,
    version: s.version,
    description: None,
    website_url: None,
    instructions: s.instructions,
    protocol_versions: versions,
    allowed_origins: None,
    session_ttl_seconds: default_session_ttl_seconds
  )
end

## Sets human-readable display `title` on `ServerConfig`.
fn with_server_title(cfg: ServerConfig, title: Text) : ServerConfig
  var next = cfg
  clean = title.trim
  next.title = if clean.empty?
    None
  else
    Some(clean)
  end
  next
end

## Sets server `description` advertised in `initialize.serverInfo`.
fn with_server_description(cfg: ServerConfig, description: Text) : ServerConfig
  var next = cfg
  clean = description.trim
  next.description = if clean.empty?
    None
  else
    Some(clean)
  end
  next
end

## Sets optional `websiteUrl` advertised in `initialize.serverInfo`.
fn with_website_url(cfg: ServerConfig, url: Text) : ServerConfig
  var next = cfg
  clean = url.trim
  next.website_url = if clean.empty?
    None
  else
    Some(clean)
  end
  next
end

## Sets `instructions` system prompt guidance advertised in `initialize`.
fn with_instructions(cfg: ServerConfig, instructions: Text) : ServerConfig
  var next = cfg
  clean = instructions.trim
  next.instructions = if clean.empty?
    None
  else
    Some(clean)
  end
  next
end

## Overrides the supported protocol revisions (ordered newest/preferred first).
fn with_protocol_versions(cfg: ServerConfig, versions: List(Text)) : ServerConfig
  var next = cfg
  next.protocol_versions = versions
  next
end

## Enables browser `Origin` header enforcement against `origins` (`Origin: null` is always rejected).
fn with_allowed_origins(cfg: ServerConfig, origins: List(Text)) : ServerConfig
  var next = cfg
  next.allowed_origins = Some(origins)
  next
end

## Configures legacy `Mcp-Session-Id` lifetime in seconds (default 86400s).
fn with_session_ttl(cfg: ServerConfig, ttl_seconds: Int) : ServerConfig
  var next = cfg
  next.session_ttl_seconds = if ttl_seconds < 1
    1
  else
    ttl_seconds
  end
  next
end

## Constructs an MCP `PromptArgument`.
fn prompt_arg(name: Text, description: Option(Text), required?: Bool) : PromptArgument
  PromptArgument(name: name.trim, description: description, required?: required?)
end

## Constructs an MCP `PromptDef`.
fn prompt_def(
  name: Text,
  title: Option(Text),
  description: Option(Text),
  arguments: List(PromptArgument)
) : PromptDef
  PromptDef(name: name.trim, title: title, description: description, arguments: arguments)
end

## Helper constructing a JSON Schema `"object"` definition with properties and required keys.
fn object_schema(properties: Map(Text, Json), required: List(Text)) : Json
  Json.Object({
    "type": Json.String("object"),
    "properties": Json.Object(properties),
    "required": Json.Array(required.map(fn(r) Json.String(r) end))
  })
end

fn json_http(status: Int, body: Json) : Api.Response
  Api.encoded_json_response(status, body).with_header(
    "Content-Type",
    "application/json; charset=utf-8"
  )
end

fn rpc_id_to_json(id: RpcId) : Json
  case id
    IdInt(n): Json.int(n)
    IdText(s): Json.String(s)
    IdNull: Json.Null
  end
end

## Encodes a successful JSON-RPC 2.0 response (`200 OK`).
fn json_rpc_ok(id: RpcId, result: Json) : Api.Response
  json_http(
    200,
    Json.Object({"jsonrpc": Json.String("2.0"), "id": rpc_id_to_json(id), "result": result})
  )
end

## Encodes a JSON-RPC 2.0 error response (`400` on parse/invalid-request, `200` on RPC errors).
fn json_rpc_error(id: RpcId, err: RpcError) : Api.Response
  http_status = if err.code == err_parse or err.code == err_invalid_request: 400 else: 200
  var err_fields = {"code": Json.int(err.code), "message": Json.String(err.message)}
  case err.data
    Some(d): err_fields = err_fields.set("data", d)
    None: Unit
  end
  json_http(
    http_status,
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": rpc_id_to_json(id),
      "error": Json.Object(err_fields)
    })
  )
end

fn parse_rpc_id(val: Json) : Result(RpcId, RpcError)
  case val
    Json.Null: Ok(IdNull)
    Json.String(s): Ok(IdText(s))
    Json.Number(n):
      case n.to_int
        Some(i): Ok(IdInt(i))
        None: Error(
          RpcError(
            code: err_invalid_request,
            message: "id must be an integer, string, or null",
            data: None
          )
        )
      end
    Json.Boolean(_) | Json.Array(_) | Json.Object(_): Error(
      RpcError(
        code: err_invalid_request,
        message: "id must be an integer, string, or null",
        data: None
      )
    )
  end
end

## Parses an incoming `Api.Request` into a validated JSON-RPC 2.0 `RpcRequest`.
fn parse_request(req: Api.Request) : Result(RpcRequest, RpcError)
  if req.method.ascii_uppercase != "POST"
    return Error(
      RpcError(code: err_invalid_request, message: "MCP requests must use POST", data: None)
    )
  end
  body_text = case req.text
    Some(t): t
    None: return Error(
      RpcError(code: err_parse, message: "request body must be valid UTF-8", data: None)
    )
  end
  parsed = case Json.parse(body_text)
    Ok(j): j
    Error(_): return Error(RpcError(code: err_parse, message: "malformed JSON payload", data: None))
  end
  fields = case parsed
    Json.Object(m): m
    Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Array(_): return Error(
      RpcError(code: err_invalid_request, message: "JSON-RPC payload must be an object", data: None)
    )
  end

  if fields.get("jsonrpc") != Some(Json.String("2.0"))
    return Error(RpcError(code: err_invalid_request, message: "jsonrpc must be '2.0'", data: None))
  end
  method = case fields.get("method")
    Some(Json.String(m)) if not m.trim.empty?: m.trim
    Some(_) | None: return Error(
      RpcError(code: err_invalid_request, message: "method must be a non-empty string", data: None)
    )
  end
  id_opt = case fields.get("id")
    None: None
    Some(raw_id): Some(try parse_rpc_id(raw_id))
  end
  params = case fields.get("params")
    None | Some(Json.Null): Json.Object({})
    Some(p): p
  end
  Ok(RpcRequest(id: id_opt, method: method, params: params))
end

fn format_tool_def(t: ToolDef) : Json
  var ann_map = {"readOnlyHint": Json.Boolean(t.annotations.read_only_hint or t.read_only?)}
  if t.annotations.title is Some(at) and not at.trim.empty?
    ann_map = ann_map.set("title", Json.String(at.trim))
  end
  if t.annotations.destructive_hint is Some(dh)
    ann_map = ann_map.set("destructiveHint", Json.Boolean(dh))
  end
  if t.annotations.idempotent_hint is Some(ih)
    ann_map = ann_map.set("idempotentHint", Json.Boolean(ih))
  end
  if t.annotations.open_world_hint is Some(ow)
    ann_map = ann_map.set("openWorldHint", Json.Boolean(ow))
  end
  var obj = {
    "name": Json.String(t.name),
    "description": Json.String(t.description),
    "inputSchema": t.input_schema,
    "annotations": Json.Object(ann_map)
  }
  if t.title is Some(tt) and not tt.trim.empty?
    obj = obj.set("title", Json.String(tt.trim))
  end
  if t.output_schema is Some(os)
    obj = obj.set("outputSchema", os)
  end
  Json.Object(obj)
end

fn format_resource_def(r: ResourceDef) : Json
  Json.Object({
    "uri": Json.String(r.uri),
    "name": Json.String(r.name),
    "description": Json.String(r.description),
    "mimeType": Json.String(r.mime_type)
  })
end

fn format_prompt_def(p: PromptDef) : Json
  var obj = {"name": Json.String(p.name)}
  if p.title is Some(t) and not t.trim.empty?
    obj = obj.set("title", Json.String(t.trim))
  end
  if p.description is Some(d) and not d.trim.empty?
    obj = obj.set("description", Json.String(d.trim))
  end
  if not p.arguments.empty?
    args_json = p.arguments.map(fn(a)
      var amap = {"name": Json.String(a.name), "required": Json.Boolean(a.required?)}
      if a.description is Some(ad) and not ad.trim.empty?
        amap = amap.set("description", Json.String(ad.trim))
      end
      Json.Object(amap)
    end)
    obj = obj.set("arguments", Json.Array(args_json))
  end
  Json.Object(obj)
end

## Validates an incoming `Origin` header against `allowed_origins`.
## Absent `Origin` headers (non-browser MCP clients) are permitted; `"null"` or unlisted origins are rejected.
fn validate_origin(req: Api.Request, allowed_origins: Option(List(Text))) : Bool
  examples
    validate_origin(Api.post("/mcp").with_header("Origin", "https://app.example"), Some(["https://app.example"]))
    not validate_origin(Api.post("/mcp").with_header("Origin", "null"), Some(["https://app.example"]))
    not validate_origin(
      Api.post("/mcp").with_header("Origin", "https://evil.example"),
      Some(["https://app.example"])
    )
    validate_origin(Api.post("/mcp"), Some(["https://app.example"]))
  end

  origins = case allowed_origins
    None: return true
    Some(list): list
  end
  raw = case req.header("Origin")
    None: return true
    Some(v): v.trim
  end
  return false if raw.empty? or raw.ascii_lowercase == "null"
  origins.any?(fn(allowed) allowed.trim == raw end)
end

fn unix_seconds_mcp(t: Time) : Int
  epoch = Time.parse("1970-01-01T00:00:00Z") or t
  (t - epoch).in_milliseconds.floor_div(1000)
end

## Mints a stateless HMAC-SHA256 signed `Mcp-Session-Id` (`<hex>.<issued_unix>.<sig_b64url>`).
fn mint_session_id(secret: Text, rng: SecureRandom, now: Time) : Result(Text, Text)
  if secret.empty?
    return Error("session secret must not be empty")
  end
  nonce_hex = rng.bytes(16).to_hex
  issued_str = unix_seconds_mcp(now).to_text
  payload = "#{nonce_hex}.#{issued_str}"
  sig_b64 = Crypto.hmac_sha256(secret.bytes, payload.bytes).to_base64url
  Ok("#{payload}.#{sig_b64}")
end

## Verifies a stateless HMAC-SHA256 `Mcp-Session-Id` against `secret`, `now` (+60s skew), and `ttl_seconds`.
fn verify_session_id(secret: Text, session_id: Text, now: Time, ttl_seconds: Int) : Bool
  examples
    case Time.parse("2026-11-29T00:00:00Z")
      Some(t0):
        case mint_session_id("test-secret", SecureRandom.seeded(9), t0)
          Ok(sid):
            verify_session_id("test-secret", sid, t0 + 10.seconds, 3600) and
              not verify_session_id("test-secret", "forged.1795910400.deadbeef", t0, 3600) and
              not verify_session_id("wrong-secret", sid, t0, 3600)
          Error(_): false
        end
      None: false
    end
  end

  return false if secret.empty?
  parts = session_id.trim.split(".")
  return false if parts.size != 3
  nonce_hex = parts.get(0) or ""
  issued_str = parts.get(1) or ""
  sig_b64 = parts.get(2) or ""
  return false if nonce_hex.empty? or issued_str.empty? or sig_b64.empty?
  issued = case issued_str.to_int
    Some(n): n
    None: return false
  end
  now_secs = unix_seconds_mcp(now)
  eff_ttl = if ttl_seconds < 0
    0
  else
    ttl_seconds
  end
  return false if issued > now_secs + 60 or (now_secs - issued) > eff_ttl
  expected_sig = Crypto.hmac_sha256(secret.bytes, "#{nonce_hex}.#{issued_str}".bytes).to_base64url
  Crypto.constant_time_eq?(sig_b64.bytes, expected_sig.bytes)
end

## Returns an HTTP `404` JSON-RPC `-32001` ("Session not found") response for forged/expired sessions.
fn session_not_found(id: RpcId) : Api.Response
  json_http(
    404,
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": rpc_id_to_json(id),
      "error": Json.Object({"code": Json.int(err_session_not_found), "message": Json.String("Session not found")})
    })
  )
end

## Extracts protocol revision, JSON-RPC method/id, and `Mcp-Session-Id` without altering `req`.
fn inspect_request(
  req: Api.Request,
  supported: List(Text),
  default_ver: Text
) : McpRequestMeta
  hdr_ver = req.header(protocol_header_name).map(fn(s) s.trim end)
  sess_id = case req.header(session_header_name)
    Some(s) if not s.trim.empty?: Some(s.trim)
    Some(_) | None: None
  end
  var method = None
  var rpc_id = None
  var meta_ver = None
  var init_ver = None
  if req.method.ascii_uppercase == "POST"
    if req.text is Some(body_txt)
      if Json.parse(body_txt) is Ok(Json.Object(fields))
        if fields.get("method") is Some(Json.String(m)) and not m.trim.empty?
          method = Some(m.trim)
        end
        if fields.get("id") is Some(raw_id)
          if parse_rpc_id(raw_id) is Ok(parsed_id)
            rpc_id = Some(parsed_id)
          end
        end
        if fields.get("params") is Some(Json.Object(p))
          if p.get("protocolVersion") is Some(Json.String(iv)) and not iv.trim.empty?
            init_ver = Some(iv.trim)
          end
          if p.get("_meta") is Some(Json.Object(meta))
            if meta.get(modern_meta_key) is Some(Json.String(mv)) and not mv.trim.empty?
              meta_ver = Some(mv.trim)
            end
          end
        end
      end
    end
  end

  requested = case meta_ver
    Some(_): meta_ver
    None:
      case hdr_ver
        Some(h) if not h.empty?: Some(h)
        Some(_) | None:
          if method == Some("initialize")
            init_ver
          else
            None
          end
      end
  end
  ver = negotiate_protocol_version(requested, supported, default_ver)
  McpRequestMeta(
    protocol_version: ver,
    modern?: modern_protocol?(ver),
    method: method,
    id: rpc_id,
    session_id: sess_id
  )
end

## Formats an MCP rate-limited response matching Streamable HTTP client expectations:
## - Notifications -> `429` empty body + `Retry-After`
## - `tools/call` -> `200` `isError: true` + JSON `{error: "rate_limited", retry_after_seconds}` (`resultType: "complete"` on `2026-07-28`) + `Retry-After`
## - All other JSON-RPC requests -> `200` JSON-RPC `-32000` with `data: {retry_after_seconds}` + `Retry-After`
fn rate_limited_response(meta: McpRequestMeta, retry_after_seconds: Int) : Api.Response
  eff_retry = if retry_after_seconds < 1
    1
  else
    retry_after_seconds
  end
  retry_str = eff_retry.to_text
  case meta.id
    None:
      Api.Response(status: 429, headers: [("Retry-After", retry_str)], body: Bytes.empty)
    Some(req_id):
      msg = "Rate limit reached. Retry after #{retry_str} seconds."
      hint = Json.Object({
        "error": Json.String("rate_limited"),
        "retry_after_seconds": Json.int(eff_retry)
      })
      if meta.method == Some("tools/call")
        summary = "#{msg}\n#{hint.to_text}"
        var result_obj = {
          "content": Json.Array([
            Json.Object({"type": Json.String("text"), "text": Json.String(summary)})
          ]),
          "isError": Json.Boolean(true)
        }
        if meta.modern?
          result_obj = result_obj.set("resultType", Json.String("complete"))
        end
        json_rpc_ok(req_id, Json.Object(result_obj)).with_header("Retry-After", retry_str)
      else
        json_rpc_error(
          req_id,
          RpcError(
            code: err_rate_limited,
            message: msg,
            data: Some(Json.Object({"retry_after_seconds": Json.int(eff_retry)}))
          )
        ).with_header("Retry-After", retry_str)
      end
  end
end

## Validates `prompts/get` JSON-RPC params against `prompts`, enforcing required arguments.
fn validate_prompt_get(
  _req_id: RpcId,
  params: Json,
  prompts: List(PromptDef)
) : Result((Text, Map(Text, Text)), RpcError)
  examples
    validate_prompt_get(
      IdInt(1),
      Json.Object({"name": Json.String("exegesis"), "arguments": Json.Object({})}),
      [prompt_def("exegesis", None, None, [prompt_arg("ref", None, true)])]
    ) is
      Error(_)
    validate_prompt_get(
      IdInt(1),
      Json.Object({
        "name": Json.String("exegesis"),
        "arguments": Json.Object({"ref": Json.String("Rom 8:28")})
      }),
      [prompt_def("exegesis", None, None, [prompt_arg("ref", None, true)])]
    ) ==
      Ok(("exegesis", {"ref": "Rom 8:28"}))
  end

  p_fields = case params
    Json.Object(m): m
    Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Array(_): return Error(
      RpcError(code: err_invalid_params, message: "prompts/get params must be an object", data: None)
    )
  end
  prompt_name = case p_fields.get("name")
    Some(Json.String(n)) if not n.trim.empty?: n.trim
    Some(_) | None: return Error(
      RpcError(code: err_invalid_params, message: "prompts/get requires string 'name'", data: None)
    )
  end
  p_def = case prompts.find(fn(p) p.name == prompt_name end)
    Some(p): p
    None: return Error(
      RpcError(code: err_invalid_params, message: "unknown prompt '#{prompt_name}'", data: None)
    )
  end
  var args_map = {}
  case p_fields.get("arguments")
    None | Some(Json.Null): Unit
    Some(Json.Object(raw_args)):
      for (k, v) in raw_args.entries
        str_val = case v
          Json.String(s): s
          Json.Null | Json.Boolean(_) | Json.Number(_) | Json.Array(_) | Json.Object(_): return Error(
            RpcError(
              code: err_invalid_params,
              message: "prompt argument '#{k}' must be a string",
              data: None
            )
          )
        end
        args_map = args_map.set(k, str_val)
      end
    Some(_): return Error(
      RpcError(
        code: err_invalid_params,
        message: "prompt arguments must be an object",
        data: None
      )
    )
  end
  for arg in p_def.arguments
    if arg.required?
      present? = case args_map.get(arg.name)
        Some(v) if not v.trim.empty?: true
        Some(_) | None: false
      end
      if not present?
        return Error(
          RpcError(
            code: err_invalid_params,
            message: "missing required prompt argument '#{arg.name}'",
            data: None
          )
        )
      end
    end
  end
  Ok((prompt_name, args_map))
end

## Replaces `{{name}}` placeholders in `template` using string entries from `args`.
fn render_prompt_template(template: Text, args: Map(Text, Text)) : Text
  var out = template
  for (k, v) in args.entries
    out = out.replace("{{#{k}}}", v)
  end
  out
end

fn build_initialize_result(
  cfg: ServerConfig,
  negotiated_ver: Text,
  tools: List(ToolDef),
  resources: List(ResourceDef),
  prompts: List(PromptDef)
) : Json
  var caps = {}
  if not tools.empty?
    caps = caps.set("tools", Json.Object({}))
  end
  if not resources.empty?
    caps = caps.set("resources", Json.Object({}))
  end
  if not prompts.empty?
    caps = caps.set("prompts", Json.Object({}))
  end
  if caps.empty?
    caps = caps.set("tools", Json.Object({}))
  end

  var s_info = {"name": Json.String(cfg.name), "version": Json.String(cfg.version)}
  if cfg.title is Some(st) and not st.trim.empty?
    s_info = s_info.set("title", Json.String(st.trim))
  end
  if cfg.description is Some(sd) and not sd.trim.empty?
    s_info = s_info.set("description", Json.String(sd.trim))
  end
  if cfg.website_url is Some(wu) and not wu.trim.empty?
    s_info = s_info.set("websiteUrl", Json.String(wu.trim))
  end

  var res_obj = {
    "protocolVersion": Json.String(negotiated_ver),
    "capabilities": Json.Object(caps),
    "serverInfo": Json.Object(s_info)
  }
  case cfg.instructions
    Some(inst) if not inst.trim.empty?: res_obj = res_obj.set("instructions", Json.String(inst))
    Some(_) | None: Unit
  end
  Json.Object(res_obj)
end

## Attaches `MCP-Protocol-Version` (and `Mcp-Session-Id` when present) onto `res`.
fn finalize_response(
  res: Api.Response,
  protocol_version: Text,
  session_id: Option(Text)
) : Api.Response
  var out = res.with_header(protocol_header_name, protocol_version)
  if session_id is Some(sid) and not sid.trim.empty?
    out = out.with_header(session_header_name, sid.trim)
  end
  out
end

fn validate_rpc_method(
  req_id: RpcId,
  rpc: RpcRequest,
  cfg: ServerConfig,
  req_ver: Text,
  tools: List(ToolDef),
  resources: List(ResourceDef),
  prompts: List(PromptDef)
) : McpDispatch
  if rpc.method == "initialize"
    client_req_ver = case rpc.params
      Json.Object(pf):
        case pf.get("protocolVersion")
          Some(Json.String(v)) if not v.trim.empty?: Some(v.trim)
          Some(_) | None: None
        end
      Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Array(_): None
    end
    neg_ver = negotiate_protocol_version(
      client_req_ver,
      cfg.protocol_versions,
      cfg.protocol_versions.first or latest_protocol_version
    )
    init_res = json_rpc_ok(req_id, build_initialize_result(cfg, neg_ver, tools, resources, prompts))
      .with_header(protocol_header_name, neg_ver)
    return McpDispatch(protocol_version: neg_ver, session_id: None, action: RespondV2(init_res))
  end

  if rpc.method == "ping"
    return McpDispatch(
      protocol_version: req_ver,
      session_id: None,
      action: RespondV2(finalize_response(json_rpc_ok(req_id, Json.Object({})), req_ver, None))
    )
  end

  if rpc.method == "tools/list"
    res = json_rpc_ok(req_id, Json.Object({"tools": Json.Array(tools.map(format_tool_def))}))
    return McpDispatch(
      protocol_version: req_ver,
      session_id: None,
      action: RespondV2(finalize_response(res, req_ver, None))
    )
  end

  if rpc.method == "resources/list"
    res = json_rpc_ok(
      req_id,
      Json.Object({"resources": Json.Array(resources.map(format_resource_def))})
    )
    return McpDispatch(
      protocol_version: req_ver,
      session_id: None,
      action: RespondV2(finalize_response(res, req_ver, None))
    )
  end

  if rpc.method == "prompts/list"
    res = json_rpc_ok(
      req_id,
      Json.Object({"prompts": Json.Array(prompts.map(format_prompt_def))})
    )
    return McpDispatch(
      protocol_version: req_ver,
      session_id: None,
      action: RespondV2(finalize_response(res, req_ver, None))
    )
  end

  if rpc.method == "tools/call"
    p_fields = case rpc.params
      Json.Object(m): m
      Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Array(_): return McpDispatch(
        protocol_version: req_ver,
        session_id: None,
        action: RespondV2(
          finalize_response(
            json_rpc_error(
              req_id,
              RpcError(
                code: err_invalid_params,
                message: "tools/call params must be an object",
                data: None
              )
            ),
            req_ver,
            None
          )
        )
      )
    end
    tool_name = case p_fields.get("name")
      Some(Json.String(n)) if not n.trim.empty?: n.trim
      Some(_) | None: return McpDispatch(
        protocol_version: req_ver,
        session_id: None,
        action: RespondV2(
          finalize_response(
            json_rpc_error(
              req_id,
              RpcError(
                code: err_invalid_params,
                message: "tools/call requires string 'name'",
                data: None
              )
            ),
            req_ver,
            None
          )
        )
      )
    end
    if not tools.any?(fn(t) t.name == tool_name end)
      return McpDispatch(
        protocol_version: req_ver,
        session_id: None,
        action: RespondV2(
          finalize_response(
            json_rpc_error(
              req_id,
              RpcError(code: err_invalid_params, message: "unknown tool '#{tool_name}'", data: None)
            ),
            req_ver,
            None
          )
        )
      )
    end
    args = case p_fields.get("arguments")
      None | Some(Json.Null): Json.Object({})
      Some(Json.Object(a)): Json.Object(a)
      Some(_): return McpDispatch(
        protocol_version: req_ver,
        session_id: None,
        action: RespondV2(
          finalize_response(
            json_rpc_error(
              req_id,
              RpcError(
                code: err_invalid_params,
                message: "tool arguments must be an object",
                data: None
              )
            ),
            req_ver,
            None
          )
        )
      )
    end
    return McpDispatch(
      protocol_version: req_ver,
      session_id: None,
      action: CallToolV2(id: req_id, name: tool_name, arguments: args)
    )
  end

  if rpc.method == "resources/read"
    p_fields = case rpc.params
      Json.Object(m): m
      Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Array(_): return McpDispatch(
        protocol_version: req_ver,
        session_id: None,
        action: RespondV2(
          finalize_response(
            json_rpc_error(
              req_id,
              RpcError(
                code: err_invalid_params,
                message: "resources/read params must be an object",
                data: None
              )
            ),
            req_ver,
            None
          )
        )
      )
    end
    uri = case p_fields.get("uri")
      Some(Json.String(u)) if not u.trim.empty?: u.trim
      Some(_) | None: return McpDispatch(
        protocol_version: req_ver,
        session_id: None,
        action: RespondV2(
          finalize_response(
            json_rpc_error(
              req_id,
              RpcError(
                code: err_invalid_params,
                message: "resources/read requires string 'uri'",
                data: None
              )
            ),
            req_ver,
            None
          )
        )
      )
    end
    return McpDispatch(
      protocol_version: req_ver,
      session_id: None,
      action: ReadResourceV2(id: req_id, uri: uri)
    )
  end

  if rpc.method == "prompts/get"
    return case validate_prompt_get(req_id, rpc.params, prompts)
      Error(err): McpDispatch(
        protocol_version: req_ver,
        session_id: None,
        action: RespondV2(finalize_response(json_rpc_error(req_id, err), req_ver, None))
      )
      Ok((pname, pargs)): McpDispatch(
        protocol_version: req_ver,
        session_id: None,
        action: GetPromptV2(id: req_id, name: pname, arguments: pargs)
      )
    end
  end

  McpDispatch(
    protocol_version: req_ver,
    session_id: None,
    action: RespondV2(
      finalize_response(
        json_rpc_error(
          req_id,
          RpcError(
            code: err_method_not_found,
            message: "method '#{rpc.method}' not found",
            data: None
          )
        ),
        req_ver,
        None
      )
    )
  )
end

## Validates and dispatches an MCP v2 Streamable HTTP request (multi-version, Prompts, Origin check).
fn dispatch_v2(
  req: Api.Request,
  cfg: ServerConfig,
  tools: List(ToolDef),
  resources: List(ResourceDef),
  prompts: List(PromptDef)
) : McpDispatch
  fallback_ver = cfg.protocol_versions.first or latest_protocol_version
  if not validate_origin(req, cfg.allowed_origins)
    return McpDispatch(
      protocol_version: fallback_ver,
      session_id: None,
      action: RespondV2(Api.Response(status: 403, headers: [], body: Bytes.empty))
    )
  end

  m_upper = req.method.ascii_uppercase
  if m_upper == "GET"
    return McpDispatch(
      protocol_version: fallback_ver,
      session_id: None,
      action: RespondV2(
        Api.Response(
          status: 405,
          headers: [("Allow", "POST, DELETE"), ("Cache-Control", "no-store")],
          body: Bytes.empty
        )
      )
    )
  end
  if m_upper == "DELETE"
    return McpDispatch(
      protocol_version: fallback_ver,
      session_id: None,
      action: RespondV2(
        Api.Response(status: 204, headers: [("Cache-Control", "no-store")], body: Bytes.empty)
      )
    )
  end

  if req.header(protocol_header_name) is Some(raw_hdr)
    hdr_v = raw_hdr.trim
    if not hdr_v.empty? and not cfg.protocol_versions.contains?(hdr_v)
      return McpDispatch(
        protocol_version: fallback_ver,
        session_id: None,
        action: RespondV2(
          json_rpc_error(
            IdNull,
            RpcError(
              code: err_invalid_request,
              message: "unsupported #{protocol_header_name} '#{hdr_v}'",
              data: None
            )
          )
        )
      )
    end
  end

  meta = inspect_request(req, cfg.protocol_versions, fallback_ver)
  rpc = case parse_request(req)
    Ok(r): r
    Error(e): return McpDispatch(
      protocol_version: meta.protocol_version,
      session_id: None,
      action: RespondV2(json_rpc_error(IdNull, e))
    )
  end

  if rpc.id == None or rpc.method.starts_with?("notifications/")
    return McpDispatch(
      protocol_version: meta.protocol_version,
      session_id: None,
      action: RespondV2(
        finalize_response(
          Api.Response(status: 202, headers: [("Cache-Control", "no-store")], body: Bytes.empty),
          meta.protocol_version,
          None
        )
      )
    )
  end
  req_id = rpc.id or IdNull
  validate_rpc_method(req_id, rpc, cfg, meta.protocol_version, tools, resources, prompts)
end

## Stateful-compatible Streamable HTTP dispatch managing stateless `2026-07-28` alongside
## HMAC-signed `Mcp-Session-Id` tokens for `2025-11-25`, `2025-06-18`, and `2025-03-26`.
fn dispatch_with_sessions(
  req: Api.Request,
  cfg: ServerConfig,
  tools: List(ToolDef),
  resources: List(ResourceDef),
  prompts: List(PromptDef),
  session_secret: Text,
  rng: SecureRandom,
  clock: Clock
) : McpDispatch
  fallback_ver = cfg.protocol_versions.first or latest_protocol_version
  if not validate_origin(req, cfg.allowed_origins)
    return McpDispatch(
      protocol_version: fallback_ver,
      session_id: None,
      action: RespondV2(Api.Response(status: 403, headers: [], body: Bytes.empty))
    )
  end

  now = clock.now
  m_upper = req.method.ascii_uppercase
  meta = inspect_request(req, cfg.protocol_versions, fallback_ver)
  if m_upper == "DELETE"
    if meta.session_id is Some(sid)
      if not verify_session_id(session_secret, sid, now, cfg.session_ttl_seconds)
        return McpDispatch(
          protocol_version: meta.protocol_version,
          session_id: None,
          action: RespondV2(session_not_found(IdNull))
        )
      end
    end
    return McpDispatch(
      protocol_version: meta.protocol_version,
      session_id: None,
      action: RespondV2(
        Api.Response(status: 204, headers: [("Cache-Control", "no-store")], body: Bytes.empty)
      )
    )
  end

  if m_upper == "POST" and meta.method != Some("initialize")
    if meta.session_id is Some(sid)
      if not verify_session_id(session_secret, sid, now, cfg.session_ttl_seconds)
        return McpDispatch(
          protocol_version: meta.protocol_version,
          session_id: None,
          action: RespondV2(session_not_found(meta.id or IdNull))
        )
      end
    end
  end

  dispatched = dispatch_v2(req, cfg, tools, resources, prompts)
  var out_sid = meta.session_id
  if meta.method == Some("initialize") and not modern_protocol?(dispatched.protocol_version)
    if dispatched.action is RespondV2(init_res) and init_res.status == 200
      if mint_session_id(session_secret, rng, now) is Ok(new_sid)
        out_sid = Some(new_sid)
        return McpDispatch(
          protocol_version: dispatched.protocol_version,
          session_id: Some(new_sid),
          action: RespondV2(finalize_response(init_res, dispatched.protocol_version, Some(new_sid)))
        )
      end
    end
  end
  case dispatched.action
    RespondV2(r):
      McpDispatch(
        protocol_version: dispatched.protocol_version,
        session_id: out_sid,
        action: RespondV2(finalize_response(r, dispatched.protocol_version, out_sid))
      )
    CallToolV2(id: _, name: _, arguments: _) | ReadResourceV2(id: _, uri: _) | GetPromptV2(
      id: _,
      name: _,
      arguments: _
    ):
      McpDispatch(
        protocol_version: dispatched.protocol_version,
        session_id: out_sid,
        action: dispatched.action
      )
  end
end

## Validates and routes an MCP Streamable HTTP JSON-RPC request (source-compatible legacy entrypoint).
fn dispatch(
  req: Api.Request,
  server: ServerInfo,
  tools: List(ToolDef),
  resources: List(ResourceDef)
) : McpAction
  ver = if server.protocol_version.trim.empty?
    default_protocol_version
  else
    server.protocol_version.trim
  end
  cfg = ServerConfig(
    name: server.name,
    title: None,
    version: server.version,
    description: None,
    website_url: None,
    instructions: server.instructions,
    protocol_versions: [ver].concat(supported_protocol_versions.filter(fn(v) v != ver end)),
    allowed_origins: None,
    session_ttl_seconds: default_session_ttl_seconds
  )
  case dispatch_v2(req, cfg, tools, resources, []).action
    RespondV2(res): Respond(res)
    CallToolV2(id: id, name: name, arguments: args): CallTool(id: id, name: name, arguments: args)
    ReadResourceV2(id: id, uri: uri): ReadResource(id: id, uri: uri)
    GetPromptV2(id: id, name: _, arguments: _): Respond(
      json_rpc_error(
        id,
        RpcError(code: err_method_not_found, message: "prompts not configured", data: None)
      )
    )
  end
end

fn encode_tool_content(item: ToolContent) : Json
  case item
    TextContent(text: t): Json.Object({"type": Json.String("text"), "text": Json.String(t)})
    JsonContent(data: d): Json.Object({"type": Json.String("text"), "text": Json.String(d.to_text)})
  end
end

## Encodes a `ToolCallResult` into a JSON-RPC 2.0 `Api.Response`.
fn tool_response(id: RpcId, res: ToolCallResult) : Api.Response
  var out = {
    "content": Json.Array(res.content.map(encode_tool_content)),
    "isError": Json.Boolean(res.is_error?)
  }
  case res.structured_content
    Some(sc): out = out.set("structuredContent", sc)
    None: Unit
  end
  json_rpc_ok(id, Json.Object(out))
end

## Convenience constructor for a successful text + optional structured JSON MCP tool reply.
fn tool_ok(id: RpcId, text: Text, structured: Option(Json)) : Api.Response
  tool_response(
    id,
    ToolCallResult(
      content: [TextContent(text: text)],
      is_error?: false,
      structured_content: structured
    )
  )
end

## Protocol-aware variant of `tool_ok`, attaching `resultType: "complete"` on `2026-07-28` and
## setting `MCP-Protocol-Version`.
fn tool_ok_for_version(
  id: RpcId,
  protocol_version: Text,
  text: Text,
  structured: Option(Json)
) : Api.Response
  var out = {
    "content": Json.Array([encode_tool_content(TextContent(text: text))]),
    "isError": Json.Boolean(false)
  }
  case structured
    Some(sc): out = out.set("structuredContent", sc)
    None: Unit
  end
  if modern_protocol?(protocol_version)
    out = out.set("resultType", Json.String("complete"))
  end
  finalize_response(json_rpc_ok(id, Json.Object(out)), protocol_version, None)
end

## Convenience constructor for a tool-level error response (`isError: true`).
fn tool_error(id: RpcId, message: Text) : Api.Response
  tool_response(
    id,
    ToolCallResult(content: [TextContent(text: message)], is_error?: true, structured_content: None)
  )
end

## Encodes `resources/read` contents into a JSON-RPC 2.0 `Api.Response`.
fn resource_response(id: RpcId, contents: List(ResourceContent)) : Api.Response
  items = contents.map(fn(c)
    Json.Object({
      "uri": Json.String(c.uri),
      "mimeType": Json.String(c.mime_type),
      "text": Json.String(c.text)
    })
  end)
  json_rpc_ok(id, Json.Object({"contents": Json.Array(items)}))
end

fn encode_prompt_role(role: PromptRole) : Text
  case role
    User: "user"
    Assistant: "assistant"
  end
end

fn encode_prompt_content(c: PromptContent) : Json
  case c
    PromptText(text: t): Json.Object({"type": Json.String("text"), "text": Json.String(t)})
    PromptResource(resource: r): Json.Object({
      "type": Json.String("resource"),
      "resource": Json.Object({
        "uri": Json.String(r.uri),
        "mimeType": Json.String(r.mime_type),
        "text": Json.String(r.text)
      })
    })
  end
end

## Encodes a `PromptResult` into a `prompts/get` JSON-RPC 2.0 `Api.Response`.
fn prompt_response(id: RpcId, res: PromptResult) : Api.Response
  msgs = res.messages.map(fn(m)
    Json.Object({
      "role": Json.String(encode_prompt_role(m.role)),
      "content": encode_prompt_content(m.content)
    })
  end)
  var obj = {"messages": Json.Array(msgs)}
  if res.description is Some(d) and not d.trim.empty?
    obj = obj.set("description", Json.String(d.trim))
  end
  json_rpc_ok(id, Json.Object(obj))
end

## Convenience constructor for a successful `prompts/get` JSON-RPC 2.0 `Api.Response`.
fn prompt_ok(id: RpcId, description: Option(Text), messages: List(PromptMessage)) : Api.Response
  prompt_response(id, PromptResult(description: description, messages: messages))
end

test "MCP Streamable HTTP protocol: initialize, ping, notifications, tools/list, tools/call, resources, and errors"
  server = ServerInfo(
    name: "vellum-mcp",
    version: "1.0.0",
    protocol_version: default_protocol_version,
    instructions: Some("Provide reason on writes.")
  )
  tools = [
    tool(
      "vellum.search",
      "Search permitted documents",
      object_schema({"q": Json.Object({"type": Json.String("string")})}, ["q"])
    ).with_read_only(true),
    tool(
      "vellum.patch_blocks",
      "Patch document blocks",
      object_schema({"page_id": Json.Object({"type": Json.String("string")})}, ["page_id"])
    ).with_read_only(false)
  ]
  resources = [
    ResourceDef(
      uri: "vellum://workspace/overview",
      name: "Workspace Overview",
      description: "Collections and permissions",
      mime_type: "application/json"
    )
  ]

  init_req = Api.post("/mcp").with_json(
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": Json.int(1),
      "method": Json.String("initialize")
    })
  )
  case dispatch(init_req, server, tools, resources)
    Respond(res):
      assert res.status == 200
      assert res.text.contains?("2025-03-26")
      assert res.text.contains?("vellum-mcp")
    CallTool(id: _, name: _, arguments: _) | ReadResource(id: _, uri: _): stop "expected Respond"
  end

  notif_req = Api.post("/mcp").with_json(
    Json.Object({"jsonrpc": Json.String("2.0"), "method": Json.String("notifications/initialized")})
  )
  case dispatch(notif_req, server, tools, resources)
    Respond(res): assert res.status == 202
    CallTool(id: _, name: _, arguments: _) | ReadResource(id: _, uri: _): stop "expected 202"
  end

  list_req = Api.post("/mcp").with_json(
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": Json.String("req-2"),
      "method": Json.String("tools/list")
    })
  )
  case dispatch(list_req, server, tools, resources)
    Respond(res):
      assert res.status == 200
      assert res.text.contains?("vellum.search") and res.text.contains?("\"req-2\"")
    CallTool(id: _, name: _, arguments: _) | ReadResource(id: _, uri: _): stop "expected list"
  end

  call_req = Api.post("/mcp").with_json(
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": Json.int(3),
      "method": Json.String("tools/call"),
      "params": Json.Object({
        "name": Json.String("vellum.search"),
        "arguments": Json.Object({"q": Json.String("runbook")})
      })
    })
  )
  case dispatch(call_req, server, tools, resources)
    CallTool(id: IdInt(3), name: "vellum.search", arguments: args):
      assert args.text_at("q") == Some("runbook")
      ok_res = tool_ok(IdInt(3), "Found 1 hit", Some(Json.Object({"count": Json.int(1)})))
      assert ok_res.status == 200
      assert ok_res.text.contains?("\"isError\":false")
      err_res = tool_error(IdInt(3), "denied")
      assert err_res.text.contains?("\"isError\":true")
    Respond(_) | CallTool(id: _, name: _, arguments: _) | ReadResource(id: _, uri: _): stop "expected CallTool"
  end

  bad_tool_req = Api.post("/mcp").with_json(
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": Json.int(4),
      "method": Json.String("tools/call"),
      "params": Json.Object({"name": Json.String("nope")})
    })
  )
  case dispatch(bad_tool_req, server, tools, resources)
    Respond(res): assert res.text.contains?("-32602")
    CallTool(id: _, name: _, arguments: _) | ReadResource(id: _, uri: _): stop "expected -32602"
  end

  read_res_req = Api.post("/mcp").with_json(
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": Json.int(5),
      "method": Json.String("resources/read"),
      "params": Json.Object({"uri": Json.String("vellum://workspace/overview")})
    })
  )
  case dispatch(read_res_req, server, tools, resources)
    ReadResource(id: IdInt(5), uri: "vellum://workspace/overview"):
      rr = resource_response(
        IdInt(5),
        [ResourceContent(uri: "vellum://workspace/overview", mime_type: "text/plain", text: "ok")]
      )
      assert rr.status == 200 and rr.text.contains?("vellum://workspace/overview")
    Respond(_) | CallTool(id: _, name: _, arguments: _) | ReadResource(id: _, uri: _): stop "expected ReadResource"
  end

  bad_json_req = Api.post("/mcp").with_bytes("{not json".bytes, "application/json")
  case dispatch(bad_json_req, server, tools, resources)
    Respond(res): assert res.status == 400 and res.text.contains?("-32700")
    CallTool(id: _, name: _, arguments: _) | ReadResource(id: _, uri: _): stop "expected -32700"
  end

  unknown_method_req = Api.post("/mcp").with_json(
    Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(6), "method": Json.String("foo/bar")})
  )
  case dispatch(unknown_method_req, server, tools, resources)
    Respond(res): assert res.status == 200 and res.text.contains?("-32601")
    CallTool(id: _, name: _, arguments: _) | ReadResource(id: _, uri: _): stop "expected -32601"
  end
end

test "MCP v2 multi-version negotiation, Prompts, ToolAnnotations, Origin checks, HMAC sessions, and rate-limited replies"
  t0 = Time.parse("2026-11-29T12:00:00Z") or stop "t0"
  rng = SecureRandom.seeded(77)
  clk = Clock.fixed(t0)
  secret = "mcp-v2-signing-secret"

  cfg = server_config("study-mcp", "2.0.0")
    .with_server_title("Study MCP")
    .with_server_description("Read-only corpus tools")
    .with_website_url("https://study.example/")
    .with_instructions("Quote sources verbatim.")
    .with_allowed_origins(["https://study.example"])

  ro_tool = tool(
    "get_passage",
    "Read a canonical passage",
    object_schema({"ref": Json.Object({"type": Json.String("string")})}, ["ref"])
  ).with_title("Get Passage").with_annotations(read_only_annotations())

  prompts = [
    prompt_def(
      "exegesis",
      Some("Passage Exegesis"),
      Some("Structured exegetical study"),
      [prompt_arg("ref", Some("Bible reference"), true), prompt_arg("focus", None, false)]
    )
  ]

  # All 4 protocol versions negotiate cleanly; 2025-* mints HMAC session, 2026-07-28 stays stateless
  for pver in [protocol_2025_11_25, protocol_2025_06_18, protocol_2025_03_26]
    init_legacy = Api.post("/mcp").with_json(
      Json.Object({
        "jsonrpc": Json.String("2.0"),
        "id": Json.int(10),
        "method": Json.String("initialize"),
        "params": Json.Object({"protocolVersion": Json.String(pver)})
      })
    )
    d = dispatch_with_sessions(init_legacy, cfg, [ro_tool], [], prompts, secret, rng, clk)
    assert d.protocol_version == pver
    sid = d.session_id or stop "expected legacy session id"
    assert verify_session_id(secret, sid, t0, default_session_ttl_seconds)
    case d.action
      RespondV2(r):
        assert r.status == 200
        assert r.header(session_header_name) == Some(sid)
        assert r.header(protocol_header_name) == Some(pver)
        assert r.text.contains?("\"prompts\"")
      CallToolV2(id: _, name: _, arguments: _) | ReadResourceV2(id: _, uri: _) | GetPromptV2(
        id: _,
        name: _,
        arguments: _
      ): stop "expected RespondV2"
    end

    # Subsequent call with valid signed session + protocol header succeeds
    follow = Api.post("/mcp")
      .with_header(session_header_name, sid)
      .with_header(protocol_header_name, pver)
      .with_json(
        Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(11), "method": Json.String("tools/list")})
      )
    d2 = dispatch_with_sessions(follow, cfg, [ro_tool], [], prompts, secret, rng, clk)
    case d2.action
      RespondV2(r2):
        assert r2.status == 200
        assert r2.text.contains?("\"destructiveHint\":false")
        assert r2.text.contains?("\"idempotentHint\":true")
        assert r2.text.contains?("\"openWorldHint\":false")
        assert r2.text.contains?("\"readOnlyHint\":true")
      CallToolV2(id: _, name: _, arguments: _) | ReadResourceV2(id: _, uri: _) | GetPromptV2(
        id: _,
        name: _,
        arguments: _
      ): stop "expected tools/list RespondV2"
    end
  end

  # Modern 2026-07-28 init + stateless call + resultType complete
  init_mod = Api.post("/mcp").with_json(
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": Json.int(12),
      "method": Json.String("initialize"),
      "params": Json.Object({"protocolVersion": Json.String(protocol_2026_07_28)})
    })
  )
  d_mod = dispatch_with_sessions(init_mod, cfg, [ro_tool], [], prompts, secret, rng, clk)
  assert d_mod.protocol_version == protocol_2026_07_28
  assert d_mod.session_id == None
  tok_res = tool_ok_for_version(IdInt(13), protocol_2026_07_28, "ok", Some(Json.Object({})))
  assert tok_res.text.contains?("\"resultType\":\"complete\"")

  # Origin allowlist rejects null & foreign origins with 403, permits absent or listed origin
  bad_org = Api.post("/mcp").with_header("Origin", "https://evil.test").with_json(
    Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(14), "method": Json.String("ping")})
  )
  assert dispatch_v2(bad_org, cfg, [ro_tool], [], prompts).action is RespondV2(r_org) and r_org.status ==
    403
  null_org = Api.post("/mcp").with_header("Origin", "null").with_json(
    Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(15), "method": Json.String("ping")})
  )
  assert dispatch_v2(null_org, cfg, [ro_tool], [], prompts).action is RespondV2(r_null) and r_null.status ==
    403

  # Forged session id rejected with 404 -32001
  forged = Api.post("/mcp")
    .with_header(session_header_name, "forged.1700000000.bad")
    .with_header(protocol_header_name, protocol_2025_06_18)
    .with_json(
      Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(16), "method": Json.String("tools/list")})
    )
  d_forged = dispatch_with_sessions(forged, cfg, [ro_tool], [], prompts, secret, rng, clk)
  assert d_forged.action is RespondV2(r_forged) and r_forged.status == 404 and r_forged.text.contains?(
    "-32001"
  )

  # Forged session id without MCP-Protocol-Version header also rejected fail-closed with 404 -32001
  forged_no_hdr = Api.post("/mcp")
    .with_header(session_header_name, "forged.1700000000.bad")
    .with_json(
      Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(160), "method": Json.String("tools/list")})
    )
  d_forged_nh = dispatch_with_sessions(forged_no_hdr, cfg, [ro_tool], [], prompts, secret, rng, clk)
  assert d_forged_nh.action is RespondV2(r_forged_nh) and
    r_forged_nh.status == 404 and
    r_forged_nh.text.contains?("-32001")

  # Expired session id rejected
  exp_sid = case mint_session_id(secret, rng, t0 - 90000.seconds)
    Ok(s): s
    Error(_): stop "mint failed"
  end
  exp_req = Api.post("/mcp")
    .with_header(session_header_name, exp_sid)
    .with_header(protocol_header_name, protocol_2025_06_18)
    .with_json(
      Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(17), "method": Json.String("tools/list")})
    )
  d_exp = dispatch_with_sessions(exp_req, cfg, [ro_tool], [], prompts, secret, rng, clk)
  assert d_exp.action is RespondV2(r_exp) and r_exp.status == 404 and r_exp.text.contains?(
    "-32001"
  )

  # HTTP GET -> 405 Allow: POST, DELETE; DELETE -> 204 (or 404 on forged session)
  assert dispatch_v2(Api.get("/mcp"), cfg, [ro_tool], [], prompts).action is RespondV2(r_get) and
    r_get.status == 405 and
    r_get.header("Allow") == Some("POST, DELETE")
  assert dispatch_with_sessions(Api.delete("/mcp"), cfg, [ro_tool], [], prompts, secret, rng, clk)
    .action is
    RespondV2(r_del) and r_del.status == 204
  assert dispatch_with_sessions(
    Api.delete("/mcp").with_header(session_header_name, "forged.1.bad"),
    cfg,
    [ro_tool],
    [],
    prompts,
    secret,
    rng,
    clk
  ).action is
    RespondV2(r_del_bad) and r_del_bad.status == 404

  # Invalid MCP-Protocol-Version header -> 400
  bad_hdr = Api.post("/mcp").with_header(protocol_header_name, "1999-01-01").with_json(
    Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(18), "method": Json.String("ping")})
  )
  assert dispatch_v2(bad_hdr, cfg, [ro_tool], [], prompts).action is RespondV2(r_bh) and r_bh.status ==
    400

  # Prompts: prompts/list, prompts/get missing required -> -32602, valid prompts/get + prompt_ok
  plist = Api.post("/mcp").with_header(protocol_header_name, protocol_2026_07_28).with_json(
    Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(19), "method": Json.String("prompts/list")})
  )
  assert dispatch_v2(plist, cfg, [ro_tool], [], prompts).action is RespondV2(r_pl) and
    r_pl.status == 200 and
    r_pl.text.contains?("exegesis") and
    r_pl.text.contains?("\"required\":true")

  pmiss = Api.post("/mcp").with_header(protocol_header_name, protocol_2026_07_28).with_json(
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": Json.int(20),
      "method": Json.String("prompts/get"),
      "params": Json.Object({"name": Json.String("exegesis"), "arguments": Json.Object({})})
    })
  )
  assert dispatch_v2(pmiss, cfg, [ro_tool], [], prompts).action is RespondV2(r_pm) and
    r_pm.text.contains?("-32602")

  pgood = Api.post("/mcp").with_header(protocol_header_name, protocol_2026_07_28).with_json(
    Json.Object({
      "jsonrpc": Json.String("2.0"),
      "id": Json.int(21),
      "method": Json.String("prompts/get"),
      "params": Json.Object({
        "name": Json.String("exegesis"),
        "arguments": Json.Object({"ref": Json.String("Rom 8:28")})
      })
    })
  )
  case dispatch_v2(pgood, cfg, [ro_tool], [], prompts).action
    GetPromptV2(id: IdInt(21), name: "exegesis", arguments: pargs):
      rendered = render_prompt_template("Examine {{ref}} carefully.", pargs)
      pr = prompt_ok(
        IdInt(21),
        Some("Passage Exegesis"),
        [PromptMessage(role: User, content: PromptText(text: rendered))]
      )
      assert pr.status == 200 and pr.text.contains?("Examine Rom 8:28 carefully.")
    RespondV2(_) | CallToolV2(id: _, name: _, arguments: _) | ReadResourceV2(id: _, uri: _) |
    GetPromptV2(id: _, name: _, arguments: _): stop "expected GetPromptV2"
  end

  # Rate-limited response shapes: notification 429, tools/call isError + resultType, tools/list -32000
  notif_meta = inspect_request(
    Api.post("/mcp").with_json(
      Json.Object({"jsonrpc": Json.String("2.0"), "method": Json.String("notifications/initialized")})
    ),
    supported_protocol_versions,
    latest_protocol_version
  )
  rl_n = rate_limited_response(notif_meta, 60)
  assert rl_n.status == 429 and rl_n.header("Retry-After") == Some("60")

  call_mod_meta = inspect_request(
    Api.post("/mcp").with_header(protocol_header_name, protocol_2026_07_28).with_json(
      Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(22), "method": Json.String("tools/call")})
    ),
    supported_protocol_versions,
    latest_protocol_version
  )
  rl_c = rate_limited_response(call_mod_meta, 60)
  assert rl_c.status == 200 and rl_c.header("Retry-After") == Some("60") and rl_c.text.contains?(
    "\"isError\":true"
  ) and
    rl_c.text.contains?("\"resultType\":\"complete\"")

  list_meta = inspect_request(
    Api.post("/mcp").with_header(protocol_header_name, protocol_2025_06_18).with_json(
      Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(23), "method": Json.String("tools/list")})
    ),
    supported_protocol_versions,
    latest_protocol_version
  )
  rl_l = rate_limited_response(list_meta, 60)
  assert rl_l.status == 200 and rl_l.header("Retry-After") == Some("60") and rl_l.text.contains?(
    "-32000"
  )
end
