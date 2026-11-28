## Deterministic AI evaluation suite validating structured JSON output, tool calls, cost & latency budgets.
module StarterEval
use Arvo.Ai
use Arvo.Testing.Eval

test "AI triage eval passes structured JSON, tool call, latency, and cost gates"
  obs = Eval.EvalObservation(
    output: "```json\n{\"intent\":\"refund\",\"priority\":\"high\",\"tool\":\"kb.search\"}\n```",
    tools_called: ["kb.search"],
    latency_ms: 420,
    micro_usd: 180
  )
  c1 = Eval.EvalCase(
    id: "eval-triage-1",
    name: "Refund intent outputs valid schema and cites kb.search tool",
    prompt: "User requests duplicate-charge refund",
    assertions: [
      Eval.JsonSchemaValid,
      Eval.ExactJsonText(path: "intent", expected: "refund"),
      Eval.ToolCalled(name: "kb.search"),
      Eval.MaxLatencyMs(limit: 2000),
      Eval.MaxMicroUsd(limit: 1000)
    ]
  )
  r1 = Eval.evaluate_case(c1, obs)
  summary = Eval.summarize_suite("arvo-ai-starter", "v0.4.0", [r1])
  assert summary.total == 1 and summary.passed == 1 and summary.failed == 0
  assert Ai.strip_json_fences(obs.output).contains?("refund")
end
