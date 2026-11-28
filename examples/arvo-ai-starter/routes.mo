## Routes and Inertia v2/RouteContract manifest for `arvo-ai-starter` combining
## `Arvo.Ai`, `Arvo.Modb.Rag`, `Arvo.Modb.Approvals`, `Arvo.Seo`, `Arvo.Billing`,
## `Arvo.Policy`, and `Arvo.Metrics`.
module Routes
expose HomeProps(..),
SharedProps(..),
ChatInput(..),
ChatOutput(..),
AppError(..),
kb_db_path,
billing_db_path,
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
reject_world
use Api
use Arvo.Ai
use Arvo.Inertia
use Arvo.Metrics
use Arvo.Policy
use Arvo.Seo
use BillingOps
use Json
use Kb

kb_db_path = "kb.modb"
billing_db_path = "billing.modb"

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
    Inertia.route_contract[ChatInput, SharedProps, ChatOutput](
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
    version: "0.3.0",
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
  shared = SharedProps(app_name: "arvo-ai-starter", version: "0.3.0")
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
  Metrics.new_registry("arvo-ai-starter", "0.3.0")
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

## Policy-gated AI chat endpoint verifying subscription entitlement, metered token quota, and calling `Arvo.Ai`.
fn post_chat(
  req: Api.Request,
  files: Files,
  clock: Clock,
  env: Env,
  net: Network
) : Result(Api.Response, AppError)
  raw_body = req.text or "{}"
  inp = try Json.decode[ChatInput](raw_body.bytes)
    .map_error(fn(e) BadInput(reason: "invalid chat input: #{e.to_text}") end)
  if inp.customer_id.trim.empty? or inp.prompt.trim.empty?
    return Error(BadInput(reason: "customer_id and prompt are required"))
  end
  dec = try BillingOps.authorize_ai_request(files.read_only, billing_db_path, inp.customer_id, 50)
    .map_error(fn(e) ServerFailed(reason: e) end)
  if Policy.to_http_response(dec) is Some(res403)
    return Ok(res403)
  end

  api_key = env.get("OPENAI_API_KEY") or "sk-starter-test"
  ai_cfg = Ai.default_config(Ai.OpenAi(api_key: api_key, base_url: None), "gpt-5-mini")
  reply = try Ai.chat(ai_cfg, [Ai.user_msg(inp.prompt)], [], net)
    .map_error(fn(e) ServerFailed(reason: Ai.to_text(e)) end)
  used_tokens = reply.usage.input_tokens + reply.usage.output_tokens
  consume_amt = if used_tokens > 0: used_tokens else: 1
  (_allowed?, rem) = try BillingOps.consume_ai_tokens(
    files,
    billing_db_path,
    clock,
    inp.customer_id,
    5000,
    consume_amt
  ).map_error(fn(e) ServerFailed(reason: e) end)
  out = ChatOutput(
    reply: reply.text,
    model: ai_cfg.model,
    total_tokens: used_tokens,
    quota_remaining: rem
  )
  Ok(Api.encoded_json_response(200, out.to_json))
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
