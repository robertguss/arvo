#!/usr/bin/env python3
"""
Portable benchmark harness testing local open-weight models (Ollama, LM Studio, MLX-LM)
and US-hosted ZDR OpenAI/Anthropic endpoints on building verified Arvo applications.

Uses Python 3.9+ standard library only (zero third-party pip dependencies).
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Any, Callable


REPO_ROOT_GUESS = pathlib.Path(__file__).resolve().parents[2]


@dataclass(frozen=True)
class BenchTask:
    num: int
    slug: str
    title: str
    filename: str
    module_name: str
    sections: tuple[str, ...]
    needs_modb: bool
    prompt: str
    extra_check: Callable[[pathlib.Path, str, dict[str, Any]], tuple[bool, str]] | None
    golden_mo: str
    buggy_first_mo: str


def strip_thinking(text: str) -> str:
    cleaned = re.sub(r"<think>.*?</think>", "", text, flags=re.DOTALL | re.IGNORECASE)
    if re.search(r"</think>", cleaned, flags=re.IGNORECASE):
        cleaned = re.split(r"</think>", cleaned, flags=re.IGNORECASE)[-1]
    m_open = re.search(r"<think>", cleaned, flags=re.IGNORECASE)
    if m_open:
        prefix = cleaned[: m_open.start()]
        cleaned = prefix if prefix.strip() else ""
    return cleaned


def _extract_from_candidate(candidate: str) -> str | None:
    mo_blocks = re.findall(r"```(?:mo|MO)\s*\n(.*?)```", candidate, re.DOTALL)
    if mo_blocks:
        return mo_blocks[-1].strip() + "\n"
    blocks = re.findall(r"```[A-Za-z0-9_-]*\s*\n(.*?)```", candidate, re.DOTALL)
    if blocks:
        longest = max(blocks, key=len)
        return longest.strip() + "\n"
    stripped = candidate.strip()
    if stripped.startswith("##") or re.search(r"(?m)^module\s+", stripped):
        return stripped + "\n"
    return None


def extract_fenced_mo(text: str) -> str:
    cleaned = strip_thinking(text)
    if cleaned.strip():
        found = _extract_from_candidate(cleaned)
        if found is not None:
            return found
    found_raw = _extract_from_candidate(text)
    if found_raw is not None:
        return found_raw
    fallback = cleaned.strip() or text.strip()
    return fallback + ("\n" if fallback else "")


def extract_error_codes(output: str) -> list[str]:
    seen: list[str] = []
    for code in re.findall(r"\bE\d{4}\b", output):
        if code not in seen:
            seen.append(code)
    if "arvo.gen.ts" in output.lower() or "route_contract" in output:
        seen.append("CONTRACTS")
    if "alias" in output.lower() and "Threads" in output:
        seen.append("ALIAS")
    return seen


def run_cmd(
    cmd: list[str],
    cwd: pathlib.Path,
    timeout: int = 90,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    merged_env = os.environ.copy()
    if env:
        merged_env.update(env)
    return subprocess.run(
        cmd,
        cwd=str(cwd),
        text=True,
        capture_output=True,
        timeout=timeout,
        env=merged_env,
    )


def resolve_tool_paths(args: argparse.Namespace) -> tuple[pathlib.Path, pathlib.Path | None, str, str]:
    mo_bin = args.mo_bin or shutil.which("mo") or str(pathlib.Path.home() / ".local/bin/mo")
    arvo_bin = args.arvo_bin or shutil.which("arvo") or ""

    arvo_candidates: list[pathlib.Path] = []
    if args.arvo_root:
        arvo_candidates.append(pathlib.Path(args.arvo_root).expanduser().resolve())
    if os.environ.get("ARVO_ROOT"):
        arvo_candidates.append(pathlib.Path(os.environ["ARVO_ROOT"]).expanduser().resolve())
    if (REPO_ROOT_GUESS / "mo.toml").is_file() and (REPO_ROOT_GUESS / "lib/arvo").is_dir():
        arvo_candidates.append(REPO_ROOT_GUESS)
    arvo_candidates.append(pathlib.Path.home() / ".local/share/arvo")
    brew = shutil.which("brew")
    if brew:
        try:
            pref = subprocess.check_output([brew, "--prefix"], text=True, timeout=5).strip()
            arvo_candidates.append(pathlib.Path(pref) / "share/arvo")
        except Exception:
            pass

    arvo_root: pathlib.Path | None = None
    for cand in arvo_candidates:
        if (cand / "mo.toml").is_file() and (cand / "lib/arvo").is_dir():
            arvo_root = cand
            break
    if arvo_root is None:
        raise RuntimeError(
            "Could not locate Arvo source checkout/share dir. Pass --arvo-root PATH or set ARVO_ROOT."
        )

    if not arvo_bin:
        local_arvo = arvo_root / "bin/arvo"
        if local_arvo.is_file():
            arvo_bin = str(local_arvo)
        else:
            arvo_bin = str(pathlib.Path.home() / ".local/bin/arvo")

    modb_candidates: list[pathlib.Path] = []
    if args.modb_root:
        modb_candidates.append(pathlib.Path(args.modb_root).expanduser().resolve())
    if os.environ.get("MODB_PATH"):
        modb_candidates.append(pathlib.Path(os.environ["MODB_PATH"]).expanduser().resolve())
    modb_candidates.append(arvo_root.parent / "modb")
    modb_candidates.append(REPO_ROOT_GUESS.parent / "modb")
    modb_candidates.append(pathlib.Path.home() / "Projects/modb")
    modb_candidates.append(pathlib.Path.home() / ".local/share/modb")
    if brew:
        try:
            pref = subprocess.check_output([brew, "--prefix"], text=True, timeout=5).strip()
            modb_candidates.append(pathlib.Path(pref) / "share/modb")
        except Exception:
            pass

    modb_root: pathlib.Path | None = None
    for cand in modb_candidates:
        if cand.exists() and (cand / "mo.toml").is_file():
            modb_root = cand.resolve()
            break

    return arvo_root, modb_root, mo_bin, arvo_bin


def build_arvo_command(arvo_bin: str, arvo_root: pathlib.Path, sub_args: list[str]) -> list[str]:
    p = pathlib.Path(arvo_bin)
    if p.exists() and os.access(p, os.X_OK):
        return [str(p), *sub_args]
    return ["mo", "run", str(arvo_root / "cmd/arvo/main.mo"), *sub_args]


def check_task1_contracts(_task_dir: pathlib.Path, source: str, _env: dict[str, Any]) -> tuple[bool, str]:
    if "Inertia.page_contract" not in source or "Inertia.route_contract" not in source:
        return False, "Source missing Inertia.page_contract and/or Inertia.route_contract declarations."
    return True, "Contracts declarations present."


def check_task3_eval(task_dir: pathlib.Path, _source: str, ctx: dict[str, Any]) -> tuple[bool, str]:
    stage_root: pathlib.Path = ctx["stage_root"]
    arvo_bin: str = ctx["arvo_bin"]
    arvo_root: pathlib.Path = ctx["arvo_root"]
    mo_bin: str = ctx["mo_bin"]

    cmd = build_arvo_command(
        arvo_bin,
        arvo_root,
        ["eval", "--app", task_dir.name, "--suite", "support-eval.mo", "--json"],
    )
    if cmd[0] == "mo":
        cmd[0] = mo_bin
    proc = run_cmd(cmd, cwd=stage_root, timeout=90, env={"MO": mo_bin, "ARVO_ROOT": str(arvo_root)})
    if proc.returncode != 0:
        return False, f"`arvo eval` failed (exit {proc.returncode}):\n{proc.stdout}\n{proc.stderr}".strip()
    try:
        data = json.loads(proc.stdout.strip())
    except Exception as exc:
        return False, f"`arvo eval --json` output was not valid JSON ({exc}): {proc.stdout}"
    if not data.get("ok?") or not data.get("report_present?"):
        return False, f"`arvo eval` did not report ok?=true and report_present?=true: {proc.stdout.strip()}"
    rep = data.get("report") or {}
    if int(rep.get("total_micro_usd", 0)) <= 0 or int(rep.get("max_latency_ms", 0)) <= 0:
        return False, f"`arvo eval` report missing positive micro_usd/latency metrics: {rep}"
    return True, f"arvo eval passed (micro_usd={rep.get('total_micro_usd')}, latency_ms={rep.get('max_latency_ms')})"


GOLDEN_TASK1 = """\
## Notes web/API starter demonstrating Inertia, Seo, RouteContract, Changeset, and WebTest.
module NotesApp
expose HomeProps(..), SharedProps(..), NoteInput(..), NoteOutput(..), AppError(..), contracts, home, create_note
use Api
use Arvo.Changeset
use Arvo.Inertia
use Arvo.Seo
use Arvo.WebTest
use Json

struct SharedProps
  app_name: Text
end

struct HomeProps
  headline: Text
end

struct NoteInput
  title: Text
  body: Text
end

struct NoteOutput
  title: Text
  body: Text
end

enum AppError
  BadInput(reason: Text)
end

fn contracts() : Inertia.AppContractManifest
  pages = [Inertia.page_contract[HomeProps, SharedProps]("Home", ["/"], Inertia.Of, Inertia.Of)]
  routes = [
    Inertia.route_contract[NoteInput, NoteOutput, AppError](
      "notes.create",
      "POST",
      "/api/notes",
      Inertia.Of,
      Inertia.Of,
      Inertia.Of
    )
  ]
  Inertia.AppContractManifest(pages: pages, routes: routes)
end

fn home(req: Api.Request) : Result(Api.Response, AppError)
  seo = Seo.meta("Notes App").with_description("Zero-Node Arvo notes workspace.")
  cfg = Inertia.InertiaConfig(
    app_title: seo.title,
    version: "0.6.1",
    vite_dev_url: None,
    entry_js: "/assets/main.js",
    entry_css: ["/assets/main.css"],
    head_extra: Seo.render_head_tags(seo)
  )
  Ok(
    Inertia.render_page(
      req,
      cfg,
      "Home",
      HomeProps(headline: "Notes Workspace"),
      SharedProps(app_name: "notes-app")
    )
  )
end

fn create_note(req: Api.Request) : Result(Api.Response, AppError)
  raw = req.text or "{}"
  inp = try Json.decode[NoteInput](raw.bytes)
    .map_error(fn(e) BadInput(reason: "invalid json: #{e.to_text}") end)
  cs = Changeset.new(inp)
    .require_non_empty("title", inp.title)
    .require_non_empty("body", inp.body)
  if not cs.valid?
    return Error(BadInput(reason: "title and body are required"))
  end
  out = NoteOutput(title: inp.title.trim, body: inp.body.trim)
  Ok(Api.encoded_json_response(201, out.to_json))
end

api
  port 8080

  get "/" home
  post "/api/notes" create_note

  status BadInput(_) = 422
end

test "NotesApp serves SEO Inertia page and validates POST /api/notes"
  app = ApiTest.start(NotesApp)
  guest = WebTest.start()

  res_home = WebTest.get(guest, app, "/").1
  assert res_home.status == 200 and res_home.text.contains?("Zero-Node Arvo notes workspace.")

  res_ok = WebTest.post_json(guest, app, "/api/notes", NoteInput(title: "Spec", body: "Ship v1")).1
  assert res_ok.status == 201 and res_ok.text.contains?("Ship v1")

  res_bad = WebTest.post_json(guest, app, "/api/notes", NoteInput(title: "", body: "Missing title")).1
  assert res_bad.status == 422
end
"""

BUGGY_TASK1 = GOLDEN_TASK1.replace("use Api\n", "use Api\nuse Command\n")


GOLDEN_TASK2 = """\
## Billing webhook verification, Policy quota enforcement, and Prometheus metrics route.
module BillingGate
expose AppError(..), stripe_webhook, generate, metrics
use Api
use Arvo.Billing
use Arvo.Metrics
use Arvo.Policy
use Arvo.WebTest
use Json

enum AppError
  ServerFailed(reason: Text)
end

fn stripe_webhook(req: Api.Request, clock: Clock, env: Env) : Result(Api.Response, AppError)
  secret = env.get("STRIPE_WEBHOOK_SECRET") or "whsec_bench"
  sig_hdr = req.header("Stripe-Signature") or ""
  raw_body = req.text or ""
  if Billing.verify_stripe_signature(secret, sig_hdr, raw_body, clock.now, 300) is Error(err)
    return Ok(Api.encoded_json_response(401, Json.Object({"error": Json.String(Billing.to_text(err))})))
  end
  evt = case Billing.parse_stripe_event(raw_body)
    Ok(ev): ev
    Error(err): return Ok(Api.encoded_json_response(400, Json.Object({"error": Json.String(Billing.to_text(err))})))
  end
  Ok(
    Api.encoded_json_response(
      200,
      Json.Object({"received": Json.Boolean(true), "event_type": Json.String(evt.event_type)})
    )
  )
end

fn generate(req: Api.Request) : Result(Api.Response, AppError)
  raw = req.text or "{}"
  doc = case Json.parse(raw)
    Ok(d): d
    Error(_): return Ok(Api.encoded_json_response(400, Json.Object({"error": Json.String("invalid json")})))
  end
  active? = case doc.path("active")
    Some(Json.Boolean(b)): b
    Some(_) | None: false
  end
  used = doc.int_at("used") or 0
  requested = doc.int_at("requested") or 0
  sub = Billing.BillingSubscription(
    customer_id: "cus_bench",
    subscription_id: "sub_bench",
    plan_id: "pro",
    status: if active?: "active" else: "canceled",
    current_period_end: 1900000000,
    features: ["ai.chat"],
    quotas: {"tokens": 5000}
  )
  dec = Policy.all_of([
    Policy.require_entitlement(sub, "ai.chat"),
    Policy.require_quota("tokens", 5000, used, requested)
  ])
  if Policy.to_http_response(dec) is Some(res403)
    return Ok(res403)
  end
  Ok(Api.encoded_json_response(200, Json.Object({"ok": Json.Boolean(true), "remaining": Json.int(5000 - used - requested)})))
end

fn metrics(_req: Api.Request) : Result(Api.Response, AppError)
  reg = Metrics.new_registry("billing-gate", "0.6.1").record_http_request("GET", "/metrics", 200, 1.5)
  Ok(Metrics.prometheus_response(reg))
end

api
  port 8080

  post "/webhooks/stripe" stripe_webhook
  post "/api/generate" generate
  get "/metrics" metrics

  status ServerFailed(_) = 500
end

test "BillingGate verifies Stripe webhooks, enforces Policy quotas, and exports Prometheus metrics"
  t0 = Time.parse("2026-11-28T12:00:00Z") or stop "t0"
  secret = "whsec_bench_secret"
  app = ApiTest.start(BillingGate, Clock.fixed(t0), Env.of({"STRIPE_WEBHOOK_SECRET": secret}))

  guest = WebTest.start()
  wh_body = "{\\"id\\":\\"evt_1\\",\\"type\\":\\"invoice.paid\\",\\"data\\":{\\"object\\":{\\"customer\\":\\"cus_1\\"}}}"
  bad_wh = WebTest.send(
    guest,
    app,
    Api.post("/webhooks/stripe")
      .with_header("Stripe-Signature", "t=1,v1=0000")
      .with_bytes(wh_body.bytes, "application/json")
  ).1
  assert bad_wh.status == 401

  ts0 = Billing.unix_seconds(t0)
  sig = case Billing.compute_stripe_signature(secret, ts0, wh_body)
    Ok(s): s
    Error(_): stop "sig"
  end
  ok_wh = WebTest.send(
    guest,
    app,
    Api.post("/webhooks/stripe")
      .with_header("Stripe-Signature", "t=#{ts0},v1=#{sig}")
      .with_bytes(wh_body.bytes, "application/json")
  ).1
  assert ok_wh.status == 200 and ok_wh.text.contains?("invoice.paid")

  denied = WebTest.post_json(
    guest,
    app,
    "/api/generate",
    Json.Object({"active": Json.Boolean(false), "used": Json.int(0), "requested": Json.int(10)})
  ).1
  assert denied.status == 403

  allowed = WebTest.post_json(
    guest,
    app,
    "/api/generate",
    Json.Object({"active": Json.Boolean(true), "used": Json.int(100), "requested": Json.int(50)})
  ).1
  assert allowed.status == 200 and allowed.text.contains?("4850")

  prom = WebTest.get(guest, app, "/metrics").1
  assert prom.status == 200 and prom.text.contains?("arvo_http_requests_total")
end
"""

BUGGY_TASK2 = GOLDEN_TASK2.replace(
    "  wh_body =",
    "  _unused = [1, 2].fold(0, fn(a, x) a + x end)\n  wh_body =",
)


GOLDEN_TASK3 = """\
## Structured AI triage helper and deterministic `--arvo-eval-report` suite.
module SupportEval
expose TriageReply(..), classify_ticket, build_report, main
use Arvo.Ai
use Arvo.Testing.Eval
use Http

struct TriageReply
  intent: Text
  priority: Text
end

fn classify_ticket(api_key: Text, prompt: Text, net: Network) : Result((TriageReply, Ai.Usage), Ai.AiError)
  cfg = Ai.default_config(Ai.OpenAi(api_key: api_key, base_url: None), "gpt-5-mini")
    .with_max_tokens(256)
    .with_max_budget(5000)
  Ai.generate_object[TriageReply](
    cfg,
    [Ai.system_msg("Classify support intent and priority as JSON."), Ai.user_msg(prompt)],
    1,
    net
  )
end

fn build_report() : Eval.EvalReport
  c1 = Eval.EvalCase(
    id: "triage-refund-1",
    name: "Refund ticket returns valid JSON within latency and cost budgets",
    prompt: "Please refund my duplicate charge",
    assertions: [
      Eval.JsonSchemaValid,
      Eval.ExactJsonText(path: "intent", expected: "refund"),
      Eval.MaxLatencyMs(limit: 1000),
      Eval.MaxMicroUsd(limit: 1000)
    ]
  )
  obs = Eval.EvalObservation(
    output: "{\\"intent\\":\\"refund\\",\\"priority\\":\\"high\\"}",
    tools_called: [],
    latency_ms: 150,
    micro_usd: 90
  )
  res = Eval.evaluate_case(c1, obs)
  Eval.summarize_suite("support-eval", "v0.6.1", [res])
end

fn main(args: Args, console: Console) : Int
  if args.list.contains?("--arvo-eval-report")
    console.print(Eval.report_to_json(build_report()).to_text)
    0
  else
    rep = build_report()
    console.print("support-eval: #{rep.passed}/#{rep.total} passed (#{rep.total_micro_usd} uUSD)")
    if rep.failed == 0: 0 else: 1
  end
end

test "SupportEval classifies structured AI reply and passes deterministic eval budgets"
  net = Network.fake_scripted([
    (
      "POST",
      "https://api.openai.com/v1/chat/completions",
      [
        Network.Respond(
          response: Http.Response(
            status: 200,
            headers: [],
            body: "{\\"id\\":\\"c1\\",\\"model\\":\\"gpt-5-mini\\",\\"choices\\":[{\\"message\\":{\\"content\\":\\"{\\\\\\"intent\\\\\\":\\\\\\"refund\\\\\\",\\\\\\"priority\\\\\\":\\\\\\"high\\\\\\"}\\"},\\"finish_reason\\":\\"stop\\"}],\\"usage\\":{\\"prompt_tokens\\":12,\\"completion_tokens\\":8,\\"total_tokens\\":20}}".bytes
          )
        )
      ]
    )
  ]).allow_hosts(["api.openai.com"])

  assert classify_ticket("sk-test", "Refund duplicate bill", net) is Ok((reply, _usage))
  assert reply.intent == "refund" and reply.priority == "high"

  rep = build_report()
  assert rep.passed == 1 and rep.failed == 0 and rep.total_micro_usd == 90 and rep.max_latency_ms == 150
end
"""

BUGGY_TASK3 = GOLDEN_TASK3.replace("module SupportEval", "module Wrong.SupportName")


GOLDEN_TASK4 = """\
## Governed MoDB RAG policy isolation and checkpointed AgentRuns worker (`waiting_approval` -> `completed`).
module AgentDesk
use Arvo.Ai
use Arvo.Modb.AgentRuns
use Arvo.Modb.Rag
use Http
use Json
use Modb
use Modb.Policy
use Modb.Vec

test "AgentDesk enforces MoDB RAG clearance policies and steps AgentRuns across approval pauses"
  files = Files.in_memory({})
  rf = files.read_only
  rng = SecureRandom.seeded(42)
  t0 = Time.parse("2026-11-28T16:00:00Z") or stop "t0"
  c0 = Clock.fixed(t0)

  rag_cfg = Rag.RagConfig(
    fts_index_name: "desk_fts",
    vec_prefix: "desk_vec",
    dims: 4,
    chunk_size: 200,
    chunk_overlap: 20,
    chunks_table_name: "_desk_chunks"
  )
  kb_db = "desk_kb.modb"
  assert Modb.with_exclusive_lock(files, kb_db, fn(e) e.to_text end, fn(s)
    tx0 = Modb.begin_write(s)
    (tx1, _c1) = try Rag.tx_index_document(
      tx0,
      rag_cfg,
      "doc_pub",
      "public:docs",
      "Public Reset Guide",
      "/docs/reset",
      "Customers can reset their password from Settings.",
      [0.9, 0.1, 0.0, 0.0],
      Json.Null
    )
    (tx2, _c2) = try Rag.tx_index_document(
      tx1,
      rag_cfg,
      "doc_sec",
      "secret:keys",
      "Internal Admin Runbook",
      "/internal/keys",
      "Root key rotation secret instructions password reset.",
      [0.9, 0.1, 0.0, 0.0],
      Json.Null
    )
    _s2 = try Modb.commit(tx2).map_error(fn(ce) ce.to_text end)
    Ok(Unit)
  end) is
    Ok(_)

  pol = Policy.policy()
    .with_default_clearance(Policy.Public)
    .with_scope_sensitivity("public:docs", Policy.Public)
    .with_scope_sensitivity("secret:keys", Policy.Secret)

  hits = case Rag.retrieve_hybrid_governed(
    rf,
    kb_db,
    pol,
    rag_cfg,
    "password reset secret",
    Some([0.9, 0.1, 0.0, 0.0]),
    Vec.default_hybrid_options(4),
    None,
    false
  )
    Ok(h): h
    Error(_): stop "rag failed"
  end
  assert hits.size == 1 and hits.all?(fn(h) h.doc_id == "doc_pub" end)

  run_db = "desk_runs.modb"
  r0 = case AgentRuns.create_run(
    files,
    run_db,
    rng,
    c0,
    "thr_desk",
    "usr_ada",
    "Publish customer FAQ",
    [Ai.user_msg("Publish customer FAQ")],
    4,
    Some(10000),
    true
  )
    Ok(r): r
    Error(_): stop "create_run failed"
  end

  ai_cfg = Ai.default_config(Ai.OpenAi(api_key: "sk-desk", base_url: None), "gpt-5-mini")
  tools = [
    Ai.ToolSpec(
      name: "kb.publish",
      description: "Publish an approved FAQ note",
      input_schema: Json.Object({"type": Json.String("object")})
    )
  ]
  step1_body = "{\\"id\\":\\"c1\\",\\"model\\":\\"gpt-5-mini\\",\\"choices\\":[{\\"message\\":{\\"content\\":\\"\\",\\"tool_calls\\":[{\\"id\\":\\"tc_1\\",\\"type\\":\\"function\\",\\"function\\":{\\"name\\":\\"kb.publish\\",\\"arguments\\":\\"{\\\\\\"slug\\\\\\":\\\\\\"reset\\\\\\"}\\"}}]},\\"finish_reason\\":\\"tool_calls\\"}],\\"usage\\":{\\"prompt_tokens\\":10,\\"completion_tokens\\":6,\\"total_tokens\\":16}}"
  step2_body = "{\\"id\\":\\"c2\\",\\"model\\":\\"gpt-5-mini\\",\\"choices\\":[{\\"message\\":{\\"content\\":\\"Published FAQ safely.\\"},\\"finish_reason\\":\\"stop\\"}],\\"usage\\":{\\"prompt_tokens\\":18,\\"completion_tokens\\":8,\\"total_tokens\\":26}}"
  net = Network.fake_scripted([
    (
      "POST",
      "https://api.openai.com/v1/chat/completions",
      [
        Network.Respond(response: Http.Response(status: 200, headers: [], body: step1_body.bytes)),
        Network.Respond(response: Http.Response(status: 200, headers: [], body: step2_body.bytes))
      ]
    )
  ]).allow_hosts(["api.openai.com"])

  o1 = case AgentRuns.step_once(files, run_db, Clock.fixed(t0 + 1.seconds), ai_cfg, tools, ["kb.publish"], net)
    Ok(Some(o)): o
    Ok(None) | Error(_): stop "step 1 failed"
  end
  assert o1.run.status == "waiting_approval" and o1.staged_calls.size == 1

  assert AgentRuns.resume_with_tools(
    files,
    run_db,
    rng,
    Clock.fixed(t0 + 2.seconds),
    r0.run_id,
    [("tc_1", "{\\"approved\\":true}")],
    Some("admin@example.com"),
    true
  ) is
    Ok(_)

  o2 = case AgentRuns.step_once(files, run_db, Clock.fixed(t0 + 3.seconds), ai_cfg, tools, ["kb.publish"], net)
    Ok(Some(o)): o
    Ok(None) | Error(_): stop "step 2 failed"
  end
  assert o2.run.status == "completed" and o2.reply == Some("Published FAQ safely.")
end
"""

BUGGY_TASK4 = GOLDEN_TASK4.replace("assert hits.size == 1", "err_txt = files.read_text(\"x\") or \"\"\n  assert hits.size == 1")


TASKS: list[BenchTask] = [
    BenchTask(
        num=1,
        slug="task1_web_crud",
        title="Web + Inertia Contracts + Changeset",
        filename="notes-app.mo",
        module_name="NotesApp",
        sections=("web", "testing"),
        needs_modb=False,
        prompt="""\
Write a complete single-file Arvo program in `notes-app.mo` (`module NotesApp`, exposing `HomeProps(..)`, `SharedProps(..)`, `NoteInput(..)`, `NoteOutput(..)`, `AppError(..)`, `contracts`, `home`, `create_note`) using ONLY `Api`, `Arvo.Changeset`, `Arvo.Inertia`, `Arvo.Seo`, `Arvo.WebTest`, and `Json`:
1. `HomeProps(headline: Text)`, `SharedProps(app_name: Text)`, `NoteInput(title: Text, body: Text)`, `NoteOutput(title: Text, body: Text)`, `enum AppError { BadInput(reason: Text) }`.
2. `contracts() : Inertia.AppContractManifest` declaring `Inertia.page_contract[HomeProps, SharedProps]("Home", ["/"], Inertia.Of, Inertia.Of)` and `Inertia.route_contract[NoteInput, NoteOutput, AppError]("notes.create", "POST", "/api/notes", Inertia.Of, Inertia.Of, Inertia.Of)`.
3. `GET /` (`home`) rendering SEO head tags (`Seo.meta` + `Seo.render_head_tags`) and `Inertia.render_page`.
4. `POST /api/notes` (`create_note`) decoding `NoteInput` with `Json.decode[NoteInput]`, validating `title` & `body` non-empty via `Changeset`, returning HTTP `201` JSON `NoteOutput` when valid and `Error(BadInput(...))` mapped via `status BadInput(_) = 422` when invalid.
5. An `api ... end` block with port 8080 and routes above, plus a `test` using `ApiTest.start(NotesApp)` + `WebTest.get` + `WebTest.post_json` checking `GET /` -> 200, valid `POST /api/notes` -> 201, invalid `POST /api/notes` -> 422.
Return only a single ```mo ... ``` fenced block with the complete file.
""",
        extra_check=check_task1_contracts,
        golden_mo=GOLDEN_TASK1,
        buggy_first_mo=BUGGY_TASK1,
    ),
    BenchTask(
        num=2,
        slug="task2_billing_policy",
        title="Stripe Webhook + Policy Quota + Metrics",
        filename="billing-gate.mo",
        module_name="BillingGate",
        sections=("billing", "auth", "testing"),
        needs_modb=False,
        prompt="""\
Write a complete single-file Arvo program in `billing-gate.mo` (`module BillingGate`) using `Api`, `Arvo.Billing`, `Arvo.Metrics`, `Arvo.Policy`, `Arvo.WebTest`, `Json`:
1. `POST /webhooks/stripe` (`req: Api.Request, clock: Clock, env: Env`) verifying `Stripe-Signature` using `Billing.verify_stripe_signature(secret, sig_hdr, raw_body, clock.now, 300)` (returning HTTP `401` on invalid signature) and parsing with `Billing.parse_stripe_event` (HTTP `200` on valid).
2. `POST /api/generate` (`req: Api.Request`) reading JSON `{"active": Bool, "used": Int, "requested": Int}`, constructing `Billing.BillingSubscription(..., status: if active?: "active" else: "canceled", features: ["ai.chat"], quotas: {"tokens": 5000})`, enforcing `Policy.all_of([Policy.require_entitlement(sub, "ai.chat"), Policy.require_quota("tokens", 5000, used, requested)])` + `Policy.to_http_response` (`403` if denied, `200` if allowed).
3. `GET /metrics` returning `Metrics.prometheus_response(Metrics.new_registry("billing-gate", "0.6.1").record_http_request("GET", "/metrics", 200, 1.5))`.
4. Exhaustive `status` error mapping in `api ... end` and a `test` using `ApiTest.start(BillingGate, Clock.fixed(t0), Env.of({"STRIPE_WEBHOOK_SECRET": secret}))`, `WebTest.send`, `WebTest.post_json`, and `Billing.compute_stripe_signature` testing bad webhook (`401`), valid webhook (`200`), inactive subscription (`403`), active quota ok (`200`), and `/metrics` (`200`).
Return only a single ```mo ... ``` fenced block with the complete file.
""",
        extra_check=None,
        golden_mo=GOLDEN_TASK2,
        buggy_first_mo=BUGGY_TASK2,
    ),
    BenchTask(
        num=3,
        slug="task3_ai_eval",
        title="Structured Arvo.Ai + Eval Budget Report",
        filename="support-eval.mo",
        module_name="SupportEval",
        sections=("ai", "testing"),
        needs_modb=False,
        prompt="""\
Write a complete single-file Arvo program in `support-eval.mo` (`module SupportEval`) using `Arvo.Ai`, `Arvo.Testing.Eval`, `Http`:
1. `struct TriageReply` (`intent: Text`, `priority: Text`).
2. `classify_ticket(api_key: Text, prompt: Text, net: Network)` using `Ai.default_config` + `.with_max_budget(5000)` + `Ai.generate_object[TriageReply]`.
3. `build_report() : Eval.EvalReport` evaluating a refund observation (`latency_ms: 150`, `micro_usd: 90`) against `JsonSchemaValid`, `ExactJsonText(path: "intent", expected: "refund")`, `MaxLatencyMs(limit: 1000)`, `MaxMicroUsd(limit: 1000)` via `Eval.summarize_suite`.
4. `fn main(args: Args, console: Console) : Int`: when `args.list.contains?("--arvo-eval-report")`, print `Eval.report_to_json(build_report()).to_text` and return `0`.
5. A `test` using `Network.fake_scripted(...)` verifying `classify_ticket` succeeds (`intent == "refund"`) and `build_report().failed == 0`.
Return only a single ```mo ... ``` fenced block with the complete file.
""",
        extra_check=check_task3_eval,
        golden_mo=GOLDEN_TASK3,
        buggy_first_mo=BUGGY_TASK3,
    ),
    BenchTask(
        num=4,
        slug="task4_modb_rag_agent",
        title="MoDB Governed RAG + AgentRuns Approval Pause",
        filename="agent-desk.mo",
        module_name="AgentDesk",
        sections=("data", "ai", "testing"),
        needs_modb=True,
        prompt="""\
Write a complete single-file MoDB test module in `agent-desk.mo` (`module AgentDesk`) using `Arvo.Ai`, `Arvo.Modb.AgentRuns`, `Arvo.Modb.Rag`, `Http`, `Json`, `Modb`, `Modb.Policy`, `Modb.Vec`:
In a single `test` using `Files.in_memory({})`:
1. Inside `Modb.with_exclusive_lock` + `Modb.begin_write` / `Modb.commit`, index two documents via `Rag.tx_index_document`: `"doc_pub"` in scope `"public:docs"` and `"doc_sec"` in scope `"secret:keys"`. Build a `Policy.SensitivityPolicy` with default clearance `Policy.Public`, `"public:docs" -> Policy.Public`, `"secret:keys" -> Policy.Secret`. Verify `Rag.retrieve_hybrid_governed(rf, db, pol, cfg, query, Some(vec), Vec.default_hybrid_options(4), None, false)` returns only `"doc_pub"` and never leaks `"secret:keys"`.
2. Create an agent run via `AgentRuns.create_run`, step once via `AgentRuns.step_once(..., ["kb.publish"], net)` with a mocked `Network.fake_scripted` tool-call response, assert status `"waiting_approval"`, call `AgentRuns.resume_with_tools(...)`, step once again to status `"completed"`, and assert final reply.
Remember: never capture `Files`, `Clock`, `Network`, or `SecureRandom` in closures (`E0091`).
Return only a single ```mo ... ``` fenced block with the complete file.
""",
        extra_check=None,
        golden_mo=GOLDEN_TASK4,
        buggy_first_mo=BUGGY_TASK4,
    ),
]


def load_guide_context(
    mode: str,
    task: BenchTask,
    mo_bin: str,
    arvo_bin: str,
    arvo_root: pathlib.Path,
) -> str:
    if mode == "raw":
        return ""
    parts: list[str] = []
    mo_proc = run_cmd([mo_bin, "guide"], cwd=arvo_root, timeout=30)
    if mo_proc.returncode == 0:
        parts.append("## Mo Language Guide (`mo guide`)\n\n" + mo_proc.stdout.strip())
    if mode == "arvo-guide":
        cmd_ov = build_arvo_command(arvo_bin, arvo_root, ["guide"])
        if cmd_ov[0] == "mo":
            cmd_ov[0] = mo_bin
        ov_proc = run_cmd(cmd_ov, cwd=arvo_root, timeout=30, env={"MO": mo_bin, "ARVO_ROOT": str(arvo_root)})
        if ov_proc.returncode == 0:
            parts.append("## Arvo Overview Guide (`arvo guide`)\n\n" + ov_proc.stdout.strip())
        for sec in task.sections:
            cmd_sec = build_arvo_command(arvo_bin, arvo_root, ["guide", "--section", sec])
            if cmd_sec[0] == "mo":
                cmd_sec[0] = mo_bin
            sec_proc = run_cmd(
                cmd_sec,
                cwd=arvo_root,
                timeout=30,
                env={"MO": mo_bin, "ARVO_ROOT": str(arvo_root)},
            )
            if sec_proc.returncode == 0:
                parts.append(f"## Arvo Section `{sec}`\n\n" + sec_proc.stdout.strip())
    return "\n\n---\n\n".join(parts)


def explain_errors_text(
    codes: list[str],
    raw_err: str,
    mo_bin: str,
    arvo_bin: str,
    arvo_root: pathlib.Path,
) -> str:
    query = " ".join(codes) if codes else raw_err[:400]
    if not query.strip():
        return ""
    cmd = build_arvo_command(arvo_bin, arvo_root, ["guide", "--error", query])
    if cmd[0] == "mo":
        cmd[0] = mo_bin
    proc = run_cmd(cmd, cwd=arvo_root, timeout=30, env={"MO": mo_bin, "ARVO_ROOT": str(arvo_root)})
    if proc.returncode == 0:
        return proc.stdout.strip()
    return ""


def call_llm(
    provider: str,
    base_url: str,
    model: str,
    api_key: str,
    messages: list[dict[str, str]],
    temperature: float,
    timeout: int,
    task: BenchTask,
    turn_idx: int,
    reasoning_effort: str = "",
    max_tokens: int = 0,
) -> tuple[str, int, int]:
    if provider == "mock-golden":
        return f"```mo\n{task.golden_mo}```", 1200, 450
    if provider == "mock-heal":
        if turn_idx == 1:
            return f"```mo\n{task.buggy_first_mo}```", 1200, 420
        return (
            "<think>\nDraft snippet to ignore:\n```mo\nmodule DecoyDraft\n```\n</think>\n\n"
            f"```mo\n{task.golden_mo}```",
            1200,
            420,
        )

    if provider == "openai":
        url = base_url.rstrip("/") + "/chat/completions"
        req_body: dict[str, Any] = {
            "model": model,
            "messages": messages,
            "temperature": temperature,
        }
        if reasoning_effort:
            req_body["reasoning_effort"] = reasoning_effort
        if max_tokens > 0:
            req_body["max_tokens"] = max_tokens
        payload = json.dumps(req_body).encode("utf-8")
        headers = {"Content-Type": "application/json"}
        if api_key:
            headers["Authorization"] = f"Bearer {api_key}"
        req = urllib.request.Request(url, data=payload, headers=headers, method="POST")
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            body = json.loads(resp.read().decode("utf-8"))
        msg = body["choices"][0]["message"]
        content = msg.get("content") or ""
        if not content.strip():
            content = msg.get("reasoning_content") or msg.get("reasoning") or msg.get("thinking") or ""
        usage = body.get("usage") or {}
        return content, int(usage.get("prompt_tokens", 0)), int(usage.get("completion_tokens", 0))

    if provider == "anthropic":
        url = base_url.rstrip("/") + "/v1/messages"
        system_parts = [m["content"] for m in messages if m["role"] == "system"]
        chat_msgs = [m for m in messages if m["role"] != "system"]
        payload = json.dumps(
            {
                "model": model,
                "max_tokens": max_tokens if max_tokens > 0 else 8192,
                "temperature": temperature,
                "system": "\n\n".join(system_parts),
                "messages": chat_msgs,
            }
        ).encode("utf-8")
        headers = {
            "Content-Type": "application/json",
            "x-api-key": api_key,
            "anthropic-version": "2023-06-01",
        }
        req = urllib.request.Request(url, data=payload, headers=headers, method="POST")
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            body = json.loads(resp.read().decode("utf-8"))
        texts = [b.get("text", "") for b in body.get("content", []) if b.get("type") == "text"]
        usage = body.get("usage") or {}
        return "\n".join(texts), int(usage.get("input_tokens", 0)), int(usage.get("output_tokens", 0))

    raise ValueError(f"Unsupported provider: {provider}")


def prepare_stage(arvo_root: pathlib.Path, modb_root: pathlib.Path | None) -> pathlib.Path:
    stage = pathlib.Path(tempfile.mkdtemp(prefix="arvo-llm-bench-"))
    ignore = shutil.ignore_patterns(".git", "node_modules", ".vite", ".arvo", "dist", "dist-ssr", "target", "results", "build")
    shutil.copytree(arvo_root, stage / "arvo", ignore=ignore, symlinks=False, ignore_dangling_symlinks=True)
    if modb_root is not None:
        shutil.copytree(modb_root, stage / "modb", ignore=ignore, symlinks=False, ignore_dangling_symlinks=True)
    return stage


def write_task_manifest(task_dir: pathlib.Path, task: BenchTask, has_modb: bool) -> None:
    lines = [
        "[package]",
        f'name = "{task.slug}"',
        'version = "0.1.0"',
        "",
        "[dependencies]",
        'arvo = { path = "../arvo" }',
    ]
    if task.needs_modb and has_modb:
        lines.append('arvo-modb = { path = "../arvo/packages/arvo-modb" }')
        lines.append('modb = { path = "../modb" }')
    (task_dir / "mo.toml").write_text("\n".join(lines) + "\n", encoding="utf-8")
    (task_dir / "arvo.toml").write_text(
        f'[app]\nentry = "{task.filename}"\n\n[testing]\neval_suite = "support-eval.mo"\n',
        encoding="utf-8",
    )


def grade_attempt(
    task: BenchTask,
    task_dir: pathlib.Path,
    stage_root: pathlib.Path,
    mo_bin: str,
    arvo_bin: str,
    arvo_root: pathlib.Path,
    source: str,
) -> tuple[bool, str, str, list[str]]:
    file_path = task_dir / task.filename
    file_path.write_text(source, encoding="utf-8")
    rel_file = f"{task_dir.name}/{task.filename}"

    chk = run_cmd([mo_bin, "check", rel_file], cwd=stage_root, timeout=60)
    if chk.returncode != 0:
        err_out = (chk.stdout + "\n" + chk.stderr).strip()
        codes = extract_error_codes(err_out)
        # Try unambiguous `mo fix` before counting failure / sending repair turn
        fix_proc = run_cmd([mo_bin, "fix", rel_file], cwd=stage_root, timeout=60)
        if fix_proc.returncode == 0:
            re_chk = run_cmd([mo_bin, "check", rel_file], cwd=stage_root, timeout=60)
            if re_chk.returncode == 0:
                source = file_path.read_text(encoding="utf-8")
            else:
                return False, "mo_check", (re_chk.stdout + "\n" + re_chk.stderr).strip(), codes
        else:
            return False, "mo_check", err_out, codes

    tst = run_cmd([mo_bin, "test", "--json", rel_file], cwd=stage_root, timeout=90)
    if tst.returncode != 0:
        return False, "mo_test", (tst.stdout + "\n" + tst.stderr).strip(), extract_error_codes(tst.stdout + tst.stderr)

    passed_cnt = 0
    failed_cnt = 0
    errors_cnt = 0
    for ln in tst.stdout.splitlines():
        ln = ln.strip()
        if not ln.startswith("{"):
            continue
        try:
            obj = json.loads(ln)
            if obj.get("record") == "totals":
                passed_cnt = int(obj.get("passed", 0))
                failed_cnt = int(obj.get("failed", 0)) + int(obj.get("stopped", 0))
                errors_cnt = int(obj.get("errors", 0))
        except Exception:
            pass
    if passed_cnt <= 0 or failed_cnt > 0 or errors_cnt > 0:
        return (
            False,
            "mo_test",
            f"Unexpected test totals (passed={passed_cnt}, failed={failed_cnt}, errors={errors_cnt}):\n{tst.stdout}",
            [],
        )

    if task.extra_check is not None:
        ok, msg = task.extra_check(
            task_dir,
            source,
            {"stage_root": stage_root, "mo_bin": mo_bin, "arvo_bin": arvo_bin, "arvo_root": arvo_root},
        )
        if not ok:
            return False, "extra_gate", msg, extract_error_codes(msg)

    return True, "passed", f"{passed_cnt} test(s) passed", []


def run_single_task(
    task: BenchTask,
    mode: str,
    args: argparse.Namespace,
    api_key: str,
    stage_root: pathlib.Path,
    mo_bin: str,
    arvo_bin: str,
    arvo_root: pathlib.Path,
    has_modb: bool,
    out_dir: pathlib.Path,
) -> dict[str, Any]:
    if task.needs_modb and not has_modb:
        return {
            "task": task.slug,
            "title": task.title,
            "mode": mode,
            "status": "skipped",
            "reason": "MoDB checkout not found (pass --modb-root or set MODB_PATH)",
            "first_pass": False,
            "repaired_pass": False,
            "turns": 0,
            "prompt_tokens": 0,
            "completion_tokens": 0,
            "wall_ms": 0,
            "usd_cost": 0.0,
            "error_codes": [],
        }

    guide_ctx = load_guide_context(mode, task, mo_bin, arvo_bin, arvo_root)
    sys_prompt = (
        "You are an expert Arvo (Mo + React/Inertia) engineer. Produce complete, warning-free, "
        "compiling Mo modules that pass `mo check` and `mo test` cleanly."
    )
    if guide_ctx:
        sys_prompt += "\n\nFollow the authoritative guides below strictly:\n\n" + guide_ctx

    messages: list[dict[str, str]] = [
        {"role": "system", "content": sys_prompt},
        {"role": "user", "content": task.prompt},
    ]

    task_dir = stage_root / f"{mode}_{task.slug}"
    task_dir.mkdir(parents=True, exist_ok=True)
    write_task_manifest(task_dir, task, has_modb)

    total_in = 0
    total_out = 0
    error_codes: list[str] = []
    first_pass = False
    repaired_pass = False
    last_stage = ""
    last_detail = ""
    t_start = time.monotonic()

    max_attempts = 1 + max(0, args.max_repairs)
    for turn_idx in range(1, max_attempts + 1):
        try:
            reply_text, pt, ct = call_llm(
                args.provider,
                args.base_url,
                args.model,
                api_key,
                messages,
                args.temperature,
                args.timeout,
                task,
                turn_idx,
                reasoning_effort=args.reasoning_effort,
                max_tokens=args.max_tokens,
            )
        except Exception as exc:
            last_stage = "llm_error"
            last_detail = str(exc)
            break

        total_in += pt
        total_out += ct
        messages.append({"role": "assistant", "content": strip_thinking(reply_text).strip() or reply_text})
        code = extract_fenced_mo(reply_text)

        passed, fail_stage, detail, codes = grade_attempt(
            task, task_dir, stage_root, mo_bin, arvo_bin, arvo_root, code
        )
        for c in codes:
            if c not in error_codes:
                error_codes.append(c)

        if passed:
            first_pass = turn_idx == 1
            repaired_pass = True
            last_stage = "passed"
            last_detail = detail
            saved = out_dir / "generated" / mode / task.filename
            saved.parent.mkdir(parents=True, exist_ok=True)
            saved.write_text((task_dir / task.filename).read_text(encoding="utf-8"), encoding="utf-8")
            break

        last_stage = fail_stage
        last_detail = detail
        if turn_idx >= max_attempts:
            break

        err_hint = ""
        if mode != "raw":
            err_hint = explain_errors_text(codes, detail, mo_bin, arvo_bin, arvo_root)
        repair_msg = (
            f"Verification failed during `{fail_stage}`:\n\n```\n{detail[:3000]}\n```\n\n"
            + (f"### Embedded `arvo guide --error` Help\n\n{err_hint}\n\n" if err_hint else "")
            + f"Fix every error and return the complete updated `{task.filename}` inside a single ```mo ... ``` block."
        )
        messages.append({"role": "user", "content": repair_msg})

    wall_ms = int((time.monotonic() - t_start) * 1000)
    usd = round((total_in * args.price_in + total_out * args.price_out) / 1_000_000.0, 6)
    return {
        "task": task.slug,
        "title": task.title,
        "mode": mode,
        "status": "pass" if repaired_pass else "fail",
        "first_pass": first_pass,
        "repaired_pass": repaired_pass,
        "turns": min(max_attempts, len([m for m in messages if m["role"] == "assistant"])),
        "prompt_tokens": total_in,
        "completion_tokens": total_out,
        "wall_ms": wall_ms,
        "usd_cost": usd,
        "error_codes": error_codes,
        "last_stage": last_stage,
        "last_detail": last_detail[:1200],
    }


def render_markdown_report(args: argparse.Namespace, rows: list[dict[str, Any]]) -> str:
    model_lbl = args.model or args.provider
    effort_hdr = f" · **Reasoning effort:** `{args.reasoning_effort}`" if args.reasoning_effort else ""
    lines = [
        f"# Arvo LLM Benchmark Report — `{args.provider}` (`{model_lbl}`)",
        "",
        f"- **Timestamp (UTC):** {dt.datetime.now(dt.timezone.utc).isoformat()}",
        f"- **Base URL:** `{args.base_url}` · **Max repairs:** `{args.max_repairs}`{effort_hdr}",
        "",
        "| Mode | Task | Outcome | 1st Pass | Turns | Tokens (in/out) | Latency | Cost (USD) | Errors Seen |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    hist: dict[str, int] = {}
    by_mode: dict[str, list[dict[str, Any]]] = {}
    for r in rows:
        by_mode.setdefault(r["mode"], []).append(r)
        for c in r.get("error_codes", []):
            hist[c] = hist.get(c, 0) + 1
        outcome = r["status"].upper()
        fp = "Yes" if r["first_pass"] else "No"
        if r["status"] == "skipped":
            fp = "-"
        toks = f"{r['prompt_tokens']}/{r['completion_tokens']}"
        lat = f"{r['wall_ms']} ms"
        cost = f"${r['usd_cost']:.4f}"
        errs = ", ".join(r.get("error_codes", [])) or "-"
        lines.append(
            f"| `{r['mode']}` | `{r['task']}` | **{outcome}** | {fp} | {r['turns']} | {toks} | {lat} | {cost} | {errs} |"
        )

    lines.extend(["", "## Mode Summary", ""])
    for m, mrows in by_mode.items():
        scored = [x for x in mrows if x["status"] != "skipped"]
        n = len(scored)
        p1 = sum(1 for x in scored if x["first_pass"])
        pr = sum(1 for x in scored if x["repaired_pass"])
        tot_cost = sum(x["usd_cost"] for x in scored)
        p1_pct = int(round((p1 / n) * 100)) if n else 0
        pr_pct = int(round((pr / n) * 100)) if n else 0
        lines.append(
            f"- **`{m}`**: 1st-pass **{p1}/{n} ({p1_pct}%)** · Repaired (**<= {args.max_repairs} turns**) **{pr}/{n} ({pr_pct}%)** · Total cost **${tot_cost:.4f}**"
        )

    if hist:
        lines.extend(["", "## Error Code Histogram", ""])
        for code, cnt in sorted(hist.items(), key=lambda kv: (-kv[1], kv[0])):
            lines.append(f"- `{code}`: {cnt}")
    return "\n".join(lines) + "\n"


def parse_cli_args(argv: list[str]) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Benchmark local/US-ZDR/frontier LLMs on building verified Arvo apps.")
    p.add_argument("--provider", choices=["openai", "anthropic", "mock-golden", "mock-heal"], default="openai")
    p.add_argument("--base-url", default="")
    p.add_argument("--model", default="")
    p.add_argument("--api-key-env", default="")
    p.add_argument("--mode", choices=["raw", "mo-guide", "arvo-guide", "all"], default="arvo-guide")
    p.add_argument("--tasks", default="all", help="Comma-separated task numbers (1,2,3,4) or 'all'")
    p.add_argument("--max-repairs", type=int, default=3)
    p.add_argument("--timeout", type=int, default=180)
    p.add_argument("--temperature", type=float, default=0.1)
    p.add_argument(
        "--reasoning-effort",
        choices=["", "none", "low", "medium", "high", "max"],
        default="",
        help="Pass reasoning_effort to OpenAI-compatible endpoints (e.g. Ollama Qwen3.5/3.6/3.8: none|low|medium|high|max)",
    )
    p.add_argument(
        "--no-think",
        action="store_true",
        help="Shorthand for --reasoning-effort none (disables thinking on Qwen3.5/3.6/3.8 Ollama endpoints)",
    )
    p.add_argument(
        "--max-tokens",
        type=int,
        default=0,
        help="Optional max_tokens override (0 = provider default on OpenAI, 8192 on Anthropic)",
    )
    p.add_argument("--price-in", type=float, default=0.0, help="USD per 1M input tokens")
    p.add_argument("--price-out", type=float, default=0.0, help="USD per 1M output tokens")
    p.add_argument("--arvo-root", default="")
    p.add_argument("--modb-root", default="")
    p.add_argument("--mo-bin", default="")
    p.add_argument("--arvo-bin", default="")
    p.add_argument("--out-dir", default="")
    ns = p.parse_args(argv)
    if ns.no_think:
        ns.reasoning_effort = "none"
    if not ns.base_url:
        ns.base_url = "https://api.anthropic.com" if ns.provider == "anthropic" else "http://127.0.0.1:11434/v1"
    if ns.provider in ("openai", "anthropic") and not ns.model:
        p.error("--model is required when --provider is openai or anthropic")
    return ns


def main(argv: list[str] | None = None) -> int:
    args = parse_cli_args(argv if argv is not None else sys.argv[1:])
    arvo_root, modb_root, mo_bin, arvo_bin = resolve_tool_paths(args)

    api_key = ""
    if args.provider == "openai":
        env_var = args.api_key_env or "OPENAI_API_KEY"
        api_key = os.environ.get(env_var, "")
        if not api_key:
            if "127.0.0.1" in args.base_url or "localhost" in args.base_url:
                api_key = "ollama"
            else:
                print(f"error: set {env_var} for remote OpenAI-compatible endpoint {args.base_url}", file=sys.stderr)
                return 2
    elif args.provider == "anthropic":
        env_var = args.api_key_env or "ANTHROPIC_API_KEY"
        api_key = os.environ.get(env_var, "")
        if not api_key:
            print(f"error: set {env_var} for Anthropic endpoint", file=sys.stderr)
            return 2

    selected_nums = {t.num for t in TASKS} if args.tasks == "all" else {int(x.strip()) for x in args.tasks.split(",") if x.strip()}
    selected_tasks = [t for t in TASKS if t.num in selected_nums]
    modes = ["raw", "mo-guide", "arvo-guide"] if args.mode == "all" else [args.mode]

    ts_slug = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%d-%H%M%S")
    model_slug = re.sub(r"[^A-Za-z0-9._-]+", "_", args.model or args.provider)
    out_dir = (
        pathlib.Path(args.out_dir).expanduser().resolve()
        if args.out_dir
        else (REPO_ROOT_GUESS / "bench/llm/results" / f"{ts_slug}-{model_slug}")
    )
    out_dir.mkdir(parents=True, exist_ok=True)

    stage_root = prepare_stage(arvo_root, modb_root)
    rows: list[dict[str, Any]] = []
    try:
        for m in modes:
            for t in selected_tasks:
                row = run_single_task(
                    t,
                    m,
                    args,
                    api_key,
                    stage_root,
                    mo_bin,
                    arvo_bin,
                    arvo_root,
                    modb_root is not None,
                    out_dir,
                )
                rows.append(row)
                print(
                    f"[{m}] {t.slug}: {row['status'].upper()} (first_pass={row['first_pass']}, turns={row['turns']}, {row['wall_ms']}ms)",
                    file=sys.stderr,
                )
    finally:
        shutil.rmtree(stage_root, ignore_errors=True)

    report_md = render_markdown_report(args, rows)
    (out_dir / "report.md").write_text(report_md, encoding="utf-8")
    (out_dir / "results.json").write_text(json.dumps({"rows": rows}, indent=2) + "\n", encoding="utf-8")
    print(report_md)
    print(f"Wrote {out_dir / 'report.md'} and {out_dir / 'results.json'}", file=sys.stderr)

    failed = [r for r in rows if r["status"] == "fail"]
    return 0 if not failed else 1


if __name__ == "__main__":
    raise SystemExit(main())
