import { useEffect, useState } from "react";
import { api, type Order } from "../api";

export default function Orders() {
  const [orders, setOrders] = useState<Order[]>([]);
  useEffect(() => { api<Order[]>("/api/inbox/orders").then(setOrders); }, []);
  return (
    <div className="page">
      <h1>Orders</h1>
      <p className="muted">Demo shop data. The assistant reads it with its <code>lookup_order</code> tool.</p>
      <table>
        <thead>
          <tr><th>Order</th><th>Item</th><th>Customer</th><th>Total</th><th>Status</th><th>Tracking</th></tr>
        </thead>
        <tbody>
          {orders.map((o) => (
            <tr key={o.id}>
              <td><code>{o.number}</code></td>
              <td>{o.item}</td>
              <td>{o.customer_email}</td>
              <td>{(o.total_cents / 100).toFixed(2)} USD</td>
              <td><span className={`status ${o.status}`}>{o.status}</span></td>
              <td>{o.tracking_code ? `${o.carrier} ${o.tracking_code}` : "–"}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
