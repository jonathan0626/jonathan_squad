-- Minimal v1 fixture with synthetic characters and duplicate natural keys.
CREATE TABLE squads (
    id INT AUTO_INCREMENT PRIMARY KEY, squad_name VARCHAR(50) NOT NULL,
    leader_identifier VARCHAR(50) NOT NULL, leader_name VARCHAR(50) DEFAULT '',
    level INT NOT NULL DEFAULT 1, group_activity INT NOT NULL DEFAULT 0,
    logo VARCHAR(255) DEFAULT '', announcement TEXT
) ENGINE=InnoDB;
CREATE TABLE squad_members (
    id INT AUTO_INCREMENT PRIMARY KEY, squad_id INT NOT NULL, identifier VARCHAR(50) NOT NULL,
    name VARCHAR(50) NOT NULL, grade VARCHAR(20) NOT NULL DEFAULT 'member',
    personal_activity INT NOT NULL DEFAULT 0, daily_checkin TINYINT NOT NULL DEFAULT 0,
    FOREIGN KEY (squad_id) REFERENCES squads(id) ON DELETE CASCADE
) ENGINE=InnoDB;
CREATE TABLE squad_invitations (
    id INT AUTO_INCREMENT PRIMARY KEY, squad_id INT NOT NULL, inviter_identifier VARCHAR(50) NOT NULL,
    invited_identifier VARCHAR(50) NOT NULL, status ENUM('pending','accepted','declined') DEFAULT 'pending',
    `timestamp` TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;
CREATE TABLE squad_shop (
    id INT AUTO_INCREMENT PRIMARY KEY, identifier VARCHAR(50) NOT NULL,
    item_id INT NOT NULL, count INT NOT NULL, date DATE NOT NULL
) ENGINE=InnoDB;
CREATE TABLE jonathan_squad_shop (
    id INT AUTO_INCREMENT PRIMARY KEY, identifier VARCHAR(50) NOT NULL,
    date DATE NOT NULL, item_list TEXT NOT NULL, refresh_count INT NOT NULL DEFAULT 0
) ENGINE=InnoDB;

INSERT INTO squads (squad_name, leader_identifier, group_activity) VALUES ('Legacy', 'leader', 350);
INSERT INTO squad_members (squad_id, identifier, name, grade, personal_activity, daily_checkin)
    VALUES (1, 'leader', 'A', 'leader', 75, 1), (1, 'second', 'B', 'member', 80, 1),
           (1, 'third', 'C', 'member', 90, 1), (1, 'third', 'D', 'member', 5, 0);
INSERT INTO squad_shop (identifier, item_id, count, date) VALUES ('leader', 100, 4, '2025-01-01');
INSERT INTO jonathan_squad_shop (identifier, date, item_list, refresh_count)
    VALUES ('leader', '2025-01-01', '[100]', 2);
