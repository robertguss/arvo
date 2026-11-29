## Deterministic AI evaluation suite validating structured JSON output, tool calls, cost & latency budgets.
module StarterEval
use Arvo.Ai
use Arvo.Testing.Eval

fn build_report() : Eval.EvalReport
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
  Eval.summarize_suite("arvo-ai-starter", "v0.7.0", [r1])
end

## Supports `mo run evals/starter-eval.mo --arvo-eval-report` for real cost & latency capture in `arvo eval`.
fn main(args: Args, console: Console) : Int
  if args.list.contains?("--arvo-eval-report")
    console.print(Eval.report_to_json(build_report()).to_text)
    0
  else
    rep = build_report()
    console.print("starter-eval: #{rep.passed}/#{rep.total} passed (#{rep.total_micro_usd} uUSD)")
    if rep.failed == 0: 0 else: 1
  end
end

test "AI triage eval passes structured JSON, tool call, latency, and cost gates"
  obs = Eval.EvalObservation(
    output: "```json\n{\"intent\":\"refund\",\"priority\":\"high\",\"tool\":\"kb.search\"}\n```",
    tools_called: ["kb.search"],
    latency_ms: 420,
    micro_usd: 180
  )
  summary = build_report()
  assert summary.total == 1 and summary.passed == 1 and summary.failed == 0
  assert summary.total_micro_usd == 180 and summary.max_latency_ms == 420
  assert Ai.strip_json_fences(obs.output).contains?("refund")
end
