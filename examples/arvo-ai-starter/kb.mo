## Knowledge-base hybrid RAG (`Arvo.Modb.Rag`) and speculative human approvals (`Arvo.Modb.Approvals`).
module Kb
expose NoteRow(..),
kb_schema,
kb_catalog,
rag_config,
access_policy,
publish_note_world,
seed_agent_grant,
stage_note_approval,
list_approvals,
approve_note_world,
reject_note_world,
index_doc,
search_governed
use Arvo.Ai
use Arvo.Modb.Approvals
use Arvo.Modb.Rag
use Json
use Modb
use Modb.Grants
use Modb.Ledger
use Modb.Policy
use Modb.Table
use Modb.Vec
use Modb.World

## Published knowledge-base note persisted under `Modb.Ledger`.
struct NoteRow
  slug: Text
  title: Text
  body: Text
end

fn notes_table() : Table.Table(Text, NoteRow)
  Table.text_key[NoteRow]("kb_notes")
end

## Ledger schema initializing empty notes bucket with reason logging enabled.
fn kb_schema() : Ledger.Schema
  Ledger.schema(1).with_require_reason(true).with_migration(
    Ledger.migration(1, "init kb_notes", fn(tx) Ok(tx) end)
  )
end

## Speculative `Modb.World` catalog registering `note.publish`.
fn kb_catalog() : World.Catalog
  tbl = notes_table()
  World.catalog().with_action(
    "note.publish",
    fn(tx, args)
      slug = (args.text_at("slug") or "").trim
      title = (args.text_at("title") or "").trim
      body = (args.text_at("body") or "").trim
      return Error("slug and title are required") if slug.empty? or title.empty?
      next_tx = try Table.put(tx, tbl, slug, NoteRow(slug: slug, title: title, body: body))
        .map_error(fn(e) e.to_text end)
      Ok((next_tx, Json.Object({"slug": Json.String(slug), "published": Json.Boolean(true)})))
    end
  )
end

## Default 8-dim RAG config suitable for local smoke tests and small embeddings.
fn rag_config(dims: Int) : Rag.RagConfig
  Rag.RagConfig(
    fts_index_name: "ai_starter_fts",
    vec_prefix: "ai_starter_vec",
    dims: dims,
    chunk_size: 256,
    chunk_overlap: 32,
    chunks_table_name: "_arvo_rag_chunks"
  )
end

## Default sensitivity policy exposing `public:*` scopes and withholding `secret:*`.
fn access_policy() : Policy.SensitivityPolicy
  Policy.policy()
    .with_default_clearance(Policy.Internal)
    .with_scope_sensitivity("public:docs", Policy.Public)
    .with_scope_sensitivity("secret:keys", Policy.Secret)
end

## Seeds an agent root grant capable of staging `note.publish` speculative writes.
fn seed_agent_grant(
  files: Files,
  db_path: Text,
  grant_id: Text,
  principal: Text,
  now: Time
) : Result(Unit, Text)
  Ledger.locked(
    files,
    db_path,
    kb_schema(),
    now,
    fn(e) Ledger.to_text(e) end,
    fn(db)
      wm = Ledger.WriteMeta(principal: "admin:system", action: "grant.seed", reason: "init", at: now)
      (_db1, _) = try Grants.issue_root(
        db,
        wm,
        Grants.GrantSpec(
          id: grant_id,
          principal: principal,
          allowed_actions: ["note.publish"],
          max_calls: 25,
          expires_at: now + 24.hours
        )
      ).map_error(fn(e) Grants.to_text(e) end)
      Ok(Unit)
    end
  )
end

## Executes `note.publish` inside isolated speculative world `world_id` without mutating live notes.
fn stage_note_approval(
  files: Files,
  db_path: Text,
  world_id: Text,
  grant_id: Text,
  slug: Text,
  title: Text,
  body: Text,
  reason: Text,
  now: Time
) : Result(Approvals.PendingApproval, Text)
  Approvals.stage_agent_action(
    files,
    db_path,
    kb_schema(),
    kb_catalog(),
    world_id,
    grant_id,
    "note.publish",
    Json.Object({"slug": Json.String(slug), "title": Json.String(title), "body": Json.String(body)}),
    reason,
    900,
    now
  )
end

## Reads all pending approvals and row diffs via `ReadFiles` only.
fn list_approvals(rf: ReadFiles, db_path: Text) : Result(List(Approvals.PendingApproval), Text)
  Approvals.list_pending_approvals(rf, db_path, kb_schema(), kb_catalog())
end

## Lands a staged speculative note approval onto the live ledger.
fn approve_note_world(
  files: Files,
  db_path: Text,
  world_id: Text,
  reviewer: Text,
  now: Time
) : Result(World.LandResult, Text)
  Approvals.approve_and_land(files, db_path, kb_schema(), kb_catalog(), world_id, reviewer, now)
end

## Discards a staged speculative note approval without touching live state.
fn reject_note_world(files: Files, db_path: Text, world_id: Text, now: Time) : Result(Unit, Text)
  Approvals.reject_approval(files, db_path, kb_schema(), world_id, now)
end

## Reads a published note from `kb_notes` via `ReadFiles`.
fn publish_note_world(rf: ReadFiles, db_path: Text, slug: Text) : Result(Option(NoteRow), Text)
  return Ok(None) if not rf.exists?(db_path)
  tbl = notes_table()
  Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) me.to_text end,
    fn(s) Table.get(s, tbl, slug.trim).map_error(fn(te) te.to_text end) end
  )
end

## Embeds & indexes a document into `db_path` via `Arvo.Modb.Rag`.
fn index_doc(
  files: Files,
  db_path: Text,
  net: Network,
  ai_cfg: Ai.AiConfig,
  cfg: Rag.RagConfig,
  doc_id: Text,
  scope: Text,
  title: Text,
  source_uri: Text,
  text: Text
) : Result(List(Rag.RagChunk), Text)
  Rag.index_document(
    files,
    db_path,
    net,
    ai_cfg,
    cfg,
    doc_id,
    scope,
    title,
    source_uri,
    text,
    Json.Object({})
  ).map_error(fn(e) "#{e}" end)
end

## Performs governed hybrid search filtered by `access_policy()`.
fn search_governed(
  rf: ReadFiles,
  db_path: Text,
  cfg: Rag.RagConfig,
  query_text: Text,
  query_vec: Option(List(Float)),
  is_admin: Bool
) : Result(List(Rag.RagHit), Text)
  Rag.retrieve_hybrid_governed(
    rf,
    db_path,
    access_policy(),
    cfg,
    query_text,
    query_vec,
    Vec.default_hybrid_options(10),
    None,
    is_admin
  ).map_error(fn(e) "#{e}" end)
end
