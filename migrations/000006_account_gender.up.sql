-- Apply to dating_core after the accounts table is available.
CREATE TABLE IF NOT EXISTS account_genders (
    user_id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL PRIMARY KEY,
    gender TINYINT UNSIGNED NOT NULL,
    CONSTRAINT chk_account_gender CHECK (gender IN (1, 2)),
    CONSTRAINT fk_gender_account FOREIGN KEY (user_id) REFERENCES accounts(user_id) ON DELETE CASCADE
) ENGINE=InnoDB;
