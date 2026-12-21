#!/usr/bin/env bash
# Only run with a disposable SQL service on the CI runner.
set -euo pipefail
export MYSQL_HOST=127.0.0.1
sql() { mysql -h127.0.0.1 -P3306 -uroot --default-character-set=utf8mb4 --batch --skip-column-names "$@"; }

test "$(sql -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'squad_ci'")" = 0
sql squad_ci < squad.sql
sql squad_ci < squad.sql
lua5.4 tests/database.lua

sql -e 'CREATE DATABASE squad_ci_v1 CHARACTER SET utf8mb4'
sql squad_ci_v1 < tests/database-v1.sql
sql squad_ci_v1 < squad.sql
if sql squad_ci_v1 < migrations/from-v1.sql; then
    echo 'Migration must reject duplicate memberships' >&2
    exit 1
fi
test "$(sql squad_ci_v1 -e 'SELECT COUNT(*) FROM squad_members')" = 4
test "$(sql squad_ci_v1 -e "SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = 'squad_ci_v1' AND column_name = 'bonus_date'")" = 0

sql squad_ci_v1 -e "UPDATE squad_members SET identifier='fourth' WHERE id=4"
for run in 1 2; do
    { echo "SET @squad_day='2025-01-01';"; cat migrations/from-v1.sql; } | sql squad_ci_v1
done
test "$(sql squad_ci_v1 -e "SELECT COUNT(*) FROM squad_checkins WHERE day='2025-01-01'")" = 3
test "$(sql squad_ci_v1 -e 'SELECT SUM(personal_activity) FROM squad_members')" = 250
test "$(sql squad_ci_v1 -e 'SELECT bonus_date FROM squads')" = 2025-01-01
test "$(sql squad_ci_v1 -e 'SELECT count FROM squad_shop')" = 4
test "$(sql squad_ci_v1 -e 'SELECT refresh_count FROM jonathan_squad_shop')" = 2
if sql squad_ci_v1 -e "INSERT INTO squad_members (squad_id, identifier, name) VALUES (1, 'leader', 'E')"; then
    echo 'Unique membership missing' >&2
    exit 1
fi
echo 'Legacy migration, duplicate guard and idempotence passed'
