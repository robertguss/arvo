# Arvo Local & Open-Weight LLM Benchmark Harness

Reproducible, objective 4-task benchmark measuring how well **local laptop models (Qwen via Ollama / LM Studio / MLX-LM)**, **US-hosted Zero Data Retention (ZDR) open-weight models**, and small frontier baselines build compiling, verified Arvo apps using `mo guide` + `arvo guide`.

Requires **Python 3.9+** stdlib only (`0` third-party `pip` installs) and `mo` + `arvo` installed locally (e.g. `brew update && brew upgrade arvo`).

---

## The 4 Benchmark Tasks (Strict Automated Grading)

1. **`task1_web_crud` (`notes-app.mo`):** Typed `Inertia.page_contract` + `Inertia.route_contract[NoteInput, NoteOutput, AppError]`, `Arvo.Seo`, `Changeset` validation, HTTP `200`/`201`/`422`, and `WebTest`/`ApiTest` checks.
2. **`task2_billing_policy` (`billing-gate.mo`):** Signed Stripe webhook (`Arvo.Billing.verify_stripe_signature`), `Arvo.Policy` entitlement + quota guard (`403`/`200`), and Prometheus `/metrics`.
3. **`task3_ai_eval` (`support-eval.mo`):** Structured `Ai.generate_object[TriageReply]` with `Network.fake_scripted`, micro-USD budget guard, and `arvo eval --json` capturing `"ok?":true` + `"report_present?":true`.
4. **`task4_modb_rag_agent` (`agent-desk.mo`):** Governed `Arvo.Modb.Rag` clearance isolation (`public:docs` vs `secret:keys`) and `Arvo.Modb.AgentRuns` (`create_run` -> `step_once` -> `waiting_approval` -> `resume_with_tools` -> `completed`). Requires `MODB_PATH` / sibling `../modb` (skipped automatically if absent).

Each task evaluates under `mo check`, `mo fix`, `mo test --json`, and task-specific gates, feeding `arvo guide --error` fixes automatically during the bounded repair loop (`--max-repairs 3`). The runner automatically strips `<think>...</think>` reasoning traces, falls back to `reasoning_content` when `content` is empty, selects the final fenced `mo` block, and supports `--reasoning-effort` / `--no-think` / `--max-tokens` for comparing thinking vs. fast non-thinking runs.

---

## Running on macOS

### 1. Local Open-Weight Qwen Ladder on Ollama / MLX (`$0/mo`, 100% Private / Offline)

Organized by Mac Unified Memory tier:

| Mac Memory | Recommended Model | Architecture / Footprint | Command |
| --- | --- | --- | --- |
| **32–48 GB** (sweet spot) | `qwen3.8:27b-mlx` / `qwen3.8:27b` | 27B dense (3:1 Gated DeltaNet, ~18 GB weights) | `ollama pull qwen3.8:27b-mlx` |
| **32–36 GB** (fast MoE) | `qwen3.6:35b-a3b` | 35B MoE / **3B active** (~22 GB Q4_K_M; 73.4 SWE-bench Verified) | `ollama pull qwen3.6:35b-a3b` |
| **16–24 GB** (compact floor) | `qwen3.5:9b` · `qwen3.5:4b` | Compact Gated DeltaNet + vision + thinking | `ollama pull qwen3.5:9b` |
| **64–128 GB+** (large MoE) | `qwen3-coder-next` · `qwen3.8-flash-next` · `qwen3.5:122b` | ~80B/3B active (~44–48 GB 4-bit) · 125B/6B active | `ollama pull qwen3-coder-next` |

```sh
brew update && brew upgrade arvo

# Pull the 32 GB Mac head-to-head pair
ollama pull qwen3.8:27b-mlx
ollama pull qwen3.6:35b-a3b

# Compare Qwen3.8 dense (with low thinking effort) vs. Qwen3.6 sparse MoE
python3 bench/llm/run_bench.py \
  --provider openai \
  --base-url http://127.0.0.1:11434/v1 \
  --model qwen3.8:27b-mlx \
  --reasoning-effort low \
  --mode arvo-guide

python3 bench/llm/run_bench.py \
  --provider openai \
  --base-url http://127.0.0.1:11434/v1 \
  --model qwen3.6:35b-a3b \
  --reasoning-effort low \
  --mode arvo-guide

# 3-way ablation (`raw` vs `mo-guide` vs `arvo-guide`) on a compact 16 GB Mac with thinking disabled:
ollama pull qwen3.5:9b
python3 bench/llm/run_bench.py \
  --provider openai \
  --base-url http://127.0.0.1:11434/v1 \
  --model qwen3.5:9b \
  --no-think \
  --mode all
```

*(For LM Studio or `mlx_lm.server` e.g. `mlx-community/Qwen3-Coder-Next-4bit`, switch `--base-url` to `http://127.0.0.1:1234/v1` or `http://127.0.0.1:8080/v1`.)*

### 2. US-Hosted Open-Weight ZDR Providers

Works with any US-hosted ZDR OpenAI-compatible API (e.g. Qwen3.6/3.8 open weights or hosted `Qwen4-Max` endpoints on Fireworks / Together; verify your exact provider model slug before running):

```sh
export ZDR_API_KEY="..."
python3 bench/llm/run_bench.py \
  --provider openai \
  --base-url https://api.fireworks.ai/inference/v1 \
  --api-key-env ZDR_API_KEY \
  --model <provider-qwen3.8-or-qwen3.6-model-id> \
  --price-in 2.00 --price-out 6.00 \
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
