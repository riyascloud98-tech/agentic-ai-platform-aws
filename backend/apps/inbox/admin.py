from django.contrib import admin

from .models import Approval, Order, Ticket

admin.site.register(Order)
admin.site.register(Ticket)
admin.site.register(Approval)
