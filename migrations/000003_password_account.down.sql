-- 在 dating_core 中执行，回退前暂停账号写入。已产生密码账号时保留表与数据并报错。
DROP PROCEDURE IF EXISTS revert_password_accounts;
DELIMITER //
CREATE PROCEDURE revert_password_accounts()
BEGIN
    IF EXISTS(SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'account_password_users') THEN
        IF EXISTS(SELECT 1 FROM account_password_users LIMIT 1) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Password accounts exist: retain schema 000003 and deploy a compatible account-rpc';
        END IF;
    END IF;
    IF EXISTS(SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'accounts') THEN
        IF EXISTS(SELECT 1 FROM accounts AS a LEFT JOIN account_wechat_users AS w ON w.user_id = a.user_id WHERE w.user_id IS NULL) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Accounts without a WeChat identity exist: retain schema 000003';
        END IF;
    END IF;
    IF NOT EXISTS(SELECT 1 FROM information_schema.referential_constraints
                  WHERE constraint_schema = DATABASE() AND table_name = 'account_sessions' AND constraint_name = 'fk_session_wechat_user') THEN
        ALTER TABLE account_sessions ADD CONSTRAINT fk_session_wechat_user
            FOREIGN KEY (user_id) REFERENCES account_wechat_users(user_id);
    END IF;
    IF EXISTS(SELECT 1 FROM information_schema.referential_constraints
              WHERE constraint_schema = DATABASE() AND table_name = 'account_sessions' AND constraint_name = 'fk_session_account') THEN
        ALTER TABLE account_sessions DROP FOREIGN KEY fk_session_account;
    END IF;
    DROP TABLE IF EXISTS account_password_users;
    DROP TABLE IF EXISTS accounts;
END//
DELIMITER ;
CALL revert_password_accounts();
DROP PROCEDURE revert_password_accounts;
