# Arvo AI Starter (`v0.7.2`)

Flagship single-binary AI SaaS starter combining:

- **`Arvo.Ai` + `Arvo.Live`**: Provider-agnostic LLM chat, embeddings, JSON-schema structured output, `messages` + RAG `citations` replies, and SSE streaming relays.
- **`Arvo.Modb.Rag`**: Hybrid BM25+FTS and HNSW vector retrieval with `Modb.Policy` scope governance.
- **`Arvo.Modb.Approvals`**: Human-in-the-loop approval diffs backed by isolated `Modb.World` speculative branches.
- **`Arvo.Modb.Threads` + `Arvo.Modb.AgentRuns`**: Durable grounded conversation threads with SSE `/api/threads/:thread_id/stream` + `Last-Event-ID` resume (`ThreadStream`), citation provenance, checkpointed multi-step agent runs, and `AgentRuns.step_once` worker execution (`/api/agent-runs/step`).
- **`Arvo.Seo` + SSR Prerendering**: Escaped OpenGraph/Twitter/JSON-LD head tags, `/sitemap.xml`, `/robots.txt`, and `Inertia.load_prerendered_body`.
- **`Arvo.Billing` + `Arvo.Modb.BillingStore` + `Arvo.Policy`**: Stripe Checkout/Portal sessions, constant-time HMAC webhook verification, idempotency, and metered quotas.
- **`Arvo.Metrics`**: Prometheus `/metrics` (`text/plain; version=0.0.4`) and OpenTelemetry OTLP/HTTP JSON export.
- **`Arvo.Testing.Eval`**: Deterministic offline AI eval gates (`arvo eval`) with `--arvo-eval-report` micro-USD/latency capture.

## Verification

```bash
mo check main.mo
mo test main.mo
arvo eval --app .
```
