-- WarriorPath: what is a quest worth, using only real data.
--
--  XP   : the game's own reward XP for quests in your log (GetQuestLogRewardXP); otherwise QuestieDB's
--         Forever XP table (aggregated from real player sessions) with the server's level adjustment.
--         Neither available -> "XP unknown": listed, never ranked or filtered.
--  Cost : real map distance from giver -> unfinished objectives -> turn-in.
--         Once WarriorPath has learned YOUR pace (Pace.lua), cost becomes seconds:
--         distance / your measured speed + objectives left x your measured time per kill / loot / object.
--         Until then cost is yards only, and objective counts are shown, not converted.
--  Rule : Balanced (your choice): skip a quest if its XP per cost (own or whole chain) is under 60% of the
--         median for quests available to you right now. A chain that leads into a dungeon quest is kept.
local _, WP = ...
local V = {}
WP.Value = V
local QD

V.KEEP_RATIO = 0.6
V.ABANDON_RATIO = 0.3
local CHAIN_DEPTH = 8
local KIND_OF = { kill = "kill", item = "item", object = "object" }

local function has(v)
  if v == nil or v == 0 or v == false then return false end
  if type(v) == "table" then return next(v) ~= nil end
  return true
end

function V.Mode() return WP.Pace.Mode() end
function V.Speed() return WP.Pace.Get("speed") end

---------------------------------------------------------------------------
-- Distance
---------------------------------------------------------------------------
-- yards between two points, or nil if they're on different continents
function V.Yards(a, b)
  if not (a and b) then return 0 end
  local ca, ax, ay = WP.WorldPos(a.map, a.x, a.y)
  local cb, bx, by = WP.WorldPos(b.map, b.x, b.y)
  if not (ca and cb) or ca ~= cb then return nil end
  return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

local function nearestTo(from, points)
  if not points or #points == 0 then return nil end
  if not from then return points[1], 0 end
  local best, bestY
  for i, p in ipairs(points) do
    if i % 32 == 0 then WP.MaybeYield() end
    local y = V.Yards(from, p)
    if y and (not bestY or y < bestY) then best, bestY = p, y end
  end
  if best then return best, bestY end
  return points[1], nil -- only on another continent
end
V.NearestTo = nearestTo

---------------------------------------------------------------------------
-- XP
---------------------------------------------------------------------------
local xpdb
local function baseXP(id)
  if xpdb == nil then
    xpdb = false
    local lib = _G.LibQuestieDB
    if lib and lib.Support and lib.Support.Get then
      local ok, sup = pcall(lib.Support.Get, "QuestXP")
      if ok and type(sup) == "table" and type(sup.db) == "table" then xpdb = sup.db end
    end
  end
  local e = xpdb and xpdb[id]
  if e and e[1] and e[1] > 0 and e[2] and e[2] > 0 then return e[2], e[1] end
end

-- XP at your level (or `lvl` for projections). nil when no real source has it.
function V.XP(id, lvl)
  QD = QD or WP.QuestData
  local cur = UnitLevel("player")
  lvl = lvl or cur
  if lvl == cur and QD.InLog(id) and GetQuestLogRewardXP then
    local ok, xp = pcall(GetQuestLogRewardXP, id)
    if ok and WP.Usable(xp) and xp > 0 then return xp end
  end
  local xp, qlvl = baseXP(id)
  if not xp then return nil end
  -- server level adjustment (the formula Questie uses for its own XP display)
  local mult = 2 * (qlvl - lvl) + 20
  if mult < 1 then mult = 1 elseif mult > 10 then mult = 10 end
  return math.floor(xp * mult / 10)
end

---------------------------------------------------------------------------
-- Tags
---------------------------------------------------------------------------
function V.IsElite(id)
  QD = QD or WP.QuestData
  local mod = QD.QuestieModule()
  if mod and mod.IsGroupQuest then
    local ok, r = pcall(mod.IsGroupQuest, id)
    if ok and r ~= nil then return r end
  end
  if C_QuestLog.GetQuestTagInfo then
    local ok, info = pcall(C_QuestLog.GetQuestTagInfo, id)
    if ok and type(info) == "table" and info.isElite then return true end
  end
  return false
end

function V.DungeonOf(id)
  QD = QD or WP.QuestData
  local d = WP.DungeonForArea(QD.Field(id, "zoneOrSort"))
  if d then return d end
  local mod = QD.QuestieModule()
  if mod and mod.IsDungeonQuest then
    local ok, r = pcall(mod.IsDungeonQuest, id)
    if ok and r then return { name = "a dungeon", min = 0, max = 99 } end
  end
end

---------------------------------------------------------------------------
-- Path: start -> unfinished objectives -> turn-in
--   returns yards (nil if a leg crosses continents), units {kill=,item=,object=}, finisher point
---------------------------------------------------------------------------
function V.Path(id, startPoint, progress)
  QD = QD or WP.QuestData
  local groups = QD.ObjectiveGroups(id)
  local yards, cur = 0, startPoint
  local units = {}
  for _, g in ipairs(groups) do
    local remaining = g.count or 1
    if progress then
      for _, lo in ipairs(progress) do
        local txt = lo.text and lo.text:lower()
        if txt and ((g.name and txt:find(g.name:lower(), 1, true)) or (g.alt and txt:find(g.alt:lower(), 1, true))) then
          if lo.finished then remaining = 0
          elseif lo.numRequired and lo.numRequired > 0 then remaining = math.max(0, lo.numRequired - (lo.numFulfilled or 0)) end
        end
      end
    end
    if remaining > 0 then
      local k = KIND_OF[g.kind]
      if k then units[k] = (units[k] or 0) + remaining end
      local p, y = nearestTo(cur, g.points)
      if p then
        if cur and y == nil then yards = nil end
        if yards and y then yards = yards + y end
        cur = p
      elseif not g.generic then
        yards = nil -- QuestieDB has no location for this objective: the trip is unknown, not free
      end
    end
  end
  local fin, y = nearestTo(cur, QD.FinisherPoints(id))
  if fin then
    if cur and y == nil then yards = nil end
    if yards and y then yards = yards + y end
  else
    yards = nil -- no turn-in location known
  end
  return yards, units, fin
end

-- Cost in the current mode. Returns cost (seconds or yards), unit label, and a note if partial.
function V.Cost(yards, units)
  if yards == nil then return nil end
  if V.Mode() == "time" then
    local sec = yards / V.Speed()
    local missing
    for k, n in pairs(units or {}) do
      local rate = WP.Pace.Get(k)
      if rate then sec = sec + n * rate else missing = k end
    end
    return math.max(sec, 1), "sec", missing and ("your " .. missing .. " pace isn't learned yet; not counted") or nil
  end
  return math.max(yards, 1), "yd", nil
end

function V.UnitsText(units)
  local parts = {}
  if units then
    if units.kill then parts[#parts + 1] = units.kill .. " kills" end
    if units.item then parts[#parts + 1] = units.item .. " items" end
    if units.object then parts[#parts + 1] = units.object .. " objects" end
  end
  return table.concat(parts, ", ")
end

---------------------------------------------------------------------------
-- Whole-quest evaluation, following the chain
---------------------------------------------------------------------------
local function starterPointsFor(id)
  local sb = QD.Field(id, "startedBy")
  if not sb then return {} end
  return QD.StarterPoints({ id = id, npcs = sb[1], objs = sb[2] })
end

local function nextInChain(id)
  local n = QD.Field(id, "nextQuestInChain")
  if has(n) then return n end
  local kids = QD.Field(id, "childQuests")
  if type(kids) == "table" and #kids == 1 then return kids[1] end
end

local cache, cacheKey = {}, nil
function V.Evaluate(id)
  QD = QD or WP.QuestData
  local lvl = UnitLevel("player")
  local key = lvl .. (IsInGroup() and "g" or "s") .. V.Mode()
  if key ~= cacheKey then wipe(cache); cacheKey = key end
  if cache[id] then return cache[id] end
  WP.MaybeYield()

  local start = starterPointsFor(id)[1]
  local yards, units, fin = V.Path(id, start, nil)
  if not start then yards = nil end -- no giver location (e.g. starts from an item): trip unknown
  local xp = V.XP(id, lvl)
  local cost, unit, partial = V.Cost(yards, units)
  local v = { id = id, xp = xp, yards = yards, units = units, cost = cost, unit = unit, partial = partial, elite = V.IsElite(id),
    startPoint = start, finPoint = fin }
  v.eff = (xp and cost) and xp / cost or nil

  -- chain: add follow-ups while their XP and path are known; keep walking to spot a dungeon quest at the end
  local cxp, ccost, prevFin, steps = xp, cost, fin, 1
  local known = (xp ~= nil and cost ~= nil)
  local n = nextInChain(id)
  local depth = 0
  while n and depth < CHAIN_DEPTH and not QD.IsDone(n) do
    depth = depth + 1
    local d = V.DungeonOf(n)
    if d then
      if d.min <= lvl + 3 and d.max >= lvl then v.leadsTo = d.name else v.leadsToLater = d.name end
      break
    end
    if V.IsElite(n) and not IsInGroup() then v.chainNeedsGroup = true break end
    if known then
      local nxp = V.XP(n, lvl)
      local ny, nunits, nfin = V.Path(n, prevFin, nil)
      local ncost = V.Cost(ny, nunits)
      if nxp and ncost then
        cxp, ccost, prevFin, steps = cxp + nxp, ccost + ncost, nfin or prevFin, steps + 1
      else
        known = false
        v.chainUnknownAfter = steps
      end
    end
    n = nextInChain(n)
  end
  v.chainXP, v.chainCost, v.chainSteps = cxp, ccost, steps
  v.chainEff = (cxp and ccost and steps > 1) and cxp / ccost or nil
  if v.eff or v.chainEff then v.bestEff = math.max(v.eff or 0, v.chainEff or 0) end
  cache[id] = v
  return v
end

function V.Invalidate(id) if id then cache[id] = nil else wipe(cache) end end
WP.On("GROUP_ROSTER_UPDATE", function() V.Invalidate(); WP.RequestRefresh(0.5) end)

-- Median XP-per-cost of what's available right now (needs at least 5 quests with known values).
-- Only once your pace is learned: in distance mode a quest whose giver and turn-in stand together costs
-- ~1 yard, so XP per yard has no ceiling and the "typical" figure is meaningless (e.g. 440000 XP per 100 yd).
function V.Reference(evals)
  if V.Mode() ~= "time" then return nil end
  local list = {}
  for _, v in ipairs(evals) do if v.bestEff then list[#list + 1] = v.bestEff end end
  if #list < 5 then return nil end
  table.sort(list)
  return list[math.floor(#list / 2) + 1]
end

function V.EffText(eff)
  if not eff then return "?" end
  if V.Mode() == "time" then return ("%d XP/min"):format(eff * 60) end
  return ("%d XP per 100 yd"):format(eff * 100)
end

function V.Judge(v, ref, isClassQuest)
  -- group (elite) quests are kept: while you're solo the Navigator lists them held at the bottom
  if v.elite and not IsInGroup() then return true, nil end
  if isClassQuest then return true, "class quest" end
  if v.leadsTo then return true, "chain leads to " .. v.leadsTo end
  if not v.bestEff then return true, (not v.xp) and "XP unknown - not judged" or "distance unknown - not judged" end
  if not ref then return true, nil end
  if v.bestEff >= V.KEEP_RATIO * ref then
    if (v.chainSteps or 1) > 1 and (v.chainEff or 0) > (v.eff or 0) then
      return true, ("%d-quest chain, %s XP"):format(v.chainSteps, V.Short(v.chainXP))
    end
    return true, nil
  end
  return false, ("low for the effort (%s vs %s typical now)"):format(V.EffText(v.bestEff), V.EffText(ref))
end

function V.Short(xp)
  if not xp then return "?" end
  if xp >= 1000 then return ("%.1fk"):format(xp / 1000) end
  return tostring(math.floor(xp))
end

function V.CostText(cost, unit)
  if not cost then return "?" end
  if unit == "sec" then
    local m = cost / 60
    if m >= 90 then return ("%.1f h"):format(m / 60) end
    return ("%d min"):format(math.max(1, math.floor(m + 0.5)))
  end
  if cost >= 1000 then return ("%.1fk yd"):format(cost / 1000) end
  return ("%d yd"):format(cost)
end
