CREATE TABLE IF NOT EXISTS chat_acceptance (
    conversation_id text,
    entry_key text,
    latest_sequence bigint,
    request_hash blob,
    accepted_event blob,
    PRIMARY KEY ((conversation_id), entry_key)
);

ALTER TABLE chat_acceptance ADD IF NOT EXISTS access_open boolean;
ALTER TABLE chat_acceptance ADD IF NOT EXISTS access_epoch text;
ALTER TABLE chat_acceptance ADD IF NOT EXISTS first_user_id text;
ALTER TABLE chat_acceptance ADD IF NOT EXISTS second_user_id text;
ALTER TABLE chat_acceptance ADD IF NOT EXISTS legacy_sequence bigint;

CREATE TABLE IF NOT EXISTS chat_conversation_heads (
    user_id text,
    conversation_id text,
    body blob,
    PRIMARY KEY ((user_id), conversation_id)
);

CREATE TABLE IF NOT EXISTS chat_peer_delivered (
    sender_id text,
    conversation_id text,
    last_delivered bigint,
    PRIMARY KEY ((sender_id), conversation_id)
);

CREATE TABLE IF NOT EXISTS chat_read_positions (
    user_id text,
    conversation_id text,
    perspective text,
    read_sequence bigint,
    PRIMARY KEY ((user_id), conversation_id, perspective)
);
