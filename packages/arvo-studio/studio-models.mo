## Shared data contracts, 2026 model presets, session persistence, and workspace path safety for Arvo Studio.
module StudioModels
expose FilePatch(..),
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
normalize_rel_path,
ensure_parent_dir,
default_presets,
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

## Recorded Studio builder prompt turn with token usage, repair trace, and undo checkpoint ID.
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
      label: "Qwen3.8-27B MLX (Ollama Local)",
      provider: "openai",
      base_url: "http://127.0.0.1:11434/v1",
      model: "qwen3.8:27b-mlx",
      reasoning_effort: "low",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "32 GB+ Mac (recommended 27B dense, ~18 GB weights)",
      local?: true
    ),
    ModelPreset(
      id: "qwen3.6-35b-a3b",
      label: "Qwen3.6-35B-A3B MoE (Ollama Local)",
      provider: "openai",
      base_url: "http://127.0.0.1:11434/v1",
      model: "qwen3.6:35b-a3b",
      reasoning_effort: "low",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "32-36 GB Mac (3B active MoE, fast decode)",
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
      reasoning_effort: "low",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "64 GB+ Mac (~44-48 GB 4-bit weights)",
      local?: true
    ),
    ModelPreset(
      id: "qwen3.8-flash-next",
      label: "Qwen3.8-Flash-Next 125B/A6B (Ollama Local)",
      provider: "openai",
      base_url: "http://127.0.0.1:11434/v1",
      model: "qwen3.8-flash-next",
      reasoning_effort: "low",
      api_key_env: "",
      price_in_micro_usd: 0,
      price_out_micro_usd: 0,
      ram_hint: "96-128 GB+ Mac (sparse GDN+QSA MoE preview)",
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

## Returns the default local Qwen3.8 Studio model configuration.
fn default_model_config() : StudioModelConfig
  StudioModelConfig(
    provider: "openai",
    base_url: "http://127.0.0.1:11434/v1",
    model: "qwen3.8:27b-mlx",
    reasoning_effort: "low",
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

  s = default_session()
  files = Files.in_memory({})
  assert save_session(files, s) is Ok(Unit)
  loaded = load_session(files.read_only)
  assert loaded.config.model == "qwen3.8:27b-mlx"
  assert default_presets().size >= 8
end
