-- The request handler serializes each character's actions. Every debit also
-- rechecks membership, balance, level and the exact stored offer inside SQL.
SquadShop = {}

local function positive(n)
    return type(n) == 'number' and math.tointeger(n) and n > 0 and n <= 2147483647
end

local function poolFor(level)
    local definition = Config.ShopLevels[level]
    local pool, byId = {}, {}
    if not definition or not positive(definition.dailyShowCount) then return pool, byId, 0 end
    for _, id in ipairs(definition.items) do
        local item = Config.ShopItems[id]
        if positive(id) and not byId[id] and item and positive(item.price)
            and positive(item.dailyLimit) and positive(item.requireLevel or 1)
            and (item.requireLevel or 1) <= level and type(item.itemName) == 'string'
            and #item.itemName <= 100 and item.itemName:match('%S') then
            pool[#pool + 1], byId[id] = id, item
        end
    end
    return pool, byId, math.min(#pool, definition.dailyShowCount)
end

local function sample(pool, size, excluded)
    local choices = {}
    for _, id in ipairs(pool) do
        if not excluded[id] then choices[#choices + 1] = id end
    end
    for i = 1, size do
        local pick = math.random(i, #choices)
        choices[i], choices[pick] = choices[pick], choices[i]
    end
    for i = #choices, size + 1, -1 do choices[i] = nil end
    return choices
end

local function encode(ids)
    return #ids == 0 and '[]' or json.encode(ids)
end

local function daily(player, member, day)
    local pool, byId, size = poolFor(member.level)
    local args = { player.identifier, day }
    local sql = [[SELECT item_list, refresh_count FROM jonathan_squad_shop
                   WHERE identifier = ? AND date = ?]]
    local row = MySQL.single.await(sql, args)
    if not row then
        MySQL.update.await([[
            INSERT INTO jonathan_squad_shop (identifier, date, item_list)
            VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE id = id
        ]], { player.identifier, day, encode(sample(pool, size, {})) })
        row = assert(MySQL.single.await(sql, args))
    end

    -- Keep eligible offers on config/level changes and fill new slots for free.
    local ok, saved = pcall(json.decode, row.item_list)
    local offers, offered = {}, {}
    if ok and type(saved) == 'table' then
        for _, id in ipairs(saved) do
            if byId[id] and not offered[id] and #offers < size then
                offers[#offers + 1], offered[id] = id, true
            end
        end
    end
    if #offers < size then
        for _, id in ipairs(sample(pool, size - #offers, offered)) do
            offers[#offers + 1], offered[id] = id, true
        end
    end
    local packed = encode(offers)
    if packed ~= row.item_list then
        local changed = MySQL.update.await([[
            UPDATE jonathan_squad_shop SET item_list = ?
            WHERE identifier = ? AND date = ? AND item_list = ? AND refresh_count = ?
        ]], { packed, player.identifier, day, row.item_list, row.refresh_count })
        assert(changed == 1, 'Shop changed during setup')
    end

    local maximum = math.min(Config.MaxShopRefreshTimes, #Config.ShopRefreshCosts)
    local cost = Config.ShopRefreshCosts[row.refresh_count + 1]
    if size == 0 or size == #pool or row.refresh_count >= maximum or not positive(cost) then
        cost = false
    end
    return {
        pool = pool, packed = packed, offers = offers, offered = offered, items = byId,
        cost = cost, refreshes = row.refresh_count, maxRefreshes = maximum,
    }
end

-- Optimistic concurrency check. Match the screen the player
-- confirmed, but always debit the server price. No character or inventory keys
-- leave the server. A refresh has item ID zero and its own price.
local function offer(member, day, shop, id, price, limit)
    return ('%s:%d:%d:%d:%d:%d:%d'):format(day, member.id, member.level, shop.refreshes,
        id, price, limit)
end

local stale = '商店或額度已變更，這次未扣點。請核對最新資料後再確認。'

function SquadShop.view(player, member, day)
    local shop = daily(player, member, day)
    local counts, items = {}, {}
    local rows = MySQL.query.await('SELECT item_id, count FROM squad_shop WHERE identifier = ? AND date = ?',
        { player.identifier, day })
    for _, row in ipairs(rows) do counts[row.item_id] = row.count end
    for _, id in ipairs(shop.offers) do
        local item = shop.items[id]
        items[#items + 1] = {
            id = id, name = item.name, desc = item.desc, price = item.price,
            limit = item.dailyLimit, bought = counts[id] or 0, icon = item.icon or 'box',
            quote = {
                offer = offer(member, day, shop, id, item.price, item.dailyLimit),
                bought = counts[id] or 0,
            },
        }
    end
    return {
        items = items, cost = shop.cost, refreshes = shop.refreshes, maxRefreshes = shop.maxRefreshes,
        quote = shop.cost and offer(member, day, shop, 0, shop.cost, 0),
    }
end

function SquadShop.refresh(player, member, day, quote)
    local shop = daily(player, member, day)
    if not shop.cost then return false, '沒有其他商品可刷新，或已達今日上限。' end
    if quote ~= offer(member, day, shop, 0, shop.cost, 0) then return false, stale end
    if member.personal_activity < shop.cost then return false, '個人活躍度不足。' end

    -- A paid refresh always includes an offer outside the previous selection.
    local fresh = sample(shop.pool, 1, shop.offered)[1]
    local nextIds = sample(shop.pool, #shop.offers - 1, { [fresh] = true })
    table.insert(nextIds, math.random(#nextIds + 1), fresh)
    local changed = MySQL.update.await([[
        UPDATE squad_members m JOIN squads s ON s.id = m.squad_id
        JOIN jonathan_squad_shop c ON c.identifier = m.identifier AND c.date = ?
        SET m.personal_activity = m.personal_activity - ?, c.item_list = ?, c.refresh_count = c.refresh_count + 1
        WHERE m.id = ? AND m.identifier = ? AND m.squad_id = ? AND s.level = ?
          AND m.personal_activity >= ? AND c.refresh_count = ? AND c.item_list = ?
    ]], { day, shop.cost, encode(nextIds), member.id, player.identifier, member.squad_id, member.level,
          shop.cost, shop.refreshes, shop.packed })
    if changed == 0 then return false, '商店已變更，請重試。' end
    return true, '商店已刷新。'
end

local function reserve(player, member, day, shop, id, bought)
    local item = shop.items[id]
    local key = player.identifier
    MySQL.update.await([[
        INSERT INTO squad_shop (identifier, item_id, date, count)
        VALUES (?, ?, ?, 0) ON DUPLICATE KEY UPDATE id = id
    ]], { key, id, day })
    local receipt = MySQL.insert.await([[
        INSERT INTO squad_orders (member_id, identifier, day, item_id, item_name, price)
        VALUES (?, ?, ?, ?, ?, ?)
    ]], { member.id, key, day, id, item.itemName, item.price })
    assert(receipt and receipt > 0, 'Missing order receipt')
    -- All three changes commit together in one InnoDB statement. Prepared
    -- orders without a debit are safe even if the process stops here. The
    -- expected count prevents a repeat debit if the first reply was lost.
    local changed = MySQL.update.await([[
        UPDATE squad_members m JOIN squads s ON s.id = m.squad_id
        JOIN squad_orders o ON o.member_id = m.id AND o.identifier = m.identifier
        JOIN squad_shop q ON q.identifier = o.identifier AND q.date = o.day AND q.item_id = o.item_id
        JOIN jonathan_squad_shop c ON c.identifier = o.identifier AND c.date = o.day
        SET m.personal_activity = m.personal_activity - o.price, q.count = q.count + 1, o.status = 'reserved'
        WHERE o.id = ? AND o.status = 'prepared' AND m.identifier = ? AND m.squad_id = ?
          AND s.level = ? AND m.personal_activity >= o.price AND q.count < ?
          AND c.refresh_count = ? AND c.item_list = ? AND q.count = ?
    ]], { receipt, key, member.squad_id, member.level, item.dailyLimit, shop.refreshes, shop.packed, bought })
    if changed and changed > 0 then return receipt end
    MySQL.update.await("DELETE FROM squad_orders WHERE id = ? AND status = 'prepared'", { receipt })
end

local function refund(receipt)
    return MySQL.update.await([[
        UPDATE squad_orders o JOIN squad_members m ON m.id = o.member_id AND m.identifier = o.identifier
        JOIN squad_shop q ON q.identifier = o.identifier AND q.date = o.day AND q.item_id = o.item_id
        SET m.personal_activity = m.personal_activity + o.price, q.count = q.count - 1, o.status = 'refunded'
        WHERE o.id = ? AND o.status = 'reserved' AND q.count > 0
    ]], { receipt }) > 0
end

local function deliver(player, key)
    if ESX.GetPlayerFromId(player.source) ~= player then return 'failed' end
    local before = player.getInventoryItem(key)
    local count = before and before.count
    if type(count) ~= 'number' or not player.canCarryItem(key, 1) then return 'failed' end
    player.addInventoryItem(key, 1)
    local after = player.getInventoryItem(key)
    if after and after.count == count + 1 then return 'delivered' end
    if after and after.count == count then return 'failed' end
    return 'review'
end

function SquadShop.buy(player, member, day, id, quote)
    if not positive(id) then return false, '商品無效。' end
    local shop = daily(player, member, day)
    local item = shop.items[id]
    if not item or not shop.offered[id] then return false, '這項商品不在今日商店。' end
    if type(quote) ~= 'table' or quote.offer ~= offer(member, day, shop, id, item.price, item.dailyLimit)
        or type(quote.bought) ~= 'number' or not math.tointeger(quote.bought)
        or quote.bought < 0 or quote.bought >= item.dailyLimit then return false, stale end
    if member.personal_activity < item.price then return false, '個人活躍度不足。' end
    if not player.getInventoryItem(item.itemName) or not player.canCarryItem(item.itemName, 1) then
        return false, '無法放入背包，請檢查剩餘空間。'
    end
    local open = MySQL.single.await([[
        SELECT id FROM squad_orders WHERE identifier = ? AND status IN ('reserved', 'review') LIMIT 1
    ]], { player.identifier })
    if open then return false, '尚有待查核的訂單，請聯絡管理員。' end

    local receipt = reserve(player, member, day, shop, id, quote.bought)
    if not receipt then return false, stale end
    -- ESX inventory is outside MySQL. Only refund a confirmed non-delivery.
    -- An exception after a possible grant needs reconciliation, never replay.
    local ok, outcome = pcall(deliver, player, item.itemName)
    if ok and outcome == 'failed' and refund(receipt) then
        return false, '未能發放道具，已退還點數及購買額度。'
    end
    local delivered = ok and outcome == 'delivered'
    local state = delivered and 'delivered' or 'review'
    local marked = MySQL.update.await("UPDATE squad_orders SET status = ? WHERE id = ? AND status = 'reserved'",
        { state, receipt })
    if delivered and marked == 1 then return true, '已收到' .. item.name .. '。' end
    return false, ('訂單 #%s 待查核，請聯絡管理員。'):format(receipt)
end
