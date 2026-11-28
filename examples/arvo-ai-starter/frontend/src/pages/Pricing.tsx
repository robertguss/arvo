import { Link } from "@inertiajs/react";
import type { ReactElement } from "react";
import type { PricingPageProps } from "../arvo.gen";

export default function Pricing({
  headline,
  plan_price_usd,
  app_name,
  version,
}: PricingPageProps): ReactElement {
  return (
    <main className="mx-auto max-w-3xl space-y-6 p-6 text-slate-900">
      <header className="flex items-center justify-between border-b border-slate-200 pb-4">
        <div>
          <h1 className="text-2xl font-bold">{headline}</h1>
          <p className="text-xs text-slate-500">
            {app_name} · v{version}
          </p>
        </div>
        <Link href="/" className="text-sm font-medium text-slate-700 hover:underline">
          Back to Workspace
        </Link>
      </header>

      <section className="rounded-xl border border-slate-200 bg-white p-6 shadow-xs space-y-3">
        <p className="text-3xl font-bold">${plan_price_usd}/mo</p>
        <p className="text-sm text-slate-600">
          Backed by Arvo.Billing Stripe Checkout + Customer Portal, replay-safe webhook receipts, and metered quotas.
        </p>
        <ul className="list-disc pl-5 text-sm text-slate-700 space-y-1">
          <li>Governed hybrid BM25 + HNSW vector search (Arvo.Modb.Rag)</li>
          <li>Speculative Modb.World human-in-the-loop action approvals</li>
          <li>Prometheus `/metrics` and OTLP JSON observability</li>
        </ul>
      </section>
    </main>
  );
}
