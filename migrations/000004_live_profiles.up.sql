-- Apply to dating_core.
CREATE TABLE IF NOT EXISTS account_public_profiles (
    user_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL PRIMARY KEY,
    city VARCHAR(64) NOT NULL DEFAULT '',
    age TINYINT UNSIGNED NOT NULL DEFAULT 0,
    document JSON NOT NULL,
    version BIGINT UNSIGNED NOT NULL,
    KEY idx_public_profiles_city (city, user_id),
    CONSTRAINT fk_public_profile_account FOREIGN KEY (user_id) REFERENCES accounts(user_id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS account_profile_edits (
    user_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    idempotency_key VARBINARY(128) NOT NULL,
    request_digest BINARY(32) NOT NULL,
    document JSON NOT NULL,
    version BIGINT UNSIGNED NOT NULL,
    PRIMARY KEY (user_id, idempotency_key),
    CONSTRAINT fk_profile_edit_account FOREIGN KEY (user_id) REFERENCES accounts(user_id) ON DELETE CASCADE
) ENGINE=InnoDB;
