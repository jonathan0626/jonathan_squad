-- Run only via tests/database.sh in an empty CI database.
-- This adapter exercises the actual Lua query strings against the SQL engine.
local function bind(sql, args)
    args = args or {}
    local i = 0
    local result = sql:gsub('%?', function()
        i = i + 1
        local value = args[i]
        if type(value) == 'number' then return tostring(value) end
        assert(type(value) == 'string', 'Expected a string or number')
        if #value == 0 then return "''" end
        return "_utf8mb4 X'" .. value:gsub('.', function(c) return ('%02x'):format(c:byte()) end) .. "'"
    end)
    assert(#args == i, 'Wrong parameter count')
    return result
end

local function execute(sql)
    local command = "mysql -h127.0.0.1 -P3306 -uroot --default-character-set=utf8mb4 --batch squad_ci"
    local stream = assert(io.popen(command .. " <<'END_SQL'\n" .. sql .. ";\nEND_SQL\n"))
    local data = stream:read('a')
    local ok = stream:close()
    assert(ok, sql)
    local fields, rows = nil, {}
    for line in data:gmatch('[^\n]+') do
        local cells = {}
        for cell in (line .. '\t'):gmatch('([^\t]*)\t') do cells[#cells + 1] = cell end
        if not fields then
            fields = cells
        else
            local row = {}
            for i, value in ipairs(cells) do
                if value ~= 'NULL' then
                    row[fields[i]] = tonumber(value) or value:gsub('\\n','\n')
                end
            end
            rows[#rows + 1] = row
        end
    end
    return rows
end

local function scalar(sql, args)
    local row = execute(bind(sql, args))[1]
    if row then return select(2, next(row)) end
end

MySQL = {
    query = { await = function(sql, args) return execute(bind(sql, args)) end },
    single = { await = function(sql, args) return execute(bind(sql, args))[1] end },
    update = { await = function(sql, args) return scalar(sql .. '; SELECT ROW_COUNT()', args) end },
    insert = { await = function(sql, args) return scalar(sql .. '; SELECT LAST_INSERT_ID()', args) end },
    scalar = { await = scalar },
    transaction = { await = function(statements)
        local queries = {'START TRANSACTION'}
        for _, s in ipairs(statements) do queries[#queries + 1] = bind(s.query, s.values) end
        queries[#queries + 1] = 'COMMIT'
        local ok = pcall(execute, table.concat(queries, ';\n'))
        return ok
    end },
}

-- The resource stores arrays of positive item IDs.
json = {
    encode = function(ids) return '[' .. table.concat(ids, ',') .. ']' end,
    decode = function(text)
        local ids = {}
        for id in text:gmatch('%d+') do ids[#ids + 1] = tonumber(id) end
        return ids
    end,
}
dofile('config.lua')
MySQL.ready = function(fn) fn() end
dofile('server/schema.lua')
assert(SquadDatabase.ready, 'Database guard rejected a fresh installation')
dofile('server/shop.lua')

execute("INSERT INTO squads (squad_name, leader_identifier, level) VALUES ('First', 'one', 2)")
execute([[INSERT INTO squad_members (squad_id, identifier, name, grade, personal_activity)
          VALUES (1, 'one', 'A', 'leader', 200)]])
local day = '2025-01-01'
local member = {id = 1, squad_id = 1, level = 2, personal_activity = 200}
local stock = {count = 0}
local player = {
    identifier = 'one', source = 1,
    canCarryItem = function() return true end,
    getInventoryItem = function() return stock end,
    addInventoryItem = function() stock.count = stock.count + 1 end,
}
ESX = { GetPlayerFromId = function() return player end }
local function balance()
    return scalar('SELECT personal_activity FROM squad_members WHERE id = 1')
end
local function quota()
    return scalar('SELECT count FROM squad_shop WHERE identifier = ? AND item_id = 100 AND date = ?', {'one', day})
end

local view = SquadShop.view(player, member, day)
local function buyPack(shop)
    for _, item in ipairs((shop or SquadShop.view(player, member, day)).items) do
        if item.id == 100 then return SquadShop.buy(player, member, day, 100, item.quote) end
    end
    error('Missing pack')
end
assert(#view.items == 2 and not view.cost)
assert(not SquadShop.refresh(player, member, day))
assert(not SquadShop.buy(player, member, day, 999))
assert(balance() == 200)
for i = 1, 5 do
    assert(buyPack())
    if i == 1 then
        assert(not buyPack(view), 'replaying the original confirmation must not debit again')
        assert(stock.count == 1 and balance() == 180 and quota() == 1)
        assert(scalar("SELECT COUNT(*) FROM squad_orders") == 1)
    end
    assert(balance() == 200 - i * 20 and quota() == i)
end
assert(not buyPack())
assert(stock.count == 5 and quota() == 5 and balance() == 100)
assert(scalar("SELECT COUNT(*) FROM squad_orders WHERE status = 'delivered'") == 5)

day = '2025-01-02'
execute('UPDATE squad_members SET personal_activity = 15 WHERE id = 1')
assert(not buyPack())
assert(quota() == 0 and balance() == 15 and stock.count == 5)
execute('UPDATE squad_members SET personal_activity = 100 WHERE id = 1')
player.addInventoryItem = function() end
assert(not buyPack())
assert(quota() == 0 and balance() == 100)
assert(scalar("SELECT COUNT(*) FROM squad_orders WHERE status = 'refunded'") == 1)

local level = Config.ShopLevels[2]
level.dailyShowCount = 1
local before = SquadShop.view(player, member, day)
assert(#before.items == 1 and before.cost == 10)
execute('UPDATE squad_members SET personal_activity = 5 WHERE id = 1')
assert(not SquadShop.refresh(player, member, day, before.quote))
assert(SquadShop.view(player, member, day).refreshes == 0 and balance() == 5)
execute('UPDATE squad_members SET personal_activity = 100 WHERE id = 1')
assert(SquadShop.refresh(player, member, day, before.quote))
assert(not SquadShop.refresh(player, member, day, before.quote))
local after = SquadShop.view(player, member, day)
assert(#after.items == 1 and after.cost == 20 and after.items[1].id ~= before.items[1].id)
assert(balance() == 90)
assert(not SquadShop.buy(player, member, day, before.items[1].id, before.items[1].quote))
assert(balance() == 90)
level.dailyShowCount = 3
player.addInventoryItem = function() error('adapter timed out') end
assert(not buyPack())
assert(quota() == 1 and balance() == 70)
assert(scalar("SELECT COUNT(*) FROM squad_orders WHERE status = 'review'") == 1)
assert(not buyPack())
assert(quota() == 1 and balance() == 70)
print('Shop SQL and inventory boundary checks passed')
dofile('tests/core_db.lua')
