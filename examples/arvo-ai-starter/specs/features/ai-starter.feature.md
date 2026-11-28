# Arvo AI Starter Feature Map

Public visitors view pre-rendered SEO Inertia v2 pages and XML sitemaps with zero Node runtime in production, while authenticated customers interact with policy-gated AI chat, governed hybrid RAG search, and speculative `Modb.World` approval workflows.

## Sub-features

- `ssr-prerender-seo`: renders escaped SEO metadata (`og:`, `twitter:`, JSON-LD), injects build-time Vite SSR bodies via `Inertia.load_prerendered_body`, and serves `/sitemap.xml` and `/robots.txt`.
- `billing-and-quotas`: verifies Stripe HMAC-SHA256 webhooks idempotently and enforces `Policy.require_entitlement` + `Policy.require_quota` before LLM inference.
- `governed-rag`: indexes documents into `Arvo.Modb.Rag` and filters hits through `Modb.Policy.SensitivityPolicy`.
- `speculative-world-approvals`: stages agent writes inside isolated `Modb.World` branches for human inspection and atomic `approve_and_land`.

## How to get to it (user POV)

- Open `/` or `/pricing` in a browser, query `/api/kb/search?q=...`, inspect `/api/approvals`, or scrape `/metrics` and `/metrics/otlp`.

## Scenarios

```gherkin
Feature: Arvo AI Starter
  Background:
    Given the single-binary Mo server is listening

  @smoke @browser
  Scenario: Visitor renders SEO SSR pages and crawls sitemap/metrics
    When I visit "/"
    Then the response status is 200
    And the page includes "Arvo AI Starter"
    When I visit "/pricing"
    Then the response status is 200
    When I visit "/sitemap.xml"
    Then the response status is 200
    When I visit "/metrics"
    Then the response status is 200
```

## Gotchas

- Request bodies and queries run zero-Node in production; `arvo build --prerender` writes static HTML body fragments during CI/build only.
- `POST /webhooks/stripe` validates HMAC-SHA256 signatures and ignores duplicate event IDs.
