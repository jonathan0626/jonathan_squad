-- Block both UI and admin writes until the same schema is ready.
-- Startup never runs DDL or rewrites a legacy table.
SquadDatabase = { ready = false }

local function inspect()
    local columns = MySQL.scalar.await([[
        SELECT COUNT(*) FROM information_schema.columns
        WHERE table_schema = DATABASE() AND (
            (table_name = 'squads' AND column_name = 'bonus_date')
            OR (table_name = 'squad_members' AND column_name = 'checkin_date')
            OR (table_name = 'squad_orders' AND column_name = 'status')
        )
    ]])
    local indexes = MySQL.scalar.await([[
        SELECT COUNT(*) FROM information_schema.statistics
        WHERE table_schema = DATABASE() AND seq_in_index = 1 AND (
            (table_name = 'squads' AND index_name = 'uq_squad_leader' AND non_unique = 0)
            OR (table_name = 'squad_members' AND index_name = 'uq_squad_character' AND non_unique = 0)
            OR (table_name = 'squad_invitations' AND index_name = 'ix_squad_invites')
            OR (table_name = 'squad_checkins' AND index_name = 'PRIMARY')
            OR (table_name = 'squad_shop' AND index_name = 'uq_shop_limit' AND non_unique = 0)
            OR (table_name = 'jonathan_squad_shop' AND index_name = 'uq_shop_day' AND non_unique = 0)
        )
    ]])
    return tonumber(columns) == 3 and tonumber(indexes) == 6
end

MySQL.ready(function()
    local ok, valid = pcall(inspect)
    SquadDatabase.ready = ok and valid == true
    if not SquadDatabase.ready then
        print('[jonathan_squad] Writes disabled. Check the connection and follow the README schema steps before restarting.')
    end
end)
