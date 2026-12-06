-- * ==================================================
-- * Everything that touches vorp_core, vorp_inventory, ez_logs or Discord webhooks lives here
-- * ==================================================

Core = exports.vorp_core:GetCore()
Inv = exports.vorp_inventory

DebugPrint = function(...)
    if Config.Debug then print("^3[ez_donations]^7", ...) end
end

--- Player identifiers by type: { license = "...", discord = "...", steam = "...", fivem = "..." }
GetIds = function(src)
    local ids = {}
    for _, id in ipairs(GetPlayerIdentifiers(src) or {}) do
        local t, v = id:match("^([^:]+):(.+)$")
        if t and not ids[t] then ids[t] = v end
    end
    return ids
end

GetDiscordId = function(src)
    return GetIds(src).discord
end

--- The player's user + character: { user, character, charId, identifier, name } or nil without a character
GetIdentity = function(src)
    local user = Core.getUser(src)
    local character = user and user.getUsedCharacter
    if not character then return nil end
    local name = ((character.firstname or "") .. " " .. (character.lastname or "")):gsub("^%s+", ""):gsub("%s+$", "")
    return {
        user = user,
        character = character,
        charId = tonumber(character.charIdentifier),
        identifier = character.identifier,
        name = name,
    }
end

Notify = function(src, text, ok)
    if ok == false then return jo.notif.rightError(src, text) end
    if ok == true then return jo.notif.rightSuccess(src, text) end
    jo.notif.right(src, text)
end

-- * ---------- Inventory ----------

local function isWeapon(name)
    return type(name) == "string" and name:upper():sub(1, 7) == "WEAPON_"
end

--- Can the player carry every item in the list? items = {{ item, amount }}
--- returns true or false, the item that doesn't fit
CanCarryAll = function(src, items)
    local weapons, total = 0, 0
    for _, it in ipairs(items) do
        local amount = tonumber(it.amount) or 1
        if isWeapon(it.item) then
            weapons = weapons + amount
            if not Inv:canCarryWeapons(src, weapons, nil, it.item) then return false, it.item end
        else
            if not Inv:getItemDB(it.item) then return false, it.item end
            total = total + amount
            if not Inv:canCarryItem(src, it.item, amount) then return false, it.item end
        end
    end
    if total > 0 and not Inv:canCarryItems(src, total) then return false, "space" end
    return true
end

--- Gives the items (check CanCarryAll first). tag goes into weapon serial numbers.
GiveAll = function(src, charId, items, tag)
    for _, it in ipairs(items) do
        local amount = tonumber(it.amount) or 1
        if isWeapon(it.item) then
            local comps = {}
            if it.comps then
                local ok, decoded = pcall(json.decode, it.comps)
                comps = ok and type(decoded) == "table" and decoded or {}
            end
            for i = 1, amount do
                local serial = ("%s-C%s-%d-%s-%d"):format(it.serial_number or it.item, tostring(charId), i, tostring(tag or ""), math.random(1000, 9999))
                Inv:createWeapon(src, it.item, {}, {}, comps, function() end, nil, serial, it.label, it.description)
            end
        else
            Inv:addItem(src, it.item, amount, it.metadata)
        end
    end
end

-- * ---------- Logs (ez_donations_webhook in webhooks.cfg) ----------
-- Through ez_logs when it runs (adds the player block), straight to Discord without it

local warned = {}

--- entry = { title, color, description, fields = {{ name, value, inline }}, src, webhook }
Log = function(entry)
    local webhook = entry.webhook or Config.Webhook
    if not webhook or webhook == "" then
        if not warned[entry.webhook and "queue" or "main"] then
            warned[entry.webhook and "queue" or "main"] = true
            print("^3[ez_donations] No webhook set, logs are not sent. Set ez_donations_webhook in webhooks.cfg^7")
        end
        return DebugPrint(entry.title, entry.description or "")
    end

    local src = entry.src
    if src and GetResourceState("ez_logs") == "started" and GetPlayerName(src) then
        local ok = pcall(function()
            exports.ez_logs:CreateLog({
                title = entry.title,
                color = entry.color,
                message = entry.description or "",
                fields = entry.fields,
                players = { src },
                webhook = webhook,
            })
        end)
        if ok then return end
    end

    local fields = {}
    for _, f in ipairs(entry.fields or {}) do
        fields[#fields + 1] = { name = tostring(f.name), value = tostring(f.value or "-"):sub(1, 1000), inline = f.inline == true }
    end
    if src and GetPlayerName(src) then
        local ids = GetIds(src)
        local lines = { ("Server ID: `%d`"):format(src) }
        if ids.discord then lines[#lines + 1] = "Discord: <@" .. ids.discord .. ">" end
        if ids.license then lines[#lines + 1] = "License: `license:" .. ids.license .. "`" end
        table.insert(fields, 1, { name = "Player: " .. GetPlayerName(src), value = table.concat(lines, "\n") })
    end
    PerformHttpRequest(webhook, function() end, "POST", json.encode({
        username = "Bright Falls Donations",
        embeds = { {
            title = entry.title,
            description = entry.description,
            color = entry.color,
            fields = fields,
            footer = { text = "ez_donations" },
            timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        } },
    }), { ["Content-Type"] = "application/json" })
end
