## Capability-confined, storage-agnostic LLM SDK (`Arvo.Ai`): structured outputs via
## `Json.schema[T]()`, zero-closure tool-calling agent loops (`E0091`-safe), token/cost
## budgets, streaming SSE relay/collection, embeddings, and deterministic `Network.fake` testing.
module Arvo.Ai
expose Provider(..),
ToolCall(..),
Message(..),
ModelPricing(..),
Usage(..),
AiConfig(..),
ToolSpec(..),
ChatResponse(..),
AiError(..),
AgentState(..),
AgentStep(..),
system_msg,
user_msg,
assistant_msg,
tool_result_msg,
zero_usage,
add_usage,
estimate_cost_micro_usd,
default_config,
with_pricing,
with_max_budget,
with_max_tokens,
with_temperature,
from_action_spec,
from_mcp_tool,
validate_endpoint_url,
provider_endpoint_url,
provider_headers,
to_text,
strip_json_fences,
chat,
generate_object,
start_agent,
step_agent,
apply_tool_results,
relay_chat_stream,
stream_collect_text,
embed_texts
use Api
use Arvo.Action
use Arvo.Live
use Arvo.Mcp
use Http
use Json

## Supported LLM API provider endpoints.
enum Provider
  Anthropic(api_key: Text, base_url: Option(Text))
  OpenAi(api_key: Text, base_url: Option(Text))
  Gemini(api_key: Text, base_url: Option(Text))
  OpenAiCompat(api_key: Text, base_url: Text, provider_name: Text)
end

## Tool invocation requested by the model during a chat or agent step.
struct ToolCall
  id: Text
  name: Text
  arguments: Json
end

## Conversation message exchanged with an LLM provider.
struct Message
  role: Text
  content: Text
  tool_call_id: Option(Text)
  tool_calls: List(ToolCall)
end

## Per-1M-token USD pricing expressed in integer micro-USD (`1 USD = 1_000_000 micro_usd`).
struct ModelPricing
  input_micro_usd_per_1m: Int
  output_micro_usd_per_1m: Int
end

## Cumulative token counts and estimated cost across one or more LLM calls.
struct Usage
  input_tokens: Int
  output_tokens: Int
  cache_read_tokens: Int
  estimated_micro_usd: Int
end

## Client configuration specifying provider, model, token/cost ceilings, and HTTP timeout.
struct AiConfig
  provider: Provider
  model: Text
  max_tokens: Int
  temperature: Option(Float)
  timeout_ms: Int
  pricing: Option(ModelPricing)
  max_micro_usd: Option(Int)
end

## Tool definition projected into provider-native function/tool schemas.
struct ToolSpec
  name: Text
  description: Text
  input_schema: Json
end

## Parsed model reply from one completion call.
struct ChatResponse
  text: Text
  tool_calls: List(ToolCall)
  stop_reason: Text
  usage: Usage
  raw: Json
end

## Errors returned by `Arvo.Ai` without ever leaking provider API keys.
enum AiError
  InvalidConfig(reason: Text)
  InsecureEndpoint(url: Text)
  BudgetExceeded(spent_micro_usd: Int, limit_micro_usd: Int)
  MaxStepsExceeded(steps: Int)
  HttpFailed(status: Option(Int), message: Text)
  SchemaValidationFailed(attempts: Int, last_error: Text)
end

## Explicit loop state for `E0091`-safe multi-turn tool execution without capability closures.
struct AgentState
  messages: List(Message)
  steps_taken: Int
  max_steps: Int
  total_usage: Usage
end

## Explicit result of one `step_agent` model turn.
enum AgentStep
  AgentDone(reply: Text, state: AgentState, usage: Usage)
  AgentNeedsTools(calls: List(ToolCall), state: AgentState)
end

## Constructs a `"system"` message.
fn system_msg(content: Text) : Message
  Message(role: "system", content: content, tool_call_id: None, tool_calls: [])
end

## Constructs a `"user"` message.
fn user_msg(content: Text) : Message
  Message(role: "user", content: content, tool_call_id: None, tool_calls: [])
end

## Constructs an `"assistant"` message with optional requested `tool_calls`.
fn assistant_msg(content: Text, calls: List(ToolCall)) : Message
  Message(role: "assistant", content: content, tool_call_id: None, tool_calls: calls)
end

## Constructs a `"tool"` result message linked to `tool_call_id`.
fn tool_result_msg(tool_call_id: Text, content: Text) : Message
  Message(role: "tool", content: content, tool_call_id: Some(tool_call_id), tool_calls: [])
end

## Returns zeroed `Usage`.
fn zero_usage() : Usage
  Usage(input_tokens: 0, output_tokens: 0, cache_read_tokens: 0, estimated_micro_usd: 0)
end

## Sums token and micro-USD cost counters across turns.
fn add_usage(a: Usage, b: Usage) : Usage
  Usage(
    input_tokens: a.input_tokens + b.input_tokens,
    output_tokens: a.output_tokens + b.output_tokens,
    cache_read_tokens: a.cache_read_tokens + b.cache_read_tokens,
    estimated_micro_usd: a.estimated_micro_usd + b.estimated_micro_usd
  )
end

## Computes integer micro-USD cost from token counts and optional `ModelPricing`.
fn estimate_cost_micro_usd(in_toks: Int, out_toks: Int, pricing_opt: Option(ModelPricing)) : Int
  case pricing_opt
    None: 0
    Some(p):
      safe_in = if in_toks > 0: in_toks else: 0
      safe_out = if out_toks > 0: out_toks else: 0
      safe_in.saturating_mul(p.input_micro_usd_per_1m).floor_div(1000000) +
        safe_out.saturating_mul(p.output_micro_usd_per_1m).floor_div(1000000)
  end
end

## Builds a default `AiConfig` (`max_tokens: 2048`, `timeout_ms: 30000`).
fn default_config(provider: Provider, model: Text) : AiConfig
  AiConfig(
    provider: provider,
    model: model.trim,
    max_tokens: 2048,
    temperature: None,
    timeout_ms: 30000,
    pricing: None,
    max_micro_usd: None
  )
end

## Attaches per-1M-token pricing to `cfg`.
fn with_pricing(cfg: AiConfig, pricing: ModelPricing) : AiConfig
  var next = cfg
  next.pricing = Some(pricing)
  next
end

## Enforces a hard micro-USD budget ceiling across `chat`, `generate_object`, and `step_agent`.
fn with_max_budget(cfg: AiConfig, max_micro_usd: Int) : AiConfig
  var next = cfg
  next.max_micro_usd = Some(max_micro_usd)
  next
end

## Sets `max_tokens` on `cfg`.
fn with_max_tokens(cfg: AiConfig, max_tokens: Int) : AiConfig
  var next = cfg
  next.max_tokens = max_tokens
  next
end

## Sets sampling temperature on `cfg`.
fn with_temperature(cfg: AiConfig, temperature: Float) : AiConfig
  var next = cfg
  next.temperature = Some(temperature)
  next
end

## Projects a unified `Arvo.Action.ActionSpec` into an LLM `ToolSpec`.
fn from_action_spec(spec: Action.ActionSpec(I)) : ToolSpec
  ToolSpec(name: spec.name, description: spec.description, input_schema: spec.input_schema)
end

## Projects an `Arvo.Mcp.ToolDef` into an LLM `ToolSpec`.
fn from_mcp_tool(t: Mcp.ToolDef) : ToolSpec
  ToolSpec(name: t.name, description: t.description, input_schema: t.input_schema)
end

fn unsafe_url_chars?(s: Text) : Bool
  s.chars.any?(fn(c) c.code < 33 or c.code == 127 end)
end

## Validates an LLM endpoint (`https://...` or loopback `http://127.0.0.1` / `http://localhost` only).
fn validate_endpoint_url(raw: Text) : Result(Text, AiError)
  examples
    validate_endpoint_url("https://api.openai.com/v1") is Ok(_)
    validate_endpoint_url("http://evil.example.com/v1") is Error(_)
    validate_endpoint_url("http://127.0.0.1:11434/v1") is Ok(_)
  end

  t = raw.trim
  if t.empty? or unsafe_url_chars?(t)
    return Error(InsecureEndpoint(url: raw))
  end
  low = t.ascii_lowercase
  is_https = low.starts_with?("https://") and t.byte_count > 8
  is_local = low.starts_with?("http://127.0.0.1:") or
    low.starts_with?("http://127.0.0.1/") or
    low.starts_with?("http://localhost:") or
    low.starts_with?("http://localhost/")
  if is_https or is_local
    Ok(t)
  else
    Error(InsecureEndpoint(url: t))
  end
end

fn strip_trailing_slash(s: Text) : Text
  t = s.trim
  (t.drop_suffix("/") or t)
end

fn provider_key(p: Provider) : Text
  case p
    Anthropic(api_key: k, base_url: _): k.trim
    OpenAi(api_key: k, base_url: _): k.trim
    Gemini(api_key: k, base_url: _): k.trim
    OpenAiCompat(api_key: k, base_url: _, provider_name: _): k.trim
  end
end

## Resolves and validates the target API endpoint URL for `cfg` and `action_kind` (`"chat"|"embed"|"stream"`).
fn provider_endpoint_url(cfg: AiConfig, action_kind: Text) : Result(Text, AiError)
  if cfg.model.trim.empty?
    return Error(InvalidConfig(reason: "model must not be empty"))
  end
  raw_url = case cfg.provider
    Anthropic(api_key: _, base_url: bopt):
      base = strip_trailing_slash(bopt or "https://api.anthropic.com")
      "#{base}/v1/messages"
    OpenAi(api_key: _, base_url: bopt):
      base = strip_trailing_slash(bopt or "https://api.openai.com")
      if action_kind == "embed": "#{base}/v1/embeddings" else: "#{base}/v1/chat/completions"
    OpenAiCompat(api_key: _, base_url: burl, provider_name: _):
      base = strip_trailing_slash(burl)
      if action_kind == "embed": "#{base}/embeddings" else: "#{base}/chat/completions"
    Gemini(api_key: _, base_url: bopt):
      base = strip_trailing_slash(bopt or "https://generativelanguage.googleapis.com")
      if action_kind == "embed"
        "#{base}/v1beta/models/#{cfg.model.trim}:batchEmbedContents"
      else if action_kind == "stream"
        "#{base}/v1beta/models/#{cfg.model.trim}:streamGenerateContent?alt=sse"
      else
        "#{base}/v1beta/models/#{cfg.model.trim}:generateContent"
      end
  end
  validate_endpoint_url(raw_url)
end

## Builds sanitized HTTP headers for `provider` (checking for non-empty credentials except loopback local OpenAiCompat).
fn provider_headers(provider: Provider) : Result(List((Text, Text)), AiError)
  key = provider_key(provider)
  case provider
    Anthropic(api_key: _, base_url: _):
      if key.empty?
        return Error(InvalidConfig(reason: "Anthropic api_key must not be empty"))
      end
      Ok([
        ("x-api-key", key),
        ("anthropic-version", "2023-06-01"),
        ("Content-Type", "application/json; charset=utf-8")
      ])
    OpenAi(api_key: _, base_url: _):
      if key.empty?
        return Error(InvalidConfig(reason: "OpenAi api_key must not be empty"))
      end
      Ok([
        ("Authorization", "Bearer #{key}"),
        ("Content-Type", "application/json; charset=utf-8")
      ])
    Gemini(api_key: _, base_url: _):
      if key.empty?
        return Error(InvalidConfig(reason: "Gemini api_key must not be empty"))
      end
      Ok([
        ("x-goog-api-key", key),
        ("Content-Type", "application/json; charset=utf-8")
      ])
    OpenAiCompat(api_key: _, base_url: _, provider_name: _):
      var hdrs = [("Content-Type", "application/json; charset=utf-8")]
      if not key.empty?
        hdrs = hdrs.append(("Authorization", "Bearer #{key}"))
      end
      Ok(hdrs)
  end
end

## Formats an `AiError` as a human-readable diagnostic guaranteed never to contain secret credentials.
fn to_text(err: AiError) : Text
  case err
    InvalidConfig(reason: r): "invalid AI config: #{r}"
    InsecureEndpoint(url: u): "insecure AI endpoint rejected (https or loopback http required): #{u}"
    BudgetExceeded(spent_micro_usd: s, limit_micro_usd: l): "AI cost budget exceeded (#{s} > #{l} micro-USD)"
    MaxStepsExceeded(steps: st): "AI agent exceeded max_steps (#{st})"
    HttpFailed(status: st_opt, message: m):
      case st_opt
        Some(code): "AI HTTP #{code}: #{m}"
        None: "AI transport failed: #{m}"
      end
    SchemaValidationFailed(attempts: a, last_error: e): "AI JSON schema validation failed after #{a} attempt(s): #{e}"
  end
end

fn redact_secret(raw: Text, key: Text) : Text
  examples
    redact_secret("bad key sk-secret-123", "sk-secret-123") == "bad key [REDACTED]"
    redact_secret("ok", "") == "ok"
  end

  clean = key.trim
  if clean.empty?: raw else: raw.replace(clean, "[REDACTED]")
end

fn trim_error_snippet(raw: Text, key: Text) : Text
  safe = redact_secret(raw.trim, key)
  if safe.chars.size > 240: "#{Text.from_chars(safe.chars.take(240))}..." else: safe
end

## Strips optional Markdown code fences (` ```json ... ``` ` or ` ``` ... ``` `) around JSON replies.
fn strip_json_fences(raw: Text) : Text
  t = raw.trim
  return t if not t.starts_with?("```")
  lines = t.split("\n")
  if lines.size <= 1
    stripped = (t.drop_prefix("```json") or (t.drop_prefix("```") or t))
    return (stripped.drop_suffix("```") or stripped).trim
  end
  middle = lines.drop(1)
  kept = if (middle.last or "").trim == "```"
    middle.take(middle.size - 1)
  else
    middle
  end
  kept.join("\n").trim
end

fn encode_openai_messages(messages: List(Message)) : Json
  Json.Array(
    messages.map(fn(m)
      var obj = {"role": Json.String(m.role), "content": Json.String(m.content)}
      if m.tool_call_id is Some(tid)
        obj = obj.set("tool_call_id", Json.String(tid))
      end
      if not m.tool_calls.empty?
        tcs = m.tool_calls.map(fn(tc)
          Json.Object({
            "id": Json.String(tc.id),
            "type": Json.String("function"),
            "function": Json.Object({
              "name": Json.String(tc.name),
              "arguments": Json.String(tc.arguments.to_text)
            })
          })
        end)
        obj = obj.set("tool_calls", Json.Array(tcs))
      end
      Json.Object(obj)
    end)
  )
end

fn encode_openai_tools(tools: List(ToolSpec)) : Json
  Json.Array(
    tools.map(fn(t)
      Json.Object({
        "type": Json.String("function"),
        "function": Json.Object({
          "name": Json.String(t.name),
          "description": Json.String(t.description),
          "parameters": t.input_schema
        })
      })
    end)
  )
end

fn build_openai_body(
  cfg: AiConfig,
  messages: List(Message),
  tools: List(ToolSpec),
  schema_opt: Option(Json),
  stream?: Bool
) : Json
  var obj = {
    "model": Json.String(cfg.model),
    "messages": encode_openai_messages(messages),
    "max_tokens": Json.int(cfg.max_tokens),
    "stream": Json.Boolean(stream?)
  }
  if cfg.temperature is Some(temp)
    obj = obj.set("temperature", temp.to_json)
  end
  if not tools.empty?
    obj = obj.set("tools", encode_openai_tools(tools))
  end
  if schema_opt is Some(sch)
    obj = obj.set(
      "response_format",
      Json.Object({
        "type": Json.String("json_schema"),
        "json_schema": Json.Object({
          "name": Json.String("arvo_output"),
          "strict": Json.Boolean(true),
          "schema": sch
        })
      })
    )
  end
  Json.Object(obj)
end

fn build_anthropic_body(
  cfg: AiConfig,
  messages: List(Message),
  tools: List(ToolSpec),
  schema_opt: Option(Json),
  stream?: Bool
) : Json
  var sys_parts = []
  var conv = []
  for m in messages
    if m.role == "system"
      sys_parts = sys_parts.append(m.content)
    else if m.role == "tool"
      tid = m.tool_call_id or "tool_0"
      conv = conv.append(
        Json.Object({
          "role": Json.String("user"),
          "content": Json.Array([
            Json.Object({
              "type": Json.String("tool_result"),
              "tool_use_id": Json.String(tid),
              "content": Json.String(m.content)
            })
          ])
        })
      )
    else if m.role == "assistant" and not m.tool_calls.empty?
      var blocks = []
      if not m.content.trim.empty?
        blocks = blocks.append(Json.Object({"type": Json.String("text"), "text": Json.String(m.content)}))
      end
      for tc in m.tool_calls
        blocks = blocks.append(
          Json.Object({
            "type": Json.String("tool_use"),
            "id": Json.String(tc.id),
            "name": Json.String(tc.name),
            "input": tc.arguments
          })
        )
      end
      conv = conv.append(Json.Object({"role": Json.String("assistant"), "content": Json.Array(blocks)}))
    else
      conv = conv.append(
        Json.Object({
          "role": Json.String(if m.role == "assistant": "assistant" else: "user"),
          "content": Json.String(m.content)
        })
      )
    end
  end

  var obj = {
    "model": Json.String(cfg.model),
    "max_tokens": Json.int(cfg.max_tokens),
    "messages": Json.Array(conv),
    "stream": Json.Boolean(stream?)
  }
  if not sys_parts.empty?
    obj = obj.set("system", Json.String(sys_parts.join("\n\n")))
  end
  if cfg.temperature is Some(temp)
    obj = obj.set("temperature", temp.to_json)
  end

  if schema_opt is Some(sch)
    obj = obj.set(
      "tools",
      Json.Array([
        Json.Object({
          "name": Json.String("emit_structured_output"),
          "description": Json.String("Return structured JSON matching the schema"),
          "input_schema": sch
        })
      ])
    ).set(
      "tool_choice",
      Json.Object({"type": Json.String("tool"), "name": Json.String("emit_structured_output")})
    )
  else if not tools.empty?
    obj = obj.set(
      "tools",
      Json.Array(
        tools.map(fn(t)
          Json.Object({
            "name": Json.String(t.name),
            "description": Json.String(t.description),
            "input_schema": t.input_schema
          })
        end)
      )
    )
  end
  Json.Object(obj)
end

fn build_gemini_body(
  cfg: AiConfig,
  messages: List(Message),
  tools: List(ToolSpec),
  schema_opt: Option(Json)
) : Json
  var sys_parts = []
  var contents = []
  for m in messages
    if m.role == "system"
      sys_parts = sys_parts.append(m.content)
    else if m.role == "tool"
      contents = contents.append(
        Json.Object({
          "role": Json.String("user"),
          "parts": Json.Array([Json.Object({"text": Json.String("Tool result: #{m.content}")})])
        })
      )
    else
      role = if m.role == "assistant": "model" else: "user"
      contents = contents.append(
        Json.Object({
          "role": Json.String(role),
          "parts": Json.Array([Json.Object({"text": Json.String(m.content)})])
        })
      )
    end
  end

  var gen_cfg = {"maxOutputTokens": Json.int(cfg.max_tokens)}
  if cfg.temperature is Some(temp)
    gen_cfg = gen_cfg.set("temperature", temp.to_json)
  end
  if schema_opt is Some(sch)
    gen_cfg = gen_cfg.set("responseMimeType", Json.String("application/json")).set("responseSchema", sch)
  end

  var obj = {
    "contents": Json.Array(contents),
    "generationConfig": Json.Object(gen_cfg)
  }
  if not sys_parts.empty?
    obj = obj.set(
      "systemInstruction",
      Json.Object({"parts": Json.Array([Json.Object({"text": Json.String(sys_parts.join("\n\n"))})])})
    )
  end
  if not tools.empty?
    decls = tools.map(fn(t)
      Json.Object({
        "name": Json.String(t.name),
        "description": Json.String(t.description),
        "parameters": t.input_schema
      })
    end)
    obj = obj.set("tools", Json.Array([Json.Object({"functionDeclarations": Json.Array(decls)})]))
  end
  Json.Object(obj)
end

fn build_request_body(
  cfg: AiConfig,
  messages: List(Message),
  tools: List(ToolSpec),
  schema_opt: Option(Json),
  stream?: Bool
) : Json
  case cfg.provider
    Anthropic(api_key: _, base_url: _): build_anthropic_body(cfg, messages, tools, schema_opt, stream?)
    OpenAi(api_key: _, base_url: _) | OpenAiCompat(api_key: _, base_url: _, provider_name: _): build_openai_body(
      cfg,
      messages,
      tools,
      schema_opt,
      stream?
    )
    Gemini(api_key: _, base_url: _): build_gemini_body(cfg, messages, tools, schema_opt)
  end
end

fn parse_openai_response(doc: Json, pricing: Option(ModelPricing)) : Result(ChatResponse, AiError)
  in_tok = doc.int_at("usage.prompt_tokens") or 0
  out_tok = doc.int_at("usage.completion_tokens") or 0
  cached_tok = doc.int_at("usage.prompt_tokens_details.cached_tokens") or 0
  usage = Usage(
    input_tokens: in_tok,
    output_tokens: out_tok,
    cache_read_tokens: cached_tok,
    estimated_micro_usd: estimate_cost_micro_usd(in_tok, out_tok, pricing)
  )
  choice0 = case doc.path("choices")
    Some(Json.Array(cs)): cs.first or Json.Object({})
    Some(_) | None: Json.Object({})
  end
  text = choice0.text_at("message.content") or ""
  stop_reason = choice0.text_at("finish_reason") or "stop"
  var calls = []
  if choice0.path("message.tool_calls") is Some(Json.Array(raw_tcs))
    var idx = 0
    for tc in raw_tcs
      tid = tc.text_at("id") or "call_#{idx}"
      fname = tc.text_at("function.name") or ""
      raw_args = tc.text_at("function.arguments") or "{}"
      args_json = case Json.parse(raw_args)
        Ok(aj): aj
        Error(_): Json.Object({})
      end
      if not fname.empty?
        calls = calls.append(ToolCall(id: tid, name: fname, arguments: args_json))
      end
      idx += 1
    end
  end
  Ok(ChatResponse(text: text, tool_calls: calls, stop_reason: stop_reason, usage: usage, raw: doc))
end

fn parse_anthropic_response(doc: Json, pricing: Option(ModelPricing), structured?: Bool) : Result(
  ChatResponse,
  AiError
)
  in_tok = doc.int_at("usage.input_tokens") or 0
  out_tok = doc.int_at("usage.output_tokens") or 0
  cached_tok = doc.int_at("usage.cache_read_input_tokens") or 0
  usage = Usage(
    input_tokens: in_tok,
    output_tokens: out_tok,
    cache_read_tokens: cached_tok,
    estimated_micro_usd: estimate_cost_micro_usd(in_tok, out_tok, pricing)
  )
  stop_reason = doc.text_at("stop_reason") or "end_turn"
  var text_parts = []
  var calls = []
  var structured_text = None
  if doc.path("content") is Some(Json.Array(blocks))
    for blk in blocks
      btype = blk.text_at("type") or ""
      if btype == "text"
        t = blk.text_at("text") or ""
        if not t.empty?
          text_parts = text_parts.append(t)
        end
      else if btype == "tool_use"
        tid = blk.text_at("id") or "toolu_0"
        tname = blk.text_at("name") or ""
        tinp = blk.get("input") or Json.Object({})
        if structured? and tname == "emit_structured_output"
          structured_text = Some(tinp.to_text)
        else if not tname.empty?
          calls = calls.append(ToolCall(id: tid, name: tname, arguments: tinp))
        end
      end
    end
  end
  final_text = structured_text or text_parts.join("")
  Ok(ChatResponse(text: final_text, tool_calls: calls, stop_reason: stop_reason, usage: usage, raw: doc))
end

fn parse_gemini_response(doc: Json, pricing: Option(ModelPricing)) : Result(ChatResponse, AiError)
  in_tok = doc.int_at("usageMetadata.promptTokenCount") or 0
  out_tok = doc.int_at("usageMetadata.candidatesTokenCount") or 0
  cached_tok = doc.int_at("usageMetadata.cachedContentTokenCount") or 0
  usage = Usage(
    input_tokens: in_tok,
    output_tokens: out_tok,
    cache_read_tokens: cached_tok,
    estimated_micro_usd: estimate_cost_micro_usd(in_tok, out_tok, pricing)
  )
  cand0 = case doc.path("candidates")
    Some(Json.Array(cs)): cs.first or Json.Object({})
    Some(_) | None: Json.Object({})
  end
  stop_reason = cand0.text_at("finishReason") or "STOP"
  var text_parts = []
  var calls = []
  if cand0.path("content.parts") is Some(Json.Array(parts))
    var idx = 0
    for p in parts
      if p.text_at("text") is Some(t)
        text_parts = text_parts.append(t)
      else if p.path("functionCall") is Some(fc)
        fname = fc.text_at("name") or ""
        fargs = fc.get("args") or Json.Object({})
        if not fname.empty?
          calls = calls.append(ToolCall(id: "gem_#{idx}", name: fname, arguments: fargs))
        end
        idx += 1
      end
    end
  end
  Ok(
    ChatResponse(
      text: text_parts.join(""),
      tool_calls: calls,
      stop_reason: stop_reason,
      usage: usage,
      raw: doc
    )
  )
end

fn check_budget(spent: Int, limit_opt: Option(Int)) : Result(Unit, AiError)
  examples
    check_budget(100, Some(100)) is Ok(Unit)
    check_budget(101, Some(100)) is Error(_)
    check_budget(500, None) is Ok(Unit)
  end

  case limit_opt
    None: Ok(Unit)
    Some(lim):
      if spent > lim
        Error(BudgetExceeded(spent_micro_usd: spent, limit_micro_usd: lim))
      else
        Ok(Unit)
      end
  end
end

fn send_completion(
  cfg: AiConfig,
  messages: List(Message),
  tools: List(ToolSpec),
  schema_opt: Option(Json),
  net: Network
) : Result(ChatResponse, AiError)
  if cfg.max_tokens <= 0
    return Error(InvalidConfig(reason: "max_tokens must be positive"))
  end
  if cfg.timeout_ms <= 0
    return Error(InvalidConfig(reason: "timeout_ms must be positive"))
  end
  url = try provider_endpoint_url(cfg, "chat")
  hdrs = try provider_headers(cfg.provider)
  body = build_request_body(cfg, messages, tools, schema_opt, false)
  var req = Http.post(url).within(cfg.timeout_ms.milliseconds).json(body)
  for (hk, hv) in hdrs
    req = req.header(hk, hv)
  end
  key = provider_key(cfg.provider)
  res = case Http.send(req, net)
    Ok(r): r
    Error(he): return Error(HttpFailed(status: None, message: trim_error_snippet(he.to_text, key)))
  end
  if res.status < 200 or res.status >= 300
    raw_txt = Http.text(res) or ""
    return Error(HttpFailed(status: Some(res.status), message: trim_error_snippet(raw_txt, key)))
  end
  doc = case Http.json(res)
    Ok(d): d
    Error(je): return Error(HttpFailed(status: Some(res.status), message: trim_error_snippet(je.to_text, key)))
  end
  parsed = case cfg.provider
    Anthropic(api_key: _, base_url: _): try parse_anthropic_response(
      doc,
      cfg.pricing,
      schema_opt != None
    )
    OpenAi(api_key: _, base_url: _) | OpenAiCompat(api_key: _, base_url: _, provider_name: _): try parse_openai_response(
      doc,
      cfg.pricing
    )
    Gemini(api_key: _, base_url: _): try parse_gemini_response(doc, cfg.pricing)
  end
  _b = try check_budget(parsed.usage.estimated_micro_usd, cfg.max_micro_usd)
  Ok(parsed)
end

## Sends a chat completion request (with optional `tools`) over capability-confined `net`.
fn chat(cfg: AiConfig, messages: List(Message), tools: List(ToolSpec), net: Network) : Result(
  ChatResponse,
  AiError
)
  send_completion(cfg, messages, tools, None, net)
end

## Forces compiler-derived `Json.schema[T]()` output and retries decode/validation errors up to `max_retries` times.
fn generate_object(
  cfg: AiConfig,
  messages: List(Message),
  max_retries: Int,
  net: Network
) : Result((T, Usage), AiError)
  where T: Json
  schema = Json.schema[T]()
  attempts_allowed = if max_retries < 0: 1 else: max_retries + 1
  var cur_msgs = messages
  var total_usage = zero_usage()
  var attempt = 0
  var last_err = ""
  while attempt < attempts_allowed
    attempt += 1
    resp = try send_completion(cfg, cur_msgs, [], Some(schema), net)
    total_usage = add_usage(total_usage, resp.usage)
    _b = try check_budget(total_usage.estimated_micro_usd, cfg.max_micro_usd)
    clean = strip_json_fences(resp.text)
    case Json.decode[T](clean.bytes)
      Ok(val): return Ok((val, total_usage))
      Error(de):
        last_err = de.to_text
        cur_msgs = cur_msgs.append(assistant_msg(resp.text, [])).append(
          user_msg("Output did not match schema (#{last_err}). Return ONLY valid JSON matching the schema.")
        )
    end
  end
  Error(SchemaValidationFailed(attempts: attempt, last_error: last_err))
end

## Initializes a bounded multi-turn agent loop state (`max_steps >= 1`).
fn start_agent(messages: List(Message), max_steps: Int) : AgentState
  capped = if max_steps < 1: 1 else: max_steps
  AgentState(messages: messages, steps_taken: 0, max_steps: capped, total_usage: zero_usage())
end

## Executes one model turn of `start_agent`, returning `AgentDone` or `AgentNeedsTools` without closures.
fn step_agent(cfg: AiConfig, state: AgentState, tools: List(ToolSpec), net: Network) : Result(
  AgentStep,
  AiError
)
  examples
    step_agent(
      default_config(OpenAi(api_key: "k", base_url: None), "gpt-4o-mini"),
      AgentState(messages: [], steps_taken: 2, max_steps: 2, total_usage: zero_usage()),
      [],
      Network.fake({})
    ) ==
      Error(MaxStepsExceeded(steps: 2))
  end

  if state.steps_taken >= state.max_steps
    return Error(MaxStepsExceeded(steps: state.steps_taken))
  end
  _b0 = try check_budget(state.total_usage.estimated_micro_usd, cfg.max_micro_usd)
  resp = try chat(cfg, state.messages, tools, net)
  next_usage = add_usage(state.total_usage, resp.usage)
  _b1 = try check_budget(next_usage.estimated_micro_usd, cfg.max_micro_usd)
  next_msgs = state.messages.append(assistant_msg(resp.text, resp.tool_calls))
  next_state = AgentState(
    messages: next_msgs,
    steps_taken: state.steps_taken + 1,
    max_steps: state.max_steps,
    total_usage: next_usage
  )
  if resp.tool_calls.empty?
    Ok(AgentDone(reply: resp.text, state: next_state, usage: next_usage))
  else
    Ok(AgentNeedsTools(calls: resp.tool_calls, state: next_state))
  end
end

## Appends executed `(tool_call_id, output_text)` results into `AgentState` before calling `step_agent` again.
fn apply_tool_results(state: AgentState, results: List((Text, Text))) : AgentState
  var msgs = state.messages
  for (cid, body) in results
    msgs = msgs.append(tool_result_msg(cid, body))
  end
  var next = state
  next.messages = msgs
  next
end

## Upgrades a route response into a zero-buffering SSE relay (`Arvo.Live.relay_llm_stream`) for `cfg`.
fn relay_chat_stream(
  cfg: AiConfig,
  messages: List(Message),
  initial_events: List((Option(Text), Text))
) : Result(Api.Response, AiError)
  if cfg.model.trim.empty?
    return Error(InvalidConfig(reason: "model must not be empty"))
  end
  url = try provider_endpoint_url(cfg, "stream")
  hdrs = try provider_headers(cfg.provider)
  body = build_request_body(cfg, messages, [], None, true)
  opts = case cfg.provider
    Anthropic(api_key: _, base_url: _): Live.anthropic_relay_options()
    OpenAi(api_key: _, base_url: _) | OpenAiCompat(api_key: _, base_url: _, provider_name: _): Live.openai_relay_options()
    Gemini(api_key: _, base_url: _): Live.gemini_relay_options()
  end
  Ok(Live.relay_llm_stream(url, hdrs, body, initial_events, opts))
end

## Opens an HTTP SSE stream (`Http.open_stream`) and collects SSE event `data` payloads until EOF.
fn stream_collect_text(
  cfg: AiConfig,
  messages: List(Message),
  net: Network
) : Result(List(Http.SseEvent), AiError)
  url = try provider_endpoint_url(cfg, "stream")
  hdrs = try provider_headers(cfg.provider)
  body = build_request_body(cfg, messages, [], None, true)
  var req = Http.post(url).within(cfg.timeout_ms.milliseconds).json(body)
  for (hk, hv) in hdrs
    req = req.header(hk, hv)
  end
  key = provider_key(cfg.provider)
  st0 = case Http.open_stream(req, net)
    Ok(s): s
    Error(he): return Error(HttpFailed(status: None, message: trim_error_snippet(he.to_text, key)))
  end
  if Http.stream_status(st0) < 200 or Http.stream_status(st0) >= 300
    return Error(
      HttpFailed(status: Some(Http.stream_status(st0)), message: "upstream stream HTTP #{Http.stream_status(st0)}")
    )
  end
  var cur = st0
  var out = []
  var steps = 0
  while steps < 4096
    steps += 1
    case Http.next_sse_event(cur)
      Error(he): return Error(HttpFailed(status: Some(Http.stream_status(st0)), message: trim_error_snippet(he.to_text, key)))
      Ok((ev_opt, next_st)):
        cur = next_st
        case ev_opt
          Some(ev): out = out.append(ev)
          None: return Ok(out)
        end
    end
  end
  Ok(out)
end

## Generates float embedding vectors via OpenAI, OpenAiCompat, or Gemini `batchEmbedContents`.
fn embed_texts(cfg: AiConfig, texts: List(Text), net: Network) : Result(
  (List(List(Float)), Usage),
  AiError
)
  return Ok(([], zero_usage())) if texts.empty?
  url = try provider_endpoint_url(cfg, "embed")
  hdrs = try provider_headers(cfg.provider)
  key = provider_key(cfg.provider)
  body = case cfg.provider
    Gemini(api_key: _, base_url: _):
      reqs = texts.map(fn(t)
        Json.Object({
          "model": Json.String("models/#{cfg.model}"),
          "content": Json.Object({"parts": Json.Array([Json.Object({"text": Json.String(t)})])})
        })
      end)
      Json.Object({"requests": Json.Array(reqs)})
    Anthropic(api_key: _, base_url: _):
      return Error(InvalidConfig(reason: "Anthropic provider does not expose an embeddings endpoint"))
    OpenAi(api_key: _, base_url: _) | OpenAiCompat(api_key: _, base_url: _, provider_name: _):
      Json.Object({
        "model": Json.String(cfg.model),
        "input": Json.Array(texts.map(fn(t) Json.String(t) end))
      })
  end

  var req = Http.post(url).within(cfg.timeout_ms.milliseconds).json(body)
  for (hk, hv) in hdrs
    req = req.header(hk, hv)
  end
  res = case Http.send(req, net)
    Ok(r): r
    Error(he): return Error(HttpFailed(status: None, message: trim_error_snippet(he.to_text, key)))
  end
  if res.status < 200 or res.status >= 300
    return Error(
      HttpFailed(status: Some(res.status), message: trim_error_snippet(Http.text(res) or "", key))
    )
  end
  doc = case Http.json(res)
    Ok(d): d
    Error(je): return Error(HttpFailed(status: Some(res.status), message: trim_error_snippet(je.to_text, key)))
  end

  in_tok = doc.int_at("usage.prompt_tokens") or 0
  usage = Usage(
    input_tokens: in_tok,
    output_tokens: 0,
    cache_read_tokens: 0,
    estimated_micro_usd: estimate_cost_micro_usd(in_tok, 0, cfg.pricing)
  )
  _b = try check_budget(usage.estimated_micro_usd, cfg.max_micro_usd)

  vecs = case cfg.provider
    Gemini(api_key: _, base_url: _):
      raw_embs = case doc.path("embeddings")
        Some(Json.Array(arr)): arr
        Some(_) | None: return Error(HttpFailed(status: Some(res.status), message: "missing embeddings array"))
      end
      raw_embs.map(fn(item)
        case item.path("values")
          Some(Json.Array(vs)): vs.filter_map(fn(x)
            case Json.decode[Float](x.to_text.bytes)
              Ok(f): Some(f)
              Error(_): None
            end
          end)
          Some(_) | None: []
        end
      end)
    Anthropic(api_key: _, base_url: _) | OpenAi(api_key: _, base_url: _) | OpenAiCompat(api_key: _, base_url: _, provider_name: _):
      raw_data = case doc.path("data")
        Some(Json.Array(arr)): arr
        Some(_) | None: return Error(HttpFailed(status: Some(res.status), message: "missing embedding data array"))
      end
      raw_data.map(fn(item)
        case item.path("embedding")
          Some(Json.Array(vs)): vs.filter_map(fn(x)
            case Json.decode[Float](x.to_text.bytes)
              Ok(f): Some(f)
              Error(_): None
            end
          end)
          Some(_) | None: []
        end
      end)
  end
  Ok((vecs, usage))
end

struct DemoSummary
  title: Text
  priority: Int
end

test "Arvo.Ai executes typed generate_object retries, multi-step tool loop, budgets, SSE relays, embeddings, and secret redaction"
  assert validate_endpoint_url("https://api.openai.com/v1/chat/completions") is Ok(_)
  assert validate_endpoint_url("http://127.0.0.1:11434/v1/chat/completions") is Ok(_)
  assert validate_endpoint_url("http://evil.example.com/v1/chat") is Error(InsecureEndpoint(url: _))
  assert strip_json_fences("```json\n{\"a\":1}\n```") == "{\"a\":1}"

  net = Network.fake_scripted([
    # 1. OpenAI structured output: invalid first reply triggers automatic retry and recovers
    (
      "POST",
      "https://api.openai.com/v1/chat/completions",
      [
        Network.Respond(
          response: Http.reply(
            200,
            "{\"choices\":[{\"message\":{\"content\":\"not json\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":100,\"completion_tokens\":20}}"
          )
        ),
        Network.Respond(
          response: Http.reply(
            200,
            "{\"choices\":[{\"message\":{\"content\":\"```json\\n{\\\"title\\\":\\\"Fix bill\\\",\\\"priority\\\":1}\\n```\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":150,\"completion_tokens\":30}}"
          )
        )
      ]
    ),
    # 2. Anthropic agent tool loop: tool_use followed by final answer
    (
      "POST",
      "https://api.anthropic.com/v1/messages",
      [
        Network.Respond(
          response: Http.reply(
            200,
            "{\"content\":[{\"type\":\"tool_use\",\"id\":\"tu_1\",\"name\":\"lookup_bill\",\"input\":{\"id\":7}}],\"stop_reason\":\"tool_use\",\"usage\":{\"input_tokens\":50,\"output_tokens\":20}}"
          )
        ),
        Network.Respond(
          response: Http.reply(
            200,
            "{\"content\":[{\"type\":\"text\",\"text\":\"Bill 7 is $42.00\"}],\"stop_reason\":\"end_turn\",\"usage\":{\"input_tokens\":80,\"output_tokens\":15}}"
          )
        )
      ]
    ),
    # 3. Gemini completion + SSE stream failure redacting secret
    (
      "POST",
      "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent",
      [
        Network.Respond(
          response: Http.reply(
            200,
            "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Gemini ok\"}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":10,\"candidatesTokenCount\":5}}"
          )
        )
      ]
    ),
    (
      "POST",
      "https://api.openai.com/v1/embeddings",
      [
        Network.Respond(
          response: Http.reply(
            200,
            "{\"data\":[{\"embedding\":[0.25,0.75]}],\"usage\":{\"prompt_tokens\":12}}"
          )
        )
      ]
    ),
    (
      "POST",
      "https://api.fail.example/v1/chat/completions",
      [Network.Respond(response: Http.reply(401, "invalid key sk-super-secret-xyz"))]
    )
  ])

  oai = default_config(OpenAi(api_key: "sk-test", base_url: None), "gpt-5-mini")
    .with_pricing(ModelPricing(input_micro_usd_per_1m: 1000000, output_micro_usd_per_1m: 2000000))
    .with_max_budget(5000)

  assert generate_object[DemoSummary](oai, [user_msg("summarize")], 2, net) is Ok((obj, usage))
  assert obj.title == "Fix bill" and obj.priority == 1
  assert usage.input_tokens == 250 and usage.output_tokens == 50

  ant = default_config(Anthropic(api_key: "ant-test", base_url: None), "claude-sonnet-4-5")
  tool = ToolSpec(name: "lookup_bill", description: "Lookup bill", input_schema: Json.Object({}))
  s0 = start_agent([user_msg("check bill 7")], 3)
  st1 = case step_agent(ant, s0, [tool], net)
    Ok(AgentNeedsTools(calls: cs, state: s1)):
      assert cs.size == 1 and (cs.first or stop "c").name == "lookup_bill"
      apply_tool_results(s1, [((cs.first or stop "c").id, "{\"amount\":4200}")])
    Ok(AgentDone(reply: _, state: _, usage: _)) | Error(_): stop "expected tool call"
  end
  assert step_agent(ant, st1, [tool], net) is Ok(AgentDone(reply: "Bill 7 is $42.00", state: _, usage: _))

  # MaxSteps guard fails closed
  s_done_cap = start_agent([user_msg("loop")], 1)
  var capped = s_done_cap
  capped.steps_taken = 1
  assert step_agent(ant, capped, [], net) == Error(MaxStepsExceeded(steps: 1))

  gem = default_config(Gemini(api_key: "gem-secret", base_url: None), "gemini-2.5-flash")
  assert chat(gem, [user_msg("hi")], [], net) is Ok(gres) and gres.text == "Gemini ok"

  # Budget ceiling rejection & error key redaction
  tight = oai.with_max_budget(1)
  assert embed_texts(tight, ["hello"], net) is Error(BudgetExceeded(spent_micro_usd: _, limit_micro_usd: 1))

  bad_cfg = default_config(
    OpenAiCompat(
      api_key: "sk-super-secret-xyz",
      base_url: "https://api.fail.example/v1",
      provider_name: "local"
    ),
    "m"
  )
  case chat(bad_cfg, [user_msg("hi")], [], net)
    Error(err): assert not to_text(err).contains?("sk-super-secret-xyz")
    Ok(_): stop "expected 401 failure"
  end

  assert relay_chat_stream(oai, [user_msg("stream")], [(Some("ai.start"), "{}")]) is Ok(sres) and
    Api.sse_relay_spec(sres) != None
end
