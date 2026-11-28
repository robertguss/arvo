## MoDB-backed durable grounded conversation threads (`_arvo_threads` + `_arvo_thread_messages`)
## storing sequenced messages, RAG `Citation` provenance, and cumulative `Ai.Usage` cost totals.
module Arvo.Modb.Threads
expose threads_table,
messages_table,
citations_from_rag_hits,
create_thread,
get_thread,
list_threads_for_actor,
append_message,
list_messages
use Arvo.Ai
use Arvo.Id
use Arvo.Modb.Jobs
use Arvo.Modb.Rag
use Arvo.Threads
use Modb
use Modb.Errors
use Modb.Table

fn threads_by_actor() : Table.Index(Text, Threads.ThreadRecord, Text)
  Table.text_index[Text, Threads.ThreadRecord]("_arvo_threads_by_actor", fn(t) t.actor_id end)
end

fn messages_by_thread() : Table.Index(Text, Threads.ThreadMessage, Text)
  Table.text_index[Text, Threads.ThreadMessage](
    "_arvo_thread_msgs_by_thread",
    fn(m) m.thread_id end
  )
end

## Layer 2 `Modb.Table` storing thread metadata keyed by `thread_id`.
fn threads_table() : Table.Table(Text, Threads.ThreadRecord)
  Table.text_key[Threads.ThreadRecord]("_arvo_threads").with_index(threads_by_actor())
end

## Layer 2 `Modb.Table` storing sequenced messages keyed by `<thread_id>:<seq>`.
fn messages_table() : Table.Table(Text, Threads.ThreadMessage)
  Table.text_key[Threads.ThreadMessage]("_arvo_thread_messages").with_index(messages_by_thread())
end

fn pad_seq(seq: Int) : Text
  raw = "#{seq}"
  if raw.byte_count < 6: "#{"0".repeat(6 - raw.byte_count)}#{raw}" else: raw
end

fn msg_key(thread_id: Text, seq: Int) : Text
  "#{thread_id}:#{pad_seq(seq)}"
end

fn not_found_table?(err: Table.TableError) : Bool
  err is Table.Storage(Errors.Io(NotFound(path: _)))
end

fn clip_excerpt(raw: Text) : Text
  trimmed = raw.trim
  if trimmed.chars.size > 280: "#{Text.from_chars(trimmed.chars.take(280))}..." else: trimmed
end

## Projects `Arvo.Modb.Rag.RagHit` results into grounded `Arvo.Threads.Citation` records.
fn citations_from_rag_hits(hits: List(Rag.RagHit)) : List(Threads.Citation)
  hits.map(fn(h)
    Threads.Citation(
      chunk_id: h.chunk_id,
      doc_id: h.doc_id,
      title: h.title,
      source_uri: h.source_uri,
      excerpt: clip_excerpt(h.text),
      score: h.score
    )
  end)
end

## Creates a new durable conversation thread in `db_path`.
fn create_thread(
  files: Files,
  db_path: Text,
  rng: SecureRandom,
  clock: Clock,
  actor_id: Text,
  title: Text,
  system_prompt: Option(Text)
) : Result(Threads.ThreadRecord, Text)
  tid = "thr_#{Id.ulid(rng, clock)}"
  now_iso = Jobs.format_utc_iso(clock.now)
  rec = Threads.new_thread(tid, actor_id, title, system_prompt, now_iso)
  ttbl = threads_table()
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) me.to_text end,
    fn(s)
      (_next, saved) = try Table.transact(
        s,
        fn(e) e.to_text end,
        fn(tx)
          tx1 = try Table.put(tx, ttbl, tid, rec).map_error(fn(e) e.to_text end)
          Ok((tx1, rec))
        end
      )
      Ok(saved)
    end
  )
end

## Reads a `ThreadRecord` by `thread_id` (`ReadFiles` only).
fn get_thread(rf: ReadFiles, db_path: Text, thread_id: Text) : Result(
  Option(Threads.ThreadRecord),
  Text
)
  return Ok(None) if not rf.exists?(db_path)
  ttbl = threads_table()
  res = Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s) Table.get(s, ttbl, thread_id) end
  )
  case res
    Ok(v): Ok(v)
    Error(e): if not_found_table?(e): Ok(None) else: Error(e.to_text)
  end
end

## Lists threads belonging to `actor_id` using `ReadFiles` only.
fn list_threads_for_actor(
  rf: ReadFiles,
  db_path: Text,
  actor_id: Text,
  limit: Int
) : Result(List(Threads.ThreadRecord), Text)
  eff_limit = if limit <= 0: 25 else: limit
  return Ok([]) if not rf.exists?(db_path)
  ttbl = threads_table()
  tidx = threads_by_actor()
  res = Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s)
      page = try Table.range_page(
        s,
        ttbl,
        tidx,
        Some(actor_id),
        Some("#{actor_id}\u{0}"),
        eff_limit,
        None
      )
      Ok(page.items.map(fn(p) p.1 end))
    end
  )
  case res
    Ok(v): Ok(v)
    Error(e): if not_found_table?(e): Ok([]) else: Error(e.to_text)
  end
end

## Atomically appends a message (with optional citations and `Ai.Usage`) to `thread_id` and updates thread counters.
fn append_message(
  files: Files,
  db_path: Text,
  rng: SecureRandom,
  clock: Clock,
  thread_id: Text,
  role: Text,
  content: Text,
  citations: List(Threads.Citation),
  tool_calls: List(Ai.ToolCall),
  usage: Ai.Usage
) : Result((Threads.ThreadRecord, Threads.ThreadMessage), Text)
  return Error("thread db #{db_path} not found") if not files.read_only.exists?(db_path)
  msg_id = "msg_#{Id.ulid(rng, clock)}"
  now_iso = Jobs.format_utc_iso(clock.now)
  tc_json = if tool_calls.empty?: "" else: tool_calls.to_json.to_text
  ttbl = threads_table()
  mtbl = messages_table()
  Modb.with_exclusive_lock(
    files,
    db_path,
    fn(me) me.to_text end,
    fn(s)
      (_next, pair) = try Table.transact(
        s,
        fn(e) e.to_text end,
        fn(tx)
          current = case try Table.tx_get(tx, ttbl, thread_id).map_error(fn(e) e.to_text end)
            Some(t): t
            None: return Error("thread #{thread_id} not found")
          end
          next_seq = current.message_count + 1
          msg = Threads.ThreadMessage(
            id: msg_id,
            thread_id: thread_id,
            seq: next_seq,
            role: role.trim,
            content: content,
            citations: citations,
            tool_calls_json: tc_json,
            usage: usage,
            created_at: now_iso
          )
          var updated = current
          updated.message_count = next_seq
          updated.total_usage = Ai.add_usage(current.total_usage, usage)
          updated.updated_at = now_iso
          tx1 = try Table.put(tx, ttbl, thread_id, updated).map_error(fn(e) e.to_text end)
          tx2 = try Table.put(tx1, mtbl, msg_key(thread_id, next_seq), msg).map_error(
            fn(e) e.to_text end
          )
          Ok((tx2, (updated, msg)))
        end
      )
      Ok(pair)
    end
  )
end

## Lists sequenced messages for `thread_id` in chronological order (`ReadFiles` only).
fn list_messages(rf: ReadFiles, db_path: Text, thread_id: Text, limit: Int) : Result(
  List(Threads.ThreadMessage),
  Text
)
  eff_limit = if limit <= 0: 100 else: limit
  return Ok([]) if not rf.exists?(db_path)
  mtbl = messages_table()
  midx = messages_by_thread()
  res = Modb.with_shared_lock(
    rf,
    db_path,
    fn(me) Table.Storage(me) end,
    fn(s)
      page = try Table.range_page(
        s,
        mtbl,
        midx,
        Some(thread_id),
        Some("#{thread_id}\u{0}"),
        eff_limit,
        None
      )
      Ok(page.items.map(fn(p) p.1 end).sort_by(fn(m) m.seq end))
    end
  )
  case res
    Ok(v): Ok(v)
    Error(e): if not_found_table?(e): Ok([]) else: Error(e.to_text)
  end
end

test "Arvo.Modb.Threads persists grounded threads, RAG citations, message sequences, and usage totals"
  files = Files.in_memory({})
  rf = files.read_only
  db = "threads.modb"
  rng = SecureRandom.seeded(55)
  t0 = Time.parse("2026-11-28T12:15:00Z") or stop "t0"
  c0 = Clock.fixed(t0)

  assert get_thread(rf, db, "missing") == Ok(None)
  assert list_threads_for_actor(rf, db, "usr_ada", 10) == Ok([])
  assert list_messages(rf, db, "missing", 10) == Ok([])

  thr0 = case create_thread(
    files,
    db,
    rng,
    c0,
    "usr_ada",
    "Deployment Help",
    Some("Cite public docs.")
  )
    Ok(t): t
    Error(_): stop "create_thread"
  end

  hits = [
    Rag.RagHit(
      chunk_id: "doc_pub#chunk:0",
      doc_id: "doc_pub",
      chunk_index: 0,
      scope: "public:docs",
      title: "Deploy Guide",
      text: "Run arvo deploy --blue-green for zero downtime.",
      source_uri: "/docs/deploy",
      score: 0.95,
      fts_rank: Some(1),
      vec_rank: Some(1),
      matched_terms: ["deploy"]
    )
  ]
  cites = citations_from_rag_hits(hits)
  assert cites.size == 1

  c1 = Clock.fixed(t0 + 1.seconds)
  assert append_message(
    files,
    db,
    rng,
    c1,
    thr0.thread_id,
    "user",
    "How do I deploy safely?",
    [],
    [],
    Ai.zero_usage()
  ) is
    Ok(_)

  c2 = Clock.fixed(t0 + 2.seconds)
  u2 = Ai.Usage(input_tokens: 20, output_tokens: 15, cache_read_tokens: 0, estimated_micro_usd: 35)
  (thr2, msg2) = case append_message(
    files,
    db,
    rng,
    c2,
    thr0.thread_id,
    "assistant",
    "Use blue-green deployment.",
    cites,
    [],
    u2
  )
    Ok(p): p
    Error(_): stop "append assistant"
  end
  assert thr2.message_count == 2 and thr2.total_usage.estimated_micro_usd == 35
  assert msg2.seq == 2 and msg2.citations.size == 1

  msgs = case list_messages(rf, db, thr0.thread_id, 50)
    Ok(ms): ms
    Error(_): stop "list_messages"
  end
  assert msgs.map(fn(m) m.seq end) == [1, 2]
  assert list_threads_for_actor(rf, db, "usr_ada", 10).map(fn(ts) ts.map(fn(t) t.thread_id end) end) ==
    Ok([thr0.thread_id])
end
