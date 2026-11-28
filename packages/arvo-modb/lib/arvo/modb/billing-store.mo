## Durable MoDB-backed billing store (`_arvo_billing_subscriptions`, `_arvo_billing_events`,
## `_arvo_usage_meters`) with webhook idempotency and transactional quota consumption.
module Arvo.Modb.BillingStore
expose WebhookReceipt(..),
UsageMeter(..),
subscriptions_table,
events_table,
meters_table,
record_webhook_event_if_new_in_store,
record_webhook_event_if_new,
upsert_subscription_in_store,
upsert_subscription,
get_subscription,
get_usage,
consume_quota_in_store,
consume_quota
use Arvo.Billing
use Modb
use Modb.Errors
use Modb.Table

## Persisted Stripe webhook receipt used for replay-safe idempotency.
struct WebhookReceipt
  event_id: Text
  event_type: Text
  processed_at: Text
end

## Persisted metered usage counter entry.
struct UsageMeter
  meter_key: Text
  used: Int
  updated_at: Text
end

## `Modb.Table` storing normalized `BillingSubscription` documents keyed by `customer_id`.
fn subscriptions_table() : Table.Table(Text, Billing.BillingSubscription)
  Table.text_key[Billing.BillingSubscription]("_arvo_billing_subscriptions")
end

## `Modb.Table` storing processed Stripe webhook `event_id` receipts.
fn events_table() : Table.Table(Text, WebhookReceipt)
  Table.text_key[WebhookReceipt]("_arvo_billing_events")
end

## `Modb.Table` storing metered usage counters keyed by `"<subject_id>:<metric>"`.
fn meters_table() : Table.Table(Text, UsageMeter)
  Table.text_key[UsageMeter]("_arvo_usage_meters")
end

fn not_found_table?(err: Table.TableError) : Bool
  err is Table.Storage(Errors.Io(NotFound(path: _)))
end

## Records `event_id` atomically inside `store`; returns `(next_store, true)` when new, `(store, false)` on replay.
fn record_webhook_event_if_new_in_store(
  store: Modb.Store,
  now: Time,
  event_id: Text,
  event_type: Text
) : Result((Modb.Store, Bool), Table.TableError)
  tbl = events_table()
  eid = event_id.trim
  Table.transact(
    store,
    fn(e) e end,
    fn(tx)
      existing = try Table.tx_get(tx, tbl, eid)
      if existing is Some(_)
        Ok((tx, false))
      else
        tx1 = try Table.put(
          tx,
          tbl,
          eid,
          WebhookReceipt(event_id: eid, event_type: event_type.trim, processed_at: now.to_text)
        )
        Ok((tx1, true))
      end
    end
  )
end

## Records `event_id` under an exclusive lock on `db_path`.
fn record_webhook_event_if_new(
  files: Files,
  db_path: Text,
  clock: Clock,
  event_id: Text,
  event_type: Text
) : Result(Bool, Table.TableError)
  now = clock.now
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s)
      (_next, inserted?) = try record_webhook_event_if_new_in_store(s, now, event_id, event_type)
      Ok(inserted?)
    end
  )
end

## Upserts `sub` keyed by `sub.customer_id` inside `store`.
fn upsert_subscription_in_store(
  store: Modb.Store,
  sub: Billing.BillingSubscription
) : Result(Modb.Store, Table.TableError)
  tbl = subscriptions_table()
  Table.write_tx(store, fn(tx) Table.put(tx, tbl, sub.customer_id.trim, sub) end)
end

## Upserts `sub` under an exclusive lock on `db_path`.
fn upsert_subscription(
  files: Files,
  db_path: Text,
  sub: Billing.BillingSubscription
) : Result(Unit, Table.TableError)
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s)
      _next = try upsert_subscription_in_store(s, sub)
      Ok(Unit)
    end
  )
end

## Reads the stored `BillingSubscription` for `customer_id`, returning `None` when absent.
fn get_subscription(
  rf: ReadFiles,
  db_path: Text,
  customer_id: Text
) : Result(Option(Billing.BillingSubscription), Table.TableError)
  return Ok(None) if not rf.exists?(db_path)
  tbl = subscriptions_table()
  res = Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s) Table.get(s, tbl, customer_id.trim) end
  )
  case res
    Ok(v): Ok(v)
    Error(e): if not_found_table?(e): Ok(None) else: Error(e)
  end
end

## Reads current metered usage for `(subject_id, metric)` (`0` when unset).
fn get_usage(rf: ReadFiles, db_path: Text, subject_id: Text, metric: Text) : Result(
  Int,
  Table.TableError
)
  return Ok(0) if not rf.exists?(db_path)
  tbl = meters_table()
  mkey = "#{subject_id.trim}:#{metric.trim}"
  res = Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s) Table.get(s, tbl, mkey) end
  )
  case res
    Ok(Some(m)): Ok(m.used)
    Ok(None): Ok(0)
    Error(e): if not_found_table?(e): Ok(0) else: Error(e)
  end
end

## Atomically checks quota `(limit, requested)` and increments usage inside `store`.
fn consume_quota_in_store(
  store: Modb.Store,
  now: Time,
  subject_id: Text,
  metric: Text,
  limit: Int,
  requested: Int
) : Result((Modb.Store, (Bool, Int)), Table.TableError)
  tbl = meters_table()
  mkey = "#{subject_id.trim}:#{metric.trim}"
  Table.transact(
    store,
    fn(e) e end,
    fn(tx)
      existing = try Table.tx_get(tx, tbl, mkey)
      cur = case existing
        Some(m): m.used
        None: 0
      end
      if Billing.exceeds_quota?(limit, cur, requested)
        Ok((tx, (false, Billing.quota_remaining(limit, cur))))
      else
        next_used = cur + requested
        tx1 = try Table.put(
          tx,
          tbl,
          mkey,
          UsageMeter(meter_key: mkey, used: next_used, updated_at: now.to_text)
        )
        Ok((tx1, (true, Billing.quota_remaining(limit, next_used))))
      end
    end
  )
end

## Atomically checks quota `(limit, requested)` and increments `(subject_id, metric)` under lock.
fn consume_quota(
  files: Files,
  db_path: Text,
  clock: Clock,
  subject_id: Text,
  metric: Text,
  limit: Int,
  requested: Int
) : Result((Bool, Int), Table.TableError)
  now = clock.now
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s)
      (_next, outcome) = try consume_quota_in_store(
        s,
        now,
        subject_id,
        metric,
        limit,
        requested
      )
      Ok(outcome)
    end
  )
end

test "Arvo.Modb.BillingStore enforces webhook idempotency, subscriptions, and atomic quotas"
  files = Files.in_memory({})
  rf = files.read_only
  path = "billing.modb"
  t0 = Time.parse("2026-11-28T12:00:00Z") or stop "t0"
  clk = Clock.fixed(t0)

  assert get_subscription(rf, path, "cus_1") == Ok(None)
  assert get_usage(rf, path, "cus_1", "tokens") == Ok(0)

  assert record_webhook_event_if_new(files, path, clk, "evt_1", "customer.subscription.updated") ==
    Ok(true)
  assert record_webhook_event_if_new(files, path, clk, "evt_1", "customer.subscription.updated") ==
    Ok(false)

  sub = Billing.BillingSubscription(
    customer_id: "cus_1",
    subscription_id: "sub_1",
    plan_id: "pro",
    status: "active",
    current_period_end: 1800000000,
    features: ["ai.chat"],
    quotas: {"tokens": 50}
  )
  assert upsert_subscription(files, path, sub) == Ok(Unit)
  assert get_subscription(rf, path, "cus_1") == Ok(Some(sub))

  assert consume_quota(files, path, clk, "cus_1", "tokens", 50, 30) == Ok((true, 20))
  assert consume_quota(files, path, clk, "cus_1", "tokens", 50, 25) == Ok((false, 20))
  assert get_usage(rf, path, "cus_1", "tokens") == Ok(30)
end
