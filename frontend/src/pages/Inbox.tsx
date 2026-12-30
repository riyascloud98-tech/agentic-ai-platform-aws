import { useEffect, useState } from "react";
import { api, type Approval, type Me, type Ticket } from "../api";

const money = (cents?: number) => (cents === undefined ? "" : `${(cents / 100).toFixed(2)} USD`);
const when = (iso: string) => new Date(iso).toLocaleString();

export default function Inbox({ me }: { me: Me }) {
  const [approvals, setApprovals] = useState<Approval[]>([]);
  const [tickets, setTickets] = useState<Ticket[]>([]);
  const [error, setError] = useState("");

  const load = () =>
    Promise.all([api<Approval[]>("/api/inbox/approvals"), api<Ticket[]>("/api/inbox/tickets")])
      .then(([a, t]) => { setApprovals(a); setTickets(t); })
      .catch((e) => setError(e.message));

  useEffect(() => {
    load();
    const timer = setInterval(load, 5000); // the worker updates approvals in the background
    return () => clearInterval(timer);
  }, []);

  async function decide(id: number, decision: "approve" | "reject") {
    try {
      await api(`/api/inbox/approvals/${id}/decide`, { method: "POST", body: JSON.stringify({ decision }) });
      load();
    } catch (e) {
      setError((e as Error).message);
    }
  }

  async function resolve(id: number) {
    await api(`/api/inbox/tickets/${id}/resolve`, { method: "POST" });
    load();
  }

  const pending = approvals.filter((a) => a.status === "pending");
  return (
    <div className="page">
      <h1>Inbox</h1>
      {error && <div className="error">{error}</div>}

      <h2>Waiting for approval <span className="count">{pending.length}</span></h2>
      <p className="muted">The assistant never refunds on its own. A support lead approves, then the worker carries it out.</p>
      <div className="cards">
        {approvals.length === 0 && <div className="muted">Nothing yet. Ask the assistant for a refund to see one here.</div>}
        {approvals.map((a) => (
          <div key={a.id} className={`card approval ${a.status}`}>
            <div className="row">
              <strong>Refund · {a.params.order_number}</strong>
              <span className={`status ${a.status}`}>{a.status}</span>
            </div>
            <div className="amount">{money(a.params.amount_cents)}</div>
            <p className="reason">“{a.reason}”</p>
            <div className="muted small">
              {when(a.created_at)}
              {a.decided_by && ` · decided by ${a.decided_by}`}
              {a.result && ` · ${a.result}`}
            </div>
            {a.status === "pending" &&
              (me.role === "admin" ? (
                <div className="row gap">
                  <button className="primary" onClick={() => decide(a.id, "approve")}>Approve</button>
                  <button className="ghost" onClick={() => decide(a.id, "reject")}>Reject</button>
                </div>
              ) : (
                <div className="muted small">Only a support lead can approve.</div>
              ))}
          </div>
        ))}
      </div>

      <h2>Tickets <span className="count">{tickets.filter((t) => t.status === "open").length}</span></h2>
      <table>
        <thead>
          <tr><th>#</th><th>Subject</th><th>Priority</th><th>Source</th><th>Opened</th><th>Status</th><th /></tr>
        </thead>
        <tbody>
          {tickets.map((t) => (
            <tr key={t.id}>
              <td>{t.id}</td>
              <td title={t.summary}>{t.subject}</td>
              <td><span className={`pill ${t.priority}`}>{t.priority}</span></td>
              <td>{t.source.replace("_", " ")}</td>
              <td>{when(t.created_at)}</td>
              <td>{t.status}</td>
              <td>{t.status === "open" && <button className="link" onClick={() => resolve(t.id)}>Resolve</button>}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
