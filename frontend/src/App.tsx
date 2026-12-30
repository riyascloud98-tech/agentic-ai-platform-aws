import { useEffect, useState } from "react";
import { api, isSignedIn, logout, setSignedOutHandler, type Me } from "./api";
import ApiKeys from "./pages/ApiKeys";
import Chat from "./pages/Chat";
import Inbox from "./pages/Inbox";
import Knowledge from "./pages/Knowledge";
import Login from "./pages/Login";
import Orders from "./pages/Orders";

const PAGES = [
  { id: "chat", label: "Assistant", icon: "💬" },
  { id: "inbox", label: "Inbox", icon: "📥" },
  { id: "knowledge", label: "Knowledge", icon: "📚" },
  { id: "orders", label: "Orders", icon: "📦" },
  { id: "keys", label: "API keys", icon: "🔑", adminOnly: true },
] as const;
type PageId = (typeof PAGES)[number]["id"];

export default function App() {
  const [me, setMe] = useState<Me | null>(null);
  const [signedIn, setSignedIn] = useState(isSignedIn());
  const [page, setPage] = useState<PageId>("chat");

  useEffect(() => setSignedOutHandler(() => { setSignedIn(false); setMe(null); }), []);
  useEffect(() => {
    if (signedIn) api<Me>("/api/auth/me").then(setMe).catch(() => setSignedIn(false));
  }, [signedIn]);

  if (!signedIn) return <Login onSignedIn={() => setSignedIn(true)} />;
  if (!me) return <div className="center muted">Loading…</div>;

  return (
    <div className="shell">
      <nav className="nav">
        <div className="brand">
          <span className="logo">✈</span> SupportPilot
        </div>
        <div className="tenant">{me.tenant.name}</div>
        {PAGES.filter((p) => !("adminOnly" in p) || me.role === "admin").map((p) => (
          <button key={p.id} className={page === p.id ? "nav-item active" : "nav-item"} onClick={() => setPage(p.id)}>
            <span>{p.icon}</span> {p.label}
          </button>
        ))}
        <div className="nav-foot">
          <div>{me.name}</div>
          <div className="muted small">{me.role === "admin" ? "Support lead" : "Support agent"}</div>
          <button className="link" onClick={logout}>Sign out</button>
        </div>
      </nav>
      <main className="main">
        {page === "chat" && <Chat />}
        {page === "inbox" && <Inbox me={me} />}
        {page === "knowledge" && <Knowledge me={me} />}
        {page === "orders" && <Orders />}
        {page === "keys" && <ApiKeys />}
      </main>
    </div>
  );
}
