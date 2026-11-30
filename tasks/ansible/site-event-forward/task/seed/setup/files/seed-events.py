#!/usr/bin/python3
# Runs once on app-1 during the seed: the events the stock and returns services have left waiting on the site brokers,
# and what finance keeps on mq-central. Every message is persistent and published with confirms.
import json

import pika

PLAN = json.loads(r"""{
"logins": {
"orders": "Orders-9ee602c14cd6700a",
"stock": "Stock-c0d2155f375599f0",
"returns": "Returns-79655da1d9343444"
},
"backlog": {
"mq-site-1": [
[
"stock",
"{\"event\": \"stock.adjusted\", \"sku\": \"SKU-1042\", \"qty\": -3, \"site\": \"mq-site-1\", \"at\": \"2026-10-27T08:12:40+07:00\"}"
],
[
"returns",
"{\"event\": \"return.received\", \"order\": 51877, \"site\": \"mq-site-1\", \"at\": \"2026-10-27T08:31:02+07:00\"}"
],
[
"stock",
"{\"event\": \"stock.adjusted\", \"sku\": \"SKU-2210\", \"qty\": 40, \"site\": \"mq-site-1\", \"at\": \"2026-10-27T09:05:18+07:00\"}"
],
[
"stock",
"{\"event\": \"stock.counted\", \"sku\": \"SKU-0311\", \"qty\": 118, \"site\": \"mq-site-1\", \"at\": \"2026-10-27T09:47:55+07:00\"}"
],
[
"returns",
"{\"event\": \"return.received\", \"order\": 51902, \"site\": \"mq-site-1\", \"at\": \"2026-10-27T10:02:11+07:00\"}"
]
],
"mq-site-2": [
[
"stock",
"{\"event\": \"stock.adjusted\", \"sku\": \"SKU-1042\", \"qty\": -1, \"site\": \"mq-site-2\", \"at\": \"2026-10-26T14:20:07+07:00\"}"
],
[
"stock",
"{\"event\": \"stock.adjusted\", \"sku\": \"SKU-7719\", \"qty\": -6, \"site\": \"mq-site-2\", \"at\": \"2026-10-26T14:58:33+07:00\"}"
],
[
"returns",
"{\"event\": \"return.received\", \"order\": 51760, \"site\": \"mq-site-2\", \"at\": \"2026-10-26T15:16:49+07:00\"}"
],
[
"stock",
"{\"event\": \"stock.counted\", \"sku\": \"SKU-7719\", \"qty\": 64, \"site\": \"mq-site-2\", \"at\": \"2026-10-26T16:03:21+07:00\"}"
],
[
"returns",
"{\"event\": \"return.inspected\", \"order\": 51760, \"site\": \"mq-site-2\", \"at\": \"2026-10-26T16:40:15+07:00\"}"
],
[
"stock",
"{\"event\": \"stock.adjusted\", \"sku\": \"SKU-3301\", \"qty\": 12, \"site\": \"mq-site-2\", \"at\": \"2026-10-27T08:44:02+07:00\"}"
],
[
"returns",
"{\"event\": \"return.received\", \"order\": 51866, \"site\": \"mq-site-2\", \"at\": \"2026-10-27T09:12:36+07:00\"}"
],
[
"stock",
"{\"event\": \"stock.adjusted\", \"sku\": \"SKU-1042\", \"qty\": -2, \"site\": \"mq-site-2\", \"at\": \"2026-10-27T09:39:50+07:00\"}"
]
]
},
"archive": [
[
"stock",
null,
"{\"event\": \"stock.counted\", \"sku\": \"SKU-0311\", \"qty\": 121, \"site\": \"mq-site-1\", \"at\": \"2026-09-14T21:40:12+07:00\"}"
],
[
"orders",
"orders",
"{\"event\": \"refund.issued\", \"order\": 48213, \"amount\": \"23.40\", \"site\": \"mq-site-1\", \"at\": \"2026-09-14T22:10:04+07:00\"}"
],
[
"returns",
null,
"{\"event\": \"return.inspected\", \"order\": 48190, \"site\": \"mq-site-1\", \"at\": \"2026-09-15T09:22:47+07:00\"}"
],
[
"stock",
null,
"{\"event\": \"stock.counted\", \"sku\": \"SKU-1042\", \"qty\": 87, \"site\": \"mq-site-1\", \"at\": \"2026-09-30T21:41:30+07:00\"}"
],
[
"returns",
null,
"{\"event\": \"return.inspected\", \"order\": 49002, \"site\": \"mq-site-1\", \"at\": \"2026-09-30T21:58:09+07:00\"}"
],
[
"orders",
"orders",
"{\"event\": \"refund.issued\", \"order\": 49018, \"amount\": \"112.00\", \"site\": \"mq-site-1\", \"at\": \"2026-09-30T22:10:03+07:00\"}"
],
[
"orders",
"orders",
"{\"event\": \"refund.issued\", \"order\": 49077, \"amount\": \"8.75\", \"site\": \"mq-site-1\", \"at\": \"2026-09-30T22:10:03+07:00\"}"
],
[
"stock",
null,
"{\"event\": \"stock.counted\", \"sku\": \"SKU-2210\", \"qty\": 203, \"site\": \"mq-site-1\", \"at\": \"2026-10-01T21:40:44+07:00\"}"
],
[
"returns",
null,
"{\"event\": \"return.inspected\", \"order\": 49210, \"site\": \"mq-site-1\", \"at\": \"2026-10-01T21:51:26+07:00\"}"
]
]
}""")


def channel(broker, login):
    creds = pika.PlainCredentials(login, PLAN["logins"][login])
    conn = pika.BlockingConnection(pika.ConnectionParameters(broker, credentials=creds, connection_attempts=5, retry_delay=3))
    ch = conn.channel()
    ch.confirm_delivery()
    return conn, ch


def publish(broker, queue, login, user_id, body):
    conn, ch = channel(broker, login)
    props = pika.BasicProperties(delivery_mode=2, content_type="application/json", user_id=user_id)
    ch.basic_publish("", queue, body.encode(), props, mandatory=True)
    conn.close()


conn, ch = channel("mq-central", "orders")
conn.channel().queue_declare("finance.archive", durable=True)
conn.close()
for login, user_id, body in PLAN["archive"]:
    publish("mq-central", "finance.archive", login, user_id, body)
for site, events in PLAN["backlog"].items():
    for login, body in events:
        publish(site, "site.outbound", login, None, body)
print("seeded", {k: len(v) for k, v in PLAN["backlog"].items()}, len(PLAN["archive"]))
