-- WarriorPath: getting you to the right zone.
-- Learns your flight paths every time you open a flight master's map, then plans:
-- hearthstone (if it helps) -> flight -> boat (Menethil <-> Theramore) -> flight -> ride.
local _, WP = ...
local T = {}
WP.Travel = T

local HEARTH_ITEM = 6948
local function flights()
  WarriorPathCharDB.flights = WarriorPathCharDB.flights or {}
  return WarriorPathCharDB.flights
end

local function shortName(n) return n and n:match("^([^,]+)") or n end

---------------------------------------------------------------------------
-- Learn flight paths
---------------------------------------------------------------------------
-- Each time you open a flight master's map, the game lists the flight paths you know on that continent.
-- That list replaces what WarriorPath had for the continent, so it never keeps one you don't have.
WP.On("TAXIMAP_OPENED", function()
  local mapID = GetTaxiMapID and GetTaxiMapID()
  if not (mapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes) then return end
  local ok, nodes = pcall(C_TaxiMap.GetAllTaxiNodes, mapID)
  if not ok or type(nodes) ~= "table" then return end
  local unreachable = Enum and Enum.FlightPathState and Enum.FlightPathState.Unreachable or 2
  local known = flights()
  local fresh, cont0 = {}, nil
  for _, node in ipairs(nodes) do
    if node.state ~= unreachable and node.position and node.name then
      local x, y = node.position:GetXY()
      local cont, wx, wy = WP.WorldPos(mapID, x, y)
      if cont then
        cont0 = cont
        fresh[node.nodeID or node.name] = { name = node.name, cont = cont, wx = wx, wy = wy, map = mapID, x = x, y = y }
      end
    end
  end
  if not cont0 then return end
  for k, f in pairs(known) do if f.cont == cont0 then known[k] = nil end end
  local n = 0
  for k, f in pairs(fresh) do known[k] = f; n = n + 1 end
  WP.Debug("flight paths on this continent: %d", n)
  WP.RequestRefresh(0.2)
end)

function T.List()
  local out = {}
  for _, f in pairs(flights()) do out[#out + 1] = f end
  table.sort(out, function(a, b) if a.cont ~= b.cont then return a.cont < b.cont end return a.name < b.name end)
  return out
end

function T.KnownCount()
  local c = 0
  for _ in pairs(flights()) do c = c + 1 end
  return c
end

local function nearestKnown(cont, wx, wy, nameFilter)
  local best, bestD
  for _, f in pairs(flights()) do
    if f.cont == cont and (not nameFilter or f.name:find(nameFilter, 1, true)) then
      local d = math.sqrt((f.wx - wx) ^ 2 + (f.wy - wy) ^ 2)
      if not bestD or d < bestD then best, bestD = f, d end
    end
  end
  return best, bestD
end

local function knownNamed(fragment)
  if not fragment then return nil end
  for _, f in pairs(flights()) do if f.name:find(fragment, 1, true) then return f end end
end

-- Nearest flight master you actually have (from your learned list). If you haven't opened a flight map
-- on this continent yet, falls back to the nearest one the game shows, marked as not confirmed.
function T.LocalFlightMaster()
  local map, _, _, pc, wx, wy = WP.PlayerPos()
  if not (pc and wx) then return end
  local best, bestD
  for _, f in pairs(flights()) do
    if f.cont == pc and f.map and f.x then
      local d = math.sqrt((f.wx - wx) ^ 2 + (f.wy - wy) ^ 2)
      if not bestD or d < bestD then best, bestD = { map = f.map, x = f.x, y = f.y, label = shortName(f.name) .. " flight master" }, d end
    end
  end
  if best then return best end
  local zone = map and WP.ZoneOf(map)
  if not (zone and C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap) then return end
  local ok, nodes = pcall(C_TaxiMap.GetTaxiNodesForMap, zone)
  if not ok or type(nodes) ~= "table" then return end
  for _, n in ipairs(nodes) do
    local horde = Enum and Enum.FlightPathFaction and n.faction == Enum.FlightPathFaction.Horde
    if n.position and not horde then
      local x, y = n.position:GetXY()
      local c, nx, ny = WP.WorldPos(zone, x, y)
      if c and c == pc then
        local d = math.sqrt((nx - wx) ^ 2 + (ny - wy) ^ 2)
        if not bestD or d < bestD then
          best, bestD = { map = zone, x = x, y = y, label = shortName(n.name) .. " flight master (open its map so I know if you have it)" }, d
        end
      end
    end
  end
  return best
end

-- Flight paths the game lists for a zone that are really in that zone (the list can include neighbours)
local function zoneNodes(zoneMap)
  local out = {}
  if not (zoneMap and C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap) then return out end
  local ok, nodes = pcall(C_TaxiMap.GetTaxiNodesForMap, zoneMap)
  if not ok or type(nodes) ~= "table" then return out end
  local zoneName = WP.MapName(zoneMap)
  for _, n in ipairs(nodes) do
    local horde = Enum and Enum.FlightPathFaction and n.faction == Enum.FlightPathFaction.Horde
    if n.name and n.position and not horde then
      local x, y = n.position:GetXY()
      local inside = x >= 0 and x <= 1 and y >= 0 and y <= 1
      local suffix = n.name:match(",%s*(.+)$")
      if inside and (not suffix or suffix == zoneName) then out[#out + 1] = n end
    end
  end
  return out
end
T.ZoneNodes = zoneNodes

-- Flight paths on your continent you haven't learned (Alliance/neutral), with map positions.
-- Asking the game for every zone's flight paths is slow (up to ~40 ms), and the answer only changes when
-- you learn a flight path, so it's kept per continent until the number of flight paths you know changes.
local unlearnedCache = {}
function T.UnlearnedNodes()
  local out, seen = {}, {}
  local map, _, _, pc = WP.PlayerPos()
  if not (map and pc) or not (C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap) then return out end
  local haveHere = false
  local known = 0
  for _, f in pairs(flights()) do
    known = known + 1
    if f.cont == pc then haveHere = true end
  end
  if not haveHere then return out end -- open a flight map on this continent first
  local key = pc .. ":" .. known
  if unlearnedCache[key] then return unlearnedCache[key] end
  local function addFrom(m, nodes)
    for _, n in ipairs(nodes) do
      WP.MaybeYield()
      local name = shortName(n.name)
      local horde = Enum and Enum.FlightPathFaction and n.faction == Enum.FlightPathFaction.Horde
      if name and n.position and not horde and not seen[name] and not knownNamed(name) then
        local x, y = n.position:GetXY()
        if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
          local c, wx, wy = WP.WorldPos(m, x, y)
          if c == pc then
            seen[name] = true
            out[#out + 1] = { name = name, point = { map = m, x = x, y = y, label = name .. " flight master" }, cont = c, wx = wx, wy = wy }
          end
        end
      end
    end
  end
  local cont = WP.ContinentOf(map)
  if cont then
    local ok, nodes = pcall(C_TaxiMap.GetTaxiNodesForMap, cont)
    if ok and type(nodes) == "table" then addFrom(cont, nodes) end
  end
  local maps = { [WP.ZoneOf(map) or map] = true }
  for _, z in ipairs(WP.Zones or {}) do if z.map then maps[z.map] = true end end
  for m in pairs(maps) do
    WP.MaybeYield()
    addFrom(m, zoneNodes(m))
  end
  unlearnedCache = { [key] = out }
  return out
end

-- Riding (yards) to a destination from where you are, using the same fly-or-ride rule as the directions:
-- fly when the nearest flight path to it is 300+ yd closer than riding straight there and that's over 1000 yd.
local function rideYards(cont, sx, sy, tx, ty, extraNode)
  local dDirect = math.sqrt((sx - tx) ^ 2 + (sy - ty) ^ 2)
  local _, dKnown = nearestKnown(cont, tx, ty)
  local best = dKnown
  if extraNode then
    local dN = math.sqrt((extraNode.wx - tx) ^ 2 + (extraNode.wy - ty) ^ 2)
    if not best or dN < best then best = dN end
  end
  if best and (best + 300) < dDirect and dDirect > 1000 then return best end
  return dDirect
end

---------------------------------------------------------------------------
-- Flight times
---------------------------------------------------------------------------
-- Two sources, your own first:
--  1) Flights you take: every flight is timed from take-off to landing and kept per route. The latest
--     timing of a route is used (the game's path can change as you learn new flight paths).
--  2) WP.FlightTimes, an optional table { start, end, seconds, "stops on the way" } per continent that a
--     separate addon can fill in (WarriorPath ships without one).
-- Times are stored without Frequent Flier and adjusted for it when used.
-- The Frequent Flier perk makes flights 20% faster (spell 1225490).
local function frequentFlier() return IsPlayerSpell and IsPlayerSpell(1225490) end

local function timedFlights()
  WarriorPathDB.flightTimed = WarriorPathDB.flightTimed or {}
  return WarriorPathDB.flightTimed
end

-- The flight you just booked: origin = the flight master you're at, destination = the slot you picked
local pending, airborne
local function nodeForSlot(slot)
  local mapID = GetTaxiMapID and GetTaxiMapID()
  local from, to
  if mapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes then
    local ok, nodes = pcall(C_TaxiMap.GetAllTaxiNodes, mapID)
    local current = Enum and Enum.FlightPathState and Enum.FlightPathState.Current or 0
    if ok and type(nodes) == "table" then
      for _, n in ipairs(nodes) do
        if n.state == current then from = n end
        if n.slotIndex == slot then to = n end
      end
    end
  end
  local cont = from and from.position and WP.WorldPos(mapID, from.position:GetXY())
  return from and from.name, to and to.name, cont
end

if hooksecurefunc and TakeTaxiNode then
  hooksecurefunc("TakeTaxiNode", function(slot)
    local from, to, cont = nodeForSlot(slot)
    if from and to and cont then pending = { from = shortName(from), to = shortName(to), cont = cont, ff = frequentFlier() } end
  end)
end

local function onTaxi() return UnitOnTaxi and UnitOnTaxi("player") end
WP.On("PLAYER_CONTROL_LOST", function()
  C_Timer.After(0.5, function()
    if pending and onTaxi() then airborne, pending = pending, nil; airborne.start = GetTime() end
  end)
end)
WP.On("PLAYER_CONTROL_GAINED", function()
  if not airborne or onTaxi() then return end
  local f = airborne
  airborne = nil
  local secs = GetTime() - f.start
  if secs < 10 or secs > 3600 then return end -- not a normal flight (cancelled, disconnected...)
  local base = f.ff and secs * 1.2 or secs
  local t = timedFlights()
  t[f.cont] = t[f.cont] or {}
  local key = f.from .. "|" .. f.to
  local rec = t[f.cont][key] or { n = 0 }
  rec.base, rec.n, rec.at = base, rec.n + 1, time and time() or 0
  t[f.cont][key] = rec
  WP.Print("timed your flight %s -> %s: %d:%02d.", f.from, f.to, math.floor(secs / 60), math.floor(secs % 60))
end)
-- a /reload or logout in the air loses the take-off time: that flight isn't timed
WP.On("PLAYER_ENTERING_WORLD", function() if airborne and not airborne.start then airborne = nil end end)

function T.TimedCount()
  local n = 0
  for _, routes in pairs(timedFlights()) do for _ in pairs(routes) do n = n + 1 end end
  return n
end

-- Seconds to fly between two flight paths you have, or nil. Your own timing of the route wins. Of the
-- routes in a WP.FlightTimes table, only those whose
-- every stop is a flight path you have can be flown; flights go at one speed, so the game's shortest path
-- is the quickest of those.
function T.FlightSeconds(cont, from, to)
  if not (from and to) or from == to then return nil end
  local mine = timedFlights()[cont]
  mine = mine and mine[from .. "|" .. to]
  if mine and mine.base then return frequentFlier() and mine.base / 1.2 or mine.base, "timed" end
  local list = WP.FlightTimes and WP.FlightTimes[cont]
  if not list then return nil end
  local best
  for _, r in ipairs(list) do
    if r[1] == from and r[2] == to and (not best or r[3] < best) then
      local ok = true
      for stop in (r[4] or ""):gmatch("[^,]+") do
        if not knownNamed(stop:match("^%s*(.-)%s*$")) then ok = false break end
      end
      if ok then best = r[3] end
    end
  end
  if best and frequentFlier() then best = best / 1.2 end
  return best
end

-- Seconds to get from a to b on one continent, the way the directions would go: ride, or ride to your nearest
-- flight path, fly, and ride from the landing. nil when a flight on the way hasn't been timed yet.
function T.HopSeconds(a, b, speed)
  if not (a and b and speed and speed > 0) then return nil end
  local ca, ax, ay = WP.WorldPos(a.map, a.x, a.y)
  local cb, bx, by = WP.WorldPos(b.map, b.x, b.y)
  if not (ca and cb) or ca ~= cb then return nil end
  local dDirect = math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
  local destNode, dDest = nearestKnown(cb, bx, by)
  if not (destNode and (dDest + 300) < dDirect and dDirect > 1000) then return dDirect / speed, "ride" end
  local fromNode, dFrom = nearestKnown(ca, ax, ay)
  if not fromNode then return dDirect / speed, "ride" end
  if fromNode.name == destNode.name then return dDirect / speed, "ride" end
  local fly = T.FlightSeconds(cb, shortName(fromNode.name), shortName(destNode.name))
  if not fly then return nil, "flight not timed yet" end
  return dFrom / speed + fly + dDest / speed, "fly"
end

-- Riding a new flight path would save on the given destinations (from where you are now); count of those it helps
function T.RideSaved(node, here, dests)
  local hc, hx, hy = WP.WorldPos(here.map, here.x, here.y)
  if not hc or hc ~= node.cont then return nil end
  local saved, used = 0, 0
  for _, d in ipairs(dests) do
    local c, tx, ty = WP.WorldPos(d.map, d.x, d.y)
    if c == hc then
      local s = rideYards(hc, hx, hy, tx, ty) - rideYards(hc, hx, hy, tx, ty, node)
      if s > 0 then saved, used = saved + s, used + 1 end
    end
  end
  if used == 0 then return nil end
  return saved, used
end

local function hearthReady()
  local start, dur
  if C_Container and C_Container.GetItemCooldown then start, dur = C_Container.GetItemCooldown(HEARTH_ITEM)
  elseif GetItemCooldown then start, dur = GetItemCooldown(HEARTH_ITEM) end
  if not WP.Usable(start) then return false end
  local count = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(HEARTH_ITEM)) or (GetItemCount and GetItemCount(HEARTH_ITEM)) or 0
  return count > 0 and (start == 0 or (start + dur - GetTime()) < 30)
end

---------------------------------------------------------------------------
-- Plan a route to a point (usually a zone's hub). Returns lines[] and the first arrow point.
---------------------------------------------------------------------------
function T.Route(target, zoneName, hubName)
  local lines = {}
  local _, _, _, pc, px, py = WP.PlayerPos()
  local tc, tx, ty = WP.WorldPos(target.map, target.x, target.y)
  if not (tc and pc) then return { "Head to " .. (zoneName or "the zone") .. "." }, target end
  local speed = WP.Value.Speed() -- nil until learned
  local function howFar(d)
    if speed then return ("~%d min"):format(math.max(1, math.floor(d / speed / 60 + 0.5))) end
    return ("%d yd"):format(d)
  end
  local first

  -- 1) Hearthstone, if it lands you closer (same continent as the target)
  local bind = GetBindLocation and GetBindLocation()
  local bindNode = bind and knownNamed(bind)
  local startC, sx, sy = pc, px, py
  if bindNode and hearthReady() and bindNode.cont == tc then
    local dHearth = math.sqrt((bindNode.wx - tx) ^ 2 + (bindNode.wy - ty) ^ 2)
    local dNow = (pc == tc) and math.sqrt((px - tx) ^ 2 + (py - ty) ^ 2) or math.huge
    if dHearth < dNow * 0.6 then
      lines[#lines + 1] = "Hearth to " .. bind .. "."
      startC, sx, sy = bindNode.cont, bindNode.wx, bindNode.wy
    end
  end

  -- 2) Boat if you're on the other continent (real dock positions; your own trip times when known)
  local boatFirst
  if startC ~= tc then
    local m, mx, my = WP.PlayerPos()
    local fromPt = (startC == pc and m and mx) and { map = m, x = mx, y = my } or nil
    local b = fromPt and WP.Boats.Best(fromPt, target)
    if b then
      local _, dx, dy = WP.WorldPos(b.from.map, b.from.x, b.from.y)
      local nearFrom = dx and nearestKnown(startC, dx, dy)
      if b.yardsIn > 1000 and nearFrom then
        lines[#lines + 1] = ("Fly to %s, then go to the %s dock."):format(shortName(nearFrom.name), WP.Boats.DOCKS[b.a].name)
      else
        boatFirst = b.from
      end
      lines[#lines + 1] = b.text .. (b.secs and (" (your trips: ~%d min)"):format(math.max(1, math.floor(b.secs / 60 + 0.5))) or "")
      local _, ax, ay = WP.WorldPos(b.to.map, b.to.x, b.to.y)
      startC, sx, sy = tc, ax, ay
    else
      local opts = WP.Boats.OptionsText(startC, tc)
      lines[#lines + 1] = "Take a boat to the other continent" .. (opts ~= "" and (": " .. opts) or "") .. "."
      startC = tc; sx, sy = nil, nil
    end
  end

  -- 3) Flight on the target continent
  local destNode, dDest = nearestKnown(tc, tx, ty)
  local dDirect = sx and math.sqrt((sx - tx) ^ 2 + (sy - ty) ^ 2) or math.huge
  if T.KnownCount() == 0 then
    lines[#lines + 1] = "Open any flight master's map once so I can learn your flight paths."
    lines[#lines + 1] = "Then head for " .. (hubName or zoneName or "the zone") .. "." 
  elseif destNode and (dDest + 300) < dDirect and dDirect > 1000 then
    local from = sx and nearestKnown(startC, sx, sy)
    if not (from and from.name == destNode.name) then
      lines[#lines + 1] = "Fly to " .. shortName(destNode.name) .. "." 
    end
    if dDest > 500 then
      lines[#lines + 1] = ("Ride to %s (%s)."):format(target.label or hubName or zoneName or "the zone", howFar(dDest))
    end
  elseif dDirect < math.huge then
    lines[#lines + 1] = ("Ride to %s (%s)."):format(target.label or hubName or zoneName or "the zone", howFar(dDirect))
  else
    lines[#lines + 1] = ("Head to %s."):format(target.label or hubName or zoneName or "the zone")
  end
  -- flight paths in that zone you haven't learned yet (only once your list for that continent is known)
  if T.KnownCount() > 0 and target.map then
    for _, n in ipairs(zoneNodes(WP.ZoneOf(target.map) or target.map)) do
      if not knownNamed(shortName(n.name)) then
        lines[#lines + 1] = "Grab the " .. shortName(n.name) .. " flight path when you get there."
        break
      end
    end
  end

  -- Arrow: after a hearth we re-plan when you land; a flight/boat leg starts at the local flight master
  local firstLine = lines[1] or ""
  if boatFirst and firstLine:find("^Take the boat") then
    first = boatFirst -- walk/ride straight to the dock
  elseif not firstLine:find("^Hearth") and (firstLine:find("^Fly") or firstLine:find("^Open any flight")) then
    first = T.LocalFlightMaster()
  end
  return lines, first or target
end
