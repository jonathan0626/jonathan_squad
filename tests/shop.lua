-- Offline tests. The SQL suite also runs these operations against InnoDB.
local checks = 0
local function eq(value, expected, label)
    checks = checks + 1
    assert(value == expected, ('%s: got %s, expected %s'):format(label, tostring(value), tostring(expected)))
end

local function fixture()
    local f = setmetatable({
        stock = { count = 0 }, balance = 100, receipts = 0, carried = true, counters = {},
        json = {
            encode = function(ids) return '[' .. table.concat(ids, ',') .. ']' end,
            decode = function(text)
                assert(text:sub(1, 1) == '[')
                local ids = {}
                for id in text:gmatch('%d+') do ids[#ids + 1] = tonumber(id) end
                return ids
            end,
        },
    }, { __index = _G })
    f.player = {
        identifier = 'one', source = 1,
        getInventoryItem = function() return f.stock end,
        canCarryItem = function() return f.carried end,
        addInventoryItem = function() f.stock.count = f.stock.count + 1 end,
    }
    f.ESX = { GetPlayerFromId = function() return f.player end }
    f.member = { id = 9, squad_id = 1, level = 1, personal_activity = 100 }
    f.day = '2025-01-01'
    local function single(sql)
        if sql:find('FROM jonathan_squad_shop') then return f.row end
        assert(sql:find('FROM squad_orders'))
        if f.state == 'reserved' or f.state == 'review' then return { id = f.receipts } end
    end
    local function query(sql)
        assert(sql:find('FROM squad_shop'))
        local rows = {}
        for id, n in pairs(f.counters) do rows[#rows + 1] = {item_id = id, count = n} end
        return rows
    end
    local function insert(sql, args)
        assert(sql:find('INSERT INTO squad_orders'))
        f.receipts = f.receipts + 1
        f.id, f.price, f.state = args[4], args[6], 'prepared'
        return f.receipts
    end
    local function update(sql, args)
        if sql:find('INSERT INTO jonathan_squad_shop') then
            f.row = {item_list = args[3], refresh_count = 0}
        elseif sql:find('UPDATE jonathan_squad_shop') then
            f.row.item_list = args[1]
        elseif sql:find('c.refresh_count = c.refresh_count') then
            if args[8] > f.balance or f.row.refresh_count ~= args[9] then return 0 end
            f.balance = f.balance - args[2]
            f.row.item_list, f.row.refresh_count = args[3], f.row.refresh_count + 1
        elseif sql:find('INSERT INTO squad_shop') then
            f.counters[args[2]] = f.counters[args[2]] or 0
        elseif sql:find("SET m.personal_activity = m.personal_activity %- o.price") then
            assert(sql:find('AND q.count = ?', 1, true))
            if f.balance < f.price or f.counters[f.id] >= args[5] or args[7] ~= f.row.item_list
                or f.counters[f.id] ~= args[8] then return 0 end
            f.state = 'reserved'
            f.balance, f.counters[f.id] = f.balance - f.price, f.counters[f.id] + 1
        elseif sql:find("o.status = 'refunded'") then
            assert(f.state == 'reserved')
            f.balance, f.counters[f.id], f.state = f.balance + f.price, f.counters[f.id] - 1, 'refunded'
        elseif sql:find('UPDATE squad_orders SET status') then
            assert(f.state == 'reserved')
            f.state = args[1]
        elseif sql:find('DELETE FROM squad_orders') then
            assert(f.state == 'prepared')
            f.state = nil
        else
            error(sql)
        end
        return 1
    end
    f.MySQL = { single = {await = single}, query = {await = query}, insert = {await = insert}, update = {await = update} }
    assert(loadfile('config.lua', 't', f))()
    assert(loadfile('server/shop.lua', 't', f))()
    f.view = function() return f.SquadShop.view(f.player, f.member, f.day) end
    f.buy = function(id, quote)
        if not quote then
            for _, item in ipairs(f.view().items) do
                if item.id == id then quote = item.quote end
            end
        end
        return f.SquadShop.buy(f.player, f.member, f.day, id, quote)
    end
    f.refresh = function(quote) return f.SquadShop.refresh(f.player, f.member, f.day, quote or f.view().quote) end
    return f
end

do
    local f = fixture()
    local shop = f.view()
    eq(#shop.items, 1, 'level restricts offers')
    eq(shop.items[1].id, 100, 'first offer')
    eq(shop.items[1].itemName, nil, 'no inventory key exposed')
    eq(shop.cost, false, 'no pointless refresh')
    eq(f.refresh(), false, 'cannot pay for duplicate shop')
    eq(f.buy(101), false, 'unlisted item')
    eq(f.buy('100'), false, 'string id')
    eq(f.buy(100.5), false, 'fractional id')
    eq(f.receipts, 0, 'malformed commands do not reach inventory')
    f.member.level = 2
    eq(#f.view().items, 2, 'upgrade unlocks item')
    f.row.item_list = 'broken'
    eq(#f.view().items, 2, 'invalid stored pool repaired')
    f.row.item_list = '[100,100,999]'
    eq(f.view().items[2].id, 101, 'duplicate and obsolete item removed')
end

do
    local f = fixture()
    f.carried = false
    eq(f.buy(100), false, 'capacity checked before debit')
    eq(f.balance, 100, 'no debit on full inventory')
    f.carried = true
    f.Config.ShopItems[100].dailyLimit = 1
    eq(f.buy(100), true, 'first purchase')
    eq(f.stock.count, 1, 'one grant')
    eq(f.balance, 80, 'server price')
    eq(f.state, 'delivered', 'durable status')
    eq(f.buy(100), false, 'daily cap')
    eq(f.balance, 80, 'no extra charge')
    eq(f.view().items[1].bought, 1, 'quota shown')
end

do
    local f = fixture()
    f.player.addInventoryItem = function() end
    eq(f.buy(100), false, 'no grant')
    eq(f.balance, 100, 'points refunded')
    eq(f.counters[100], 0, 'limit refunded')
    eq(f.state, 'refunded', 'refund recorded')
    f.player.addInventoryItem = function() error('adapter') end
    eq(f.buy(100), false, 'unknown delivery')
    eq(f.state, 'review', 'uncertain order held')
    eq(f.buy(100), false, 'no automatic replay')
    eq(f.balance, 80, 'uncertain debit held once')
end

do
    local f = fixture()
    f.member.level = 2
    f.Config.ShopLevels[2].dailyShowCount = 1
    local shop = f.view()
    eq(shop.cost, 10, 'initial refresh cost')
    local id = shop.items[1].id
    eq(f.refresh(), true, 'refresh accepted')
    eq(f.view().items[1].id ~= id, true, 'new offer')
    eq(f.buy(id), false, 'stale offer')
    eq(f.balance, 90, 'refresh price')
    eq(f.view().cost, 20, 'cost advances')
    eq(f.refresh(), true, 'second refresh')
    eq(f.refresh(), true, 'last refresh')
    eq(f.refresh(), false, 'daily refresh cap')
    eq(f.balance, 40, 'only accepted refreshes charged')
end

do
    local f = fixture()
    local quote = f.view().items[1].quote
    eq(f.buy(100, quote), true, 'original purchase')
    eq(f.buy(100, quote), false, 'repeat after lost reply')
    eq(f.balance, 80, 'one debit')
    eq(f.stock.count, 1, 'one delivery')
    eq(f.counters[100], 1, 'one quota slot')
    eq(f.buy(100), true, 'intentional repeat with updated quota')
    eq(f.balance, 60, 'second confirmed debit')
    eq(f.stock.count, 2, 'second confirmed delivery')
end

do
    local f = fixture()
    local quote = f.view().items[1].quote
    eq(f.SquadShop.buy(f.player, f.member, f.day, 100), false, 'missing quote')
    for _, count in ipairs({ -1, 0.5, '0', false, 0/0, 5 }) do
        eq(f.buy(100, {offer = quote.offer, bought = count}), false, 'invalid quoted count')
    end
    f.Config.ShopItems[100].price = 30
    eq(f.buy(100, quote), false, 'price changed')
    f.Config.ShopItems[100].price = 20
    f.member.id = 10
    eq(f.buy(100, quote), false, 'different membership')
    f.member.id, f.day = 9, '2025-01-02'
    eq(f.buy(100, quote), false, 'previous day')
    eq(f.receipts, 0, 'invalid terms rejected before reservation')
end

do
    local f = fixture()
    f.member.level = 2
    f.Config.ShopLevels[2].dailyShowCount = 1
    local before = f.view()
    eq(f.SquadShop.refresh(f.player, f.member, f.day), false, 'missing refresh quote')
    eq(f.refresh(before.quote), true, 'original refresh')
    eq(f.refresh(before.quote), false, 'lost refresh reply')
    eq(f.balance, 90, 'only the confirmed price charged')
    eq(f.view().refreshes, 1, 'one refresh')
    eq(f.refresh(), true, 'new price confirmed')
    eq(f.balance, 70, 'two confirmed refreshes')
    eq(f.buy(before.items[1].id, before.items[1].quote), false, 'old offer after cycling back')
end

print(('%d shop checks passed'):format(checks))
