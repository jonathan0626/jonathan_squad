Config = {
    OpenUICommand = 'squad',
    EnableESCToClose = true,
    AdminGroup = 'admin',
    AllowSetAnnouncement = true,
    AllowCustomSquadName = true,

    -- Check-ins and the personal shop share the same server-local day.
    ShopRefreshHour = 0,
    DailyCheckInReward = 10,
    DailyTask = { requiredCheckInPlayers = 3, groupReward = 50 },

    -- Cumulative team activity. Level 1 is the starting level.
    SquadLevels = {
        [1] = { needed = 0 },
        [2] = { needed = 300 },
        [3] = { needed = 600 },
        [4] = { needed = 1000 },
    },

    -- Replace itemName with the matching inventory key on your server.
    ShopItems = {
        [100] = {
            name = '背包容量擴充套件', desc = '擴充背包容量',
            price = 20, dailyLimit = 5, itemName = 'bag_upgrade', icon = 'bag', requireLevel = 1,
        },
        [101] = {
            name = '隨身寶馬重機', desc = '隨身攜帶的重型機車',
            price = 20, dailyLimit = 5, itemName = 'bmw_item', icon = 'bike', requireLevel = 2,
        },
    },
    ShopLevels = {
        [1] = { items = { 100 }, dailyShowCount = 3 },
        [2] = { items = { 100, 101 }, dailyShowCount = 3 },
        [3] = { items = { 100, 101 }, dailyShowCount = 4 },
        [4] = { items = { 100, 101 }, dailyShowCount = 5 },
    },
    ShopRefreshCosts = { 10, 20, 30 },
    MaxShopRefreshTimes = 3,
}
