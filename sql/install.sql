-- ez_donations creates and updates these itself on start (server/database.lua). Here for reference.

CREATE TABLE IF NOT EXISTS `redeem` (
    `id` INT(11) NOT NULL AUTO_INCREMENT,
    `code` VARCHAR(255) NOT NULL,
    `type` VARCHAR(50) NULL DEFAULT NULL,
    `value` TEXT NULL DEFAULT NULL,
    `fivemid` INT(11) NULL DEFAULT NULL,
    `label` VARCHAR(100) NULL DEFAULT NULL,
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`) USING BTREE,
    INDEX `code` (`code`),
    INDEX `fivemid` (`fivemid`)
) COLLATE='utf8mb3_general_ci';

CREATE TABLE IF NOT EXISTS `tier_subs` (
    `id` INT(11) NOT NULL AUTO_INCREMENT,
    `discordid` VARCHAR(255) NULL DEFAULT NULL,
    `fivemid` VARCHAR(20) NULL DEFAULT NULL,
    `tier` VARCHAR(50) NOT NULL,
    `code` VARCHAR(255) NULL DEFAULT NULL,
    `last_updated` TIMESTAMP NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
    PRIMARY KEY (`id`) USING BTREE,
    UNIQUE INDEX `discordid_tier` (`discordid`, `tier`) USING BTREE,
    UNIQUE INDEX `fivemid_tier` (`fivemid`, `tier`) USING BTREE
) COLLATE='utf8mb4_general_ci' ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `ez_donations_links` (
    `fivemid` VARCHAR(20) NOT NULL,
    `discordid` VARCHAR(32) NOT NULL,
    `how` VARCHAR(10) NOT NULL DEFAULT 'login',
    `linked_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`fivemid`),
    INDEX `discordid` (`discordid`)
) COLLATE='utf8mb4_general_ci' ENGINE=InnoDB;
