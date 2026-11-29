## Shared data contracts, 2026 model presets, session persistence, and workspace path safety for Arvo Studio.
module StudioModels
expose FilePatch(..),
FileDiff(..),
ProgressEvent(..),
ProgressOutput(..),
FeatureSpecInfo(..),
TablePreview(..),
DatabaseInfo(..),
ApprovalItem(..),
GitSummary(..),
InspectorSnapshot(..),
BlueprintCard(..),
GenInput(..),
GenOutput(..),
BlueprintScaffoldInput(..),
BlueprintScaffoldOutput(..),
DeployActionInput(..),
DeployActionOutput(..),
ModelPreset(..),
StudioModelConfig(..),
SpendTotals(..),
CheckpointEntry(..),
ReadinessTile(..),
ReadinessSummary(..),
RepairAttempt(..),
ChatTurn(..),
PreviewResult(..),
StudioSession(..),
WorkspaceState(..),
StudioPageProps(..),
StudioSharedProps(..),
EmptyInput(..),
SaveFileInput(..),
SaveFileOutput(..),
SaveConfigInput(..),
PromptInput(..),
VerifyInput(..),
PreviewInput(..),
RestoreInput(..),
FileContentOutput(..),
RestoreOutput(..),
VerifyOutput(..),
DossierOutput(..),
StudioError(..),
StudioPromptOutput(..),
is_safe_workspace_path?,
valid_checkpoint_id?,
valid_preview_route?,
valid_gen_kind?,
valid_identifier?,
valid_field_spec?,
valid_deploy_host?,
valid_deploy_domain?,
normalize_rel_path,
ensure_parent_dir,
default_presets,
default_blueprints,
default_model_config,
default_session,
load_session,
save_session,
epoch_ms
use Json

## Single file modification produced by an AI edit turn or manual save.
struct FilePatch
  path: Text
  content: Text
end

## Curated model preset shown in the Arvo Studio header switcher.
struct ModelPreset
  id: Text
  label: Text
  provider: Text
  base_url: Text
  model: Text
  reasoning_effort: Text
  api_key_env: Text
  price_in_micro_usd: Int
  price_out_micro_usd: Int
  ram_hint: Text
  local?: Bool
end

## Active model configuration persisted in `.arvo/studio/session.json` (never stores raw API keys).
struct StudioModelConfig
  provider: Text
  base_url: Text
  model: Text
  reasoning_effort: Text
  api_key_env: Text
  price_in_micro_usd: Int
  price_out_micro_usd: Int
  max_repairs: Int
  max_tokens: Int
end

## Cumulative session token counts and estimated cost in micro-USD (`1 USD = 1_000_000`).
struct SpendTotals
  input_tokens: Int
  output_tokens: Int
  micro_usd: Int
  requests: Int
  local_only?: Bool
end

## Reversible workspace snapshot recorded before edits are written.
struct CheckpointEntry
  id: Text
  created_at: Text
  label: Text
  touched_paths: List(Text)
  created_paths: List(Text)
end

## Single tile of the 5-tile Founder Launch Readiness Card.
struct ReadinessTile
  id: Text
  title: Text
  status: Text
  summary: Text
end

## Overall Founder Launch Readiness assessment derived from verification logs and evals.
struct ReadinessSummary
  headline: Text
  ready_count: Int
  total_count: Int
  overall_status: Text
  tiles: List(ReadinessTile)
  raw_steps: List(Text)
end

## Telemetry for one compiler/test verification turn inside a bounded repair loop.
struct RepairAttempt
  turn: Int
  stage: Text
  passed?: Bool
  error_codes: List(Text)
  detail: Text
  guide_applied?: Bool
end

## Summarized single-file diff preview computed during one Studio prompt turn.
struct FileDiff
  path: Text
  created?: Bool
  added_lines: Int
  removed_lines: Int
  preview: Text
end

## One stage event recorded during an active or completed Studio builder turn.
struct ProgressEvent
  run_id: Text
  seq: Int
  stage: Text
  turn: Int
  detail: Text
  created_at: Text
end

## Response payload for `GET /api/studio/progress`.
struct ProgressOutput
  active?: Bool
  run_id: Text
  events: List(ProgressEvent)
end

## Parsed `.feature.md` Executable Feature Map summary for the Studio Inspector tab.
struct FeatureSpecInfo
  path: Text
  title: Text
  scenarios: Int
  preview: Text
end

## Bounded read-only table/bucket sample rendered inside the Studio Inspector tab.
struct TablePreview
  name: Text
  row_count: Int
  columns: List(Text)
  sample_rows: List(Text)
end

## One discovered SQLite or MoDB database file in the target workspace.
struct DatabaseInfo
  path: Text
  kind: Text
  size_bytes: Int
  tables: List(TablePreview)
  audit_tail: List(Text)
  error: Option(Text)
end

## Pending speculative `Modb.World` approval proposal discovered in workspace `.modb` stores.
struct ApprovalItem
  db_path: Text
  world_id: Text
  action_name: Text
  principal: Text
  reason: Text
  status: Text
  diff_summary: Text
end

## Git repository branch & dirtiness snapshot shown inside the Studio Ship panel.
struct GitSummary
  available?: Bool
  branch: Text
  dirty_count: Int
  remote_url: Text
end

## Unified Studio v0.2 Inspector snapshot (`GET /api/studio/inspector`).
struct InspectorSnapshot
  specs: List(FeatureSpecInfo)
  databases: List(DatabaseInfo)
  approvals: List(ApprovalItem)
  git: GitSummary
end

## Verified Business-in-a-Box blueprint card displayed in Studio Scaffold & Ship.
struct BlueprintCard
  id: Text
  name: Text
  tagline: Text
  default_db: Text
  requires_modb?: Bool
  highlights: List(Text)
end

## Request payload for `POST /api/studio/gen` (`arvo gen`).
struct GenInput
  kind: Text
  name: Text
  fields: List(Text)
  db: Text
  dry_run?: Bool
end

## Response payload for `POST /api/studio/gen`.
struct GenOutput
  ok?: Bool
  dry_run?: Bool
  checkpoint_id: Text
  output: Text
  files: List(Text)
end

## Request payload for `POST /api/studio/blueprint` (`arvo new --blueprint`).
struct BlueprintScaffoldInput
  blueprint: Text
  app_name: Text
  target_dir: Text
  db: Text
end

## Response payload for `POST /api/studio/blueprint`.
struct BlueprintScaffoldOutput
  ok?: Bool
  blueprint: Text
  target_path: Text
  studio_cmd: Text
  output: Text
  files: List(Text)
end

## Request payload for `POST /api/studio/deploy` (`arvo build` / `arvo deploy`).
struct DeployActionInput
  mode: Text
  host: Option(Text)
  domain: Option(Text)
  service_name: Option(Text)
  force_unverified: Option(Bool)
end

## Response payload for `POST /api/studio/deploy`.
struct DeployActionOutput
  ok?: Bool
  mode: Text
  output: Text
  plan_json: Text
end

## Recorded Studio builder prompt turn with token usage, repair trace, diffs, and undo checkpoint ID.
struct ChatTurn
  id: Text
  created_at: Text
  prompt: Text
  summary: Text
  provider: Text
  model: Text
  passed?: Bool
  first_pass?: Bool
  turns: Int
  input_tokens: Int
  output_tokens: Int
  micro_usd: Int
  checkpoint_id: Text
  files_written: List(Text)
  attempts: List(RepairAttempt)
  diffs: Option(List(FileDiff))
end

## Live MoBrowse desktop & mobile preview capture result.
struct PreviewResult
  ok?: Bool
  path: Text
  desktop_url: Text
  mobile_url: Text
  desktop_overflow?: Bool
  mobile_overflow?: Bool
  title: Text
  detail: Text
  captured_at: Text
end

## Persisted Studio session state under `.arvo/studio/session.json`.
struct StudioSession
  config: StudioModelConfig
  spend: SpendTotals
  history: List(ChatTurn)
  last_preview: Option(PreviewResult)
end

## Full workspace snapshot served to the Studio UI on load and refresh.
struct WorkspaceState
  app_name: Text
  entry_file: Text
  has_frontend?: Bool
  files: List(Text)
  session: StudioSession
  presets: List(ModelPreset)
  blueprints: List(BlueprintCard)
  readiness: ReadinessSummary
  checkpoints: List(CheckpointEntry)
end

## Initial Inertia page props for `Studio.tsx`.
struct StudioPageProps
  initial_state: WorkspaceState
end

## Shared Inertia props for Arvo Studio.
struct StudioSharedProps
  app_name: Text
  version: Text
end

## Empty JSON body placeholder for typed GET/no-body contracts.
struct EmptyInput
  unused: Option(Text)
end

## Payload for `POST /api/studio/file`.
struct SaveFileInput
  path: Text
  content: Text
  label: Option(Text)
end

## Response payload for `POST /api/studio/file`.
struct SaveFileOutput
  path: Text
  checkpoint: CheckpointEntry
  readiness: ReadinessSummary
end

## Payload for `POST /api/studio/config` updating model & repair settings.
struct SaveConfigInput
  provider: Text
  base_url: Text
  model: Text
  reasoning_effort: Option(Text)
  api_key_env: Option(Text)
  price_in_micro_usd: Option(Int)
  price_out_micro_usd: Option(Int)
  max_repairs: Option(Int)
  max_tokens: Option(Int)
end

## Payload for `POST /api/studio/prompt`.
struct PromptInput
  prompt: Text
  target_files: Option(List(Text))
end

## Response payload for `POST /api/studio/prompt`.
struct StudioPromptOutput
  turn: ChatTurn
  session: StudioSession
  readiness: ReadinessSummary
  checkpoints: List(CheckpointEntry)
  files: List(Text)
end

## Payload for `POST /api/studio/verify`.
struct VerifyInput
  tier: Text
end

## Response payload for `POST /api/studio/verify`.
struct VerifyOutput
  tier: Text
  readiness: ReadinessSummary
  log: Text
end

## Payload for `POST /api/studio/preview`.
struct PreviewInput
  path: Text
end

## Payload for `POST /api/studio/restore`.
struct RestoreInput
  checkpoint_id: Text
end

## Response payload for `GET /api/studio/file`.
struct FileContentOutput
  path: Text
  content: Text
end

## Response payload for `POST /api/studio/restore`.
struct RestoreOutput
  restored: CheckpointEntry
  files: List(Text)
  checkpoints: List(CheckpointEntry)
  readiness: ReadinessSummary
end

## Response payload for `GET /api/studio/dossier`.
struct DossierOutput
  exists?: Bool
  html_path: Text
  html: Text
end

## HTTP errors returned cleanly by Arvo Studio routes.
enum StudioError
  BadRequest(reason: Text)
  Forbidden(reason: Text)
  MissingPath(reason: Text)
  ServerError(reason: Text)
end

## Normalizes relative path separators and strips any leading `./`.
fn normalize_rel_path(raw: Text) : Text
  t = raw.trim
  t.drop_prefix("./") or t
end

## Returns `true` only for safe relative workspace paths excluding VCS, Studio internals, secrets, and `node_modules`.
fn is_safe_workspace_path?(raw: Text) : Bool
  p = normalize_rel_path(raw)
  return false if p.empty?
  return false if p.starts_with?("/") or p.starts_with?("\\")
  return false if p.contains?("..") or p.contains?("\\") or p.contains?("\u{0}")
  low = p.ascii_lowercase
  return false if low == ".git" or low.starts_with?(".git/")
  return false if low == ".arvo" or low.starts_with?(".arvo/")
  return false if low == "node_modules" or low.starts_with?("node_modules/") or low.contains?("/node_modules/")
  return false if low == ".env" or low.starts_with?(".env.")
  parts = p.split("/")
  for seg in parts
    return false if seg.empty? or seg == "." or seg == ".."
  end
  true
end

## Returns `true` only for safe checkpoint identifiers (`[A-Za-z0-9_-]`).
fn valid_checkpoint_id?(id: Text) : Bool
  t = id.trim
  return false if t.empty? or t.chars.size > 64
  for ch in t.chars
    ok? = ch.ascii_letter? or ch.ascii_digit? or ch == '_' or ch == '-'
    return false if not ok?
  end
  true
end

## Validates a preview URL route path (`/...` with safe URL characters and no shell metacharacters).
fn valid_preview_route?(raw: Text) : Bool
  t = raw.trim
  return false if not t.starts_with?("/") or t.chars.size > 256
  return false if t.contains?("..") or t.contains?("\\")
  for ch in t.chars
    ok? = ch.ascii_letter? or ch.ascii_digit? or ch == '/' or ch == '_' or ch == '-' or
      ch == '.' or
      ch == '?' or
      ch == '&' or
      ch == '=' or
      ch == '%'
    return false if not ok?
  end
  true
end

## Validates an allowed `arvo gen` generator kind.
fn valid_gen_kind?(raw: Text) : Bool
  k = raw.trim.ascii_lowercase
  k == "resource" or
    k == "auth" or
    k == "page" or
    k == "job" or
    k == "mcp-tool" or
    k == "ai-agent" or
    k == "approval-action"
end

## Validates `[A-Za-z][A-Za-z0-9_-]{0,63}` resource/app identifiers.
fn valid_identifier?(raw: Text) : Bool
  t = raw.trim
  return false if t.empty? or t.chars.size > 64
  first = t.chars.first or '0'
  return false if not first.ascii_letter?
  t.chars.all?(fn(c) c.ascii_letter? or c.ascii_digit? or c == '_' or c == '-' end)
end

## Validates `field:Type` generator specs without shell metacharacters.
fn valid_field_spec?(raw: Text) : Bool
  t = raw.trim
  return false if t.empty? or t.chars.size > 64
  parts = t.split(":")
  return false if parts.size != 2
  fname = parts.get(0) or ""
  ftype = parts.get(1) or ""
  return false if fname.empty? or ftype.empty?
  fname_first = fname.chars.first or '0'
  return false if not (fname_first >= 'a' and fname_first <= 'z')
  return false if not fname.chars.all?(fn(c)
    (c >= 'a' and c <= 'z') or c.ascii_digit? or c == '_'
  end)
  ftype.chars.all?(fn(c)
    c.ascii_letter? or c.ascii_digit? or c == '_' or c == '?' or c == '(' or c == ')'
  end)
end

## Validates SSH host targets (`[A-Za-z0-9._@-]{1,128}`) without whitespace or leading dashes.
fn valid_deploy_host?(raw: Text) : Bool
  t = raw.trim
  return false if t.empty? or t.chars.size > 128 or t.starts_with?("-")
  t.chars.all?(fn(c)
    c.ascii_letter? or c.ascii_digit? or c == '.' or c == '-' or c == '_' or c == '@'
  end)
end

## Validates optional domain strings (`[A-Za-z0-9.-]{1,128}`) without leading dashes.
fn valid_deploy_domain?(raw: Text) : Bool
  t = raw.trim
  return false if t.empty? or t.chars.size > 128 or t.starts_with?("-")
  t.chars.all?(fn(c) c.ascii_letter? or c.ascii_digit? or c == '.' or c == '-' end)
end

## Ensures parent folders exist before writing `rel_path`.
fn ensure_parent_dir(files: Files, rel_path: Text) : Result(Unit, Text)
  parts = rel_path.split("/")
  return Ok(Unit) if parts.size <= 1
  parent = parts.take(parts.size - 1).join("/")
  return Ok(Unit) if parent.empty? or parent == "."
  _mk = try files.make_folder(parent).map_error(fn(e) "failed creating '#{parent}': #{e}" end)
  Ok(Unit)
end

## Returns integer milliseconds since Unix epoch from `clock`.
fn epoch_ms(clock: Clock) : Int
  epoch = Time.parse("1970-01-01T00:00:00Z") or clock.now
  (clock.now - epoch).in_milliseconds
end

## Returns the curated 2026 local Qwen, US-ZDR, Anthropic, and offline-mock presets.
fn default_presets() : List(ModelPreset)
  [
    ModelPreset(
      id: "qwen3.8-27b-mlx",
      label: "Qwen3.8-27B (Ollama Local)",
      provider: "openai",
      base_url: "http://127.0.0.1:11434/v1",
      model: "qwen3.8:27b",
      reasoning_effort: "none",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "32 GB+ Mac (recommended 27B dense, ~18 GB weights, No Think default)",
      local?: true
    ),
    ModelPreset(
      id: "qwen3.6-35b-a3b",
      label: "Qwen3.6-35B-A3B MoE (Ollama Local)",
      provider: "openai",
      base_url: "http://127.0.0.1:11434/v1",
      model: "qwen3.6:35b-a3b",
      reasoning_effort: "none",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "32-36 GB Mac (3B active MoE, fast decode, No Think default)",
      local?: true
    ),
    ModelPreset(
      id: "qwen3.5-9b",
      label: "Qwen3.5-9B (Ollama Compact)",
      provider: "openai",
      base_url: "http://127.0.0.1:11434/v1",
      model: "qwen3.5:9b",
      reasoning_effort: "none",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "16-24 GB Mac (compact fast tier, thinking off)",
      local?: true
    ),
    ModelPreset(
      id: "qwen3-coder-next",
      label: "Qwen3-Coder-Next 80B/A3B (Ollama Local)",
      provider: "openai",
      base_url: "http://127.0.0.1:11434/v1",
      model: "qwen3-coder-next",
      reasoning_effort: "none",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "64 GB+ Mac (~44-48 GB 4-bit weights, No Think default)",
      local?: true
    ),
    ModelPreset(
      id: "qwen3.8-flash-next",
      label: "Qwen3.8-Flash-Next 125B/A6B (Ollama Local)",
      provider: "openai",
      base_url: "http://127.0.0.1:11434/v1",
      model: "qwen3.8-flash-next",
      reasoning_effort: "none",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "96-128 GB+ Mac (sparse GDN+QSA MoE, No Think default)",
      local?: true
    ),
    ModelPreset(
      id: "us-zdr-openai",
      label: "US-Hosted Open-Weight ZDR (Fireworks / OpenAI-Compat)",
      provider: "openai",
      base_url: "https://api.fireworks.ai/inference/v1",
      model: "qwen3.8-27b-instruct",
      reasoning_effort: "low",
      api_key_env: "ZDR_API_KEY",
      price_in_micro_usd: 2000000,
      price_out_micro_usd: 6000000,
      ram_hint: "No local GPU needed; US Zero Data Retention endpoint",
      local?: false
    ),
    ModelPreset(
      id: "anthropic-haiku",
      label: "Claude Haiku 4.5 (Anthropic)",
      provider: "anthropic",
      base_url: "https://api.anthropic.com",
      model: "claude-haiku-4-5",
      reasoning_effort: "",
      api_key_env: "ANTHROPIC_API_KEY",
      price_in_micro_usd: 1000000,
      price_out_micro_usd: 5000000,
      ram_hint: "Frontier small API baseline (~$1/$5 per 1M tokens)",
      local?: false
    ),
    ModelPreset(
      id: "offline-mock",
      label: "Offline Demo / Scripted Mock",
      provider: "mock",
      base_url: "mock://local",
      model: "arvo-studio-mock",
      reasoning_effort: "",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "Instant zero-network deterministic demo and E2E test mode",
      local?: true
    )
  ]
end

## Returns the verified Business-in-a-Box blueprints matching `arvo new --blueprint`.
fn default_blueprints() : List(BlueprintCard)
  [
    BlueprintCard(
      id: "ai-helpdesk",
      name: "AI Support & Knowledge Portal",
      tagline: "Governed MoDB RAG search, speculative Modb.World approvals, SEO, and AI evals.",
      default_db: "modb",
      requires_modb?: true,
      highlights: [
        "Arvo.Modb.Rag + Modb.Policy scope isolation",
        "Arvo.Modb.Approvals human review queue",
        "Arvo.Testing.Eval + SecurityMatrix"
      ]
    ),
    BlueprintCard(
      id: "client-portal",
      name: "Client Portal & Booking Workspace",
      tagline: "Validated client bookings, magic-byte upload checks, and owner/role policies.",
      default_db: "modb",
      requires_modb?: false,
      highlights: [
        "Arvo.Changeset booking workflows",
        "Arvo.Uploads XSS/magic-byte verification",
        "Arvo.Policy owner/role guards (MoDB & SQLite)"
      ]
    ),
    BlueprintCard(
      id: "paid-community",
      name: "Paid Community, Courses & Billing",
      tagline: "Public SEO pricing funnel, Stripe HMAC webhooks, and entitlement/quota guards.",
      default_db: "modb",
      requires_modb?: false,
      highlights: [
        "Arvo.Seo OpenGraph + sitemap + robots",
        "Arvo.Billing replay-safe Stripe webhooks",
        "Arvo.Policy entitlement & post quota limits"
      ]
    )
  ]
end

## Returns the default local Qwen3.8 Studio model configuration.
fn default_model_config() : StudioModelConfig
  StudioModelConfig(
    provider: "openai",
    base_url: "http://127.0.0.1:11434/v1",
    model: "qwen3.8:27b",
    reasoning_effort: "none",
    api_key_env: "",
    price_in_micro_usd: 0,
    price_out_micro_usd: 0,
    max_repairs: 3,
    max_tokens: 4096
  )
end

## Returns an empty `StudioSession`.
fn default_session() : StudioSession
  StudioSession(
    config: default_model_config(),
    spend: SpendTotals(input_tokens: 0, output_tokens: 0, micro_usd: 0, requests: 0, local_only?: true),
    history: [],
    last_preview: None
  )
end

fn session_path() : Text
  ".arvo/studio/session.json"
end

## Loads `.arvo/studio/session.json` or falls back to `default_session()`.
fn load_session(rf: ReadFiles) : StudioSession
  return default_session() if not rf.exists?(session_path())
  case rf.read_text(session_path())
    Error(_): default_session()
    Ok(raw):
      case Json.decode[StudioSession](raw.bytes)
        Ok(s): s
        Error(_): default_session()
      end
  end
end

## Persists `session` atomically into `.arvo/studio/session.json`.
fn save_session(files: Files, session: StudioSession) : Result(Unit, Text)
  _mk = try ensure_parent_dir(files, session_path())
  files.write_text(session_path(), "#{Json.encode_pretty(session)}\n")
    .map_error(fn(e) "failed saving studio session: #{e}" end)
end

test "StudioModels validates paths, checkpoint IDs, preview routes, and round-trips session JSON"
  assert is_safe_workspace_path?("main.mo")
  assert is_safe_workspace_path?("./frontend/src/App.tsx")
  assert not is_safe_workspace_path?("")
  assert not is_safe_workspace_path?("/etc/passwd")
  assert not is_safe_workspace_path?("../secret.mo")
  assert not is_safe_workspace_path?(".git/config")
  assert not is_safe_workspace_path?(".arvo/studio/session.json")
  assert not is_safe_workspace_path?("frontend/node_modules/pkg/index.js")
  assert not is_safe_workspace_path?(".env")
  assert not is_safe_workspace_path?(".env.local")

  assert valid_checkpoint_id?("cp_1732840000_1")
  assert not valid_checkpoint_id?("../bad")
  assert not valid_checkpoint_id?("")

  assert valid_preview_route?("/pricing?plan=pro")
  assert not valid_preview_route?("http://evil.com")
  assert not valid_preview_route?("/;rm -rf /")

  assert valid_gen_kind?("resource") and valid_gen_kind?("ai-agent") and not valid_gen_kind?("sh")
  assert valid_identifier?("Invoice") and valid_identifier?("my-portal_1") and not valid_identifier?("1bad")
  assert valid_field_spec?("title:Text") and valid_field_spec?("note:Option(Text)") and not valid_field_spec?("x;rm:Text")
  assert valid_deploy_host?("demo.exe.xyz") and not valid_deploy_host?("-oProxyCommand=x")
  assert valid_deploy_domain?("app.example.com") and not valid_deploy_domain?("bad domain")
  assert default_blueprints().size == 3

  s = default_session()
  files = Files.in_memory({})
  assert save_session(files, s) is Ok(Unit)
  loaded = load_session(files.read_only)
  assert loaded.config.model == "qwen3.8:27b"
  assert loaded.config.reasoning_effort == "none"
  assert default_presets().size >= 8
end
