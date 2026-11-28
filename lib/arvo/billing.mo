## Pure-Mo Stripe billing primitives, webhook HMAC-SHA256 signature verification,
## plan entitlement guards, and overflow-safe metered usage quotas.
module Arvo.Billing
expose BillingError(..),
StripeConfig(..),
BillingSubscription(..),
StripeSession(..),
StripeWebhookEvent(..),
to_text,
default_stripe_api_url,
stripe_config,
unix_seconds,
active_subscription?,
has_entitlement?,
quota_limit,
quota_remaining,
exceeds_quota?,
parse_stripe_signature_header,
compute_stripe_signature,
verify_stripe_signature,
parse_stripe_event,
form_encode_pairs,
create_checkout_session,
create_portal_session
use Crypto
use Http
use Json

## Errors raised while verifying Stripe webhooks, plans, or billing API calls.
enum BillingError
  InvalidInput(reason: Text)
  InvalidSignature(reason: Text)
  WebhookExpired(reason: Text)
  HttpFailed(status: Option(Int), reason: Text)
end

## Configuration for Stripe Checkout, Customer Portal, and webhook signature verification.
struct StripeConfig
  secret_key: Text
  webhook_secret: Text
  api_base_url: Option(Text)
end

## Normalized subscription state persisted per customer across Stripe webhook deliveries.
struct BillingSubscription
  customer_id: Text
  subscription_id: Text
  plan_id: Text
  status: Text
  current_period_end: Int
  features: List(Text)
  quotas: Map(Text, Int)
end

## Stripe Checkout or Billing Portal redirect session returned by Stripe's REST API.
struct StripeSession
  id: Text
  url: Text
end

## Parsed Stripe webhook payload normalized for storage handlers.
struct StripeWebhookEvent
  event_id: Text
  event_type: Text
  customer_id: Option(Text)
  subscription_id: Option(Text)
  plan_id: Option(Text)
  status: Option(Text)
  current_period_end: Option(Int)
  data_json: Json
end

## Formats a `BillingError` as a readable diagnostic message without exposing secrets.
fn to_text(err: BillingError) : Text
  case err
    InvalidInput(reason: r): "invalid billing input: #{r}"
    InvalidSignature(reason: r): "invalid Stripe signature: #{r}"
    WebhookExpired(reason: r): "expired Stripe webhook: #{r}"
    HttpFailed(status: st, reason: r):
      case st
        Some(code): "Stripe HTTP #{code}: #{r}"
        None: "Stripe HTTP request failed: #{r}"
      end
  end
end

## Default Stripe REST API origin (`https://api.stripe.com`).
fn default_stripe_api_url() : Text
  "https://api.stripe.com"
end

## Builds a `StripeConfig` targeting Stripe's live origin (`api.stripe.com`).
fn stripe_config(secret_key: Text, webhook_secret: Text) : StripeConfig
  StripeConfig(secret_key: secret_key, webhook_secret: webhook_secret, api_base_url: None)
end

## Whole seconds elapsed since `1970-01-01T00:00:00Z`.
fn unix_seconds(t: Time) : Int
  epoch = Time.parse("1970-01-01T00:00:00Z") or stop "epoch"
  (t - epoch).in_milliseconds.floor_div(1000)
end

## Returns `true` only for `"active"` or `"trialing"` subscriptions (fail-closed otherwise).
fn active_subscription?(status: Text) : Bool
  examples
    active_subscription?("active")
    active_subscription?("trialing")
    not active_subscription?("past_due")
    not active_subscription?("canceled")
    not active_subscription?("")
  end

  norm = status.trim.ascii_lowercase
  norm == "active" or norm == "trialing"
end

## Returns `true` when `sub` is active/trialing and includes non-empty `feature`.
fn has_entitlement?(sub: BillingSubscription, feature: Text) : Bool
  examples
    has_entitlement?(
      BillingSubscription(
        customer_id: "cus_1",
        subscription_id: "sub_1",
        plan_id: "pro",
        status: "active",
        current_period_end: 1800000000,
        features: ["ai.chat", "rag.search"],
        quotas: {"tokens": 100000}
      ),
      "ai.chat"
    )
    not has_entitlement?(
      BillingSubscription(
        customer_id: "cus_1",
        subscription_id: "sub_1",
        plan_id: "pro",
        status: "canceled",
        current_period_end: 1800000000,
        features: ["ai.chat"],
        quotas: {}
      ),
      "ai.chat"
    )
    not has_entitlement?(
      BillingSubscription(
        customer_id: "cus_1",
        subscription_id: "sub_1",
        plan_id: "pro",
        status: "active",
        current_period_end: 1800000000,
        features: ["", "ai.chat"],
        quotas: {}
      ),
      ""
    )
  end

  promise "canceled or past_due subscriptions never have entitlements"
    not active_subscription?(sub.status) implies not result
  end

  clean = feature.trim
  return false if clean.empty? or not active_subscription?(sub.status)
  sub.features.any?(fn(f) f.trim == clean end)
end

## Looks up the integer quota ceiling for `metric` inside `sub.quotas`.
fn quota_limit(sub: BillingSubscription, metric: Text) : Option(Int)
  clean = metric.trim
  return None if clean.empty?
  sub.quotas.get(clean)
end

## Computes remaining metered quota clamped to `[0, max(0, limit)]`.
fn quota_remaining(limit: Int, used: Int) : Int
  examples
    quota_remaining(100, 40) == 60
    quota_remaining(100, 100) == 0
    quota_remaining(100, 140) == 0
    quota_remaining(-5, 0) == 0
  end

  promise "quota_remaining is never negative"
    result >= 0
  end

  return 0 if limit <= 0 or used >= limit
  safe_used = if used < 0: 0 else: used
  limit - safe_used
end

## Returns `true` if applying `requested` units against `(limit, used)` exceeds quota or uses invalid negative counts.
fn exceeds_quota?(limit: Int, used: Int, requested: Int) : Bool
  examples
    not exceeds_quota?(100, 99, 1)
    exceeds_quota?(100, 100, 1)
    exceeds_quota?(100, 95, 6)
    exceeds_quota?(0, 0, 1)
    exceeds_quota?(-1, 0, 0)
    exceeds_quota?(100, -1, 1)
    exceeds_quota?(100, 10, -1)
  end

  promise "invalid negative inputs or requests past remaining budget always exceed"
    (limit < 0 or used < 0 or requested < 0 or used > limit) implies result
  end

  return true if limit < 0 or used < 0 or requested < 0
  return true if used > limit
  requested > (limit - used)
end

fn url_unreserved?(b: Int) : Bool
  (b >= 65 and b <= 90) or
    (b >= 97 and b <= 122) or
    (b >= 48 and b <= 57) or
    b == 45 or
    b == 95 or
    b == 46 or
    b == 126
end

fn encode_component(raw: Text) : Text
  hex = "0123456789ABCDEF".chars
  var out = []
  for byte in raw.bytes.to_list
    n = byte.to_int
    if n < 32 or n == 127
      continue
    end
    if url_unreserved?(n)
      out = out.append(n.to_char or '_')
    else
      out = out.append('%')
      out = out.append(hex.get(n.floor_div(16)) or '0')
      out = out.append(hex.get(n % 16) or '0')
    end
  end
  Text.from_chars(out)
end

## Serializes `(key, value)` pairs into `application/x-www-form-urlencoded` body text.
fn form_encode_pairs(pairs: List((Text, Text))) : Text
  pairs.map(fn(p) "#{encode_component(p.0)}=#{encode_component(p.1)}" end).join("&")
end

## Parses a `Stripe-Signature` header (`t=<unix>,v1=<hex>,...`) into `(timestamp, v1_signatures)`.
fn parse_stripe_signature_header(header: Text) : Result((Int, List(Text)), BillingError)
  raw = header.trim
  if raw.empty?
    return Error(InvalidSignature(reason: "missing Stripe-Signature header"))
  end
  var ts_opt = None
  var sigs = []
  for part in raw.split(",")
    item = part.trim
    continue if item.empty?
    if item.starts_with?("t=")
      t_str = (item.drop_prefix("t=") or "").trim
      parsed = try t_str.to_int.or_fail(InvalidSignature(reason: "invalid timestamp in Stripe-Signature"))
      ts_opt = Some(parsed)
    else if item.starts_with?("v1=")
      s = (item.drop_prefix("v1=") or "").trim.ascii_lowercase
      if not s.empty?
        sigs = sigs.append(s)
      end
    end
  end
  ts = case ts_opt
    Some(v): v
    None: return Error(InvalidSignature(reason: "missing t= timestamp in Stripe-Signature"))
  end
  if sigs.empty?
    return Error(InvalidSignature(reason: "missing v1= signature in Stripe-Signature"))
  end
  Ok((ts, sigs))
end

## Computes Stripe's `v1` HMAC-SHA256 hex signature over `"<timestamp_secs>.<raw_body>"`.
fn compute_stripe_signature(
  webhook_secret: Text,
  timestamp_secs: Int,
  raw_body: Text
) : Result(Text, BillingError)
  sec = webhook_secret.trim
  if sec.empty?
    return Error(InvalidInput(reason: "webhook_secret must not be empty"))
  end
  payload = "#{timestamp_secs}.#{raw_body}"
  Ok(Crypto.hmac_sha256(sec.bytes, payload.bytes).to_hex)
end

## Verifies a Stripe webhook header against `webhook_secret`, `raw_body`, and replay window `tolerance_seconds`.
fn verify_stripe_signature(
  webhook_secret: Text,
  header: Text,
  raw_body: Text,
  now: Time,
  tolerance_seconds: Int
) : Result(Unit, BillingError)
  if tolerance_seconds <= 0
    return Error(WebhookExpired(reason: "tolerance_seconds must be positive"))
  end
  (ts, v1_sigs) = try parse_stripe_signature_header(header)
  skew = unix_seconds(now) - ts
  if skew > tolerance_seconds or skew < -tolerance_seconds
    return Error(WebhookExpired(reason: "timestamp outside replay tolerance window"))
  end
  expected = try compute_stripe_signature(webhook_secret, ts, raw_body)
  if v1_sigs.any?(fn(s) Crypto.constant_time_eq?(s.bytes, expected.bytes) end)
    Ok(Unit)
  else
    Error(InvalidSignature(reason: "no v1 signature matched expected HMAC-SHA256 digest"))
  end
end

fn first_non_empty(opts: List(Option(Text))) : Option(Text)
  for o in opts
    if o is Some(t) and not t.trim.empty?
      return Some(t.trim)
    end
  end
  None
end

## Decodes a raw Stripe webhook JSON payload into normalized subscription/customer fields.
fn parse_stripe_event(raw_body: Text) : Result(StripeWebhookEvent, BillingError)
  doc = try Json.parse(raw_body).map_error(fn(e) InvalidInput(reason: "invalid webhook JSON: #{e.to_text}") end)
  eid = (doc.text_at("id") or "").trim
  etype = (doc.text_at("type") or "").trim
  if eid.empty? or etype.empty?
    return Error(InvalidInput(reason: "Stripe event missing required 'id' or 'type'"))
  end
  obj = doc.path("data.object") or Json.Object({})
  obj_id = obj.text_at("id")
  obj_type = obj.text_at("object") or ""
  customer_id = if obj_type == "customer"
    first_non_empty([obj_id])
  else
    first_non_empty([obj.text_at("customer"), obj_id])
  end
  subscription_id = if obj_type == "subscription"
    first_non_empty([obj_id, obj.text_at("subscription")])
  else
    first_non_empty([obj.text_at("subscription")])
  end
  first_price_opt = case obj.path("items.data")
    Some(Json.Array(items)): items.first
    Some(_) | None: None
  end
  lookup_key = case first_price_opt
    Some(it): it.text_at("price.lookup_key")
    None: None
  end
  price_id = case first_price_opt
    Some(it): it.text_at("price.id")
    None: None
  end
  plan_id = first_non_empty([
    obj.text_at("metadata.plan_id"),
    obj.text_at("plan.id"),
    lookup_key,
    price_id
  ])
  status = first_non_empty([obj.text_at("status"), obj.text_at("payment_status")])
  period_end = obj.int_at("current_period_end")
  Ok(
    StripeWebhookEvent(
      event_id: eid,
      event_type: etype,
      customer_id: customer_id,
      subscription_id: subscription_id,
      plan_id: plan_id,
      status: status,
      current_period_end: period_end,
      data_json: obj
    )
  )
end

fn stripe_origin(cfg: StripeConfig) : Result(Text, BillingError)
  raw = case cfg.api_base_url
    Some(u): u.trim
    None: default_stripe_api_url()
  end
  clean = raw.drop_suffix("/") or raw
  if not clean.starts_with?("https://") and not clean.starts_with?("http://127.0.0.1") and not clean.starts_with?(
    "http://localhost"
  )
    return Error(InvalidInput(reason: "api_base_url must use https:// or loopback http://"))
  end
  if cfg.secret_key.trim.empty?
    return Error(InvalidInput(reason: "Stripe secret_key must not be empty"))
  end
  Ok(clean)
end

fn post_stripe_form(
  cfg: StripeConfig,
  path: Text,
  pairs: List((Text, Text)),
  net: Network
) : Result(StripeSession, BillingError)
  base = try stripe_origin(cfg)
  var req = Http.post("#{base}#{path}")
  req.headers = [
    ("Authorization", "Bearer #{cfg.secret_key.trim}"),
    ("Content-Type", "application/x-www-form-urlencoded")
  ]
  req.body = form_encode_pairs(pairs).bytes
  res = case Http.send(req, net)
    Ok(r): r
    Error(he): return Error(HttpFailed(status: None, reason: he.to_text))
  end
  if res.status < 200 or res.status >= 300
    msg = case Json.parse(res.text or "")
      Ok(j): j.text_at("error.message") or "HTTP #{res.status}"
      Error(_): "HTTP #{res.status}"
    end
    return Error(HttpFailed(status: Some(res.status), reason: msg))
  end
  doc = try Json.parse(res.text or "").map_error(fn(e) HttpFailed(status: Some(res.status), reason: e.to_text) end)
  sid = (doc.text_at("id") or "").trim
  surl = (doc.text_at("url") or "").trim
  if sid.empty? or surl.empty?
    return Error(HttpFailed(status: Some(res.status), reason: "Stripe response missing id or url"))
  end
  Ok(StripeSession(id: sid, url: surl))
end

## Creates a hosted Stripe Checkout Session (`subscription` mode) via Stripe's REST API.
fn create_checkout_session(
  cfg: StripeConfig,
  price_id: Text,
  customer_email: Option(Text),
  customer_id: Option(Text),
  success_url: Text,
  cancel_url: Text,
  metadata: Map(Text, Text),
  net: Network
) : Result(StripeSession, BillingError)
  if price_id.trim.empty? or success_url.trim.empty? or cancel_url.trim.empty?
    return Error(InvalidInput(reason: "price_id, success_url, and cancel_url must not be empty"))
  end
  var pairs = [
    ("mode", "subscription"),
    ("line_items[0][price]", price_id.trim),
    ("line_items[0][quantity]", "1"),
    ("success_url", success_url.trim),
    ("cancel_url", cancel_url.trim)
  ]
  if customer_id is Some(cid) and not cid.trim.empty?
    pairs = pairs.append(("customer", cid.trim))
  else if customer_email is Some(em) and not em.trim.empty?
    pairs = pairs.append(("customer_email", em.trim))
  end
  for (k, v) in metadata.entries.sort_by(fn(p) p.0 end)
    if not k.trim.empty?
      pairs = pairs.append(("metadata[#{k.trim}]", v))
    end
  end
  post_stripe_form(cfg, "/v1/checkout/sessions", pairs, net)
end

## Creates a hosted Stripe Customer Billing Portal session for self-serve subscription management.
fn create_portal_session(
  cfg: StripeConfig,
  customer_id: Text,
  return_url: Text,
  net: Network
) : Result(StripeSession, BillingError)
  if customer_id.trim.empty? or return_url.trim.empty?
    return Error(InvalidInput(reason: "customer_id and return_url must not be empty"))
  end
  pairs = [("customer", customer_id.trim), ("return_url", return_url.trim)]
  post_stripe_form(cfg, "/v1/billing_portal/sessions", pairs, net)
end

test "Arvo.Billing verifies Stripe webhooks, entitlements, quotas, and checkout/portal calls"
  t0 = Time.parse("2026-11-28T12:00:00Z") or stop "t0"
  ts0 = unix_seconds(t0)
  secret = "whsec_arvo_test_secret_123"
  body = """
    {"id":"evt_1","type":"customer.subscription.updated","data":{"object":{"id":"sub_1","object":"subscription","customer":"cus_1","status":"active","current_period_end":1800000000,"metadata":{"plan_id":"pro"}}}}
    """
  sig_hex = case compute_stripe_signature(secret, ts0, body)
    Ok(s): s
    Error(_): stop "sig"
  end
  hdr = "t=#{ts0},v1=deadbeef,v1=#{sig_hex}"
  assert verify_stripe_signature(secret, hdr, body, t0 + 30.seconds, 300) == Ok(Unit)
  assert verify_stripe_signature(secret, hdr, "{\"tampered\":1}", t0, 300) is
    Error(InvalidSignature(reason: _))
  assert verify_stripe_signature(secret, hdr, body, t0 + 10.minutes, 300) is
    Error(WebhookExpired(reason: _))
  assert verify_stripe_signature(secret, hdr, body, t0, 0) is Error(WebhookExpired(reason: _))

  assert parse_stripe_event(body) is Ok(evt)
  assert evt.event_id == "evt_1"
  assert evt.customer_id == Some("cus_1")
  assert evt.subscription_id == Some("sub_1")
  assert evt.plan_id == Some("pro")
  assert evt.status == Some("active")
  assert evt.current_period_end == Some(1800000000)

  items_body = """
    {"id":"evt_2","type":"customer.subscription.created","data":{"object":{"id":"sub_2","object":"subscription","customer":"cus_2","status":"trialing","items":{"data":[{"price":{"id":"price_123","lookup_key":"team_monthly"}}]}}}}
    """
  assert parse_stripe_event(items_body) is Ok(evt2)
  assert evt2.plan_id == Some("team_monthly") and evt2.status == Some("trialing")

  sub = BillingSubscription(
    customer_id: "cus_1",
    subscription_id: "sub_1",
    plan_id: "pro",
    status: "active",
    current_period_end: 1800000000,
    features: ["ai.chat", "rag.search"],
    quotas: {"tokens": 1000}
  )
  assert has_entitlement?(sub, "ai.chat")
  assert not has_entitlement?(sub, "enterprise.sso")
  assert quota_limit(sub, "tokens") == Some(1000)
  assert quota_remaining(1000, 250) == 750
  assert not exceeds_quota?(1000, 900, 100)
  assert exceeds_quota?(1000, 900, 101)

  cfg = StripeConfig(
    secret_key: "sk_test_123",
    webhook_secret: secret,
    api_base_url: Some("http://127.0.0.1:4242")
  )
  var expected_chk = Http.post("http://127.0.0.1:4242/v1/checkout/sessions")
  expected_chk.headers = [
    ("Authorization", "Bearer sk_test_123"),
    ("Content-Type", "application/x-www-form-urlencoded")
  ]
  expected_chk.body = form_encode_pairs([
    ("mode", "subscription"),
    ("line_items[0][price]", "price_pro"),
    ("line_items[0][quantity]", "1"),
    ("success_url", "https://app.example.com/billing/ok"),
    ("cancel_url", "https://app.example.com/billing"),
    ("customer_email", "ada@example.com"),
    ("metadata[org_id]", "org_1")
  ]).bytes

  var expected_portal = Http.post("http://127.0.0.1:4242/v1/billing_portal/sessions")
  expected_portal.headers = expected_chk.headers
  expected_portal.body = form_encode_pairs([
    ("customer", "cus_1"),
    ("return_url", "https://app.example.com/billing")
  ]).bytes

  net = Network.fake(
    Http.replies([
      (expected_chk, Http.reply(200, "{\"id\":\"cs_test_1\",\"url\":\"https://checkout.stripe.com/pay/cs_test_1\"}")),
      (expected_portal, Http.reply(200, "{\"id\":\"bps_1\",\"url\":\"https://billing.stripe.com/session/bps_1\"}"))
    ])
  )
  assert create_checkout_session(
    cfg,
    "price_pro",
    Some("ada@example.com"),
    None,
    "https://app.example.com/billing/ok",
    "https://app.example.com/billing",
    {"org_id": "org_1"},
    net
  ) ==
    Ok(StripeSession(id: "cs_test_1", url: "https://checkout.stripe.com/pay/cs_test_1"))
  assert create_portal_session(cfg, "cus_1", "https://app.example.com/billing", net) ==
    Ok(StripeSession(id: "bps_1", url: "https://billing.stripe.com/session/bps_1"))
end
