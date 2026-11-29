## `arvo studio` local-first app builder supervisor launching Arvo Studio on `127.0.0.1`
## with static asset sync (and optional `--vite` HMR) over the target application directory.
module StudioCmd
expose StudioArgs(..),
StudioPlan(..),
studio_usage,
parse_studio_args,
build_studio_plan,
build_studio_script,
run_studio
use Command
use Config
use DevCmd

## Parsed CLI options for `arvo studio`.
struct StudioArgs
  port: Int
  vite?: Bool
  vite_port: Int
  dry_run?: Bool
  emit_script?: Bool
  help?: Bool
end

## Resolved command plan emitted by `--dry-run` and executed live.
struct StudioPlan
  app_dir: Text
  entry: Text
  arvo_root: Text
  studio_url: Text
  vite_enabled?: Bool
  vite_url: Option(Text)
  backend_cmd: Text
  vite_cmd: Option(Text)
end

## Usage text for `arvo studio`.
fn studio_usage() : Text
  """
    usage: arvo studio [--app DIR] [--port 4170] [--vite] [--vite-port 5174] [--dry-run] [--emit-script]

    Starts the local-first Arvo Studio workspace on 127.0.0.1 for the target app,
    wiring model presets (2026 Qwen / US-ZDR / Anthropic / Offline Mock), atomic
    checkpoints, `arvo verify` Launch Readiness tiles, and live MoBrowse previews.

    Flags:
      --app DIR          Target application subdirectory (default: `.`)
      --port PORT        Studio HTTP port (default: 4170)
      --vite             Enable Vite HMR for developing Arvo Studio's frontend
      --vite-port PORT   Studio Vite HMR port when `--vite` is set (default: 5174)
      --dry-run          Print resolved StudioPlan JSON without launching processes
      --emit-script      Print POSIX supervisor shell script for host execution
      -h, --help         Show this help
    """
end

fn need_val(args: List(Text), idx: Int, flag: Text) : Result(Text, Text)
  v = args.get(idx + 1) or ""
  if v.empty? or v.starts_with?("-")
    Error("`#{flag}` requires a value. Run `arvo studio --help`.")
  else
    Ok(v)
  end
end

fn valid_port?(p: Int) : Bool
  p >= 1 and p <= 65535
end

## Parses arguments after `arvo studio`.
fn parse_studio_args(rest: List(Text)) : Result(StudioArgs, Text)
  var port = 4170
  var vite? = false
  var vite_port = 5174
  var dry_run? = false
  var emit_script? = false
  var i = 0
  while i < rest.size
    a = rest.get(i) or ""
    if a == "--help" or a == "-h"
      return Ok(
        StudioArgs(
          port: port,
          vite?: vite?,
          vite_port: vite_port,
          dry_run?: dry_run?,
          emit_script?: emit_script?,
          help?: true
        )
      )
    else if a == "--vite"
      vite? = true
    else if a == "--dry-run"
      dry_run? = true
    else if a == "--emit-script"
      emit_script? = true
    else if a == "--port"
      raw = try need_val(rest, i, "--port")
      parsed = try raw.to_int.or_fail("invalid --port '#{raw}' (expected 1..65535)")
      if not valid_port?(parsed)
        return Error("--port must be between 1 and 65535, got #{parsed}")
      end
      port = parsed
      i += 1
    else if a == "--vite-port"
      raw = try need_val(rest, i, "--vite-port")
      parsed = try raw.to_int.or_fail("invalid --vite-port '#{raw}' (expected 1..65535)")
      if not valid_port?(parsed)
        return Error("--vite-port must be between 1 and 65535, got #{parsed}")
      end
      vite_port = parsed
      i += 1
    else
      return Error("unknown flag '#{a}' for `arvo studio`. Run `arvo studio --help`.")
    end
    i += 1
  end
  if vite? and port == vite_port
    return Error("--port and --vite-port cannot be equal (#{port})")
  end
  Ok(
    StudioArgs(
      port: port,
      vite?: vite?,
      vite_port: vite_port,
      dry_run?: dry_run?,
      emit_script?: emit_script?,
      help?: false
    )
  )
end

fn non_empty_env(env: Env, name: Text, fallback: Text) : Text
  case env.get(name)
    Some(v) if not v.trim.empty?: v.trim
    Some(_) | None: fallback
  end
end

## Resolves Studio server commands, ports, and `ARVO_ROOT` paths.
fn build_studio_plan(app_dir: Text, sargs: StudioArgs, cfg: Config.ArvoConfig, env: Env) : StudioPlan
  arvo_root = non_empty_env(env, "ARVO_ROOT", ".")
  studio_url = "http://127.0.0.1:#{sargs.port}"
  vite_url = if sargs.vite?: Some("http://127.0.0.1:#{sargs.vite_port}") else: None
  backend_cmd = "mo serve --bind 127.0.0.1 --port #{sargs.port} --data . --unconfined #{DevCmd.shell_quote(
    "#{arvo_root}/packages/arvo-studio/main.mo"
  )}"
  vite_cmd = if sargs.vite?
    Some(
      "npm --prefix #{DevCmd.shell_quote("#{arvo_root}/packages/arvo-studio/frontend")} run dev -- --host 127.0.0.1 --port #{sargs
        .vite_port}"
    )
  else
    None
  end
  StudioPlan(
    app_dir: app_dir,
    entry: cfg.entry,
    arvo_root: arvo_root,
    studio_url: studio_url,
    vite_enabled?: sargs.vite?,
    vite_url: vite_url,
    backend_cmd: backend_cmd,
    vite_cmd: vite_cmd
  )
end

## Emits the POSIX shell supervisor script syncing Studio assets and launching `mo serve`.
fn build_studio_script(plan: StudioPlan) : Text
  qroot = DevCmd.shell_quote(plan.arvo_root)
  header = """
    ARVO_ROOT=${ARVO_ROOT:-#{qroot}}
    MO_BIN=${MO_BIN:-mo}
    case "$MO_BIN" in
      */*) PATH="$(dirname -- "$MO_BIN"):$ARVO_ROOT/bin:$HOME/.local/bin:$PATH" ;;
      *) PATH="$ARVO_ROOT/bin:$HOME/.local/bin:$PATH" ;;
    esac
    MODB_PATH="${MODB_PATH:-}"
    MOBROWSE_PATH="${MOBROWSE_PATH:-}"
    export ARVO_ROOT MO_BIN PATH MODB_PATH MOBROWSE_PATH
    export ARVO_STUDIO_APP_NAME="${ARVO_STUDIO_APP_NAME:-$(basename -- "$(pwd)")}"
    STUDIO_ROOT="$ARVO_ROOT/packages/arvo-studio"
    STUDIO_SRC="$STUDIO_ROOT/public"
    STUDIO_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/arvo/studio-public-v0.7.2"
    if [ ! -f "$STUDIO_SRC/manifest.json" ] && [ -f "$STUDIO_ROOT/frontend/package.json" ]; then
      if [ -w "$STUDIO_ROOT" ]; then
        npm --prefix "$STUDIO_ROOT/frontend" install --no-audit --no-fund >/dev/null
        npm --prefix "$STUDIO_ROOT/frontend" run build >/dev/null
      elif [ -f "$STUDIO_CACHE/manifest.json" ]; then
        STUDIO_SRC="$STUDIO_CACHE"
      else
        mkdir -p .arvo/studio/fe-work
        rm -rf .arvo/studio/fe-work/frontend
        cp -R "$STUDIO_ROOT/frontend" .arvo/studio/fe-work/frontend
        npm --prefix .arvo/studio/fe-work/frontend install --no-audit --no-fund >/dev/null
        npm --prefix .arvo/studio/fe-work/frontend run build >/dev/null
        mkdir -p "$STUDIO_CACHE" .arvo/studio/public
        cp -R .arvo/studio/fe-work/public/. "$STUDIO_CACHE/" 2>/dev/null || true
        cp -R .arvo/studio/fe-work/public/. .arvo/studio/public/
      fi
    fi
    if [ -f "$STUDIO_SRC/manifest.json" ]; then
      rm -rf .arvo/studio/public
      mkdir -p .arvo/studio/public
      cp -R "$STUDIO_SRC"/. .arvo/studio/public/
    fi
    """
  port_str = plan.studio_url.split(":").last or "4170"
  runner_setup = """
    RUNNER_PID=""
    SERVE_PID=""
    VITE_PID=""
    cleanup() {
      trap - INT TERM EXIT
      for _pid in "$SERVE_PID" "$VITE_PID" "$RUNNER_PID"; do
        if [ -n "$_pid" ]; then
          kill -TERM "$_pid" 2>/dev/null || true
        fi
      done
      for _w in 1 2 3 4 5 6; do
        _alive=0
        for _pid in "$SERVE_PID" "$VITE_PID" "$RUNNER_PID"; do
          if [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null; then
            _alive=1
          fi
        done
        [ "$_alive" = "0" ] && break
        sleep 0.1
      done
      for _pid in "$SERVE_PID" "$VITE_PID" "$RUNNER_PID"; do
        if [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null; then
          kill -KILL "$_pid" 2>/dev/null || true
        fi
      done
      wait 2>/dev/null || true
    }
    on_signal() {
      cleanup
      exit 130
    }
    trap on_signal INT TERM
    trap cleanup EXIT
    if command -v python3 >/dev/null 2>&1 && [ -f "$STUDIO_ROOT/studio_runner.py" ]; then
      ARVO_STUDIO_RUNNER_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
      export ARVO_STUDIO_RUNNER_TOKEN
      rm -f .arvo/studio/runner.json
      python3 "$STUDIO_ROOT/studio_runner.py" --cwd "$(pwd)" --arvo-root "$ARVO_ROOT" --mo-bin "$MO_BIN" --ready-file .arvo/studio/runner.json &
      RUNNER_PID=$!
      for _ri in $(seq 1 40); do
        if [ -f .arvo/studio/runner.json ]; then
          break
        fi
        sleep 0.1
      done
      if [ -f .arvo/studio/runner.json ]; then
        ARVO_STUDIO_RUNNER_URL="$(python3 -c 'import json; print(json.load(open(".arvo/studio/runner.json"))["url"])')"
        export ARVO_STUDIO_RUNNER_URL
      fi
    fi
    """
  serve_block = """
    "$MO_BIN" serve --bind 127.0.0.1 --port #{port_str} --data . --unconfined "$STUDIO_ROOT/main.mo" &
    SERVE_PID=$!
    wait "$SERVE_PID"
    """
  case plan.vite_cmd
    Some(vcmd):
      vurl = plan.vite_url or "http://127.0.0.1:5174"
      """
        #{header}
        #{runner_setup}
        export VITE_DEV_URL=#{DevCmd.shell_quote(vurl)}
        #{vcmd} &
        VITE_PID=$!
        #{serve_block}
        """
    None:
      "#{header}\n#{runner_setup}\n#{serve_block}\n"
  end
end

## Executes `arvo studio`, printing `--dry-run` plan JSON, `--emit-script`, or launching live.
fn run_studio(
  app_dir: Text,
  sargs: StudioArgs,
  app_files: Files,
  cmd: Command,
  env: Env,
  console: Console
) : Int
  if sargs.help?
    console.print(studio_usage())
    return 0
  end

  cfg = case Config.load(app_files.read_only)
    Ok(c): c
    Error(e):
      console.error("arvo studio: #{e}")
      return 1
  end

  if not app_files.read_only.exists?(cfg.entry)
    console.error("arvo studio: entry file '#{cfg.entry}' does not exist under '#{app_dir}'")
    return 1
  end

  plan = build_studio_plan(app_dir, sargs, cfg, env)
  if sargs.dry_run?
    console.print(plan.to_json.to_text)
    return 0
  end

  script = build_studio_script(plan)
  if sargs.emit_script?
    console.print(script)
    return 0
  end

  console.print("Arvo Studio v0.2 (Arvo v0.7.2)")
  console.print("  App Dir: #{app_dir} (#{cfg.entry})")
  console.print("  Studio:  #{plan.studio_url}")
  if plan.vite_url is Some(vu)
    console.print("  Vite:    #{vu}")
  end

  scoped_cmd = if app_dir == ".": cmd else: cmd.within(app_dir)
  case scoped_cmd.run("sh", ["-c", script], 3600.seconds)
    Ok(out):
      if not out.stdout.trim.empty?
        console.print(out.stdout.trim)
      end
      if not out.stderr.trim.empty?
        console.error(out.stderr.trim)
      end
      out.status
    Error(e):
      console.error("arvo studio: failed starting supervisor: #{e}")
      1
  end
end

test "StudioCmd parses flags, emits plan and supervisor scripts, and handles --dry-run"
  assert parse_studio_args(["--help"]) is Ok(h) and h.help?
  assert parse_studio_args(["--port", "4180", "--vite", "--vite-port", "5180", "--dry-run"]) is Ok(sa) and
    sa.port == 4180 and
    sa.vite? and
    sa.vite_port == 5180 and
    sa.dry_run?
  assert parse_studio_args(["--port", "0"]) is Error(_)
  assert parse_studio_args(["--port", "4170", "--vite", "--vite-port", "4170"]) is Error(_)
  assert parse_studio_args(["--bogus"]) is Error(_)

  files = Files.in_memory({
    "arvo.toml": "[app]\nentry = \"main.mo\"\n",
    "main.mo": "module Main\n"
  })
  c_dry = Console.fake()
  assert parse_studio_args(["--dry-run"]) is Ok(parsed)
  assert run_studio(
    "examples/demo",
    parsed,
    files,
    Command.fake(Command.replies([])),
    Env.of({"ARVO_ROOT": "/opt/arvo"}),
    c_dry
  ) ==
    0
  dry_out = c_dry.printed.first or ""
  assert dry_out.contains?("\"studio_url\":\"http://127.0.0.1:4170\"")
  assert dry_out.contains?("/opt/arvo/packages/arvo-studio/main.mo")

  assert parse_studio_args(["--vite", "--emit-script"]) is Ok(emit_vite)
  c_emit = Console.fake()
  assert run_studio(
    "examples/demo",
    emit_vite,
    files,
    Command.fake(Command.replies([])),
    Env.of({"ARVO_ROOT": "/opt/arvo"}),
    c_emit
  ) ==
    0
  emitted = c_emit.printed.first or ""
  assert emitted.contains?("VITE_DEV_URL") and emitted.contains?("trap on_signal INT TERM") and
    emitted.contains?("kill -KILL") and
    emitted.contains?("studio_runner.py") and
    emitted.contains?("ARVO_STUDIO_RUNNER_TOKEN") and
    emitted.contains?("studio-public-v0.7.2") and
    emitted.contains?("MODB_PATH") and
    emitted.contains?("MOBROWSE_PATH") and
    emitted.contains?("--unconfined")
end
