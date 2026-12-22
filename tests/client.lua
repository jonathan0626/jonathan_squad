-- Simulate a deferred ESX response and an independently loaded NUI.
local commands, callbacks, events, replies, timeouts, messages, focus = {}, {}, {}, {}, {}, {}, {}
local env = setmetatable({
    ESX = {
        IsPlayerLoaded = function() return true end,
        TriggerServerCallback = function(name, fn, action, payload)
            assert(name == 'jonathan_squad:request')
            replies[#replies+1] = { resolve = fn, action = action, payload = payload }
        end,
        ShowNotification = function() end,
    },
    Config = { OpenUICommand = 'squad', EnableESCToClose = true },
    RegisterCommand = function(name, fn) commands[name] = fn end,
    RegisterNUICallback = function(name, fn) callbacks[name] = fn end,
    AddEventHandler = function(name, fn) events[name] = fn end,
    GetCurrentResourceName = function() return 'jonathan_squad' end,
    GetGameTimer = function() return 111 end,
    SetTimeout = function(_, fn) timeouts[#timeouts+1] = fn end,
    SetNuiFocus = function(mouse, keyboard)
        assert(mouse == keyboard)
        focus[#focus+1] = mouse
    end,
    SendNUIMessage = function(message) messages[#messages+1] = message end,
}, { __index = _G })
assert(loadfile('client/client.lua', 't', env))()
local checks = 0
local function eq(a,b)
    checks = checks + 1
    assert(a == b, ('client check %s failed'):format(checks))
end
local function nui(name,data)
    local response
    callbacks[name](data, function(reply) response = reply.ok end)
    return response
end
local reply = { ok = true, data = { me = { points = 30 } } }
commands.squad()
eq(replies[1].action, 'open')
commands.squad()
replies[1].resolve(reply)
eq(#focus, 0)
eq(messages[#messages].action, 'hide')
commands.squad()
replies[2].resolve(reply)
local id = messages[#messages].id
eq(messages[#messages].action, 'view')
eq(#focus, 0)
eq(nui('rendered', { id = id-1 }), false)
eq(nui('rendered', { id = id }), true)
eq(focus[1], true)
local buy = {id = id, action = 'buy', payload = { id = 100 }}
eq(nui('submit', buy), true)
eq(nui('submit', buy), false)
eq(replies[3].payload.id, 100)
timeouts[#timeouts]()
eq(messages[#messages].ok, false)
eq(#replies, 3)
replies[3].resolve(reply)
eq(messages[#messages].ok, false)
eq(messages[#messages].verifyShop, true)
eq(nui('submit', buy), false)
eq(nui('submit', {id = id, action = 'refresh', payload = {}}), false)
local reload = {id = id, action = 'open', payload = {}}
eq(nui('submit', reload), true)
replies[4].resolve({ok = false, message = 'Unavailable'})
eq(messages[#messages].verifyShop, true)
eq(nui('submit', reload), true)
replies[5].resolve(reply)
eq(messages[#messages].verifyShop, false)
eq(nui('submit', buy), true)
replies[6].resolve({ok = false, message = 'Changed', data = {me = {points = 10}}})
eq(messages[#messages].ok, false)
eq(messages[#messages].data.me.points, 10)
eq(messages[#messages].updated, true)
eq(nui('close', { id = id-1 }), true)
eq(#focus, 1)
events['esx:onPlayerLogout']()
eq(focus[2], false)
eq(nui('submit', buy), false)
commands.squad()
replies[7].resolve(reply)
timeouts[#timeouts]()
eq(messages[#messages].action, 'hide')
commands.squad()
replies[8].resolve(reply)
eq(nui('rendered', { id = messages[#messages].id }), true)
events.onClientResourceStop('other')
eq(#focus, 3)
events.onClientResourceStop('jonathan_squad')
events.onResourceStop('jonathan_squad')
eq(focus[4], false)
eq(#focus, 4)
commands.squad()
eq(#replies, 8)
print(('%d client checks passed'):format(checks))
