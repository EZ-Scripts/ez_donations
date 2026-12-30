-- * ==================================================
-- * Tables, and the changes older databases need. Only ever ADDS columns / indexes or lets a
-- * column be empty: nothing is dropped or deleted here. Prints what it changed.
-- * ==================================================

DatabaseReady = false

local function scalar(sql, params)
    return tonumber(MySQL.scalar.await(sql, params or {})) or 0
end

local function hasColumn(tbl, col)
    return scalar("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ?", { tbl, col }) > 0
end

local function isNullable(tbl, col)
    return scalar("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ? AND IS_NULLABLE = 'YES'", { tbl, col }) > 0
end

local function hasIndex(tbl, index)
    return scalar("SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND INDEX_NAME = ?", { tbl, index }) > 0
end

local function alter(sql, what)
    MySQL.query.await(sql)
    print("^2[ez_donations] database: " .. what .. "^7")
end

CreateThread(function()
    -- Unclaimed purchases and monthly rewards (one row each, claimed = deleted)
    MySQL.query.await([[CREATE TABLE IF NOT EXISTS `redeem` (
        `id` INT(11) NOT NULL AUTO_INCREMENT,
        `code` VARCHAR(255) NOT NULL,
        `type` VARCHAR(50) NULL DEFAULT NULL,
        `value` TEXT NULL DEFAULT NULL,
        `fivemid` INT(11) NULL DEFAULT NULL,
        PRIMARY KEY (`id`) USING BTREE
    ) COLLATE='utf8mb3_general_ci']])
    if not hasColumn("redeem", "label") then
        alter("ALTER TABLE `redeem` ADD COLUMN `label` VARCHAR(100) NULL DEFAULT NULL", "redeem.label added")
    end
    if not hasColumn("redeem", "created_at") then
        -- existing rows get today's date, so they have the full expiry from now
        alter("ALTER TABLE `redeem` ADD COLUMN `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP", "redeem.created_at added")
    end
    if not hasColumn("redeem", "owner_only") then
        -- 1 = only the buyer's own (logged-in) account can collect it, never by code (subscription rewards)
        alter("ALTER TABLE `redeem` ADD COLUMN `owner_only` TINYINT(1) NOT NULL DEFAULT 0", "redeem.owner_only added")
    end
    if not hasIndex("redeem", "code") then alter("ALTER TABLE `redeem` ADD INDEX `code` (`code`)", "redeem code index added") end
    if not hasIndex("redeem", "fivemid") then alter("ALTER TABLE `redeem` ADD INDEX `fivemid` (`fivemid`)", "redeem fivemid index added") end

    -- Subscriptions: one row per Tebex account per tier (older rows: per Discord ID per tier)
    MySQL.query.await([[CREATE TABLE IF NOT EXISTS `tier_subs` (
        `id` INT(11) NOT NULL AUTO_INCREMENT,
        `discordid` VARCHAR(255) NULL DEFAULT NULL,
        `fivemid` VARCHAR(20) NULL DEFAULT NULL,
        `tier` VARCHAR(50) NOT NULL,
        `code` VARCHAR(255) NULL DEFAULT NULL,
        `last_updated` TIMESTAMP NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
        PRIMARY KEY (`id`) USING BTREE,
        UNIQUE INDEX `discordid_tier` (`discordid`, `tier`) USING BTREE,
        UNIQUE INDEX `fivemid_tier` (`fivemid`, `tier`) USING BTREE
    ) COLLATE='utf8mb4_general_ci' ENGINE=InnoDB]])
    if not isNullable("tier_subs", "discordid") then
        alter("ALTER TABLE `tier_subs` MODIFY `discordid` VARCHAR(255) NULL DEFAULT NULL", "tier_subs.discordid can now be empty")
    end
    if not hasColumn("tier_subs", "fivemid") then
        alter("ALTER TABLE `tier_subs` ADD COLUMN `fivemid` VARCHAR(20) NULL DEFAULT NULL AFTER `discordid`", "tier_subs.fivemid added")
    end
    if not hasColumn("tier_subs", "code") then
        alter("ALTER TABLE `tier_subs` ADD COLUMN `code` VARCHAR(255) NULL DEFAULT NULL AFTER `tier`", "tier_subs.code added")
    end
    if not hasIndex("tier_subs", "fivemid_tier") then
        alter("ALTER TABLE `tier_subs` ADD UNIQUE INDEX `fivemid_tier` (`fivemid`, `tier`)", "tier_subs unique (fivemid, tier) added")
    end

    -- Which Tebex (Cfx.re) account belongs to which Discord ID
    MySQL.query.await([[CREATE TABLE IF NOT EXISTS `ez_donations_links` (
        `fivemid` VARCHAR(20) NOT NULL,
        `discordid` VARCHAR(32) NOT NULL,
        `how` VARCHAR(10) NOT NULL DEFAULT 'login',
        `linked_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY (`fivemid`),
        INDEX `discordid` (`discordid`)
    ) COLLATE='utf8mb4_general_ci' ENGINE=InnoDB]])

    -- Subscription letters: what was sent for which payment, a tier that just ended, and a notification for a
    -- player without a PO box (server/letters.lua)
    MySQL.query.await([[CREATE TABLE IF NOT EXISTS `ez_donations_letters` (
        `discordid` VARCHAR(32) NOT NULL,
        `paid_at` BIGINT NOT NULL DEFAULT 0,
        `stage` TINYINT NOT NULL DEFAULT 0,
        `ended_rank` TINYINT NULL DEFAULT NULL,
        `ended_at` DATETIME NULL DEFAULT NULL,
        `notice` VARCHAR(255) NULL DEFAULT NULL,
        PRIMARY KEY (`discordid`)
    ) COLLATE='utf8mb4_general_ci' ENGINE=InnoDB]])

    DatabaseReady = true
end)

--- Waits (max 30s) until the tables above are in place
function AwaitDatabase()
    local waited = 0
    while not DatabaseReady and waited < 30000 do
        Wait(100)
        waited = waited + 100
    end
    return DatabaseReady
end

-- * ---------- Unclaimed purchases expire ----------

local function purgeUnclaimed()
    local rows = MySQL.query.await("SELECT id, code, type, value, fivemid, label FROM redeem WHERE created_at < NOW() - INTERVAL ? DAY",
        { Config.UnclaimedExpiryDays }) or {}
    if #rows == 0 then return end
    local lines = {}
    for _, row in ipairs(rows) do
        MySQL.update.await("DELETE FROM redeem WHERE id = ?", { row.id })
        lines[#lines + 1] = ("`%s` %s %s (fivem %s)"):format(row.code, row.type, tostring(row.label or row.value), tostring(row.fivemid))
    end
    print(("[ez_donations] %d unclaimed purchase(s) expired"):format(#rows))
    Log({
        title = ("%d unclaimed purchase(s) expired"):format(#rows),
        color = Config.LogColors.expired,
        description = table.concat(lines, "\n"):sub(1, 3900),
    })
end

CreateThread(function()
    if not AwaitDatabase() then return end
    while true do
        local ok, err = pcall(purgeUnclaimed)
        if not ok then print("^1[ez_donations] unclaimed expiry failed: " .. tostring(err) .. "^7") end
        Wait(60 * 60 * 1000)
    end
end)
