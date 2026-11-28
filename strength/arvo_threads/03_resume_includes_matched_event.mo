## WRONG VERSION (strength/arvo_threads/03_resume_includes_matched_event.mo): Re-emits the matched Last-Event-ID event itself.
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

fn resume_events_after(events: List(Sse.SseEvent), last_event_id: Option(Text)) : List(Sse.SseEvent)
  target = case last_event_id
    Some(id) if not id.trim.empty?: id.trim
    Some(_) | None: return events
  end
  var seen? = false
  var tail = []
  for ev in events
    if ev.id == Some(target)
      seen? = true
      tail = tail.append(ev)
    else if seen?
      tail = tail.append(ev)
    end
  end
  if seen?: tail else: events
end
