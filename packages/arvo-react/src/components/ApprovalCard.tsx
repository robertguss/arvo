import { type ReactElement, useState } from "react";
import type { RowDiffItem } from "./AuditTimeline";

export interface PendingApprovalItem {
  world_id: string;
  action_name: string;
  principal: string;
  grant_id: string;
  reason: string;
  status: string;
  created_at: string;
  expires_at: string;
  diffs: RowDiffItem[];
}

export interface ApprovalCardProps {
  approval: PendingApprovalItem;
  onApprove?: (worldId: string) => void | Promise<void>;
  onReject?: (worldId: string) => void | Promise<void>;
  busy?: boolean;
}

export function ApprovalCard({
  approval,
  onApprove,
  onReject,
  busy = false,
}: ApprovalCardProps): ReactElement {
  const [submitting, setSubmitting] = useState<"approve" | "reject" | null>(null);
  const pending = approval.status.toLowerCase() === "pending";
  const isDisabled = busy || submitting !== null;

  const handleAction = async (kind: "approve" | "reject") => {
    if (isDisabled) return;
    setSubmitting(kind);
    try {
      if (kind === "approve") {
        await onApprove?.(approval.world_id);
      } else {
        await onReject?.(approval.world_id);
      }
    } finally {
      setSubmitting(null);
    }
  };

  return (
    <article
      aria-label={`Agent approval ${approval.action_name}`}
      className="rounded-xl border border-amber-200 bg-white p-4 shadow-xs text-slate-900"
    >
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="space-y-1">
          <div className="flex flex-wrap items-center gap-2">
            <span className="font-mono text-sm font-semibold text-slate-900">
              {approval.action_name}
            </span>
            <span className="rounded-full bg-amber-100 px-2.5 py-0.5 text-xs font-medium text-amber-800">
              {approval.status}
            </span>
            <code className="rounded bg-slate-100 px-1.5 py-0.5 text-xs text-slate-600">
              world:{approval.world_id}
            </code>
          </div>
          <p className="text-sm text-slate-700">{approval.reason}</p>
          <p className="text-xs text-slate-500">
            Principal: <span className="font-medium text-slate-700">{approval.principal}</span>{" "}
            &middot; Grant: <code>{approval.grant_id}</code> &middot; Expires:{" "}
            <span>{approval.expires_at}</span>
          </p>
        </div>

        {pending && (onApprove || onReject) && (
          <div className="flex items-center gap-2">
            {onApprove && (
              <button
                type="button"
                disabled={isDisabled}
                onClick={() => void handleAction("approve")}
                className="rounded-md bg-emerald-600 px-3 py-1.5 text-xs font-semibold text-white hover:bg-emerald-700 disabled:opacity-50"
              >
                {submitting === "approve" ? "Approving..." : "Approve & Land"}
              </button>
            )}
            {onReject && (
              <button
                type="button"
                disabled={isDisabled}
                onClick={() => void handleAction("reject")}
                className="rounded-md border border-rose-300 bg-white px-3 py-1.5 text-xs font-semibold text-rose-700 hover:bg-rose-50 disabled:opacity-50"
              >
                {submitting === "reject" ? "Rejecting..." : "Reject"}
              </button>
            )}
          </div>
        )}
      </div>

      {approval.diffs.length > 0 && (
        <div className="mt-3 border-t border-slate-100 pt-3">
          <p className="mb-1.5 text-xs font-semibold uppercase tracking-wide text-slate-500">
            Speculative State Diffs
          </p>
          <div className="flex flex-wrap gap-2">
            {approval.diffs.map((d) => (
              <span
                key={d.bucket}
                className="rounded-md border border-slate-200 bg-slate-50 px-2.5 py-1 font-mono text-xs text-slate-700"
              >
                {d.bucket}: +{d.added} / ~{d.modified} / -{d.removed}
              </span>
            ))}
          </div>
        </div>
      )}
    </article>
  );
}
