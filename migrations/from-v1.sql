-- Forward migration from the original squad.sql. Back up the database, stop
-- the resource and apply the new squad.sql first. Use the mysql CLI without
-- --force. DDL commits implicitly. Resolve conflicts manually before retrying.
-- Set @squad_day to the current server-local shop day if it differs from
-- CURRENT_DATE, and @squad_goal to the v1 check-in goal if it differs from 3.
SET @squad_day = COALESCE(@squad_day, CURRENT_DATE);
SET @squad_goal = COALESCE(@squad_goal, 3);

-- Abort before altering any legacy tables if records would collide. The named
-- constraint reports the affected table. No player or purchase is discarded.
DROP TEMPORARY TABLE IF EXISTS squad_preflight;
CREATE TEMPORARY TABLE squad_preflight (
    leaders INT NOT NULL DEFAULT 0,
    members INT NOT NULL DEFAULT 0,
    limits_found INT NOT NULL DEFAULT 0,
    pools INT NOT NULL DEFAULT 0,
    CONSTRAINT duplicate_squads_leader CHECK (leaders = 0),
    CONSTRAINT duplicate_squad_members CHECK (members = 0),
    CONSTRAINT duplicate_squad_shop CHECK (limits_found = 0),
    CONSTRAINT duplicate_jonathan_squad_shop CHECK (pools = 0)
);
INSERT INTO squad_preflight (leaders)
    SELECT 1 FROM squads GROUP BY CONVERT(leader_identifier USING utf8mb4) COLLATE utf8mb4_unicode_ci
    HAVING COUNT(*) > 1 LIMIT 1;
INSERT INTO squad_preflight (members)
    SELECT 1 FROM squad_members GROUP BY CONVERT(identifier USING utf8mb4) COLLATE utf8mb4_unicode_ci
    HAVING COUNT(*) > 1 LIMIT 1;
INSERT INTO squad_preflight (limits_found)
    SELECT 1 FROM squad_shop GROUP BY CONVERT(identifier USING utf8mb4) COLLATE utf8mb4_unicode_ci, item_id, `date`
    HAVING COUNT(*) > 1 LIMIT 1;
INSERT INTO squad_preflight (pools)
    SELECT 1 FROM jonathan_squad_shop GROUP BY CONVERT(identifier USING utf8mb4) COLLATE utf8mb4_unicode_ci, `date`
    HAVING COUNT(*) > 1 LIMIT 1;
DROP TEMPORARY TABLE squad_preflight;

-- Each ALTER is a single resumable step. Check the index installed by that
-- step so the same file works on MySQL 8.0.16+ and MariaDB 10.6+.
SET @ddl = IF(EXISTS (
    SELECT 1 FROM information_schema.statistics
    WHERE table_schema = DATABASE() AND table_name = 'squads' AND index_name = 'uq_squad_leader'
), 'SELECT 1', 'ALTER TABLE squads
    MODIFY leader_identifier VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    ADD COLUMN bonus_date DATE NULL,
    ADD UNIQUE KEY uq_squad_leader (leader_identifier),
    ADD KEY ix_squad_ranking (group_activity, id)');
PREPARE upgrade_step FROM @ddl;
EXECUTE upgrade_step;
DEALLOCATE PREPARE upgrade_step;

SET @ddl = IF(EXISTS (
    SELECT 1 FROM information_schema.statistics
    WHERE table_schema = DATABASE() AND table_name = 'squad_members' AND index_name = 'uq_squad_character'
), 'SELECT 1', 'ALTER TABLE squad_members
    MODIFY identifier VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    ADD COLUMN checkin_date DATE NULL,
    ADD UNIQUE KEY uq_squad_character (identifier),
    ADD KEY ix_squad_daily (squad_id, checkin_date)');
PREPARE upgrade_step FROM @ddl;
EXECUTE upgrade_step;
DEALLOCATE PREPARE upgrade_step;

SET @ddl = IF(EXISTS (
    SELECT 1 FROM information_schema.statistics
    WHERE table_schema = DATABASE() AND table_name = 'squad_invitations' AND index_name = 'ix_squad_invites'
), 'SELECT 1', 'ALTER TABLE squad_invitations
    MODIFY inviter_identifier VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    MODIFY invited_identifier VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    ADD KEY ix_squad_invites (invited_identifier, status, squad_id),
    ADD KEY ix_inviting_squad (squad_id)');
PREPARE upgrade_step FROM @ddl;
EXECUTE upgrade_step;
DEALLOCATE PREPARE upgrade_step;

SET @ddl = IF(EXISTS (
    SELECT 1 FROM information_schema.statistics
    WHERE table_schema = DATABASE() AND table_name = 'squad_shop' AND index_name = 'uq_shop_limit'
), 'SELECT 1', 'ALTER TABLE squad_shop
    MODIFY identifier VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    ADD UNIQUE KEY uq_shop_limit (identifier, `date`, item_id),
    ADD KEY ix_limit_day (`date`)');
PREPARE upgrade_step FROM @ddl;
EXECUTE upgrade_step;
DEALLOCATE PREPARE upgrade_step;

SET @ddl = IF(EXISTS (
    SELECT 1 FROM information_schema.statistics
    WHERE table_schema = DATABASE() AND table_name = 'jonathan_squad_shop' AND index_name = 'uq_shop_day'
), 'SELECT 1', 'ALTER TABLE jonathan_squad_shop
    MODIFY identifier VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    ADD UNIQUE KEY uq_shop_day (identifier, `date`),
    ADD KEY ix_catalog_day (`date`)');
PREPARE upgrade_step FROM @ddl;
EXECUTE upgrade_step;
DEALLOCATE PREPARE upgrade_step;

-- The legacy flag had no date. Count checked flags as belonging to the
-- migration day to avoid a duplicate reward when the resource starts.
START TRANSACTION;
UPDATE squad_members SET checkin_date = @squad_day
    WHERE daily_checkin = 1 AND checkin_date IS NULL;
INSERT IGNORE INTO squad_checkins (identifier, day)
    SELECT identifier, checkin_date FROM squad_members WHERE checkin_date IS NOT NULL;
UPDATE squads AS s
    JOIN (SELECT squad_id FROM squad_members WHERE checkin_date = @squad_day
          GROUP BY squad_id HAVING COUNT(*) >= @squad_goal) AS done ON done.squad_id = s.id
    SET s.bonus_date = @squad_day WHERE s.bonus_date IS NULL;
COMMIT;
