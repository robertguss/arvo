## WRONG VERSION (strength/arvo_threads/02_ignore_max_messages.mo): Ignores max_messages cap when building context window.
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

fn build_context_window(
  messages: List(ThreadMessage),
  max_messages: Int,
  max_chars: Int
) : List(ThreadMessage)
  if max_messages <= 0 or messages.empty?
    return []
  end
  tail_rev = messages.sort_by(fn(m) m.seq end).reverse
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
