-- * ==================================================
-- * Tier subscriptions (tier_subs). New subs are kept per Tebex account (fivemid) per tier; older rows
-- * are per Discord ID per tier and keep working until they expire. Renewed by subredeem each month.
-- * A sub belongs to the buyer only: it reaches a Discord ID when they join logged in to that Cfx.re account.
-- * ==================================================

local NONE = { tier = "none", rank = 0 }
local CACHE_TTL = 600 -- seconds

local SubCache = {} -- [key] = { data = { tier, rank }, tiers = { names }, expires }

function ClearSubCache()
    SubCache = {}
end

function AddTierRole(discordid, role)
    if not discordid or not role or GetResourceState("ez_discord") ~= "started" then return end
    pcall(function() exports.ez_discord:addGuildMemberRole(tostring(discordid), role) end)
end

function RemoveTierRole(discordid, role)
    if not discordid or not role or GetResourceState("ez_discord") ~= "started" then return end
    pcall(function() exports.ez_discord:removeGuildMemberRole(tostring(discordid), role) end)
end

-- * ---------- Free tiers for staff groups (Config.GroupTiers) ----------

local GROUP_TTL = 60 -- seconds
local GroupRanks = { map = {}, expires = 0 } -- map[discordid] = rank of their free tier

for group, name in pairs(Config.GroupTiers or {}) do
    if not Config.Tiers[name] then
        print(("^1[ez_donations] Config.GroupTiers.%s: there's no tier called '%s'^7"):format(group, tostring(name)))
    end
end

--- Rank of the free tier a Discord ID gets from its vorp groups, 0 = none.
--- All staff are read in one query. Errors go up to the caller, so a failed lookup never takes roles away.
local function groupRank(discordid)
    if GroupRanks.expires <= os.time() then
        local groups = {}
        for group, name in pairs(Config.GroupTiers or {}) do
            if Config.Tiers[name] then groups[#groups + 1] = group end
        end
        local map = {}
        if #groups > 0 then
            local marks, params = Placeholders(#groups), {}
            for _ = 1, 2 do
                for _, group in ipairs(groups) do params[#params + 1] = group end
            end
            local rows = MySQL.query.await(([[
                SELECT DISTINCT c.discordid, c.`group` AS chargroup, u.`group` AS usergroup
                FROM characters c LEFT JOIN users u ON u.identifier = c.identifier
                WHERE c.discordid <> '' AND (c.`group` IN (%s) OR u.`group` IN (%s))
            ]]):format(marks, marks), params)
            if not rows then error("staff group lookup failed") end
            for _, row in ipairs(rows) do
                local id = tostring(row.discordid)
                for _, group in pairs({ row.chargroup, row.usergroup }) do
                    local tier = Config.Tiers[Config.GroupTiers[group] or ""]
                    if tier and tier.rank > (map[id] or 0) then map[id] = tier.rank end
                end
            end
        end
        GroupRanks = { map = map, expires = os.time() + GROUP_TTL }
    end
    return GroupRanks.map[tostring(discordid)] or 0
end

-- * ---------- Lookups ----------

--- Active tier names for some Tebex accounts and/or a Discord ID (legacy rows, free staff tier)
local function tiersFor(fivemids, discordid)
    local where, params = {}, {}
    if discordid then
        where[#where + 1] = "discordid = ?"
        params[#params + 1] = tostring(discordid)
    end
    if #fivemids > 0 then
        where[#where + 1] = "fivemid IN (" .. Placeholders(#fivemids) .. ")"
        for _, f in ipairs(fivemids) do params[#params + 1] = f end
    end
    if #where == 0 then return {} end
    local rows = MySQL.query.await("SELECT DISTINCT tier FROM tier_subs WHERE " .. table.concat(where, " OR "), params) or {}
    local names, has = {}, {}
    for _, row in ipairs(rows) do
        if Config.Tiers[row.tier] then
            names[#names + 1] = row.tier
            has[row.tier] = true
        end
    end
    -- Staff: their free tier and every tier below it, like a bought one
    local free = discordid and groupRank(discordid) or 0
    if free > 0 then
        for name, tier in pairs(Config.Tiers) do
            if tier.rank <= free and not has[name] then names[#names + 1] = name end
        end
    end
    return names
end

local function best(names)
    local top = NONE
    for _, name in ipairs(names) do
        local rank = Config.Tiers[name].rank
        if rank > top.rank then top = { tier = name, rank = rank } end
    end
    return top
end

local function cached(key, compute)
    local hit = SubCache[key]
    if hit and hit.expires > os.time() then return hit end
    local ok, names = pcall(compute)
    if not ok then
        print("^1[ez_donations] subscription lookup failed: " .. tostring(names) .. "^7")
        return { data = NONE, tiers = {} }
    end
    hit = { data = best(names), tiers = names, expires = os.time() + CACHE_TTL }
    SubCache[key] = hit
    return hit
end

--- ids = { discord, fivem } (GetIds(src)). Every active tier name the player has.
function ActiveTiersFor(ids)
    local key = ids.discord and ("d:" .. ids.discord) or (ids.fivem and ("f:" .. ids.fivem)) or nil
    if not key then return {} end
    return cached(key .. (ids.fivem and ("|" .. ids.fivem) or ""), function()
        return tiersFor(FivemIdsFor(ids), ids.discord)
    end).tiers
end

--- Fresh lookup (no cache) that says whether it worked: ok, { tier names }.
--- Used before taking roles away, so a database error can never strip anyone's roles.
function LookupTiers(ids)
    local ok, names = pcall(function() return tiersFor(FivemIdsFor(ids), ids.discord) end)
    if not ok then return false, {} end
    return true, names
end

--- Best tier for a player's identifiers: { tier, rank }
function GetSubscriptionByIds(ids)
    local key = ids.discord and ("d:" .. ids.discord) or (ids.fivem and ("f:" .. ids.fivem)) or nil
    if not key then return NONE end
    return cached(key .. (ids.fivem and ("|" .. ids.fivem) or ""), function()
        return tiersFor(FivemIdsFor(ids), ids.discord)
    end).data
end

function GetSubscriptionByDiscordId(discordid)
    if not discordid or discordid == "" then return NONE end
    return GetSubscriptionByIds({ discord = tostring(discordid) })
end
exports("GetSubscriptionByDiscordId", GetSubscriptionByDiscordId)

function GetSubscriptionByFivemId(fivemid)
    if not fivemid or fivemid == "" then return NONE end
    fivemid = tostring(fivemid)
    return cached("f:" .. fivemid, function()
        local names = tiersFor({ fivemid }, nil)
        for _, discordid in ipairs(LinkedDiscords(fivemid)) do
            for _, n in ipairs(tiersFor({}, discordid)) do names[#names + 1] = n end
        end
        return names
    end).data
end
exports("GetSubscriptionByFivemId", GetSubscriptionByFivemId)

function GetSubscriptionByCharId(charid)
    charid = tonumber(charid)
    if not charid then return NONE end
    local row = MySQL.single.await("SELECT discordid FROM characters WHERE charidentifier = ?", { charid })
    return GetSubscriptionByDiscordId(row and row.discordid)
end
exports("GetSubscriptionByCharId", GetSubscriptionByCharId)

function GetSubscriptionBySource(src)
    return GetSubscriptionByIds(GetIds(src))
end
exports("GetSubscriptionBySource", GetSubscriptionBySource)

--- Every tier: { [name] = { label, rank, discordRole } } (ez_discord reads its role list from here)
exports("GetTiers", function()
    local list = {}
    for name, t in pairs(Config.Tiers) do
        list[name] = { label = t.label, rank = t.rank, discordRole = t.discordRole }
    end
    return list
end)

-- * ---------- Tebex command (server console only) ----------
-- subredeem {"code":"{transaction}","tier":"diamond","id":"{id}"}
-- Use it as the package's initial AND renewal command so every month renews it and adds the monthly reward.
RegisterCommand("subredeem", function(source, args, raw)
    if source ~= 0 then return print("[ez_donations] subredeem can only be run from the server console") end
    if not AwaitDatabase() then return print("^1[ez_donations] subredeem: database not ready^7") end

    local okJson, data = pcall(json.decode, args[1] or "")
    if not okJson or type(data) ~= "table" then
        okJson, data = pcall(json.decode, raw:match("^%S+%s+(.+)$") or "")
    end
    if not okJson or type(data) ~= "table" then
        return print("[ez_donations] subredeem: bad json: " .. tostring(args[1]))
    end

    local tierName, fivemid = data.tier, tonumber(data.id)
    local tier = Config.Tiers[tierName or ""]
    if not data.code or not tier or not fivemid then
        local names = {}
        for name in pairs(Config.Tiers) do names[#names + 1] = name end
        return print(('[ez_donations] usage: subredeem {"code":"{transaction}","tier":"%s","id":"{id}"}'):format(table.concat(names, "|")))
    end
    fivemid = tostring(math.floor(fivemid))

    -- discordid stays empty on new rows: the link table says who it belongs to
    local discords = LinkedDiscords(fivemid)
    MySQL.insert.await([[
        INSERT INTO tier_subs (fivemid, tier, code, last_updated) VALUES (?, ?, ?, NOW())
        ON DUPLICATE KEY UPDATE last_updated = NOW(), code = VALUES(code)
    ]], { fivemid, tierName, tostring(data.code) })
    ClearSubCache()
    for _, discordid in ipairs(discords) do AddTierRole(discordid, tier.discordRole) end

    -- Monthly reward waits in the Purchases window
    local monthly, given = tier.monthly or {}, {}
    local label = ("%s · %s"):format(tier.label, os.date("%B %Y"))
    if (monthly.gold or 0) > 0 then
        MySQL.insert.await("INSERT INTO redeem (code, type, value, fivemid, label, owner_only) VALUES (?, 'gold', ?, ?, ?, 1)",
            { tostring(data.code), tostring(monthly.gold), tonumber(fivemid), label .. ": " .. monthly.gold .. " gold" })
        given[#given + 1] = monthly.gold .. " gold"
    end
    if (monthly.cash or 0) > 0 then
        MySQL.insert.await("INSERT INTO redeem (code, type, value, fivemid, label, owner_only) VALUES (?, 'cash', ?, ?, ?, 1)",
            { tostring(data.code), tostring(monthly.cash), tonumber(fivemid), label .. ": $" .. monthly.cash })
        given[#given + 1] = "$" .. monthly.cash
    end
    local reward = #given > 0 and table.concat(given, " + ") or "-"

    Log({
        title = "Subscription: " .. tier.label,
        color = Config.LogColors.sub,
        description = #discords == 0 and "Not linked to a Discord ID yet: role and perks start when they join logged in to the Cfx.re account they bought it on" or nil,
        fields = {
            { name = "Code", value = "`" .. tostring(data.code) .. "`", inline = true },
            { name = "Tebex / Cfx.re ID", value = "`" .. fivemid .. "`", inline = true },
            { name = "Discord", value = #discords > 0 and ("<@" .. discords[1] .. ">") or "not linked", inline = true },
            { name = "Monthly reward (to collect)", value = reward, inline = true },
        },
    })
    print(("[ez_donations] %s sub for Tebex account %s (discord %s), monthly reward waiting: %s"):format(tierName, fivemid, tostring(discords[1]), reward))
end, true)

-- * ---------- Subscription codes ----------
-- Subs can't be gifted: they only ever link to the player logged in to the buying Cfx.re account.
-- Entering a sub's code in the Purchases window just explains that.

--- The tier label if this is a subscription's transaction code, else nil
function SubCodeTier(code)
    local row = MySQL.single.await("SELECT tier FROM tier_subs WHERE code = ?", { code })
    if not row then return nil end
    return Config.Tiers[row.tier] and Config.Tiers[row.tier].label or row.tier
end

-- * ---------- Expiry ----------

--- Deletes sub rows, takes the role away (unless another of their accounts still has that tier) and logs
local function removeSubs(rows, why)
    if #rows == 0 then return end
    for _, sub in ipairs(rows) do
        MySQL.update.await("DELETE FROM tier_subs WHERE id = ?", { sub.id })
    end
    ClearSubCache()

    for _, sub in ipairs(rows) do
        local tier = Config.Tiers[sub.tier]
        local discords = sub.discordid and { tostring(sub.discordid) } or (sub.fivemid and LinkedDiscords(sub.fivemid) or {})
        for _, discordid in ipairs(discords) do
            -- keep the role if another of their accounts still has this tier
            local still = false
            for _, name in ipairs(ActiveTiersFor({ discord = discordid })) do
                if name == sub.tier then still = true end
            end
            if not still then RemoveTierRole(discordid, tier and tier.discordRole) end
            pcall(QueueEndedLetter, discordid, sub.tier) -- server/letters.lua
        end
        print(("[ez_donations] %s sub ended (%s) (tebex %s, discord %s)"):format(sub.tier, why, tostring(sub.fivemid), tostring(discords[1])))
        Log({
            title = "Subscription ended: " .. (tier and tier.label or sub.tier),
            color = Config.LogColors.expired,
            fields = {
                { name = "Tebex / Cfx.re ID", value = sub.fivemid and ("`" .. sub.fivemid .. "`") or "-", inline = true },
                { name = "Discord", value = discords[1] and ("<@" .. discords[1] .. ">") or "-", inline = true },
                { name = "Why", value = why, inline = true },
            },
        })
    end
end

local function purgeExpired()
    local rows = MySQL.query.await("SELECT id, discordid, fivemid, tier FROM tier_subs WHERE last_updated < NOW() - INTERVAL ? DAY",
        { Config.SubExpiryDays }) or {}
    removeSubs(rows, ("not renewed for %d days"):format(Config.SubExpiryDays))
end

-- * ---------- Tebex expiry command (server console only) ----------
-- subexpire {"code":"{transaction}","tier":"diamond","id":"{id}"}
-- Put it on the subscription package as the EXPIRY command: ends the sub (and role) when Tebex says it ended.
-- A sub that was paid for recently with another code is kept: that's a new purchase or renewal, not this one.
RegisterCommand("subexpire", function(source, args, raw)
    if source ~= 0 then return print("[ez_donations] subexpire can only be run from the server console") end
    if not AwaitDatabase() then return print("^1[ez_donations] subexpire: database not ready^7") end

    local okJson, data = pcall(json.decode, args[1] or "")
    if not okJson or type(data) ~= "table" then
        okJson, data = pcall(json.decode, raw:match("^%S+%s+(.+)$") or "")
    end
    local fivemid = okJson and type(data) == "table" and tonumber(data.id)
    if not fivemid or not data.tier then
        return print('[ez_donations] usage: subexpire {"code":"{transaction}","tier":"diamond","id":"{id}"}')
    end
    fivemid = tostring(math.floor(fivemid))

    local row = MySQL.single.await([[
        SELECT id, discordid, fivemid, tier, code, TIMESTAMPDIFF(DAY, last_updated, NOW()) AS age
        FROM tier_subs WHERE fivemid = ? AND tier = ?
    ]], { fivemid, data.tier })
    if not row then
        return print(("[ez_donations] subexpire: no %s sub for Tebex account %s (already gone)"):format(data.tier, fivemid))
    end

    local sameCode = data.code and row.code and tostring(data.code) == tostring(row.code)
    local age = tonumber(row.age) or 0
    if not sameCode and age < Config.SubExpireMinAge then
        print(("[ez_donations] subexpire: kept %s sub for %s, it was paid %d day(s) ago with another code (new purchase / renewal)"):format(data.tier, fivemid, age))
        Log({
            title = "Subscription expiry skipped",
            color = Config.LogColors.sub,
            description = "Tebex ended an older subscription, but this account paid for the same tier more recently, so it was kept.",
            fields = {
                { name = "Tier", value = tostring(data.tier), inline = true },
                { name = "Tebex / Cfx.re ID", value = "`" .. fivemid .. "`", inline = true },
                { name = "Ended code", value = "`" .. tostring(data.code) .. "`", inline = true },
                { name = "Current code", value = "`" .. tostring(row.code) .. "`", inline = true },
                { name = "Last paid", value = age .. " day(s) ago", inline = true },
            },
        })
        return
    end
    removeSubs({ row }, "Tebex expiry")
end, true)

CreateThread(function()
    if not AwaitDatabase() then return end
    while true do
        local ok, err = pcall(purgeExpired)
        if not ok then print("^1[ez_donations] expiry check failed: " .. tostring(err) .. "^7") end
        Wait(60 * 60 * 1000)
    end
end)
