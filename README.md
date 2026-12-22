<picture>
  <source media="(max-width: 640px)" srcset="./docs/images/cover-mobile.webp">
  <img src="./docs/images/cover.webp" width="100%" alt="Squad HQ for FiveM">
</picture>

<p align="center">
  <a href="#install">Install</a> &nbsp; · &nbsp;
  <a href="#upgrade-from-v1">Upgrade from v1</a> &nbsp; · &nbsp;
  <a href="#administration">Administration</a> &nbsp; · &nbsp;
  <a href="#verify">Verify</a>
</p>

Open `/squad` to see who's online, read the latest announcement and check in. Every check-in earns personal points and builds squad activity. Three members checking in on the same day unlock a shared bonus.

<picture>
  <source media="(max-width: 640px)" srcset="./docs/images/overview-mobile.webp">
  <img src="./docs/images/overview.webp" width="100%" alt="Traditional Chinese dashboard showing a level 3 squad, its five members, today's check-ins and an announcement">
</picture>

| In the dashboard | What you can do |
| --- | --- |
| **小隊總覽** · Overview | Track activity and the daily goal. Leaders can invite, promote, dismiss, edit notices and select a local emblem. |
| **兌換商店** · Rewards | Spend points on your daily selection. Confirm the price and check the remaining purchase quota. |
| **排行榜** · Rankings | Compare the ten most active squads by activity, level and roster size. |
| **邀請** · Invitations | Join a squad or decline its invitation. Accepting one closes your other pending invitations. |

## Install

Requires FiveM, ESX Legacy, oxmysql and an InnoDB database. The SQL test suite targets MySQL 8.0 and MariaDB 10.11.

1. [Download the resource](https://github.com/jonathan0626/jonathan_squad/archive/refs/heads/main.zip) and extract it as `resources/[local]/jonathan_squad`. Keep `fxmanifest.lua` at the root of that folder.
2. For a **new database**, import [squad.sql](./squad.sql) into the same database used by oxmysql. Existing installations need the [upgrade steps](#upgrade-from-v1).
3. Check the item keys and admin group in [config.lua](./config.lua). The sample inventory uses `bag_upgrade` and `bmw_item` with ESX's `getInventoryItem`, `canCarryItem` and `addInventoryItem` methods.
4. Add the resource after its dependencies in `server.cfg`.

```cfg
ensure oxmysql
ensure es_extended
ensure jonathan_squad
```

As an in-game admin, create a squad for an online player with `/createSquad 12 Falcons`, replacing `12` with their server ID. The new leader can open `/squad` and select **邀請**.

## Upgrade from v1

**Stop the resource and back up your database first.** Test on a copy before updating a live server. The startup guard checks for the new columns and indexes and blocks writes if the schema is incomplete.

1. Import [squad.sql](./squad.sql) to add missing tables.
2. Run [migrations/from-v1.sql](./migrations/from-v1.sql) in the same database using a client that stops on errors. Leave `--force` off. The migration reports duplicate leaders, memberships, purchase counters or daily selections before altering the existing tables. Resolve conflicts in your copy before retrying.
3. Compare member balances and daily limits with the backup. Replace the resource files together and restart `jonathan_squad`.

Legacy check-in flags carry no date. The migration treats checked members as signed in on the migration day and marks completed bonuses to prevent duplicate rewards. Set `@squad_day` and `@squad_goal` in the migration session if your game day differs from the database date or your existing goal differs from three. DDL changes can commit individually. Restore your backup to roll back a partial migration.

External logo URLs are no longer loaded. Old squads display the falcon until the leader selects a local emblem.

## Administration

| Command | Effect |
| --- | --- |
| `/createSquad <playerId> <name>` | Create a squad with an online leader. Use a single word here, then edit the full name in the dashboard. |
| `/addactivity <playerId> <amount>` | Award personal points to an online member. |
| `/addgroupactivity <squadId> <amount>` | Award squad activity. |
| `/deletesquad <squadId>` | Permanently remove the squad, its invitations and memberships, including member points. |

Only the configured ESX admin group can run these commands. A character can belong to one squad. Team management is reserved for the leader.

### Progression and rewards

- By default, checking in gives **10 personal points** and **10 squad activity**. The third check-in adds **50 squad activity** once per day. The server-local day boundary is set by `ShopRefreshHour`.
- Leaders can upgrade at **300**, **600** and **1,000** cumulative activity. Upgrading preserves activity.
- Each player's selection is stored for that day. A paid refresh is available only when the pool has another eligible item. The default pool fits on one page, so refresh is disabled until you expand the pool or reduce `dailyShowCount`.

### Order recovery

If a purchase or paid refresh times out, select **核對商店資料** to reload the current balance, offers and daily limits for free. Check your inventory before confirming another purchase. A delayed response never triggers a second order.

Each confirmation refers to a specific game day, membership, squad level, shop revision and price. The server checks those terms and compares the displayed purchase count with the counter in the same SQL update that takes payment. Reusing an old confirmation cannot charge a second time after a successful order. To buy another unit, confirm the updated offer.

When upgrading an existing v2 installation, deploy the server, client and NUI files together. Old menus lack the confirmation details and must be reopened. The v2 database schema stays the same.

The server reserves points and daily quota together. A confirmed delivery failure returns both. Inventory updates happen outside SQL, so an interrupted delivery can require manual review. Unresolved orders block additional purchases for that character.

```sql
SELECT id, member_id, item_name, price, status, updated_at
FROM squad_orders
WHERE status IN ('reserved', 'review')
ORDER BY updated_at
```

Compare the receipt with inventory history before reconciling the balance and quota. Avoid replaying a grant with an unknown outcome. Order history and daily records persist across restarts.

## Verify

Run from the resource root with Lua 5.4 and Node.js 20 or later.

```sh
lua5.4 tests/run.lua
node --test tests/nui.test.cjs
```

[GitHub Actions](https://github.com/jonathan0626/jonathan_squad/actions) also exercises the Lua queries against disposable SQL services, including fresh installs, failed deliveries and v1 migration. The database fixtures are for isolated CI environments only.

For an in-game check, invite a second character, sign in, redeem one item and verify both the inventory and remaining quota. Close the panel with Esc and confirm that input returns to the game.

<p align="center">
  <a href="https://github.com/jonathan0626#fivem-scripts"><picture><source media="(max-width: 720px)" srcset="./docs/images/j-tech/all-mobile.svg"><img width="100%" src="./docs/images/j-tech/all.svg" alt="J-Tech Scripts — All 12 FiveM scripts"></picture></a><br>
  <a href="https://github.com/jonathan0626/jonathan_tp"><picture><source media="(max-width: 720px)" srcset="./docs/images/j-tech/tp-mobile.svg"><img width="33.33%" src="./docs/images/j-tech/tp.svg" alt="Transit Gates — Routes and access"></picture></a><a href="https://github.com/jonathan0626/jonathan_items"><picture><source media="(max-width: 720px)" srcset="./docs/images/j-tech/items-mobile.svg"><img width="33.33%" src="./docs/images/j-tech/items.svg" alt="Item Packs — Preview and redeem"></picture></a><a href="https://github.com/jonathan0626/jonathan_totem"><picture><source media="(max-width: 720px)" srcset="./docs/images/j-tech/totem-mobile.svg"><img width="33.33%" src="./docs/images/j-tech/totem.svg" alt="Revival Totem — Automatic revival"></picture></a>
</p>
