-- Destructive rollback. Export and reconcile pending events before applying.
DROP TABLE IF EXISTS platform_event_receipts;
DROP TABLE IF EXISTS platform_outbox;
