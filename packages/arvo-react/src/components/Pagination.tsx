import type { ReactElement } from "react";

export interface PaginationProps {
  page: number;
  totalPages: number;
  onPageChange: (page: number) => void;
  ariaLabel?: string;
}

export function Pagination({
  page,
  totalPages,
  onPageChange,
  ariaLabel = "Pagination",
}: PaginationProps): ReactElement | null {
  if (totalPages <= 1) return null;

  const clamped = Math.min(Math.max(1, page), totalPages);
  const pages = Array.from({ length: totalPages }, (_, idx) => idx + 1);

  return (
    <nav aria-label={ariaLabel} className="flex items-center justify-between gap-2 text-sm">
      <button
        type="button"
        disabled={clamped <= 1}
        onClick={() => onPageChange(clamped - 1)}
        className="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-40"
      >
        Previous
      </button>
      <div className="flex items-center gap-1">
        {pages.map((p) => {
          const active = p === clamped;
          return (
            <button
              key={p}
              type="button"
              aria-current={active ? "page" : undefined}
              onClick={() => onPageChange(p)}
              className={
                active
                  ? "rounded-md bg-slate-900 px-3 py-1.5 text-xs font-semibold text-white"
                  : "rounded-md border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50"
              }
            >
              {p}
            </button>
          );
        })}
      </div>
      <button
        type="button"
        disabled={clamped >= totalPages}
        onClick={() => onPageChange(clamped + 1)}
        className="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-40"
      >
        Next
      </button>
    </nav>
  );
}
