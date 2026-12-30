import { useEffect, useRef, useState, type FormEvent } from "react";
import { api, streamMessage, type ChatMessage, type Conversation, type ToolCall } from "../api";
import { Markdown } from "../markdown";

const SUGGESTIONS = [
  "Where is my order SP-1002?",
  "How long do I have to return an item?",
  "I want a refund for SP-1001, the tent arrived torn",
  "Is a broken zip covered by the warranty?",
  "This is urgent, I need to speak to a human",
];

const TOOL_LABELS: Record<string, string> = {
  search_knowledge: "Searched the help center",
  lookup_order: "Looked up an order",
  create_ticket: "Opened a ticket",
  request_refund: "Requested refund approval",
};

function ToolChips({ tools }: { tools: ToolCall[] }) {
  if (!tools.length) return null;
  return (
    <div className="chips">
      {tools.map((t, i) => (
        <span key={i} className={t.ok ? "chip" : "chip bad"} title={JSON.stringify(t.input)}>
          🛠 {TOOL_LABELS[t.name] ?? t.name}
          {typeof t.input?.order_number === "string" ? ` · ${t.input.order_number}` : ""}
        </span>
      ))}
    </div>
  );
}

export default function Chat() {
  const [conversations, setConversations] = useState<Conversation[]>([]);
  const [current, setCurrent] = useState<number | null>(null);
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const bottom = useRef<HTMLDivElement>(null);

  const loadList = () => api<Conversation[]>("/api/chat/conversations").then(setConversations);
  useEffect(() => { loadList(); }, []);
  useEffect(() => { bottom.current?.scrollIntoView({ behavior: "smooth" }); }, [messages]);

  async function open(id: number) {
    setCurrent(id);
    setError("");
    const data = await api<{ messages: ChatMessage[] }>(`/api/chat/conversations/${id}`);
    setMessages(data.messages);
  }

  function startNew() {
    setCurrent(null);
    setMessages([]);
    setError("");
  }

  async function send(text: string) {
    if (!text.trim() || busy) return;
    setBusy(true);
    setError("");
    setInput("");
    try {
      let id = current;
      if (id === null) {
        id = (await api<Conversation>("/api/chat/conversations", { method: "POST" })).id;
        setCurrent(id);
      }
      setMessages((m) => [...m, { role: "user", text, tools: [] }]);
      await streamMessage(id, text, (event) => {
        setMessages((m) => {
          const next = [...m];
          const last = next[next.length - 1];
          if (event.type === "step") next.push({ role: "assistant", text: "", tools: [] });
          else if (event.type === "text" && last) next[next.length - 1] = { ...last, text: last.text + event.text };
          else if (event.type === "reset" && last) next[next.length - 1] = { ...last, text: "" };
          else if (event.type === "tool" && last)
            next[next.length - 1] = { ...last, tools: [...last.tools, { name: event.name, ok: event.ok, input: event.input }] };
          else if (event.type === "error") setError(event.detail);
          return next.filter((msg, i) => msg.text || msg.tools.length || i === next.length - 1);
        });
      });
      loadList();
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(false);
    }
  }

  function submit(e: FormEvent) {
    e.preventDefault();
    send(input);
  }

  async function refresh() {
    if (current !== null) await open(current);
  }

  return (
    <div className="chat">
      <aside className="threads">
        <button className="primary block" onClick={startNew}>+ New conversation</button>
        {conversations.map((c) => (
          <button key={c.id} className={c.id === current ? "thread active" : "thread"} onClick={() => open(c.id)}>
            <span className="thread-title">{c.title || "New conversation"}</span>
            {c.channel === "partner_api" && <span className="badge">API</span>}
          </button>
        ))}
      </aside>
      <section className="conversation">
        <div className="messages">
          {messages.length === 0 && (
            <div className="empty">
              <h2>How can I help?</h2>
              <p className="muted">The assistant searches help articles, looks up orders, opens tickets and asks a support lead before any refund.</p>
              <div className="suggestions">
                {SUGGESTIONS.map((s) => (
                  <button key={s} className="suggestion" onClick={() => send(s)}>{s}</button>
                ))}
              </div>
            </div>
          )}
          {messages.map((m, i) => (
            <div key={m.id ?? `live-${i}`} className={`bubble ${m.role}`}>
              {m.role === "notice" ? <span>🔔 {m.text}</span> : <Markdown text={m.text || (busy ? "…" : "")} />}
              <ToolChips tools={m.tools} />
            </div>
          ))}
          {error && <div className="error">{error}</div>}
          <div ref={bottom} />
        </div>
        <form className="composer" onSubmit={submit}>
          <input value={input} onChange={(e) => setInput(e.target.value)} placeholder="Ask about an order, a return, the warranty…" disabled={busy} maxLength={4000} />
          <button className="primary" disabled={busy || !input.trim()}>{busy ? "…" : "Send"}</button>
          {current !== null && <button type="button" className="ghost" onClick={refresh} title="Reload (shows approval updates)">↻</button>}
        </form>
      </section>
    </div>
  );
}
