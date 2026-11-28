## WRONG VERSION (strength/arvo_agent_run/04_skip_missing_tool_result.mo): Drops pending_calls without checking every pending call_id is present in results.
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

fn resolve_tool_calls(
  rec: AgentRunRecord,
  results: List((Text, Text)),
  approved_by: Option(Text),
  now_iso: Text
) : Result((AgentRunRecord, AgentCheckpoint), Text)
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
  st = try decode_agent_state(rec)
  next_st = Ai.apply_tool_results(st, results)
  encoded_state = next_st.to_json.to_text
  next_seq = rec.checkpoint_seq + 1
  var updated = rec
  updated.status = "running"
  updated.pending_calls = []
  updated.state_json = encoded_state
  updated.checkpoint_seq = next_seq
  updated.updated_at = now_iso
  ckpt = AgentCheckpoint(
    step_index: rec.step_count,
    kind: "tools_resolved",
    summary: "resolved #{results.size} tool call(s)",
    state_json: encoded_state,
    usage: rec.total_usage,
    created_at: now_iso
  )
  Ok((updated, ckpt))
end
