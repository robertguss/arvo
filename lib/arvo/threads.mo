## Pure-Mo grounded conversation thread model (`Arvo.Threads`), bounded chronological
## context-window compaction, `ai.citations` SSE encoding, and `Last-Event-ID` stream resume.
module Arvo.Threads
expose Citation(..),
ThreadMessage(..),
ThreadRecord(..),
new_thread,
build_context_window,
to_ai_messages,
format_citations_sse,
resume_events_after
use Arvo.Ai
use Arvo.Sse
use Json

## Grounded RAG source citation attached to an assistant thread message or SSE frame.
struct Citation
  chunk_id: Text
  doc_id: Text
  title: Text
  source_uri: Text
  excerpt: Text
  score: Float
end

## Immutable sequenced message inside a persisted `ThreadRecord`.
struct ThreadMessage
  id: Text
  thread_id: Text
  seq: Int
  role: Text
  content: Text
  citations: List(Citation)
  tool_calls_json: Text
  usage: Ai.Usage
  created_at: Text
end

## Thread header tracking owner `actor_id`, message counter, and cumulative token/cost ledger.
struct ThreadRecord
  thread_id: Text
  actor_id: Text
  title: Text
  system_prompt: Option(Text)
  message_count: Int
  total_usage: Ai.Usage
  created_at: Text
  updated_at: Text
end

## Creates a clean `ThreadRecord` with zero messages and zero cumulative usage.
fn new_thread(
  thread_id: Text,
  actor_id: Text,
  title: Text,
  system_prompt: Option(Text),
  now_iso: Text
) : ThreadRecord
  ThreadRecord(
    thread_id: thread_id.trim,
    actor_id: actor_id.trim,
    title: title.trim,
    system_prompt: system_prompt,
    message_count: 0,
    total_usage: Ai.zero_usage(),
    created_at: now_iso,
    updated_at: now_iso
  )
end

fn sample_thread_msgs() : List(ThreadMessage)
  t0 = "2026-11-28T12:00:00Z"
  [
    ThreadMessage(
      id: "m1",
      thread_id: "thr_s",
      seq: 1,
      role: "user",
      content: "Alpha",
      citations: [],
      tool_calls_json: "",
      usage: Ai.zero_usage(),
      created_at: t0
    ),
    ThreadMessage(
      id: "m2",
      thread_id: "thr_s",
      seq: 2,
      role: "assistant",
      content: "Beta",
      citations: [],
      tool_calls_json: "",
      usage: Ai.zero_usage(),
      created_at: t0
    ),
    ThreadMessage(
      id: "m3",
      thread_id: "thr_s",
      seq: 3,
      role: "user",
      content: "Very long newest prompt exceeding budget",
      citations: [],
      tool_calls_json: "",
      usage: Ai.zero_usage(),
      created_at: t0
    )
  ]
end

fn sample_sse_events() : List(Sse.SseEvent)
  [
    Sse.json_event(Some("e1"), "ai.token", Json.Object({})),
    Sse.json_event(Some("e2"), "ai.token", Json.Object({})),
    Sse.json_event(Some("e3"), "ai.done", Json.String("[DONE]"))
  ]
end

## Selects the chronological tail of `messages` fitting within `max_messages` and `max_chars`
## (always keeping the newest message when `max_messages >= 1`, even if that single message exceeds `max_chars`).
fn build_context_window(
  messages: List(ThreadMessage),
  max_messages: Int,
  max_chars: Int
) : List(ThreadMessage)
  examples
    build_context_window(sample_thread_msgs(), 5, 10).map(fn(m) m.seq end) == [3]
    build_context_window(sample_thread_msgs(), 2, 1000).map(fn(m) m.seq end) == [2, 3]
    build_context_window(sample_thread_msgs(), 0, 1000) == []
  end

  promise "window size never exceeds max_messages and stays chronological"
    result.size <= (if max_messages < 0: 0 else: max_messages)
  end

  if max_messages <= 0 or messages.empty?
    return []
  end
  sorted = messages.sort_by(fn(m) m.seq end)
  tail_rev = sorted.reverse.take(max_messages)
  eff_chars = if max_chars < 0: 0 else: max_chars
  var chosen_rev = []
  var used_chars = 0
  for msg in tail_rev
    sz = msg.content.chars.size
    if chosen_rev.empty? or used_chars + sz <= eff_chars
      chosen_rev = chosen_rev.append(msg)
      used_chars += sz
    else
      break
    end
  end
  chosen_rev.reverse
end

fn decode_tool_calls(raw: Text) : List(Ai.ToolCall)
  return [] if raw.trim.empty?
  case Json.decode[List(Ai.ToolCall)](raw.bytes)
    Ok(cs): cs
    Error(_): []
  end
end

## Maps optional `system_prompt` and bounded `ThreadMessage`s into `Arvo.Ai.Message` chat input.
fn to_ai_messages(system_prompt: Option(Text), messages: List(ThreadMessage)) : List(Ai.Message)
  var out = []
  case system_prompt
    Some(sp) if not sp.trim.empty?: out = out.append(Ai.system_msg(sp.trim))
    Some(_) | None: Unit
  end
  for m in messages
    role = m.role.trim.ascii_lowercase
    if role == "system"
      out = out.append(Ai.system_msg(m.content))
    else if role == "assistant"
      out = out.append(Ai.assistant_msg(m.content, decode_tool_calls(m.tool_calls_json)))
    else if role == "tool"
      call_ref = if m.tool_calls_json.trim.empty?: m.id else: m.tool_calls_json.trim
      out = out.append(Ai.tool_result_msg(call_ref, m.content))
    else
      out = out.append(Ai.user_msg(m.content))
    end
  end
  out
end

## Encodes `citations` as an `ai.citations` SSE JSON event frame anchored on `event_id`.
fn format_citations_sse(event_id: Text, citations: List(Citation)) : Sse.SseEvent
  Sse.json_event(Some(event_id), "ai.citations", Json.Object({"citations": citations.to_json}))
end

## Returns only SSE frames strictly after the frame matching `last_event_id` (or all frames if unmatched/`None`).
fn resume_events_after(events: List(Sse.SseEvent), last_event_id: Option(Text)) : List(Sse.SseEvent)
  examples
    resume_events_after(sample_sse_events(), Some("e1")).map(fn(e) e.id or "" end) == ["e2", "e3"]
    resume_events_after(sample_sse_events(), Some("missing")).size == 3
    resume_events_after(sample_sse_events(), None).size == 3
  end

  target = case last_event_id
    Some(id) if not id.trim.empty?: id.trim
    Some(_) | None: return events
  end
  var seen? = false
  var tail = []
  for ev in events
    if seen?
      tail = tail.append(ev)
    else if ev.id == Some(target)
      seen? = true
    end
  end
  if seen?: tail else: events
end

test "Arvo.Threads bounds context windows, encodes ai.citations SSE, and resumes after Last-Event-ID"
  t0 = "2026-11-28T12:00:00Z"
  thr = new_thread("thr_1", "usr_ada", "Backup Q&A", Some("Be concise."), t0)
  assert thr.message_count == 0 and thr.total_usage.estimated_micro_usd == 0

  m1 = ThreadMessage(
    id: "m1",
    thread_id: "thr_1",
    seq: 1,
    role: "user",
    content: "First question (19c)",
    citations: [],
    tool_calls_json: "",
    usage: Ai.zero_usage(),
    created_at: t0
  )
  c1 = Citation(
    chunk_id: "doc1#chunk:0",
    doc_id: "doc1",
    title: "Backup Runbook",
    source_uri: "/docs/backups",
    excerpt: "Verify snapshots daily.",
    score: 0.92
  )
  m2 = ThreadMessage(
    id: "m2",
    thread_id: "thr_1",
    seq: 2,
    role: "assistant",
    content: "Verify snapshots.",
    citations: [c1],
    tool_calls_json: "",
    usage: Ai.Usage(input_tokens: 10, output_tokens: 4, cache_read_tokens: 0, estimated_micro_usd: 15),
    created_at: t0
  )
  m3 = ThreadMessage(
    id: "m3",
    thread_id: "thr_1",
    seq: 3,
    role: "user",
    content: "Very long newest prompt exceeding char cap",
    citations: [],
    tool_calls_json: "",
    usage: Ai.zero_usage(),
    created_at: t0
  )

  # Char budget retains newest message even when > max_chars, and count window respects tail order
  w_chars = build_context_window([m3, m1, m2], 5, 10)
  assert w_chars.map(fn(m) m.seq end) == [3]
  w_two = build_context_window([m1, m2, m3], 2, 1000)
  assert w_two.map(fn(m) m.seq end) == [2, 3]
  assert build_context_window([m1, m2], 0, 1000).empty?

  ai_msgs = to_ai_messages(thr.system_prompt, w_two)
  assert ai_msgs.size == 3
  assert (ai_msgs.first.map(fn(m) m.role end) or "") == "system"
  assert (ai_msgs.get(1).map(fn(m) m.role end) or "") == "assistant"

  ev1 = Sse.json_event(Some("evt_1"), "ai.token", Json.Object({"delta": Json.String("Hi")}))
  ev2 = format_citations_sse("evt_2", [c1])
  ev3 = Sse.json_event(Some("evt_3"), "ai.done", Json.String("[DONE]"))
  assert ev2.event == Some("ai.citations") and Sse.format_event(ev2).contains?("Backup Runbook")

  resumed = resume_events_after([ev1, ev2, ev3], Some("evt_1"))
  assert resumed.map(fn(e) e.id or "" end) == ["evt_2", "evt_3"]
  assert resume_events_after([ev1, ev2, ev3], Some("missing")).size == 3
  assert resume_events_after([ev1, ev2, ev3], None).size == 3
end
