local busy = '操作處理中，請稍候再試'
local stale = '小隊資料已變更，請重新整理'
local unavailable = '小隊服務暫時無法使用，請稍後重新整理'
local characters, teams, recent = {}, {}, {}
local needsId = { buy = true, grade = true, kick = true, invite = true, accept = true, decline = true }
local leaderOnly = {
    upgrade = true, announcement = true, identity = true, grade = true, kick = true, invite = true,
}

-- One request per character. Take a team lock only for mutations, always in
-- that order. Concurrent members can queue briefly without blocking other teams.
local function locked(locks, key, fn)
    if locks[key] then
        if locks == characters then return false, busy end
        for _ = 1, 80 do
            Wait(25)
            if not locks[key] then break end
        end
        if locks[key] then return false, busy end
    end
    locks[key] = true
    local ok, success, message, data = pcall(fn)
    locks[key] = nil
    if not ok then
        -- SQL and inventory errors may include private character data.
        print('[jonathan_squad] Request failed. Check the schema and inventory adapter.')
        return false, unavailable
    end
    return success, message, data
end

local function current(player)
    return ESX.GetPlayerFromId(player.source) == player
end

local function mutate(player, action, payload, member)
    local joining = action == 'accept' or action == 'decline'
    local team
    if joining then
        if member then return false, '你已有小隊' end
        local invite = Squads.invitation(player.identifier, payload.id)
        if not invite then return false, '邀請已失效' end
        team = invite.squad_id
    elseif member then
        team = member.squad_id
    else
        return false, '請先加入小隊'
    end

    return locked(teams, team, function()
        -- The membership or invitation could have changed while we waited.
        local day = Squads.day()
        local live = Squads.member(player.identifier, day)
        if joining then
            local invite = Squads.invitation(player.identifier, payload.id)
            if live or not invite or invite.squad_id ~= team then return false, stale end
        elseif not live or live.id ~= member.id or live.squad_id ~= team then
            return false, stale
        elseif leaderOnly[action] and live.leader_identifier ~= player.identifier then
            return false, '只有隊長能進行此操作'
        end
        if not current(player) then return false, stale end
        if action == 'invite' then
            local target = ESX.GetPlayerFromId(payload.id)
            if not target or target == player then return false, '請選擇其他線上玩家' end
            -- Do not queue on the target while holding the team lock.
            return locked(characters, target.identifier, function()
                return Squads.actions.invite(player, live, day, payload)
            end)
        end
        return Squads.actions[action](player, live, day, payload)
    end)
end

local function request(player, action, payload)
    local day = Squads.day()
    local member = Squads.member(player.identifier, day)
    local ok, message = true, nil
    if action ~= 'open' then
        ok, message = mutate(player, action, payload, member)
        -- Bring a rejected purchase back to the current price and quota.
        if not ok and action ~= 'buy' and action ~= 'refresh' then return false, message end
        day = Squads.day()
        member = Squads.member(player.identifier, day)
    end
    if not current(player) then return false, stale end
    return ok, message, Squads.snapshot(player, member, day)
end

local function throttle(identifier)
    if recent[identifier] then return true end
    recent[identifier] = true
    SetTimeout(300, function() recent[identifier] = nil end)
    return false
end

ESX.RegisterServerCallback('jonathan_squad:request', function(src, cb, action, payload)
    if not SquadDatabase.ready then return cb({ ok = false, message = '小隊資料庫尚未就緒，請聯絡管理員。' }) end
    local player = ESX.GetPlayerFromId(src)
    if not player or not player.identifier then return cb({ ok = false, message = stale }) end
    if throttle(player.identifier) then return cb({ ok = false, message = busy }) end
    if type(action) ~= 'string' or (action ~= 'open' and not Squads.actions[action])
        or type(payload) ~= 'table' or (needsId[action] and not Squads.validId(payload.id)) then
        return cb({ ok = false, message = '無效的操作' })
    end
    local ok, message, data = locked(characters, player.identifier, function()
        return request(player, action, payload)
    end)
    -- A source ID may have been recycled while an SQL call yielded.
    if not current(player) then return end
    cb({ ok = ok == true, message = message, data = data })
end)

-- ESX registers the permission and argument parser. Recheck the group on the
-- server and never accept privileged requests over the menu callback.
local function command(name, description, arguments, handler)
    ESX.RegisterCommand(name, Config.AdminGroup, function(admin, args, showError)
        if not admin or admin.getGroup() ~= Config.AdminGroup then return end
        if not SquadDatabase.ready then return showError('請先檢查小隊資料庫版本') end
        local ok, message = handler(args)
        if not current(admin) then return end
        if ok then admin.showNotification(message) else showError(message) end
    end, false, { help = description, validate = true, arguments = arguments })
end

local function target(id)
    if Squads.validId(id) then return ESX.GetPlayerFromId(id) end
end

local playerArg = { name = 'playerId', help = '玩家 ID', type = 'number' }
local teamArg = { name = 'squadId', help = '小隊 ID', type = 'number' }
local amountArg = { name = 'amount', help = '正整數', type = 'number' }

command('createSquad', '建立小隊', {
    playerArg, { name = 'squadName', help = '隊名', type = 'string' },
}, function(args)
    local player = target(args.playerId)
    if not player then return false, '玩家不在線' end
    local name = Squads.text(args.squadName, 50)
    if not name then return false, '請輸入 1 至 50 字的隊名' end
    return locked(characters, player.identifier, function()
        if Squads.member(player.identifier, Squads.day()) then return false, '玩家已有小隊' end
        if not current(player) then return false, '玩家不在線' end
        local owner = Squads.playerName(player)
        local ok = MySQL.transaction.await({
            { query = [[
                INSERT INTO squads (squad_name, leader_identifier, leader_name, logo, announcement)
                VALUES (?, ?, ?, 'falcon', '')
            ]], values = { name, player.identifier, owner } },
            { query = [[
                INSERT INTO squad_members (squad_id, identifier, name, grade)
                VALUES (LAST_INSERT_ID(), ?, ?, 'leader')
            ]], values = { player.identifier, owner } },
            { query = [[
                UPDATE squad_invitations SET status = 'declined'
                WHERE invited_identifier = ? AND status = 'pending'
            ]], values = { player.identifier } },
        })
        if ok and current(player) then player.showNotification('你已成為小隊隊長') end
        return ok, ok and '已建立小隊' or '建立小隊失敗'
    end)
end)

command('addactivity', '增加個人活躍度', { playerArg, amountArg }, function(args)
    local player = target(args.playerId)
    if not player or not Squads.validId(args.amount) then return false, '請確認玩家與點數' end
    return locked(characters, player.identifier, function()
        local member = Squads.member(player.identifier, Squads.day())
        if not member then return false, '玩家未加入小隊' end
        return locked(teams, member.squad_id, function()
            local rows = MySQL.update.await([[
                UPDATE squad_members SET personal_activity = personal_activity + ?
                WHERE id = ? AND identifier = ? AND personal_activity <= 2147483647 - ?
            ]], { args.amount, member.id, player.identifier, args.amount })
            if rows == 1 and current(player) then player.showNotification('個人活躍度已增加') end
            return rows == 1, rows == 1 and '個人活躍度已更新' or '未變更點數'
        end)
    end)
end)

command('addgroupactivity', '增加小隊活躍度', { teamArg, amountArg }, function(args)
    if not Squads.validId(args.squadId) or not Squads.validId(args.amount) then
        return false, '請確認小隊與點數'
    end
    return locked(teams, args.squadId, function()
        local rows = MySQL.update.await([[
            UPDATE squads SET group_activity = group_activity + ?
            WHERE id = ? AND group_activity <= 2147483647 - ?
        ]], { args.amount, args.squadId, args.amount })
        return rows == 1, rows == 1 and '小隊活躍度已更新' or '未變更點數'
    end)
end)

command('deletesquad', '解散小隊', { teamArg }, function(args)
    if not Squads.validId(args.squadId) then return false, '無效的小隊 ID' end
    return locked(teams, args.squadId, function()
        if not MySQL.single.await('SELECT id FROM squads WHERE id = ?', { args.squadId }) then
            return false, '找不到小隊'
        end
        local ok = MySQL.transaction.await({
            { query = 'DELETE FROM squad_invitations WHERE squad_id = ?', values = { args.squadId } },
            { query = 'DELETE FROM squads WHERE id = ?', values = { args.squadId } },
        })
        return ok, ok and '已解散小隊' or '解散失敗'
    end)
end)
