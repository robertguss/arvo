## Pure-Mo durable checkpointed agent run state machine (`Arvo.AgentRun`).
## Serializes `Arvo.Ai.AgentState` checkpoints cleanly across worker restarts, enforces
## hard step and micro-USD budget ceilings, and requires explicit approver identity
## + complete tool result correlation before resuming `waiting_approval` runs.
module Arvo.AgentRun
expose PendingToolCall(..),
AgentCheckpoint(..),
AgentRunRecord(..),
terminal_status?,
new_run,
decode_agent_state,
check_step_allowed,
checkpoint_step,
resolve_tool_calls,
fail_run,
cancel_run
use Arvo.Ai
use Json

## Pending tool invocation awaiting execution or human approval in a checkpointed run.
struct PendingToolCall
  call_id: Text
  tool_name: Text
  arguments_json: Text
  world_id: Option(Text)
end

## Immutable checkpoint snapshot written at creation, each LLM step, tool resolution, or termination.
struct AgentCheckpoint
  step_index: Int
  kind: Text
  summary: Text
  state_json: Text
  usage: Ai.Usage
  created_at: Text
end

## Durable state record for one multi-step agent execution anchored on `run_id`.
struct AgentRunRecord
  run_id: Text
  thread_id: Text
  actor_id: Text
  goal: Text
  status: Text
  step_count: Int
  max_steps: Int
  max_micro_usd: Option(Int)
  state_json: Text
  pending_calls: List(PendingToolCall)
  total_usage: Ai.Usage
  last_error: Option(Text)
  checkpoint_seq: Int
  created_at: Text
  updated_at: Text
end

## Returns `true` when `status` is `"completed"`, `"failed"`, or `"cancelled"`.
fn terminal_status?(status: Text) : Bool
  status == "completed" or status == "failed" or status == "cancelled"
end

## Creates an initial `"running"` `AgentRunRecord` at checkpoint sequence `0`.
fn new_run(
  run_id: Text,
  thread_id: Text,
  actor_id: Text,
  goal: Text,
  initial_messages: List(Ai.Message),
  max_steps: Int,
  max_micro_usd: Option(Int),
  now_iso: Text
) : AgentRunRecord
  eff_steps = if max_steps < 1: 1 else: max_steps
  eff_budget = case max_micro_usd
    Some(limit): Some(if limit < 0: 0 else: limit)
    None: None
  end
  init_state = Ai.start_agent(initial_messages, eff_steps)
  AgentRunRecord(
    run_id: run_id.trim,
    thread_id: thread_id.trim,
    actor_id: actor_id.trim,
    goal: goal.trim,
    status: "running",
    step_count: 0,
    max_steps: eff_steps,
    max_micro_usd: eff_budget,
    state_json: init_state.to_json.to_text,
    pending_calls: [],
    total_usage: Ai.zero_usage(),
    last_error: None,
    checkpoint_seq: 0,
    created_at: now_iso,
    updated_at: now_iso
  )
end

## Decodes the persisted `Ai.AgentState` from `rec.state_json`.
fn decode_agent_state(rec: AgentRunRecord) : Result(Ai.AgentState, Text)
  Json.decode[Ai.AgentState](rec.state_json.bytes).map_error(fn(e) e.to_text end)
end

## Verifies whether `rec` may execute another model step under status, step, and budget guards.
fn check_step_allowed(rec: AgentRunRecord) : Result(Unit, Text)
  examples
    check_step_allowed(
      new_run("r1", "t1", "u1", "g", [], 3, Some(100), "2026-11-28T00:00:00Z")
    ) ==
      Ok(Unit)
    check_step_allowed(
      AgentRunRecord(
        run_id: "r_done",
        thread_id: "t1",
        actor_id: "u1",
        goal: "g",
        status: "completed",
        step_count: 1,
        max_steps: 3,
        max_micro_usd: Some(500),
        state_json: "{}",
        pending_calls: [],
        total_usage: Ai.zero_usage(),
        last_error: None,
        checkpoint_seq: 1,
        created_at: "2026-11-28T00:00:00Z",
        updated_at: "2026-11-28T00:00:00Z"
      )
    ) is
      Error(_)
    check_step_allowed(
      AgentRunRecord(
        run_id: "r_budget",
        thread_id: "t1",
        actor_id: "u1",
        goal: "g",
        status: "running",
        step_count: 1,
        max_steps: 3,
        max_micro_usd: Some(100),
        state_json: "{}",
        pending_calls: [],
        total_usage: Ai.Usage(
          input_tokens: 10,
          output_tokens: 10,
          cache_read_tokens: 0,
          estimated_micro_usd: 100
        ),
        last_error: None,
        checkpoint_seq: 1,
        created_at: "2026-11-28T00:00:00Z",
        updated_at: "2026-11-28T00:00:00Z"
      )
    ) is
      Error(_)
  end

  promise "terminal runs, pending approvals, and exhausted steps cannot advance"
    (terminal_status?(rec.status) or rec.status == "waiting_approval" or rec.step_count >= rec.max_steps) implies
      (result is Error(_))
  end

  if terminal_status?(rec.status)
    return Error("run #{rec.run_id} is already #{rec.status}")
  end
  if rec.status == "waiting_approval"
    return Error("run #{rec.run_id} is waiting for human approval")
  end
  if rec.step_count >= rec.max_steps
    return Error("run #{rec.run_id} reached max_steps (#{rec.max_steps})")
  end
  case rec.max_micro_usd
    Some(limit):
      eff = if limit < 0: 0 else: limit
      if rec.total_usage.estimated_micro_usd >= eff
        return Error(
          "run #{rec.run_id} exhausted budget (#{rec.total_usage.estimated_micro_usd}/#{eff})"
        )
      end
    None: Unit
  end
  Ok(Unit)
end

## Advances `rec` by one model step, validates budget ceiling, and produces the next `AgentCheckpoint`.
fn checkpoint_step(
  rec: AgentRunRecord,
  next_state: Ai.AgentState,
  pending: List(PendingToolCall),
  requires_approval?: Bool,
  now_iso: Text
) : Result((AgentRunRecord, AgentCheckpoint), Text)
  _allowed = try check_step_allowed(rec)
  case rec.max_micro_usd
    Some(limit):
      eff = if limit < 0: 0 else: limit
      if next_state.total_usage.estimated_micro_usd > eff
        return Error(
          "run #{rec.run_id} exceeded budget (#{next_state.total_usage.estimated_micro_usd} > #{eff})"
        )
      end
    None: Unit
  end
  if requires_approval? and pending.empty?
    return Error("requires_approval? requires at least one PendingToolCall")
  end

  next_step = rec.step_count + 1
  next_seq = rec.checkpoint_seq + 1
  next_status = if requires_approval?
    "waiting_approval"
  else if pending.empty?
    "completed"
  else
    "running"
  end
  kind = if requires_approval?
    "approval_wait"
  else if pending.empty?
    "completed"
  else
    "tool_calls"
  end
  encoded_state = next_state.to_json.to_text
  var updated = rec
  updated.status = next_status
  updated.step_count = next_step
  updated.state_json = encoded_state
  updated.pending_calls = pending
  updated.total_usage = next_state.total_usage
  updated.last_error = None
  updated.checkpoint_seq = next_seq
  updated.updated_at = now_iso

  ckpt = AgentCheckpoint(
    step_index: next_step,
    kind: kind,
    summary: "step #{next_step}: #{kind}",
    state_json: encoded_state,
    usage: next_state.total_usage,
    created_at: now_iso
  )
  Ok((updated, ckpt))
end

fn sample_waiting_run() : AgentRunRecord
  base = new_run("r_wait", "t1", "u1", "g", [Ai.user_msg("hi")], 3, None, "2026-11-28T00:00:00Z")
  var out = base
  out.status = "waiting_approval"
  out.pending_calls = [
    PendingToolCall(call_id: "tc_1", tool_name: "save", arguments_json: "{}", world_id: Some("w1"))
  ]
  out
end

## Applies executed `(call_id, output_text)` results into a paused or tool-waiting run and moves it back to `"running"`.
fn resolve_tool_calls(
  rec: AgentRunRecord,
  results: List((Text, Text)),
  approved_by: Option(Text),
  now_iso: Text
) : Result((AgentRunRecord, AgentCheckpoint), Text)
  examples
    resolve_tool_calls(sample_waiting_run(), [("tc_1", "ok")], None, "2026-11-28T00:01:00Z") is
      Error(_)
    resolve_tool_calls(
      sample_waiting_run(),
      [("other", "ok")],
      Some("admin@example.com"),
      "2026-11-28T00:01:00Z"
    ) is
      Error(_)
    resolve_tool_calls(
      sample_waiting_run(),
      [("tc_1", "ok")],
      Some("admin@example.com"),
      "2026-11-28T00:01:00Z"
    ) is
      Ok(_)
  end

  if terminal_status?(rec.status)
    return Error("cannot resolve tool calls for terminal run (#{rec.status})")
  end
  if rec.status == "waiting_approval"
    case approved_by
      Some(who) if not who.trim.empty?: Unit
      Some(_) | None:
        return Error("waiting_approval run #{rec.run_id} requires non-empty approved_by")
    end
  end
  for p in rec.pending_calls
    found? = results.any?(fn(pair) pair.0 == p.call_id end)
    if not found?
      return Error("missing tool result for pending call #{p.call_id}")
    end
  end

  st = try decode_agent_state(rec)
  next_st = Ai.apply_tool_results(st, results)
  encoded_state = next_st.to_json.to_text
  next_seq = rec.checkpoint_seq + 1
  summary = if rec.status == "waiting_approval"
    "approved and resolved #{results.size} tool call(s)"
  else
    "resolved #{results.size} tool call(s)"
  end

  var updated = rec
  updated.status = "running"
  updated.pending_calls = []
  updated.state_json = encoded_state
  updated.checkpoint_seq = next_seq
  updated.updated_at = now_iso

  ckpt = AgentCheckpoint(
    step_index: rec.step_count,
    kind: "tools_resolved",
    summary: summary,
    state_json: encoded_state,
    usage: rec.total_usage,
    created_at: now_iso
  )
  Ok((updated, ckpt))
end

## Marks a non-terminal run `"failed"` and records the failure checkpoint.
fn fail_run(
  rec: AgentRunRecord,
  reason: Text,
  now_iso: Text
) : Result((AgentRunRecord, AgentCheckpoint), Text)
  if terminal_status?(rec.status)
    return Error("run #{rec.run_id} is already #{rec.status}")
  end
  clean_reason = if reason.trim.empty?: "agent run failed" else: reason.trim
  next_seq = rec.checkpoint_seq + 1
  var updated = rec
  updated.status = "failed"
  updated.pending_calls = []
  updated.last_error = Some(clean_reason)
  updated.checkpoint_seq = next_seq
  updated.updated_at = now_iso
  ckpt = AgentCheckpoint(
    step_index: rec.step_count,
    kind: "failed",
    summary: clean_reason,
    state_json: rec.state_json,
    usage: rec.total_usage,
    created_at: now_iso
  )
  Ok((updated, ckpt))
end

## Marks a non-terminal run `"cancelled"` and records the cancellation checkpoint.
fn cancel_run(
  rec: AgentRunRecord,
  reason: Text,
  now_iso: Text
) : Result((AgentRunRecord, AgentCheckpoint), Text)
  if terminal_status?(rec.status)
    return Error("run #{rec.run_id} is already #{rec.status}")
  end
  clean_reason = if reason.trim.empty?: "cancelled by user" else: reason.trim
  next_seq = rec.checkpoint_seq + 1
  var updated = rec
  updated.status = "cancelled"
  updated.pending_calls = []
  updated.last_error = Some(clean_reason)
  updated.checkpoint_seq = next_seq
  updated.updated_at = now_iso
  ckpt = AgentCheckpoint(
    step_index: rec.step_count,
    kind: "cancelled",
    summary: clean_reason,
    state_json: rec.state_json,
    usage: rec.total_usage,
    created_at: now_iso
  )
  Ok((updated, ckpt))
end

test "AgentRun checkpoints steps, requires approval actor and full tool correlation, and enforces budgets"
  t0 = "2026-11-28T10:00:00Z"
  t1 = "2026-11-28T10:01:00Z"
  t2 = "2026-11-28T10:02:00Z"
  t3 = "2026-11-28T10:03:00Z"
  r0 = new_run(
    "run_1",
    "thr_1",
    "usr_ada",
    "Update deploy checklist",
    [Ai.user_msg("Draft checklist")],
    3,
    Some(100),
    t0
  )
  assert r0.status == "running" and r0.checkpoint_seq == 0 and r0.step_count == 0
  assert check_step_allowed(r0) == Ok(Unit)

  st0 = case decode_agent_state(r0)
    Ok(s): s
    Error(_): stop "decode init"
  end
  assert st0.messages.size == 1

  # Step 1: assistant asks for tool calls needing approval
  st1 = Ai.AgentState(
    messages: st0.messages.append(
      Ai.assistant_msg(
        "",
        [Ai.ToolCall(id: "tc_1", name: "save_note", arguments: Json.Object({}))]
      )
    ),
    steps_taken: 1,
    max_steps: 3,
    total_usage: Ai.Usage(
      input_tokens: 10,
      output_tokens: 5,
      cache_read_tokens: 0,
      estimated_micro_usd: 40
    )
  )
  p1 = [PendingToolCall(call_id: "tc_1", tool_name: "save_note", arguments_json: "{}", world_id: Some("w_1"))]
  (r1, c1) = case checkpoint_step(r0, st1, p1, true, t1)
    Ok(pair): pair
    Error(_): stop "ckpt 1"
  end
  assert r1.status == "waiting_approval" and r1.step_count == 1 and r1.checkpoint_seq == 1
  assert c1.kind == "approval_wait"

  # Cannot step again while waiting approval
  assert check_step_allowed(r1) is Error(_)

  # Cannot resolve waiting_approval without approver actor or missing tool call id
  assert resolve_tool_calls(r1, [("tc_1", "ok")], None, t2) is Error(_)
  assert resolve_tool_calls(r1, [("tc_1", "ok")], Some("   "), t2) is Error(_)
  assert resolve_tool_calls(r1, [("other_tc", "ok")], Some("admin@example.com"), t2) is Error(_)

  (r2, c2) = case resolve_tool_calls(r1, [("tc_1", "{\"saved\":true}")], Some("admin@example.com"), t2)
    Ok(pair): pair
    Error(_): stop "resolve"
  end
  assert r2.status == "running" and r2.pending_calls.empty? and r2.checkpoint_seq == 2
  assert c2.kind == "tools_resolved"

  # Over-budget step must fail
  st_over = Ai.AgentState(
    messages: st1.messages,
    steps_taken: 2,
    max_steps: 3,
    total_usage: Ai.Usage(
      input_tokens: 100,
      output_tokens: 50,
      cache_read_tokens: 0,
      estimated_micro_usd: 150
    )
  )
  assert checkpoint_step(r2, st_over, [], false, t3) is Error(_)

  # Exact budget hit blocks further steps once spent == max_micro_usd
  st_exact = Ai.AgentState(
    messages: st1.messages.append(Ai.assistant_msg("Done.", [])),
    steps_taken: 2,
    max_steps: 3,
    total_usage: Ai.Usage(
      input_tokens: 50,
      output_tokens: 20,
      cache_read_tokens: 0,
      estimated_micro_usd: 100
    )
  )
  var r_budget = r2
  r_budget.total_usage = st_exact.total_usage
  assert check_step_allowed(r_budget) is Error(_)

  # Final completion checkpoint
  (r3, c3) = case checkpoint_step(r2, st_exact, [], false, t3)
    Ok(pair): pair
    Error(_): stop "complete"
  end
  assert r3.status == "completed" and c3.kind == "completed" and terminal_status?(r3.status)

  # Terminal runs cannot checkpoint, resolve, fail, or cancel
  assert check_step_allowed(r3) is Error(_)
  assert checkpoint_step(r3, st_exact, [], false, t3) is Error(_)
  assert resolve_tool_calls(r3, [], Some("admin@example.com"), t3) is Error(_)
  assert fail_run(r3, "late failure", t3) is Error(_)
  assert cancel_run(r3, "late cancel", t3) is Error(_)

  # Non-terminal cancellation works once
  assert cancel_run(r0, "user stopped", t1) is Ok((r_canc, c_canc))
  assert r_canc.status == "cancelled" and c_canc.kind == "cancelled"
  assert cancel_run(r_canc, "again", t2) is Error(_)
end
