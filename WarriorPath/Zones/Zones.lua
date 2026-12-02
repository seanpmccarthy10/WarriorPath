-- WarriorPath: zone sections.
--
-- Each file in Zones/<Faction>/ registers one zone section with WP.AddZone. A section holds zone-level
-- facts only; which quests to do there, and in what order, is worked out live from your quest log and
-- QuestieDB, under the same rules as everywhere else.
--
-- Fields:
--   area     QuestieDB/game area ID of the zone (required)
--   name     zone name (required)
--   faction  "Alliance" / "Horde"; sections for the other faction are ignored
--   min,max  the zone's level range from Forever's in-game Looking For Group tool (game data).
--            Quests there count toward zone choice only while you're inside this range.
--   band     { from, to } the guide route's level band for this section (a route choice, not game data):
--            the route sends you here from level `from` until level `to`. Sections without a band
--            (e.g. 50-60) are chosen purely by the XP waiting there.
--   hub      name fragment of the zone's flight master; nil if the zone has none
--   next     name of the section the route moves on to at `to`
--   note     shown with the zone
--
-- Route rule (stated openly): if the route has a section for your level and it has worthwhile quests
-- waiting, it is the zone the guide sends you to. When you reach the band's top level, the guide sends
-- you on to the next section as soon as the quests in your log are done; quests on the way are still
-- fitted in by the on-the-way logic. With no route section for your level, zones are ranked by XP waiting.
local _, WP = ...

WP.Zones = WP.Zones or {}
WP.Route = WP.Route or {}

local function playerFaction()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  return f
end

function WP.AddZone(z)
  assert(z.area and z.name and z.min and z.max, "zone section needs area, name, min, max")
  z.map = WP.AreaToUiMap[z.area]
  table.insert(WP.Zones, z)
  if z.band then
    table.insert(WP.Route, z)
    table.sort(WP.Route, function(a, b) return a.band[1] < b.band[1] end)
  end
  return z
end

-- Called once the player's faction is known: drops the other faction's sections.
function WP.FilterZonesForFaction()
  local f = playerFaction()
  if not f or f == "Neutral" then return end
  local function keep(z) return not z.faction or z.faction == f end
  for _, list in ipairs({ WP.Zones, WP.Route }) do
    for i = #list, 1, -1 do if not keep(list[i]) then table.remove(list, i) end end
  end
end

-- The route section for a level: band.from <= lvl < band.to
function WP.RouteSectionFor(lvl)
  for _, z in ipairs(WP.Route) do
    if lvl >= z.band[1] and lvl < z.band[2] then return z end
  end
end

-- The route section whose zone is this map (nil if the map isn't a route section)
function WP.RouteSectionByMap(map)
  if not map then return end
  for _, z in ipairs(WP.Route) do if z.map == map then return z end end
end
