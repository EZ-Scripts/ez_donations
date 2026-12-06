-- * ==================================================
-- * Connection queue. Tier subscriptions (tier_subs) + Discord roles decide who joins first.
-- * Settings: Config.Queue and Config.Tiers in server/config.lua
-- * ==================================================

if not Config.Queue or not Config.Queue.Enabled then return end

local Cfg = Config.Queue
local Card = Cfg.Card

-- A tier's Discord role also counts as that tier (when the database has no row for them)
local TierByRole = {}
for name, tier in pairs(Config.Tiers) do
    if tier.discordRole then TierByRole[tier.discordRole] = name end
end

local function tierPriority(name)
    local tier = Config.Tiers[name]
    if not tier or not tier.queue then return nil end
    return { priority = tier.queue.priority, label = tier.label, color = tier.queue.color }
end

local Queue = {}    -- ordered waiting entries
local Waiting = {}  -- [key] = entry
local Grace = {}    -- [key] = { joinedAt, expires } players who left the queue
local Joining = {}  -- [key] = expires   players let through, slot reserved until they join
local Recent = {}   -- [key] = expires   players who dropped from the server (reconnect bonus)

local advertIndex, advertNext = 1, 0

-- hardcap (Cfx default resource) turns players away when the server is full, before they can queue.
-- The queue does that job, so keep hardcap from starting and stop it if it's already running.
AddEventHandler("onResourceStarting", function(resource)
    if resource == "hardcap" then CancelEvent() return end
end)

CreateThread(function()
    Wait(2000)
    if GetResourceState("hardcap") == "started" then
        StopResource("hardcap")
        DebugPrint("Hardcap has been stopped")
    end
end)

local function debug(...)
    if Config.Debug then print("^3[ez_donations queue]^7", ...) end
end

local function maxSlots()
    return Cfg.MaxSlots or GetConvarInt("sv_maxclients", 32)
end

local function countTable(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function occupied()
    return #GetPlayers() + countTable(Joining)
end

local getIds = GetIds

local function keyFor(src, ids)
    return ids.license or ids.license2 or ids.fivem or ("temp:" .. tostring(src))
end

local function sanitize(name)
    name = tostring(name or "Unknown"):gsub("[%*_~`%[%]<>\\]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then name = "Unknown" end
    return name:sub(1, 32)
end

local function clock(seconds)
    seconds = math.max(0, math.floor(seconds))
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    local s = seconds % 60
    if h > 0 then return ("%d:%02d:%02d"):format(h, m, s) end
    return ("%02d:%02d"):format(m, s)
end

local function stillConnected(src)
    local ep = GetPlayerEndpoint(src)
    return ep ~= nil and ep ~= ""
end

---------------------------------------------------------------------
-- Priority
---------------------------------------------------------------------

-- Look up the Discord member through ez_discord without letting a slow/failed
-- Discord request hold the player forever.
local function discordMember(src)
    if GetResourceState("ez_discord") ~= "started" then return nil end
    local p, done = promise.new(), false
    CreateThread(function()
        local ok, member = pcall(function() return exports.ez_discord:GetMemberCacheBySource(src) end)
        if not done then done = true; p:resolve(ok and member or false) end
    end)
    SetTimeout(Cfg.DiscordTimeout or 5000, function()
        if not done then done = true; p:resolve(false) end
    end)
    return Citizen.Await(p) or nil
end

local function resolvePriority(src, ids, key)
    local best = { priority = 0, label = nil, color = "default", tier = nil }
    local function consider(data, tier)
        if data and (data.priority or 0) > best.priority then
            best = { priority = data.priority, label = data.label, color = data.color or "default", tier = tier }
        end
    end

    -- Tier subscription from the database (same lookup the rest of ez_donations uses)
    if ids.discord or ids.fivem then
        local ok, sub = pcall(GetSubscriptionByIds, ids)
        if ok and sub and tierPriority(sub.tier) then
            consider(tierPriority(sub.tier), sub.tier)
        elseif not ok then
            debug("tier lookup failed:", sub)
        end
    end

    -- Discord roles (staff, USMO, medical...) and role-based tier fallback
    if ids.discord then
        local member = discordMember(src)
        if member and member.roles then
            for _, role in ipairs(member.roles) do
                role = tostring(role)
                consider(Cfg.Roles[role])
                if TierByRole[role] then consider(tierPriority(TierByRole[role]), TierByRole[role]) end
            end
        end
    end

    -- Aces
    for ace, data in pairs(Cfg.Aces or {}) do
        if IsPlayerAceAllowed(src, ace) then consider(data) end
    end

    -- Reconnect bonus
    if Cfg.Reconnect.enabled and Recent[key] and Recent[key] > os.time() then
        consider(Cfg.Reconnect)
    end

    return best
end

local function sortQueue()
    table.sort(Queue, function(a, b)
        if a.priority ~= b.priority then return a.priority > b.priority end
        if a.joinedAt ~= b.joinedAt then return a.joinedAt < b.joinedAt end
        return a.seq < b.seq
    end)
end

local function removeEntry(entry)
    for i = #Queue, 1, -1 do
        if Queue[i] == entry then table.remove(Queue, i) end
    end
    if Waiting[entry.key] == entry then Waiting[entry.key] = nil end
end

---------------------------------------------------------------------
-- Adaptive card
---------------------------------------------------------------------

local function tb(text, extra)
    local t = { type = "TextBlock", text = text, wrap = true }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
end

local function header()
    local columns = {}
    if Card.Logo then
        columns[#columns + 1] = {
            type = "Column", width = "auto", verticalContentAlignment = "Center",
            items = { { type = "Image", url = Card.Logo, width = "52px", height = "52px" } },
        }
    end
    columns[#columns + 1] = {
        type = "Column", width = "stretch", verticalContentAlignment = "Center",
        items = {
            tb(Card.Title, { size = "Large", weight = "Bolder" }),
            tb(Card.Subtitle, { isSubtle = true, spacing = "None" }),
        },
    }
    return { type = "ColumnSet", columns = columns }
end

local function playerRow(entry)
    local left = { tb(entry.name, { size = "Medium", weight = "Bolder" }) }
    if Cfg.ShowSteamId and entry.steam then
        left[#left + 1] = tb("steam:" .. entry.steam, { isSubtle = true, size = "Small", spacing = "None" })
    end
    return {
        type = "ColumnSet", separator = true, spacing = "Large",
        columns = {
            { type = "Column", width = "stretch", verticalContentAlignment = "Center", items = left },
            {
                type = "Column", width = "auto", verticalContentAlignment = "Center",
                items = {
                    tb("PRIORITY", { size = "Small", isSubtle = true, horizontalAlignment = "Right" }),
                    tb(entry.label or "Standard", {
                        weight = "Bolder", size = "Medium", spacing = "None",
                        color = entry.label and entry.color or "default",
                        horizontalAlignment = "Right",
                    }),
                },
            },
        },
    }
end

local function stat(label, value, sub, color)
    return {
        type = "Column", width = "stretch",
        items = { {
            type = "Container", style = "emphasis",
            items = {
                tb(label, { size = "Small", isSubtle = true, horizontalAlignment = "Center" }),
                tb(value, { size = "ExtraLarge", weight = "Bolder", color = color or "default", horizontalAlignment = "Center", spacing = "None" }),
                tb(sub, { size = "Small", isSubtle = true, horizontalAlignment = "Center", spacing = "None" }),
            },
        } },
    }
end

local function progressBar(pct)
    pct = math.max(4, math.min(100, math.floor(pct)))
    local columns = {
        { type = "Column", width = pct, items = { { type = "Container", style = "good", minHeight = "6px", items = { tb("\u{A0}", { size = "Small" }) } } } },
    }
    if pct < 100 then
        columns[2] = { type = "Column", width = 100 - pct, items = { { type = "Container", style = "emphasis", minHeight = "6px", items = { tb("\u{A0}", { size = "Small" }) } } } }
    end
    return { type = "ColumnSet", spacing = "Small", columns = columns }
end

local function currentAdvert()
    local ads = Card.Adverts or {}
    if #ads == 0 then return nil end
    local now = os.time()
    if now >= advertNext then
        advertIndex = (advertIndex % #ads) + 1
        advertNext = now + (Card.AdvertInterval or 10)
    end
    return ads[advertIndex]
end

local function footer(body)
    local ad = currentAdvert()
    if ad then
        body[#body + 1] = tb(ad, { horizontalAlignment = "Center", isSubtle = true, separator = true, spacing = "Large" })
    end
    local actions = {}
    for _, b in ipairs(Card.Buttons or {}) do
        actions[#actions + 1] = { type = "Action.OpenUrl", title = b.text, url = b.url }
    end
    return actions
end

local function encode(body, actions)
    return json.encode({
        type = "AdaptiveCard",
        ["$schema"] = "http://adaptivecards.io/schemas/adaptive-card.json",
        version = "1.3",
        body = body,
        actions = actions,
    })
end

local function queueCard(entry, position, total)
    local players = #GetPlayers()
    local waited = os.time() - entry.joinedAt
    local behind = total - position
    local pct = total <= 1 and 100 or (1 - (position - 1) / total) * 100

    local body = {
        header(),
        playerRow(entry),
        {
            type = "ColumnSet", spacing = "Large",
            columns = {
                stat("POSITION", tostring(position), "of " .. total, "accent"),
                stat("WAITING", clock(waited), "in queue"),
                stat("PLAYERS", tostring(players), "of " .. maxSlots()),
            },
        },
        tb("Your place in line", { size = "Small", isSubtle = true, spacing = "Medium" }),
        progressBar(pct),
    }

    if not entry.label then
        body[#body + 1] = tb(Card.NoPriority, { color = "warning", size = "Small", spacing = "Medium" })
    elseif behind > 0 then
        body[#body + 1] = tb(Card.AheadOf:format(behind), { size = "Small", isSubtle = true, spacing = "Medium" })
    end

    local actions = footer(body)
    return encode(body, actions)
end

local function splashCard(entry)
    local body = {
        header(),
        playerRow(entry),
        tb(Card.NoQueue, { size = "Medium", spacing = "Large" }),
        tb(("Current Player Count  %d / %d"):format(#GetPlayers(), maxSlots()), { isSubtle = true, spacing = "Small" }),
        tb(Card.Connecting, { color = "good", weight = "Bolder", spacing = "Medium" }),
    }
    local actions = footer(body)
    return encode(body, actions)
end

---------------------------------------------------------------------
-- Connecting
---------------------------------------------------------------------

local seq = 0

AddEventHandler("playerConnecting", function(name, _, deferrals)
    local src = source
    deferrals.defer()
    Wait(0)
    deferrals.update(Cfg.Messages.checking)

    local ids = getIds(src)
    if Cfg.RequireSteam and not ids.steam then return deferrals.done(Cfg.Messages.needSteam) end
    if Cfg.RequireDiscord and not ids.discord then return deferrals.done(Cfg.Messages.needDiscord) end

    local key = keyFor(src, ids)
    local prio = resolvePriority(src, ids, key)
    if not stillConnected(src) then return end -- gave up while we were looking things up

    local entry = Waiting[key]
    if entry then
        -- same player connecting again (e.g. pressed retry): take over the old entry
        entry.src, entry.deferrals = src, deferrals
    else
        seq = seq + 1
        local grace = Grace[key]
        entry = {
            key = key, src = src, deferrals = deferrals, seq = seq,
            joinedAt = (grace and grace.expires > os.time()) and grace.joinedAt or os.time(),
        }
        Grace[key] = nil
        Waiting[key] = entry
        Queue[#Queue + 1] = entry
    end

    entry.name = sanitize(name)
    entry.steam = ids.steam
    entry.discord = ids.discord
    entry.priority, entry.label, entry.color, entry.tier = prio.priority, prio.label, prio.color, prio.tier
    sortQueue()

    debug(("%s joined queue (prio %d %s), %d waiting"):format(entry.name, entry.priority, entry.label or "-", #Queue))

    -- Everyone sees the card for at least MinCardTime seconds before the loop lets them in
    entry.holdUntil = GetGameTimer() + (Cfg.MinCardTime or 0) * 1000
    entry.splash = Card.Splash and #Queue == 1 and occupied() < maxSlots()
    if entry.splash then
        deferrals.presentCard(splashCard(entry))
    else
        local pos = 1
        for i, e in ipairs(Queue) do if e == entry then pos = i end end
        deferrals.presentCard(queueCard(entry, pos, #Queue))
    end

    if Config.QueueWebhook ~= "" then
        Log({
            title = "Queue: " .. entry.name,
            color = Config.LogColors.queue,
            webhook = Config.QueueWebhook,
            fields = {
                { name = "Priority", value = (entry.label or "Standard") .. " (" .. entry.priority .. ")", inline = true },
                { name = "Waiting", value = tostring(#Queue), inline = true },
                { name = "Discord", value = entry.discord and ("<@" .. entry.discord .. ">") or "none", inline = true },
            },
        })
    end
end)

AddEventHandler("playerJoining", function()
    local key = keyFor(source, getIds(source))
    Joining[key] = nil
end)

AddEventHandler("playerDropped", function(reason)
    if not Cfg.Reconnect.enabled then return end
    local r = tostring(reason or ""):lower()
    for _, word in ipairs(Cfg.Reconnect.ignoreReasons or {}) do
        if r:find(word, 1, true) then return end
    end
    Recent[keyFor(source, getIds(source))] = os.time() + Cfg.Reconnect.window
end)

---------------------------------------------------------------------
-- Queue loop
---------------------------------------------------------------------

CreateThread(function()
    local nextCards = 0
    while true do
        local now, timer = os.time(), GetGameTimer()

        -- drop players who closed the game / cancelled
        for i = #Queue, 1, -1 do
            local e = Queue[i]
            if not stillConnected(e.src) then
                table.remove(Queue, i)
                Waiting[e.key] = nil
                Grace[e.key] = { joinedAt = e.joinedAt, expires = now + Cfg.QueueGrace }
                debug(e.name .. " left the queue")
            end
        end

        for k, v in pairs(Grace) do if v.expires <= now then Grace[k] = nil end end
        for k, v in pairs(Joining) do if v <= now then Joining[k] = nil end end
        for k, v in pairs(Recent) do if v <= now then Recent[k] = nil end end

        -- let people in while there's room
        -- (players still inside their minimum card time are skipped, not blocking the rest)
        local free = maxSlots() - occupied()
        local i = 1
        while free > 0 and Queue[i] do
            local e = Queue[i]
            if e.holdUntil and e.holdUntil > timer then
                i = i + 1
            else
                removeEntry(e)
                Joining[e.key] = now + Cfg.JoinTimeout
                debug(e.name .. " admitted")
                e.deferrals.done()
                free = free - 1
            end
        end

        -- refresh cards
        if now >= nextCards then
            nextCards = now + (Cfg.CardRefresh or 2)
            local total = #Queue
            for i, e in ipairs(Queue) do
                if e.splash and i == 1 then
                    e.deferrals.presentCard(splashCard(e))
                else
                    e.splash = false
                    e.deferrals.presentCard(queueCard(e, i, total))
                end
            end
        end

        Wait(1000)
    end
end)

---------------------------------------------------------------------
-- Exports & commands
---------------------------------------------------------------------

exports("GetQueueSize", function() return #Queue end)

exports("GetQueue", function()
    local list, now = {}, os.time()
    for i, e in ipairs(Queue) do
        list[i] = { position = i, name = e.name, priority = e.priority, label = e.label, tier = e.tier, waiting = now - e.joinedAt }
    end
    return list
end)

-- console / ace: command.queuelist
RegisterCommand("queuelist", function(src)
    local lines = { ("Queue: %d waiting | %d/%d slots used | %d joining"):format(#Queue, occupied(), maxSlots(), countTable(Joining)) }
    for i, e in ipairs(Queue) do
        lines[#lines + 1] = ("  #%d %s  prio %d (%s)  %s"):format(i, e.name, e.priority, e.label or "Standard", clock(os.time() - e.joinedAt))
    end
    if src == 0 then
        print(table.concat(lines, "\n"))
    else
        for _, l in ipairs(lines) do TriggerClientEvent("chat:addMessage", src, { args = { "Queue", l } }) end
    end
end, true)
