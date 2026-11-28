## MoDB-backed durable checkpointed agent runs (`_arvo_agent_runs` + `_arvo_agent_checkpoints`)
## with atomic `Arvo.Modb.Jobs` enqueue/resume integration so multi-step LLM runs survive worker
## restarts, budget caps, and `Modb.World` human approval pauses.
module Arvo.Modb.AgentRuns
expose CheckpointRow(..),
StepOutcome(..),
runs_table,
checkpoints_table,
create_run,
get_run,
list_checkpoints,
list_runs_by_status,
record_step,
resume_with_tools,
cancel_or_fail_run,
step_once
use Arvo.AgentRun
use Arvo.Ai
use Arvo.Id
use Arvo.Modb.Jobs
use Http
use Json
use Modb
use Modb.Errors
use Modb.Table

## Outcome of claiming and executing one queued `agent.step` job via `step_once`.
struct StepOutcome
  run: AgentRun.AgentRunRecord
  checkpoint: AgentRun.AgentCheckpoint
  reply: Option(Text)
  staged_calls: List(AgentRun.PendingToolCall)
  job_id: Text
end

## Stored checkpoint row in `_arvo_agent_checkpoints` ordered by `(run_id, seq)`.
struct CheckpointRow
  id: Text
  run_id: Text
  seq: Int
  checkpoint: AgentRun.AgentCheckpoint
end

fn runs_by_status() : Table.Index(Text, AgentRun.AgentRunRecord, Text)
  Table.text_index[Text, AgentRun.AgentRunRecord](
    "_arvo_agent_runs_by_status",
    fn(r) r.status end
  )
end

fn runs_by_thread() : Table.Index(Text, AgentRun.AgentRunRecord, Text)
  Table.text_index[Text, AgentRun.AgentRunRecord](
    "_arvo_agent_runs_by_thread",
    fn(r) r.thread_id end
  )
end

fn checkpoints_by_run() : Table.Index(Text, CheckpointRow, Text)
  Table.text_index[Text, CheckpointRow]("_arvo_agent_ckpts_by_run", fn(c) c.run_id end)
end

## Layer 2 `Modb.Table` storing `Arvo.AgentRun.AgentRunRecord` keyed by `run_id`.
fn runs_table() : Table.Table(Text, AgentRun.AgentRunRecord)
  Table.text_key[AgentRun.AgentRunRecord]("_arvo_agent_runs").with_index(runs_by_status()).with_index(
    runs_by_thread()
  )
end

## Layer 2 `Modb.Table` storing immutable `CheckpointRow` entries per run step.
fn checkpoints_table() : Table.Table(Text, CheckpointRow)
  Table.text_key[CheckpointRow]("_arvo_agent_checkpoints").with_index(checkpoints_by_run())
end

fn pad_seq(seq: Int) : Text
  raw = "#{seq}"
  if raw.byte_count < 6: "#{"0".repeat(6 - raw.byte_count)}#{raw}" else: raw
end

fn checkpoint_key(run_id: Text, seq: Int) : Text
  "#{run_id}:#{pad_seq(seq)}"
end

fn not_found_table?(err: Table.TableError) : Bool
  err is Table.Storage(Errors.Io(NotFound(path: _)))
end

fn step_job_name() : Text
  "agent.step"
end

## Atomically creates a new durable agent run, checkpoint `0`, and optional `agent.step` job.
fn create_run(
  files: Files,
  db_path: Text,
  rng: SecureRandom,
  clock: Clock,
  thread_id: Text,
  actor_id: Text,
  goal: Text,
  initial_messages: List(Ai.Message),
  max_steps: Int,
  max_micro_usd: Option(Int),
  enqueue_job?: Bool
) : Result(AgentRun.AgentRunRecord, Text)
  run_id = "run_#{Id.ulid(rng, clock)}"
  now_iso = Jobs.format_utc_iso(clock.now)
  rec = AgentRun.new_run(
    run_id,
    thread_id,
    actor_id,
    goal,
    initial_messages,
    max_steps,
    max_micro_usd,
    now_iso
  )
  init_ckpt = CheckpointRow(
    id: checkpoint_key(run_id, 0),
    run_id: run_id,
    seq: 0,
    checkpoint: AgentRun.AgentCheckpoint(
      step_index: 0,
      kind: "created",
      summary: rec.goal,
      state_json: rec.state_json,
      usage: rec.total_usage,
      created_at: now_iso
    )
  )
  maybe_job = if enqueue_job?
    Some(Jobs.prepare(rng, clock, step_job_name(), Json.Object({"run_id": Json.String(run_id)})))
  else
    None
  end
  rtbl = runs_table()
  ctbl = checkpoints_table()
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) me.to_text end,
    fn(s)
      (_next, saved) = try Table.transact(
        s,
        fn(e) e.to_text end,
        fn(tx)
          tx1 = try Table.put(tx, rtbl, rec.run_id, rec).map_error(fn(e) e.to_text end)
          tx2 = try Table.put(tx1, ctbl, init_ckpt.id, init_ckpt).map_error(fn(e) e.to_text end)
          tx3 = case maybe_job
            Some(job):
              (next_tx, _jid) = try Jobs.tx_put(tx2, job).map_error(fn(e) e.to_text end)
              next_tx
            None: tx2
          end
          Ok((tx3, rec))
        end
      )
      Ok(saved)
    end
  )
end

## Reads an `AgentRunRecord` by `run_id` using `ReadFiles` only.
fn get_run(rf: ReadFiles, db_path: Text, run_id: Text) : Result(
  Option(AgentRun.AgentRunRecord),
  Text
)
  return Ok(None) if not rf.exists?(db_path)
  rtbl = runs_table()
  res = Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s) Table.get(s, rtbl, run_id) end
  )
  case res
    Ok(v): Ok(v)
    Error(e): if not_found_table?(e): Ok(None) else: Error(e.to_text)
  end
end

## Lists all checkpoints for `run_id` sorted in ascending sequence order (`ReadFiles` only).
fn list_checkpoints(rf: ReadFiles, db_path: Text, run_id: Text) : Result(List(CheckpointRow), Text)
  return Ok([]) if not rf.exists?(db_path)
  ctbl = checkpoints_table()
  cidx = checkpoints_by_run()
  res = Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s)
      page = try Table.range_page(
        s,
        ctbl,
        cidx,
        Some(run_id),
        Some("#{run_id}\u{0}"),
        500,
        None
      )
      Ok(page.items.map(fn(p) p.1 end).sort_by(fn(r) r.seq end))
    end
  )
  case res
    Ok(v): Ok(v)
    Error(e): if not_found_table?(e): Ok([]) else: Error(e.to_text)
  end
end

## Lists up to `limit` runs matching `status` (`"running"`, `"waiting_approval"`, `"completed"`, `"failed"`, `"cancelled"`).
fn list_runs_by_status(rf: ReadFiles, db_path: Text, status: Text, limit: Int) : Result(
  List(AgentRun.AgentRunRecord),
  Text
)
  eff_limit = if limit <= 0: 25 else: limit
  return Ok([]) if not rf.exists?(db_path)
  rtbl = runs_table()
  sidx = runs_by_status()
  res = Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s)
      page = try Table.range_page(
        s,
        rtbl,
        sidx,
        Some(status),
        Some("#{status}\u{0}"),
        eff_limit,
        None
      )
      Ok(page.items.map(fn(p) p.1 end))
    end
  )
  case res
    Ok(v): Ok(v)
    Error(e): if not_found_table?(e): Ok([]) else: Error(e.to_text)
  end
end

## Atomically persists a stepped `AgentRunRecord` and appends its immutable `CheckpointRow`.
fn record_step(
  files: Files,
  db_path: Text,
  clock: Clock,
  run_id: Text,
  next_state: Ai.AgentState,
  pending: List(AgentRun.PendingToolCall),
  requires_approval?: Bool
) : Result((AgentRun.AgentRunRecord, AgentRun.AgentCheckpoint), Text)
  return Error("agent run db #{db_path} not found") if not files.read_only.exists?(db_path)
  now_iso = Jobs.format_utc_iso(clock.now)
  rtbl = runs_table()
  ctbl = checkpoints_table()
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) me.to_text end,
    fn(s)
      (_next, pair) = try Table.transact(
        s,
        fn(e) e.to_text end,
        fn(tx)
          current = case try Table.tx_get(tx, rtbl, run_id).map_error(fn(e) e.to_text end)
            Some(r): r
            None: return Error("agent run #{run_id} not found")
          end
          (updated, ckpt) = try AgentRun.checkpoint_step(
            current,
            next_state,
            pending,
            requires_approval?,
            now_iso
          )
          row = CheckpointRow(
            id: checkpoint_key(run_id, updated.checkpoint_seq),
            run_id: run_id,
            seq: updated.checkpoint_seq,
            checkpoint: ckpt
          )
          tx1 = try Table.put(tx, rtbl, run_id, updated).map_error(fn(e) e.to_text end)
          tx2 = try Table.put(tx1, ctbl, row.id, row).map_error(fn(e) e.to_text end)
          Ok((tx2, (updated, ckpt)))
        end
      )
      Ok(pair)
    end
  )
end

## Atomically records resolved tool call outputs, clears `waiting_approval`, and optionally enqueues `agent.step`.
fn resume_with_tools(
  files: Files,
  db_path: Text,
  rng: SecureRandom,
  clock: Clock,
  run_id: Text,
  results: List((Text, Text)),
  approved_by: Option(Text),
  enqueue_job?: Bool
) : Result((AgentRun.AgentRunRecord, AgentRun.AgentCheckpoint), Text)
  return Error("agent run db #{db_path} not found") if not files.read_only.exists?(db_path)
  now_iso = Jobs.format_utc_iso(clock.now)
  maybe_job = if enqueue_job?
    Some(Jobs.prepare(rng, clock, step_job_name(), Json.Object({"run_id": Json.String(run_id)})))
  else
    None
  end
  rtbl = runs_table()
  ctbl = checkpoints_table()
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) me.to_text end,
    fn(s)
      (_next, pair) = try Table.transact(
        s,
        fn(e) e.to_text end,
        fn(tx)
          current = case try Table.tx_get(tx, rtbl, run_id).map_error(fn(e) e.to_text end)
            Some(r): r
            None: return Error("agent run #{run_id} not found")
          end
          (updated, ckpt) = try AgentRun.resolve_tool_calls(current, results, approved_by, now_iso)
          row = CheckpointRow(
            id: checkpoint_key(run_id, updated.checkpoint_seq),
            run_id: run_id,
            seq: updated.checkpoint_seq,
            checkpoint: ckpt
          )
          tx1 = try Table.put(tx, rtbl, run_id, updated).map_error(fn(e) e.to_text end)
          tx2 = try Table.put(tx1, ctbl, row.id, row).map_error(fn(e) e.to_text end)
          tx3 = case maybe_job
            Some(job):
              (next_tx, _jid) = try Jobs.tx_put(tx2, job).map_error(fn(e) e.to_text end)
              next_tx
            None: tx2
          end
          Ok((tx3, (updated, ckpt)))
        end
      )
      Ok(pair)
    end
  )
end

## Atomically fails (`fail?: true`) or cancels (`fail?: false`) a non-terminal run and writes its final checkpoint.
fn cancel_or_fail_run(
  files: Files,
  db_path: Text,
  clock: Clock,
  run_id: Text,
  fail?: Bool,
  reason: Text
) : Result((AgentRun.AgentRunRecord, AgentRun.AgentCheckpoint), Text)
  return Error("agent run db #{db_path} not found") if not files.read_only.exists?(db_path)
  now_iso = Jobs.format_utc_iso(clock.now)
  rtbl = runs_table()
  ctbl = checkpoints_table()
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) me.to_text end,
    fn(s)
      (_next, pair) = try Table.transact(
        s,
        fn(e) e.to_text end,
        fn(tx)
          current = case try Table.tx_get(tx, rtbl, run_id).map_error(fn(e) e.to_text end)
            Some(r): r
            None: return Error("agent run #{run_id} not found")
          end
          (updated, ckpt) = if fail?
            try AgentRun.fail_run(current, reason, now_iso)
          else
            try AgentRun.cancel_run(current, reason, now_iso)
          end
          row = CheckpointRow(
            id: checkpoint_key(run_id, updated.checkpoint_seq),
            run_id: run_id,
            seq: updated.checkpoint_seq,
            checkpoint: ckpt
          )
          tx1 = try Table.put(tx, rtbl, run_id, updated).map_error(fn(e) e.to_text end)
          tx2 = try Table.put(tx1, ctbl, row.id, row).map_error(fn(e) e.to_text end)
          Ok((tx2, (updated, ckpt)))
        end
      )
      Ok(pair)
    end
  )
end

## Claims the next queued `agent.step` job, executes one LLM turn via `Ai.step_agent`
## outside any MoDB lock, persists its checkpoint, and marks human-approval pauses cleanly.
fn step_once(
  files: Files,
  db_path: Text,
  clock: Clock,
  ai_cfg: Ai.AiConfig,
  tools: List(Ai.ToolSpec),
  approval_required_tools: List(Text),
  net: Network
) : Result(Option(StepOutcome), Text)
  job = case try Jobs.claim_next(files, db_path, clock, [step_job_name()])
    .map_error(fn(e) e.to_text end)
    Some(j): j
    None: return Ok(None)
  end

  payload = case Json.parse(job.payload_json)
    Ok(p): p
    Error(e):
      _f = Jobs.fail_or_retry(files, db_path, clock, job.id, job.attempts, "invalid payload: #{e}")
      return Error("agent.step job missing valid payload: #{e}")
  end
  run_id = case payload.text_at("run_id")
    Some(rid) if not rid.trim.empty?: rid.trim
    Some(_) | None:
      _f = Jobs.fail_or_retry(files, db_path, clock, job.id, job.attempts, "missing run_id")
      return Error("agent.step job missing run_id")
  end

  run = case try get_run(files.read_only, db_path, run_id)
    Some(r): r
    None:
      _f = Jobs.fail_or_retry(files, db_path, clock, job.id, job.attempts, "agent run #{run_id} not found")
      return Error("agent run #{run_id} not found")
  end

  case AgentRun.check_step_allowed(run)
    Ok(_): Unit
    Error(reason):
      _f = Jobs.complete(files, db_path, clock, job.id, job.attempts)
      return Error(reason)
  end

  st = case AgentRun.decode_agent_state(run)
    Ok(s): s
    Error(err):
      _fr = cancel_or_fail_run(files, db_path, clock, run_id, true, err)
      _f = Jobs.complete(files, db_path, clock, job.id, job.attempts)
      return Error(err)
  end

  case Ai.step_agent(ai_cfg, st, tools, net)
    Error(ai_err):
      msg = Ai.to_text(ai_err)
      if ai_err is Ai.HttpFailed(status: _, message: _)
        _fr = Jobs.fail_or_retry(files, db_path, clock, job.id, job.attempts, msg)
      else
        _rf = cancel_or_fail_run(files, db_path, clock, run_id, true, msg)
        _jc = Jobs.complete(files, db_path, clock, job.id, job.attempts)
      end
      Error(msg)
    Ok(Ai.AgentDone(reply: reply_txt, state: next_st, usage: _)):
      (updated, ckpt) = case record_step(files, db_path, clock, run_id, next_st, [], false)
        Ok(p): p
        Error(err):
          _fr = Jobs.fail_or_retry(files, db_path, clock, job.id, job.attempts, err)
          return Error(err)
      end
      _jc = try Jobs.complete(files, db_path, clock, job.id, job.attempts)
        .map_error(fn(e) e.to_text end)
      Ok(
        Some(
          StepOutcome(
            run: updated,
            checkpoint: ckpt,
            reply: Some(reply_txt),
            staged_calls: [],
            job_id: job.id
          )
        )
      )
    Ok(Ai.AgentNeedsTools(calls: calls, state: next_st)):
      pending = calls.map(fn(tc)
        AgentRun.PendingToolCall(
          call_id: tc.id,
          tool_name: tc.name,
          arguments_json: tc.arguments.to_text,
          world_id: None
        )
      end)
      needs_approval? = calls.any?(fn(tc) approval_required_tools.contains?(tc.name) end)
      (updated, ckpt) = case record_step(
        files,
        db_path,
        clock,
        run_id,
        next_st,
        pending,
        needs_approval?
      )
        Ok(p): p
        Error(err):
          _fr = Jobs.fail_or_retry(files, db_path, clock, job.id, job.attempts, err)
          return Error(err)
      end
      _jc = try Jobs.complete(files, db_path, clock, job.id, job.attempts)
        .map_error(fn(e) e.to_text end)
      Ok(
        Some(
          StepOutcome(
            run: updated,
            checkpoint: ckpt,
            reply: None,
            staged_calls: pending,
            job_id: job.id
          )
        )
      )
  end
end

test "Arvo.Modb.AgentRuns persists checkpoints, pauses for approval, enqueues atomic Jobs, and resumes cleanly"
  files = Files.in_memory({})
  rf = files.read_only
  db = "agent_runs.modb"
  rng = SecureRandom.seeded(99)
  t0 = Time.parse("2026-11-28T11:00:00Z") or stop "t0"
  c0 = Clock.fixed(t0)

  assert get_run(rf, db, "missing") == Ok(None)
  assert list_checkpoints(rf, db, "missing") == Ok([])
  assert list_runs_by_status(rf, db, "running", 10) == Ok([])

  rec0 = case create_run(
    files,
    db,
    rng,
    c0,
    "thr_alpha",
    "usr_ada",
    "Publish approved note",
    [Ai.user_msg("Create note")],
    4,
    Some(500),
    true
  )
    Ok(r): r
    Error(_): stop "create_run failed"
  end
  assert rec0.status == "running" and rec0.checkpoint_seq == 0

  # Verify atomic agent.step job was enqueued in same DB
  c1 = Clock.fixed(t0 + 1.seconds)
  claimed = case Jobs.claim_next(files, db, c1, ["agent.step"])
    Ok(Some(j)): j
    Ok(None): stop "expected enqueued agent.step job"
    Error(_): stop "claim_next"
  end
  assert claimed.payload_json.contains?(rec0.run_id)

  st0 = case AgentRun.decode_agent_state(rec0)
    Ok(s): s
    Error(_): stop "decode"
  end
  st1 = Ai.AgentState(
    messages: st0.messages.append(
      Ai.assistant_msg("", [Ai.ToolCall(id: "tc_save", name: "save", arguments: Json.Object({}))])
    ),
    steps_taken: 1,
    max_steps: 4,
    total_usage: Ai.Usage(input_tokens: 15, output_tokens: 10, cache_read_tokens: 0, estimated_micro_usd: 25)
  )
  (rec1, _ck1) = case record_step(
    files,
    db,
    c1,
    rec0.run_id,
    st1,
    [AgentRun.PendingToolCall(call_id: "tc_save", tool_name: "save", arguments_json: "{}", world_id: Some("w_9"))],
    true
  )
    Ok(p): p
    Error(_): stop "record_step 1"
  end
  assert rec1.status == "waiting_approval" and rec1.checkpoint_seq == 1
  assert list_runs_by_status(rf, db, "waiting_approval", 10).map(
    fn(rs) rs.map(fn(r) r.run_id end) end
  ) ==
    Ok([rec0.run_id])

  # Resume with approver and atomically enqueue follow-up agent.step job
  c2 = Clock.fixed(t0 + 2.seconds)
  assert resume_with_tools(files, db, rng, c2, rec0.run_id, [("tc_save", "{\"ok\":true}")], None, true) is
    Error(_)
  (rec2, _ck2) = case resume_with_tools(
    files,
    db,
    rng,
    c2,
    rec0.run_id,
    [("tc_save", "{\"ok\":true}")],
    Some("admin@example.com"),
    true
  )
    Ok(p): p
    Error(_): stop "resume_with_tools"
  end
  assert rec2.status == "running" and rec2.checkpoint_seq == 2

  c3 = Clock.fixed(t0 + 3.seconds)
  st2 = Ai.AgentState(
    messages: case AgentRun.decode_agent_state(rec2)
      Ok(s): s.messages.append(Ai.assistant_msg("All done.", []))
      Error(_): stop "decode 2"
    end,
    steps_taken: 2,
    max_steps: 4,
    total_usage: Ai.Usage(input_tokens: 30, output_tokens: 20, cache_read_tokens: 0, estimated_micro_usd: 50)
  )
  (rec3, _ck3) = case record_step(files, db, c3, rec0.run_id, st2, [], false)
    Ok(p): p
    Error(_): stop "record_step 2"
  end
  assert rec3.status == "completed" and rec3.checkpoint_seq == 3

  loaded = case get_run(rf, db, rec0.run_id)
    Ok(Some(r)): r
    Ok(None) | Error(_): stop "expected saved run"
  end
  assert loaded.status == "completed" and loaded.total_usage.estimated_micro_usd == 50

  ckpts = case list_checkpoints(rf, db, rec0.run_id)
    Ok(cs): cs
    Error(_): stop "list_checkpoints"
  end
  assert ckpts.map(fn(c) c.seq end) == [0, 1, 2, 3]
  assert ckpts.map(fn(c) c.checkpoint.kind end) == ["created", "approval_wait", "tools_resolved", "completed"]
end

test "Arvo.Modb.AgentRuns.step_once drives Jobs -> Ai.step_agent -> waiting_approval -> resume -> completed"
  files = Files.in_memory({})
  db = "worker_runs.modb"
  rng = SecureRandom.seeded(101)
  t0 = Time.parse("2026-11-28T15:00:00Z") or stop "t0"
  c0 = Clock.fixed(t0)
  ai_cfg = Ai.default_config(Ai.OpenAi(api_key: "sk-worker-test", base_url: None), "gpt-5-mini")

  assert step_once(files, db, c0, ai_cfg, [], [], Network.fake({})) == Ok(None)

  r0 = case create_run(
    files,
    db,
    rng,
    c0,
    "thr_w",
    "usr_ada",
    "Publish checklist",
    [Ai.user_msg("Publish checklist")],
    4,
    None,
    true
  )
    Ok(r): r
    Error(_): stop "create worker run"
  end

  tool_body = "{\"id\":\"cmpl_t\",\"model\":\"gpt-5-mini\",\"choices\":[{\"message\":{\"content\":\"\",\"tool_calls\":[{\"id\":\"tc_pub\",\"type\":\"function\",\"function\":{\"name\":\"kb.publish_note\",\"arguments\":\"{\\\"slug\\\":\\\"deploy\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":6,\"total_tokens\":16}}"
  done_body = "{\"id\":\"cmpl_d\",\"model\":\"gpt-5-mini\",\"choices\":[{\"message\":{\"content\":\"Published deploy note cleanly.\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":18,\"completion_tokens\":8,\"total_tokens\":26}}"
  net = Network.fake_scripted([
    (
      "POST",
      "https://api.openai.com/v1/chat/completions",
      [
        Network.Respond(response: Http.Response(status: 200, headers: [], body: tool_body.bytes)),
        Network.Respond(response: Http.Response(status: 200, headers: [], body: done_body.bytes))
      ]
    )
  ]).allow_hosts(["api.openai.com"])

  tools = [
    Ai.ToolSpec(
      name: "kb.publish_note",
      description: "Publish a note",
      input_schema: Json.Object({"type": Json.String("object")})
    )
  ]
  step1 = case step_once(files, db, Clock.fixed(t0 + 1.seconds), ai_cfg, tools, ["kb.publish_note"], net)
    Ok(Some(out)): out
    Ok(None) | Error(_): stop "expected step 1 outcome"
  end
  assert step1.run.status == "waiting_approval" and step1.staged_calls.size == 1 and step1.reply == None

  assert resume_with_tools(
    files,
    db,
    rng,
    Clock.fixed(t0 + 2.seconds),
    r0.run_id,
    [("tc_pub", "{\"approved\":true}")],
    Some("admin@example.com"),
    true
  ) is
    Ok(_)

  step2 = case step_once(files, db, Clock.fixed(t0 + 3.seconds), ai_cfg, tools, ["kb.publish_note"], net)
    Ok(Some(out)): out
    Ok(None) | Error(_): stop "expected step 2 outcome"
  end
  assert step2.run.status == "completed" and step2.reply == Some("Published deploy note cleanly.")
  assert step_once(files, db, Clock.fixed(t0 + 4.seconds), ai_cfg, tools, [], net) == Ok(None)
end
