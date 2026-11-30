#!/usr/bin/python3
"""One day of the shop's mail for the seeded history: hands relay-1 one message per address over SMTP, with the
envelope sender bounces@shop.test, as the shop (order notices) and the newsletter tool send it. The job is JSON on
stdin: {"mail": [{"to": ADDRESS, "kind": "order" | "news"}, ...]}."""

import json
import random
import smtplib
import sys
from email.message import EmailMessage
from email.utils import formatdate, make_msgid

job = json.load(sys.stdin)
with smtplib.SMTP("relay-1", 25, local_hostname="app-1.shop.test", timeout=30) as client:
    for item in job["mail"]:
        msg = EmailMessage()
        if item["kind"] == "news":
            msg["From"] = "Shop News <news@shop.test>"
            msg["Subject"] = "Shop news: what is new this month"
            body = "New in the shop this month: winter boots, wool socks and a few more things.\n"
        else:
            number = random.randrange(10000, 99999)
            msg["From"] = "Shop <orders@shop.test>"
            msg["Subject"] = "Your order %d has shipped" % number
            body = "Your order %d is on its way. Thank you for shopping with us.\n" % number
        msg["To"] = item["to"]
        msg["Date"] = formatdate(localtime=False)
        msg["Message-ID"] = make_msgid(domain="shop.test")
        msg.set_content(body)
        client.send_message(msg, from_addr="bounces@shop.test", to_addrs=[item["to"]])
print(len(job["mail"]))
