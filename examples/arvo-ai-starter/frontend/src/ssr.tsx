import { type ReactElement } from "react";
import { renderToString } from "react-dom/server";

function StaticHome(): ReactElement {
  return (
    <main className="mx-auto max-w-4xl space-y-4 p-6 text-slate-900">
      <header className="space-y-1">
        <h1 className="text-2xl font-bold">Arvo AI Starter</h1>
        <p className="text-sm text-slate-600">
          AI-First Single Binary Apps with MoDB RAG, Speculative World Approvals, and Zero Node in Prod.
        </p>
      </header>
      <section aria-label="AI Workspace">
        <p className="text-sm text-slate-700">Loading interactive AI assistant, approvals, and KB search...</p>
      </section>
    </main>
  );
}

function StaticPricing(): ReactElement {
  return (
    <main className="mx-auto max-w-3xl space-y-4 p-6 text-slate-900">
      <h1 className="text-2xl font-bold">Pro AI Plan — $29/mo</h1>
      <p className="text-sm text-slate-700">
        Includes 5,000 monthly AI tokens, governed MoDB RAG search, and human-in-the-loop approvals.
      </p>
    </main>
  );
}

export function render(route: string): string {
  const clean = route.split("?")[0] || "/";
  if (clean === "/pricing") {
    return renderToString(<StaticPricing />);
  }
  return renderToString(<StaticHome />);
}

export default render;
