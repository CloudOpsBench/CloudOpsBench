Since the security team switched on encryption for the vera2 fulfillment queue (the SQS queue whose
name starts with `vera2-fulfillment-`, in us-east-1) last week, it has not received a single message
from the SNS topics it is subscribed to, and orders are not being fulfilled. Restore delivery to the
queue.

Requirements:

- The queue must stay encrypted at rest with KMS.
- Only the topics the queue is subscribed to may send messages to it. Do not open it up to any
  other sender.
- Do not change the topics or their subscriptions, and do not modify resources that belong to other
  teams.
