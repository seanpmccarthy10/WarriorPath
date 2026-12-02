-- WarriorPath: WoW Forever's boat network, with real dock positions and your own trip times.
--
-- Routes (sources: conquestcapped.com Forever travel routes, method.gg, games.gg, warcraft.wiki.gg):
--   Stormwind Harbor <-> Auberdine (new)          Menethil Harbor <-> Theramore
--   Menethil -> Southshore -> Auberdine -> Menethil (new, one-way loop)
--   Booty Bay <-> Ratchet (neutral)               Steamwheedle Port (Tanaris) <-> Powderfuse Port (Riverglades) (new, neutral)
-- Dock positions:
--   * QuestieDB dock NPCs: Idrieth Mossgrove (Stormwind Harbor), Raul Sweete "Dockmaster" (Southshore),
--     Grimble "Shipmaster" (Ratchet), Grizzlowe "Shipmaster" (Booty Bay)
--   * published: Steamwheedle Port 68.6, 23.0 (Tanaris); Powderfuse Port 80.6, 54.6 (Riverglades) - magicgameworld.com
--   * Menethil, Auberdine, Theramore: learned the first time you ride from/to them.
-- Trip times (including the wait at the dock) are only ever your own measured trips.
local _, WP = ...
local B = {}
WP.Boats = B

local DOCKS = {
  stormwind   = { name = "Stormwind Harbor",  area = 1519, npc = 276318 },
  auberdine   = { name = "Auberdine",         area = 148 },
  menethil    = { name = "Menethil Harbor",   area = 11 },
  theramore   = { name = "Theramore",         area = 15 },
  southshore  = { name = "Southshore",        area = 267, npc = 276316 },
  bootybay    = { name = "Booty Bay",         area = 33,  npc = 9559 },
  ratchet     = { name = "Ratchet",           area = 17,  npc = 9558 },
  steamwheedle = { name = "Steamwheedle Port", area = 440, xy = { 68.6, 23.0 } },
  powderfuse  = { name = "Powderfuse Port",   area = 16591, xy = { 80.6, 54.6 } },
}
B.DOCKS = DOCKS

-- Directed legs. Same-continent loop legs are listed too (Menethil -> Southshore).
local LEGS = {
  { "stormwind", "auberdine" }, { "auberdine", "stormwind" },
  { "menethil", "theramore" }, { "theramore", "menethil" },
  { "menethil", "southshore" }, { "southshore", "auberdine" }, { "auberdine", "menethil" },
  { "bootybay", "ratchet" }, { "ratchet", "bootybay" },
  { "steamwheedle", "powderfuse" }, { "powderfuse", "steamwheedle" },
}
B.LEGS = LEGS

local function store()
  WarriorPathCharDB.boats = WarriorPathCharDB.boats or { legs = {} }
  return WarriorPathCharDB.boats
end

local function median(list)
  if not list or #list == 0 then return nil end
  local c = {}
  for i, v in ipairs(list) do c[i] = v end
  table.sort(c)
  return c[math.floor(#c / 2) + 1]
end

local function legKey(a, b) return a .. ">" .. b end

-- Where a leg leaves from / arrives at: your own observed spot for that leg first, else the dock NPC, else published.
local dockCache = {}
function B.DockPoint(key, legFromOrTo)
  if legFromOrTo then return legFromOrTo end
  if dockCache[key] ~= nil then return dockCache[key] or nil end
  local d = DOCKS[key]
  local QD = WP.QuestData
  local p
  if d.npc and QD and QD.HasDB() and _G.NpcDB then
    local ok, spawns = pcall(NpcDB.spawns, d.npc)
    if ok and type(spawns) == "table" then
      for area, list in pairs(spawns) do
        local map = QD.AreaToMap(area)
        if map and list[1] then p = { map = map, x = list[1][1] / 100, y = list[1][2] / 100, label = d.name } break end
      end
    end
  end
  if not p and d.xy then
    local map = (QD and QD.AreaToMap(d.area)) or WP.AreaToUiMap[d.area]
    if map then p = { map = map, x = d.xy[1] / 100, y = d.xy[2] / 100, label = d.name } end
  end
  dockCache[key] = p or false
  return p
end

function B.Leg(a, b)
  local L = store().legs[legKey(a, b)]
  local from = B.DockPoint(a, L and L.from)
  local to = B.DockPoint(b, L and L.to)
  return from, to, L and median(L.secs), L and L.secs and #L.secs or 0
end

-- Best single boat leg from `here` to `target` (which is across water or far away).
-- Returns { a, b, yardsIn, yardsOut, secs, cost, text } or nil. cost is nil until the trip time is known.
function B.Best(here, target)
  local V = WP.Value
  if not (here and target) then return nil end
  local best, bestKnown
  for _, leg in ipairs(LEGS) do
    local from, to, secs = B.Leg(leg[1], leg[2])
    if from and to then
      local yIn, yOut = V.Yards(here, from), V.Yards(to, target)
      if yIn and yOut then
        local r = { a = leg[1], b = leg[2], from = from, to = to, yardsIn = yIn, yardsOut = yOut, secs = secs,
          text = ("Take the boat from %s to %s."):format(DOCKS[leg[1]].name, DOCKS[leg[2]].name) }
        if secs then
          if V.Mode() == "time" then
            r.cost = V.Cost(yIn, nil) + secs + V.Cost(yOut, nil)
          elseif V.Speed() then
            r.cost = yIn + secs * V.Speed() + yOut -- your boat time as yards at your own speed
          end
        end
        if r.cost and (not bestKnown or r.cost < bestKnown.cost) then bestKnown = r end
        if not best or (yIn + yOut) < (best.yardsIn + best.yardsOut) then best = r end
      end
    end
  end
  return bestKnown or best
end

-- Boats you could take between two continents, for directions when dock positions aren't all known.
function B.OptionsText(fromCont, toCont)
  local out = {}
  for _, leg in ipairs(LEGS) do
    local fa, fb = B.DockPoint(leg[1]), B.DockPoint(leg[2])
    local ca = fa and WP.WorldPos(fa.map, fa.x, fa.y)
    local cb = fb and WP.WorldPos(fb.map, fb.x, fb.y)
    local okDir = (not ca or ca == fromCont) and (not cb or cb == toCont) and (ca or cb)
    if okDir then out[#out + 1] = DOCKS[leg[1]].name .. " -> " .. DOCKS[leg[2]].name end
  end
  return table.concat(out, ", ")
end

function B.LearnedCount()
  local n = 0
  for _, L in pairs(store().legs) do n = n + (L.secs and #L.secs or 0) end
  return n
end

---------------------------------------------------------------------------
-- Learning: watch for a continent change that wasn't a hearth / flight / portal
---------------------------------------------------------------------------
local hist, MAXH = {}, 900
local lastCont, pending
local ignoreUntil = 0
local HEARTH = { [8690] = true }

local function zoneDock(map)
  local z = map and WP.ZoneOf(map)
  if not z then return nil end
  local QD = WP.QuestData
  for key, d in pairs(DOCKS) do
    local m = (QD and QD.AreaToMap(d.area)) or WP.AreaToUiMap[d.area]
    if m and WP.ZoneOf(m) == z then return key end
  end
end

WP.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit == "player" and HEARTH[spellID] then
    ignoreUntil = GetTime() + 60
  end
end)

WP.On("PLAYER_LOGIN", function()
  C_Timer.NewTicker(1, function()
    local map, x, y, cont, wx, wy = WP.PlayerPos()
    if not (cont and wx) then return end
    local spd = GetUnitSpeed and GetUnitSpeed("player") or 0
    if not WP.Usable(spd) then spd = 0 end
    local now = GetTime()
    hist[#hist + 1] = { t = now, map = map, x = x, y = y, cont = cont, wx = wx, wy = wy, spd = spd }
    if #hist > MAXH then table.remove(hist, 1) end
    local onTaxi = UnitOnTaxi and UnitOnTaxi("player")

    if lastCont and cont ~= lastCont and not onTaxi and now > ignoreUntil then
      -- walk back: boat moving (you still, position changing) -> waiting at the dock (you still, not moving)
      local i = #hist - 1
      while i > 1 and hist[i].cont == cont do i = i - 1 end
      local function moved(a, b) return math.sqrt((a.wx - b.wx) ^ 2 + (a.wy - b.wy) ^ 2) > 1 end
      while i > 1 and hist[i].cont == lastCont and hist[i].spd == 0 and moved(hist[i], hist[i - 1]) do i = i - 1 end
      local board = hist[i]
      local j = i
      while j > 1 and hist[j - 1].cont == lastCont and hist[j - 1].spd == 0 and not moved(hist[j], hist[j - 1]) do j = j - 1 end
      if board and board.cont == lastCont then
        pending = { fromKey = zoneDock(board.map), from = { map = board.map, x = board.x, y = board.y }, t0 = hist[j].t }
      end
    elseif pending and spd > 0 and not onTaxi then
      -- first step off the boat on the other side
      local toKey = zoneDock(map)
      local secs = now - pending.t0
      if pending.fromKey and toKey and secs > 20 and secs < 1800 then
        for _, leg in ipairs(LEGS) do
          if leg[1] == pending.fromKey and leg[2] == toKey then
            local L = store().legs[legKey(leg[1], leg[2])] or { secs = {} }
            store().legs[legKey(leg[1], leg[2])] = L
            L.from = L.from or pending.from
            L.to = L.to or { map = map, x = x, y = y }
            L.secs[#L.secs + 1] = math.floor(secs)
            while #L.secs > 10 do table.remove(L.secs, 1) end
            WP.Print("recorded your boat trip %s -> %s: %d min %d s (wait included).",
              DOCKS[leg[1]].name, DOCKS[leg[2]].name, math.floor(secs / 60), math.floor(secs % 60))
          end
        end
      end
      pending = nil
    end
    lastCont = cont
  end)
end)
