-- WarriorPath: zone sections.
--
-- Each file in Zones/<Faction>/ registers one zone with WP.AddZone. A section holds zone-level facts only;
-- which quests to do, and in what order, is worked out live from your quest log and QuestieDB.
--
-- Fields:
--   area     QuestieDB/game area ID of the zone (required)
--   name     zone name (required)
--   faction  "Alliance" / "Horde"; zones for the other faction are ignored
--   min,max  the zone's level range from Forever's in-game Looking For Group tool (game data)
--   hub      name fragment of the zone's flight master; nil if the zone has none
--   note     shown with the zone
--
-- Zone pool (how zones are chosen): every zone whose level range includes your level is in play, and its
-- quests compete with each other by XP against the real cost of doing them from where you are (travel
-- included). Nothing depends on your race or starting zone: a dwarf who starts in Elwynn gets Elwynn's
-- quests, because they're the ones nearby. Quests that send you to another zone are followed there.
-- You can lock a zone with /wpath zone <name>; the guide then stays there until you unlock it.
local _, WP = ...

WP.Zones = WP.Zones or {}

function WP.AddZone(z)
  assert(z.area and z.name and z.min and z.max, "zone section needs area, name, min, max")
  z.map = WP.AreaToUiMap[z.area]
  table.insert(WP.Zones, z)
  return z
end

-- Called once the player's faction is known: drops the other faction's zones.
function WP.FilterZonesForFaction()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  if not f or f == "Neutral" then return end
  for i = #WP.Zones, 1, -1 do
    local z = WP.Zones[i]
    if z.faction and z.faction ~= f then table.remove(WP.Zones, i) end
  end
end

-- Zones whose level range includes lvl
function WP.ZonePool(lvl)
  local out = {}
  for _, z in ipairs(WP.Zones) do
    if z.map and lvl >= z.min and lvl <= z.max then out[#out + 1] = z end
  end
  return out
end

function WP.ZoneByName(fragment)
  if not fragment or fragment == "" then return end
  local f = fragment:lower()
  for _, z in ipairs(WP.Zones) do if z.name:lower() == f then return z end end
  for _, z in ipairs(WP.Zones) do if z.name:lower():find(f, 1, true) then return z end end
end

function WP.ZoneByMap(map)
  if not map then return end
  for _, z in ipairs(WP.Zones) do if z.map == map then return z end end
end

-- Your zone lock (per character), or nil
function WP.LockedZone()
  local name = WarriorPathCharDB and WarriorPathCharDB.zoneLock
  return name and WP.ZoneByName(name)
end

function WP.SetZoneLock(z)
  WarriorPathCharDB.zoneLock = z and z.name or nil
end
