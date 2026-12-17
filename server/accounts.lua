-- * ==================================================
-- * Tebex (Cfx.re) accounts <-> Discord IDs.
-- * Tebex only tells us the buyer's Cfx.re account ID ("id" / fivemid). It's linked to a Discord ID only
-- * when a player joins logged in to that Cfx.re account, so subscriptions can't be passed on by code.
-- * After that, everything keyed on Discord (queue, vorp_inventory, ez_animation, roles...) sees the sub.
-- * ==================================================

local function placeholders(n)
    return ("?,"):rep(n):sub(1, -2)
end
Placeholders = placeholders

--- Discord IDs linked to a Tebex account
function LinkedDiscords(fivemid)
    local rows = MySQL.query.await("SELECT discordid FROM ez_donations_links WHERE fivemid = ?", { tostring(fivemid) }) or {}
    local list = {}
    for _, r in ipairs(rows) do list[#list + 1] = tostring(r.discordid) end
    return list
end

--- Every Tebex account that belongs to a player: the one they're logged in with + any linked to their Discord
--- ids = GetIds(src)
function FivemIdsFor(ids)
    local list, seen = {}, {}
    local function add(v)
        v = v and tostring(v)
        if v and v ~= "" and not seen[v] then seen[v] = true list[#list + 1] = v end
    end
    add(ids.fivem)
    if ids.discord then
        for _, r in ipairs(MySQL.query.await("SELECT fivemid FROM ez_donations_links WHERE discordid = ?", { ids.discord }) or {}) do
            add(r.fivemid)
        end
    end
    return list
end

--- how = "login": the player is logged in to this account, so it's theirs (replaces an older link)
--- (any other how only links an account nobody has yet)
--- returns true when the account is (now) linked to this Discord ID
function LinkAccount(fivemid, discordid, how)
    if not fivemid or not discordid then return false end
    fivemid, discordid = tostring(fivemid), tostring(discordid)
    local current = MySQL.single.await("SELECT discordid FROM ez_donations_links WHERE fivemid = ?", { fivemid })
    if current and tostring(current.discordid) == discordid then return true end
    if current and how ~= "login" then return false end

    if current then
        MySQL.update.await("UPDATE ez_donations_links SET discordid = ?, how = ?, linked_at = NOW() WHERE fivemid = ?", { discordid, how, fivemid })
    else
        MySQL.insert.await("INSERT IGNORE INTO ez_donations_links (fivemid, discordid, how) VALUES (?, ?, ?)", { fivemid, discordid, how })
    end
    ClearSubCache()
    DebugPrint(("linked Tebex account %s to discord %s (%s)"):format(fivemid, discordid, how))
    Log({
        title = "Tebex account linked",
        color = Config.LogColors.sub,
        fields = {
            { name = "Tebex / Cfx.re ID", value = "`" .. fivemid .. "`", inline = true },
            { name = "Discord", value = "<@" .. discordid .. ">", inline = true },
            { name = "How", value = how == "login" and "Logged in to Cfx.re" or tostring(how), inline = true },
            { name = "Was", value = current and ("<@" .. tostring(current.discordid) .. ">") or "-", inline = true },
        },
    })
    return true
end

-- * ---------- On join: link, then make their tier roles match tier_subs ----------
-- tier_subs (+ free staff tiers, Config.GroupTiers) is the truth: missing tier roles are given, tier roles without an active sub are taken away.
-- Only tier roles (Config.Tiers) are touched, and nothing is taken if the database lookup failed.

local function syncRoles(src, ids)
    if not ids.discord or GetResourceState("ez_discord") ~= "started" then return end
    local okLookup, tiers = LookupTiers(ids)
    if not okLookup then return DebugPrint("role sync skipped for " .. ids.discord .. ": database lookup failed") end
    local ok, member = pcall(function() return exports.ez_discord:GetMemberCacheBySource(src) end)
    if not ok or not member or not member.roles then return end

    local has, active = {}, {}
    for _, role in ipairs(member.roles) do has[tostring(role)] = true end
    for _, name in ipairs(tiers) do active[name] = true end

    local given, taken = {}, {}
    for name, tier in pairs(Config.Tiers) do
        local role = tier.discordRole and tostring(tier.discordRole)
        if role then
            if active[name] and not has[role] then
                AddTierRole(ids.discord, role)
                given[#given + 1] = tier.label
            elseif not active[name] and has[role] then
                RemoveTierRole(ids.discord, role)
                taken[#taken + 1] = tier.label
            end
        end
    end
    if #given == 0 and #taken == 0 then return end

    -- ez_discord keeps members cached: refresh so other scripts see the new roles
    pcall(function() exports.ez_discord:GetMemberBySource(src) end)
    DebugPrint(("role sync %s: gave %s, took %s"):format(ids.discord, table.concat(given, ", "), table.concat(taken, ", ")))
    Log({
        title = "Tier roles synced",
        color = Config.LogColors.sub,
        fields = {
            { name = "Discord", value = "<@" .. ids.discord .. ">", inline = true },
            { name = "Given", value = #given > 0 and table.concat(given, ", ") or "-", inline = true },
            { name = "Taken (no active sub)", value = #taken > 0 and table.concat(taken, ", ") or "-", inline = true },
        },
        src = src,
    })
end

AddEventHandler("playerJoining", function()
    local src = source
    CreateThread(function()
        if not AwaitDatabase() then return end
        local ids = GetIds(src)
        if ids.fivem and ids.discord then LinkAccount(ids.fivem, ids.discord, "login") end
        Wait(10000) -- let ez_discord fetch the member first
        if GetPlayerName(src) then pcall(syncRoles, src, ids) end
    end)
end)
