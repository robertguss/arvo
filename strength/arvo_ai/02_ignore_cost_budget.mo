## WRONG VERSION (strength/arvo_ai/02_ignore_cost_budget.mo): Ignores max_micro_usd budget caps.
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

fn check_budget(spent: Int, limit_opt: Option(Int)) : Result(Unit, AiError)
  _ = spent
  _ = limit_opt
  Ok(Unit)
end
