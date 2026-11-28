import { type ReactElement, useEffect, useState } from "react";

export type FlashKind = "success" | "error" | "info" | "warning";

export interface FlashMessages {
  success?: string | null;
  error?: string | null;
  info?: string | null;
  warning?: string | null;
}

export interface FlashToasterProps {
  flash?: FlashMessages | null;
  autoDismissMs?: number;
  onDismiss?: (kind: FlashKind) => void;
}

interface ActiveToast {
  kind: FlashKind;
  message: string;
}

const KIND_STYLES: Record<FlashKind, string> = {
  success: "border-emerald-200 bg-emerald-50 text-emerald-900",
  error: "border-rose-200 bg-rose-50 text-rose-900",
  info: "border-sky-200 bg-sky-50 text-sky-900",
  warning: "border-amber-200 bg-amber-50 text-amber-900",
};

export function FlashToaster({
  flash,
  autoDismissMs,
  onDismiss,
}: FlashToasterProps): ReactElement | null {
  const [dismissed, setDismissed] = useState<Partial<Record<FlashKind, string>>>({});

  const toasts: ActiveToast[] = (["success", "error", "warning", "info"] as const).flatMap(
    (kind) => {
      const msg = flash?.[kind];
      if (!msg || dismissed[kind] === msg) return [];
      return [{ kind, message: msg }];
    },
  );

  useEffect(() => {
    if (!autoDismissMs || toasts.length === 0) return;
    const timer = setTimeout(() => {
      const next: Partial<Record<FlashKind, string>> = {};
      for (const t of toasts) {
        next[t.kind] = t.message;
        onDismiss?.(t.kind);
      }
      setDismissed((prev) => ({ ...prev, ...next }));
    }, autoDismissMs);
    return () => clearTimeout(timer);
  }, [autoDismissMs, onDismiss, toasts]);

  if (toasts.length === 0) return null;

  return (
    <div
      aria-label="Notifications"
      className="fixed right-4 bottom-4 z-50 flex max-w-sm flex-col gap-2"
    >
      {toasts.map((t) => (
        <div
          key={t.kind}
          role={t.kind === "error" ? "alert" : "status"}
          className={`flex items-start justify-between gap-3 rounded-lg border px-4 py-3 text-sm shadow-md ${KIND_STYLES[t.kind]}`}
        >
          <span>{t.message}</span>
          <button
            type="button"
            aria-label={`Dismiss ${t.kind} message`}
            onClick={() => {
              setDismissed((prev) => ({ ...prev, [t.kind]: t.message }));
              onDismiss?.(t.kind);
            }}
            className="rounded px-1.5 py-0.5 text-xs font-semibold opacity-70 hover:opacity-100"
          >
            &times;
          </button>
        </div>
      ))}
    </div>
  );
}
