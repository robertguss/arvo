## WRONG VERSION (strength/arvo_agent_run/02_ignore_budget_ceiling.mo): Ignores max_micro_usd budget ceiling when stepping.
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
  if terminal_status?(rec.status)
    return Error("run #{rec.run_id} is already #{rec.status}")
  end
  if rec.status == "waiting_approval"
    return Error("run #{rec.run_id} is waiting for human approval")
  end
  if rec.step_count >= rec.max_steps
    return Error("run #{rec.run_id} reached max_steps (#{rec.max_steps})")
  end
  Ok(Unit)
end
