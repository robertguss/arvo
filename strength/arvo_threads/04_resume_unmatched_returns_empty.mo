## WRONG VERSION (strength/arvo_threads/04_resume_unmatched_returns_empty.mo): Drops stream instead of returning all frames when Last-Event-ID is unmatched.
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
    if seen?
      tail = tail.append(ev)
    else if ev.id == Some(target)
      seen? = true
    end
  end
  tail
end
