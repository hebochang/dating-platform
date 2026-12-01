-- 应用到 dating_core。
CREATE TABLE IF NOT EXISTS account_wechat_users (
    user_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    app_id VARBINARY(128) NOT NULL,
    open_id VARBINARY(128) NOT NULL,
    PRIMARY KEY (user_id),
    UNIQUE KEY uq_wechat_identity (app_id, open_id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS account_sessions (
    session_id BINARY(16) NOT NULL,
    login_code_hash BINARY(32) NOT NULL,
    login_request_hash BINARY(32) NOT NULL,
    user_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NULL,
    device_hash BINARY(32) NOT NULL,
    generation BIGINT UNSIGNED NOT NULL DEFAULT 0,
    issued_at BIGINT NOT NULL DEFAULT 0,
    expires_at BIGINT NOT NULL DEFAULT 0,
    refresh_hash BINARY(32) NULL,
    last_refresh_request BINARY(32) NULL,
    is_new_user BOOLEAN NOT NULL DEFAULT FALSE,
    PRIMARY KEY (session_id),
    UNIQUE KEY uq_session_login_code (login_code_hash),
    KEY idx_session_expires_at (expires_at),
    CONSTRAINT fk_session_wechat_user FOREIGN KEY (user_id) REFERENCES account_wechat_users(user_id)
) ENGINE=InnoDB;
