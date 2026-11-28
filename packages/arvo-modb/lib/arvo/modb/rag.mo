## Governed Hybrid RAG (BM25/FTS + Vector RRF) built strictly on `Arvo.Modb.Search`,
## `Arvo.Ai.embed_texts`, and `Arvo.Modb.Jobs` over CoW MVCC MoDB storage.
module Arvo.Modb.Rag
expose RagConfig(..),
RagChunk(..),
RagHit(..),
RagError(..),
default_config,
chunk_id_for,
split_chunks,
chunks_table,
tx_index_document,
tx_index_chunks,
index_document,
prepare_reindex_job,
enqueue_reindex,
retrieve_hybrid,
retrieve_hybrid_governed
use Arvo.Ai
use Arvo.Modb.Jobs
use Arvo.Modb.Search
use Http
use Json
use Modb
use Modb.Fts
use Modb.Policy
use Modb.Table
use Modb.Vec

## Configuration for chunking, FTS/vector indexes, and metadata storage table.
struct RagConfig
  fts_index_name: Text
  vec_prefix: Text
  dims: Int
  chunk_size: Int
  chunk_overlap: Int
  chunks_table_name: Text
end

## Persisted source chunk hydrated alongside hybrid search hits.
struct RagChunk
  chunk_id: Text
  doc_id: Text
  chunk_index: Int
  scope: Text
  title: Text
  text: Text
  source_uri: Text
  metadata_json: Text
end

## Hydrated RAG hit combining BM25 + vector RRF scores with chunk text and provenance.
struct RagHit
  chunk_id: Text
  doc_id: Text
  chunk_index: Int
  scope: Text
  title: Text
  text: Text
  source_uri: Text
  score: Float
  fts_rank: Option(Int)
  vec_rank: Option(Int)
  matched_terms: List(Text)
end

## Errors raised by chunk indexing, embedding calls, or MoDB retrieval.
enum RagError
  InvalidInput(message: Text)
  EmbeddingFailed(error: Ai.AiError)
  StoreFailed(message: Text)
end

## Returns a standard `RagConfig` for `dims`-dimensional embeddings (512-char chunks, 64 overlap).
fn default_config(dims: Int) : RagConfig
  eff_dims = if dims < 8: 64 else: dims
  RagConfig(
    fts_index_name: "arvo_rag_fts",
    vec_prefix: "arvo_rag_vec",
    dims: eff_dims,
    chunk_size: 512,
    chunk_overlap: 64,
    chunks_table_name: "_arvo_rag_chunks"
  )
end

## Deterministic chunk key (`<doc_id>#chunk:<idx>`).
fn chunk_id_for(doc_id: Text, idx: Int) : Text
  "#{doc_id}#chunk:#{idx}"
end

## Returns the MoDB `Table` storing hydrated `RagChunk` records.
fn chunks_table(cfg: RagConfig) : Table.Table(Text, RagChunk)
  Table.text_key[RagChunk](cfg.chunks_table_name)
end

## Deterministically splits `text` into bounded overlapping chunks (`chunk_size` > overlap).
fn split_chunks(text: Text, chunk_size: Int, overlap: Int) : List(Text)
  clean = text.trim
  return [] if clean.empty?
  max_sz = if chunk_size < 16: 16 else: chunk_size
  ov = if overlap < 0: 0 else if overlap >= max_sz: max_sz - 1 else: overlap
  chars = clean.chars
  return [clean] if chars.size <= max_sz

  step = max_sz - ov
  var start = 0
  var out = []
  while start < chars.size
    slice = Text.from_chars(chars.drop(start).take(max_sz)).trim
    if not slice.empty?
      out = out.append(slice)
    end
    break if start + max_sz >= chars.size
    start += step
  end
  out
end

fn fit_embedding(vec: List(Float), chunk_text: Text, dims: Int) : List(Float)
  if vec.empty?
    return Vec.text_sketch_embedding(chunk_text, dims)
  end
  if vec.size == dims
    return vec
  end
  if vec.size > dims
    return vec.take(dims)
  end
  var padded = vec
  while padded.size < dims
    padded = padded.append(0.0)
  end
  padded
end

## Indexes pre-split chunk `(text, embedding)` pairs atomically into `_arvo_rag_chunks`, FTS, and Vec.
fn tx_index_chunks(
  tx: Modb.WriteTx,
  cfg: RagConfig,
  doc_id: Text,
  scope: Text,
  title: Text,
  source_uri: Text,
  chunks: List((Text, List(Float))),
  metadata: Json
) : Result((Modb.WriteTx, List(RagChunk)), Text)
  clean_doc = doc_id.trim
  clean_scope = if scope.trim.empty?: "global" else: scope.trim
  return Error("doc_id is required") if clean_doc.empty?
  tbl = chunks_table(cfg)
  fidx = Fts.index(cfg.fts_index_name)
  vidx = Vec.index(cfg.vec_prefix, cfg.dims)
  meta_str = metadata.to_text

  var cur_tx = tx
  var stored = []
  var idx = 0
  for pair in chunks
    chunk_text = pair.0.trim
    if chunk_text.empty?
      idx += 1
      continue
    end
    cid = chunk_id_for(clean_doc, idx)
    row = RagChunk(
      chunk_id: cid,
      doc_id: clean_doc,
      chunk_index: idx,
      scope: clean_scope,
      title: title,
      text: chunk_text,
      source_uri: source_uri,
      metadata_json: meta_str
    )
    cur_tx = try Table.put(cur_tx, tbl, cid, row).map_error(fn(e) "#{e}" end)
    emb = fit_embedding(pair.1, chunk_text, cfg.dims)
    sdoc = Search.IndexedDocument(
      doc_id: cid,
      scope: clean_scope,
      fields: [
        Fts.FieldInput(name: "title", text: title, weight: 3),
        Fts.FieldInput(name: "body", text: chunk_text, weight: 1)
      ],
      embedding: Some(emb)
    )
    cur_tx = try Search.tx_upsert_doc(cur_tx, fidx, Some(vidx), sdoc).map_error(fn(e) "#{e}" end)
    stored = stored.append(row)
    idx += 1
  end
  Ok((cur_tx, stored))
end

## Splits `text` into chunks inside `tx` and indexes each chunk (using `embedding` or deterministic sketch fallback).
fn tx_index_document(
  tx: Modb.WriteTx,
  cfg: RagConfig,
  doc_id: Text,
  scope: Text,
  title: Text,
  source_uri: Text,
  text: Text,
  embedding: List(Float),
  metadata: Json
) : Result((Modb.WriteTx, List(RagChunk)), Text)
  pieces = split_chunks(text, cfg.chunk_size, cfg.chunk_overlap)
  return Error("document text must not be empty") if pieces.empty?
  paired = pieces.map(fn(piece) (piece, embedding) end)
  tx_index_chunks(tx, cfg, doc_id, scope, title, source_uri, paired, metadata)
end

## Embeds all chunks of `text` via `Arvo.Ai.embed_texts` before transactionally committing into MoDB.
## Uses `Network` strictly outside MoDB lock callbacks (zero closure capture).
fn index_document(
  files: Files,
  db_path: Text,
  net: Network,
  ai_cfg: Ai.AiConfig,
  cfg: RagConfig,
  doc_id: Text,
  scope: Text,
  title: Text,
  source_uri: Text,
  text: Text,
  metadata: Json
) : Result(List(RagChunk), RagError)
  pieces = split_chunks(text, cfg.chunk_size, cfg.chunk_overlap)
  if pieces.empty?
    return Error(InvalidInput(message: "document text must not be empty"))
  end
  (vecs, _usage) = try Ai.embed_texts(ai_cfg, pieces, net).map_error(
    fn(e) EmbeddingFailed(error: e) end
  )
  var paired = []
  var i = 0
  while i < pieces.size
    p = pieces.get(i) or ""
    v = vecs.get(i) or []
    paired = paired.append((p, v))
    i += 1
  end
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) StoreFailed(message: "#{me}") end,
    fn(s)
      tx0 = Modb.begin_write(s)
      (tx1, stored) = try tx_index_chunks(
        tx0,
        cfg,
        doc_id,
        scope,
        title,
        source_uri,
        paired,
        metadata
      ).map_error(fn(e) StoreFailed(message: e) end)
      _next_s = try Modb.commit(tx1).map_error(fn(ce) StoreFailed(message: "#{ce}") end)
      Ok(stored)
    end
  )
end

## Builds a capability-free `Jobs.JobRecord` for `arvo.rag.reindex` outside any `Modb` write closure.
fn prepare_reindex_job(
  rng: SecureRandom,
  clock: Clock,
  doc_id: Text,
  scope: Text,
  source_uri: Text
) : Jobs.JobRecord
  payload = Json.Object({
    "doc_id": Json.String(doc_id),
    "scope": Json.String(scope),
    "source_uri": Json.String(source_uri)
  })
  Jobs.prepare(rng, clock, "arvo.rag.reindex", payload)
end

## Persists a prepared `arvo.rag.reindex` job inside an open `Modb.WriteTx`.
fn enqueue_reindex(
  tx: Modb.WriteTx,
  job: Jobs.JobRecord
) : Result((Modb.WriteTx, Text), Table.TableError)
  Jobs.tx_put(tx, job)
end

fn hydrate_hits(
  rf: ReadFiles,
  db_path: Text,
  cfg: RagConfig,
  raw_hits: List(Vec.HybridHit)
) : Result(List(RagHit), RagError)
  return Ok([]) if raw_hits.empty? or not rf.exists?(db_path)
  tbl = chunks_table(cfg)
  Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) StoreFailed(message: "#{me}") end,
    fn(s)
      var out = []
      for h in raw_hits
        maybe_chunk = try Table.get(s, tbl, h.doc_id).map_error(
          fn(te) StoreFailed(message: "#{te}") end
        )
        chunk_doc = case maybe_chunk
          Some(c): c
          None: RagChunk(
            chunk_id: h.doc_id,
            doc_id: h.doc_id,
            chunk_index: 0,
            scope: h.scope,
            title: "",
            text: "",
            source_uri: "",
            metadata_json: "{}"
          )
        end
        out = out.append(
          RagHit(
            chunk_id: h.doc_id,
            doc_id: chunk_doc.doc_id,
            chunk_index: chunk_doc.chunk_index,
            scope: h.scope,
            title: chunk_doc.title,
            text: chunk_doc.text,
            source_uri: chunk_doc.source_uri,
            score: h.score,
            fts_rank: h.fts_rank,
            vec_rank: h.vec_rank,
            matched_terms: h.matched_terms
          )
        )
      end
      Ok(out)
    end
  )
end

## Performs read-only hybrid (FTS + Vec RRF) retrieval and hydrates full `RagChunk` context.
fn retrieve_hybrid(
  rf: ReadFiles,
  db_path: Text,
  cfg: RagConfig,
  query_text: Text,
  query_vec: Option(List(Float)),
  opts: Vec.HybridOptions
) : Result(List(RagHit), RagError)
  fidx = Fts.index(cfg.fts_index_name)
  vidx = Vec.index(cfg.vec_prefix, cfg.dims)
  res = try Search.query_hybrid(rf, db_path, fidx, vidx, query_text, query_vec, opts).map_error(
    fn(e) StoreFailed(message: "#{e}") end
  )
  hydrate_hits(rf, db_path, cfg, res.hits)
end

## Performs ACL-governed read-only hybrid RAG retrieval filtered by `Modb.Policy.SensitivityPolicy`.
fn retrieve_hybrid_governed(
  rf: ReadFiles,
  db_path: Text,
  policy: Policy.SensitivityPolicy,
  cfg: RagConfig,
  query_text: Text,
  query_vec: Option(List(Float)),
  opts: Vec.HybridOptions,
  grant_id_opt: Option(Text),
  is_admin: Bool
) : Result(List(RagHit), RagError)
  fidx = Fts.index(cfg.fts_index_name)
  vidx = Vec.index(cfg.vec_prefix, cfg.dims)
  res = try Search.query_hybrid_governed(
    rf,
    db_path,
    policy,
    fidx,
    vidx,
    query_text,
    query_vec,
    opts,
    grant_id_opt,
    is_admin
  ).map_error(fn(e) StoreFailed(message: "#{e}") end)
  hydrate_hits(rf, db_path, cfg, res.hits)
end

test "Arvo.Modb.Rag indexes chunked docs via Ai.embed_texts, enqueues reindex jobs, and enforces governed retrieval"
  assert split_chunks("", 50, 10).empty?
  parts = split_chunks(
    "Arvo compiles single binary web applications with zero Node runtime and transactional MoDB worlds for AI agents.",
    40,
    8
  )
  assert parts.size >= 3

  files = Files.in_memory({})
  rf = files.read_only
  path = "rag.modb"
  rng = SecureRandom.seeded(9)
  t0 = Time.parse("2026-11-28T04:00:00Z") or stop "t0"
  c0 = Clock.fixed(t0)

  ai_cfg = Ai.default_config(
    Ai.OpenAi(api_key: "sk-test", base_url: None),
    "text-embedding-3-small"
  )
  emb_payload = Json.Object({
    "object": Json.String("list"),
    "model": Json.String("text-embedding-3-small"),
    "data": Json.Array([
      Json.Object({
        "index": Json.int(0),
        "embedding": Json.Array(
          [0.9, 0.1, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0].map(fn(f) Json.float(f) or Json.Null end)
        )
      })
    ]),
    "usage": Json.Object({"prompt_tokens": Json.int(12), "total_tokens": Json.int(12)})
  }).to_text
  net = Network.fake_scripted([
    (
      "POST",
      "https://api.openai.com/v1/embeddings",
      [Network.Respond(response: Http.Response(status: 200, headers: [], body: emb_payload.bytes))]
    )
  ]).allow_hosts(["api.openai.com"])

  cfg = RagConfig(
    fts_index_name: "arvo_rag_fts",
    vec_prefix: "arvo_rag_vec",
    dims: 8,
    chunk_size: 200,
    chunk_overlap: 32,
    chunks_table_name: "_arvo_rag_chunks"
  )
  idx_res = index_document(
    files,
    path,
    net,
    ai_cfg,
    cfg,
    "doc-pub-1",
    "org:acme",
    "Runbook Backup Guide",
    "docs/backup.md",
    "Streaming backup verification restores point-in-time snapshots cleanly.",
    Json.Object({"tag": Json.String("ops")})
  )
  assert idx_res is Ok(stored)
  assert stored.size == 1

  reindex_job = prepare_reindex_job(rng, c0, "doc-pub-1", "org:acme", "docs/backup.md")
  assert Modb.with_exclusive_lock(
    files,
    path,
    fn(me) "#{me}" end,
    fn(s)
      tx0 = Modb.begin_write(s)
      sec_vec = [0.85, 0.15, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
      (tx1, _sec_rows) = try tx_index_document(
        tx0,
        cfg,
        "doc-sec-1",
        "vault:secret",
        "Private Vault Keys",
        "vault/keys.md",
        "Backup master encryption keys never leave the HSM.",
        sec_vec,
        Json.Object({})
      )
      (tx2, _job_id) = try enqueue_reindex(tx1, reindex_job).map_error(fn(te) "#{te}" end)
      Modb.commit(tx2).map_error(fn(ce) "#{ce}" end)
    end
  ) is
    Ok(_)

  q_vec = [0.9, 0.1, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
  all_hits = case retrieve_hybrid(rf, path, cfg, "backup", Some(q_vec), Vec.default_hybrid_options(10))
    Ok(hs): hs
    Error(_): stop "expected retrieve_hybrid Ok"
  end
  assert all_hits.size == 2

  pol = Policy.policy()
    .with_default_clearance(Policy.Internal)
    .with_scope_sensitivity("org:acme", Policy.Public)
    .with_scope_sensitivity("vault:secret", Policy.Secret)
  gov_hits = case retrieve_hybrid_governed(
    rf,
    path,
    pol,
    cfg,
    "backup",
    Some(q_vec),
    Vec.default_hybrid_options(10),
    None,
    false
  )
    Ok(hs): hs
    Error(_): stop "expected governed Ok"
  end
  assert gov_hits.size == 1
  first_hit = gov_hits.first or stop "expected governed hit"
  assert first_hit.doc_id == "doc-pub-1"
  assert first_hit.title == "Runbook Backup Guide"
  assert first_hit.text.contains?("snapshots")
end
