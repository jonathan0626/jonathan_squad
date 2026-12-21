fx_version 'cerulean'
game 'gta5'

author 'jonathan0626'
description 'Squad HQ | ESX squads, daily objectives, leaderboards and rewards'
version '2.0.0'

dependencies { 'es_extended', 'oxmysql' }
shared_scripts { '@es_extended/imports.lua', 'config.lua' }
client_script 'client/client.lua'
server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/schema.lua',
    'server/squads.lua',
    'server/shop.lua',
    'server/server.lua',
}

ui_page 'html/index.html'
nui_callback_strict_mode 'true'
files {
    'html/index.html',
    'html/style.css',
    'html/script.js',
    'html/falcon.png',
}
