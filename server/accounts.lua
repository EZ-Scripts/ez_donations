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

-- * ---------- On join: link, then hand out any tier roles they're missing ----------

local function syncRoles(src, ids)
    if not ids.discord or GetResourceState("ez_discord") ~= "started" then return end
    local tiers = ActiveTiersFor(ids)
    if #tiers == 0 then return end
    local ok, member = pcall(function() return exports.ez_discord:GetMemberCacheBySource(src) end)
    if not ok or not member or not member.roles then return end
    local has = {}
    for _, role in ipairs(member.roles) do has[tostring(role)] = true end
    for _, name in ipairs(tiers) do
        local role = Config.Tiers[name] and Config.Tiers[name].discordRole
        if role and not has[role] then
            AddTierRole(ids.discord, role)
            DebugPrint(("gave %s role to %s"):format(name, ids.discord))
        end
    end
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
