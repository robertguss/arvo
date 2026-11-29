## Embedded `arvo guide` playbook, topic slices, full module reference, and compiler error fixer.
module GuideCmd
expose GuideArgs(..),
SectionMeta(..),
guide_usage,
parse_guide_args,
list_sections,
render_overview,
render_section,
render_reference,
explain_error,
run_guide_cmd
use Json

## Parsed CLI flags for `arvo guide`.
struct GuideArgs
  section: Option(Text)
  reference?: Bool
  list?: Bool
  error_query: Option(Text)
  json?: Bool
  help?: Bool
end

## Metadata describing one sliceable section of `arvo guide`.
struct SectionMeta
  name: Text
  title: Text
  summary: Text
  lines: Int
  bytes: Int
end

## Usage text for `arvo guide`.
fn guide_usage() : Text
  """
  usage: arvo guide [--section NAME | --reference | --list | --error CODE] [--json]

  Prints the embedded Arvo agent playbook, focused topic recipes, complete module
  reference, or deterministic fixes for Mo/Arvo compiler & verification errors.
  Companion to `mo guide` (Mo language syntax & stdlib rules).

  Sections:
    overview   Canonical app, scaffold commands, 10 golden rules, and verify loop (default)
    web        Inertia v2 contracts, SSR prerender, Seo, Changeset, Form, Uploads, Live, React
    auth       Auth, AuthKit, Session, Csrf, Totp, Webauthn, Orgs, Policy, Security headers
    data       SQLite vs MoDB (ReadFiles GETs, lock discipline, Table, Jobs, Search, TimeTravel)
    ai         Arvo.Ai (Ollama/US-ZDR/OpenAI/Anthropic), AgentRuns.step_once, Threads, Rag, Approvals
    billing    Stripe Billing, HMAC webhooks, BillingStore, Policy quotas, Metrics, Health, Deploy
    testing    WebTest/ApiTest, SecurityMatrix, Eval (--arvo-eval-report), Feature, Sim, MoBrowse
    errors     Before/after repair recipes for E0035, E0050, E0074, E0091, E0093, E1152 & more

  Flags:
    --section NAME   Print one guide topic section
    --reference      Print overview + all sections + complete module catalog
    --list           List sections with line and byte counts
    --error CODE     Explain a Mo/Arvo error code or paste a compiler diagnostic line
    --json           Emit structured JSON output
    -h, --help       Show this help
  """
end

fn next_flag_value(args: List(Text), idx: Int, flag: Text) : Result(Text, Text)
  v = args.get(idx + 1) or ""
  if v.empty? or v.starts_with?("-")
    Error("`#{flag}` requires a value. Run `arvo guide --help`.")
  else
    Ok(v)
  end
end

fn valid_section_names() : List(Text)
  ["overview", "web", "auth", "data", "ai", "billing", "testing", "errors"]
end

## Parses arguments after `arvo guide`.
fn parse_guide_args(args: List(Text)) : Result(GuideArgs, Text)
  var sec = None
  var ref? = false
  var list? = false
  var err_q = None
  var json? = false
  var i = 0

  while i < args.size
    a = args.get(i) or ""
    if a == "--help" or a == "-h"
      return Ok(
        GuideArgs(
          section: None,
          reference?: false,
          list?: false,
          error_query: None,
          json?: false,
          help?: true
        )
      )
    else if a == "--section"
      v = try next_flag_value(args, i, a)
      clean = v.trim.ascii_lowercase
      if not valid_section_names().contains?(clean)
        return Error(
          "unknown guide section '#{v}'. Valid: #{valid_section_names().join(", ")}."
        )
      end
      sec = Some(clean)
      i += 1
    else if a == "--reference"
      ref? = true
    else if a == "--list"
      list? = true
    else if a == "--error"
      v = try next_flag_value(args, i, a)
      err_q = Some(v)
      i += 1
    else if a == "--json"
      json? = true
    else
      return Error("unknown argument '#{a}' for `arvo guide`. Run `arvo guide --help`.")
    end
    i += 1
  end

  var modes = 0
  if sec is Some(_)
    modes += 1
  end
  if ref?
    modes += 1
  end
  if list?
    modes += 1
  end
  if err_q is Some(_)
    modes += 1
  end
  if modes > 1
    return Error("choose only one of `--section`, `--reference`, `--list`, or `--error`.")
  end

  Ok(
    GuideArgs(
      section: sec,
      reference?: ref?,
      list?: list?,
      error_query: err_q,
      json?: json?,
      help?: false
    )
  )
end

fn overview_text() : Text
  """
  # Build a finished Arvo application (`v0.7.1`)

  Arvo is a batteries-included, AI-first full-stack web framework on Mo (`mo serve`),
  pairing React 19 + Inertia v2 + Vite SSR prerendering with zero-Node production binaries.
  Read `mo guide` first for Mo language syntax, stdlib (`List`, `Map`, `Json`), and `mo fix`.
  Read this guide for Arvo conventions, verified recipes, and feedback loops.

  ## Start from scaffolds, not blank files

  Use `arvo new` and `arvo gen` before writing boilerplate by hand:

  - New app (MoDB + Auth + AI + MoBrowse):
    `arvo new my-app --db modb --auth full --ai --mobrowse`
  - New SQLite app:
    `arvo new my-app --db sqlite --auth full [--orgs] [--mcp] [--ai] [--mobrowse]`
  - Vertical slices inside an app:
    `arvo gen resource Project title:Text budget:Int [--db modb|sqlite]`
    `arvo gen auth Members --db modb|sqlite`
    `arvo gen page Dashboard title:Text`
    `arvo gen job DigestEmail`
    `arvo gen mcp-tool ExportReport format:Text`
    `arvo gen ai-agent TriageAgent`
    `arvo gen approval-action PublishDraft`

  ## Write this minimal Arvo app

  Every Arvo web app connects an `api ... end` router (`Api`), SEO `<head>` tags (`Arvo.Seo`),
  typed Inertia contracts (`Arvo.Inertia`), and deterministic socketless tests (`Arvo.WebTest`):

  ```mo
  ## Minimal verified Arvo app demonstrating Inertia, Seo, RouteContract, and WebTest.
  module GuideDemo
  expose contracts, home, echo
  use Api
  use Arvo.Inertia
  use Arvo.Seo
  use Arvo.WebTest
  use Json

  struct SharedProps
    app_name: Text
  end

  struct HomeProps
    headline: Text
  end

  struct EchoInput
    message: Text
  end

  struct EchoOutput
    echoed: Text
  end

  enum AppError
    BadInput(reason: Text)
  end

  fn contracts() : Inertia.AppContractManifest
    pages = [Inertia.page_contract[HomeProps, SharedProps]("Home", ["/"], Inertia.Of, Inertia.Of)]
    routes = [
      Inertia.route_contract[EchoInput, EchoOutput, AppError](
        "demo.echo",
        "POST",
        "/api/echo",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      )
    ]
    Inertia.AppContractManifest(pages: pages, routes: routes)
  end

  ## Serves SEO-enriched Inertia HTML (or `X-Inertia: true` JSON).
  fn home(req: Api.Request) : Result(Api.Response, AppError)
    seo = Seo.meta("Guide Demo").with_description("Single-binary Arvo starter.")
    cfg = Inertia.InertiaConfig(
      app_title: seo.title,
      version: "0.7.1",
      vite_dev_url: None,
      entry_js: "/assets/main.js",
      entry_css: ["/assets/main.css"],
      head_extra: Seo.render_head_tags(seo)
    )
    Ok(
      Inertia.render_page(
        req,
        cfg,
        "Home",
        HomeProps(headline: "Zero-Node Arvo App"),
        SharedProps(app_name: "guide-demo")
      )
    )
  end

  ## Validates JSON input with `Json.decode` and returns typed JSON.
  fn echo(req: Api.Request) : Result(Api.Response, AppError)
    raw = req.text or "{}"
    inp = try Json.decode[EchoInput](raw.bytes)
      .map_error(fn(e) BadInput(reason: "invalid json: \#{e.to_text}") end)
    clean = inp.message.trim
    if clean.empty?
      return Error(BadInput(reason: "message is required"))
    end
    Ok(Api.encoded_json_response(200, EchoOutput(echoed: clean).to_json))
  end

  api
    port 8080

    get "/" home
    post "/api/echo" echo

    status BadInput(_) = 400
  end

  test "GuideDemo serves SEO Inertia shell and validates JSON routes without sockets"
    app = ApiTest.start(GuideDemo)
    guest = WebTest.start()

    res_home = WebTest.get(guest, app, "/").1
    assert res_home.status == 200
    assert res_home.text.contains?("Zero-Node Arvo App")
    assert res_home.text.contains?("Single-binary Arvo starter.")

    res_ok = WebTest.post_json(guest, app, "/api/echo", EchoInput(message: "calm")).1
    assert res_ok.status == 200 and res_ok.text.contains?("calm")

    res_bad = WebTest.post_json(guest, app, "/api/echo", EchoInput(message: "  ")).1
    assert res_bad.status == 400
  end
  ```

  ## Follow these Arvo rules

  1. **Module file naming (`E0035`):** `module MyModule` must match `my-module.mo`. Prefer single-segment names for files nested under `tests/evals/` or `lib/` (e.g. `module AssistantEval` in `tests/evals/assistant-eval.mo`).
  2. **Zero unused imports (`E0093`):** Every `use ...` module must be referenced in that file.
  3. **Avoid alias collisions on `use`:** `use Arvo.X.Threads` and `use Arvo.Modb.Threads` both bind local alias `Threads`. Never import both in the same file; keep pure SSE serialization in a focused sibling module (e.g. `thread-stream.mo`).
  4. **Never capture capabilities in closures (`E0091`):** Never capture `Files`, `ReadFiles`, `Network`, `Clock`, `SecureRandom`, `Env`, or `Sqlite.Database` inside `fn(...)` or `Modb.with_*_lock` callbacks. Pass capabilities as explicit function arguments and run `Ai.chat` / `Http` / `Clock.now` *outside* MoDB locks.
  5. **Positional generic order:** Write `Inertia.route_contract[Input, Output, Error](...)`, `Inertia.route_contract_no_input[Output, Error](...)`, and `Inertia.page_contract[Props, Shared](...)`.
  6. **`or` only unwraps `Option` or `Bool` (`E0074`):** Never write `res or fallback` on `Result`. Use `try`, `case`, or `assert expr is Ok(val)` in tests.
  7. **No `List.fold` (`E0050`):** Use a `for item in items` loop with `var acc = ...` or `List.reduce`.
  8. **Stay within Mo lowering limits (`E1152`):** Split large apps cleanly across sibling modules (`routes.mo`, `kb.mo`, `billing-ops.mo`). For large `MoDB + Auth v2` apps, run MoBrowse E2E out-of-process via `scripts/mobrowse-e2e.sh`.
  9. **Never hand-edit `frontend/src/arvo.gen.ts`:** Always regenerate it from Mo contracts via `arvo contracts`.
  10. **Never weaken specs to go green:** Keep `.feature.md`, `strength/**/*`, and `arvo.toml` synced with real changes (`arvo verify` detects tampering).

  ## Work in this loop

  1. Scaffold or read context (`arvo new` / `arvo gen` / `arvo mcp` resources).
  2. Edit Mo handlers + React pages (`frontend/src/pages/`).
  3. Run `mo format` -> `mo check main.mo` -> `mo fix` -> `mo test main.mo`.
  4. Regenerate TypeScript types & typecheck React: `arvo contracts --check`.
  5. Run AI evals (`arvo eval --json`, expecting `"report_present?":true` when `--arvo-eval-report` is wired).
  6. Run `arvo verify --tier fast --json` (or `full` before shipping) and `arvo dossier`.

  ## Common error codes (quick fixes)

  | Code / Symptom | Fix |
  | --- | --- |
  | `E0035` module name mismatch | Rename `module FooBar` to match `foo-bar.mo` (single segment for `tests/evals/*.mo`) |
  | `E0050` missing `.fold` | Replace `items.fold(...)` with `var` + `for x in items` loop |
  | `E0074` `or` on `Result` | Use `try expr`, `case expr`, or `assert expr is Ok(v)` |
  | `E0091` closure captures capability | Move `Network`/`Clock`/`Files` calls out of `fn(...)` & `Modb.with_*_lock` |
  | `E0093` unused import | Remove the unused `use ...` line |
  | `E0108`/`E0109`/`E0110` route/status error | Add exhaustive `status Case = code` arms for every `AppError` variant |
  | `E1110` dependency path missing | Stage sibling `arvo`/`modb`/`mobrowse` folders or fix `mo.toml` paths |
  | `E1152` lowering limit reached | Split helpers into sibling `.mo` modules or run `scripts/mobrowse-e2e.sh` |

  ## Load only the section you need

  - `arvo guide --section web` · `auth` · `data` · `ai` · `billing` · `testing` · `errors`
  - `arvo guide --error E0091` — explain a compiler/CLI error with before/after code
  - `arvo guide --reference` — full reference + module catalog
  - `arvo guide --list [--json]` — section sizes and token planning
  """
end

fn web_section() : Text
  """
  # Web, Inertia v2, SSR, Seo & React (`--section web`)

  ## Inertia v2 & Production Vite Manifests

  Use `Inertia.render_page(req, cfg, "Home", props, shared)` on `GET` handlers so browsers get
  an escaped HTML shell (with SSR body if prerendered) and `X-Inertia: true` clients get JSON:

  ```mo
  cfg = case rf.read_bytes("public/manifest.json")
    Ok(mb): Inertia.config_from_manifest(seo.title, mb, "src/main.tsx", head) or fallback_cfg
    Error(_): fallback_cfg
  end
  ssr_body = Inertia.load_prerendered_body(rf, "public/prerender", "/") or ""
  Inertia.render_with_prerendered_body(req, cfg, 200, "Home", prop_map, shared_map, Some(nonce), ssr_body)
  ```

  - Declare `contracts() : Inertia.AppContractManifest` with `page_contract[Props, Shared]` and
    `route_contract[Input, Output, Error]`, then run `arvo contracts` to generate `frontend/src/arvo.gen.ts`.
  - Use `arvo build --prerender` with `[seo]` `ssr_entry = "src/ssr.tsx"` and `prerender_routes = ["/"]`
    in `arvo.toml` so Vite prerenders static HTML at build time with zero Node needed in production.

  ## SEO, Forms, Uploads & Real-Time SSE

  - **`Arvo.Seo`:** Build head tags with `Seo.meta(title).with_description(...).with_canonical(...).with_og(...).with_json_ld(...)`,
    serve `/sitemap.xml` via `Seo.sitemap_response(entries)`, and serve `/robots.txt` via `Seo.robots_response(rules, sitemaps)`.
  - **`Arvo.Changeset`:** Chain pure validations (`.require_non_empty("title", x.title).min_len(...)`)
    and return HTTP `422` Inertia field error bags cleanly.
  - **`Arvo.Uploads`:** Rejects disguised HTML/XSS & SVGs by magic-byte sniffing, enforces owner quotas,
    confines local blobs, and generates SigV4 S3 presigned URLs (`Arvo.S3`).
  - **`Arvo.Live` & `Arvo.Sse`:** Emit sanitized SSE frames (`Sse.json_event(Some(id), event, json)`),
    publish `inertia.reload` events (`Live.publish`), and pair with `useArvoLive` / `useArvoForm` /
    `useArvoUpload` in `@arvo/react`.
  """
end

fn auth_section() : Text
  """
  # Native Auth, Sessions, MFA, Orgs & Policy (`--section auth`)

  Use `arvo gen auth <Name> --db modb|sqlite` or `Arvo.AuthKit` for turnkey batteries-included auth:

  - **Sessions (`Arvo.Session`, `Arvo.Keyring`):** `AES-256-GCM` sealed cookies (`HttpOnly`, `Secure`,
    `SameSite=Lax`) storing SHA-256 token digests on disk (`AuthStore`), sliding expiry, MFA timestamps,
    and elevated sudo timestamps.
  - **CSRF (`Arvo.Csrf`):** Constant-time double-submit `XSRF-TOKEN` cookie matched against `X-XSRF-TOKEN` header.
  - **Passwords, TOTP & Passkeys (`Arvo.Auth`, `Arvo.Totp`, `Arvo.Webauthn`):** OpenSSL 3 scrypt hashing,
    RFC 6238 TOTP replay windows + single-use recovery codes, FIDO2 WebAuthn (`ES256`/`RS256`), and OIDC PKCE (`Arvo.Oidc`).
  - **API Tokens & Organizations (`Arvo.ApiTokens`, `Arvo.Orgs`):** Scoped bearer tokens with prefix lookup
    + multi-tenant organization memberships and roles (`Owner`, `Admin`, `Member`, `Viewer`).
  - **Authorization (`Arvo.Policy`):** Always compose fail-closed checks and convert `Deny` with `Policy.to_http_response`:

  ```mo
  dec = Policy.all_of([
    Policy.require_authenticated(viewer),
    Policy.require_entitlement(sub, "pro"),
    Policy.require_quota("tokens", 5000, used_tokens, requested_tokens)
  ])
  if Policy.to_http_response(dec) is Some(res403)
    return Ok(res403)
  end
  ```
  """
end

fn data_section() : Text
  """
  # Storage: SQLite vs MoDB (`--section data`)

  Arvo lets you pick SQLite, MoDB, or both in one app while keeping `lib/arvo/*.mo` core storage-agnostic.

  ## SQLite (`Arvo.Sqlite.*`, zero external deps)

  - Declare `sqlite db from "app.sqlite"` inside `api ... end` (`mo serve` pools per-worker handles with
    automatic `ROLLBACK` on handler stop; pass `Sqlite.in_memory()` in tests).
  - Batteries included: `Migrations` (forward-only SHA-256 verified), `Sessions`, `AuthStore`, `Audit`,
    `Jobs` (`BEGIN IMMEDIATE` claim + backoff + stale recovery), `RateLimit`, `Uploads`, `BillingStore`.

  ## MoDB (`packages/arvo-modb`, pure-Mo CoW B+Tree + Hash-Chained Ledger)

  1. **Lock-free `GET` routes:** Take `rf: ReadFiles` (NOT `Files`) on read handlers and check `rf.exists?(db_path)` first.
  2. **Transactional `Modb.Table` writes:** Open inside `Modb.with_exclusive_lock(files, db_path, fn(e) e.to_text end, fn(s) ... end)`,
     mutate via `Modb.begin_write(s)` + `Table.put(...)`, and `Modb.commit(tx)`.
  3. **Zero I/O or Clock calls inside locks (`E0091`):** Capture pure values (`id`, `now = clock.now`, `ai_reply`)
     *before* calling `Modb.with_exclusive_lock` (or pass values as parameters into helper functions).
  4. **Unique MoDB capabilities:** `Arvo.Modb.Search` (BM25+ + HNSW vector RRF), `Arvo.Modb.LiveFeeds`,
     `Arvo.Modb.Approvals` (`Modb.World` forks), `Arvo.Modb.TimeTravel` (selective undo), and `Arvo.Modb.Backup`.
  """
end

fn ai_section() : Text
  """
  # AI-First Runtime: Local/ZDR LLMs, RAG, Agents & Threads (`--section ai`)

  ## 1. Provider-Agnostic LLM SDK (`Arvo.Ai`)

  Works identically with OpenAI, Anthropic, Gemini, **local Ollama/Qwen**, or **US-hosted OpenAI-compatible ZDR** endpoints:

  ```mo
  # Works with OpenAI, US-ZDR OpenAI-compatible hosts, or local Ollama (`http://127.0.0.1:11434/v1`)
  base = env.get("AI_BASE_URL")
  ai_cfg = Ai.default_config(Ai.OpenAi(api_key: api_key, base_url: base), "qwen3-coder:30b")
    .with_max_tokens(1024)
    .with_max_budget(25000) # hard micro-USD ceiling
  ```

  - Structured JSON outputs: `Ai.generate_object[MyStruct](ai_cfg, msgs, retries, net)` enforces `Json.schema[MyStruct]()`.
  - Tool loop: `Ai.step_agent` returns `AgentDone(text: ..., state: ...)` or `AgentNeedsTools(calls: ..., state: ...)`.

  ## 2. Durable Checkpointed Agent Runs (`Arvo.AgentRun` + `Arvo.Modb.AgentRuns`)

  - Enqueue atomically: `AgentRuns.create_run(files, db, rng, clock, thread_id, actor, goal, msgs, max_steps, max_uusd, true)`.
  - Drive in a worker (outside locks): `AgentRuns.step_once(files, db, clock, ai_cfg, tools, ["sensitive.tool"], net)`
    claims the next `"agent.step"` job via `Jobs.claim_next`, runs `Ai.step_agent`, persists the checkpoint,
    and transitions to `"waiting_approval"` if an approval-required tool is invoked.
  - Resume cleanly after human sign-off: `AgentRuns.resume_with_tools(files, db, rng, clock, run_id, tool_results, approver, true)`.

  ## 3. Grounded Threads & Speculative World Approvals (`Threads`, `Rag`, `Approvals`)

  - **RAG (`Arvo.Modb.Rag`):** Index offline inside `Modb.with_exclusive_lock` via
    `Rag.tx_index_document(tx, cfg, doc_id, scope, title, uri, text, emb, Json.Null)`
    (or `Rag.index_document(files, db, net, ai_cfg, cfg, ...)` outside locks); query via
    `Rag.retrieve_hybrid_governed(rf, kb_path, policy, cfg, query, query_vec_opt, Vec.default_hybrid_options(10), None, is_admin)`
    and map hits via `Threads.citations_from_rag_hits(hits)`.
  - **Thread SSE (`Arvo.Threads` + `Arvo.Modb.Threads`):** Keep `Arvo.Threads` (`resume_events_after`,
    `format_citations_sse`) in a dedicated sibling module (e.g. `thread-stream.mo`) so `Threads` never collides
    with `Arvo.Modb.Threads`. Pair on the frontend with `useArvoChat` (`Last-Event-ID`, `reconnect()`) and `<CitationList />`.
  - **Approvals (`Arvo.Modb.Approvals`):** Stage mutations in `Modb.World` (`stage_agent_action`), inspect diffs
    with `<ApprovalCard />`, and finish via `approve_and_land` or `reject_approval`.
  """
end

fn billing_section() : Text
  """
  # Stripe Billing, Quotas, Metrics & Zero-Downtime Deploy (`--section billing`)

  - **Webhooks & Entitlements (`Arvo.Billing`, `Arvo.Sqlite.BillingStore` / `Arvo.Modb.BillingStore`):**
    1. Verify constant-time HMAC: `Billing.verify_stripe_signature(secret, sig_header, raw_body, clock.now, 300)`.
    2. Parse payload (`Billing.parse_stripe_event(raw_body)`) and apply idempotently inside `BillingStore`.
    3. Gate paid/AI routes using `Policy.require_entitlement(sub, "pro")` and `Policy.require_quota("tokens", limit, used, units)`.
  - **Observability (`Arvo.Metrics`, `Arvo.Health`):**
    Expose `/metrics` (`Metrics.prometheus_response(reg)`), `/metrics/otlp` (`Metrics.otlp_json_response(reg)`),
    `/healthz` (`Health.liveness_response(clock)`), and `/readyz` (`Health.readiness_response(clock, checks)`).
  - **Production Build & Deploy (`arvo build`, `arvo deploy`):**
    `arvo build --prerender` builds React assets, runs SSR prerendering (`src/ssr.tsx`), and bundles a
    zero-Node release into `.arvo/dist/`. `arvo deploy <HOST> --blue-green` uploads the single-binary bundle,
    pre-flights health checks on standby `PORT+1`, and swaps atomically with automatic rollback.
  """
end

fn testing_section() : Text
  """
  # Testing, Eval Budgets, SecurityMatrix, MoBrowse & Dossier (`--section testing`)

  ## 1. Socketless Full-Stack Tests (`Arvo.WebTest` + `Network.fake_scripted`)

  - Drive real HTTP/Inertia routes in memory: `app = ApiTest.start(Main, files, clock, rng, env)`,
    `session = WebTest.with_header(WebTest.start(), "Host", "localhost:8080")`.
  - Test login + CSRF flows via `WebTest.prepare` / `post_form` / `follow_redirect` and deterministic LLM responses
    via `Network.fake_scripted([("POST", "https://api.openai.com/v1/chat/completions", [Network.Respond(...)])])`.
  - Audit every route automatically for auth bypass, CSRF gaps, XSS reflection, and headers using `Arvo.Testing.SecurityMatrix`.

  ## 2. AI Eval Cost & Latency Gates (`Arvo.Testing.Eval` + `--arvo-eval-report`)

  Implement `fn main(args: Args, console: Console) : Int` alongside `test "..."` in `tests/evals/*.mo`
  so `arvo eval` captures real `total_micro_usd` and `max_latency_ms` into `.arvo/evidence/eval-report.json`
  and `.arvo/dossier/eval-history.jsonl` (rendered as an SVG sparkline in `arvo dossier`):

  ```mo
  fn main(args: Args, console: Console) : Int
    if args.list.contains?("--arvo-eval-report")
      console.print(Eval.report_to_json(build_report()).to_text)
      0
    else
      0
    end
  end
  ```

  ## 3. Zero-Chromium E2E (`MoBrowse`), Simulation & Mutation (`--strength`)

  - **`Arvo.Mobrowse.E2e`:** Run in-process via `test-mobrowse-e2e.mo` or out-of-process via `scripts/mobrowse-e2e.sh`
    (verifies 390px/1280px layouts, SEO tags, ARIA text, and PNG captures without Chromium).
  - **Verification Ladder:** `arvo contracts --check` -> `arvo feature --validate` -> `arvo eval --json` ->
    `arvo verify --tier fast|feature|full` -> `arvo dossier` -> `arvo log`.
  """
end

fn errors_section() : Text
  """
  # Deterministic Fixes for Common Mo & Arvo Errors (`--section errors`)

  Use `arvo guide --error "paste diagnostic"` or consult these exact fixes:

  ## E0035 — Module name doesn't match file path
  - **Cause:** `tests/evals/assistant-eval.mo` had `module Evals.Assistant` (expects `evals/assistant.mo`).
  - **Fix:** Use a single-segment name matching the filename: `module AssistantEval` (matches `assistant-eval.mo`).

  ## E0050 — No visible function has this dot-call name (e.g. `.fold`)
  - **Cause:** `List` in Mo has `map`, `filter`, `reduce`, `any?`, `all?`, `sort_by`—not `.fold`.
  - **Fix:** Replace `xs.fold(0, fn(a, x) a + x.n end)` with `var total = 0` + `for x in xs; total += x.n; end`.

  ## E0074 — `or` unwraps `Option` or combines `Bool`, not `Result`
  - **Cause:** Writing `read_text(p) or ""` on a `Result(Text, FileError)`.
  - **Fix:** Write `try expr` in functions returning `Result`, `case expr; Ok(v): ...; Error(_): ...; end`,
    or `assert expr is Ok(val)` inside `test` blocks.

  ## E0091 — Closure captures a capability (`Files`, `Network`, `Clock`, `Sqlite`, `Env`)
  - **Cause:** Calling `clock.now` or `Ai.chat(..., net)` inside `Modb.with_exclusive_lock(..., fn(s) ... end)` or `.map(fn(x) ... end)`.
  - **Fix:** Compute `now = clock.now` and external HTTP/AI calls *before* entering the closure/lock, passing pure data inside.

  ## E0093 — Unused `use` import
  - **Cause:** Importing `use Json` in a module that does not call `Json.*` or `.to_json`.
  - **Fix:** Delete the unused `use ...` line (unused imports are compile errors in Mo).

  ## E0108 / E0109 / E0110 — `api` status / handler mismatch
  - **Cause:** Returning `Result(Api.Response, MyError)` without mapping every `MyError` constructor in `status ... = code`.
  - **Fix:** Add exhaustive `status BadInput(_) = 400`, `status Forbidden(_) = 403`, etc. inside `api ... end`.

  ## Alias collision (`Arvo.Threads` vs `Arvo.Modb.Threads`)
  - **Cause:** Both bind local alias `Threads` if imported in the same `.mo` file.
  - **Fix:** Put `use Arvo.Threads` SSE formatting in a tiny sibling module (e.g. `thread-stream.mo`) and import that instead.

  ## E1110 — Path dependency folder missing / Landlock boundary
  - **Cause:** Running `mo check`/`arvo` when sibling `../modb` or `../mobrowse` sits outside CWD/sandbox root.
  - **Fix:** Run from a common parent folder containing `arvo/`, `modb/`, `mobrowse/`, or verify standalone apps where deps are local.

  ## E1152 — Mo compiler lowering budget exceeded
  - **Cause:** One module (e.g. huge `main.mo` pulling MoDB + Auth v2 + MoBrowse together) exceeds lowering budget.
  - **Fix:** Extract helper modules (`routes.mo`, `kb.mo`, `billing-ops.mo`) and use `scripts/mobrowse-e2e.sh` for E2E tests.

  ## `arvo contracts --check` drift or `tsc --noEmit` mismatch
  - **Cause:** Modified Mo `PageContract`/`RouteContract` without updating `frontend/src/arvo.gen.ts` or wrong `route_contract` order.
  - **Fix:** Ensure `Inertia.route_contract[Input, Output, Error]` order, then run `arvo contracts`.
  """
end

fn module_catalog_text() : Text
  """
  # Complete Arvo `v0.7.1` Module Catalog (`use ...`)

  - **Core (`lib/arvo/`, 42 DB-agnostic modules):** `Arvo.Action`, `Arvo.AgentRun`, `Arvo.Ai`, `Arvo.ApiTokens`,
    `Arvo.Auth`, `Arvo.AuthKit`, `Arvo.Billing`, `Arvo.Changeset`, `Arvo.Cookie`, `Arvo.Csrf`, `Arvo.DevDashboard`,
    `Arvo.Discovery`, `Arvo.Flash`, `Arvo.Form`, `Arvo.Health`, `Arvo.Id`, `Arvo.Inertia`, `Arvo.Keyring`, `Arvo.Live`, `Arvo.Mail`,
    `Arvo.Mcp`, `Arvo.Metrics`, `Arvo.Oidc`, `Arvo.Orgs`, `Arvo.Pagination`, `Arvo.Policy`, `Arvo.Props`,
    `Arvo.RateLimit`, `Arvo.S3`, `Arvo.Security`, `Arvo.SecurityMatrixCore`, `Arvo.Seo`, `Arvo.Session`,
    `Arvo.Snapshot`, `Arvo.Sse`, `Arvo.Threads`, `Arvo.Totp`, `Arvo.Uploads`, `Arvo.Web`, `Arvo.WebTest`,
    `Arvo.Webauthn`, `Arvo.Webhooks`.
  - **SQLite (`lib/arvo/sqlite/`, 8 modules):** `Arvo.Sqlite.Audit`, `Arvo.Sqlite.AuthStore`,
    `Arvo.Sqlite.BillingStore`, `Arvo.Sqlite.Jobs`, `Arvo.Sqlite.Migrations`, `Arvo.Sqlite.RateLimit`,
    `Arvo.Sqlite.Sessions`, `Arvo.Sqlite.Uploads`.
  - **Testing (`lib/arvo/testing/`, 8 modules):** `Arvo.Testing.Eval`, `Arvo.Testing.Feature`,
    `Arvo.Testing.Replay`, `Arvo.Testing.SecurityMatrix`, `Arvo.Testing.Seed`, `Arvo.Testing.Sim`,
    `Arvo.Testing.SqliteTest`, `Arvo.Testing.Statechart`.
  - **MoDB (`packages/arvo-modb/`, 16 modules):** `Arvo.Modb.AgentRuns`, `Arvo.Modb.Approvals`,
    `Arvo.Modb.AuthStore`, `Arvo.Modb.Backup`, `Arvo.Modb.BillingStore`, `Arvo.Modb.Inspector`,
    `Arvo.Modb.Jobs`, `Arvo.Modb.LiveFeeds`, `Arvo.Modb.Rag`, `Arvo.Modb.RateLimit`, `Arvo.Modb.Search`,
    `Arvo.Modb.Sessions`, `Arvo.Modb.Testing`, `Arvo.Modb.Threads`, `Arvo.Modb.TimeTravel`, `Arvo.Modb.Uploads`.
  - **MoBrowse (`packages/arvo-mobrowse/`):** `Arvo.Mobrowse.E2e` (zero-Chromium DOM/layout/SEO/PNG E2E).
  - **`@arvo/react` (`packages/arvo-react/`):** `LoginPage`, `RegisterPage`, `VerifyEmailPage`,
    `ForgotPasswordPage`, `ResetPasswordPage`, `MfaChallengePage`, `SecuritySettingsPage`,
    `useArvoChat`, `useArvoForm`, `useArvoLive`, `useArvoUpload`, `<ApprovalCard />`, `<CitationList />`,
    `<AuditTimeline />`, `<FlashToaster />`, `<DataTable />`, `<Pagination />`, `<Modal />`.
  """
end

fn raw_sections() : List((Text, Text, Text, Text))
  [
    (
      "overview",
      "Overview & Minimal Verified App",
      "Scaffold commands, canonical compile-tested GuideDemo app, 10 golden rules, and feedback loop",
      overview_text()
    ),
    (
      "web",
      "Web, Inertia v2, SSR, Seo & React",
      "Typed Inertia contracts, vite manifest/SSR prerender, Seo, Changeset, Uploads, Live SSE",
      web_section()
    ),
    (
      "auth",
      "Auth, Sessions, MFA, Orgs & Policy",
      "Sealed sessions, CSRF, scrypt, TOTP, WebAuthn passkeys, API keys, Orgs, fail-closed Policy",
      auth_section()
    ),
    (
      "data",
      "Storage: SQLite vs MoDB",
      "SQLite pooling vs MoDB ReadFiles GETs, lock discipline, Table writes, Search, TimeTravel",
      data_section()
    ),
    (
      "ai",
      "AI Runtime, Agents, Threads & RAG",
      "Arvo.Ai (Ollama/US-ZDR/OpenAI/Anthropic), AgentRuns.step_once, Threads, Rag, Approvals",
      ai_section()
    ),
    (
      "billing",
      "Stripe Billing, Metrics & Deploy",
      "Verified Stripe webhooks, quotas, Prometheus/OTLP metrics, Health, arvo build & blue-green deploy",
      billing_section()
    ),
    (
      "testing",
      "Testing, Eval, SecurityMatrix & MoBrowse",
      "Socketless WebTest, Network.fake_scripted, Eval --arvo-eval-report, MoBrowse E2E, verify & dossier",
      testing_section()
    ),
    (
      "errors",
      "Error Code Repair Cookbook",
      "Deterministic before/after fixes for E0035, E0050, E0074, E0091, E0093, E0108, E1110, E1152",
      errors_section()
    )
  ]
end

## Returns section metadata (names, titles, summaries, line counts, byte sizes).
fn list_sections() : List(SectionMeta)
  raw_sections().map(fn(entry)
    (name, title, summary, body) = entry
    SectionMeta(
      name: name,
      title: title,
      summary: summary,
      lines: body.lines.size,
      bytes: body.byte_count
    )
  end)
end

## Returns the compact default overview playbook (`arvo guide`).
fn render_overview() : Text
  overview_text()
end

## Returns a single named topic section (`overview`, `web`, `auth`, `data`, `ai`, `billing`, `testing`, `errors`).
fn render_section(name: Text) : Result(Text, Text)
  clean = name.trim.ascii_lowercase
  case raw_sections().find(fn(entry) entry.0 == clean end)
    Some(entry): Ok(entry.3)
    None:
      Error("unknown guide section '#{name}'. Valid sections: #{valid_section_names().join(", ")}.")
  end
end

## Returns the full multi-section reference playbook and module catalog (`arvo guide --reference`).
fn render_reference() : Text
  var parts = raw_sections().map(fn(entry) entry.3 end)
  parts = parts.append(module_catalog_text())
  parts.join("\n---\n\n")
end

## Matches error codes or common diagnostic patterns and returns deterministic before/after fixes.
fn explain_error(query: Text) : (Bool, List(Text), Text)
  q = query.trim
  low = q.ascii_lowercase
  var codes = []
  var blocks = []

  if low.contains?("e0035") or low.contains?("doesn't match its file")
    codes = codes.append("E0035")
    blocks = blocks.append("""
      ### E0035 — Module name does not match its file path
      - **Fix:** Use `kebab-case` filenames matching `PascalCase` module names, or use a single-segment name for nested files (`tests/evals/assistant-eval.mo` -> `module AssistantEval`, not `module Evals.Assistant`).
      """)
  end
  if low.contains?("e0050") or low.contains?(".fold") or low.contains?("dot-call")
    codes = codes.append("E0050")
    blocks = blocks.append("""
      ### E0050 — No visible function has this dot-call name
      - **Fix:** Mo `List` provides `map`, `filter`, `reduce`, `any?`, `all?`, `find`, `sort_by` (no `.fold`). Use `var total = 0` + `for x in xs` loop, or check module `expose` lists.
      """)
  end
  if low.contains?("e0074") or low.contains?("expected option or bool") or low.contains?("not result")
    codes = codes.append("E0074")
    blocks = blocks.append("""
      ### E0074 — `or` unwraps `Option` / combines `Bool`, not `Result`
      - **Fix:** Replace `res or fallback` with `try res` (in `Result`-returning fns), `case res; Ok(v): ...; Error(_): ...; end`, or `assert res is Ok(val)` in tests.
      """)
  end
  if low.contains?("e0091") or low.contains?("capture") or low.contains?("capability")
    codes = codes.append("E0091")
    blocks = blocks.append("""
      ### E0091 — Closure captures a capability (`Files`, `Network`, `Clock`, `Sqlite`, `Env`)
      - **Fix:** Evaluate `now = clock.now` or `Ai.chat(..., net)` *before* entering `Modb.with_*_lock(..., fn(s) ... end)` or `List.map(fn(x) ... end)`, then pass pure values in.
      """)
  end
  if low.contains?("e0093") or low.contains?("unused")
    codes = codes.append("E0093")
    blocks = blocks.append("""
      ### E0093 — Imported module is unused
      - **Fix:** Remove the unused `use ...` line; Mo treats unused imports as compile errors.
      """)
  end
  if low.contains?("e0108") or low.contains?("e0109") or low.contains?("e0110") or
    low.contains?("status")
    codes = codes.append("E0108/E0109/E0110")
    blocks = blocks.append("""
      ### E0108 / E0109 / E0110 — `api` error/status coverage
      - **Fix:** Every error variant returned by handlers in `api ... end` must have a matching `status CaseName(_) = 400` clause inside that `api` block.
      """)
  end
  if low.contains?("e1110") or low.contains?("dependency folder") or low.contains?("landlock")
    codes = codes.append("E1110")
    blocks = blocks.append("""
      ### E1110 / Landlock — Dependency path missing or outside root
      - **Fix:** Verify sibling `../modb` / `../mobrowse` paths in `mo.toml`, or run `mo` / `arvo` from the parent directory containing `arvo/`, `modb/`, and `mobrowse/`.
      """)
  end
  if low.contains?("e1152") or low.contains?("lowering")
    codes = codes.append("E1152")
    blocks = blocks.append("""
      ### E1152 — Compiler lowering budget exceeded
      - **Fix:** Split large handlers/templates into sibling modules (`routes.mo`, `kb.mo`, `thread-stream.mo`) and run E2E checks out-of-process via `scripts/mobrowse-e2e.sh` on large `MoDB + Auth v2` apps.
      """)
  end
  if low.contains?("arvo.gen.ts") or low.contains?("contract") or low.contains?("route_contract") or
    low.contains?("ts2307")
    codes = codes.append("CONTRACTS")
    blocks = blocks.append("""
      ### Contracts / `arvo.gen.ts` / `route_contract`
      - **Fix:** Check `Inertia.route_contract[Input, Output, Error]` generic argument order (matching `A, B, C`), then run `arvo contracts` to regenerate `frontend/src/arvo.gen.ts`. Never edit `arvo.gen.ts` by hand.
      """)
  end
  if low.contains?("alias") or low.contains?("threads")
    codes = codes.append("ALIAS")
    blocks = blocks.append("""
      ### Module alias collision (e.g. `Arvo.Threads` vs `Arvo.Modb.Threads`)
      - **Fix:** Both bind local alias `Threads`. Isolate `use Arvo.Threads` into a small helper module (e.g. `thread-stream.mo`) instead of importing both in `routes.mo`.
      """)
  end

  if blocks.empty?
    fallback = """
      No specific rule matched '#{q}'.
      Try `arvo guide --section errors` for all repair patterns, `arvo guide` for the core Arvo playbook, or `mo guide --reference` for Mo language rules.
      """
    (false, [], fallback)
  else
    (true, codes, blocks.join("\n"))
  end
end

fn section_meta_to_json(m: SectionMeta) : Json
  Json.Object({
    "name": Json.String(m.name),
    "title": Json.String(m.title),
    "summary": Json.String(m.summary),
    "lines": Json.int(m.lines),
    "bytes": Json.int(m.bytes)
  })
end

## Executes `arvo guide` and prints text or JSON to `console`.
fn run_guide_cmd(args: GuideArgs, console: Console) : Int
  if args.help?
    console.print(guide_usage())
    return 0
  end

  if args.list?
    secs = list_sections()
    if args.json?
      payload = Json.Object({
        "sections": Json.Array(secs.map(section_meta_to_json))
      })
      console.print(payload.to_text)
    else
      console.print("Available `arvo guide` sections:")
      for s in secs
        console.print("  - #{s.name} (#{s.lines} lines, #{s.bytes} bytes): #{s.summary}")
      end
    end
    return 0
  end

  if args.error_query is Some(eq)
    (matched?, codes, explanation) = explain_error(eq)
    if args.json?
      payload = Json.Object({
        "query": Json.String(eq),
        "matched": Json.Boolean(matched?),
        "codes": Json.Array(codes.map(fn(c) Json.String(c) end)),
        "explanation": Json.String(explanation)
      })
      console.print(payload.to_text)
    else
      console.print(explanation)
    end
    return 0
  end

  if args.reference?
    txt = render_reference()
    if args.json?
      payload = Json.Object({
        "section": Json.String("reference"),
        "lines": Json.int(txt.lines.size),
        "bytes": Json.int(txt.byte_count),
        "content": Json.String(txt)
      })
      console.print(payload.to_text)
    else
      console.print(txt)
    end
    return 0
  end

  sec_name = args.section or "overview"
  case render_section(sec_name)
    Ok(txt):
      if args.json?
        payload = Json.Object({
          "section": Json.String(sec_name),
          "lines": Json.int(txt.lines.size),
          "bytes": Json.int(txt.byte_count),
          "content": Json.String(txt)
        })
        console.print(payload.to_text)
      else
        console.print(txt)
      end
      0
    Error(e):
      console.error("arvo guide: #{e}")
      1
  end
end

test "GuideCmd parses flags, enforces compact overview budget, slices topics, and explains errors"
  assert parse_guide_args([]) ==
    Ok(
      GuideArgs(
        section: None,
        reference?: false,
        list?: false,
        error_query: None,
        json?: false,
        help?: false
      )
    )
  assert parse_guide_args(["--help"]) is Ok(h) and h.help?
  assert parse_guide_args(["--section", "AI", "--json"]) ==
    Ok(
      GuideArgs(
        section: Some("ai"),
        reference?: false,
        list?: false,
        error_query: None,
        json?: true,
        help?: false
      )
    )
  assert parse_guide_args(["--error", "E0091"]) ==
    Ok(
      GuideArgs(
        section: None,
        reference?: false,
        list?: false,
        error_query: Some("E0091"),
        json?: false,
        help?: false
      )
    )
  assert parse_guide_args(["--section"]) is Error(_)
  assert parse_guide_args(["--section", "nope"]) is Error(_)
  assert parse_guide_args(["--section", "ai", "--reference"]) is Error(_)
  assert parse_guide_args(["--bogus"]) is Error(_)

  ov = render_overview()
  assert ov.contains?("# Build a finished Arvo application")
  assert ov.contains?("```mo\n") and ov.contains?("module GuideDemo")
  assert ov.byte_count <= 18000

  secs = list_sections()
  assert secs.size == 8
  for s in secs
    assert render_section(s.name) is Ok(sec_txt) and sec_txt.byte_count > 100
  end
  assert render_section("unknown") is Error(_)

  full_ref = render_reference()
  assert full_ref.contains?("Complete Arvo") and full_ref.contains?("Arvo.Modb.AgentRuns")

  (m91, c91, e91) = explain_error("error E0091: closure captures Files")
  assert m91 and c91.contains?("E0091") and e91.contains?("Modb.with_*_lock")
  (m35, c35, e35) = explain_error("E0035")
  assert m35 and c35.contains?("E0035") and e35.contains?("AssistantEval")
  (mno, cno, eno) = explain_error("some unknown hint")
  assert not mno and cno.empty? and eno.contains?("--section errors")

  con_txt = Console.fake()
  assert run_guide_cmd(
    GuideArgs(
      section: Some("web"),
      reference?: false,
      list?: false,
      error_query: None,
      json?: true,
      help?: false
    ),
    con_txt
  ) ==
    0
  assert con_txt.printed.size == 1 and
    (con_txt.printed.first or "").contains?("\"section\":\"web\"")

  con_list = Console.fake()
  assert run_guide_cmd(
    GuideArgs(
      section: None,
      reference?: false,
      list?: true,
      error_query: None,
      json?: true,
      help?: false
    ),
    con_list
  ) ==
    0
  assert con_list.printed.size == 1 and
    (con_list.printed.first or "").contains?("\"overview\"")
end
