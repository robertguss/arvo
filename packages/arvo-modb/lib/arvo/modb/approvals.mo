## Speculative-world human-in-the-loop agent approval workflows over `Modb.World`.
## Agents stage mutations inside isolated `Modb.World` forks, humans inspect exact row-level
## diffs via `ReadFiles`, and explicitly `approve_and_land` (or `reject_approval`) cleanly.
module Arvo.Modb.Approvals
expose ApprovalDiff(..),
PendingApproval(..),
ApprovalMeta(..),
meta_table,
stage_agent_action,
list_pending_approvals,
approve_and_land,
reject_approval
use Json
use Modb
use Modb.Grants
use Modb.Ledger
use Modb.Table
use Modb.World

## Per-bucket row change count staged inside a speculative approval world.
struct ApprovalDiff
  bucket: Text
  added: Int
  removed: Int
  modified: Int
end

## UI/API projection of one staged agent action awaiting human sign-off.
struct PendingApproval
  world_id: Text
  action_name: Text
  principal: Text
  grant_id: Text
  reason: Text
  status: Text
  created_at: Text
  expires_at: Text
  diffs: List(ApprovalDiff)
end

## Metadata stored in `_arvo_approval_meta` for staged worlds.
struct ApprovalMeta
  world_id: Text
  action_name: Text
  reason: Text
  args_preview: Text
end

## Layer 2 table storing staged action names and argument summaries keyed by `world_id`.
fn meta_table() : Table.Table(Text, ApprovalMeta)
  Table.text_key[ApprovalMeta]("_arvo_approval_meta")
end

fn summarize_diffs(ds: List(World.BucketDiffSummary)) : List(ApprovalDiff)
  ds.map(fn(d)
    ApprovalDiff(bucket: d.bucket, added: d.added, removed: d.removed, modified: d.modified)
  end)
end

fn status_label(st: World.WorldStatus) : Text
  case st
    World.Open: "pending"
    World.Landed(commit_txid: txid): "approved (tx #{txid})"
    World.Rejected(reason: r): "rejected (#{r})"
    World.Dropped: "rejected"
  end
end

fn trim_preview(raw: Text) : Text
  if raw.chars.size > 240: "#{Text.from_chars(raw.chars.take(240))}..." else: raw
end

## Stages an AI/agent action inside an isolated speculative `Modb.World` without mutating main state,
## returning exact row-level diffs (`PendingApproval`) for human review.
fn stage_agent_action(
  files: Files,
  db_path: Text,
  sc: Ledger.Schema,
  cat: World.Catalog,
  world_id: Text,
  grant_id: Text,
  action_name: Text,
  args: Json,
  reason: Text,
  ttl_seconds: Int,
  now: Time
) : Result(PendingApproval, Text)
  safe_ttl = if ttl_seconds < 60: 60 else: ttl_seconds
  expires_at = now + safe_ttl.seconds
  wrec = try World.open_world_locked(files, db_path, sc, world_id, grant_id, now, expires_at)
    .map_error(fn(e) World.to_text(e) end)
  _call_res = try World.world_call_locked(
    files,
    db_path,
    sc,
    cat,
    world_id,
    action_name,
    args,
    reason,
    now
  ).map_error(fn(e) World.to_text(e) end)
  diffs = try World.world_diff_locked(files.read_only, db_path, sc, cat, world_id)
    .map_error(fn(e) World.to_text(e) end)

  meta_entry = ApprovalMeta(
    world_id: world_id,
    action_name: action_name,
    reason: reason,
    args_preview: trim_preview(args.to_text)
  )
  _saved = try Ledger.locked(
    files,
    db_path,
    sc,
    now,
    fn(le) Ledger.to_text(le) end,
    fn(db)
      wm = Ledger.WriteMeta(
        principal: wrec.principal,
        action: "approval.stage",
        reason: reason,
        at: now
      )
      _db1 = try Ledger.write(
        db,
        wm,
        "stage approval #{world_id}",
        Json.Object({"action": Json.String(action_name), "world_id": Json.String(world_id)}),
        fn(tx) Table.put(tx, meta_table(), world_id, meta_entry) end
      ).map_error(fn(le) Ledger.to_text(le) end)
      Ok(Unit)
    end
  )

  Ok(
    PendingApproval(
      world_id: world_id,
      action_name: action_name,
      principal: wrec.principal,
      grant_id: grant_id,
      reason: reason,
      status: "pending",
      created_at: wrec.created_at.to_text,
      expires_at: wrec.expires_at.to_text,
      diffs: summarize_diffs(diffs)
    )
  )
end

## Reads all open/pending speculative approval worlds and their live diffs via `ReadFiles` only.
fn list_pending_approvals(rf: ReadFiles, db_path: Text, sc: Ledger.Schema, cat: World.Catalog) : Result(
  List(PendingApproval),
  Text
)
  if not rf.exists?(db_path)
    return Ok([])
  end
  Ledger.read_locked(
    rf,
    db_path,
    sc,
    fn(le) Ledger.to_text(le) end,
    fn(db)
      s = Ledger.store(db)
      buckets = try Modb.buckets(s).map_error(fn(me) me.to_text end)
      return Ok([]) if not buckets.contains?(World.worlds_bucket)
      worlds = try World.list_worlds(s).map_error(fn(we) World.to_text(we) end)
      var out = []
      for w in worlds
        continue if not (w.status is World.Open)
        meta_opt = if buckets.contains?("_arvo_approval_meta")
          try Table.get(s, meta_table(), w.id).map_error(fn(te) te.to_text end)
        else
          None
        end
        diffs = case World.world_diff(db, cat, w.id)
          Ok(ds): summarize_diffs(ds)
          Error(_): []
        end
        aname = meta_opt.map(fn(m) m.action_name end) or "agent.action"
        areason = meta_opt.map(fn(m) m.reason end) or "pending review"
        out = out.append(
          PendingApproval(
            world_id: w.id,
            action_name: aname,
            principal: w.principal,
            grant_id: w.grant_id,
            reason: areason,
            status: status_label(w.status),
            created_at: w.created_at.to_text,
            expires_at: w.expires_at.to_text,
            diffs: diffs
          )
        )
      end
      Ok(out.reverse)
    end
  )
end

## Approves `world_id` and lands its staged changes atomically onto the live ledger.
fn approve_and_land(
  files: Files,
  db_path: Text,
  sc: Ledger.Schema,
  cat: World.Catalog,
  world_id: Text,
  reviewer: Text,
  now: Time
) : Result(World.LandResult, Text)
  clean_rev = if reviewer.trim.empty?: "operator" else: reviewer.trim
  World.land_world_locked(files, db_path, sc, cat, world_id, "approved by #{clean_rev}", now)
    .map_error(fn(e) World.to_text(e) end)
end

## Rejects and discards `world_id` without modifying any live domain state.
fn reject_approval(files: Files, db_path: Text, sc: Ledger.Schema, world_id: Text, now: Time) : Result(
  Unit,
  Text
)
  World.drop_world_locked(files, db_path, sc, world_id, now).map_error(fn(e) World.to_text(e) end)
end

struct LedgerRow
  amount: Int
end

test "Arvo.Modb.Approvals stages agent writes into Modb.World, inspects ReadFiles diffs, and approves or rejects cleanly"
  files = Files.in_memory({})
  rf = files.read_only
  path = "approvals.modb"
  t0 = Time.parse("2026-11-28T09:00:00Z") or stop "t0"
  t1 = Time.parse("2026-11-28T10:00:00Z") or stop "t1"
  balances = Table.text_key[LedgerRow]("balances")

  sc = Ledger.schema(1).with_require_reason(true).with_migration(
    Ledger.migration(
      1,
      "seed",
      fn(tx) Table.put(tx, balances, "acct_1", LedgerRow(amount: 1000)) end
    )
  )

  cat = World.catalog().with_action(
    "acct.debit",
    fn(tx, args)
      amt = args.int_at("amount") or 0
      cur = case Table.tx_get(tx, balances, "acct_1")
        Ok(Some(r)): r.amount
        Ok(None): 0
        Error(e): return Error(e.to_text)
      end
      next_tx = try Table.put(tx, balances, "acct_1", LedgerRow(amount: cur - amt)).map_error(
        fn(e) e.to_text end
      )
      Ok((next_tx, Json.Object({"new_amount": Json.int(cur - amt)})))
    end
  )

  assert Ledger.locked(
    files,
    path,
    sc,
    t0,
    fn(e) Ledger.to_text(e) end,
    fn(db)
      meta = Ledger.WriteMeta(principal: "admin:ada", action: "grant", reason: "init", at: t0)
      (_db1, _) = try Grants.issue_root(
        db,
        meta,
        Grants.GrantSpec(
          id: "g_ai",
          principal: "agent:assistant",
          allowed_actions: ["acct.debit"],
          max_calls: 10,
          expires_at: t1
        )
      ).map_error(fn(e) Grants.to_text(e) end)
      Ok(Unit)
    end
  ) ==
    Ok(Unit)

  # Stage world w1: live acct_1 stays 1000 while diff reports 1 modified row
  assert stage_agent_action(
    files,
    path,
    sc,
    cat,
    "w1",
    "g_ai",
    "acct.debit",
    Json.Object({"amount": Json.int(250)}),
    "pay vendor",
    600,
    t0
  ) is
    Ok(p1)
  assert p1.world_id == "w1" and p1.action_name == "acct.debit"
  assert p1.diffs.any?(fn(d) d.bucket == "balances" and d.modified == 1 end)

  assert Modb.with_shared_lock(
    rf,
    path,
    fn(me) me.to_text end,
    fn(s) Table.get(s, balances, "acct_1").map_error(fn(e) e.to_text end) end
  ) ==
    Ok(Some(LedgerRow(amount: 1000)))

  assert list_pending_approvals(rf, path, sc, cat) is Ok(pending) and pending.size == 1

  # Reject world w1 -> disappears and live acct_1 remains 1000
  assert reject_approval(files, path, sc, "w1", t0) == Ok(Unit)
  assert list_pending_approvals(rf, path, sc, cat) == Ok([])

  # Stage w2 then approve_and_land -> live acct_1 updates atomically to 800
  assert stage_agent_action(
    files,
    path,
    sc,
    cat,
    "w2",
    "g_ai",
    "acct.debit",
    Json.Object({"amount": Json.int(200)}),
    "approved payment",
    600,
    t0
  ) is
    Ok(_)
  assert approve_and_land(files, path, sc, cat, "w2", "ada@example.local", t0) is Ok(landed)
  assert landed.calls_replayed == 1
  assert Modb.with_shared_lock(
    rf,
    path,
    fn(me) me.to_text end,
    fn(s) Table.get(s, balances, "acct_1").map_error(fn(e) e.to_text end) end
  ) ==
    Ok(Some(LedgerRow(amount: 800)))
end
