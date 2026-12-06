-- * ==================================================
-- * The Purchases window (NUI): what's waiting for the player, collected onto the character they're
-- * playing, plus a transaction code box. The server checks and claims everything.
-- * Opened with TriggerEvent("ez_donations:inputRedeem") (ez_banking's teller) or Config.Command.
-- * ==================================================

local Open = false

local function charId()
    local char = LocalPlayer.state.Character
    return char and char.CharId or nil
end

local function close()
    if not Open then return end
    Open = false
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "close" })
end

local function list()
    local result = jo.callback.triggerServer("ez_donations:server:purchases")
    return type(result) == "table" and result or { items = {} }
end

local function open()
    if Open then return end
    if IsPedDeadOrDying(PlayerPedId(), true) then return end
    Open = true
    SetNuiFocus(true, true)
    SendNUIMessage({ action = "open", data = { loading = true } })
    local data = list()
    if Open then SendNUIMessage({ action = "list", data = data }) end
end

RegisterNetEvent("ez_donations:inputRedeem", open)

RegisterNUICallback("close", function(_, cb)
    close()
    cb({})
end)

RegisterNUICallback("refresh", function(_, cb)
    if not Open then return cb({}) end
    cb(list())
end)

RegisterNUICallback("claim", function(body, cb)
    if not Open or type(body) ~= "table" then return cb({ ok = false, error = Lang.gone }) end
    local result = jo.callback.triggerServer("ez_donations:server:claim", tonumber(body.id))
    cb(type(result) == "table" and result or { ok = false, error = Lang.failed })
end)

RegisterNUICallback("redeem", function(body, cb)
    if not Open or type(body) ~= "table" or type(body.code) ~= "string" then return cb({ ok = false, error = Lang.emptyCode }) end
    local result = jo.callback.triggerServer("ez_donations:server:redeem", body.code)
    cb(type(result) == "table" and result or { ok = false, error = Lang.failed })
end)

if Config.Command then
    RegisterCommand(Config.Command, open, false)
    TriggerEvent("chat:addSuggestion", "/" .. Config.Command, Lang.redeemHelp, {})
end

if Config.CharIdCommand then
    RegisterCommand(Config.CharIdCommand, function()
        local id = charId()
        local text = id and Lang.charId:format(id) or Lang.noCharId
        TriggerEvent("chat:addMessage", { color = { 255, 0, 0 }, multiline = true, args = { text } })
        TriggerEvent("vorp:TipRight", text, 10000)
    end, false)
    TriggerEvent("chat:addSuggestion", "/" .. Config.CharIdCommand, Lang.charIdHelp, {})
end

AddEventHandler("onResourceStop", function(name)
    if name == GetCurrentResourceName() and Open then SetNuiFocus(false, false) end
end)
