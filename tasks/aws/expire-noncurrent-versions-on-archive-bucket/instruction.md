Storage costs for the vera2 audit exports bucket (the S3 bucket whose name starts with
`vera2-audit-exports-`, in us-east-1) keep growing. The bucket is versioned, and old object versions
and delete markers are never cleaned up.

Add lifecycle management to that bucket so that, under every top-level prefix of the bucket except
`ledger/`:

- every noncurrent object version is permanently deleted 30 days after it becomes noncurrent, and
- expired object delete markers are removed.

Everything under `ledger/` is under audit retention: lifecycle must never expire or permanently
delete any version of those objects.

Everything the bucket's existing lifecycle rules do today must keep working. Keep versioning
enabled, do not add expiration of current object versions, and do not change any other bucket.
