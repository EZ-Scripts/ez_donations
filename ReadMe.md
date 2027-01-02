# ez_donations

Bright Falls donations: Tebex purchases redeemed in game, tier subscriptions, and the priority connection queue.

Needs `ez_bridge`, `jo_libs`, `vorp_core`, `vorp_inventory`, `oxmysql`. Optional: `ez_discord` (tier roles, queue role
priority), `ez_logs` (log player block), `kd_stable` (bundle horses and wagons).

## Files

| | |
|---|---|
| `shared/config.lua` | the only config players download: window command, `/mycharid`, website line |
| `server/config.lua` | webhooks, **tiers**, **bundles**, expiry, queue |
| `server/database.lua` | creates / updates the tables (only adds, never drops) and expires unclaimed purchases |
| `server/accounts.lua` | Tebex (Cfx.re) account <-> Discord links |
| `server/actions.lua` | what each Tebex package type does, and how it reads in the window |
| `server/redeem.lua` | `tebexredeem`, the Purchases window (collect / code) |
| `server/subscriptions.lua` | `subredeem`, sub expiry, tier exports |
| `server/letters.lua` | subscription letters: payment near, payment missing, tier ended (`Config.Letters`) |
| `server/queue.lua` | connection queue |

Webhooks go in `webhooks.cfg`: `ez_donations_webhook` and (optional) `ez_donations_queue_webhook`.

## How purchases reach a player

Tebex only gives us the buyer's Cfx.re account ID (`{id}`). Everything is stored under it:

1. `tebexredeem` / `subredeem` store the purchase or monthly reward as **waiting** for that account.
2. The player opens **Purchases** (bank teller, or `Config.Command`) and presses **Collect**: it goes onto the
   character they're playing. Unclaimed items expire after `Config.UnclaimedExpiryDays` (90).
3. Players logged in to Cfx.re in RedM see their purchases automatically. Others (or gifts) type the transaction
   code from the receipt. Subscription rewards are the exception: they can't be collected by code.

**Subscriptions** belong to the buyer and can't be gifted. The Tebex account is linked to a player's Discord ID only
when they join logged in to that Cfx.re account (a later login to the same account moves the link). A sub's code
does nothing in the code box, and its monthly rewards (`owner_only`) only show in the buyer's own list.

After that the tier works everywhere through Discord (queue, vorp_inventory, ez_animation, kd_stable, the role).
Tier roles are given on link and checked again each time they join. Older Discord-only sub rows keep working until
they expire.

## Subscription letters

Sent through `ez_mail` to the character the subscriber played last, or as a notification without a PO box: a few days
before the next payment, when it didn't come, and when the tier ended (with what they lost, `Config.Letters.Perks`).
One per payment, kept in `ez_donations_letters`. Never store anything in `tier_subs` for this: `last_updated` changes by
itself on every update and counts as the payment date. An upgrade or instant re-buy sends no "ended" letter.
Only players linked to a Discord ID can be reached. Tebex doesn't tell us about a cancellation, only about the end.

## Tebex commands (server console)

```
tebexredeem {"code":"{transaction}","type":"gold","value":"50","id":"{id}"}
subredeem   {"code":"{transaction}","tier":"diamond","id":"{id}"}
subexpire   {"code":"{transaction}","tier":"diamond","id":"{id}"}
```

- Put `subredeem` on the subscription package as the **initial and renewal** command: each run renews the sub and
  adds that month's reward.
- Put `subexpire` on it as the **expiry** command: the sub and role end when Tebex ends it. A sub paid for in the last
  `Config.SubExpireMinAge` days with a different code is kept (cancel + instant re-buy keeps the new one).
- Safety net: subs not renewed for `Config.SubExpiryDays` are removed (hourly) and the role taken away.
- `"autoredeem":"true"` runs packages that need nobody in game (`vpnaccess`) straight away; anything else waits.
- Types: `gold`, `cash`, `bundle` (value = a `Config.Bundles` name), `reborn`, `addphonograph`, `inventoryincrease`,
  `charslot`, `addchar`, `pedscale`, `namechange`, `vpnaccess`, `test`.
- Collecting deletes the row first, so nothing can be collected twice. If giving fails (full pockets...) it goes
  back unchanged.

## Adding things

- **Bundle**: add it to `Config.Bundles`, then a Tebex package with type `bundle` and the bundle's name as value.
  A `horse` needs a model from kd_stable's `Config.horses` and our `kd_stable:server:AddNewHorse` event in its
  `server/server.lua`. It is given first: if it can't be added, nothing is given and the purchase stays waiting.
- **Tier**: add it to `Config.Tiers` (label, rank, Discord role, monthly, queue priority).
- **Free tier for staff**: `Config.GroupTiers` (`superadmin = "sapphire"`). Goes by the vorp user or character group
  and needs Discord linked. Gives perks, queue priority and Discord roles, not the monthly gold / cash. Not stored in
  `tier_subs`, so it follows the group.
- **Package type**: `Actions.<type> = function(ctx) ... return ok, message end` and a `Describe.<type>` line in
  `server/actions.lua`. `ctx = { src, identity = { user, character, charId, name }, value, fivemid, code }`.

## Exports

```lua
exports.ez_donations:GetSubscriptionByDiscordId(discordId) -- { tier = "diamond", rank = 4 } / { tier = "none", rank = 0 }
exports.ez_donations:GetSubscriptionByCharId(charId)
exports.ez_donations:GetSubscriptionBySource(src)
exports.ez_donations:GetSubscriptionByFivemId(fivemId)
exports.ez_donations:GetTiers()                            -- { [name] = { label, rank, discordRole } }
exports.ez_donations:GetQueueSize()
exports.ez_donations:GetQueue()
```

## Queue

Priority = the best of: tier (database, or the tier's Discord role), `Config.Queue.Roles`, `Config.Queue.Aces`, and a
reconnect bonus for players who just dropped. Higher joins first; ties keep join order. Discord being down never
blocks anyone (role lookup gives up after `DiscordTimeout`). Every player sees the card for at least `MinCardTime`.
`queuelist` (console / ace `command.queuelist`) prints the queue. Only run one queue: remove `outsider_queue`.
