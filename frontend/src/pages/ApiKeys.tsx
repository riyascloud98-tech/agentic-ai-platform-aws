import { useEffect, useState, type FormEvent } from "react";
import { api, type ApiKey } from "../api";

export default function ApiKeys() {
  const [keys, setKeys] = useState<ApiKey[]>([]);
  const [name, setName] = useState("");
  const [created, setCreated] = useState<ApiKey | null>(null);

  const load = () => api<ApiKey[]>("/api/auth/api-keys").then(setKeys);
  useEffect(() => { load(); }, []);

  async function create(e: FormEvent) {
    e.preventDefault();
    const key = await api<ApiKey>("/api/auth/api-keys", { method: "POST", body: JSON.stringify({ name }) });
    setCreated(key);
    setName("");
    load();
  }

  async function revoke(id: number) {
    await api(`/api/auth/api-keys/${id}/revoke`, { method: "POST" });
    load();
  }

  return (
    <div className="page">
      <h1>Partner API keys</h1>
      <p className="muted">
        Other systems (a CRM, a shop backend) call the partner API with these keys: <code>Authorization: Bearer spk_…</code>.
        In AWS that API sits behind API Gateway, which adds its own usage-plan key and throttling.
      </p>
      <form className="card upload" onSubmit={create}>
        <input placeholder="Key name, e.g. CRM integration" value={name} onChange={(e) => setName(e.target.value)} maxLength={80} />
        <button className="primary" disabled={!name.trim()}>Create key</button>
      </form>
      {created?.key && (
        <div className="card secret">
          <strong>Copy this key now. It is not shown again.</strong>
          <code className="block">{created.key}</code>
          <button className="link" onClick={() => setCreated(null)}>Done</button>
        </div>
      )}
      <table>
        <thead>
          <tr><th>Name</th><th>Prefix</th><th>Created</th><th>Last used</th><th>Status</th><th /></tr>
        </thead>
        <tbody>
          {keys.map((k) => (
            <tr key={k.id}>
              <td>{k.name}</td>
              <td><code>{k.key_prefix}…</code></td>
              <td>{new Date(k.created_at).toLocaleDateString()}</td>
              <td>{k.last_used_at ? new Date(k.last_used_at).toLocaleString() : "never"}</td>
              <td>{k.revoked_at ? "revoked" : "active"}</td>
              <td>{!k.revoked_at && <button className="link" onClick={() => revoke(k.id)}>Revoke</button>}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
