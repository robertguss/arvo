import { Link } from "@inertiajs/react";
import {
  ApprovalCard,
  CitationList,
  DataTable,
  FlashToaster,
  Modal,
  type PendingApprovalItem,
  useArvoChat,
} from "@arvo/react";
import { type FormEvent, type ReactElement, useEffect, useState } from "react";
import type { ArvoRouteOutputs, HomePageProps } from "../arvo.gen";

interface KbHit {
  chunk_id: string;
  doc_id: string;
  title: string;
  source_uri: string;
  text: string;
  score: number;
}

export default function Home({
  title,
  headline,
  plan_price_usd,
  app_name,
  version,
}: HomePageProps): ReactElement {
  const [customerId, setCustomerId] = useState("cus_ada");
  const chat = useArvoChat({
    endpoint: "/api/ai/chat",
    bodyExtra: { customer_id: customerId },
  });
  const [kbQuery, setKbQuery] = useState("Arvo");
  const [kbHits, setKbHits] = useState<KbHit[]>([]);
  const [approvals, setApprovals] = useState<PendingApprovalItem[]>([]);
  const [flashMsg, setFlashMsg] = useState<{ success?: string; error?: string }>({});
  const [inspectOpen, setInspectOpen] = useState(false);

  async function refreshApprovals(): Promise<void> {
    try {
      const res = await fetch("/api/approvals", { credentials: "same-origin" });
      if (!res.ok) return;
      const body = (await res.json()) as { approvals?: PendingApprovalItem[] };
      setApprovals(body.approvals ?? []);
    } catch {
      // ignore initial offline poll failure
    }
  }

  async function runKbSearch(e?: FormEvent): Promise<void> {
    e?.preventDefault();
    try {
      const res = await fetch(`/api/kb/search?q=${encodeURIComponent(kbQuery)}`, {
        credentials: "same-origin",
      });
      if (!res.ok) {
        setFlashMsg({ error: `KB search failed (${res.status})` });
        return;
      }
      const data = (await res.json()) as { hits?: KbHit[] };
      setKbHits(data.hits ?? []);
    } catch {
      setFlashMsg({ error: "KB search request failed" });
    }
  }

  async function handleApprovalDecision(worldId: string, kind: "approve" | "reject"): Promise<void> {
    const res = await fetch(`/api/approvals/${encodeURIComponent(worldId)}/${kind}`, {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: "{}",
    });
    if (!res.ok) {
      setFlashMsg({ error: `Failed to ${kind} ${worldId}` });
      return;
    }
    setFlashMsg({ success: `World ${worldId} ${kind}ed` });
    await refreshApprovals();
  }

  async function submitChat(e: FormEvent): Promise<void> {
    e.preventDefault();
    if (!chat.input.trim()) return;
    await chat.sendMessage(chat.input);
  }

  useEffect(() => {
    void refreshApprovals();
    void runKbSearch();
  }, []);

  const _typedCheck: ArvoRouteOutputs["ai.chat"] | null = null;
  void _typedCheck;

  return (
    <main className="mx-auto max-w-5xl space-y-6 p-6 text-slate-900">
      <FlashToaster flash={flashMsg} />

      <header className="flex flex-wrap items-center justify-between gap-4 border-b border-slate-200 pb-4">
        <div>
          <h1 className="text-2xl font-bold">{title}</h1>
          <p className="text-sm text-slate-600">
            {headline} · {app_name} v{version}
          </p>
        </div>
        <nav className="flex items-center gap-3 text-sm">
          <Link href="/pricing" className="font-medium text-slate-700 hover:underline">
            Pricing (${plan_price_usd}/mo)
          </Link>
          <a href="/metrics" className="text-slate-600 hover:underline">
            /metrics
          </a>
          <button
            type="button"
            onClick={() => setInspectOpen(true)}
            className="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50"
          >
            Stack Info
          </button>
        </nav>
      </header>

      <section className="rounded-xl border border-slate-200 bg-white p-5 shadow-xs space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h2 className="text-base font-semibold">AI Workspace Chat (useArvoChat)</h2>
          <label className="text-xs text-slate-500">
            Customer ID:{" "}
            <input
              type="text"
              value={customerId}
              onChange={(e) => setCustomerId(e.target.value)}
              className="rounded border border-slate-300 px-2 py-0.5 text-xs text-slate-800"
            />
          </label>
        </div>
        <div className="max-h-60 space-y-2 overflow-y-auto rounded-lg bg-slate-50 p-3 text-sm">
          {chat.messages.length === 0 ? (
            <p className="text-slate-500">Ask a question about backups, deployments, or docs.</p>
          ) : (
            chat.messages.map((m) => (
              <div key={m.id} className="rounded border border-slate-200 bg-white p-2.5">
                <span className="mr-2 text-xs font-semibold uppercase text-slate-500">{m.role}</span>
                <span>{m.content || (chat.streaming ? "..." : "")}</span>
                {m.citations && m.citations.length > 0 && <CitationList citations={m.citations} />}
              </div>
            ))
          )}
        </div>
        {chat.error && <p className="text-xs text-rose-600">{chat.error}</p>}
        <form onSubmit={(e) => void submitChat(e)} className="flex gap-2">
          <input
            type="text"
            value={chat.input}
            onChange={(e) => chat.setInput(e.target.value)}
            placeholder="Ask Arvo AI..."
            className="flex-1 rounded-md border border-slate-300 bg-white px-3 py-1.5 text-sm"
          />
          <button
            type="submit"
            disabled={chat.streaming}
            className="rounded-md bg-slate-900 px-4 py-1.5 text-sm font-medium text-white hover:bg-slate-800 disabled:opacity-50"
          >
            {chat.streaming ? "Streaming..." : "Send"}
          </button>
        </form>
      </section>

      <section className="space-y-3">
        <div className="flex items-center justify-between">
          <h2 className="text-base font-semibold">Speculative Agent Approvals (Modb.World)</h2>
          <button
            type="button"
            onClick={() => void refreshApprovals()}
            className="rounded border border-slate-300 px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-50"
          >
            Refresh
          </button>
        </div>
        {approvals.length === 0 ? (
          <p className="rounded-lg border border-dashed border-slate-300 p-4 text-sm text-slate-500">
            No pending Modb.World approvals.
          </p>
        ) : (
          approvals.map((app) => (
            <ApprovalCard
              key={app.world_id}
              approval={app}
              onApprove={(wid) => handleApprovalDecision(wid, "approve")}
              onReject={(wid) => handleApprovalDecision(wid, "reject")}
            />
          ))
        )}
      </section>

      <section className="space-y-3">
        <form onSubmit={(e) => void runKbSearch(e)} className="flex items-center gap-2">
          <h2 className="mr-auto text-base font-semibold">Governed Hybrid RAG Search</h2>
          <input
            type="search"
            value={kbQuery}
            onChange={(e) => setKbQuery(e.target.value)}
            placeholder="Query KB..."
            className="rounded-md border border-slate-300 bg-white px-3 py-1 text-sm"
          />
          <button
            type="submit"
            className="rounded-md border border-slate-300 bg-white px-3 py-1 text-sm font-medium text-slate-700 hover:bg-slate-50"
          >
            Search
          </button>
        </form>
        <DataTable
          rows={kbHits}
          rowKey={(r) => r.chunk_id}
          searchable={false}
          emptyMessage="No authorized KB hits."
          columns={[
            { key: "title", header: "Title", render: (r) => r.title, sortValue: (r) => r.title },
            { key: "uri", header: "Source", render: (r) => <code>{r.source_uri}</code> },
            { key: "excerpt", header: "Excerpt", render: (r) => r.text },
          ]}
        />
      </section>

      <Modal open={inspectOpen} onClose={() => setInspectOpen(false)} title="Arvo AI Stack">
        <p className="text-sm text-slate-700">
          Single-binary Mo HTTP/Inertia v2 runtime with Vite SSR prerendered HTML, MoDB Ledger RAG +
          speculative World approvals, Stripe webhook verification, and Prometheus/OTLP metrics.
        </p>
      </Modal>
    </main>
  );
}
