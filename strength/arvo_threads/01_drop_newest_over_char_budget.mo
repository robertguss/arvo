## WRONG VERSION (strength/arvo_threads/01_drop_newest_over_char_budget.mo): Drops even newest message when it exceeds max_chars.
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
  sorted = messages.sort_by(fn(m) m.seq end)
  tail_rev = sorted.reverse.take(max_messages)
  eff_chars = if max_chars < 0: 0 else: max_chars
  var chosen_rev = []
  var used_chars = 0
  for msg in tail_rev
    sz = msg.content.chars.size
    if used_chars + sz <= eff_chars
      chosen_rev = chosen_rev.append(msg)
      used_chars += sz
    else
      break
    end
  end
  chosen_rev.reverse
end
