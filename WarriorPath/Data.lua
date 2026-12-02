-- WarriorPath: static data for WoW Forever (dungeons, XP per level)
--
-- Sources (checked 2026-12-01):
--  * Zone level ranges: Forever's in-game Looking For Group ranges, as listed on warcraft.wiki.gg/wiki/WoW_Forever.
--    Winterspring's range was cut off there; 55-60 comes from wow.gg's Forever Alliance route.
--  * Alliance hubs: wow.gg "Where to Level as Alliance in WoW: Forever".
--  * Dungeon ranges: Forever LFG ranges (warcraft.wiki.gg). Entrances: QuestieDB Forever dungeon table;
--    Alcaz Prison entrance 75.3, 14.1 from conquestcapped.com; Blackmaw Hold / Shaper's Terrace have no
--    published coordinates, so the arrow only takes you to the zone.
--  * Dungeon quest prep notes: gfinityesports.com (Sunken Temple, Blackmaw Hold), method.gg (Alcaz Prison),
--    warcraft.wiki.gg (Zul'Farrak mallet; Forever item unchanged from Classic per metaforge.app),
--  * XP per level: Forever table from warcrafttavern.com/forever/guides/experience and metabot.gg/en/wow-forever/xp-table
--    (both agree); your live UnitXPMax always overrides it for your current level.
-- Live quest data (your quest log + QuestieDB) always wins.
local _, WP = ...

local function M(areaId) return WP.AreaToUiMap[areaId] end

-- Zones live in Zones/<Faction>/ (one file per zone section; see Zones/Zones.lua).

-- Dungeons. areaIds are the quest-category (zoneOrSort) IDs QuestieDB uses for that dungeon's quests;
-- names are also matched against the game's area names, which covers Forever's new dungeons.
WP.Dungeons = {
  { name = "Zul'Farrak",           min = 44, max = 54, areaIds = { 1176, 978 }, entrance = { 440, 38.7, 20.1 },
    prep = "Gahz'rilla (optional boss, for 'Gahz'rilla') needs the Mallet of Zul'Farrak: Sacred Mallet from Qiaga the Keeper (Altar of Zul, Hinterlands), then use it at the altar on top of Jintha'Alor. Both elite areas." },
  { name = "Maraudon",             min = 46, max = 55, areaIds = { 2100, 10000 }, entrance = { 405, 29.1, 62.5 } },
  { name = "Alcaz Prison",         min = 48, max = 53, areaIds = { 2079 }, match = { "Alcaz" }, entrance = { 15, 75.3, 14.1 },
    prep = "Start: 'Our Man in Theramore' from Master Mathias Shaw (Stormwind) -> Sully McCleary (Dustwallow) for 'The Secret Prison' + 'A Bit of Wet Work'. 'The Dragon's Journal' from Archmage Lan'dalock in Dalaran (lvl 46). Final boss is 51.",
    route = "Boat Menethil -> Theramore, go north and swim to Alcaz Island; entrance is in the keep's basement." },
  { name = "Sunken Temple",        min = 50, max = 60, areaIds = { 1477, 1417 }, match = { "Atal'Hakkar", "Sunken Temple" }, entrance = { 8, 69.9, 53.5 },
    prep = "Alliance: 'Into The Temple of Atal'Hakkar' (Brohann Caskbelly, Stormwind Dwarven District 64,21), 'Haze of Evil' (Gregan Brewspewer, Feralas 45,25). Neutral: 'Jammal'an the Prophet' (Atal'ai Exile, Hinterlands 33,75), 'The God Hakkar' (Yeh'kinya, Steamwheedle Port, Tanaris), 'Into the Depths' + 'Secret of the Circle' (Marvon Rivetseeker, Tanaris 52,45)." },
  { name = "Blackrock Depths",     min = 52, max = 60, areaIds = { 1584, 1585 }, entrance = { 51, 34.8, 85.3 }, },
  { name = "Dire Maul East",       min = 54, max = 60, areaIds = { 2557, 10026, 10027 }, entrance = { 357, 64.8, 30.2 } },
  { name = "Lower Blackrock Spire", min = 55, max = 60, areaIds = { 1583, 10003, 10004, 10005, 10006 }, entrance = { 51, 34.8, 85.3 } },
  { name = "Blackmaw Hold",        min = 55, max = 60, areaIds = { 1216 }, match = { "Blackmaw" }, entrance = { 16 },
    prep = "'Blackmaw Magic' (Archmage Timear, Dalaran, lvl 52). 'Get to the Roots of It' (Commander Truesong, Azshara; needs 'Beneath Nordrassil'). In Azshara: 'The Twin Bears' + 'Blackmaw Reclamation' (Ursolan, need Neutral with Timbermaw), 'Claws That Rend, Tusks that Gore' (Ogtinc), 'Blackmaw Pouches' (Ekkal, Ruins of Eldarath, lvl 55).",
    route = "Behind the Furbolg Gate in northern Azshara (no exact coordinates published yet)." },
  { name = "Dire Maul West",       min = 56, max = 60, areaIds = { 10023, 10024, 10025 }, entrance = { 357, 60.3, 30.2 } },
  { name = "Dire Maul North",      min = 56, max = 60, areaIds = { 10022 }, entrance = { 357, 62.5, 24.9 } },
  { name = "Shaper's Terrace",     min = 58, max = 60, areaIds = { 16985 }, match = { "Shaper" }, entrance = { 490 },
    route = "Northern Un'Goro Crater (no exact coordinates published yet)." },
  { name = "Scholomance",          min = 58, max = 60, areaIds = { 2057, 10011, 10012, 10013 }, entrance = { 28, 69.7, 73.2 } },
  { name = "Stratholme",           min = 58, max = 60, areaIds = { 2017 }, entrance = { 139, 26.52, 10.36 } },
  { name = "Upper Blackrock Spire", min = 59, max = 60, areaIds = { 10007 }, entrance = { 51, 34.8, 85.3 } },
}
WP.DungeonByArea = {}
for _, d in ipairs(WP.Dungeons) do
  for _, a in ipairs(d.areaIds) do WP.DungeonByArea[a] = d end
  if d.entrance then
    d.entranceMap = M(d.entrance[1])
    if d.entrance[2] then d.entranceX, d.entranceY = d.entrance[2] / 100, d.entrance[3] / 100 end
  end
end

-- Find a dungeon by an area id or the game's name for it.
function WP.DungeonForArea(areaId)
  if not areaId then return end
  local d = WP.DungeonByArea[areaId]
  if d then return d end
  local name = C_Map.GetAreaInfo and C_Map.GetAreaInfo(areaId)
  if not name then return end
  for _, dd in ipairs(WP.Dungeons) do
    if name == dd.name then return dd end
    for _, frag in ipairs(dd.match or {}) do
      if name:find(frag, 1, true) then return dd end
    end
  end
end



-- XP needed to go from level L to L+1 in WoW Forever, levels 1-59 (warcrafttavern.com and metabot.gg agree;
-- metabot cites client 1.60.1.71037). Your live UnitXPMax always overrides it for your current level.
WP.XPToLevel = {
  [1] = 400, [2] = 900, [3] = 1400, [4] = 2100, [5] = 2800, [6] = 3600, [7] = 4500, [8] = 5400, [9] = 6500,
  [10] = 7600, [11] = 8800, [12] = 10100, [13] = 11400, [14] = 12900, [15] = 14400, [16] = 16000, [17] = 17700,
  [18] = 19400, [19] = 21300, [20] = 23200, [21] = 25200, [22] = 27300, [23] = 29400, [24] = 31700, [25] = 34000,
  [26] = 36400, [27] = 38900, [28] = 41400, [29] = 44300, [30] = 47400, [31] = 50800, [32] = 54500, [33] = 58600,
  [34] = 62800, [35] = 67100, [36] = 71600, [37] = 76100, [38] = 80800, [39] = 85700, [40] = 90700, [41] = 95800,
  [42] = 101000, [43] = 106300, [44] = 111800, [45] = 117500, [46] = 123200,
  [47] = 129100, [48] = 135100, [49] = 141200, [50] = 147500, [51] = 153900,
  [52] = 160400, [53] = 167100, [54] = 173900, [55] = 180800, [56] = 187900, [57] = 195000, [58] = 202300, [59] = 209800,
}
