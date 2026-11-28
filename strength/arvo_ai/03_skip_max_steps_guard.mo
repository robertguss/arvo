## WRONG VERSION (strength/arvo_ai/03_skip_max_steps_guard.mo): Ignores max_steps ceiling in step_agent.
module Arvo.Ai
expose Provider(..),
ToolCall(..),
Message(..),
ModelPricing(..),
Usage(..),
AiConfig(..),
ToolSpec(..),
ChatResponse(..),
AiError(..),
AgentState(..),
AgentStep(..),
system_msg,
user_msg,
assistant_msg,
tool_result_msg,
zero_usage,
add_usage,
estimate_cost_micro_usd,
default_config,
with_pricing,
with_max_budget,
with_max_tokens,
with_temperature,
from_action_spec,
from_mcp_tool,
validate_endpoint_url,
provider_endpoint_url,
provider_headers,
to_text,
strip_json_fences,
chat,
generate_object,
start_agent,
step_agent,
apply_tool_results,
relay_chat_stream,
stream_collect_text,
embed_texts
use Api
use Arvo.Action
use Arvo.Live
use Arvo.Mcp
use Http
use Json

fn step_agent(cfg: AiConfig, state: AgentState, tools: List(ToolSpec), net: Network) : Result(
  AgentStep,
  AiError
)
  resp = try chat(cfg, state.messages, tools, net)
  next_usage = add_usage(state.total_usage, resp.usage)
  next_msgs = state.messages.append(assistant_msg(resp.text, resp.tool_calls))
  next_state = AgentState(
    messages: next_msgs,
    steps_taken: state.steps_taken + 1,
    max_steps: state.max_steps,
    total_usage: next_usage
  )
  if resp.tool_calls.empty?
    Ok(AgentDone(reply: resp.text, state: next_state, usage: next_usage))
  else
    Ok(AgentNeedsTools(calls: resp.tool_calls, state: next_state))
  end
end
