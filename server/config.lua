-- * ==================================================
-- * ez_donations · server config (players never download this file)
-- * ==================================================

-- * ---------- Logs ----------
-- Set these in webhooks.cfg:
--   set ez_donations_webhook "https://discord.com/api/webhooks/..."        purchases, redeems, subscriptions
--   set ez_donations_queue_webhook "https://discord.com/api/webhooks/..."  (optional) players joining the queue
Config.Webhook = GetConvar("ez_donations_webhook", "")
Config.QueueWebhook = GetConvar("ez_donations_queue_webhook", "")
Config.LogColors = {
    purchase = 12192009,
    redeem = 3066993,
    failed = 15158332,
    sub = 15844367,
    expired = 9807270,
    queue = 3447003,
}

-- * ---------- Purchases ----------
-- Purchases and monthly rewards wait, unclaimed, under the buyer's Tebex (Cfx.re) account until they collect
-- them in the Purchases window onto the character they're playing.
Config.UnclaimedExpiryDays = 90 -- unclaimed purchases / rewards are removed after this many days (checked hourly)
Config.RedeemCooldown = 3       -- seconds a player waits after an invalid code (stops code guessing)
Config.MaxCharSlots = 5         -- charslot / addchar purchases stop here

-- * ---------- Subscriptions ----------
-- One place for every tier. ez_discord, the queue, vorp_inventory, ez_animation, kd_stable and
-- jo_registerFilter all read tiers through ez_donations, so keep the names and ranks stable.
--   rank        higher = better tier (GetSubscriptionByDiscordId returns the best one a player has)
--   discordRole given on /subredeem, taken away when the sub expires
--   monthly     cash / gold waiting to be collected after every subredeem (each month's renewal)
--   queue       priority in the connection queue (higher joins first) and the colour of the tier name
--               colours: default | accent | good | warning | attention | light
Config.SubExpiryDays = 33     -- safety net: a sub that hasn't been renewed for this many days is removed (checked hourly)
Config.SubExpireMinAge = 25   -- subexpire (Tebex expiry command) skips a sub paid for in the last this-many days
                              -- unless the code matches, so a cancel + instant re-buy keeps the new sub

Config.Tiers = {
    emerald = {
        label = "Emerald",
        rank = 1,
        discordRole = "1426786026587820053",
        monthly = {},
        queue = { priority = 60, color = "good" },
    },
    ruby = {
        label = "Ruby",
        rank = 2,
        discordRole = "1426786094233419836",
        monthly = { gold = 10 },
        queue = { priority = 70, color = "attention" },
    },
    sapphire = {
        label = "Sapphire",
        rank = 3,
        discordRole = "1426786135878930492",
        monthly = { gold = 20 },
        queue = { priority = 80, color = "accent" },
    },
    diamond = {
        label = "Diamond",
        rank = 4,
        discordRole = "1426786193793744938",
        monthly = { gold = 70 },
        queue = { priority = 90, color = "accent" },
    },
    topg = {
        label = "Top G",
        rank = 5,
        discordRole = "1474157990067306730",
        monthly = { gold = 100 },
        queue = { priority = 90, color = "warning" },
    },
}

-- * ---------- Free tiers for staff ----------
-- [vorp group] = tier name from Config.Tiers. Checks the account's group (users) and the group of any of their
-- characters; the best tier wins, and a higher tier they pay for still counts.
-- They get the tier's perks, queue priority and Discord roles (that tier and the ones below it, same as buying it),
-- but NOT the monthly gold / cash. It ends when they leave the group (perks within ~10 minutes, roles next join).
Config.GroupTiers = {
    superadmin = "sapphire",
    owner = "topg",
    -- admin = "ruby",
}

-- * ---------- Subscription letters (ez_mail) ----------
-- To the character the subscriber played last (one with a PO box). Without a PO box or ez_mail: a notification, now
-- or at their next login. One letter for their best tier, once per payment. Texts: Lang.letter* in shared/lang.lua.
-- The script only sees payments, not whether someone cancelled on Tebex: the first letter goes to every subscriber.
Config.Letters = {
    Enabled = true,

    DueSoon = true,    -- the next payment is near
    DaysBefore = 3,    -- that many days before it
    Missed = true,     -- the payment didn't come, the tier ends at SubExpiryDays
    MissedDays = 1,    -- days after the payment was due. Together with a month it has to stay below SubExpiryDays
    Ended = true,      -- the tier ended: what they lost
    EndedWait = 5,     -- minutes, so an upgrade or an instant re-buy sends nothing

    From = "Bright Falls Subscriptions",
    Paper = "ledger",  -- parchment, linen, ledger, mourning
    Seal = "gold",     -- crimson, black, forest, navy, gold

    -- What the letters list as lost. The monthly gold and cash come from Config.Tiers. Only text: a perk is given by its
    -- own script, so change this when a perk changes. from = the lowest tier with the perk, or values = what each
    -- tier has (none = without a subscription; a tier that isn't listed has the one below it)
    Perks = {
        { text = "Priority in the queue", from = "emerald" },
        { text = "GIFs on Discord", from = "emerald" },
        { text = "Scenes", from = "emerald" },
        { text = "Every satchel theme, apart from the ones you bought", from = "sapphire" }, -- Config.Looks.MinRank in vorp_inventory
        { text = "NPC clothing you didn't buy, also in your outfits", from = "sapphire" },
        { text = "Free clothes and colours", from = "sapphire" },
        { text = "Premade outfits and outfit items", from = "sapphire" },
        { text = "NPC hairstyles", from = "diamond" },
        { text = "Saved outfits", values = { none = 30, emerald = 40, ruby = 50, sapphire = 70, diamond = 100, topg = 200 } }, -- OUTFIT_LIMITS in jo_registerFilter
        { text = "Item shop discount", values = { sapphire = "5%", diamond = "10%", topg = "15%" } },
        { text = "Subscriber emotes", from = "sapphire" },
        { text = "Horse colour palette", from = "sapphire" },
        { text = "Double item limits in your inventory", from = "sapphire" },
        { text = "Free vehicle", values = { sapphire = "Bicycle", diamond = "Camerton", topg = "Frontier R, Camerton, Bicycle" } },
        { text = "Free boat", values = { diamond = "Tug Boat", topg = "Guama Ship, Tug Boat" } },
        { text = "Free fast travel", from = "diamond" },
        { text = "House tax exemption", from = "topg" },
        { text = "MLO home", from = "topg" },
    },
}

-- * ---------- Bundles (redeem type "bundle", Tebex value = the bundle name) ----------
-- items:     { item, amount } — weapons (WEAPON_*) can also have label, description, serial_number, comps (json)
-- cash/gold: currency added   inventory: extra inventory slots   wagon: { model, name } given through kd_stable
-- horse:     { model, name, female = true } given through kd_stable. The model has to be in its Config.horses, which sets the stats
Config.Bundles = {
    longhorn = {
        items = {
            { item = 'WEAPON_REPEATER_WINCHESTER', amount = 1 },
            { item = 'WEAPON_REVOLVER_NAVY', amount = 2 },
            { item = 'stim', amount = 5 },
            { item = 'p_bag_voodoo01x', amount = 1 },
            { item = 'consumable_bundle_caviar', amount = 10 },
            { item = 'consumable_bundle_whitechampagne', amount = 10 },
            { item = 'cigar_bundle_goldmoney', amount = 10 },
        },
    },
    outlaw = {
        items = {
            { item = 'WEAPON_RIFLE_BOLTACTION', amount = 1 },
            { item = 'consumable_bundle_caviar', amount = 25 },
            { item = 'consumable_bundle_whitechampagne', amount = 25 },
        },
        gold = 25,
        inventory = 50,
    },
    gunslinger = {
        items = {
            { item = 'WEAPON_PISTOL_M1899', amount = 2 },
            { item = 'consumable_bundle_caviar', amount = 50 },
            { item = 'consumable_bundle_whitechampagne', amount = 50 },
            { item = 'cigar_bundle_goldmoney', amount = 25 },
            { item = 'medical_gold_bandage', amount = 25 },
        },
        gold = 150,
        wagon = { model = 'wagonarmoured01x', name = 'Armored Wagon' },
    },
    high_noon = {
        items = {
            { item = 'WEAPON_REVOLVER_NAVY_CROSSOVER', amount = 2 },
            { item = 'WEAPON_MELEE_KNIFE_RUSTIC', amount = 1 },
            { item = 'melee_seraphgunblade', amount = 1 },
            { item = 'cigar_bundle_highnoon', amount = 25 },
            { item = 'consumable_high_noon_shot', amount = 50 },
            { item = 'consumable_high_noon_stew', amount = 50 },
            { item = 'high_noon_bandage', amount = 25 },
        },
        gold = 100,
        horse = { model = 'a_c_horse_arabian_redchestnut_pc', name = 'Red Arabian Horse' },
    },

    seasonal = {
        items = {
            { item = "consumable_golden_starburst", amount = 15},
            { item = "cigarette_gilded_midnight", amount = 15},
            { item = "consumable_golden_hour", amount = 15},
        },
        gold = 20,
    },
    --[[  XMAS2026
    seasonal = {
        items = {
            { item = 'WEAPON_SNIPERRIFLE_CARCANO', amount = 1, label = 'The Nutcracker', description = '"Wrapped in cheer, loaded with mischief."', serial_number = 'XMAS2026', comps = '{"STOCK_SKIN":"ez_carcano_christmas","STRAP":"COMPONENT_REPEATER_STRAP01","SIGHT_MATERIAL":"COMPONENT_LONGARM_SIGHT_MATERIAL_7","CYLINDER_MATERIAL":"COMPONENT_LONGARM_CYLINDER_MATERIAL_7","SCOPE":"COMPONENT_RIFLE_SCOPE03","CLIP":"COMPONENT_RIFLE_CARCANO_CLIP","FRAME_MATERIAL":"COMPONENT_LONGARM_FRAME_MATERIAL_7","BARREL_MATERIAL":"COMPONENT_LONGARM_BARREL_MATERIAL_7","TRIGGER_MATERIAL":"COMPONENT_LONGARM_TRIGGER_MATERIAL_10","BARREL_RIFLING":"COMPONENT_LONGARM_BARREL_RIFLING_1","SIGHT":"COMPONENT_RIFLE_CARCANO_SIGHT_WIDE"}' },
            { item = 'christmas_mistletoe_magic', amount = 15 },
            { item = 'christmas_chewing_tobacco', amount = 15 },
            { item = 'christmas_sugar_cubes', amount = 15 },
            { item = 'christmas_winter_lantern_jelly', amount = 15 },
            { item = 'empty_present', amount = 15 },
        },
    },
    seasonal2 = {
        items = {
            { item = 'WEAPON_SNIPERRIFLE_CARCANO', amount = 1, label = 'Rudolph', description = '"A Christmas Carcano that calls down a blizzard when the fight turns against you."', comps = '{"BARREL_ENGRAVING":"COMPONENT_LONGARM_BARREL_ENGRAVING_3","STOCK_SKIN":"ez_carcano_christmas","SIGHT_MATERIAL":"COMPONENT_LONGARM_SIGHT_MATERIAL_8","FRAME_ENGRAVING_MATERIAL":"COMPONENT_LONGARM_FRAME_ENGRAVING_MATERIAL_13","STRAP":"COMPONENT_REPEATER_STRAP01","FRAME_MATERIAL":"COMPONENT_LONGARM_FRAME_MATERIAL_8","BARREL_RIFLING":"COMPONENT_LONGARM_BARREL_RIFLING_1","BARREL_MATERIAL":"COMPONENT_LONGARM_BARREL_MATERIAL_8","CYLINDER_ENGRAVING":"COMPONENT_LONGARM_CYLINDER_ENGRAVING_1","SCOPE":"COMPONENT_RIFLE_SCOPE02","SIGHT":"COMPONENT_RIFLE_CARCANO_SIGHT_WIDE","CYLINDER_ENGRAVING_MATERIAL":"COMPONENT_LONGARM_CYLINDER_ENGRAVING_MATERIAL_13","CYLINDER_MATERIAL":"COMPONENT_LONGARM_CYLINDER_MATERIAL_8","FRAME_ENGRAVING":"COMPONENT_LONGARM_FRAME_ENGRAVING_3","TRIGGER_MATERIAL":"COMPONENT_LONGARM_TRIGGER_MATERIAL_7","BARREL_ENGRAVING_MATERIAL":"COMPONENT_LONGARM_BARREL_ENGRAVING_MATERIAL_13"}' },
            { item = 'WEAPON_PISTOL_SEMIAUTO', amount = 1, label = 'Dasher', description = '"A little Christmas spirit wherever it’s drawn."', serial_number = 'XMAS2026', comps = '{"CLIP":"COMPONENT_PISTOL_SEMIAUTO_CLIP", "BARREL_ENGRAVING":"COMPONENT_SHORTARM_BARREL_ENGRAVING_4","STOCK_SKIN":"ez_semipistol_christmas","SIGHT_MATERIAL":"COMPONENT_SHORTARM_SIGHT_MATERIAL_7","FRAME_ENGRAVING_MATERIAL":"COMPONENT_SHORTARM_FRAME_ENGRAVING_MATERIAL_14","FRAME_MATERIAL":"COMPONENT_SHORTARM_FRAME_MATERIAL_7","BARREL_RIFLING":"COMPONENT_SHORTARM_BARREL_RIFLING_1","BARREL_MATERIAL":"COMPONENT_SHORTARM_BARREL_MATERIAL_7","CYLINDER_ENGRAVING":"COMPONENT_SHORTARM_CYLINDER_ENGRAVING_4","BARREL":"COMPONENT_PISTOL_SEMIAUTO_BARREL_LONG","SIGHT":"COMPONENT_PISTOL_SEMIAUTO_SIGHT_WIDE","CYLINDER_ENGRAVING_MATERIAL":"COMPONENT_SHORTARM_CYLINDER_ENGRAVING_MATERIAL_14","CYLINDER_MATERIAL":"COMPONENT_SHORTARM_CYLINDER_MATERIAL_8","BARREL_ENGRAVING_MATERIAL":"COMPONENT_SHORTARM_BARREL_ENGRAVING_MATERIAL_14","TRIGGER_MATERIAL":"COMPONENT_SHORTARM_TRIGGER_MATERIAL_7","FRAME_ENGRAVING":"COMPONENT_SHORTARM_FRAME_ENGRAVING_4"}' },
            { item = 'WEAPON_PISTOL_SEMIAUTO', amount = 1, label = 'Dancer', description = '"A pistol that makes sleigh bells ring when you whisper its name."', serial_number = 'XMAS2026', comps = '{"CLIP":"COMPONENT_PISTOL_SEMIAUTO_CLIP","FRAME_MATERIAL":"COMPONENT_SHORTARM_FRAME_MATERIAL_8","BARREL_RIFLING":"COMPONENT_SHORTARM_BARREL_RIFLING_1","BARREL_ENGRAVING":"COMPONENT_SHORTARM_BARREL_ENGRAVING_4","BARREL":"COMPONENT_PISTOL_SEMIAUTO_BARREL_LONG","SIGHT":"COMPONENT_PISTOL_SEMIAUTO_SIGHT_WIDE","TRIGGER_MATERIAL":"COMPONENT_SHORTARM_TRIGGER_MATERIAL_7","SIGHT_MATERIAL":"COMPONENT_SHORTARM_SIGHT_MATERIAL_8","BARREL_ENGRAVING_MATERIAL":"COMPONENT_SHORTARM_BARREL_ENGRAVING_MATERIAL_13","CYLINDER_MATERIAL":"COMPONENT_SHORTARM_CYLINDER_MATERIAL_7","FRAME_ENGRAVING_MATERIAL":"COMPONENT_SHORTARM_FRAME_ENGRAVING_MATERIAL_13","STOCK_SKIN":"ez_semipistol_christmas","BARREL_MATERIAL":"COMPONENT_SHORTARM_BARREL_MATERIAL_8","FRAME_ENGRAVING":"COMPONENT_SHORTARM_FRAME_ENGRAVING_4"}' },
            { item = 'melee_xmascandycane', amount = 1 },
            { item = 'melee_xmascandycane', amount = 1 },
            { item = 'christmas_peppermint_cigar', amount = 20 },
            { item = 'christmas_peppermint_bliss_tini', amount = 20 },
            { item = 'christmas_merry_mints', amount = 20 },
            { item = 'christmas_peppermint_brittle', amount = 20 },
            { item = 'empty_present', amount = 20 },
        },
        gold = 50,
    },]]
    --[[ 4th of July (rename to seasonal to use it)
    seasonal = {
        items = {
            { item = 'WEAPON_SNIPERRIFLE_CARCANO', amount = 1, label = 'LIBERTY', description = '"This nation will remain the land of the free only so long as it is the home of the brave."', serial_number = '1776', comps = '{"BARREL_RIFLING":"COMPONENT_LONGARM_BARREL_RIFLING_1","CYLINDER_MATERIAL":"COMPONENT_LONGARM_CYLINDER_MATERIAL_10","BARREL_MATERIAL":"COMPONENT_LONGARM_BARREL_MATERIAL_10","GRIPSTOCK_TINT":"COMPONENT_LONGARM_GRIPSTOCK_TINT_PEARL","GRIP":"COMPONENT_RIFLE_CARCANO_GRIP_ENGRAVED","FRAME_ENGRAVING_MATERIAL":"COMPONENT_LONGARM_FRAME_ENGRAVING_MATERIAL_12","WRAP_TINT":"COMPONENT_LONGARM_WRAP_TINT_C_6","TRIGGER_MATERIAL":"COMPONENT_LONGARM_TRIGGER_MATERIAL_10","FRAME_MATERIAL":"COMPONENT_LONGARM_FRAME_MATERIAL_4","HAMMER_MATERIAL":"COMPONENT_LONGARM_HAMMER_MATERIAL_10","WRAP_MATERIAL":"COMPONENT_LONGARM_WRAP_MATERIAL_LEATHER","FRAME_ENGRAVING":"COMPONENT_LONGARM_FRAME_ENGRAVING_4","CYLINDER_ENGRAVING_MATERIAL":"COMPONENT_LONGARM_CYLINDER_ENGRAVING_MATERIAL_12","STRAP":"COMPONENT_RIFLE_CS_STRAP01","CYLINDER_ENGRAVING":"COMPONENT_LONGARM_CYLINDER_ENGRAVING_1","BARREL_ENGRAVING":"COMPONENT_LONGARM_BARREL_ENGRAVING_4","WRAP":"COMPONENT_RIFLE_CARCANO_WRAP6","SIGHT":"COMPONENT_RIFLE_CARCANO_SIGHT_WIDE","BARREL_ENGRAVING_MATERIAL":"COMPONENT_LONGARM_BARREL_ENGRAVING_MATERIAL_12","CLIP":"COMPONENT_RIFLE_CARCANO_CLIP_EMPTY"}' },
            { item = 'WEAPON_SHOTGUN_SEMIAUTO', amount = 1, label = 'DECLARATION', description = '"We hold these truths to be self-evident, that all men are created equal..."', serial_number = '1776', comps = '{"SIGHT_MATERIAL":"COMPONENT_LONGARM_SIGHT_MATERIAL_10","CYLINDER_MATERIAL":"COMPONENT_LONGARM_CYLINDER_MATERIAL_10","BARREL_MATERIAL":"COMPONENT_LONGARM_BARREL_MATERIAL_3","GRIPSTOCK_TINT":"COMPONENT_LONGARM_GRIPSTOCK_TINT_PEARL","GRIP":"COMPONENT_SHOTGUN_SEMIAUTO_GRIP","FRAME_ENGRAVING_MATERIAL":"COMPONENT_LONGARM_FRAME_ENGRAVING_MATERIAL_12","WRAP_TINT":"COMPONENT_LONGARM_WRAP_TINT_B_5","TRIGGER_MATERIAL":"COMPONENT_LONGARM_TRIGGER_MATERIAL_10","FRAME_MATERIAL":"COMPONENT_LONGARM_FRAME_MATERIAL_4","HAMMER_MATERIAL":"COMPONENT_LONGARM_HAMMER_MATERIAL_4","GRIPSTOCK_ENGRAVING":"COMPONENT_LONGARM_GRIPSTOCK_ENGRAVING_3","FRAME_ENGRAVING":"COMPONENT_SHOTGUN_FRAME_ENGRAVING_4","CYLINDER_ENGRAVING_MATERIAL":"COMPONENT_LONGARM_CYLINDER_ENGRAVING_MATERIAL_13","BARREL":"COMPONENT_SHOTGUN_SEMIAUTO_BARREL_LONG","BARREL_RIFLING":"COMPONENT_LONGARM_BARREL_RIFLING_1","SIGHT":"COMPONENT_SHOTGUN_SEMIAUTO_SIGHT_WIDE","WRAP":"COMPONENT_SHOTGUN_SEMIAUTO_WRAP2","CYLINDER_ENGRAVING":"COMPONENT_SHOTGUN_CYLINDER_ENGRAVING_3","BARREL_ENGRAVING_MATERIAL":"COMPONENT_LONGARM_BARREL_ENGRAVING_MATERIAL_14","BARREL_ENGRAVING":"COMPONENT_SHOTGUN_BARREL_ENGRAVING_3"}' },
            { item = 'seasonal_stim_liberty_boost', amount = 20 },
            { item = 'seasonal_star_spangled_spritz', amount = 20 },
            { item = 'seasonal_cigar_firecracker', amount = 20 },
            -- { item = 'firework_small', amount = 5 },
            -- { item = 'firework_big', amount = 5 },
        },
        cash = 2500,
    },
    ]]
    --[[ Halloween (rename to seasonal to use it)
    seasonal = {
        items = {
            { item = 'consumable_vampireshot_halloween', amount = 10 },
            { item = 'consumable_halloween_cakepop', amount = 10 },
            { item = 'cigar_halloween', amount = 10 },
            { item = 'stimapple_halloween', amount = 10 },
            { item = 'WEAPON_MELEE_LANTERN_HALLOWEEN', amount = 1 },
            { item = 'wearable_pumpkin1', amount = 1 },
        },
        cash = 2500,
    },
    ]]
}

-- * ---------- Connection queue ----------
Config.Queue = {
    Enabled = true,
    MaxSlots = nil,           -- nil = sv_maxclients from server.cfg
    RequireDiscord = false,   -- refuse players without Discord linked in RedM
    RequireSteam = false,     -- refuse players without Steam linked in RedM
    ShowSteamId = true,       -- steam:xxxx under the player's name on the card

    MinCardTime = 5,          -- seconds every player sees the card before joining, even with free slots (0 = off)
    CardRefresh = 2,          -- seconds between card refreshes
    QueueGrace = 90,          -- seconds a player keeps their place after leaving the queue
    JoinTimeout = 90,         -- seconds a slot stays reserved for a player we let through
    DiscordTimeout = 5000,    -- ms to wait for ez_discord's role lookup before carrying on without it

    -- Players who dropped from the server (crash, timeout, quit) get this for `window` seconds
    Reconnect = {
        enabled = true,
        window = 180,
        priority = 95,
        label = "Reconnecting",
        color = "good",
        ignoreReasons = { "kick", "ban" },
    },

    -- Tier priority comes from Config.Tiers and tier_subs only (a tier role without a sub gives nothing).
    -- These are the other Discord roles that get priority (needs ez_discord). Higher joins first.
    Roles = {
        ["1244743128020287569"] = { label = "Owner",          priority = 100, color = "attention" },
        ["1461407598225002496"] = { label = "Untitles Slave", priority = 67,  color = "light" },
        ["1461004617734426644"] = { label = "DDAs Assistant", priority = 67,  color = "light" },
        ["1245076280534106152"] = { label = "Staff",          priority = 65,  color = "attention" },
        ["1494866249581203628"] = { label = "Creator",        priority = 58,  color = "light" },
        ["1246288402056220772"] = { label = "USMO",           priority = 55,  color = "light" },
        ["1246873513382514718"] = { label = "Medical",        priority = 55,  color = "light" },
        ["1245078807799533628"] = { label = "Basic",          priority = 50,  color = "default" },
        ["1462083695447117955"] = { label = "Basic",          priority = 50,  color = "default" },
    },

    -- Optional ace based priority, e.g. ["group.admin"] = { label = "Staff", priority = 65, color = "attention" }
    Aces = {},

    Card = {
        Title = "Bright Falls Roleplay",
        Subtitle = "Connection Queue",
        Logo = nil,           -- optional square image URL shown left of the title

        Splash = true,        -- nobody waiting: show "no queue" instead of "position 1 of 1"
        NoQueue = "There's no queue at the moment",
        Connecting = "Connecting you now...",
        NoPriority = "No priority — get a tier on our website to skip ahead.",
        AheadOf = "You're ahead of %d player(s) in line.",

        Adverts = {
            "Get priority queue on our website.",
            "Join our Discord for news and support.",
        },
        AdvertInterval = 10,

        Buttons = {
            { text = "Bright Falls Discord", url = "https://discord.com/invite/brightfalls" },
            { text = "Bright Falls Website", url = "https://www.dawmecorp.com/" },
            { text = "Bright Falls Rules",   url = "https://docs.google.com/document/d/1Toco8xTLJbaMszoDZRaP3YBpWUXoiLB6xcZteBmvAeg/edit?usp=sharing" },
        },
    },

    Messages = {
        checking = "Checking your priority...",
        needDiscord = "This server requires Discord. Link Discord in your RedM settings and try again.",
        needSteam = "This server requires Steam. Open Steam, then restart RedM and try again.",
    },
}
