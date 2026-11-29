## Single-binary AI-first Arvo v0.7.1 starter application (`Arvo.Ai`, `Arvo.Modb.Rag`,
## `Arvo.Modb.Approvals`, `Arvo.Modb.Threads`, `Arvo.Modb.AgentRuns`, `Arvo.Seo` + SSR prerender,
## `Arvo.Billing` + `Arvo.Policy`, and `Arvo.Metrics`).
module Main
use Api
use Arvo.Ai
use Arvo.Billing
use Arvo.Modb.Threads
use Arvo.WebTest
use Http
use Json
use Kb
use Routes

api
  port 8080
  static "/assets" from "public/assets"

  get "/" Routes.home
  get "/pricing" Routes.pricing
  get "/sitemap.xml" Routes.sitemap
  get "/robots.txt" Routes.robots
  get "/metrics" Routes.metrics_prom
  get "/metrics/otlp" Routes.metrics_otlp

  post "/webhooks/stripe" Routes.post_webhook
  post "/api/ai/chat" Routes.post_chat
  get "/api/kb/search" Routes.kb_search
  get "/api/approvals" Routes.list_approvals
  post "/api/approvals/:world_id/approve" Routes.approve_world
  post "/api/approvals/:world_id/reject" Routes.reject_world
  post "/api/threads" Routes.create_thread
  get "/api/threads/:thread_id/messages" Routes.list_thread_messages
  get "/api/threads/:thread_id/stream" Routes.stream_thread
  post "/api/agent-runs" Routes.start_agent_run
  post "/api/agent-runs/step" Routes.step_agent_worker
  get "/api/agent-runs/:run_id" Routes.get_agent_run

  status Routes.Forbidden(_) = 403
  status Routes.BadInput(_) = 422
  status Routes.ServerFailed(_) = 500
end

## Supports `mo run main.mo --arvo-contracts` for `arvo contracts`.
fn main(args: Args, console: Console) : Int
  if args.list.contains?("--arvo-contracts")
    console.print(Json.encode(Routes.contracts()))
    0
  else
    console.print("Start server with: mo serve main.mo")
    0
  end
end

test "Arvo AI Starter serves SEO SSR shells, metrics, Stripe webhooks, RAG, and World approvals"
  files = Files.in_memory({
    "public/assets/main.js": "console.log('arvo ai starter');",
    "public/assets/main.css": "body{margin:0}",
    "public/prerender/index.html": "<main><h1>Prerendered Arvo AI</h1></main>",
    "public/prerender/pricing.html": "<main><h1>Pro Plan</h1></main>"
  })
  t0 = Time.parse("2026-11-28T12:00:00Z") or stop "t0"
  clock = Clock.fixed(t0)
  rng = SecureRandom.seeded(7)
  wh_secret = "whsec_starter_secret"
  env = Env.of({"STRIPE_WEBHOOK_SECRET": wh_secret, "OPENAI_API_KEY": "sk-test"})

  app = ApiTest.start(Main, files, clock, rng, env)
  guest = WebTest.with_header(WebTest.start(), "Host", "localhost:8080")

  # 1. Prerendered SSR shell + SEO tags + sitemap/robots + Prometheus/OTLP metrics
  home_res = WebTest.get(guest, app, "/").1
  assert home_res.status == 200
  assert home_res.text.contains?("<main><h1>Prerendered Arvo AI</h1></main>")
  assert home_res.text.contains?("property=\"og:title\"")
  assert home_res.text.contains?("application/ld+json")

  sm_res = WebTest.get(guest, app, "/sitemap.xml").1
  assert sm_res.status == 200 and sm_res.text.contains?("https://arvo.example.com/pricing")
  rb_res = WebTest.get(guest, app, "/robots.txt").1
  assert rb_res.status == 200 and rb_res.text.contains?("Sitemap: https://arvo.example.com/sitemap.xml")

  prom_res = WebTest.get(guest, app, "/metrics").1
  assert prom_res.status == 200 and prom_res.text.contains?("arvo_ai_prompt_tokens_total")
  otlp_res = WebTest.get(guest, app, "/metrics/otlp").1
  assert otlp_res.status == 200 and otlp_res.text.contains?("resourceMetrics")

  # 2. Policy denies AI chat before active Stripe webhook -> 200 after signed webhook -> idempotent replay
  unbilled_req = Api.post("/api/ai/chat").with_bytes(
    Json.Object({"customer_id": Json.String("cus_ada"), "prompt": Json.String("Summarize backup")})
      .to_text.bytes,
    "application/json"
  )
  net_chat = Network.fake_scripted([
    (
      "POST",
      "https://api.openai.com/v1/chat/completions",
      [
        Network.Respond(
          response: Http.Response(
            status: 200,
            headers: [],
            body: "{\"id\":\"cmpl_1\",\"model\":\"gpt-5-mini\",\"choices\":[{\"message\":{\"content\":\"Snapshots look healthy.\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":12,\"completion_tokens\":8,\"total_tokens\":20}}".bytes
          )
        )
      ]
    )
  ]).allow_hosts(["api.openai.com"])

  assert Routes.post_chat(unbilled_req, files, clock, env, net_chat) is Ok(denied_res) and
    denied_res.status == 403

  ts0 = Billing.unix_seconds(t0)
  wh_body = """
    {"id":"evt_sub_1","type":"customer.subscription.created","data":{"object":{"id":"sub_ada","object":"subscription","customer":"cus_ada","status":"active","current_period_end":1800000000,"metadata":{"plan_id":"pro"}}}}
    """
  sig_hex = case Billing.compute_stripe_signature(wh_secret, ts0, wh_body)
    Ok(s): s
    Error(_): stop "sig"
  end
  wh_req = Api.post("/webhooks/stripe").with_header("Stripe-Signature", "t=#{ts0},v1=#{sig_hex}")
    .with_bytes(wh_body.bytes, "application/json")
  assert Routes.post_webhook(wh_req, files, clock, env) is Ok(wh_res1) and
    wh_res1.text.contains?("\"applied\":true")
  assert Routes.post_webhook(wh_req, files, clock, env) is Ok(wh_res2) and
    wh_res2.text.contains?("\"applied\":false")

  assert Routes.post_chat(unbilled_req, files, clock, env, net_chat) is Ok(chat_res)
  assert chat_res.status == 200
  assert chat_res.text.contains?("Snapshots look healthy.")
  assert chat_res.text.contains?("\"quota_remaining\":4980")

  # 3. Governed hybrid RAG (`public:docs` visible, `secret:keys` withheld) + World approvals workflow
  emb_payload = Json.Object({
    "object": Json.String("list"),
    "model": Json.String("text-embedding-3-small"),
    "data": Json.Array([
      Json.Object({
        "index": Json.int(0),
        "embedding": Json.Array(
          [0.9, 0.1, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0].map(fn(f) Json.float(f) or Json.Null end)
        )
      })
    ]),
    "usage": Json.Object({"prompt_tokens": Json.int(8), "total_tokens": Json.int(8)})
  }).to_text
  net_emb = Network.fake_scripted([
    (
      "POST",
      "https://api.openai.com/v1/embeddings",
      [Network.Respond(response: Http.Response(status: 200, headers: [], body: emb_payload.bytes))]
    ),
    (
      "POST",
      "https://api.openai.com/v1/embeddings",
      [Network.Respond(response: Http.Response(status: 200, headers: [], body: emb_payload.bytes))]
    )
  ]).allow_hosts(["api.openai.com"])
  emb_cfg = Ai.default_config(Ai.OpenAi(api_key: "sk-test", base_url: None), "text-embedding-3-small")
  rag_cfg = Kb.rag_config(8)

  assert Kb.index_doc(
    files,
    Routes.kb_db_path,
    net_emb,
    emb_cfg,
    rag_cfg,
    "doc-pub",
    "public:docs",
    "Public Guide",
    "docs/public.md",
    "Arvo single-binary deployments verify health checks atomically."
  ) is
    Ok(_)
  assert Kb.index_doc(
    files,
    Routes.kb_db_path,
    net_emb,
    emb_cfg,
    rag_cfg,
    "doc-sec",
    "secret:keys",
    "Internal Vault",
    "vault/keys.md",
    "Arvo vault master encryption keys remain offline."
  ) is
    Ok(_)

  kb_res = WebTest.get(guest, app, "/api/kb/search?q=Arvo").1
  assert kb_res.status == 200
  assert kb_res.text.contains?("Public Guide") and not kb_res.text.contains?("Internal Vault")

  assert Kb.seed_agent_grant(files, Routes.kb_db_path, "g_agent", "agent:docs", t0) == Ok(Unit)
  assert Kb.stage_note_approval(
    files,
    Routes.kb_db_path,
    "w_note_1",
    "g_agent",
    "deploy-checklist",
    "Deploy Checklist",
    "Run arvo deploy --blue-green",
    "Agent drafted release checklist",
    t0
  ) is
    Ok(_)
  assert Kb.publish_note_world(files.read_only, Routes.kb_db_path, "deploy-checklist") == Ok(None)

  list_app_res = WebTest.get(guest, app, "/api/approvals").1
  assert list_app_res.status == 200 and list_app_res.text.contains?("w_note_1")

  app_res = WebTest.post_json(guest, app, "/api/approvals/w_note_1/approve", Json.Object({})).1
  assert app_res.status == 200 and app_res.text.contains?("\"calls\":1")
  assert Kb.publish_note_world(files.read_only, Routes.kb_db_path, "deploy-checklist") is
    Ok(Some(saved_note))
  assert saved_note.title == "Deploy Checklist"

  # 4. Durable Threads & Checkpointed AgentRuns endpoints
  thr_res = WebTest.post_json(
    guest,
    app,
    "/api/threads",
    Json.Object({"actor_id": Json.String("usr_ada"), "title": Json.String("Deploy Thread")})
  ).1
  assert thr_res.status == 201 and thr_res.text.contains?("thr_")
  thr_json = case Json.parse(thr_res.text)
    Ok(j): j
    Error(_): stop "invalid thr_res json"
  end
  tid = thr_json.text_at("thread_id") or stop "missing thread_id"

  tmsgs_res = WebTest.get(guest, app, "/api/threads/#{tid}/messages").1
  assert tmsgs_res.status == 200 and tmsgs_res.text.contains?("\"messages\":[]")

  run_res = WebTest.post_json(
    guest,
    app,
    "/api/agent-runs",
    Json.Object({
      "thread_id": Json.String(tid),
      "actor_id": Json.String("usr_ada"),
      "goal": Json.String("Verify release"),
      "max_steps": Json.int(4),
      "max_micro_usd": Json.int(500)
    })
  ).1
  assert run_res.status == 201 and run_res.text.contains?("run_")
  run_json = case Json.parse(run_res.text)
    Ok(j): j
    Error(_): stop "invalid run_res json"
  end
  rid = run_json.text_at("run_id") or stop "missing run_id"

  get_run_res = WebTest.get(guest, app, "/api/agent-runs/#{rid}").1
  assert get_run_res.status == 200 and get_run_res.text.contains?("\"checkpoints\":[")

  # 5. Stream persisted thread with ai.citations & Last-Event-ID resume, chat messages+citations, and live agent worker step_once
  kb_hits = case Kb.search_governed(files.read_only, Routes.kb_db_path, Kb.rag_config(8), "Arvo", None, false)
    Ok(hs): hs
    Error(_): []
  end
  cites = Threads.citations_from_rag_hits(kb_hits.take(1))
  assert cites.size == 1
  msg_chat_req = Api.post("/api/ai/chat").with_bytes(
    Json.Object({
      "customer_id": Json.String("cus_ada"),
      "messages": Json.Array([
        Json.Object({"role": Json.String("user"), "content": Json.String("Arvo")})
      ])
    }).to_text.bytes,
    "application/json"
  )
  net_chat_2 = Network.fake_scripted([
    (
      "POST",
      "https://api.openai.com/v1/chat/completions",
      [
        Network.Respond(
          response: Http.Response(
            status: 200,
            headers: [],
            body: "{\"id\":\"cmpl_2\",\"model\":\"gpt-5-mini\",\"choices\":[{\"message\":{\"content\":\"Grounded deploy answer.\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":5,\"total_tokens\":15}}".bytes
          )
        )
      ]
    )
  ]).allow_hosts(["api.openai.com"])
  assert Routes.post_chat(msg_chat_req, files, clock, env, net_chat_2) is Ok(msg_chat_res)
  assert msg_chat_res.status == 200 and msg_chat_res.text.contains?("Public Guide")
  assert Threads.append_message(
    files,
    Routes.thread_db_path,
    rng,
    clock,
    tid,
    "user",
    "Explain single-binary deploy",
    [],
    [],
    Ai.zero_usage()
  ) is
    Ok(_)
  assert Threads.append_message(
    files,
    Routes.thread_db_path,
    rng,
    clock,
    tid,
    "assistant",
    "Use arvo deploy --blue-green.",
    cites,
    [],
    Ai.Usage(input_tokens: 10, output_tokens: 5, cache_read_tokens: 0, estimated_micro_usd: 15)
  ) is
    Ok(_)

  sse_full = WebTest.get(guest, app, "/api/threads/#{tid}/stream").1
  assert sse_full.status == 200
  assert sse_full.text.contains?("event: ai.citations") and sse_full.text.contains?("Public Guide")
  sse_resumed = Routes.stream_thread(
    Api.get("/api/threads/#{tid}/stream").with_header("Last-Event-ID", "evt_1"),
    files.read_only,
    tid
  )
  assert sse_resumed is Ok(r_sse) and not r_sse.text.contains?("id: evt_1") and
    r_sse.text.contains?("event: ai.citations")

  net_worker = Network.fake_scripted([
    (
      "POST",
      "https://api.openai.com/v1/chat/completions",
      [
        Network.Respond(
          response: Http.Response(
            status: 200,
            headers: [],
            body: "{\"id\":\"cmpl_w\",\"model\":\"gpt-5-mini\",\"choices\":[{\"message\":{\"content\":\"Release verified.\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":14,\"completion_tokens\":6,\"total_tokens\":20}}".bytes
          )
        )
      ]
    )
  ]).allow_hosts(["api.openai.com"])
  assert Routes.step_agent_worker(
    Api.post("/api/agent-runs/step"),
    files,
    clock,
    env,
    net_worker
  ) is
    Ok(step_res) and step_res.status == 200 and step_res.text.contains?("Release verified.")
end
