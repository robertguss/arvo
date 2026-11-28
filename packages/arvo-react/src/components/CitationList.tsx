import { type ReactElement } from "react";
import type { ChatCitation } from "../hooks/useArvoChat";

export interface CitationListProps {
  citations: ChatCitation[];
  className?: string;
}

export function safeCitationHref(raw: string): string | null {
  const trimmed = raw.trim();
  if (!trimmed) return null;
  if (trimmed.startsWith("/") && !trimmed.startsWith("//")) return trimmed;
  const lower = trimmed.toLowerCase();
  if (lower.startsWith("https://") || lower.startsWith("http://")) return trimmed;
  return null;
}

export function CitationList({ citations, className = "" }: CitationListProps): ReactElement | null {
  if (!citations || citations.length === 0) return null;

  return (
    <section
      aria-label="Grounded sources"
      className={`mt-2 space-y-1.5 rounded-lg border border-slate-200 bg-slate-50 p-2.5 text-xs text-slate-700 ${className}`.trim()}
    >
      <p className="font-semibold uppercase tracking-wide text-[10px] text-slate-500">Sources</p>
      <ol className="space-y-1">
        {citations.map((c, idx) => {
          const href = safeCitationHref(c.source_uri);
          return (
            <li key={`${c.chunk_id}-${idx}`} className="leading-snug">
              <span className="mr-1.5 font-mono text-slate-500">[{idx + 1}]</span>
              {href ? (
                <a href={href} className="font-medium text-sky-700 hover:underline">
                  {c.title}
                </a>
              ) : (
                <span className="font-medium text-slate-900">{c.title}</span>
              )}
              {c.source_uri ? (
                <code className="ml-1.5 text-[11px] text-slate-500">{c.source_uri}</code>
              ) : null}
              {c.excerpt ? <p className="mt-0.5 pl-6 text-slate-600">{c.excerpt}</p> : null}
            </li>
          );
        })}
      </ol>
    </section>
  );
}
