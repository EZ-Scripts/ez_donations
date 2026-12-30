-- * ==================================================
-- * Subscription letters (ez_mail): the next payment is near, the payment didn't come, the tier ended.
-- * Settings in Config.Letters (server/config.lua), texts in shared/lang.lua.
-- *
-- * One letter per player for their best tier, once per payment. What was sent is kept in ez_donations_letters, so
-- * a restart never repeats one, and a new payment starts over. Never write to tier_subs for this: its last_updated
-- * changes on every update, which would count as a payment.
-- * ==================================================

local L = Config.Letters or {}
local DUE_SOON, MISSED = 1, 2
local DAY = 86400

local Ranked = {} -- the names in Config.Tiers, lowest rank first
for name in pairs(Config.Tiers) do Ranked[#Ranked + 1] = name end
table.sort(Ranked, function(a, b) return Config.Tiers[a].rank < Config.Tiers[b].rank end)

-- * ---------- What a player loses ----------

--- Gold and cash a month at a rank. Tiers are bought with every tier below them, so it adds up
local function monthly(rank)
    local gold, cash = 0, 0
    for _, tier in pairs(Config.Tiers) do
        if tier.rank <= rank then
            gold = gold + (tier.monthly and tier.monthly.gold or 0)
            cash = cash + (tier.monthly and tier.monthly.cash or 0)
        end
    end
    return gold, cash
end

--- A perk's value at a rank: the one of the highest tier in `values` the rank reaches, else values.none
local function perkValue(perk, rank)
    local value = perk.values.none
    for _, name in ipairs(Ranked) do
        if perk.values[name] ~= nil and Config.Tiers[name].rank <= rank then value = perk.values[name] end
    end
    return value
end

--- What goes when a player drops from one rank to another, one line each
function LostPerks(from, to)
    local lines = {}
    local gold, cash = monthly(from)
    local goldLeft, cashLeft = monthly(to)
    if gold > goldLeft then lines[#lines + 1] = "- " .. Lang.letterGold:format(gold - goldLeft) end
    if cash > cashLeft then lines[#lines + 1] = "- " .. Lang.letterCash:format(cash - cashLeft) end
    for _, perk in ipairs(L.Perks or {}) do
        if perk.values then
            local old, new = perkValue(perk, from), perkValue(perk, to)
            if old ~= new then
                lines[#lines + 1] = "- " .. (new and Lang.letterLess:format(perk.text, new, old) or Lang.letterValue:format(perk.text, old))
            end
        else
            local tier = Config.Tiers[perk.from or ""]
            if tier and from >= tier.rank and to < tier.rank then lines[#lines + 1] = "- " .. perk.text end
        end
    end
    return table.concat(lines, "\n")
end

-- * ---------- Reaching the player ----------

--- The PO box of the character they played last, out of the ones with a box
local function boxOf(discordid)
    local ok, address = pcall(function()
        return MySQL.scalar.await([[
            SELECT b.address FROM ez_mail_boxes b JOIN characters c ON c.charidentifier = b.charidentifier
            WHERE c.discordid = ? ORDER BY c.LastLogin DESC, c.charidentifier DESC LIMIT 1
        ]], { discordid })
    end)
    return ok and tonumber(address) or nil
end

local function online(discordid)
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        if GetIds(src).discord == discordid and GetIdentity(src) then return src end
    end
end

--- A letter, or without a PO box (or ez_mail) a notification: now, or when they next pick a character
local function tell(discordid, subject, body, short)
    local box = GetResourceState("ez_mail") == "started" and boxOf(discordid)
    if box then
        local ok, letterId = pcall(function()
            return exports.ez_mail:SendLetter({ to = box, from = L.From, subject = subject, body = body, paper = L.Paper, seal = L.Seal })
        end)
        if ok and letterId then return "letter" end
        print(("^1[ez_donations] subscription letter to PO box %s failed: %s^7"):format(box, tostring(letterId)))
    end
    local src = online(discordid)
    if src then
        Notify(src, short)
        return "notification"
    end
    MySQL.insert.await([[
        INSERT INTO ez_donations_letters (discordid, notice) VALUES (?, ?) ON DUPLICATE KEY UPDATE notice = VALUES(notice)
    ]], { discordid, short })
    return "notification at their next login"
end

AddEventHandler("vorp:SelectedCharacter", function(src)
    src = tonumber(src)
    if not L.Enabled or not src then return end
    SetTimeout(20000, function() -- once they're in the world
        if not GetPlayerName(src) or not AwaitDatabase() then return end
        local discordid = GetIds(src).discord
        if not discordid then return end
        local notice = MySQL.scalar.await("SELECT notice FROM ez_donations_letters WHERE discordid = ?", { discordid })
        if not notice then return end
        MySQL.update.await("UPDATE ez_donations_letters SET notice = NULL WHERE discordid = ?", { discordid })
        Notify(src, notice)
    end)
end)

local function logLetter(what, discordid, tier, how)
    Log({
        title = what .. ": " .. tier.label,
        color = Config.LogColors.sub,
        fields = {
            { name = "Discord", value = "<@" .. discordid .. ">", inline = true },
            { name = "Sent as", value = how, inline = true },
        },
    })
end

local function date(time) return os.date("%A %d %B", time) end

-- * ---------- Next payment near, payment missed ----------

--- Every subscriber with a Discord ID: { [discordid] = { tier, paid, due } }, their best tier and when it was last paid.
--- Old Discord rows and Tebex rows of the same player count as one
local function subscribers()
    local rows = MySQL.query.await([[
        SELECT COALESCE(NULLIF(s.discordid, ''), k.discordid) AS person, s.tier,
               UNIX_TIMESTAMP(s.last_updated) AS paid, UNIX_TIMESTAMP(s.last_updated + INTERVAL 1 MONTH) AS due
        FROM tier_subs s LEFT JOIN ez_donations_links k ON k.fivemid = s.fivemid
    ]]) or {}
    local list = {}
    for _, row in ipairs(rows) do
        local tier = Config.Tiers[row.tier]
        if tier and row.person then
            local id, paid = tostring(row.person), tonumber(row.paid)
            local known = list[id]
            if not known or tier.rank > known.tier.rank or (tier.rank == known.tier.rank and paid > known.paid) then
                list[id] = { tier = tier, paid = paid, due = tonumber(row.due) }
            end
        end
    end
    return list
end

local function checkPayments()
    local now = os.time()
    local sent = {}
    for _, row in ipairs(MySQL.query.await("SELECT discordid, paid_at, stage FROM ez_donations_letters") or {}) do
        sent[tostring(row.discordid)] = { paid = tonumber(row.paid_at) or 0, stage = tonumber(row.stage) or 0 }
    end

    for discordid, sub in pairs(subscribers()) do
        local stage
        if L.Missed and now >= sub.due + (L.MissedDays or 1) * DAY then
            stage = MISSED
        elseif L.DueSoon and now >= sub.due - (L.DaysBefore or 3) * DAY and now < sub.due then
            stage = DUE_SOON
        end
        local last = sent[discordid]
        if stage and not (last and last.paid == sub.paid and last.stage >= stage) then
            -- marked first: one try, never a letter on every check
            MySQL.insert.await([[
                INSERT INTO ez_donations_letters (discordid, paid_at, stage) VALUES (?, ?, ?)
                ON DUPLICATE KEY UPDATE paid_at = VALUES(paid_at), stage = VALUES(stage)
            ]], { discordid, sub.paid, stage })
            local label, lost = sub.tier.label, LostPerks(sub.tier.rank, 0)
            local how
            if stage == DUE_SOON then
                how = tell(discordid, Lang.letterSoonSubject:format(label),
                    Lang.letterSoonBody:format(label, date(sub.due), Config.Website, lost), Lang.letterSoonShort:format(label, date(sub.due)))
                logLetter("Subscription reminder", discordid, sub.tier, how)
            else
                local ends = date(math.max(sub.paid + Config.SubExpiryDays * DAY, now))
                how = tell(discordid, Lang.letterMissedSubject:format(label),
                    Lang.letterMissedBody:format(label, ends, Config.Website, lost), Lang.letterMissedShort:format(label, ends))
                logLetter("Subscription payment missing", discordid, sub.tier, how)
            end
            Wait(250)
        end
    end
end

-- * ---------- Tier ended ----------

--- Called for subs that were just removed. Tebex ends every tier of a subscription with its own command, and an
--- upgrade ends the old one first, so the letter waits a few minutes and then looks at what the player still has
function QueueEndedLetter(discordid, tierName)
    local tier = Config.Tiers[tierName or ""]
    if not L.Enabled or not L.Ended or not discordid or not tier then return end
    MySQL.insert.await([[
        INSERT INTO ez_donations_letters (discordid, ended_rank, ended_at) VALUES (?, ?, NOW())
        ON DUPLICATE KEY UPDATE ended_rank = GREATEST(COALESCE(ended_rank, 0), VALUES(ended_rank)), ended_at = NOW()
    ]], { tostring(discordid), tier.rank })
end

local function checkEnded()
    local rows = MySQL.query.await([[
        SELECT discordid, ended_rank FROM ez_donations_letters
        WHERE ended_rank IS NOT NULL AND ended_at <= NOW() - INTERVAL ? MINUTE
    ]], { L.EndedWait or 5 }) or {}
    for _, row in ipairs(rows) do
        local discordid = tostring(row.discordid)
        local ok, names = LookupTiers({ discord = discordid }) -- free staff tiers count too
        if ok then
            MySQL.update.await("UPDATE ez_donations_letters SET ended_rank = NULL, ended_at = NULL WHERE discordid = ?", { discordid })
            local ended, left
            for _, name in ipairs(Ranked) do
                if Config.Tiers[name].rank == tonumber(row.ended_rank) then ended = Config.Tiers[name] end
            end
            for _, name in ipairs(names) do
                if not left or Config.Tiers[name].rank > left.rank then left = Config.Tiers[name] end
            end
            if ended and (not left or left.rank < ended.rank) then
                local still = left and Lang.letterEndedStill:format(left.label) or ""
                local how = tell(discordid, Lang.letterEndedSubject:format(ended.label),
                    Lang.letterEndedBody:format(ended.label, still, LostPerks(ended.rank, left and left.rank or 0), Config.Website),
                    Lang.letterEndedShort:format(ended.label, Config.Website))
                logLetter("Subscription ended letter", discordid, ended, how)
            end
            Wait(250)
        end
    end
end

CreateThread(function()
    if not L.Enabled or not AwaitDatabase() then return end
    Wait(2 * 60 * 1000) -- ez_mail is up by then
    local nextPayments = 0
    while true do
        local ok, err = pcall(checkEnded)
        if ok and nextPayments <= os.time() then
            nextPayments = os.time() + 3600
            ok, err = pcall(checkPayments)
        end
        if not ok then print("^1[ez_donations] subscription letters failed: " .. tostring(err) .. "^7") end
        Wait(60 * 1000)
    end
end)
