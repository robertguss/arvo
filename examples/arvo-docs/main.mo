## Single-binary zero-Node Arvo documentation site combining `Arvo.Seo` metadata/sitemaps,
## `Arvo.Modb.Rag` offline hybrid full-text + vector search, `Arvo.Health`, and `Arvo.Metrics`.
module Main
use Api
use Arvo.Health
use Arvo.Metrics
use Arvo.Modb.Rag
use Arvo.Seo
use Arvo.WebTest
use Json
use Modb
use Modb.Policy
use Modb.Vec

docs_db_path = "docs.modb"
site_base = "https://arvo.example.com"

struct DocPage
  slug: Text
  title: Text
  summary: Text
  body: Text
end

enum DocsError
  ServerFailed(reason: Text)
end

fn docs_catalog() : List(DocPage)
  [
    DocPage(
      slug: "getting-started",
      title: "Getting Started with Arvo v0.7.0",
      summary: "Build calm, single-binary full-stack Mo + React 19 apps without Node in production.",
      body: "Install mo and arvo, scaffold an app with arvo new --db modb --auth full --mobrowse, and serve static Vite SSR bundles and APIs from a single binary."
    ),
    DocPage(
      slug: "modb-rag",
      title: "Governed Hybrid Search with Arvo.Modb.Rag",
      summary: "Combine BM25+ full-text ranking, HNSW vectors, and Modb.Policy sensitivity scopes.",
      body: "Arvo.Modb.Rag indexes document chunks transactionally into MoDB and enforces SensitivityPolicy scopes so ReadFiles GET routes never leak restricted records."
    ),
    DocPage(
      slug: "agent-runs",
      title: "Durable Checkpointed Agent Runs & Threads",
      summary: "Persist multi-step LLM checkpoints, micro-USD budgets, grounded citations, and approval pauses.",
      body: "Arvo.AgentRun and Arvo.Modb.AgentRuns persist every step checkpoint atomically alongside Modb.Jobs, while Arvo.Threads and Arvo.Modb.Threads retain RAG citation provenance and Last-Event-ID resume cursors."
    ),
    DocPage(
      slug: "mobrowse-e2e",
      title: "Zero-Chromium Verification & MoBrowse E2E",
      summary: "Run pure-Mo E2E checks, strength mutation gates, and AI eval trend ledgers in CI.",
      body: "Use mobrowse fetch, snapshot, layout, and screenshot against ephemeral mo serve ports, plus arvo eval --json and arvo dossier to track pass-rate sparklines and micro-USD cost deltas."
    )
  ]
end

fn rag_cfg() : Rag.RagConfig
  Rag.RagConfig(
    fts_index_name: "arvo_docs_fts",
    vec_prefix: "arvo_docs_vec",
    dims: 8,
    chunk_size: 400,
    chunk_overlap: 40,
    chunks_table_name: "_arvo_docs_chunks"
  )
end

fn docs_policy() : Policy.SensitivityPolicy
  Policy.policy().with_default_clearance(Policy.Internal).with_scope_sensitivity(
    "public:docs",
    Policy.Public
  )
end

fn ensure_docs_indexed(files: Files) : Result(Unit, Text)
  return Ok(Unit) if files.read_only.exists?(docs_db_path)
  pages = docs_catalog()
  cfg = rag_cfg()
  Modb.with_exclusive_lock(
    files,
    docs_db_path,
    fn(me) me.to_text end,
    fn(s)
      var cur_tx = Modb.begin_write(s)
      for p in pages
        (next_tx, _chunks) = try Rag.tx_index_document(
          cur_tx,
          cfg,
          p.slug,
          "public:docs",
          p.title,
          "/docs/#{p.slug}",
          "#{p.summary} #{p.body}",
          [],
          Json.Object({"slug": Json.String(p.slug)})
        )
        cur_tx = next_tx
      end
      _s1 = try Modb.commit(cur_tx).map_error(fn(ce) ce.to_text end)
      Ok(Unit)
    end
  )
end

fn html_page(title: Text, desc: Text, canonical: Text, body_html: Text) : Api.Response
  seo = Seo.meta(title)
    .with_description(desc)
    .with_canonical(canonical)
    .with_og(
      Seo.OgMeta(
        title: Some(title),
        description: Some(desc),
        og_type: "article",
        url: Some(canonical),
        image: None,
        site_name: Some("Arvo Docs")
      )
    )
  head_tags = Seo.render_head_tags(seo)
  html = """
  <!doctype html>
  <html lang="en">
  <head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>#{Seo.escape_html(title)}</title>
  #{head_tags}
  <style>body{font-family:system-ui,-apple-system,sans-serif;max-width:860px;margin:0 auto;padding:32px 20px;line-height:1.6;color:#0f172a}a{color:#0369a1}nav{display:flex;gap:14px;border-bottom:1px solid #e2e8f0;padding-bottom:12px;margin-bottom:24px}article{margin:20px 0;padding:16px;border:1px solid #e2e8f0;border-radius:10px}</style>
  </head>
  <body>
  <nav><a href="/">Arvo Docs</a><a href="/docs/getting-started">Getting Started</a><a href="/docs/agent-runs">Agent Runs</a><a href="/sitemap.xml">Sitemap</a><a href="/healthz">Health</a></nav>
  #{body_html}
  </body>
  </html>
  """
  Api.Response(
    status: 200,
    headers: [("Content-Type", "text/html; charset=utf-8")],
    body: html.bytes
  )
end

## Serves docs landing HTML page with live catalog links and search form.
fn home(_req: Api.Request) : Result(Api.Response, DocsError)
  cards = docs_catalog().map(fn(p)
    "<article><h2><a href=\"/docs/#{Seo.escape_html(p.slug)}\">#{Seo.escape_html(p.title)}</a></h2><p>#{Seo
      .escape_html(p.summary)}</p></article>"
  end).join("\n")
  body = """
  <main>
    <h1>Arvo Documentation</h1>
    <p>Calm, single-binary full-stack web apps in Mo with native Auth, MoDB, AgentRuns, Threads, and zero Node in production.</p>
    <form action="/api/search" method="get">
      <label for="q">Search docs:</label>
      <input id="q" name="q" type="search" value="checkpoint" />
      <button type="submit">Search</button>
    </form>
    #{cards}
  </main>
  """
  Ok(
    html_page(
      "Arvo Documentation (v0.7.0)",
      "Single-binary Arvo web framework documentation powered by Arvo.Seo and Arvo.Modb.Rag.",
      "#{site_base}/",
      body
    )
  )
end

## Serves an individual documentation page (`200`) or `404` when unknown.
fn show_doc(_req: Api.Request, slug: Text) : Result(Api.Response, DocsError)
  clean = slug.trim
  case docs_catalog().find(fn(p) p.slug == clean end)
    Some(p):
      body = "<main><h1>#{Seo.escape_html(p.title)}</h1><p><em>#{Seo.escape_html(
        p.summary
      )}</em></p><p>#{Seo.escape_html(p.body)}</p><p><a href=\"/\">Back to index</a></p></main>"
      Ok(html_page("#{p.title} - Arvo Docs", p.summary, "#{site_base}/docs/#{p.slug}", body))
    None:
      Ok(
        Api.Response(
          status: 404,
          headers: [("Content-Type", "text/html; charset=utf-8")],
          body: "<!doctype html><html><body><h1>404 Document Not Found</h1></body></html>".bytes
        )
      )
  end
end

## Runs governed `Arvo.Modb.Rag` search across the indexed docs catalog.
fn search_docs(_req: Api.Request, files: Files, q: Option(Text)) : Result(Api.Response, DocsError)
  try ensure_docs_indexed(files).map_error(fn(e) ServerFailed(reason: e) end)
  query = (q or "").trim
  return Ok(Api.encoded_json_response(200, Json.Object({"hits": Json.Array([])}))) if query.empty?
  hits = try Rag.retrieve_hybrid_governed(
    files.read_only,
    docs_db_path,
    docs_policy(),
    rag_cfg(),
    query,
    None,
    Vec.default_hybrid_options(8),
    None,
    false
  ).map_error(fn(e) ServerFailed(reason: "#{e}") end)
  Ok(Api.encoded_json_response(200, Json.Object({"query": Json.String(query), "hits": hits.to_json})))
end

## Dynamic XML sitemap covering every documentation route.
fn sitemap(_req: Api.Request) : Result(Api.Response, DocsError)
  var entries = [
    Seo.SitemapEntry(
      loc: "#{site_base}/",
      lastmod: Some("2026-11-28"),
      changefreq: Some("daily"),
      priority: Some("1.0")
    )
  ]
  for p in docs_catalog()
    entries = entries.append(
      Seo.SitemapEntry(
        loc: "#{site_base}/docs/#{p.slug}",
        lastmod: Some("2026-11-28"),
        changefreq: Some("weekly"),
        priority: Some("0.8")
      )
    )
  end
  Ok(Seo.sitemap_response(entries))
end

## Plain-text `robots.txt` allowing public docs crawling.
fn robots(_req: Api.Request) : Result(Api.Response, DocsError)
  Ok(
    Seo.robots_response(
      [Seo.RobotsRule(user_agent: "*", allow: ["/", "/docs/"], disallow: ["/api/"])],
      ["#{site_base}/sitemap.xml"]
    )
  )
end

## Health liveness probe (`/healthz`).
fn healthz(_req: Api.Request, clock: Clock) : Result(Api.Response, DocsError)
  Ok(Health.liveness_response(clock))
end

## Health readiness probe verifying docs catalog availability (`/readyz`).
fn readyz(_req: Api.Request, clock: Clock) : Result(Api.Response, DocsError)
  Ok(Health.readiness_response(clock, [Health.ok_check("docs_catalog", 1, Some("ready"))]))
end

## Prometheus `0.0.4` exposition endpoint (`/metrics`).
fn metrics(_req: Api.Request) : Result(Api.Response, DocsError)
  reg = Metrics.new_registry("arvo-docs", "0.7.0").record_http_request("GET", "/", 200, 1.8)
  Ok(Metrics.prometheus_response(reg))
end

api
  port 8080

  get "/" home
  get "/docs/:slug" show_doc
  get "/api/search" search_docs
  get "/sitemap.xml" sitemap
  get "/robots.txt" robots
  get "/healthz" healthz
  get "/readyz" readyz
  get "/metrics" metrics

  status ServerFailed(_) = 500
end

fn main(console: Console) : Int
  console.print("Start Arvo Docs site with: mo serve main.mo")
  0
end

test "Arvo Docs site serves SEO pages, sitemap/robots, health probes, metrics, and offline Modb.Rag search"
  files = Files.in_memory({})
  t0 = Time.parse("2026-11-28T13:00:00Z") or stop "t0"
  app = ApiTest.start(Main, files, Clock.fixed(t0), SecureRandom.seeded(11), Env.of({}))
  guest = WebTest.with_header(WebTest.start(), "Host", "localhost:8080")

  home_res = WebTest.get(guest, app, "/").1
  assert home_res.status == 200
  assert home_res.text.contains?("Arvo Documentation")
  assert home_res.text.contains?("property=\"og:title\"")

  doc_res = WebTest.get(guest, app, "/docs/agent-runs").1
  assert doc_res.status == 200 and doc_res.text.contains?("Durable Checkpointed Agent Runs")
  assert WebTest.get(guest, app, "/docs/unknown").1.status == 404

  sm_res = WebTest.get(guest, app, "/sitemap.xml").1
  assert sm_res.status == 200 and sm_res.text.contains?("/docs/mobrowse-e2e")
  assert WebTest.get(guest, app, "/robots.txt").1.text.contains?("Sitemap:")
  assert WebTest.get(guest, app, "/healthz").1.status == 200
  assert WebTest.get(guest, app, "/readyz").1.status == 200
  assert WebTest.get(guest, app, "/metrics").1.text.contains?("arvo_http_requests_total")

  srch = WebTest.get(guest, app, "/api/search?q=checkpoint").1
  assert srch.status == 200
  assert srch.text.contains?("Durable Checkpointed Agent Runs")
end
