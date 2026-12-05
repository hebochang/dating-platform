-- Apply to dating_interaction. A pair row serializes relationship and message changes.
CREATE TABLE IF NOT EXISTS interaction_pairs (
    first_user_id VARBINARY(64) NOT NULL,
    second_user_id VARBINARY(64) NOT NULL,
    first_liked BOOLEAN NOT NULL DEFAULT FALSE,
    second_liked BOOLEAN NOT NULL DEFAULT FALSE,
    first_blocked BOOLEAN NOT NULL DEFAULT FALSE,
    second_blocked BOOLEAN NOT NULL DEFAULT FALSE,
    match_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NULL,
    conversation_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NULL,
    matched_at DATETIME(6) NULL,
    activity_at DATETIME(6) NULL,
    latest_sequence BIGINT UNSIGNED NOT NULL DEFAULT 0,
    first_read_sequence BIGINT UNSIGNED NOT NULL DEFAULT 0,
    second_read_sequence BIGINT UNSIGNED NOT NULL DEFAULT 0,
    PRIMARY KEY (first_user_id, second_user_id),
    UNIQUE KEY uq_interaction_match (match_id),
    UNIQUE KEY uq_interaction_conversation (conversation_id),
    KEY idx_interaction_first_match (first_user_id, matched_at, match_id),
    KEY idx_interaction_second_match (second_user_id, matched_at, match_id),
    KEY idx_interaction_first_activity (first_user_id, activity_at, conversation_id),
    KEY idx_interaction_second_activity (second_user_id, activity_at, conversation_id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS interaction_messages (
    conversation_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    message_sequence BIGINT UNSIGNED NOT NULL,
    message_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    sender_id VARBINARY(64) NOT NULL,
    client_message_id VARBINARY(128) NOT NULL,
    content_text TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
    accepted_at DATETIME(6) NOT NULL,
    PRIMARY KEY (conversation_id, message_sequence),
    UNIQUE KEY uq_interaction_client_message (conversation_id, sender_id, client_message_id),
    CONSTRAINT fk_interaction_conversation FOREIGN KEY (conversation_id)
        REFERENCES interaction_pairs (conversation_id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS interaction_requests (
    actor_id VARBINARY(64) NOT NULL,
    operation VARBINARY(32) NOT NULL,
    request_key VARBINARY(128) NOT NULL,
    payload_hash BINARY(32) NOT NULL,
    response BLOB NULL,
    completed BOOLEAN NOT NULL DEFAULT FALSE,
    PRIMARY KEY (actor_id, operation, request_key)
) ENGINE=InnoDB;
