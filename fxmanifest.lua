fx_version 'cerulean'
games {'rdr3'}
lua54 'yes'

rdr3_warning 'I acknowledge that this is a prerelease build of RedM, and I am aware my resources *will* become incompatible once RedM ships.'

name 'ez_donations'
author 'Rayaan Uddin'
version '2.0.0'
description 'Bright Falls donations: Tebex purchases redeemed in game, tier subscriptions and the priority connection queue'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
}

jo_libs {
    'callback',
    'notification',
}

shared_scripts {
    '@jo_libs/init.lua',
    'shared/config.lua',
    'shared/lang.lua',
}

client_scripts {
    'client/main.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/config.lua',
    'server/framework.lua',
    'server/database.lua',
    'server/actions.lua',
    'server/accounts.lua',
    'server/subscriptions.lua',
    'server/letters.lua',
    'server/redeem.lua',
    'server/queue.lua',
}

dependencies {
    'ez_bridge',
    'jo_libs',
    'vorp_core',
    'vorp_inventory',
    'oxmysql',
}
