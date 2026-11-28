## Stripe billing webhook ingestion, subscription storage, and fail-closed Policy quota checks.
module BillingOps
expose process_stripe_webhook,
authorize_ai_request,
consume_ai_tokens
use Arvo.Billing
use Arvo.Modb.BillingStore
use Arvo.Policy

## Verifies Stripe HMAC-SHA256 webhook signature, enforces idempotency, and persists updated subscription.
fn process_stripe_webhook(
  files: Files,
  db_path: Text,
  clock: Clock,
  webhook_secret: Text,
  sig_header: Text,
  raw_body: Text
) : Result(Bool, Text)
  _v = try Billing.verify_stripe_signature(webhook_secret, sig_header, raw_body, clock.now, 300)
    .map_error(fn(e) Billing.to_text(e) end)
  evt = try Billing.parse_stripe_event(raw_body).map_error(fn(e) Billing.to_text(e) end)
  inserted? = try BillingStore.record_webhook_event_if_new(
    files,
    db_path,
    clock,
    evt.event_id,
    evt.event_type
  ).map_error(fn(e) "#{e}" end)
  return Ok(false) if not inserted?
  cid = evt.customer_id or "cus_default"
  sid = evt.subscription_id or "sub_default"
  plan = evt.plan_id or "pro"
  st = evt.status or "active"
  period_end = evt.current_period_end or 1800000000
  sub = Billing.BillingSubscription(
    customer_id: cid,
    subscription_id: sid,
    plan_id: plan,
    status: st,
    current_period_end: period_end,
    features: ["ai.chat", "rag.search"],
    quotas: {"tokens": 5000}
  )
  _up = try BillingStore.upsert_subscription(files, db_path, sub).map_error(fn(e) "#{e}" end)
  Ok(true)
end

## Checks subscription entitlement and metered token budget before invoking an LLM provider.
fn authorize_ai_request(
  rf: ReadFiles,
  db_path: Text,
  customer_id: Text,
  requested_tokens: Int
) : Result(Policy.Decision, Text)
  sub = case try BillingStore.get_subscription(rf, db_path, customer_id).map_error(fn(e) "#{e}" end)
    Some(s): s
    None: return Ok(Policy.Deny(reason: "subscription_required"))
  end
  used = try BillingStore.get_usage(rf, db_path, customer_id, "tokens").map_error(fn(e) "#{e}" end)
  limit = Billing.quota_limit(sub, "tokens") or 0
  Ok(
    Policy.all_of([
      Policy.require_entitlement(sub, "ai.chat"),
      Policy.require_quota("tokens", limit, used, requested_tokens)
    ])
  )
end

## Atomically consumes metered AI tokens against `customer_id`'s plan ceiling.
fn consume_ai_tokens(
  files: Files,
  db_path: Text,
  clock: Clock,
  customer_id: Text,
  limit: Int,
  tokens: Int
) : Result((Bool, Int), Text)
  BillingStore.consume_quota(files, db_path, clock, customer_id, "tokens", limit, tokens)
    .map_error(fn(e) "#{e}" end)
end
