-- * ==================================================
-- * Purchases. /tebexredeem stores them under the buyer's Tebex (Cfx.re) account; the player collects
-- * them in the Purchases window onto the character they're playing, or enters a transaction code.
-- * A row is claimed (deleted) before anything is given, so it can only be used once, even with two
-- * players at the same moment. If giving fails, the row goes back exactly as it was.
-- * ==================================================

local Busy = {}      -- [src] = true while their claim runs
local Cooldown = {}  -- [src] = os.time() they can try again after an invalid code

-- created_at comes back as text: oxmysql turns DATETIME into a millisecond number, which MySQL won't take back
local COLUMNS = "id, code, type, value, fivemid, label, owner_only, DATE_FORMAT(created_at, '%Y-%m-%d %H:%i:%s') AS created_at"

--- Puts a claimed row back exactly as it was. If even that fails, the whole row is printed and logged so an
--- admin can restore it by hand: a purchase must never just disappear.
local function giveBack(row)
    local ok, err = pcall(function()
        MySQL.insert.await("INSERT INTO redeem (id, code, type, value, fivemid, label, owner_only, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, COALESCE(?, NOW()))",
            { row.id, row.code, row.type, row.value, row.fivemid, row.label, tonumber(row.owner_only) or (row.owner_only == true and 1) or 0, row.created_at })
    end)
    if ok then return true end
    local dump = json.encode({ id = row.id, code = row.code, type = row.type, value = row.value, fivemid = row.fivemid, label = row.label, owner_only = row.owner_only })
    print(("^1[ez_donations] COULD NOT PUT A PURCHASE BACK, restore it by hand: %s (%s)^7"):format(dump, tostring(err)))
    Log({
        title = "Purchase could not be put back",
        color = Config.LogColors.failed,
        description = "Restore this row in the `redeem` table by hand:\n```json\n" .. dump .. "\n```",
    })
    return false
end

local function ownerOnly(row)
    return row.owner_only == true or tonumber(row.owner_only) == 1
end

--- Runs one action safely. Returns ok, message
local function run(row, ctx)
    local action = Actions[row.type]
    if not action then return false, Lang.unknownType end
    ctx.value, ctx.fivemid, ctx.code = row.value, row.fivemid, row.code
    local okCall, ok, message = pcall(action, ctx)
    if not okCall then
        print(("^1[ez_donations] %s action failed for code %s: %s^7"):format(row.type, row.code, tostring(ok)))
        return false, Lang.failed
    end
    return ok == true, message
end

local function logClaim(src, identity, row, ok, message, how)
    Log({
        title = ok and "Purchase collected" or "Purchase not collected",
        color = ok and Config.LogColors.redeem or Config.LogColors.failed,
        fields = {
            { name = "Purchase", value = DescribeRow(row), inline = true },
            { name = "Code", value = "`" .. tostring(row.code) .. "`", inline = true },
            { name = "Type / value", value = tostring(row.type) .. " / " .. tostring(row.value), inline = true },
            { name = "Character", value = identity and ("**%s** (char `%s`)"):format(identity.name, identity.charId) or "-", inline = true },
            { name = "Buyer Tebex ID", value = tostring(row.fivemid or "-"), inline = true },
            { name = "How", value = how, inline = true },
            { name = ok and "Given" or "Reason", value = tostring(message or "-"), inline = false },
        },
        src = src,
    })
end

--- Gives rows that are already ours (deleted). Returns given, errors
local function giveRows(src, identity, rows, how)
    local given, errors = {}, {}
    for _, row in ipairs(rows) do
        local ok, message = run(row, { src = src, identity = identity })
        if ok then
            given[#given + 1] = message or DescribeRow(row)
        else
            giveBack(row)
            errors[#errors + 1] = message or Lang.failed
        end
        pcall(logClaim, src, identity, row, ok, message, how)
    end
    return given, errors
end

local function take(id)
    return (tonumber(MySQL.update.await("DELETE FROM redeem WHERE id = ?", { id })) or 0) > 0
end

-- * ---------- What the window shows ----------

local function purchasesFor(src)
    local ids = GetIds(src)
    local fivemids = FivemIdsFor(ids)
    local items = {}
    if #fivemids > 0 then
        local params = { Config.UnclaimedExpiryDays }
        for _, f in ipairs(fivemids) do params[#params + 1] = tonumber(f) end
        local rows = MySQL.query.await(("SELECT %s, GREATEST(0, ? - DATEDIFF(NOW(), created_at)) AS days_left FROM redeem WHERE fivemid IN (%s) ORDER BY created_at, id")
            :format(COLUMNS, Placeholders(#fivemids)), params) or {}
        for _, row in ipairs(rows) do
            if Actions[row.type] then
                items[#items + 1] = { id = row.id, label = DescribeRow(row), daysLeft = tonumber(row.days_left) or 0 }
            end
        end
    end
    local identity = GetIdentity(src)
    local tier = GetSubscriptionByIds(ids)
    return {
        items = items,
        character = identity and { name = identity.name, charId = identity.charId } or nil,
        loggedIn = ids.fivem ~= nil,
        linked = #fivemids > 0,
        tier = tier.tier ~= "none" and Config.Tiers[tier.tier].label or nil,
        expiryDays = Config.UnclaimedExpiryDays,
        website = Config.Website,
    }
end

local function begin(src)
    local identity = GetIdentity(src)
    if not identity then return nil, Lang.noCharacter end
    if Busy[src] then return nil, Lang.busy end
    Busy[src] = true
    return identity
end

-- * ---------- Claiming from the list ----------

local function claimOne(src, id)
    id = tonumber(id)
    if not id then return { ok = false, error = Lang.gone } end
    local identity, err = begin(src)
    if not identity then return { ok = false, error = err } end

    local row = MySQL.single.await("SELECT " .. COLUMNS .. " FROM redeem WHERE id = ?", { id })
    local mine = false
    if row then
        for _, f in ipairs(FivemIdsFor(GetIds(src))) do
            if tostring(row.fivemid) == f then mine = true end
        end
    end
    if not row or not mine or not take(id) then
        Busy[src] = nil
        return { ok = false, error = Lang.gone }
    end

    local given, errors = giveRows(src, identity, { row }, "Purchases list")
    Busy[src] = nil
    if #given == 0 then return { ok = false, error = errors[1] } end
    return { ok = true, messages = given }
end

-- * ---------- Entering a code ----------

local function claimCode(src, code)
    if type(code) ~= "string" then return { ok = false, error = Lang.emptyCode } end
    code = code:gsub("^%s+", ""):gsub("%s+$", "")
    if code == "" or #code > 100 then return { ok = false, error = Lang.emptyCode } end
    if (Cooldown[src] or 0) > os.time() then return { ok = false, error = Lang.cooldown } end
    local identity, err = begin(src)
    if not identity then return { ok = false, error = err } end

    -- Subscription rewards (owner_only) never go by code: only the buying account collects them from its list
    local rows, mine, locked = MySQL.query.await("SELECT " .. COLUMNS .. " FROM redeem WHERE code = ?", { code }) or {}, {}, false
    for _, row in ipairs(rows) do
        if ownerOnly(row) then
            locked = true
        elseif take(row.id) then
            mine[#mine + 1] = row
        end
    end

    if #mine == 0 then
        Busy[src] = nil
        local subLabel = SubCodeTier(code)
        if subLabel or locked then
            return { ok = false, error = Lang.subLoginOnly:format(subLabel or "subscription") }
        end
        Cooldown[src] = os.time() + Config.RedeemCooldown
        return { ok = false, error = Lang.invalidCode }
    end

    local given, errors = giveRows(src, identity, mine, "Transaction code")
    Busy[src] = nil
    if #given == 0 then return { ok = false, error = errors[1] } end
    return { ok = true, messages = given, errors = errors }
end

-- * ---------- Callbacks ----------

jo.callback.register("ez_donations:server:purchases", function(src)
    if not AwaitDatabase() then return { items = {} } end
    return purchasesFor(src)
end)

--- Always answers the window, even if something breaks halfway (otherwise it waits forever)
local function answer(src, fn, arg)
    local ok, result = pcall(fn, src, arg)
    if not ok then
        print(("^1[ez_donations] claim failed for player %s: %s^7"):format(tostring(src), tostring(result)))
        Busy[src] = nil
        result = { ok = false, error = Lang.failed }
    end
    if result.ok then Notify(src, Lang.redeemed, true) end
    local okList, list = pcall(purchasesFor, src)
    result.list = okList and list or nil
    return result
end

jo.callback.register("ez_donations:server:claim", function(src, id)
    return answer(src, claimOne, id)
end)

jo.callback.register("ez_donations:server:redeem", function(src, code)
    return answer(src, claimCode, code)
end)

AddEventHandler("playerDropped", function()
    Busy[source] = nil
    Cooldown[source] = nil
end)

-- * ---------- Tebex command (server console only) ----------
-- tebexredeem {"code":"{transaction}","type":"gold","value":"50","id":"{id}"}
RegisterCommand("tebexredeem", function(source, args, raw)
    if source ~= 0 then return print("[ez_donations] tebexredeem can only be run from the server console") end
    if not AwaitDatabase() then return print("^1[ez_donations] tebexredeem: database not ready^7") end

    -- the json as one argument (how Tebex sends it), or everything after the command if it has spaces
    local okJson, data = pcall(json.decode, args[1] or "")
    if not okJson or type(data) ~= "table" then
        okJson, data = pcall(json.decode, raw:match("^%S+%s+(.+)$") or "")
    end
    if not okJson or type(data) ~= "table" then
        return print("[ez_donations] tebexredeem: bad json: " .. tostring(args[1]))
    end

    local row = { code = data.code, type = data.type, value = data.value, fivemid = tonumber(data.id) }
    if not row.code or not row.type or row.value == nil or not row.fivemid then
        return print('[ez_donations] usage: tebexredeem {"code":"{transaction}","type":"gold","value":"50","id":"{id}"}')
    end
    if not Actions[row.type] then
        print(("^3[ez_donations] tebexredeem: unknown type '%s', storing it anyway^7"):format(tostring(row.type)))
    end

    -- Auto-redeem: packages that need nobody in game (vpnaccess). Anything else waits to be collected.
    if data.autoredeem == true or data.autoredeem == "true" then
        local ok, message = run(row, {})
        if ok then
            logClaim(nil, nil, row, true, message, "Auto-redeemed")
            return print(("[ez_donations] auto-redeemed %s (%s)"):format(row.code, row.type))
        end
        print(("[ez_donations] couldn't auto-redeem %s (%s): %s. Waiting to be collected"):format(row.code, row.type, tostring(message)))
    end

    MySQL.insert.await("INSERT INTO redeem (code, type, value, fivemid) VALUES (?, ?, ?, ?)",
        { row.code, row.type, tostring(row.value), row.fivemid })
    local linked = LinkedDiscords(row.fivemid)[1]
    Log({
        title = "Tebex purchase",
        color = Config.LogColors.purchase,
        fields = {
            { name = "Purchase", value = DescribeRow(row), inline = true },
            { name = "Code", value = "`" .. tostring(row.code) .. "`", inline = true },
            { name = "Buyer Tebex ID", value = "`" .. tostring(row.fivemid) .. "`", inline = true },
            { name = "Discord", value = linked and ("<@" .. linked .. ">") or "not linked (shows when they log in to Cfx.re, or by code)", inline = false },
        },
    })
    print(("[ez_donations] stored %s: %s = %s for Tebex account %s"):format(row.code, row.type, tostring(row.value), row.fivemid))
end, true)
