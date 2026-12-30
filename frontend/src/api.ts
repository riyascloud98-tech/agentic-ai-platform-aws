// Talks to the internal API (/api/...). Tokens are kept in sessionStorage, so
// they are gone when the tab closes.

export type Me = { username: string; name: string; role: "admin" | "agent"; tenant: { id: number; name: string } };
export type ToolCall = { name: string; ok: boolean; input: Record<string, unknown> };
export type ChatMessage = { id?: number; role: "user" | "assistant" | "notice"; text: string; tools: ToolCall[] };
export type Conversation = { id: number; title: string; channel: string; updated_at: string };
export type Doc = { id: number; title: string; size_bytes: number; status: string; chunk_count: number; error: string; created_at: string };
export type Approval = {
  id: number; action: string; params: { order_number?: string; amount_cents?: number }; reason: string;
  status: string; decided_by: string | null; result: string; created_at: string; conversation: number | null;
};
export type Ticket = { id: number; subject: string; summary: string; priority: string; status: string; source: string; created_at: string };
export type Order = { id: number; number: string; customer_email: string; item: string; total_cents: number; status: string; carrier: string; tracking_code: string; placed_at: string };
export type ApiKey = { id: number; name: string; key_prefix: string; created_at: string; last_used_at: string | null; revoked_at: string | null; key?: string };

export class ApiError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

const store = sessionStorage;
let onSignedOut: () => void = () => {};
export const setSignedOutHandler = (fn: () => void) => (onSignedOut = fn);
export const isSignedIn = () => Boolean(store.getItem("access"));

export async function login(username: string, password: string) {
  const res = await fetch("/api/auth/login", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ username, password }),
  });
  if (!res.ok) throw new ApiError(res.status, "Wrong username or password");
  const tokens = await res.json();
  store.setItem("access", tokens.access);
  store.setItem("refresh", tokens.refresh);
}

export function logout() {
  store.clear();
  onSignedOut();
}

async function refreshAccess(): Promise<boolean> {
  const refresh = store.getItem("refresh");
  if (!refresh) return false;
  const res = await fetch("/api/auth/refresh", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ refresh }),
  });
  if (!res.ok) return false;
  store.setItem("access", (await res.json()).access);
  return true;
}

async function authorized(path: string, init: RequestInit = {}): Promise<Response> {
  const send = () =>
    fetch(path, { ...init, headers: { ...(init.headers || {}), Authorization: `Bearer ${store.getItem("access")}` } });
  let res = await send();
  if (res.status === 401 && (await refreshAccess())) res = await send();
  if (res.status === 401) {
    logout();
    throw new ApiError(401, "Signed out");
  }
  return res;
}

export async function api<T>(path: string, init: RequestInit = {}): Promise<T> {
  const headers = init.body && !(init.body instanceof FormData) ? { "Content-Type": "application/json" } : undefined;
  const res = await authorized(path, { ...init, headers: { ...headers, ...(init.headers || {}) } });
  if (!res.ok) {
    let detail = res.statusText;
    try {
      detail = (await res.json()).detail ?? detail;
    } catch {
      /* not JSON */
    }
    throw new ApiError(res.status, detail);
  }
  return (res.status === 204 ? undefined : await res.json()) as T;
}

export type StreamEvent =
  | { type: "step" }
  | { type: "text"; text: string }
  | { type: "reset" }
  | { type: "tool"; name: string; ok: boolean; input: Record<string, unknown> }
  | { type: "done"; steps: number }
  | { type: "error"; detail: string };

/** POST a chat message and read the Server-Sent Events answer as it streams. */
export async function streamMessage(conversationId: number, content: string, onEvent: (e: StreamEvent) => void) {
  const res = await authorized(`/api/chat/conversations/${conversationId}/messages`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Accept: "text/event-stream" },
    body: JSON.stringify({ content }),
  });
  if (!res.ok || !res.body) {
    let detail = "The assistant is unavailable right now.";
    try {
      detail = (await res.json()).detail ?? detail;
    } catch {
      /* not JSON */
    }
    throw new ApiError(res.status, detail);
  }
  const reader = res.body.pipeThrough(new TextDecoderStream()).getReader();
  let buffer = "";
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    buffer += value;
    let end: number;
    while ((end = buffer.indexOf("\n\n")) >= 0) {
      const frame = buffer.slice(0, end);
      buffer = buffer.slice(end + 2);
      const data = frame.split("\n").find((line) => line.startsWith("data: "));
      if (data) onEvent(JSON.parse(data.slice(6)) as StreamEvent);
    }
  }
}
