CREATE DATABASE IF NOT EXISTS dating_core CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE IF NOT EXISTS dating_interaction CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE IF NOT EXISTS dating_game CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
GRANT ALL PRIVILEGES ON dating_core.* TO 'dating'@'%';
GRANT ALL PRIVILEGES ON dating_interaction.* TO 'dating'@'%';
GRANT ALL PRIVILEGES ON dating_game.* TO 'dating'@'%';
