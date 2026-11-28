## WRONG VERSION (strength/arvo_agent_run/03_resolve_without_approval_actor.mo): Resumes waiting_approval run even without approved_by.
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
  ignored_actor = case approved_by
    Some(w): w
    None: ""
  end
  if terminal_status?(rec.status) or ignored_actor == "__never__"
    return Error("cannot resolve tool calls for terminal run (#{rec.status})")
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
