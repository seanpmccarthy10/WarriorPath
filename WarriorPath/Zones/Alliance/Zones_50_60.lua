-- Alliance: zones for levels 50-60 (the warrior 50-60 work from WarriorPath 1.9.0, unchanged).
-- Level ranges: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever). Winterspring's range
-- was cut off there; 55-60 comes from wow.gg's Forever Alliance route. Hubs: wow.gg "Where to Level as
-- Alliance in WoW: Forever". No route band: these are chosen by the XP waiting in each.
local _, WP = ...

WP.AddZone({ faction = "Alliance", area = 16591, name = "Riverglades",         min = 33, max = 54, hub = "Farholde",       note = "Forever zone. Alliance hub Farholde Keep; Powderfuse Port has neutral quests." })
WP.AddZone({ faction = "Alliance", area = 47,    name = "The Hinterlands",     min = 38, max = 54, hub = "Aerie Peak" })
WP.AddZone({ faction = "Alliance", area = 440,   name = "Tanaris",             min = 38, max = 54, hub = "Gadgetzan" })
WP.AddZone({ faction = "Alliance", area = 357,   name = "Feralas",             min = 38, max = 54, hub = "Feathermoon" })
WP.AddZone({ faction = "Alliance", area = 51,    name = "Searing Gorge",       min = 43, max = 60, hub = "Thorium Point" })
WP.AddZone({ faction = "Alliance", area = 4,     name = "Blasted Lands",       min = 43, max = 60, hub = "Nethergarde" })
WP.AddZone({ faction = "Alliance", area = 16,    name = "Azshara",             min = 43, max = 60, hub = "Talrendis" })
WP.AddZone({ faction = "Alliance", area = 490,   name = "Un'Goro Crater",      min = 45, max = 60, hub = "Marshal's Refuge", note = "Enter from Tanaris; grab the Marshal's Refuge flight path first." })
WP.AddZone({ faction = "Alliance", area = 361,   name = "Felwood",             min = 46, max = 60, hub = "Talonbranch", note = "Start at Emerald Sanctuary and work north; the north tunnel leads to Winterspring." })
WP.AddZone({ faction = "Alliance", area = 28,    name = "Western Plaguelands", min = 48, max = 60, hub = "Chillwind" })
WP.AddZone({ faction = "Alliance", area = 46,    name = "Burning Steppes",     min = 48, max = 60, hub = "Morgan's Vigil" })
WP.AddZone({ faction = "Alliance", area = 1377,  name = "Silithus",            min = 53, max = 60, hub = "Cenarion Hold" })
WP.AddZone({ faction = "Alliance", area = 139,   name = "Eastern Plaguelands", min = 53, max = 63, hub = "Light's Hope" })
WP.AddZone({ faction = "Alliance", area = 618,   name = "Winterspring",        min = 55, max = 60, hub = "Everlook" })
