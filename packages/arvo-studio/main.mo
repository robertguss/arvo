## Single-binary local Arvo Studio v0.1 HTTP + Inertia v2 + Vite/shadcn workspace server.
module Main
use Arvo.WebTest
use Command
use Json
use Routes
use StudioModels

api
  port 4170
  static "/assets" from ".arvo/studio/public/assets"
  static "/evidence" from ".arvo/evidence"

  get "/" Routes.home
  get "/healthz" Routes.healthz
  get "/api/studio/state" Routes.get_state
  get "/api/studio/file" Routes.get_file
  post "/api/studio/file" Routes.save_file
  post "/api/studio/config" Routes.save_config
  post "/api/studio/prompt" Routes.post_prompt
  post "/api/studio/verify" Routes.post_verify
  post "/api/studio/preview" Routes.post_preview
  post "/api/studio/restore" Routes.post_restore
  get "/api/studio/dossier" Routes.get_dossier

  status StudioModels.BadRequest(_) = 400
  status StudioModels.Forbidden(_) = 403
  status StudioModels.MissingPath(_) = 404
  status StudioModels.ServerError(_) = 500
end

## Supports `mo run main.mo --arvo-contracts` for typed TypeScript generation.
fn main(args: Args, console: Console) : Int
  if args.list.contains?("--arvo-contracts")
    console.print(Json.encode(Routes.contracts()))
    0
  else
    console.print("Start Arvo Studio with: arvo studio --app .")
    0
  end
end

test "Arvo Studio API serves Inertia UI, enforces path safety, edits via prompt, and restores checkpoints"
  orig_main = "module Main\nfn ok() : Int\n  1\nend\n"
  files = Files.in_memory({
    "arvo.toml": "[app]\nname = \"demo-app\"\nentry = \"main.mo\"\n",
    "main.mo": orig_main,
    ".env": "SECRET=never_read\n",
    ".arvo/studio/public/manifest.json": "{\"src/main.tsx\":{\"file\":\"assets/studio.js\",\"css\":[\"assets/studio.css\"]}}",
    ".arvo/studio/public/assets/studio.js": "console.log('studio');",
    ".arvo/studio/public/assets/studio.css": "body{margin:0}"
  })
  t0 = Time.parse("2026-11-29T00:00:00Z") or stop "t0"
  clock = Clock.fixed(t0)
  env = Env.of({})
  cmd = Command.fake(
    Command.replies([
      (Command.spec("mo", ["check", "main.mo"]), Command.ok_output("")),
      (
        Command.spec("mo", ["test", "--json", "main.mo"]),
        Command.ok_output("{\"record\":\"totals\",\"passed\":2,\"failed\":0,\"stopped\":0,\"errors\":0}\n")
      ),
      (
        Command.spec("arvo", ["verify", "--tier", "fast"]),
        Command.ok_output("Arvo Verify [tier=fast] => PASS\n")
      )
    ])
  )
  net = Network.fake({})

  app = ApiTest.start(Main, files, cmd, net, clock, env)
  guest = WebTest.with_header(WebTest.start(), "Host", "127.0.0.1:4170")

  # 1. Contracts CLI and Inertia Home + Healthz + State
  c_out = Console.fake()
  assert main(Args.of(["--arvo-contracts"]), c_out) == 0
  assert (c_out.printed.first or "").contains?("\"component\":\"Studio\"")

  home_res = WebTest.get(guest, app, "/").1
  assert home_res.status == 200 and home_res.text.contains?("Studio") and
    home_res.text.contains?("assets/studio.js")

  hz_res = WebTest.get(guest, app, "/healthz").1
  assert hz_res.status == 200 and hz_res.text.contains?("\"status\":\"ok\"")

  st_res = WebTest.get(guest, app, "/api/studio/state").1
  assert st_res.status == 200 and st_res.text.contains?("\"app_name\":\"demo-app\"") and
    st_res.text.contains?("Core Logic & Security")

  # 2. Path traversal and secret guard
  bad_get = WebTest.get(guest, app, "/api/studio/file?path=.env").1
  assert bad_get.status == 403
  bad_trav = WebTest.get(guest, app, "/api/studio/file?path=../secret.mo").1
  assert bad_trav.status == 403

  # 3. Config switch to offline mock & save
  cfg_in = StudioModels.SaveConfigInput(
    provider: "mock",
    base_url: "mock://local",
    model: "arvo-studio-mock",
    reasoning_effort: None,
    api_key_env: None,
    price_in_micro_usd: None,
    price_out_micro_usd: None,
    max_repairs: Some(2),
    max_tokens: None
  )
  cfg_res = WebTest.post_json(guest, app, "/api/studio/config", cfg_in).1
  assert cfg_res.status == 200 and cfg_res.text.contains?("\"provider\":\"mock\"")

  # 4. Prompt turn applies verified edit + creates reversible checkpoint
  p_res = WebTest.post_json(
    guest,
    app,
    "/api/studio/prompt",
    StudioModels.PromptInput(prompt: "Add studio greeting", target_files: Some(["main.mo"]))
  ).1
  assert p_res.status == 200 and p_res.text.contains?("\"passed?\":true")
  assert Json.parse(p_res.text) is Ok(p_doc)
  cp_id = p_doc.text_at("turn.checkpoint_id") or stop "cp_id"
  assert files.read_text("main.mo") is Ok(edited_txt) and
    edited_txt.contains?("# arvo-studio: Add studio greeting")

  # 5. Manual file save & restore checkpoint back to orig_main
  sv_res = WebTest.post_json(
    guest,
    app,
    "/api/studio/file",
    StudioModels.SaveFileInput(path: "notes.txt", content: "draft", label: None)
  ).1
  assert sv_res.status == 200 and files.exists?("notes.txt")
  assert Json.parse(sv_res.text) is Ok(sv_doc)
  cp_notes = sv_doc.text_at("checkpoint.id") or stop "cp_notes"
  rst_notes = WebTest.post_json(
    guest,
    app,
    "/api/studio/restore",
    StudioModels.RestoreInput(checkpoint_id: cp_notes)
  ).1
  assert rst_notes.status == 200 and not files.exists?("notes.txt")

  rst_main = WebTest.post_json(
    guest,
    app,
    "/api/studio/restore",
    StudioModels.RestoreInput(checkpoint_id: cp_id)
  ).1
  assert rst_main.status == 200 and files.read_text("main.mo") == Ok(orig_main)

  # 6. Verify tier endpoint
  v_res = WebTest.post_json(
    guest,
    app,
    "/api/studio/verify",
    StudioModels.VerifyInput(tier: "fast")
  ).1
  assert v_res.status == 200 and v_res.text.contains?("\"tier\":\"fast\"")
end
