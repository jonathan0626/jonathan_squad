-- Only a visible, acknowledged view can submit an action. No per-frame polling.
local session, serial, stopped
serial = GetGameTimer() & 0x7fffffff

local function close()
    local old = session
    if not old then return end
    session = nil
    if old.focused then SetNuiFocus(false, false) end
    SendNUIMessage({ action = 'hide' })
end

local function send(s, reply)
    SendNUIMessage({
        action = 'view', id = s.id, data = s.data, esc = Config.EnableESCToClose ~= false,
        verifyShop = s.verifyShop, updated = reply and reply.data ~= nil,
        message = reply and reply.message, ok = not reply or reply.ok == true,
    })
end

local function request(s, action, payload)
    local ticket = {}
    s.pending = ticket
    local function finish(reply)
        if session ~= s or s.pending ~= ticket then return end
        s.pending = nil
        if type(reply) ~= 'table' then
            reply = { ok = false, message = '暫時無法取得結果，請重新整理確認。' }
        end
        if type(reply.data) == 'table' and reply.data.me then
            s.data, s.verifyShop = reply.data, false
        elseif action == 'buy' or action == 'refresh' then
            s.verifyShop = true
        end
        if not s.data then
            close()
            ESX.ShowNotification(reply.message or '暫時無法取得小隊資料。')
            return
        end
        send(s, reply)
        if not s.focused then
            SetTimeout(5000, function()
                if session == s and not s.focused then close() end
            end)
        end
    end
    -- Never retry a potentially committed purchase after a transport timeout.
    SetTimeout(15000, function() finish(nil) end)
    ESX.TriggerServerCallback('jonathan_squad:request', finish, action, payload)
end

RegisterCommand(Config.OpenUICommand, function()
    if session then return close() end
    if stopped or not ESX.IsPlayerLoaded() then return end
    serial = serial % 0x7fffffff + 1
    session = { id = serial }
    request(session, 'open', {})
end, false)

RegisterNUICallback('ready', function(_, cb)
    if session and session.data and not session.pending then send(session) end
    cb({ ok = true })
end)

RegisterNUICallback('rendered', function(data, cb)
    local valid = session and session.data and data.id == session.id
    if valid and not session.focused then
        session.focused = true
        SetNuiFocus(true, true)
    end
    cb({ ok = valid or false })
end)

RegisterNUICallback('close', function(data, cb)
    if session and data.id == session.id then close() end
    cb({ ok = true })
end)

RegisterNUICallback('submit', function(data, cb)
    if not session or data.id ~= session.id or not session.focused or session.pending
        or (session.verifyShop and (data.action == 'buy' or data.action == 'refresh'))
        or type(data.action) ~= 'string' or type(data.payload) ~= 'table' then
        cb({ ok = false })
        return
    end
    cb({ ok = true })
    request(session, data.action, data.payload)
end)

AddEventHandler('esx:onPlayerLogout', close)
local function cleanup(name)
    if name ~= GetCurrentResourceName() then return end
    stopped = true
    close()
end
AddEventHandler('onResourceStop', cleanup)
AddEventHandler('onClientResourceStop', cleanup)
