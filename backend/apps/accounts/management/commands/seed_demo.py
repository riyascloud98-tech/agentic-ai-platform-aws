"""Create a demo tenant with users, help articles and orders.

Idempotent: safe to run on every deploy. Passwords come from the environment,
never from the code."""

import os
from datetime import timedelta
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError
from django.utils import timezone

from apps.accounts.models import ApiKey, Tenant, User
from apps.inbox.models import Order
from apps.jobs.queue import enqueue
from apps.knowledge import storage
from apps.knowledge.models import Document

SEED_DIR = Path(__file__).resolve().parents[4] / "seed" / "help"

ORDERS = [
    ("SP-1001", "maya@example.com", "Trailhead 2-person tent", 18900, "delivered", "UPS", "1Z999AA10123456784", 12),
    ("SP-1002", "maya@example.com", "Summit 40L backpack", 12900, "shipped", "FedEx", "7712 3456 7890", 3),
    ("SP-1003", "leo@example.com", "Down sleeping bag -5C", 21900, "processing", "", "", 1),
    ("SP-1004", "leo@example.com", "Titanium camping stove", 6900, "delivered", "DHL", "JD014600006281234567", 25),
    ("SP-1005", "ana@example.com", "Insulated water bottle 1L", 2900, "cancelled", "", "", 8),
    ("SP-1006", "ana@example.com", "Rain shell jacket", 15900, "shipped", "UPS", "1Z999AA10123456799", 2),
]


class Command(BaseCommand):
    help = "Seed the demo tenant (users, help articles, orders)."

    def add_arguments(self, parser):
        parser.add_argument(
            "--with-api-key", action="store_true", help="Also issue a partner API key and print it once"
        )

    def handle(self, *args, with_api_key: bool, **options):
        password = os.environ.get("DEMO_USER_PASSWORD")
        if not password or len(password) < 10:
            raise CommandError("Set DEMO_USER_PASSWORD (10+ characters) for the demo users.")

        tenant, _ = Tenant.objects.get_or_create(slug="northwind-outdoor", defaults={"name": "Northwind Outdoor Gear"})
        for username, first, role in (("lead", "Lena", User.Role.ADMIN), ("agent", "Omar", User.Role.AGENT)):
            user, created = User.objects.get_or_create(
                username=username, defaults={"tenant": tenant, "role": role, "first_name": first}
            )
            if created:
                user.set_password(password)
                user.save()
                self.stdout.write(f"created user {username} ({role})")

        for path in sorted(SEED_DIR.glob("*.md")):
            title = path.read_text(encoding="utf-8").splitlines()[0].lstrip("# ").strip()
            if Document.objects.filter(tenant=tenant, title=title).exists():
                continue
            key = f"tenants/{tenant.id}/documents/seed-{path.stem}.txt"
            data = path.read_bytes()
            storage.put(key, data)
            doc = Document.objects.create(tenant=tenant, title=title, storage_key=key, size_bytes=len(data))
            enqueue("ingest_document", {"document_id": doc.id})
            self.stdout.write(f"queued help article: {title}")

        now = timezone.now()
        for number, email, item, cents, status, carrier, tracking, days_ago in ORDERS:
            Order.objects.get_or_create(
                tenant=tenant,
                number=number,
                defaults=dict(
                    customer_email=email,
                    item=item,
                    total_cents=cents,
                    status=status,
                    carrier=carrier,
                    tracking_code=tracking,
                    placed_at=now - timedelta(days=days_ago),
                ),
            )

        if with_api_key:
            _, raw = ApiKey.issue(tenant=tenant, name="demo partner key")
            self.stdout.write(f"partner API key (shown once): {raw}")
        self.stdout.write(self.style.SUCCESS("demo data ready"))
