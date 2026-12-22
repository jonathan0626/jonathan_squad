-- Keep persistence names and character identifiers behind this boundary.
Squads = {}
local emblems = { falcon = true, wolf = true, peak = true, bolt = true }
local function emblem(value)
    return emblems[value] and value or 'falcon'
end

function Squads.validId(value)
    return type(value) == 'number' and math.tointeger(value) and value >= 1 and value <= 2147483647
end

function Squads.text(value, limit, multiline)
    if type(value) ~= 'string' or #value > limit * 4 + 32 then return end
    local text = value:gsub('\r\n', '\n'):match('^%s*(.-)%s*$')
    local length = utf8.len(text)
    if not length or length > limit or (not multiline and length == 0) then return end
    if (multiline and text:gsub('\n', '') or text):find('%c') then return end
    return text
end

function Squads.playerName(player)
    local name = player.getName()
    if type(name) ~= 'string' or not utf8.len(name) then return '玩家' end
    return name:sub(1, (utf8.offset(name, 51) or #name + 1) - 1)
end

function Squads.day()
    local now = os.date('*t')
    if now.hour < Config.ShopRefreshHour then
        -- Use local noon on the previous calendar day, even across DST.
        now.day, now.hour, now.isdst = now.day - 1, 12, nil
    end
    return os.date('%Y-%m-%d', os.time(now))
end

local function flag(value)
    return value == 1 or value == true
end

function Squads.member(identifier, day)
    return MySQL.single.await([[
        SELECT m.id, m.squad_id, m.personal_activity, s.squad_name, s.level, s.group_activity,
               s.announcement, s.logo, s.leader_identifier, s.leader_name,
               (s.bonus_date = ?) AS claimed,
               (m.checkin_date = ? OR EXISTS (
                   SELECT 1 FROM squad_checkins c WHERE c.identifier = m.identifier AND c.day = ?
               )) AS checked
        FROM squad_members m JOIN squads s ON s.id = m.squad_id
        WHERE m.identifier = ?
    ]], { day, day, day, identifier })
end

function Squads.invitation(identifier, id)
    return MySQL.single.await([[
        SELECT i.squad_id FROM squad_invitations i
        JOIN squads s ON s.id = i.squad_id AND s.leader_identifier = i.inviter_identifier
        WHERE i.id = ? AND i.invited_identifier = ? AND i.status = 'pending'
    ]], { id, identifier })
end

local function rankings()
    -- Aggregate the roster in one round trip. The ID resolves activity ties.
    local rows = MySQL.query.await([[
        SELECT s.id, s.squad_name, s.logo, s.level, s.group_activity, s.leader_name,
               COUNT(m.id) AS member_count
        FROM (SELECT id, squad_name, logo, level, group_activity, leader_name
              FROM squads ORDER BY group_activity DESC, id LIMIT 10) s
        LEFT JOIN squad_members m ON m.squad_id = s.id
        GROUP BY s.id, s.squad_name, s.logo, s.level, s.group_activity, s.leader_name
        ORDER BY s.group_activity DESC, s.id
    ]])
    local result = {}
    for i, row in ipairs(rows) do
        result[i] = {
            id = row.id, name = row.squad_name, emblem = emblem(row.logo), level = row.level,
            activity = row.group_activity, count = row.member_count, leaderName = row.leader_name,
        }
    end
    return result
end

local function roster(data, member, day)
    local rows = MySQL.query.await([[
        SELECT id, identifier, name, grade, personal_activity, (checkin_date = ?) AS checked
        FROM squad_members WHERE squad_id = ?
        ORDER BY (identifier = ?) DESC, personal_activity DESC, id
    ]], { day, member.squad_id, member.leader_identifier })
    local online, present = {}, {}
    for _, value in ipairs(GetPlayers()) do
        local p = ESX.GetPlayerFromId(tonumber(value))
        if p then online[p.identifier] = { id = tonumber(value), name = Squads.playerName(p) } end
    end
    for i, row in ipairs(rows) do
        local user = online[row.identifier]
        local officer = row.grade == 'officer' or row.grade == 'coleader'
        local leader = row.identifier == member.leader_identifier
        local checked = flag(row.checked)
        data.members[i] = {
            id = row.id, name = user and user.name or row.name,
            grade = leader and 'leader' or officer and 'officer' or 'member',
            points = row.personal_activity, checked = checked, online = user ~= nil,
        }
        present[row.identifier] = true
        if checked then data.task.count = data.task.count + 1 end
    end
    if data.me.leader then
        for identifier, user in pairs(online) do
            if not present[identifier] then data.players[#data.players + 1] = user end
        end
        table.sort(data.players, function(a, b) return a.id < b.id end)
    end
end

function Squads.snapshot(player, member, day)
    local data = {
        me = { name = Squads.playerName(player), points = 0, leader = false, checked = false },
        invites = {}, members = {}, players = {}, ranking = rankings(),
    }
    if not member then
        data.invites = MySQL.query.await([[
            SELECT i.id, s.squad_name AS name, s.leader_name AS leaderName
            FROM squad_invitations i JOIN squads s ON s.id = i.squad_id
                AND i.inviter_identifier = s.leader_identifier
            WHERE i.invited_identifier = ? AND i.status = 'pending' ORDER BY i.id DESC
        ]], { player.identifier })
        return data
    end

    data.me.id, data.me.points = member.id, member.personal_activity
    data.me.leader = member.leader_identifier == player.identifier
    data.me.canEdit = data.me.leader and Config.AllowCustomSquadName
    data.me.canAnnounce = data.me.leader and Config.AllowSetAnnouncement
    data.me.checked = flag(member.checked)
    local nextLevel = Config.SquadLevels[member.level + 1]
    data.squad = {
        id = member.squad_id, name = member.squad_name, emblem = emblem(member.logo),
        level = member.level, activity = member.group_activity, needed = nextLevel and nextLevel.needed,
        announcement = member.announcement or '', leaderName = member.leader_name,
    }
    data.task = {
        count = 0, goal = Config.DailyTask.requiredCheckInPlayers, reward = Config.DailyCheckInReward,
        bonus = Config.DailyTask.groupReward, claimed = flag(member.claimed),
    }
    roster(data, member, day)
    data.shop = SquadShop.view(player, member, day)
    return data
end

-- These mutations run inside the per-character and per-squad locks in server.lua.
local actions = {}
function actions.checkin(player, member, day)
    if flag(member.checked) then return false, '今天已打卡' end
    local reward, task = Config.DailyCheckInReward, Config.DailyTask
    -- The unique day ledger survives leaving a squad. Both point awards and the
    -- once-per-squad bonus commit together or roll back on any SQL error.
    local ok = MySQL.transaction.await({
        { query = 'INSERT INTO squad_checkins (identifier, day) VALUES (?, ?)',
          values = { player.identifier, day } },
        { query = [[
            UPDATE squad_members m JOIN squads s ON s.id = m.squad_id
            SET m.checkin_date = ?, m.personal_activity = m.personal_activity + ?,
                s.group_activity = s.group_activity + ?
            WHERE m.id = ? AND m.squad_id = ? AND m.identifier = ?
        ]], values = { day, reward, reward, member.id, member.squad_id, player.identifier } },
        { query = [[
            UPDATE squads SET group_activity = group_activity + ?, bonus_date = ?
            WHERE id = ? AND (bonus_date IS NULL OR bonus_date <> ?)
              AND (SELECT COUNT(*) FROM squad_members WHERE squad_id = ? AND checkin_date = ?) >= ?
        ]], values = { task.groupReward, day, member.squad_id, day, member.squad_id, day,
            task.requiredCheckInPlayers } },
    })
    return ok, ok and ('打卡成功，個人與小隊各獲得 %d 點活躍度'):format(reward) or '打卡未完成，請重新整理'
end

function actions.upgrade(player, member)
    local nextLevel = Config.SquadLevels[member.level + 1]
    if not nextLevel then return false, '小隊已達最高等級' end
    local rows = MySQL.update.await([[
        UPDATE squads SET level = level + 1
        WHERE id = ? AND leader_identifier = ? AND level = ? AND group_activity >= ?
    ]], { member.squad_id, player.identifier, member.level, nextLevel.needed })
    return rows == 1, rows == 1 and '小隊已升級' or '小隊活躍度不足'
end

function actions.announcement(player, member, _, args)
    if not Config.AllowSetAnnouncement then return false, '未開放公告編輯' end
    local text = Squads.text(args.text, 280, true)
    if not text then return false, '公告最多 280 字' end
    MySQL.update.await('UPDATE squads SET announcement = ? WHERE id = ? AND leader_identifier = ?',
        { text, member.squad_id, player.identifier })
    return true, '公告已更新'
end

function actions.identity(player, member, _, args)
    if not Config.AllowCustomSquadName then return false, '未開放修改隊名與徽章' end
    local name = Squads.text(args.name, 50)
    if not name or not emblems[args.emblem] then return false, '請輸入 1 至 50 字的隊名並選擇徽章' end
    MySQL.update.await([[
        UPDATE squads SET squad_name = ?, logo = ?, leader_name = ?
        WHERE id = ? AND leader_identifier = ?
    ]], { name, args.emblem, Squads.playerName(player), member.squad_id, player.identifier })
    return true, '小隊資料已更新'
end

function actions.grade(player, member, _, args)
    if args.grade ~= 'member' and args.grade ~= 'officer' then return false, '無效的職位' end
    local rows = MySQL.update.await([[
        UPDATE squad_members SET grade = ? WHERE id = ? AND squad_id = ? AND identifier <> ?
    ]], { args.grade, args.id, member.squad_id, player.identifier })
    return rows == 1, rows == 1 and '成員職位已更新' or '未變更成員職位'
end

function actions.kick(player, member, _, args)
    local rows = MySQL.update.await([[
        DELETE FROM squad_members WHERE id = ? AND squad_id = ? AND identifier <> ?
    ]], { args.id, member.squad_id, player.identifier })
    return rows == 1, rows == 1 and '已移除成員' or '無法移除此成員'
end

function actions.invite(player, member, _, args)
    local target = ESX.GetPlayerFromId(args.id)
    if not target or target.identifier == player.identifier then return false, '請選擇其他線上玩家' end
    local unavailable = MySQL.single.await([[
        SELECT 1 AS unavailable FROM DUAL
        WHERE EXISTS (SELECT 1 FROM squad_members WHERE identifier = ?)
           OR EXISTS (SELECT 1 FROM squad_invitations
                      WHERE squad_id = ? AND invited_identifier = ? AND status = 'pending')
    ]], { target.identifier, member.squad_id, target.identifier })
    if unavailable then return false, '玩家已有小隊或已收到邀請' end
    MySQL.insert.await([[
        INSERT INTO squad_invitations (squad_id, inviter_identifier, invited_identifier)
        VALUES (?, ?, ?)
    ]], { member.squad_id, player.identifier, target.identifier })
    if ESX.GetPlayerFromId(args.id) == target then
        target.showNotification('收到小隊邀請，輸入 /' .. Config.OpenUICommand .. ' 查看')
    end
    return true, '已送出邀請'
end

function actions.accept(player, _, _, args)
    local ok = MySQL.transaction.await({
        { query = [[
            INSERT INTO squad_members (squad_id, identifier, name, grade)
            SELECT squad_id, invited_identifier, ?, 'member' FROM squad_invitations
            WHERE id = ? AND invited_identifier = ? AND status = 'pending'
        ]], values = { Squads.playerName(player), args.id, player.identifier } },
        { query = [[
            UPDATE squad_invitations SET status = CASE WHEN id = ? THEN 'accepted' ELSE 'declined' END
            WHERE invited_identifier = ? AND status = 'pending'
        ]], values = { args.id, player.identifier } },
    })
    return ok, ok and '已加入小隊' or '無法加入小隊，請重新整理'
end

function actions.decline(player, _, _, args)
    local rows = MySQL.update.await([[
        UPDATE squad_invitations SET status = 'declined'
        WHERE id = ? AND invited_identifier = ? AND status = 'pending'
    ]], { args.id, player.identifier })
    return rows == 1, rows == 1 and '已婉拒邀請' or '邀請已失效'
end

function actions.buy(player, member, day, args)
    return SquadShop.buy(player, member, day, args.id, args.quote)
end

function actions.refresh(player, member, day, args)
    return SquadShop.refresh(player, member, day, args.quote)
end

Squads.actions = actions
