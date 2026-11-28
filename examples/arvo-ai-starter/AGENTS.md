# AGENTS.md — Arvo AI Starter Playbook

This starter demonstrates an **AI-first full-stack Arvo v0.3.0 application** with zero-Node production binaries and transactional MoDB governance.

## Architecture

- [`main.mo`](main.mo): Single-binary HTTP API routing SSR/Inertia HTML, XML sitemaps, Prometheus/OTLP metrics, Stripe webhooks, AI chat, RAG search, and speculative World approvals.
- [`kb.mo`](kb.mo): `Arvo.Modb.Rag` hybrid BM25 + vector RRF search (with `Modb.Policy` sensitivity filtering) and `Arvo.Modb.Approvals` over `Modb.World`.
- [`billing-ops.mo`](billing-ops.mo): Stripe webhook HMAC verification (`Arvo.Billing`), replay-safe webhook receipts (`Arvo.Modb.BillingStore`), and fail-closed `Arvo.Policy` entitlement/quota guards.
- [`routes.mo`](routes.mo): Pure-Mo Inertia v2 contracts (`PageContract` + `RouteContract`), `Arvo.Seo`, `Arvo.Metrics`, and `Arvo.Ai` chat/structured handlers.
- [`evals/starter-eval.mo`](evals/starter-eval.mo): Deterministic `Arvo.Testing.Eval` regressions.

## Commands for AI Coding Agents

- **Type-check & test:** `mo check main.mo && mo test main.mo`
- **Run AI eval suite:** `arvo eval`
- **Start MCP IDE/agent server:** `arvo mcp`
- **Run zero-Chromium verification:** `arvo verify --tier feature`
- **Build production bundle + prerender:** `arvo build --prerender`
- **Deploy with standby health verification:** `arvo deploy --blue-green`
