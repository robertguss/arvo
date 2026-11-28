import { useCallback, useEffect, useRef, useState } from "react";

export type ChatRole = "system" | "user" | "assistant" | "tool";

export interface ChatToolCall {
  id: string;
  name: string;
  arguments: string;
}

export interface ChatMessage {
  id: string;
  role: ChatRole;
  content: string;
  toolCalls?: ChatToolCall[];
}

export interface UseArvoChatOptions {
  endpoint?: string;
  initialMessages?: ChatMessage[];
  headers?: Record<string, string>;
  bodyExtra?: Record<string, unknown>;
  onFinish?: (assistantMessage: ChatMessage) => void;
  onError?: (message: string) => void;
  fetchImpl?: typeof fetch;
}

export interface UseArvoChatResult {
  messages: ChatMessage[];
  input: string;
  setInput: (value: string) => void;
  streaming: boolean;
  error: string | null;
  sendMessage: (content?: string) => Promise<void>;
  stop: () => void;
  reset: (nextMessages?: ChatMessage[]) => void;
}

function makeId(prefix: string): string {
  return `${prefix}_${Math.random().toString(36).slice(2, 10)}`;
}

interface ParsedSseEvent {
  event: string;
  data: string;
}

function parseSseBlock(block: string): ParsedSseEvent | null {
  const lines = block.split(/\r?\n/);
  let event = "message";
  const dataLines: string[] = [];
  for (const line of lines) {
    if (line.startsWith(":") || line.length === 0) continue;
    if (line.startsWith("event:")) {
      event = line.slice(6).trim();
    } else if (line.startsWith("data:")) {
      dataLines.push(line.slice(5).trimStart());
    }
  }
  if (dataLines.length === 0) return null;
  return { event, data: dataLines.join("\n") };
}

function safeJson(raw: string): Record<string, unknown> | null {
  try {
    const v: unknown = JSON.parse(raw);
    if (v && typeof v === "object" && !Array.isArray(v)) {
      return v as Record<string, unknown>;
    }
    return null;
  } catch {
    return null;
  }
}

function extractDelta(eventName: string, data: string): {
  delta?: string;
  toolCall?: ChatToolCall;
  done?: boolean;
  error?: string;
} {
  if (data === "[DONE]" || eventName === "ai.done" || eventName === "done") {
    const obj = safeJson(data);
    const full = typeof obj?.content === "string" ? obj.content : undefined;
    return { delta: full, done: true };
  }
  const obj = safeJson(data);
  if (eventName === "ai.error" || eventName === "error") {
    const msg = typeof obj?.message === "string" ? obj.message : data || "Streaming error";
    return { error: msg };
  }
  if (eventName === "ai.tool_call" && obj) {
    return {
      toolCall: {
        id: typeof obj.id === "string" ? obj.id : makeId("tc"),
        name: typeof obj.name === "string" ? obj.name : "tool",
        arguments:
          typeof obj.arguments === "string"
            ? obj.arguments
            : JSON.stringify(obj.arguments ?? {}),
      },
    };
  }
  if (obj) {
    if (typeof obj.delta === "string") return { delta: obj.delta };
    if (typeof obj.text === "string") return { delta: obj.text };
    if (typeof obj.token === "string") return { delta: obj.token };
    return {};
  }
  return { delta: data };
}

export function useArvoChat(options: UseArvoChatOptions = {}): UseArvoChatResult {
  const {
    endpoint = "/api/ai/chat",
    initialMessages = [],
    headers,
    bodyExtra,
    onFinish,
    onError,
    fetchImpl,
  } = options;

  const [messages, setMessages] = useState<ChatMessage[]>(initialMessages);
  const [input, setInput] = useState("");
  const [streaming, setStreaming] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const abortRef = useRef<AbortController | null>(null);
  const messagesRef = useRef(messages);
  messagesRef.current = messages;

  useEffect(() => {
    return () => {
      abortRef.current?.abort();
    };
  }, []);

  const stop = useCallback(() => {
    abortRef.current?.abort();
    abortRef.current = null;
    setStreaming(false);
  }, []);

  const reset = useCallback(
    (nextMessages?: ChatMessage[]) => {
      abortRef.current?.abort();
      abortRef.current = null;
      setStreaming(false);
      setError(null);
      setInput("");
      setMessages(nextMessages ?? initialMessages);
    },
    [initialMessages],
  );

  const sendMessage = useCallback(
    async (explicitContent?: string) => {
      const content = (explicitContent ?? input).trim();
      if (!content || streaming) return;

      const doFetch = fetchImpl ?? (typeof fetch !== "undefined" ? fetch : null);
      if (!doFetch) {
        setError("fetch is unavailable in this environment");
        return;
      }

      const userMsg: ChatMessage = { id: makeId("usr"), role: "user", content };
      const assistantId = makeId("ast");
      const assistantPlaceholder: ChatMessage = {
        id: assistantId,
        role: "assistant",
        content: "",
      };

      const historyPayload = [...messagesRef.current, userMsg];
      setError(null);
      if (explicitContent === undefined) setInput("");
      setMessages([...historyPayload, assistantPlaceholder]);
      setStreaming(true);

      const controller = new AbortController();
      abortRef.current = controller;

      try {
        const res = await doFetch(endpoint, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            Accept: "text/event-stream, application/json",
            ...headers,
          },
          body: JSON.stringify({
            messages: historyPayload.map(({ role, content: c }) => ({ role, content: c })),
            ...bodyExtra,
          }),
          signal: controller.signal,
        });

        if (!res.ok) {
          throw new Error(`HTTP ${res.status}`);
        }

        let currentAssistant: ChatMessage = { ...assistantPlaceholder };
        const applyAssistantUpdate = (next: ChatMessage) => {
          currentAssistant = next;
          setMessages((prev) => prev.map((m) => (m.id === assistantId ? next : m)));
        };

        const ctype = res.headers.get("content-type") ?? "";
        if (!res.body || !ctype.includes("text/event-stream")) {
          const text = await res.text();
          const parsed = safeJson(text);
          const reply =
            typeof parsed?.content === "string"
              ? parsed.content
              : typeof parsed?.message === "string"
                ? parsed.message
                : text;
          applyAssistantUpdate({ ...currentAssistant, content: reply });
          onFinish?.(currentAssistant);
          return;
        }

        const reader = res.body.getReader();
        const decoder = new TextDecoder();
        let buffer = "";

        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          buffer += decoder.decode(value, { stream: true });

          const blocks = buffer.split(/\r?\n\r?\n/);
          buffer = blocks.pop() ?? "";
          for (const rawBlock of blocks) {
            const ev = parseSseBlock(rawBlock);
            if (!ev) continue;
            const parsed = extractDelta(ev.event, ev.data);
            if (parsed.error) {
              throw new Error(parsed.error);
            }
            if (parsed.toolCall) {
              const prevCalls = currentAssistant.toolCalls ?? [];
              applyAssistantUpdate({
                ...currentAssistant,
                toolCalls: [...prevCalls, parsed.toolCall],
              });
            }
            if (parsed.delta) {
              applyAssistantUpdate({
                ...currentAssistant,
                content:
                  parsed.done && currentAssistant.content.length === 0
                    ? parsed.delta
                    : parsed.done
                      ? currentAssistant.content
                      : currentAssistant.content + parsed.delta,
              });
            }
          }
        }

        if (buffer.trim().length > 0) {
          const ev = parseSseBlock(buffer);
          if (ev) {
            const parsed = extractDelta(ev.event, ev.data);
            if (parsed.error) throw new Error(parsed.error);
            if (parsed.delta && !parsed.done) {
              applyAssistantUpdate({
                ...currentAssistant,
                content: currentAssistant.content + parsed.delta,
              });
            }
          }
        }

        onFinish?.(currentAssistant);
      } catch (err) {
        if ((err as { name?: string })?.name !== "AbortError") {
          const msg = err instanceof Error ? err.message : String(err);
          setError(msg);
          onError?.(msg);
        }
      } finally {
        if (abortRef.current === controller) {
          abortRef.current = null;
        }
        setStreaming(false);
      }
    },
    [bodyExtra, endpoint, fetchImpl, headers, input, onError, onFinish, streaming],
  );

  return {
    messages,
    input,
    setInput,
    streaming,
    error,
    sendMessage,
    stop,
    reset,
  };
}
