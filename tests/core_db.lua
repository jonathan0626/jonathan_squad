-- Run inside tests/database.lua using its isolated SQL adapter.
local players, commands = {}, {}
local callback
local env = setmetatable({
    ESX = {
        RegisterCommand = function(name, _, fn) commands[name] = fn end,
        RegisterServerCallback = function(_, fn) callback = fn end,
        GetPlayerFromId = function(id) return players[id] end,
    },
    GetPlayers = function() return { '45', '46', '47', '48' } end,
    SetTimeout = function(_, fn) fn() end,
    -- Shop SQL is exercised separately by the same database harness.
    SquadShop = { view = function() return {} end },
}, { __index = _G })
for id = 45, 48 do
    players[id] = {
        source = id, identifier = 'fixture-' .. id,
        getName = function() return 'Guest ' .. id end,
        getGroup = function() return 'admin' end,
        showNotification = function() end,
    }
end
assert(loadfile('server/squads.lua', 't', env))()
assert(loadfile('server/server.lua', 't', env))()
local squads = env.Squads
local day = '2042-03-01'
squads.day = function() return day end
local owner = players[45]
local function create(name, args)
    local done = false
    owner.showNotification = function() done = true end
    commands[name](owner, args, error)
    assert(done, 'no completion for ' .. name)
end
local function mutation(id, action, data)
    local result
    callback(id, function(reply) result = reply end, action, data or {})
    assert(result and result.ok, action .. ' failed')
end
local function member(id)
    return assert(squads.member(players[id].identifier, day))
end

create('createSquad', { playerId = 45, squadName = 'Rangers' })
local team = member(45).squad_id
assert(member(45).leader_identifier == owner.identifier)
local function join(id)
    local ok = squads.actions.invite(owner, member(45), day, { id = id })
    assert(ok, 'invite failed')
    local invite = assert(MySQL.single.await([[
        SELECT id FROM squad_invitations WHERE invited_identifier = ? AND status = 'pending'
    ]], { players[id].identifier }))
    assert(squads.invitation(players[id].identifier, invite.id))
    assert(not squads.invitation(owner.identifier, invite.id))
    assert(squads.actions.accept(players[id], nil, day, { id = invite.id }))
end
for id = 46, 48 do join(id) end

local function checkin(id)
    assert(squads.actions.checkin(players[id], member(id), day))
end
for id = 45, 48 do checkin(id) end
assert(not squads.actions.checkin(owner, member(45), day))
local state = squads.snapshot(owner, member(45), day)
assert(state.task.claimed and state.task.count == 4)
assert(state.me.points == 10 and state.squad.activity == 90, 'bonus should be awarded only once')
assert(#state.ranking >= 1 and #state.members == 4 and state.me.leader)
local snapshot = squads.snapshot
squads.snapshot = function() return {} end
mutation(45, 'grade', { id = member(46).id, grade = 'officer' })
mutation(45, 'kick', { id = member(46).id })
join(46)
assert(not squads.actions.checkin(players[46], member(46), day), 'rejoin cannot repeat a reward')
day = '2042-03-02'
checkin(46)
create('addgroupactivity', { squadId = team, amount = 200 })
mutation(45, 'upgrade')
local latest = member(45)
assert(latest.level == 2 and latest.group_activity == 300)
assert(not snapshot(owner, latest, day).task.claimed)
create('deletesquad', { squadId = team })
assert(not squads.member(owner.identifier, day))
print('Squad database integration passed')
