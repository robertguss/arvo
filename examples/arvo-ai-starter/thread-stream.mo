## Pure-Mo SSE thread replay serializer isolating `Arvo.Threads` from `Arvo.Modb.Threads`
## so routes stream `ai.token`, `ai.citations`, and `ai.done` events with `Last-Event-ID` resume.
module ThreadStream
expose render_thread_stream
use Api
use Arvo.Sse
use Arvo.Threads
use Json

## Renders indexed SSE events for persisted `ThreadMessage`s, honouring `Last-Event-ID`.
fn render_thread_stream(messages_json: Json, last_id: Option(Text)) : Result(Api.Response, Text)
  msgs = try Json.decode[List(Threads.ThreadMessage)](messages_json.to_text.bytes)
    .map_error(fn(e) e.to_text end)
  var events = []
  for m in msgs.sort_by(fn(item) item.seq end)
    ev_id = "evt_#{m.seq}"
    if m.role == "assistant"
      events = events.append(
        Sse.json_event(
          Some(ev_id),
          "ai.token",
          Json.Object({"delta": Json.String(m.content), "seq": Json.int(m.seq)})
        )
      )
      if not m.citations.empty?
        events = events.append(Threads.format_citations_sse("evt_#{m.seq}_cites", m.citations))
      end
    else
      events = events.append(
        Sse.json_event(
          Some(ev_id),
          "thread.message",
          Json.Object({
            "role": Json.String(m.role),
            "content": Json.String(m.content),
            "seq": Json.int(m.seq)
          })
        )
      )
    end
  end
  events = events.append(Sse.json_event(Some("evt_done"), "ai.done", Json.String("[DONE]")))
  resumed = Threads.resume_events_after(events, last_id)
  Ok(Sse.response(resumed))
end
