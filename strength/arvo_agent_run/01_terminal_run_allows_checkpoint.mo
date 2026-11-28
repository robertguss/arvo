## WRONG VERSION (strength/arvo_agent_run/01_terminal_run_allows_checkpoint.mo): Allows check_step_allowed to succeed on terminal runs.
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

fn check_step_allowed(rec: AgentRunRecord) : Result(Unit, Text)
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
        return Error("run #{rec.run_id} exhausted budget")
      end
    None: Unit
  end
  Ok(Unit)
end
