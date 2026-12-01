-- 在 dating_core 中执行。升级时先暂停账号写入，迁移后启动支持两种账号的 account-rpc。
CREATE TABLE IF NOT EXISTS accounts (
    user_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL PRIMARY KEY
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS account_password_users (
    username VARBINARY(32) NOT NULL PRIMARY KEY,
    user_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    password_hash VARBINARY(60) NOT NULL,
    failed_attempts INT UNSIGNED NOT NULL DEFAULT 0,
    locked_until BIGINT NOT NULL DEFAULT 0,
    UNIQUE KEY uq_password_user (user_id),
    CONSTRAINT fk_password_account FOREIGN KEY (user_id) REFERENCES accounts(user_id)
) ENGINE=InnoDB;

INSERT INTO accounts (user_id)
SELECT w.user_id FROM account_wechat_users AS w
LEFT JOIN accounts AS a ON a.user_id = w.user_id
WHERE a.user_id IS NULL;

-- 先添加新外键，再移除旧外键。中途退出时仍有完整性约束，脚本可以重跑。
SET @account_migration = IF(
    EXISTS(SELECT 1 FROM information_schema.referential_constraints
           WHERE constraint_schema = DATABASE() AND table_name = 'account_sessions'
             AND constraint_name = 'fk_session_account'),
    'DO 0',
    'ALTER TABLE account_sessions ADD CONSTRAINT fk_session_account FOREIGN KEY (user_id) REFERENCES accounts(user_id)'
);
PREPARE migrate_account FROM @account_migration;
EXECUTE migrate_account;
DEALLOCATE PREPARE migrate_account;

SET @account_migration = IF(
    EXISTS(SELECT 1 FROM information_schema.referential_constraints
           WHERE constraint_schema = DATABASE() AND table_name = 'account_sessions'
             AND constraint_name = 'fk_session_wechat_user'),
    'ALTER TABLE account_sessions DROP FOREIGN KEY fk_session_wechat_user',
    'DO 0'
);
PREPARE migrate_account FROM @account_migration;
EXECUTE migrate_account;
DEALLOCATE PREPARE migrate_account;
