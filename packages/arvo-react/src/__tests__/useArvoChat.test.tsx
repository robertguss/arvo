import { act, renderHook } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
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
  it("streams SSE tokens and tool calls across split chunks", async () => {
    const fetchMock = vi.fn<typeof fetch>(async () => {
      return new Response(
        sseStream([
          'event: ai.token\ndata: {"del',
          'ta":"Hello "}\n\nevent: ai.tool_call\ndata: {"id":"tc1","name":"search","arguments":{"q":"docs"}}\n\n',
          'event: ai.token\ndata: {"delta":"world"}\n\nevent: ai.done\ndata: [DONE]\n\n',
        ]),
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
    expect(result.current.messages).toHaveLength(2);
    expect(result.current.messages[1].content).toBe("Hello world");
    expect(result.current.messages[1].toolCalls).toEqual([
      { id: "tc1", name: "search", arguments: '{"q":"docs"}' },
    ]);
    expect(onFinish).toHaveBeenCalledWith(
      expect.objectContaining({ role: "assistant", content: "Hello world" }),
    );
  });

  it("handles ai.error SSE events cleanly", async () => {
    const fetchMock = vi.fn<typeof fetch>(async () => {
      return new Response(sseStream(['event: ai.error\ndata: {"message":"rate limited"}\n\n']), {
        status: 200,
        headers: { "content-type": "text/event-stream" },
      });
    });

    const onError = vi.fn();
    const { result } = renderHook(() => useArvoChat({ fetchImpl: fetchMock, onError }));
    await act(async () => {
      await result.current.sendMessage("Ping");
    });

    expect(result.current.error).toBe("rate limited");
    expect(onError).toHaveBeenCalledWith("rate limited");
  });
});
