-- * ==================================================
-- * What each Tebex package type does. The type is the "type" sent by /tebexredeem.
-- *
-- * Every action gets ctx = { src, identity, value, fivemid, code } and returns ok, message.
-- *   src / identity are nil when the package is auto-redeemed with nobody in game.
-- *   Return false without giving anything: the code goes back and can be redeemed again.
-- * ==================================================

Actions = {}

local function needPlayer(ctx)
    if not ctx.src or not ctx.identity then return false, Lang.noCharacter end
    return true
end

local function amountOf(value, fallback)
    local n = tonumber(value)
    if not n then return fallback end
    return math.floor(n)
end

-- Logs only, for testing the Tebex hookup
Actions.test = function(ctx)
    Log({
        title = "Tebex test redeem",
        color = Config.LogColors.purchase,
        fields = {
            { name = "Value", value = tostring(ctx.value), inline = true },
            { name = "FiveM ID", value = tostring(ctx.fivemid), inline = true },
            { name = "Character", value = ctx.identity and tostring(ctx.identity.charId) or "-", inline = true },
        },
        src = ctx.src,
    })
    return true, "Test redeem worked"
end

Actions.gold = function(ctx)
    local ok, err = needPlayer(ctx)
    if not ok then return false, err end
    local amount = amountOf(ctx.value, 0)
    if amount <= 0 then return false, Lang.failed end
    ctx.identity.character.addCurrency(1, amount, true) -- true: skip the gold anti-cheat
    return true, ("%d gold"):format(amount)
end

Actions.cash = function(ctx)
    local ok, err = needPlayer(ctx)
    if not ok then return false, err end
    local amount = tonumber(ctx.value) or 0
    if amount <= 0 then return false, Lang.failed end
    ctx.identity.character.addCurrency(0, amount)
    return true, ("$%s cash"):format(amount)
end

local STABLE = "blackwater" -- where bundle horses and wagons are waiting
local STABLE_WAIT = 10000   -- ms to wait for kd_stable to save a horse

--- Adds a horse through kd_stable. Returns true once it's saved
local function giveHorse(src, horse)
    local answer, isDone = promise.new(), false
    local function finish(ok)
        if isDone then return end
        isDone = true
        answer:resolve(ok == true)
    end
    SetTimeout(STABLE_WAIT, finish)
    TriggerEvent("kd_stable:server:AddNewHorse", src, STABLE, horse.model, horse.name, { female = horse.female }, finish)
    return Citizen.Await(answer)
end

Actions.bundle = function(ctx)
    local ok, err = needPlayer(ctx)
    if not ok then return false, err end
    local bundle = Config.Bundles[tostring(ctx.value)]
    if not bundle then return false, "That bundle doesn't exist any more. Contact an admin with your code" end

    local fits = CanCarryAll(ctx.src, bundle.items or {})
    if not fits then return false, "You can't carry everything in this bundle. Make some room and try again" end

    if (bundle.horse or bundle.wagon) and GetResourceState("kd_stable") ~= "started" then
        return false, "The stables are closed right now. Try again later"
    end
    -- The horse goes first: if it can't be added nothing else is given, and the purchase stays waiting
    if bundle.horse and not giveHorse(ctx.src, bundle.horse) then
        return false, "Your horse couldn't be added. Contact an admin if it keeps happening"
    end

    local character = ctx.identity.character
    GiveAll(ctx.src, ctx.identity.charId, bundle.items or {}, ctx.code)
    if (bundle.cash or 0) > 0 then character.addCurrency(0, bundle.cash) end
    if (bundle.gold or 0) > 0 then character.addCurrency(1, bundle.gold, true) end
    if (bundle.inventory or 0) > 0 then character.updateInvCapacity(bundle.inventory) end
    if bundle.wagon then
        TriggerEvent("kd_stable:server:AddNewWagon", ctx.src, STABLE, bundle.wagon.model, bundle.wagon.name)
    end
    local message = ("The %s bundle"):format(tostring(ctx.value))
    if bundle.horse then message = ("%s. Your horse %s is in the Blackwater stable"):format(message, bundle.horse.name) end
    return true, message
end

Actions.addphonograph = function(ctx)
    local ok, err = needPlayer(ctx)
    if not ok then return false, err end
    local amount = math.max(1, amountOf(ctx.value, 1))
    if not CanCarryAll(ctx.src, { { item = "phonograph", amount = amount } }) then
        return false, "You can't carry the phonograph. Make some room and try again"
    end
    Inv:addItem(ctx.src, "phonograph", amount)
    return true, amount > 1 and (amount .. " phonographs") or "A phonograph"
end

Actions.reborn = function(ctx)
    local ok, err = needPlayer(ctx)
    if not ok then return false, err end
    local amount = math.max(1, amountOf(ctx.value, 1))
    if not CanCarryAll(ctx.src, { { item = "reborntoken", amount = amount } }) then
        return false, "You can't carry the reborn token. Make some room and try again"
    end
    Inv:addItem(ctx.src, "reborntoken", amount)
    return true, amount > 1 and (amount .. " reborn tokens") or "A reborn token"
end

Actions.inventoryincrease = function(ctx)
    local ok, err = needPlayer(ctx)
    if not ok then return false, err end
    local amount = amountOf(ctx.value, 1)
    if amount <= 0 then return false, Lang.failed end
    ctx.identity.character.updateInvCapacity(amount)
    return true, ("%d extra inventory slots"):format(amount)
end

-- One (or value) more character slot, up to Config.MaxCharSlots
local function addCharSlots(ctx, amount)
    local ok, err = needPlayer(ctx)
    if not ok then return false, err end
    local user = ctx.identity.user
    local current = tonumber(user.getCharperm) or 1
    if current + amount > Config.MaxCharSlots then
        return false, ("You can't have more than %d character slots"):format(Config.MaxCharSlots)
    end
    user.setCharperm(current + amount)
    return true, ("Character slots: %d"):format(current + amount)
end

Actions.charslot = function(ctx)
    return addCharSlots(ctx, 1)
end

Actions.addchar = function(ctx)
    return addCharSlots(ctx, math.max(1, amountOf(ctx.value, 1)))
end

Actions.pedscale = function(ctx)
    local ok, err = needPlayer(ctx)
    if not ok then return false, err end
    local scale = tonumber(ctx.value)
    if not scale or scale <= 0 then return false, Lang.failed end
    local character = ctx.identity.character
    local decoded, skin = pcall(json.decode, character.skin or "")
    if not decoded or type(skin) ~= "table" then return false, Lang.failed end
    skin.Scale = scale
    local encoded = json.encode(skin)
    character.updateSkin(encoded)
    TriggerClientEvent("vorpcharacter:updateCache", ctx.src, encoded, nil)
    return true, ("Character scale set to %s"):format(scale)
end

Actions.namechange = function(ctx)
    local ok, err = needPlayer(ctx)
    if not ok then return false, err end
    local first, last = tostring(ctx.value or ""):match("^%s*(%a+)%s+(%a+)%s*$")
    if not first or #first < 3 or #last < 3 then
        return false, "The name on this purchase isn't valid (first and last name, letters only, 3+ each). Contact an admin with your code"
    end
    ctx.identity.character.setFirstname(first)
    ctx.identity.character.setLastname(last)
    return true, ("Name changed to %s %s"):format(first, last)
end

-- Needs no player: works with auto-redeem
Actions.vpnaccess = function(ctx)
    if not ctx.fivemid then return false, Lang.failed end
    MySQL.insert.await("INSERT IGNORE INTO vpn_access (fivemid) VALUES (?)", { ctx.fivemid })
    return true, "VPN access"
end

-- * ---------- How each type reads in the Purchases window ----------

local function title(s)
    return (tostring(s):gsub("^%l", string.upper))
end

Describe = {
    test = function(v) return "Test purchase (" .. tostring(v) .. ")" end,
    gold = function(v) return amountOf(v, 0) .. " gold" end,
    cash = function(v) return "$" .. tostring(v) .. " cash" end,
    bundle = function(v) return title(v) .. " bundle" end,
    addphonograph = function(v) return amountOf(v, 1) > 1 and (amountOf(v, 1) .. " phonographs") or "Phonograph" end,
    reborn = function(v) return amountOf(v, 1) > 1 and (amountOf(v, 1) .. " reborn tokens") or "Reborn token" end,
    inventoryincrease = function(v) return "+" .. amountOf(v, 1) .. " inventory slots" end,
    charslot = function() return "Character slot" end,
    addchar = function(v) return amountOf(v, 1) > 1 and (amountOf(v, 1) .. " character slots") or "Character slot" end,
    pedscale = function(v) return "Character scale " .. tostring(v) end,
    namechange = function(v) return "Name change to " .. tostring(v) end,
    vpnaccess = function() return "VPN access" end,
}

--- What a purchase row is called in the window
function DescribeRow(row)
    if row.label and row.label ~= "" then return row.label end
    local fn = Describe[row.type]
    local ok, text = pcall(fn or function() return nil end, row.value)
    return ok and text or (tostring(row.type) .. " " .. tostring(row.value))
end
