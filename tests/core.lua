-- Mock the ESX and oxmysql boundaries. tests/core_db.lua exercises the SQL.
local checks = 0
local function eq(actual, expected, label)
    checks = checks + 1
    assert(actual == expected, ('%s: expected %s, got %s'):format(label, tostring(expected), tostring(actual)))
end

local users, commands, callback, timers = {}, {}, nil, {}
local function player(id)
    return {
        identifier = 'private-' .. id, source = id, getName = function() return 'Player ' .. id end,
        getGroup = function() return 'user' end, showNotification = function() end,
    }
end
users[1], users[2] = player(1), player(2)
local db = { query = {}, single = {}, update = {}, insert = {}, transaction = {} }
local env = setmetatable({
    MySQL = db,
    ESX = {
        GetPlayerFromId = function(id) return users[id] end,
        RegisterCommand = function(name, group, fn, console)
            assert(group == 'admin' and not console)
            commands[name] = fn
        end,
        RegisterServerCallback = function(name, fn)
            assert(name == 'jonathan_squad:request')
            callback = fn
        end,
    },
    SquadShop = { view = function() return {items = {}} end },
    SetTimeout = function(ms, fn) assert(ms == 300) timers[#timers + 1] = fn end,
    GetPlayers = function() return { '1', '2' } end,
    print = function() end,
}, { __index = _G })

local ready
db.ready = function(fn) ready = fn end
for _, file in ipairs({'config.lua', 'server/schema.lua', 'server/squads.lua', 'server/server.lua'}) do
    assert(loadfile(file, 't', env))()
end

local function blocked()
    local reply
    callback(1, function(value) reply = value end, 'checkin', {})
    eq(reply.ok, false, 'legacy schema blocks player writes')
    local warning
    local admin = player(9)
    admin.getGroup = function() return 'admin' end
    commands.deletesquad(admin, {squadId = 1}, function(value) warning = value end)
    eq(type(warning), 'string', 'legacy schema blocks commands')
end
blocked()
db.scalar = { await = function() return 0 end }
ready()
blocked()
db.scalar.await = function() error('database offline') end
ready()
eq(env.SquadDatabase.ready, false, 'offline database')
db.scalar.await = function(sql) return sql:find('information_schema.columns') and 3 or 6 end
ready()
eq(env.SquadDatabase.ready, true, 'v2 schema')

local api, ops = env.Squads, env.Squads.actions
local owner, guest = users[1], users[2]
local function member(id)
    return {
        id = id, squad_id = 23, level = 1, personal_activity = 40, group_activity = 200,
        leader_identifier = owner.identifier, squad_name = 'Guard', logo = 'untrusted',
        leader_name = 'Player 1', checked = 0, claimed = 1,
    }
end
local members = { [owner.identifier] = member(1), [guest.identifier] = member(2) }
local function read(sql, args)
    assert(sql:find('JOIN squads s'))
    return members[args[#args]]
end
db.single.await = read
db.query.await = function(sql)
    if sql:find('LIMIT 10') then
        return {{ id = 23, squad_name = 'Guard', level = 1, group_activity = 200,
            logo = 'unknown', member_count = 2, leader_name = 'Player 1' }}
    elseif sql:find('FROM squad_invitations') then
        return {}
    end
    return {
        { id = 1, name = 'A', identifier = owner.identifier, grade = 'member', personal_activity = 10, checked = 1 },
        { id = 2, name = 'B', identifier = guest.identifier, grade = 'leader', personal_activity = 20, checked = 0 },
        { id = 3, name = 'C', identifier = 'private-3', grade = 'coleader', personal_activity = 0, checked = 1 },
    }
end

local function flush()
    for _, fn in ipairs(timers) do fn() end
    timers = {}
end
local function call(id, action, args, rapid)
    if not rapid then flush() end
    local reply
    callback(id, function(result) assert(not reply) reply = result end, action, args or {})
    return reply
end

local view = call(1, 'open').data
eq(view.me.leader, true, 'authoritative leader')
eq(view.me.checked, false, 'numeric SQL false')
eq(view.task.claimed, true, 'numeric SQL true')
eq(view.task.count, 2, 'checked member count')
eq(view.squad.needed, 300, 'next level')
eq(view.squad.emblem, 'falcon', 'local fallback')
eq(view.ranking[1].count, 2, 'aggregate count')
eq(view.members[1].grade, 'leader', 'owner overrides stale grade')
eq(view.members[2].grade, 'member', 'forged leader grade ignored')
eq(view.members[3].grade, 'officer', 'legacy grade')
eq(view.members[3].online, false, 'offline state')
eq(view.members[1].name, 'Player 1', 'live name')
local function public(t)
    for k, v in pairs(t) do
        assert(not tostring(k):find('identifier') and not tostring(v):find('private%-'))
        if type(v) == 'table' then public(v) end
    end
    return true
end
eq(public(view), true, 'no character identifiers in UI')
eq(call(1, 'open', {}, true).ok, false, 'burst limited')
eq(call(2, 'open').data.me.leader, false, 'ordinary member')
eq(call(99, 'open').ok, false, 'unknown player')
eq(call(2, 'createSquad').ok, false, 'admin route not exposed')
eq(call(2, 'buy', { id = '100' }).ok, false, 'string item id')
eq(call(2, 'buy', { id = 0/0 }).ok, false, 'invalid number')
eq(call(2, 'buy', { id = 2.5 }).ok, false, 'fractional item id')
eq(call(2, 'open', 'bad').ok, false, 'malformed payload')

for _, action in ipairs({'upgrade','identity','announcement','grade','invite','kick'}) do
    eq(call(2, action, { id = 1 }).message, '只有隊長能進行此操作', 'leader access ' .. action)
end
eq(call(1, 'accept', { id = 1 }).ok, false, 'no second membership')
eq(call(1, 'grade', {id = 2, grade = 'leader'}).ok, false, 'invalid promotion')
eq(call(1, 'identity', {name = 'Test', emblem = 'other'}).ok, false, 'untrusted artwork rejected')
eq(call(1, 'invite', {id = 1}).ok, false, 'self invite')
eq(call(1, 'invite', {id = 99}).ok, false, 'offline invite')

eq(api.text('  隊伍  ', 2), '隊伍', 'trim Unicode')
eq(api.text('隊伍', 1), nil, 'UTF-8 length')
eq(api.text('\255', 1), nil, 'invalid UTF-8')
eq(api.text('名字\0', 12), nil, 'embedded control')
eq(api.text(' \t ', 5), nil, 'blank team')
eq(api.text('', 280, true), '', 'clear notice')
eq(api.text('A\r\nB', 280, true), 'A\nB', 'multiline notice')
eq(api.text(('界'):rep(281), 280, true), nil, 'notice limit')
eq(api.playerName({getName = function() return ('界'):rep(51) end}), ('界'):rep(50), 'safe truncate')

local last
db.update.await = function(sql, args) last = {sql, args} return 1 end
eq(call(1, 'grade', {id = 2, grade = 'officer'}).ok, true, 'valid grade')
eq(last[2][3], 23, 'same squad constraint')
eq(last[2][4], owner.identifier, 'protect leader')
eq(call(1, 'identity', { name = '隊名', emblem = 'wolf' }).ok, true, 'rename')
eq(last[2][2], 'wolf', 'logo whitelist')
eq(call(1, 'announcement', { text = '' }).ok, true, 'clear announcement')
eq(call(1, 'upgrade').ok, true, 'guarded level change')
eq(last[2][4], 300, 'threshold from config')
members[owner.identifier].level = 4
eq(call(1, 'upgrade').ok, false, 'max level')
members[owner.identifier].level = 1

db.transaction.await = function(tx)
    last = tx
    return true
end
eq(call(1, 'checkin').ok, true, 'check-in commits')
eq(#last, 3, 'ledger and both grants are atomic')
eq(last[1].values[1], owner.identifier, 'ledger identity from ESX')
eq(last[2].values[2], 10, 'personal credit')
eq(last[2].values[3], 10, 'squad credit')
eq(last[3].values[1], 50, 'bonus value')
eq(last[3].values[7], 3, 'bonus threshold')
members[owner.identifier].checked = 1
eq(call(1, 'checkin').ok, false, 'duplicate day')
members[owner.identifier].checked = 0
db.transaction.await = function() return false end
eq(call(1, 'checkin').ok, false, 'failed transaction')
members[guest.identifier] = nil
eq(call(2, 'checkin').ok, false, 'no squad')
eq(call(2, 'open').data.squad, nil, 'invitation-only state')
members[guest.identifier] = member(2)

local bought, nested
env.SquadShop.buy = function(_, _, _, id)
    bought = id
    nested = call(1, 'buy', {id = id})
    return true, 'ok'
end
eq(call(1, 'buy', {id = 100, price = 0}).ok, true, 'shop delegation')
eq(bought, 100, 'item ID forwarded independently of any client price')
eq(nested.ok, false, 'character lock survives yield')
local confirmed = {offer = 'quote', bought = 2}
local received
env.SquadShop.buy = function(_, _, _, _, quote)
    received = quote
    return false, 'Updated'
end
local rejectedOrder = call(1, 'buy', {id = 100, quote = confirmed})
eq(received, confirmed, 'forward purchase terms')
eq(rejectedOrder.ok, false, 'failed order stays a failure')
eq(rejectedOrder.data.me.points, 40, 'return current points after stale order')
env.SquadShop.refresh = function(_, _, _, quote)
    received = quote
    return false, 'Updated'
end
local rejectedRefresh = call(1, 'refresh', {quote = 'original'})
eq(received, 'original', 'forward refresh terms')
eq(rejectedRefresh.data.me.points, 40, 'return current points after stale refresh')
db.single.await = function() error('private-1') end
local failure = call(1, 'open')
eq(failure.ok, false, 'database failure')
eq(failure.message:find('private'), nil, 'opaque errors')
db.single.await = read
eq(call(1, 'open').ok, true, 'released after failure')
db.single.await = function(sql, args)
    users[1] = player(1)
    return read(sql, args)
end
eq(call(1, 'open'), nil, 'recycled source receives no private reply')
users[1] = owner
db.single.await = read
last = nil
commands.addgroupactivity(guest, { squadId = 23, amount = 100 }, error)
eq(last, nil, 'non-admin denied')
owner.getGroup = function() return 'admin' end
local rejected
commands.addgroupactivity(owner, { squadId = 23, amount = -1 }, function() rejected = true end)
eq(rejected, true, 'invalid amount')
commands.addgroupactivity(owner, { squadId = 23, amount = 5 }, error)
eq(last[2][1], 5, 'positive admin adjustment')

print(('%d squad core checks passed'):format(checks))
