## Durable SQLite-backed billing store (`arvo_billing_subscriptions`, `arvo_billing_events`,
## `arvo_usage_meters`) with webhook idempotency and atomic transactional quota consumption.
module Arvo.Sqlite.BillingStore
expose BillingStoreError(..),
schema_sql,
init_schema,
record_webhook_event_if_new,
upsert_subscription,
get_subscription,
get_usage,
increment_usage,
consume_quota
use Arvo.Billing
use Json

## Errors raised by SQLite billing persistence or quota enforcement.
enum BillingStoreError
  Sql(SqliteError)
  Decode(Sqlite.SqliteDecodeError)
  InvalidJson(Text)
end

subs_ddl = "CREATE TABLE IF NOT EXISTS arvo_billing_subscriptions (customer_id TEXT PRIMARY KEY, subscription_id TEXT NOT NULL, plan_id TEXT NOT NULL, status TEXT NOT NULL, current_period_end INTEGER NOT NULL, features_json TEXT NOT NULL, quotas_json TEXT NOT NULL, updated_at TEXT NOT NULL) STRICT"
events_ddl = "CREATE TABLE IF NOT EXISTS arvo_billing_events (event_id TEXT PRIMARY KEY, event_type TEXT NOT NULL, processed_at TEXT NOT NULL) STRICT"
meters_ddl = "CREATE TABLE IF NOT EXISTS arvo_usage_meters (meter_key TEXT PRIMARY KEY, used INTEGER NOT NULL, updated_at TEXT NOT NULL) STRICT"

## Combined SQLite DDL for billing subscriptions, idempotent webhook log, and metered usage.
fn schema_sql() : Text
  "#{subs_ddl};\n#{events_ddl};\n#{meters_ddl};"
end

## Ensures all three billing tables exist on `db`.
fn init_schema(db: Sqlite.Database) : Result(Unit, SqliteError)
  try db.run(subs_ddl, [])
  try db.run(events_ddl, [])
  db.run(meters_ddl, [])
end

struct StoredSubRow
  customer_id: Text
  subscription_id: Text
  plan_id: Text
  status: Text
  current_period_end: Int
  features_json: Text
  quotas_json: Text
end

struct UsageRow
  used: Int
end

## Atomically records `event_id` if unseen; returns `Ok(true)` if newly inserted, `Ok(false)` on duplicate retry.
fn record_webhook_event_if_new(
  db: Sqlite.Database,
  clock: Clock,
  event_id: Text,
  event_type: Text
) : Result(Bool, SqliteError)
  exec = try db.execute(
    "INSERT OR IGNORE INTO arvo_billing_events (event_id, event_type, processed_at) VALUES (?, ?, ?)",
    [
      Sqlite.String(event_id.trim),
      Sqlite.String(event_type.trim),
      Sqlite.String(clock.now.to_text)
    ]
  )
  Ok(exec.changes > 0)
end

## Upserts a normalized `BillingSubscription` keyed by `customer_id`.
fn upsert_subscription(
  db: Sqlite.Database,
  clock: Clock,
  sub: Billing.BillingSubscription
) : Result(Unit, SqliteError)
  _exec = try db.execute(
    "INSERT INTO arvo_billing_subscriptions (customer_id, subscription_id, plan_id, status, current_period_end, features_json, quotas_json, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(customer_id) DO UPDATE SET subscription_id = excluded.subscription_id, plan_id = excluded.plan_id, status = excluded.status, current_period_end = excluded.current_period_end, features_json = excluded.features_json, quotas_json = excluded.quotas_json, updated_at = excluded.updated_at",
    [
      Sqlite.String(sub.customer_id.trim),
      Sqlite.String(sub.subscription_id.trim),
      Sqlite.String(sub.plan_id.trim),
      Sqlite.String(sub.status.trim),
      Sqlite.Integer(sub.current_period_end),
      Sqlite.String(Json.encode(sub.features)),
      Sqlite.String(Json.encode(sub.quotas)),
      Sqlite.String(clock.now.to_text)
    ]
  )
  Ok(Unit)
end

## Reads the stored `BillingSubscription` for `customer_id`, or `None` when absent.
fn get_subscription(
  db: Sqlite.Database,
  customer_id: Text
) : Result(Option(Billing.BillingSubscription), BillingStoreError)
  rows = try db.query(
    "SELECT customer_id, subscription_id, plan_id, status, current_period_end, features_json, quotas_json FROM arvo_billing_subscriptions WHERE customer_id = ?",
    [Sqlite.String(customer_id.trim)]
  ).map_error(fn(e) Sql(e) end)
  row_opt = try Sqlite.decode_optional[StoredSubRow](rows).map_error(fn(e) Decode(e) end)
  case row_opt
    None: Ok(None)
    Some(r):
      features = try Json.decode[List(Text)](r.features_json.bytes)
        .map_error(fn(e) InvalidJson("features_json: #{e.to_text}") end)
      quotas = try Json.decode[Map(Text, Int)](r.quotas_json.bytes)
        .map_error(fn(e) InvalidJson("quotas_json: #{e.to_text}") end)
      Ok(
        Some(
          Billing.BillingSubscription(
            customer_id: r.customer_id,
            subscription_id: r.subscription_id,
            plan_id: r.plan_id,
            status: r.status,
            current_period_end: r.current_period_end,
            features: features,
            quotas: quotas
          )
        )
      )
  end
end

## Returns current integer usage count for `(subject_id, metric)` (`0` when unset).
fn get_usage(db: Sqlite.Database, subject_id: Text, metric: Text) : Result(Int, BillingStoreError)
  mkey = "#{subject_id.trim}:#{metric.trim}"
  rows = try db.query(
    "SELECT used FROM arvo_usage_meters WHERE meter_key = ?",
    [Sqlite.String(mkey)]
  ).map_error(fn(e) Sql(e) end)
  row_opt = try Sqlite.decode_optional[UsageRow](rows).map_error(fn(e) Decode(e) end)
  Ok(
    case row_opt
      Some(r): r.used
      None: 0
    end
  )
end

fn run_inc_tx(tx_db: Sqlite.Database, ctx: (Text, Int, Text)) : Result(Int, BillingStoreError)
  mkey = ctx.0
  delta = if ctx.1 < 0: 0 else: ctx.1
  now_txt = ctx.2
  rows = try tx_db.query(
    "SELECT used FROM arvo_usage_meters WHERE meter_key = ?",
    [Sqlite.String(mkey)]
  ).map_error(fn(e) Sql(e) end)
  row_opt = try Sqlite.decode_optional[UsageRow](rows).map_error(fn(e) Decode(e) end)
  cur = case row_opt
    Some(r): r.used
    None: 0
  end
  next_used = cur + delta
  _up = try tx_db.execute(
    "INSERT INTO arvo_usage_meters (meter_key, used, updated_at) VALUES (?, ?, ?) ON CONFLICT(meter_key) DO UPDATE SET used = excluded.used, updated_at = excluded.updated_at",
    [Sqlite.String(mkey), Sqlite.Integer(next_used), Sqlite.String(now_txt)]
  ).map_error(fn(e) Sql(e) end)
  Ok(next_used)
end

## Atomically increments `(subject_id, metric)` by `max(0, delta)` and returns the new total.
fn increment_usage(
  db: Sqlite.Database,
  clock: Clock,
  subject_id: Text,
  metric: Text,
  delta: Int
) : Result(Int, BillingStoreError)
  mkey = "#{subject_id.trim}:#{metric.trim}"
  Sqlite.transaction(db, (mkey, delta, clock.now.to_text), run_inc_tx, fn(e) Sql(e) end)
end

fn run_consume_tx(tx_db: Sqlite.Database, ctx: (Text, Int, Int, Text)) : Result(
  (Bool, Int),
  BillingStoreError
)
  mkey = ctx.0
  limit = ctx.1
  requested = ctx.2
  now_txt = ctx.3
  rows = try tx_db.query(
    "SELECT used FROM arvo_usage_meters WHERE meter_key = ?",
    [Sqlite.String(mkey)]
  ).map_error(fn(e) Sql(e) end)
  row_opt = try Sqlite.decode_optional[UsageRow](rows).map_error(fn(e) Decode(e) end)
  cur = case row_opt
    Some(r): r.used
    None: 0
  end
  if Billing.exceeds_quota?(limit, cur, requested)
    Ok((false, Billing.quota_remaining(limit, cur)))
  else
    next_used = cur + requested
    _up = try tx_db.execute(
      "INSERT INTO arvo_usage_meters (meter_key, used, updated_at) VALUES (?, ?, ?) ON CONFLICT(meter_key) DO UPDATE SET used = excluded.used, updated_at = excluded.updated_at",
      [Sqlite.String(mkey), Sqlite.Integer(next_used), Sqlite.String(now_txt)]
    ).map_error(fn(e) Sql(e) end)
    Ok((true, Billing.quota_remaining(limit, next_used)))
  end
end

## Atomically checks quota `(limit, requested)` and increments `(subject_id, metric)`, returning `(allowed?, remaining)`.
fn consume_quota(
  db: Sqlite.Database,
  clock: Clock,
  subject_id: Text,
  metric: Text,
  limit: Int,
  requested: Int
) : Result((Bool, Int), BillingStoreError)
  mkey = "#{subject_id.trim}:#{metric.trim}"
  Sqlite.transaction(
    db,
    (mkey, limit, requested, clock.now.to_text),
    run_consume_tx,
    fn(e) Sql(e) end
  )
end

test "Sqlite.BillingStore tracks subscriptions, idempotent webhooks, and atomic quotas"
  sql = Sqlite.in_memory()
  assert sql.open("billing.sqlite") is Ok(db)
  assert init_schema(db) == Ok(Unit)
  assert schema_sql().contains?("arvo_billing_subscriptions")

  t0 = Time.parse("2026-11-28T12:00:00Z") or stop "t0"
  clk = Clock.fixed(t0)

  assert record_webhook_event_if_new(db, clk, "evt_1", "checkout.session.completed") == Ok(true)
  assert record_webhook_event_if_new(db, clk, "evt_1", "checkout.session.completed") == Ok(false)

  sub = Billing.BillingSubscription(
    customer_id: "cus_1",
    subscription_id: "sub_1",
    plan_id: "pro",
    status: "active",
    current_period_end: 1800000000,
    features: ["ai.chat", "rag.search"],
    quotas: {"tokens": 100}
  )
  assert upsert_subscription(db, clk, sub) == Ok(Unit)
  assert get_subscription(db, "cus_1") == Ok(Some(sub))
  assert get_subscription(db, "missing") == Ok(None)

  assert get_usage(db, "cus_1", "tokens") == Ok(0)
  assert increment_usage(db, clk, "cus_1", "tokens", 25) == Ok(25)
  assert consume_quota(db, clk, "cus_1", "tokens", 100, 60) == Ok((true, 15))
  assert consume_quota(db, clk, "cus_1", "tokens", 100, 20) == Ok((false, 15))
  assert get_usage(db, "cus_1", "tokens") == Ok(85)
end
