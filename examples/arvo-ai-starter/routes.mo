## Routes and Inertia v2/RouteContract manifest for `arvo-ai-starter` combining
## `Arvo.Ai`, `Arvo.Modb.Rag`, `Arvo.Modb.Approvals`, `Arvo.Modb.Threads`,
## `Arvo.Modb.AgentRuns`, `Arvo.Seo`, `Arvo.Billing`, `Arvo.Policy`, and `Arvo.Metrics`.
module Routes
expose HomeProps(..),
SharedProps(..),
ChatInput(..),
ChatOutput(..),
AppError(..),
kb_db_path,
billing_db_path,
thread_db_path,
agent_db_path,
contracts,
home,
pricing,
sitemap,
robots,
metrics_prom,
metrics_otlp,
post_webhook,
post_chat,
kb_search,
list_approvals,
approve_world,
reject_world,
create_thread,
list_thread_messages,
stream_thread,
start_agent_run,
step_agent_worker,
get_agent_run
use Api
use Arvo.Ai
use Arvo.Inertia
use Arvo.Live
use Arvo.Metrics
use Arvo.Modb.AgentRuns
use Arvo.Modb.Threads
use Arvo.Policy
use Arvo.Seo
use Arvo.Sse
use BillingOps
use Json
use Kb
use ThreadStream

kb_db_path = "kb.modb"
billing_db_path = "billing.modb"
thread_db_path = "threads.modb"
agent_db_path = "agent-runs.modb"

## Shared Inertia props carried across public and authenticated pages.
struct SharedProps
  app_name: Text
  version: Text
end

## Typed Inertia props for `/` and `/pricing`.
struct HomeProps
  title: Text
  headline: Text
  plan_price_usd: Int
end

## Typed JSON request body for `POST /api/ai/chat`.
struct ChatInput
  customer_id: Text
  prompt: Text
end

## Typed JSON response payload for `POST /api/ai/chat`.
struct ChatOutput
  reply: Text
  model: Text
  total_tokens: Int
  quota_remaining: Int
end

## Domain errors mapped to HTTP status codes in `Main`'s `api` block.
enum AppError
  Forbidden(reason: Text)
  BadInput(reason: Text)
  ServerFailed(reason: Text)
end

## Typed `AppContractManifest` documenting pages and JSON/SSE API routes.
fn contracts() : Inertia.AppContractManifest
  pages = [
    Inertia.page_contract[HomeProps, SharedProps]("Home", ["/"], Inertia.Of, Inertia.Of),
    Inertia.page_contract[HomeProps, SharedProps]("Pricing", ["/pricing"], Inertia.Of, Inertia.Of)
  ]
  routes = [
    Inertia.route_contract[ChatInput, ChatOutput, AppError](
      "ai.chat",
      "POST",
      "/api/ai/chat",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    )
  ]
  Inertia.AppContractManifest(pages: pages, routes: routes)
end

fn page_seo(title: Text, desc: Text, canonical: Text) : Seo.SeoMeta
  Seo.meta(title)
    .with_description(desc)
    .with_canonical(canonical)
    .with_og(
      Seo.OgMeta(
        title: None,
        description: None,
        og_type: "website",
        url: Some(canonical),
        image: Some("https://arvo.example.com/og.png"),
        site_name: Some("Arvo AI Starter")
      )
    )
    .with_twitter(
      Seo.TwitterCard(
        card: "summary_large_image",
        site: Some("@arvoframework"),
        creator: None,
        title: None,
        description: None,
        image: Some("https://arvo.example.com/og.png")
      )
    )
    .with_json_ld(
      Seo.json_ld_software_app(
        "Arvo AI Starter",
        "DeveloperApplication",
        "Linux",
        desc,
        canonical
      )
    )
end

fn render_ssr_inertia(
  req: Api.Request,
  rf: ReadFiles,
  route_path: Text,
  component: Text,
  props: HomeProps,
  seo: Seo.SeoMeta
) : Api.Response
  head = Seo.render_head_tags(seo)
  fallback_cfg = Inertia.InertiaConfig(
    app_title: seo.title,
    version: "0.4.0",
    vite_dev_url: None,
    entry_js: "/assets/main.js",
    entry_css: ["/assets/main.css"],
    head_extra: head
  )
  cfg = case rf.read_bytes("public/manifest.json")
    Ok(manifest_bytes):
      case Inertia.config_from_manifest(seo.title, manifest_bytes, "src/main.tsx", head)
        Ok(c): c
        Error(_): fallback_cfg
      end
    Error(_): fallback_cfg
  end
  ssr_body = Inertia.load_prerendered_body(rf, "public/prerender", route_path) or ""
  shared = SharedProps(app_name: "arvo-ai-starter", version: "0.4.0")
  p_fields = case props.to_json
    Json.Object(m): m
    Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Array(_): {}
  end
  s_fields = case shared.to_json
    Json.Object(m): m
    Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Array(_): {}
  end
  Inertia.render_with_prerendered_body(
    req,
    cfg,
    200,
    component,
    p_fields,
    s_fields,
    Some("aiStarterNonce"),
    ssr_body
  )
end

## Serves SSR-prerendered + SEO-enriched Home HTML shell (or Inertia JSON when `X-Inertia: true`).
fn home(req: Api.Request, rf: ReadFiles) : Result(Api.Response, AppError)
  seo = page_seo(
    "Arvo AI Starter",
    "Single-binary AI web apps in Mo with MoDB RAG, Worlds, and zero Node in prod.",
    "https://arvo.example.com/"
  )
  Ok(
    render_ssr_inertia(
      req,
      rf,
      "/",
      "Home",
      HomeProps(
        title: "Arvo AI Starter",
        headline: "AI-First Single Binary Apps",
        plan_price_usd: 29
      ),
      seo
    )
  )
end

## Serves SSR-prerendered Pricing page with SEO metadata.
fn pricing(req: Api.Request, rf: ReadFiles) : Result(Api.Response, AppError)
  seo = page_seo(
    "Pricing - Arvo AI Starter",
    "Simple Stripe subscriptions & metered AI token quotas.",
    "https://arvo.example.com/pricing"
  )
  Ok(
    render_ssr_inertia(
      req,
      rf,
      "/pricing",
      "Pricing",
      HomeProps(title: "Pricing", headline: "Pro AI Plan", plan_price_usd: 29),
      seo
    )
  )
end

## Dynamic XML sitemap listing public starter routes.
fn sitemap(_req: Api.Request) : Result(Api.Response, AppError)
  Ok(
    Seo.sitemap_response([
      Seo.SitemapEntry(
        loc: "https://arvo.example.com/",
        lastmod: Some("2026-11-28"),
        changefreq: Some("daily"),
        priority: Some("1.0")
      ),
      Seo.SitemapEntry(
        loc: "https://arvo.example.com/pricing",
        lastmod: Some("2026-11-28"),
        changefreq: Some("weekly"),
        priority: Some("0.8")
      )
    ])
  )
end

## Plain-text `robots.txt` pointing crawlers to `/sitemap.xml`.
fn robots(_req: Api.Request) : Result(Api.Response, AppError)
  Ok(
    Seo.robots_response(
      [Seo.RobotsRule(user_agent: "*", allow: ["/", "/pricing"], disallow: ["/__arvo", "/api"])],
      ["https://arvo.example.com/sitemap.xml"]
    )
  )
end

fn sample_registry() : Metrics.MetricsRegistry
  Metrics.new_registry("arvo-ai-starter", "0.4.0")
    .record_http_request("GET", "/", 200, 4.2)
    .record_ai_call("openai", "gpt-5-mini", 48, 22, 185.0, true)
end

## Prometheus `0.0.4` exposition endpoint `/metrics`.
fn metrics_prom(_req: Api.Request) : Result(Api.Response, AppError)
  Ok(Metrics.prometheus_response(sample_registry()))
end

## OpenTelemetry OTLP/HTTP JSON metrics snapshot endpoint `/metrics/otlp`.
fn metrics_otlp(_req: Api.Request, clock: Clock) : Result(Api.Response, AppError)
  Ok(Api.encoded_json_response(200, Metrics.render_otlp_json(sample_registry(), clock.now)))
end

## Verifies Stripe HMAC webhook signature and records subscription state idempotently.
fn post_webhook(
  req: Api.Request,
  files: Files,
  clock: Clock,
  env: Env
) : Result(Api.Response, AppError)
  secret = env.get("STRIPE_WEBHOOK_SECRET") or "whsec_starter_secret"
  sig = req.header("Stripe-Signature") or ""
  raw_body = req.text or ""
  inserted? = try BillingOps.process_stripe_webhook(
    files,
    billing_db_path,
    clock,
    secret,
    sig,
    raw_body
  ).map_error(fn(e) Forbidden(reason: e) end)
  Ok(
    Api.encoded_json_response(
      200,
      Json.Object({"received": Json.Boolean(true), "applied": Json.Boolean(inserted?)})
    )
  )
end

fn extract_chat_request(raw_body: Text) : Result((Text, Text), AppError)
  doc = try Json.parse(raw_body)
    .map_error(fn(e) BadInput(reason: "invalid chat input: #{e}") end)
  cid = (doc.text_at("customer_id") or "cus_ada").trim
  prompt0 = (doc.text_at("prompt") or "").trim
  var prompt = prompt0
  if prompt.empty? and doc.path("messages") is Some(Json.Array(msgs))
    for m in msgs.reverse
      role = (m.text_at("role") or "").trim
      txt = (m.text_at("content") or "").trim
      if role == "user" and not txt.empty?
        prompt = txt
        break
      end
    end
  end
  if cid.empty? or prompt.empty?
    return Error(BadInput(reason: "customer_id and prompt are required"))
  end
  Ok((cid, prompt))
end

## Policy-gated AI chat endpoint verifying subscription entitlement, metered token quota, calling `Arvo.Ai`,
## and returning governed RAG citations when indexed knowledge matches `prompt`.
fn post_chat(
  req: Api.Request,
  files: Files,
  clock: Clock,
  env: Env,
  net: Network
) : Result(Api.Response, AppError)
  raw_body = req.text or "{}"
  (customer_id, prompt) = try extract_chat_request(raw_body)
  dec = try BillingOps.authorize_ai_request(files.read_only, billing_db_path, customer_id, 50)
    .map_error(fn(e) ServerFailed(reason: e) end)
  if Policy.to_http_response(dec) is Some(res403)
    return Ok(res403)
  end

  api_key = env.get("OPENAI_API_KEY") or "sk-starter-test"
  ai_cfg = Ai.default_config(Ai.OpenAi(api_key: api_key, base_url: None), "gpt-5-mini")
  reply = try Ai.chat(ai_cfg, [Ai.user_msg(prompt)], [], net)
    .map_error(fn(e) ServerFailed(reason: Ai.to_text(e)) end)
  used_tokens = reply.usage.input_tokens + reply.usage.output_tokens
  consume_amt = if used_tokens > 0: used_tokens else: 1
  (_allowed?, rem) = try BillingOps.consume_ai_tokens(
    files,
    billing_db_path,
    clock,
    customer_id,
    5000,
    consume_amt
  ).map_error(fn(e) ServerFailed(reason: e) end)
  citations = if files.read_only.exists?(kb_db_path)
    case Kb.search_governed(files.read_only, kb_db_path, Kb.rag_config(8), prompt, None, false)
      Ok(hits): Threads.citations_from_rag_hits(hits)
      Error(_): []
    end
  else
    []
  end
  Ok(
    Api.encoded_json_response(
      200,
      Json.Object({
        "reply": Json.String(reply.text),
        "model": Json.String(ai_cfg.model),
        "total_tokens": Json.int(used_tokens),
        "quota_remaining": Json.int(rem),
        "citations": citations.to_json
      })
    )
  )
end

## Governed hybrid KB search endpoint (`ReadFiles` only).
fn kb_search(_req: Api.Request, rf: ReadFiles, q: Option(Text)) : Result(Api.Response, AppError)
  query = (q or "").trim
  return Ok(Api.encoded_json_response(200, Json.Object({"hits": Json.Array([])}))) if query.empty?
  hits = try Kb.search_governed(rf, kb_db_path, Kb.rag_config(8), query, None, false)
    .map_error(fn(e) ServerFailed(reason: e) end)
  Ok(Api.encoded_json_response(200, Json.Object({"hits": hits.to_json})))
end

## Lists open speculative `Modb.World` agent approvals and row diffs (`ReadFiles` only).
fn list_approvals(_req: Api.Request, rf: ReadFiles) : Result(Api.Response, AppError)
  pending = try Kb.list_approvals(rf, kb_db_path).map_error(fn(e) ServerFailed(reason: e) end)
  Ok(Api.encoded_json_response(200, Json.Object({"approvals": pending.to_json})))
end

## Approves and lands speculative world `world_id` onto `kb_notes`.
fn approve_world(_req: Api.Request, files: Files, clock: Clock, world_id: Text) : Result(
  Api.Response,
  AppError
)
  landed = try Kb.approve_note_world(files, kb_db_path, world_id, "admin@example.com", clock.now)
    .map_error(fn(e) BadInput(reason: e) end)
  Ok(
    Api.encoded_json_response(
      200,
      Json.Object({"status": Json.String("approved"), "calls": Json.int(landed.calls_replayed)})
    )
  )
end

## Rejects and drops speculative world `world_id`.
fn reject_world(_req: Api.Request, files: Files, clock: Clock, world_id: Text) : Result(
  Api.Response,
  AppError
)
  try Kb.reject_note_world(files, kb_db_path, world_id, clock.now)
    .map_error(fn(e) BadInput(reason: e) end)
  Ok(Api.encoded_json_response(200, Json.Object({"status": Json.String("rejected")})))
end

## Creates a durable `Arvo.Modb.Threads` conversation thread.
fn create_thread(req: Api.Request, files: Files, rng: SecureRandom, clock: Clock) : Result(
  Api.Response,
  AppError
)
  doc = try Json.parse(req.text or "{}")
    .map_error(fn(e) BadInput(reason: "invalid thread JSON: #{e}") end)
  actor_id = (doc.text_at("actor_id") or "usr_ada").trim
  title = (doc.text_at("title") or "AI Thread").trim
  if actor_id.empty? or title.empty?
    return Error(BadInput(reason: "actor_id and title are required"))
  end
  sys_prompt = doc.text_at("system_prompt")
  thr = try Threads.create_thread(files, thread_db_path, rng, clock, actor_id, title, sys_prompt)
    .map_error(fn(e) ServerFailed(reason: e) end)
  Ok(Api.encoded_json_response(201, thr.to_json))
end

## Lists chronological messages for `thread_id` (`ReadFiles` only).
fn list_thread_messages(_req: Api.Request, rf: ReadFiles, thread_id: Text) : Result(
  Api.Response,
  AppError
)
  msgs = try Threads.list_messages(rf, thread_db_path, thread_id, 100)
    .map_error(fn(e) ServerFailed(reason: e) end)
  Ok(
    Api.encoded_json_response(
      200,
      Json.Object({"thread_id": Json.String(thread_id), "messages": msgs.to_json})
    )
  )
end

## Streams persisted messages + grounded RAG citations for `thread_id` as SSE with `Last-Event-ID` resume (`ReadFiles` only).
fn stream_thread(req: Api.Request, rf: ReadFiles, thread_id: Text) : Result(Api.Response, AppError)
  msgs = try Threads.list_messages(rf, thread_db_path, thread_id, 100)
    .map_error(fn(e) ServerFailed(reason: e) end)
  ThreadStream.render_thread_stream(msgs.to_json, Sse.last_event_id(req))
    .map_error(fn(e) ServerFailed(reason: e) end)
end

## Starts a checkpointed `Arvo.Modb.AgentRuns` execution with an atomic `agent.step` job.
fn start_agent_run(req: Api.Request, files: Files, rng: SecureRandom, clock: Clock) : Result(
  Api.Response,
  AppError
)
  doc = try Json.parse(req.text or "{}")
    .map_error(fn(e) BadInput(reason: "invalid agent run JSON: #{e}") end)
  thread_id = (doc.text_at("thread_id") or "thr_default").trim
  actor_id = (doc.text_at("actor_id") or "usr_ada").trim
  goal = (doc.text_at("goal") or "").trim
  if goal.empty?
    return Error(BadInput(reason: "goal is required"))
  end
  max_steps = doc.int_at("max_steps") or 4
  max_budget = doc.int_at("max_micro_usd")
  run = try AgentRuns.create_run(
    files,
    agent_db_path,
    rng,
    clock,
    thread_id,
    actor_id,
    goal,
    [Ai.user_msg(goal)],
    max_steps,
    max_budget,
    true
  ).map_error(fn(e) ServerFailed(reason: e) end)
  Ok(Api.encoded_json_response(201, run.to_json))
end

## Claims and executes one queued `agent.step` job via `AgentRuns.step_once`, broadcasting progress over `Arvo.Live`.
fn step_agent_worker(
  _req: Api.Request,
  files: Files,
  clock: Clock,
  env: Env,
  net: Network
) : Result(Api.Response, AppError)
  api_key = env.get("OPENAI_API_KEY") or "sk-starter-test"
  ai_cfg = Ai.default_config(Ai.OpenAi(api_key: api_key, base_url: None), "gpt-5-mini")
  tools = [
    Ai.ToolSpec(
      name: "kb.publish_note",
      description: "Stage or publish a KB note",
      input_schema: Json.Object({"type": Json.String("object")})
    )
  ]
  case try AgentRuns.step_once(
    files,
    agent_db_path,
    clock,
    ai_cfg,
    tools,
    ["kb.publish_note"],
    net
  ).map_error(fn(e) ServerFailed(reason: e) end)
    None: Ok(Api.encoded_json_response(200, Json.Object({"stepped": Json.Boolean(false)})))
    Some(outcome):
      res = Api.encoded_json_response(
        200,
        Json.Object({"stepped": Json.Boolean(true), "outcome": outcome.to_json})
      )
      Ok(Live.publish(res, "agent-runs", "agent.step", outcome.run.to_json))
  end
end

## Inspects one durable `AgentRunRecord` and its checkpoint history (`ReadFiles` only).
fn get_agent_run(_req: Api.Request, rf: ReadFiles, run_id: Text) : Result(Api.Response, AppError)
  case try AgentRuns.get_run(rf, agent_db_path, run_id).map_error(fn(e) ServerFailed(reason: e) end)
    None: Ok(Api.encoded_json_response(404, Json.Object({"error": Json.String("run not found")})))
    Some(run):
      ckpts = try AgentRuns.list_checkpoints(rf, agent_db_path, run_id)
        .map_error(fn(e) ServerFailed(reason: e) end)
      Ok(Api.encoded_json_response(200, Json.Object({"run": run.to_json, "checkpoints": ckpts.to_json})))
  end
end
