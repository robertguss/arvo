import { act, render, renderHook, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { CitationList } from "../components/CitationList";
import { useArvoChat } from "../hooks/useArvoChat";

function sseStream(chunks: string[]): ReadableStream<Uint8Array> {
  const enc = new TextEncoder();
  return new ReadableStream({
    start(controller) {
      for (const ch of chunks) {
        controller.enqueue(enc.encode(ch));
      }
      controller.close();
    },
  });
}

describe("useArvoChat", () => {
  it("streams SSE tokens, tool calls, citations, and tracks Last-Event-ID for reconnect", async () => {
    let callCount = 0;
    const fetchMock = vi.fn<typeof fetch>(async () => {
      callCount += 1;
      if (callCount === 1) {
        return new Response(
          sseStream([
            'id: ev_1\nevent: ai.token\ndata: {"del',
            'ta":"Hello "}\n\nid: ev_2\nevent: ai.citations\ndata: {"citations":[{"chunk_id":"c1","doc_id":"d1","title":"Deploy Guide","source_uri":"/docs/deploy","excerpt":"Run arvo deploy","score":0.95}]}\n\n',
            'id: ev_3\nevent: ai.tool_call\ndata: {"id":"tc1","name":"search","arguments":{"q":"docs"}}\n\n',
          ]),
          {
            status: 200,
            headers: { "content-type": "text/event-stream" },
          },
        );
      }
      return new Response(
        sseStream(['id: ev_4\nevent: ai.token\ndata: {"delta":"world"}\n\nevent: ai.done\ndata: [DONE]\n\n']),
        {
          status: 200,
          headers: { "content-type": "text/event-stream" },
        },
      );
    });

    const onFinish = vi.fn();
    const { result } = renderHook(() =>
      useArvoChat({ endpoint: "/api/ai/chat", fetchImpl: fetchMock, onFinish }),
    );

    act(() => {
      result.current.setInput("Hi there");
    });

    await act(async () => {
      await result.current.sendMessage();
    });

    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(result.current.input).toBe("");
    expect(result.current.streaming).toBe(false);
    expect(result.current.error).toBeNull();
    expect(result.current.lastEventId).toBe("ev_3");
    expect(result.current.messages).toHaveLength(2);
    expect(result.current.messages[1].content).toBe("Hello ");
    expect(result.current.messages[1].citations).toEqual([
      {
        chunk_id: "c1",
        doc_id: "d1",
        title: "Deploy Guide",
        source_uri: "/docs/deploy",
        excerpt: "Run arvo deploy",
        score: 0.95,
      },
    ]);
    expect(result.current.messages[1].toolCalls).toEqual([
      { id: "tc1", name: "search", arguments: '{"q":"docs"}' },
    ]);

    await act(async () => {
      await result.current.reconnect();
    });

    expect(fetchMock).toHaveBeenCalledTimes(2);
    const secondInit = fetchMock.mock.calls[1]?.[1];
    expect((secondInit?.headers as Record<string, string>)["Last-Event-ID"]).toBe("ev_3");
    expect(result.current.lastEventId).toBe("ev_4");
    expect(result.current.messages[1].content).toBe("Hello world");
    expect(onFinish).toHaveBeenCalledWith(
      expect.objectContaining({ role: "assistant", content: "Hello world" }),
    );
  });

  it("handles ai.error SSE events and JSON reply payloads cleanly", async () => {
    const fetchErr = vi.fn<typeof fetch>(async () => {
      return new Response(sseStream(['event: ai.error\ndata: {"message":"rate limited"}\n\n']), {
        status: 200,
        headers: { "content-type": "text/event-stream" },
      });
    });

    const onError = vi.fn();
    const { result } = renderHook(() => useArvoChat({ fetchImpl: fetchErr, onError }));
    await act(async () => {
      await result.current.sendMessage("Ping");
    });

    expect(result.current.error).toBe("rate limited");
    expect(onError).toHaveBeenCalledWith("rate limited");

    const fetchJson = vi.fn<typeof fetch>(async () => {
      return new Response(JSON.stringify({ reply: "JSON answer", citations: [] }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    });
    const { result: r2 } = renderHook(() => useArvoChat({ fetchImpl: fetchJson }));
    await act(async () => {
      await r2.current.sendMessage("Ping");
    });
    expect(r2.current.messages[1].content).toBe("JSON answer");
  });
});

describe("CitationList", () => {
  it("renders safe links and blocks unsafe javascript: URIs", () => {
    render(
      <CitationList
        citations={[
          {
            chunk_id: "c1",
            doc_id: "d1",
            title: "Safe Guide",
            source_uri: "/docs/safe",
            excerpt: "Safe excerpt",
          },
          {
            chunk_id: "c2",
            doc_id: "d2",
            title: "Bad Scheme",
            source_uri: "javascript:alert(1)",
            excerpt: "Do not link",
          },
        ]}
      />,
    );

    const safeLink = screen.getByRole("link", { name: "Safe Guide" });
    expect(safeLink.getAttribute("href")).toBe("/docs/safe");
    expect(screen.queryByRole("link", { name: "Bad Scheme" })).toBeNull();
    expect(screen.getByText("Bad Scheme")).toBeTruthy();
  });
});
