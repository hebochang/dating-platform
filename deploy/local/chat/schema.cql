USE dating_chat;

CREATE TABLE IF NOT EXISTS message_buckets (
    conversation text, bucket bigint, PRIMARY KEY (conversation, bucket)
);
CREATE TABLE IF NOT EXISTS message_history (
    conversation text, bucket bigint, seq bigint, body blob,
    PRIMARY KEY ((conversation, bucket), seq)
);
CREATE TABLE IF NOT EXISTS inbox_buckets (
    owner text, bucket bigint, PRIMARY KEY (owner, bucket)
);
CREATE TABLE IF NOT EXISTS inbox_deliveries (
    owner text, bucket bigint, cursor_id bigint, body blob,
    PRIMARY KEY ((owner, bucket), cursor_id)
);
CREATE TABLE IF NOT EXISTS device_positions (
    owner text, device text, cursor_id bigint, PRIMARY KEY ((owner, device))
);
