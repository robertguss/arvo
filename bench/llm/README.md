# Arvo Local & Open-Weight LLM Benchmark Harness

Reproducible, objective 4-task benchmark measuring how well **local laptop models (Qwen via Ollama / LM Studio / MLX-LM)**, **US-hosted Zero Data Retention (ZDR) open-weight models**, and small frontier baselines build compiling, verified Arvo apps using `mo guide` + `arvo guide`.

Requires **Python 3.9+** stdlib only (`0` third-party `pip` installs) and `mo` + `arvo` installed locally (e.g. `brew update && brew upgrade arvo`).

---

## The 4 Benchmark Tasks (Strict Automated Grading)

1. **`task1_web_crud` (`notes-app.mo`):** Typed `Inertia.page_contract` + `Inertia.route_contract[NoteInput, NoteOutput, AppError]`, `Arvo.Seo`, `Changeset` validation, HTTP `200`/`201`/`422`, and `WebTest`/`ApiTest` checks.
2. **`task2_billing_policy` (`billing-gate.mo`):** Signed Stripe webhook (`Arvo.Billing.verify_stripe_signature`), `Arvo.Policy` entitlement + quota guard (`403`/`200`), and Prometheus `/metrics`.
3. **`task3_ai_eval` (`support-eval.mo`):** Structured `Ai.generate_object[TriageReply]` with `Network.fake_scripted`, micro-USD budget guard, and `arvo eval --json` capturing `"ok?":true` + `"report_present?":true`.
4. **`task4_modb_rag_agent` (`agent-desk.mo`):** Governed `Arvo.Modb.Rag` clearance isolation (`public:docs` vs `secret:keys`) and `Arvo.Modb.AgentRuns` (`create_run` -> `step_once` -> `waiting_approval` -> `resume_with_tools` -> `completed`). Requires `MODB_PATH` / sibling `../modb` (skipped automatically if absent).

Each task evaluates under `mo check`, `mo fix`, `mo test --json`, and task-specific gates, feeding `arvo guide --error` fixes automatically during the bounded repair loop (`--max-repairs 3`).

---

## Running on macOS

### 1. Local Qwen on Ollama (`$0/mo`, 100% Private / Offline)

```sh
brew update && brew upgrade arvo

# Pull candidate Qwen models
ollama pull qwen2.5-coder:14b
ollama pull qwen3-coder:30b

# Run the arvo-guide benchmark
python3 bench/llm/run_bench.py \
  --provider openai \
  --base-url http://127.0.0.1:11434/v1 \
  --model qwen3-coder:30b \
  --mode arvo-guide

# Run the 3-way ablation (`raw` vs `mo-guide` vs `arvo-guide`)
python3 bench/llm/run_bench.py \
  --provider openai \
  --base-url http://127.0.0.1:11434/v1 \
  --model qwen2.5-coder:14b \
  --mode all
```

*(For LM Studio or `mlx_lm.server`, simply change `--base-url http://127.0.0.1:1234/v1` or `http://127.0.0.1:8080/v1`.)*

### 2. US-Hosted Open-Weight ZDR Providers

Works with any US-hosted ZDR OpenAI-compatible API:

```sh
export ZDR_API_KEY="..."
python3 bench/llm/run_bench.py \
  --provider openai \
  --base-url https://api.fireworks.ai/inference/v1 \
  --api-key-env ZDR_API_KEY \
  --model accounts/fireworks/models/qwen3-coder-480b-a35b-instruct \
  --price-in 0.45 --price-out 1.80 \
  --mode arvo-guide
```

### 3. Frontier Small Baseline (e.g. Claude Haiku)

```sh
export ANTHROPIC_API_KEY="..."
python3 bench/llm/run_bench.py \
  --provider anthropic \
  --model claude-haiku-4-5 \
  --price-in 1.00 --price-out 5.00 \
  --mode arvo-guide
```

### 4. Harness Self-Test (Offline, Zero LLM Calls)

```sh
python3 bench/llm/run_bench.py --provider mock-golden --arvo-root .
python3 bench/llm/run_bench.py --provider mock-heal --arvo-root .
```

Outputs are written to `bench/llm/results/<timestamp>-<model>/` (`report.md`, `results.json`, and generated `.mo` files) which is git-ignored.
