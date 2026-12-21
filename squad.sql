-- Fresh installations only need this file. Existing v1 servers must also
-- run migrations/from-v1.sql afterwards while the resource is stopped.
CREATE TABLE IF NOT EXISTS squads (
    id INT AUTO_INCREMENT PRIMARY KEY,
    squad_name VARCHAR(50) NOT NULL,
    leader_identifier VARCHAR(100) NOT NULL,
    leader_name VARCHAR(50) DEFAULT '',
    level INT NOT NULL DEFAULT 1,
    group_activity INT NOT NULL DEFAULT 0,
    logo VARCHAR(255) DEFAULT '',
    announcement TEXT,
    bonus_date DATE NULL,
    UNIQUE KEY uq_squad_leader (leader_identifier),
    KEY ix_squad_ranking (group_activity, id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS squad_members (
    id INT AUTO_INCREMENT PRIMARY KEY,
    squad_id INT NOT NULL,
    identifier VARCHAR(100) NOT NULL,
    name VARCHAR(50) NOT NULL,
    grade VARCHAR(20) NOT NULL DEFAULT 'member',
    personal_activity INT NOT NULL DEFAULT 0,
    daily_checkin TINYINT NOT NULL DEFAULT 0,
    checkin_date DATE NULL,
    UNIQUE KEY uq_squad_character (identifier),
    KEY ix_squad_daily (squad_id, checkin_date),
    FOREIGN KEY (squad_id) REFERENCES squads(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Identity and day survive dismissal, rejoining and a change of squad.
CREATE TABLE IF NOT EXISTS squad_checkins (
    identifier VARCHAR(100) NOT NULL,
    day DATE NOT NULL,
    PRIMARY KEY (identifier, day),
    KEY ix_checkin_day (day)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS squad_invitations (
    id INT AUTO_INCREMENT PRIMARY KEY,
    squad_id INT NOT NULL,
    inviter_identifier VARCHAR(100) NOT NULL,
    invited_identifier VARCHAR(100) NOT NULL,
    status ENUM('pending','accepted','declined') NOT NULL DEFAULT 'pending',
    `timestamp` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    KEY ix_squad_invites (invited_identifier, status, squad_id),
    KEY ix_inviting_squad (squad_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS squad_shop (
    id INT AUTO_INCREMENT PRIMARY KEY,
    identifier VARCHAR(100) NOT NULL,
    item_id INT NOT NULL,
    `count` INT NOT NULL DEFAULT 0,
    `date` DATE NOT NULL,
    UNIQUE KEY uq_shop_limit (identifier, `date`, item_id),
    KEY ix_limit_day (`date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS jonathan_squad_shop (
    id INT AUTO_INCREMENT PRIMARY KEY,
    identifier VARCHAR(100) NOT NULL,
    `date` DATE NOT NULL,
    item_list TEXT NOT NULL,
    refresh_count INT NOT NULL DEFAULT 0,
    UNIQUE KEY uq_shop_day (identifier, `date`),
    KEY ix_catalog_day (`date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- A receipt stays available even after membership changes. A prepared
-- receipt has no debit. A reserved receipt has a debit but no verified outcome.
CREATE TABLE IF NOT EXISTS squad_orders (
    id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    member_id INT NOT NULL,
    identifier VARCHAR(100) NOT NULL,
    day DATE NOT NULL,
    item_id INT NOT NULL,
    item_name VARCHAR(100) NOT NULL,
    price INT NOT NULL,
    status ENUM('prepared','reserved','delivered','refunded','review') NOT NULL DEFAULT 'prepared',
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    KEY ix_character_orders (identifier, status),
    KEY ix_open_orders (status, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
