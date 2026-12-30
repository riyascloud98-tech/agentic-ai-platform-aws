import { useEffect, useState, type FormEvent } from "react";
import { api, type Doc, type Me } from "../api";

export default function Knowledge({ me }: { me: Me }) {
  const [docs, setDocs] = useState<Doc[]>([]);
  const [file, setFile] = useState<File | null>(null);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const load = () => api<Doc[]>("/api/knowledge/documents").then(setDocs).catch((e) => setError(e.message));
  useEffect(() => { load(); }, []);
  useEffect(() => {
    if (!docs.some((d) => d.status === "processing")) return;
    const timer = setTimeout(load, 1500); // the worker is still indexing
    return () => clearTimeout(timer);
  }, [docs]);

  async function upload(e: FormEvent) {
    e.preventDefault();
    if (!file) return;
    setBusy(true);
    setError("");
    try {
      const body = new FormData();
      body.append("file", file);
      await api("/api/knowledge/documents/upload", { method: "POST", body });
      setFile(null);
      (e.target as HTMLFormElement).reset();
      load();
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function remove(id: number) {
    await api(`/api/knowledge/documents/${id}`, { method: "DELETE" });
    load();
  }

  return (
    <div className="page">
      <h1>Knowledge base</h1>
      <p className="muted">Help articles the assistant answers from. Uploads go to storage (S3 in AWS); the worker splits and indexes them for search.</p>
      {me.role === "admin" && (
        <form className="card upload" onSubmit={upload}>
          <input type="file" accept=".md,.txt" onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
          <button className="primary" disabled={!file || busy}>{busy ? "Uploading…" : "Upload"}</button>
          <span className="muted small">Markdown or text, up to 1 MB</span>
        </form>
      )}
      {error && <div className="error">{error}</div>}
      <table>
        <thead>
          <tr><th>Title</th><th>Status</th><th>Passages</th><th>Size</th><th>Added</th><th /></tr>
        </thead>
        <tbody>
          {docs.map((d) => (
            <tr key={d.id}>
              <td>{d.title}</td>
              <td><span className={`status ${d.status}`} title={d.error}>{d.status}</span></td>
              <td>{d.chunk_count}</td>
              <td>{(d.size_bytes / 1024).toFixed(1)} KB</td>
              <td>{new Date(d.created_at).toLocaleDateString()}</td>
              <td>{me.role === "admin" && <button className="link" onClick={() => remove(d.id)}>Delete</button>}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
