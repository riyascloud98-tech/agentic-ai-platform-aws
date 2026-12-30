from django.urls import path

from . import views

urlpatterns = [
    path("tickets", views.tickets),
    path("tickets/<int:ticket_id>/resolve", views.resolve_ticket),
    path("approvals", views.approvals),
    path("approvals/<int:approval_id>/decide", views.decide_approval),
    path("orders", views.orders),
]
