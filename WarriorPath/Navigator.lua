-- WarriorPath: decides what to do next and where the arrow points.
--
-- Every step is scored as COST PER XP POINT (lower = better), using only real data (see Value.lua):
--   cost = seconds at your learned pace, or yards of real map distance until your pace is learned.
--   turn-in : distance to the turn-in              / quest XP (game's own number)
--   do      : what's left (path + objectives)       / quest XP
--   pick up : distance to giver + whole quest/chain  / XP of quest or chain
--   dungeon : ranked only once you've done runs (your own run time and XP)
--   travel  : distance to the best zone               / XP waiting there
-- Things that can't be measured honestly (other continent, unknown XP, dungeons with no run data)
-- are listed under the ranked steps, never guessed.
local _, WP = ...
local N = {}
WP.Navigator = N
local QD, V

WP.sessionSkip = {}      -- [stepKey] = title
N.HUB_RADIUS = 150       -- yards: stops this close to you (or to each other) count as one hub
N.steps, N.display, N.filtered = {}, {}, {}
N.target = nil
N.locked = nil

local KIND = {
  TURNIN  = { tag = "|cff40ff40TURN IN|r" },
  DO      = { tag = "|cffffd100DO|r" },
  PICKUP  = { tag = "|cffffff00PICK UP|r" },
  DUNGEON = { tag = "|cffa335eeDUNGEON|r" },
  TRAIN   = { tag = "|cffc79c6eTRAIN|r" },
  GET     = { tag = "|cffff8040GET|r" },
  FLIGHT  = { tag = "|cff69ccf0FLIGHT PATH|r" },
  ZONE    = { tag = "|cff69ccf0TRAVEL|r" },
}
N.KIND = KIND


---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function zoneOfPoint(p) return p and (WP.ZoneOf(p.map)) end

-- nearest point by real distance; second value = yards (nil when it's on another continent)
local function nearestPoint(points, from)
  if not points or #points == 0 then return nil end
  return V.NearestTo(from, points)
end

-- The zone's flight-master hub from the game's flight map (a fixed fact per zone: looked up once and kept;
-- false = the game lists none there), else the real location of the best quest giver there (or nil)
local hubCache = {}
local function zoneHubPoint(z, giverPoint)
  if not z.map then return end
  local key = z.map .. ":" .. tostring(z.hub)
  local hub = hubCache[key]
  if hub == nil then
    hub = false
    if C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap then
      local ok, nodes = pcall(C_TaxiMap.GetTaxiNodesForMap, z.map)
      if ok and type(nodes) == "table" then
        local fallback
        for _, n in ipairs(nodes) do
          local horde = Enum and Enum.FlightPathFaction and n.faction == Enum.FlightPathFaction.Horde
          if n.position and not horde then
            local x, y = n.position:GetXY()
            if n.name and z.hub and n.name:find(z.hub, 1, true) then hub = { map = z.map, x = x, y = y, label = n.name } break end
            fallback = fallback or { map = z.map, x = x, y = y, label = n.name }
          end
        end
        if not hub then hub = fallback or false end
        hubCache[key] = hub
      end
    end
  end
  if hub then return hub end
  return giverPoint
end
N.ZoneHubPoint = zoneHubPoint

---------------------------------------------------------------------------
-- Your class trainers (QuestieDB NPCs titled "<Class> Trainer"), scanned once per class
---------------------------------------------------------------------------
local trainerScan = "idle"
local function findTrainers()
  if trainerScan ~= "idle" or not (QD.HasDB() and _G.NpcDB) then return end
  local ver = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("QuestieDB", "Version") or "?"
  local title = WP.TrainerTitle()
  WarriorPathDB.trainerSets = WarriorPathDB.trainerSets or {}
  -- 1.9.0 kept one warrior list; carry it over
  if WarriorPathDB.trainers and not WarriorPathDB.trainerSets["Warrior Trainer"] then
    WarriorPathDB.trainerSets["Warrior Trainer"] = { ids = WarriorPathDB.trainers, ver = WarriorPathDB.trainersVer }
    WarriorPathDB.trainers, WarriorPathDB.trainersVer = nil, nil
  end
  local set = WarriorPathDB.trainerSets[title]
  if set and set.ver == ver then trainerScan = "done" return end
  trainerScan = "running"
  local ids = NpcDB.GetAllIds() or {}
  local found = {}
  WP.StartJob("trainer scan", function()
    for _, id in ipairs(ids) do
      WP.MaybeYield()
      local ok, sub = pcall(NpcDB.subName, id)
      if ok and sub == title then
        local ok2, f = pcall(NpcDB.friendlyToFaction, id)
        if ok2 and (not f or f:find("A", 1, true)) then found[#found + 1] = id end
      end
    end
  end, function()
    WarriorPathDB.trainerSets[title] = { ids = found, ver = ver }
    trainerScan = "done"
  end, function() trainerScan = "idle" end)
end

local function trainerIds()
  local set = WarriorPathDB.trainerSets and WarriorPathDB.trainerSets[WP.TrainerTitle()]
  return set and set.ids
end

local function trainerPoints()
  local pts = {}
  for _, id in ipairs(trainerIds() or {}) do
    local ok, spawns = pcall(NpcDB.spawns, id)
    local okn, name = pcall(NpcDB.name, id)
    if ok and type(spawns) == "table" then
      for area, list in pairs(spawns) do
        local map = QD.AreaToMap(area)
        for _, c in ipairs(list) do
          if map and c[1] >= 0 then pts[#pts + 1] = { map = map, x = c[1] / 100, y = c[2] / 100, label = okn and name or WP.TrainerTitle() } end
        end
      end
    end
  end
  return pts
end

WP.On("TRAINER_SHOW", function()
  local guid = UnitGUID("npc")
  local npcId = guid and WP.Usable(guid) and tonumber(select(6, strsplit("-", guid)) or "")
  local ids = trainerIds()
  local mine = false
  for _, id in ipairs(ids or {}) do if id == npcId then mine = true end end
  if mine or not ids then
    WarriorPathCharDB.trainedAt = UnitLevel("player")
    WP.RequestRefresh(0.2)
  end
end)

---------------------------------------------------------------------------
-- Zone + dungeon ranking (by XP worth doing, not by quest count)
---------------------------------------------------------------------------
-- The zone pool (Zones/Zones.lua): every zone whose level range includes yours, most XP waiting first.
-- A zone you've locked with /wpath zone goes first, in range or not.
local function rankZones(zoneXP, zoneCount)
  local lvl = UnitLevel("player")
  local lock = WP.LockedZone()
  local list = {}
  for _, z in ipairs(WP.Zones) do
    if z.map and ((lvl >= z.min and lvl <= z.max) or z == lock) then
      list[#list + 1] = { zone = z, xp = zoneXP[z.map] or 0, quests = zoneCount[z.map] or 0, locked = (z == lock) or nil }
    end
  end
  table.sort(list, function(a, b)
    if a.locked ~= b.locked then return a.locked and true or false end
    return a.xp > b.xp
  end)
  return list
end
N.RankZones = rankZones

local function rankDungeons(available)
  local lvl = UnitLevel("player")
  local res = {}
  for _, d in ipairs(WP.Dungeons) do
    if lvl >= d.min and lvl <= d.max then res[d] = { dungeon = d, inLog = {}, available = {} } end
  end
  for _, e in ipairs(QD.log or {}) do
    local d = WP.DungeonForArea(QD.QuestZoneArea(e.id))
    if d and res[d] then table.insert(res[d].inLog, e) end
  end
  for _, rec in ipairs(available or {}) do
    if rec.dungeon and res[rec.dungeon] then table.insert(res[rec.dungeon].available, rec) end
  end
  local list = {}
  for _, r in pairs(res) do
    local xp = 0
    for _, e in ipairs(r.inLog) do xp = xp + (V.XP(e.id) or 0) end
    for _, rec in ipairs(r.available) do xp = xp + (V.XP(rec.id) or 0) end
    r.questXP = xp
    r.score = #r.inLog * 2 + #r.available
    list[#list + 1] = r
  end
  table.sort(list, function(a, b) return a.score > b.score end)
  return list
end

---------------------------------------------------------------------------
-- Zul'Farrak mallet (IDs from QuestieDB_Forever)
---------------------------------------------------------------------------
N.ONWAY_DEPTH = 8 -- how many upcoming steps an errand can be fitted between
N.MALLET = { quest = 2770, mallet = 9240, sacred = 9241, scale = 8707, qiaga = 7996, spell = 11435 }

function N.ItemCount(id)
  local c = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id)) or (GetItemCount and GetItemCount(id)) or 0
  return WP.Usable(c) and c or 0
end

-- Save the spot where you actually turn the Sacred Mallet into the Mallet of Zul'Farrak
local function saveAltar()
  local map, x, y = WP.PlayerPos()
  if not (map and x) then return end
  WarriorPathCharDB.learned = WarriorPathCharDB.learned or {}
  WarriorPathCharDB.learned.malletAltar = { map = map, x = x, y = y }
  WP.RequestRefresh(0.2)
end
WP.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit == "player" and spellID == N.MALLET.spell then saveAltar() end
end)
local hadSacred
WP.On("BAG_UPDATE_DELAYED", function()
  local sacred, mallet = N.ItemCount(N.MALLET.sacred), N.ItemCount(N.MALLET.mallet)
  if hadSacred and sacred == 0 and mallet > 0 and not (WarriorPathCharDB.learned and WarriorPathCharDB.learned.malletAltar) then saveAltar() end
  if sacred > 0 or mallet > 0 then WP.RequestRefresh(0.5) end
  hadSacred = sacred > 0
end)

---------------------------------------------------------------------------
-- Build steps
---------------------------------------------------------------------------
local function finalize(steps, s)
  if WP.sessionSkip[s.key] then return end
  steps[#steps + 1] = s
end

-- The rebuild runs as a background job, a little each frame (see WP.StartJob in Core.lua), so it can
-- never hold up a frame. A request while one is running queues exactly one more rebuild after it.
local rebuild
local job, dirty
local waiters = {}
local function runWaiters()
  local w = waiters; waiters = {}
  for _, fn in ipairs(w) do fn() end
end
function N.Refresh()
  if job then dirty = true return end
  job = WP.StartJob("rebuild", rebuild,
    function() job = nil; if dirty then dirty = false; N.Refresh() else runWaiters() end end,
    function() job = nil; dirty = false; runWaiters() end)
end
-- run fn once a fresh rebuild has finished (chat reports that need up-to-date results)
function N.WhenReady(fn)
  waiters[#waiters + 1] = fn
  N.Refresh()
end
function N.Busy() return job ~= nil end

rebuild = function()
  QD, V = WP.QuestData, WP.Value
  if not (QD and V) then return end
  local yld = WP.MaybeYield
  local mark = (WP.Perf and WP.Perf.Mark) or function() end
  if WP.Perf then WP.Perf.Begin() end
  QD.ReadLog()
  local lvl = UnitLevel("player")
  local mode = V.Mode()
  N.mode = mode
  local map, x, y = WP.PlayerPos()
  local here = (map and x) and { map = map, x = x, y = y } or nil
  local curZone = map and WP.ZoneOf(map)
  local available = QD.Available()
  mark("0 read log + available quests")

  -- cost of getting from you to a point (nil = other continent / unknown)
  -- across water: the best boat leg, costed with real dock positions + your own measured trip time
  local function legCost(p)
    if not p then return nil end
    if not here then return nil end
    local yards = V.Yards(here, p)
    if yards then return V.Cost(yards, nil), yards end
    local b = WP.Boats.Best(here, p)
    if b and b.cost then return b.cost, nil, b end
    return nil, nil, b
  end

  -- Group (elite) quest while you're solo and it isn't green/gray for you yet: listed, held at the bottom,
  -- never the arrow's target. Its pickup can still be done on the way; its objectives can't.
  local function groupHold(id)
    return id and V.IsElite(id) and not IsInGroup() and not QD.EasyForYou(id) or false
  end

  -- 1) Judge every available quest. "Typical" and the judgement both use the whole trip from where you
  -- are: ride to the giver + the quest itself (the same basis as the quests in your log). A cost that
  -- leaves out a pace you haven't learned yet is unknown, not small: such a quest isn't counted or judged.
  local evals, filtered = {}, {}
  for _, rec in ipairs(available) do
    yld()
    local v = V.Evaluate(rec.id)
    rec.v = v
    rec.trip = nil
    if not v.partial and here then
      local lc = legCost(nearestPoint(QD.StarterPoints(rec), here))
      if lc then
        local e1 = (v.xp and v.cost) and v.xp / (lc + v.cost) or nil
        local e2 = ((v.chainSteps or 1) > 1 and v.chainXP and v.chainCost) and v.chainXP / (lc + v.chainCost) or nil
        if e1 or e2 then rec.trip = math.max(e1 or 0, e2 or 0) end
      end
    end
    if not rec.dungeon and not v.elite and rec.trip then evals[#evals + 1] = { bestEff = rec.trip } end
  end
  local ref = V.Reference(evals)
  N.ref = ref
  local forced = WarriorPathCharDB.forceInclude or {}
  local dungeons = rankDungeons(available)
  local wantDungeon = {}
  for _, r in ipairs(dungeons) do if #r.inLog + #r.available >= 2 then wantDungeon[r.dungeon] = r end end
  for _, rec in ipairs(available) do
    yld()
    local keep, why
    if rec.dungeon then keep, why = true, "for " .. rec.dungeon.name
    else
      -- judged on the whole trip (see above); unknown trip = not judged
      local jv = setmetatable({ bestEff = rec.trip }, { __index = rec.v })
      keep, why = V.Judge(jv, ref, rec.classQuest)
    end
    if forced[rec.id] then keep, why = true, "you added this back" end
    rec.keep, rec.why = keep, why
    if not keep then filtered[#filtered + 1] = { id = rec.id, title = QD.QuestName(rec.id), why = why, v = rec.v } end
  end
  table.sort(filtered, function(a, b) return (a.v.bestEff or 0) > (b.v.bestEff or 0) end)
  N.filtered = filtered
  mark("1 judge quests + dungeons")

  -- 2) XP waiting in each zone (kept pickups + your log), and the best giver there
  local zoneXP, zoneCount, zoneGiver, zoneLog, zoneList = {}, {}, {}, {}, {}
  local function listAdd(zm, title, xp, tag)
    zoneList[zm] = zoneList[zm] or {}
    table.insert(zoneList[zm], { title = title, xp = xp, tag = tag })
  end
  for _, rec in ipairs(available) do
    yld()
    rec.tooHigh, rec.tooHighWhy = QD.TooHigh(rec.id, nil, lvl)
    rec.groupHold = groupHold(rec.id)
    if rec.keep and not rec.dungeon and not rec.tooHigh and not rec.groupHold then
      local pts = QD.StarterPoints(rec)
      local zm = zoneOfPoint(pts[1])
      local xp = rec.v.chainXP or rec.v.xp
      if zm and xp then
        zoneXP[zm] = (zoneXP[zm] or 0) + xp
        zoneCount[zm] = (zoneCount[zm] or 0) + 1
        listAdd(zm, QD.QuestName(rec.id), xp, (rec.v.chainSteps or 1) > 1 and ("pick up, " .. rec.v.chainSteps .. "-quest chain") or "pick up")
        if not zoneGiver[zm] or (rec.v.bestEff or 0) > zoneGiver[zm].eff then
          zoneGiver[zm] = { eff = rec.v.bestEff or 0, point = pts[1] }
        end
      end
    end
  end
  for _, e in ipairs(QD.log or {}) do
    yld()
    local zm = QD.AreaToMap(QD.QuestZoneArea(e.id)); zm = zm and WP.ZoneOf(zm)
    local xp = V.XP(e.id)
    if not e.complete and QD.TooHigh(e.id, e, lvl) then xp = nil end -- held: not counted yet
    if zm and xp then
      zoneXP[zm] = (zoneXP[zm] or 0) + xp; zoneCount[zm] = (zoneCount[zm] or 0) + 1
      zoneLog[zm] = (zoneLog[zm] or 0) + 1
      listAdd(zm, e.title or QD.QuestName(e.id), xp, "in log")
    end
  end
  local zones = rankZones(zoneXP, zoneCount)
  N.zoneRanking, N.dungeonRanking = zones, dungeons
  mark("2 XP per zone")
  -- pool: pickups in every zone that fits your level compete on XP against their real cost
  -- (with a zone lock, only the locked zone)
  local lockZone = WP.LockedZone()
  local topZones = {}
  for _, r in ipairs(zones) do
    if lockZone then
      if r.zone == lockZone then topZones[r.zone.map] = true end
    elseif r.xp > 0 then topZones[r.zone.map] = true end
  end

  local steps = {}
  local stats = { ready = 0, open = 0 }
  local function add(s)
    if WP.sessionSkip[s.key] then return end
    if s.cost and s.xp then s.score = s.cost / s.xp end
    steps[#steps + 1] = s
  end

  -- 3) Your quest log
  local dungeonLog = {}
  for _, e in ipairs(QD.log or {}) do
    yld()
    local xp = V.XP(e.id)
    local d = WP.DungeonForArea(QD.QuestZoneArea(e.id))
    local elite = groupHold(e.id)
    if e.complete then
      stats.ready = stats.ready + 1
      local pts = QD.FinisherPoints(e.id)
      local p = nearestPoint(pts, here)
      local cost = legCost(p)
      add({ key = "t" .. e.id, kind = "TURNIN", questID = e.id, title = e.title, xp = xp, cost = cost, unit = (mode == "time") and "sec" or "yd",
        sub = pts.npc and ("to " .. pts.npc) or "", points = pts, point = p, noLocation = not p })
    elseif not e.failed then
      stats.open = stats.open + 1
      if d then
        dungeonLog[d] = true
      else
        local pts = QD.ObjectivePoints(e)
        local p = nearestPoint(pts, here)
        local yards, units = V.Path(e.id, here, e.objectives)
        local cost, unit, partial = V.Cost(yards, units)
        if not cost and p then
          -- across water: boat to the objective, then the rest of the quest from there
          local bc = legCost(p)
          local ry, ru = V.Path(e.id, p, e.objectives)
          local rc = ry and V.Cost(ry, ru)
          if bc and rc then cost = bc + rc end
        end
        local subtxt = QD.OpenObjectiveText(e) or ""
        local anywhere = QD.GenericOpen(e)
        if #anywhere > 0 then subtxt = subtxt .. "  |cff888888(" .. table.concat(anywhere, ", ") .. ": collect anywhere)|r" end
        if p and p.label then subtxt = "-> " .. p.label .. ":  " .. subtxt end
        if elite then cost = nil end -- needs a group: held at the bottom while solo
        if elite then subtxt = subtxt .. "  |cffff8040(elite - needs a group)|r" end
        local high, highWhy = QD.TooHigh(e.id, e, lvl)
        if high then cost = nil; subtxt = "|cffff4040" .. highWhy .. "|r  " .. subtxt end
        add({ key = "d" .. e.id, kind = "DO", questID = e.id, title = e.title, xp = xp, cost = p and cost or nil, unit = unit,
          units = units, partial = partial, sub = subtxt, points = pts, point = p, noLocation = not p, tooHigh = high or nil,
          groupHold = elite or nil })
      end
    end
  end
  N.logStats = stats
  mark("3 your quest log")

  -- 3b) Quests worth dropping from your log (real reasons only; you confirm each abandon yourself)
  local drops, keep = {}, WarriorPathCharDB.keepQuest or {}
  for _, e in ipairs(QD.log or {}) do
    yld()
    if not e.complete and not keep[e.id] then
      local reasons = {}
      local xp = V.XP(e.id)
      local d = WP.DungeonForArea(QD.QuestZoneArea(e.id))
      if e.failed then reasons[#reasons + 1] = "failed - abandon it (re-take it if you still want it)" end
      if e.lowXP then
        reasons[#reasons + 1] = ("gray: level %d quest at your level %d - the game cuts its XP%s"):format(
          e.level or 0, lvl, xp and (" (now " .. V.Short(xp) .. ")") or "")
      end
      if d and d.max and lvl > d.max then
        reasons[#reasons + 1] = ("you've out-levelled %s (%d-%d)"):format(d.name, d.min, d.max)
      end
      local eff
      if not d then
        local yards, units = V.Path(e.id, here, e.objectives)
        local cost, _, partial = V.Cost(yards, units)
        -- a pace you haven't learned yet makes the cost unknown, not small: not judged
        eff = (cost and xp and not partial) and xp / cost or nil
        if mode == "time" and eff and ref and eff < V.ABANDON_RATIO * ref then -- only once your pace is learned
          reasons[#reasons + 1] = ("low for the effort: %s vs %s typical now"):format(V.EffText(eff), V.EffText(ref))
        end
      end
      if #reasons > 0 then
        -- a chain worth finishing (or one that opens a dungeon quest) rescues it, except failed quests
        local v = V.Evaluate(e.id)
        local chainOK = v.leadsTo or ((v.chainSteps or 1) > 1 and v.chainEff and ref and v.chainEff >= V.KEEP_RATIO * ref)
        if not (chainOK and not e.failed) then
          drops[#drops + 1] = { id = e.id, title = e.title, level = e.level, xp = xp, reasons = reasons }
        end
      end
    end
  end
  table.sort(drops, function(a, b) return (a.xp or 0) < (b.xp or 0) end)
  N.drops = drops
  local dropSet = {}
  for _, d in ipairs(drops) do dropSet[d.id] = d end
  for _, st in ipairs(steps) do
    yld()
    if st.questID and dropSet[st.questID] then
      -- the Drop list says don't do it: never recommend it (listed at the bottom, not ranked)
      st.low, st.dropped, st.score = true, true, nil
      st.sub = (st.sub or "") .. "  |cff888888(on the Drop list: " .. dropSet[st.questID].reasons[1] .. ")|r"
    end
  end

  -- Is your quest log full? (the game's own limit) - then new pickups can't be accepted
  local logFull = false
  if C_QuestLog.GetMaxNumQuestsCanAccept and C_QuestLog.GetNumQuestLogEntries then
    local okM, maxQ = pcall(C_QuestLog.GetMaxNumQuestsCanAccept)
    local _, numQuests = C_QuestLog.GetNumQuestLogEntries()
    if okM and WP.Usable(maxQ) and maxQ > 0 and WP.Usable(numQuests) then logFull = numQuests >= maxQ end
  end
  N.logFull = logFull
  mark("3b drop list")

  -- 4) Pickups worth doing (your zone, the best zones for your level, dungeon + class quests anywhere)
  local funnel = { available = #available, ["low for the effort (Skipped tab)"] = 0, ["giver in a zone not being used now"] = 0,
    ["no known giver location"] = 0, listed = 0, ["listed but too high"] = 0, ["listed but needs a group"] = 0, byZone = {} }
  -- zones that fit your level (or your lock): held (too high) pickups there are listed at the bottom, so
  -- "held until ready" never turns into "hidden" just because a zone has nothing doable yet
  local poolZone = {}
  for _, r in ipairs(zones) do
    if not lockZone or r.zone == lockZone then poolZone[r.zone.map] = true end
  end
  for _, rec in ipairs(available) do
    yld()
    if not rec.keep then funnel["low for the effort (Skipped tab)"] = funnel["low for the effort (Skipped tab)"] + 1 end
    if rec.keep then
      local pts = QD.StarterPoints(rec)
      local zm = zoneOfPoint(pts[1])
      local relevant = rec.classQuest or forced[rec.id] or (rec.dungeon and wantDungeon[rec.dungeon]) or (zm and ((zm == curZone and not lockZone) or topZones[zm]))
        or ((rec.tooHigh or rec.groupHold) and zm and poolZone[zm])
      local zsec = zm and WP.ZoneByMap(zm)
      local zname = (zsec and zsec.name) or (zm and WP.MapName(zm)) or "no known location"
      local bz = funnel.byZone[zname]
      if not bz then bz = { available = 0, held = 0, listed = 0, inUse = (zm and (topZones[zm] or (zm == curZone and not lockZone))) and true or false }; funnel.byZone[zname] = bz end
      bz.available = bz.available + 1
      if rec.tooHigh then bz.held = bz.held + 1 end
      if not relevant then funnel["giver in a zone not being used now"] = funnel["giver in a zone not being used now"] + 1
      elseif #pts == 0 then funnel["no known giver location"] = funnel["no known giver location"] + 1
      else
        funnel.listed = funnel.listed + 1
        bz.listed = bz.listed + 1
        if rec.tooHigh then funnel["listed but too high"] = funnel["listed but too high"] + 1 end
        if rec.groupHold then funnel["listed but needs a group"] = funnel["listed but needs a group"] + 1 end
      end
      if relevant and #pts > 0 then
        local p = nearestPoint(pts, here)
        local v = rec.v
        local useChain = (v.chainSteps or 1) > 1 and (v.chainEff or 0) > (v.eff or 0)
        local xp = useChain and v.chainXP or v.xp
        local qcost = useChain and v.chainCost or v.cost
        local lc = legCost(p)
        local tags = {}
        if rec.classQuest then tags[#tags + 1] = WP.ClassColor() .. WP.ClassDisplay() .. " quest|r" end
        if rec.why then tags[#tags + 1] = rec.why end
        -- dungeon quests: their real cost includes the run, so they're listed (by XP) but not ranked.
        -- With a full log nothing can be picked up, so pickups aren't ranked either.
        local cost = (not rec.dungeon and not logFull and not rec.tooHigh and lc and qcost) and (lc + qcost) or nil
        if logFull then tags[#tags + 1] = "|cffff8040log full|r" end
        if rec.tooHigh then tags[#tags + 1] = "|cffff4040" .. rec.tooHighWhy .. "|r" end
        if rec.groupHold then tags[#tags + 1] = "|cffff8040elite - needs a group|r" end
        add({ key = "q" .. rec.id, kind = "PICKUP", questID = rec.id, title = QD.QuestName(rec.id),
          xp = xp, cost = cost, unit = v.unit, units = v.units, partial = v.partial, v = v, dungeonQuest = rec.dungeon ~= nil, tooHigh = rec.tooHigh or nil,
          groupHold = rec.groupHold or nil,
          sub = (pts.giver or "") .. (#tags > 0 and ("  - " .. table.concat(tags, ", ")) or ""), points = pts, point = p })
      end
    end
  end

  mark("4 pickups")
  N.pickupFunnel = funnel

  -- 4b) Party mode: quests your WarriorPath partners have that you can pick up (any zone), the
  -- prerequisites you're missing for the ones you can't yet, and who's missing the quests in your log
  local Party = WP.Party
  N.partyAlerts = nil
  if Party and Party.Active() then
    local stepByKey = {}
    for _, st in ipairs(steps) do stepByKey[st.key] = st end
    local function partyPickup(id, tagText)
      local st = stepByKey["q" .. id]
      if st then st.sub = (st.sub or "") .. "  " .. tagText; st.party = true return end
      local rec = QD.RecFor(id)
      if not rec then return end
      local pts = QD.StarterPoints(rec)
      if #pts == 0 then return end
      local p = nearestPoint(pts, here)
      local v = V.Evaluate(id)
      local high, highWhy = QD.TooHigh(id, nil, lvl)
      local lc = legCost(p)
      local cost = (not rec.dungeon and not logFull and not high and lc and v.cost) and (lc + v.cost) or nil
      local s = { key = "q" .. id, kind = "PICKUP", questID = id, title = QD.QuestName(id), xp = v.xp, cost = cost,
        unit = v.unit, units = v.units, v = v, dungeonQuest = rec.dungeon ~= nil, tooHigh = high or nil, party = true,
        sub = (pts.giver or "") .. "  " .. tagText .. (high and ("  |cffff4040" .. highWhy .. "|r") or ""), points = pts, point = p }
      add(s)
      stepByKey[s.key] = s
    end
    for id, names in pairs(Party.PartnerQuests()) do
      yld()
      if not QD.InLog(id) then
        local code, extra = QD.Explain(id)
        local who = table.concat(names, ", ")
        local verb = #names == 1 and "has" or "have"
        if code == "ok" then
          partyPickup(id, ("|cff69ccf0party: %s %s it|r"):format(who, verb))
        elseif code == "prereq" then
          for _, pid in ipairs(extra) do
            if QD.Explain(pid) == "ok" then
              partyPickup(pid, ("|cff69ccf0party: unlocks %s (%s %s it)|r"):format(QD.QuestName(id), who, verb))
            end
          end
        end
      end
    end
    -- who in the group has each quest in your log; the ones someone's missing go on top of the list
    local alerts = {}
    for _, st in ipairs(steps) do
      if (st.kind == "DO" or st.kind == "TURNIN") and st.questID then
        local tag = Party.Tag(st.questID)
        if tag then st.sub = tag .. "  " .. (st.sub or "") end
      end
    end
    for _, e in ipairs(QD.log or {}) do
      yld()
      local missing = {}
      for _, w in ipairs(Party.WhoHas(e.id)) do
        if w.has == false and w.code ~= "done" and w.code ~= "race" and w.code ~= "class" then missing[#missing + 1] = w end
      end
      if #missing > 0 then alerts[#alerts + 1] = { questID = e.id, title = e.title, missing = missing, share = Party.CanShare(e.id) } end
    end
    N.partyAlerts = alerts
  end
  -- 5) Dungeons: ranked with your own run data; listed (not ranked) until you have some
  for _, r in ipairs(dungeons) do
    local d = r.dungeon
    if (wantDungeon[d] or dungeonLog[d]) and d.entranceMap then
      local pt = d.entranceX and { map = d.entranceMap, x = d.entranceX, y = d.entranceY, label = d.name .. " entrance" }
        or zoneHubPoint({ map = d.entranceMap, name = WP.MapName(d.entranceMap) }, nil)
      local runSec, runXP, nRuns = WP.Pace.RunMedian(d.name)
      local s = { key = "g" .. d.name, kind = "DUNGEON", title = ("%s (%d-%d)"):format(d.name, d.min, d.max),
        dungeon = d, ranking = r, points = { pt }, point = pt, xp = r.questXP > 0 and r.questXP or nil }
      local lc = legCost(pt)
      if mode == "time" and runSec and lc then
        s.cost, s.unit = lc + runSec, "sec"
        s.xp = (r.questXP or 0) + runXP
        s.sub = ("%d quest(s) in log, %d to pick up - your runs: ~%d min, %s XP (%d run%s)"):format(
          #r.inLog, #r.available, math.floor(runSec / 60), V.Short(runXP), nRuns, nRuns == 1 and "" or "s")
      else
        s.cost = nil
        s.sub = ("%d quest(s) in log, %d to pick up - %s"):format(#r.inLog, #r.available,
          runSec and "learning your pace first" or "not ranked until you've done a dungeon run")
      end
      add(s)
    end
  end

  -- 5b) Zul'Farrak mallet: needed to summon Gahz'rilla for the quest "Gahz'rilla" (2770). Shown only while
  -- that quest is in your log and unfinished and the Mallet of Zul'Farrak isn't in your bags. Never ranked
  -- (no XP of its own); both stops are elite areas.
  if QD.InLog(N.MALLET.quest) and not (C_QuestLog and C_QuestLog.IsComplete and C_QuestLog.IsComplete(N.MALLET.quest))
     and N.ItemCount(N.MALLET.mallet) == 0 and N.ItemCount(N.MALLET.scale) == 0 then
    local solo = not IsInGroup()
    local warn = solo and "  |cffff8040(elite area - group up)|r" or ""
    if N.ItemCount(N.MALLET.sacred) == 0 then
      local pts, name = QD.NpcPoints(N.MALLET.qiaga, 5)
      local p = nearestPoint(pts, here)
      if p then
        p.label = "Qiaga the Keeper, top of the Altar of Zul"
        add({ key = "mallet1", kind = "GET", title = "Sacred Mallet from " .. (name or "Qiaga the Keeper"),
          sub = "Kill Qiaga the Keeper (lvl 50 elite) on top of the Altar of Zul, Hinterlands. Needed for the Mallet of Zul'Farrak (Gahz'rilla)." .. warn,
          points = { p }, point = p })
      end
    else
      local a = WarriorPathCharDB.learned and WarriorPathCharDB.learned.malletAltar
      local hint = QD.AreaToMap(47)
      local p = a and { map = a.map, x = a.x, y = a.y, label = "Jintha'Alor altar (where you used it)" }
        or (hint and { map = hint, x = 0.59, y = 0.77, label = "Jintha'Alor altar (player-reported 59, 77)" })
      if p then
        add({ key = "mallet2", kind = "GET", title = "Use the Sacred Mallet at the Jintha'Alor altar",
          sub = "Top of Jintha'Alor, Hinterlands. Right-click the Sacred Mallet next to the altar to make the Mallet of Zul'Farrak." .. warn,
          points = { p }, point = p })
      end
    end
  end

  -- 6) Class training: you've levelled since your last class-trainer visit (pinned reminder, not ranked)
  local train
  if lvl > (WarriorPathCharDB.trainedAt or 0) then
    findTrainers()
    local pts = trainerPoints()
    local p = nearestPoint(pts, here)
    if p and not WP.sessionSkip["train" .. lvl] then
      local gap = WarriorPathCharDB.trainedAt and WarriorPathCharDB.trainedAt > 0 and (lvl - WarriorPathCharDB.trainedAt) or nil
      train = { key = "train" .. lvl, kind = "TRAIN", title = "Visit your " .. WP.ClassDisplay():lower() .. " trainer",
        sub = gap and ("you've gained %d level%s since your last visit"):format(gap, gap == 1 and "" or "s")
          or "no trainer visit recorded yet", points = pts, point = p, pinned = true }
    end
  end

  mark("5-6 dungeons, mallet, trainer")
  -- 7) Moving zones: your zone has little left, or isn't one of the best for your level
  local localWork, logWork = 0, 0
  for _, s in ipairs(steps) do
    yld()
    if s.score and s.point and zoneOfPoint(s.point) == curZone then localWork = localWork + 1 end
    -- any turn-in/objective you can reach on this continent counts, even if its XP is unknown
    if (s.kind == "TURNIN" or s.kind == "DO") and s.point and here and V.Yards(here, s.point) then logWork = logWork + 1 end
  end
  local zoneStep
  -- Which zone to move to: your lock; otherwise the most XP waiting per unit of travel to get there
  -- (real distance or seconds from where you are). Zones you can't reach at a known cost (another
  -- continent, boat not timed yet) are only picked when no zone has a known cost.
  local best = zones[1]
  if not (best and best.locked) then
    local bestRatio, bestKnown
    for _, r in ipairs(zones) do
      yld()
      if r.xp > 0 and r.zone.map ~= curZone then
        local hub = zoneHubPoint(r.zone, zoneGiver[r.zone.map] and zoneGiver[r.zone.map].point)
        local c = hub and legCost(hub)
        if c then
          local ratio = r.xp / math.max(c, 1)
          if not bestRatio or ratio > bestRatio then bestRatio, bestKnown = ratio, r end
        end
      end
    end
    if bestKnown then best = bestKnown end
  end
  local lockMove = lockZone and best and best.zone == lockZone and curZone ~= lockZone.map
  if best and (best.xp > 0 or lockMove) and best.zone.map ~= curZone and (localWork <= 1 or lockMove or not topZones[curZone or 0]) then
    local z = best.zone
    local hub = zoneHubPoint(z, zoneGiver[z.map] and zoneGiver[z.map].point)
    if hub then
      local lines, first = WP.Travel.Route(hub, z.name, z.hub)
      local lc = legCost(hub)
      zoneStep = { key = "z" .. z.name, kind = "ZONE", title = "Go to " .. z.name,
        sub = ("|cffffffffThe %s XP is the quests waiting there: %d in your log + %d to pick up (follow-ups included).|r  "):format(
          V.Short(best.xp), zoneLog[z.map] or 0, (best.quests or 0) - (zoneLog[z.map] or 0))
          .. (lockMove and "|cff69ccf0You locked this zone (/wpath zone to unlock).|r  " or "")
          .. (z.note and ("|cffaaaaaa" .. z.note .. "|r  ") or "") .. table.concat(lines, "  "),
        route = lines, zone = z, xp = best.xp, cost = lc, zoneQuests = zoneList[z.map],
        unit = (mode == "time") and "sec" or "yd", points = { first }, point = first, dest = hub,
        -- only jumps the queue once your log work is done and nothing ranked is left here (or you
        -- locked the other zone); with one step left here, the move is ranked against it by score
        forced = logWork == 0 and (localWork == 0 or lockMove) }
      add(zoneStep)
    end
  end

  mark("7 zone move")
  -- Order: ranked by score; then unranked steps you can reach on this continent; then ones across the
  -- ocean; within each, bigger known XP first. No location last.
  local function bucket(s)
    if s.noLocation then return 7 end
    if s.dropped or s.tooHigh or s.groupHold then return 6 end
    if s.score then return 1 end
    local dest = s.dest or s.point -- a travel step's arrow is the flight master; its destination is the zone
    if dest and here and V.Yards(here, dest) then return 2 end
    if dest and here and WP.Boats.Best(here, dest) then return 3 end -- across water, docks known
    if s.xp then return 4 end
    return 5
  end
  local bk = {}
  for _, st in ipairs(steps) do bk[st] = bucket(st); yld() end
  table.sort(steps, function(a, b)
    local ba, bb = bk[a], bk[b]
    if ba ~= bb then return ba < bb end
    if ba == 1 then return a.score < b.score end
    return (a.xp or 0) > (b.xp or 0)
  end)
  -- a zone move you need goes first
  if zoneStep and zoneStep.forced and not WP.sessionSkip[zoneStep.key] then
    for i, s in ipairs(steps) do if s == zoneStep then table.remove(steps, i) break end end
    table.insert(steps, 1, zoneStep)
  end

  mark("8 sort steps")
  -- Hub sweep: worthwhile pickups and turn-ins clustered around you get done in one pass before you leave.
  -- A stop joins the hub if it's within HUB_RADIUS yards of you or of another stop already in it.
  N.sweep = nil
  if WP.Opt("sweep") and here then
    local cand = {}
    for _, st in ipairs(steps) do
      -- pickups only when ranked: a quest whose cost can't be measured (e.g. turn-in on another continent) is never slipped in
      if ((st.kind == "PICKUP" and not logFull and st.score) or st.kind == "TURNIN") and st.point and not st.noLocation then cand[#cand + 1] = st end
    end
    local inHub, frontier = {}, {}
    for _, st in ipairs(cand) do
      yld()
      local y = V.Yards(here, st.point)
      if y and y <= N.HUB_RADIUS then inHub[st] = true; frontier[#frontier + 1] = st end
    end
    while #frontier > 0 do
      yld()
      local a = table.remove(frontier)
      for _, b in ipairs(cand) do
        yld()
        if not inHub[b] then
          local y = V.Yards(a.point, b.point)
          if y and y <= N.HUB_RADIUS then inHub[b] = true; frontier[#frontier + 1] = b end
        end
      end
    end
    -- merge steps at the same spot (same NPC) into one stop
    local stops = {}
    for _, st in ipairs(cand) do
      yld()
      if inHub[st] then
        local placed
        for _, stop in ipairs(stops) do
          local y = V.Yards(stop.point, st.point)
          if y and y <= 5 then table.insert(stop.steps, st); placed = true break end
        end
        if not placed then stops[#stops + 1] = { point = st.point, steps = { st } } end
      end
    end
    local count = 0
    for _, stop in ipairs(stops) do count = count + #stop.steps end
    if count >= 2 then
      -- visit order: nearest stop next, starting from you
      local ordered, from, left = {}, here, stops
      while #left > 0 do
        local bi, by = 1, math.huge
        for i, stop in ipairs(left) do
          yld()
          local y = V.Yards(from, stop.point) or math.huge
          if y < by then bi, by = i, y end
        end
        local stop = table.remove(left, bi)
        ordered[#ordered + 1] = stop
        from = stop.point
      end
      local idx = 0
      local front = {}
      for si, stop in ipairs(ordered) do
        local np, nt = 0, 0
        for _, st in ipairs(stop.steps) do if st.kind == "PICKUP" then np = np + 1 else nt = nt + 1 end end
        local who = stop.point.label or "here"
        local summary = who .. ": " .. table.concat((function()
          local t = {}
          if nt > 0 then t[#t + 1] = "turn in " .. nt end
          if np > 0 then t[#t + 1] = "pick up " .. np end
          return t
        end)(), ", ")
        for _, st in ipairs(stop.steps) do
          idx = idx + 1
          st.sweepIndex, st.sweepStop, st.sweepStops, st.stopSummary = idx, si, #ordered, summary
          front[#front + 1] = st
        end
      end
      N.sweep = { stops = ordered, count = count }
      -- sweep steps go first, in visit order; everything else keeps its ranking
      local rest = {}
      for _, st in ipairs(steps) do if not st.sweepIndex then rest[#rest + 1] = st end end
      steps = front
      for _, st in ipairs(rest) do steps[#steps + 1] = st end
    end
  end

  mark("9 hub sweep")
  -- On the way: fit errands, pickups, turn-ins and log work into the stretch of your path where they add the
  -- least travel. A stop that's in your path already only moves to the front when doing it now adds less
  -- than where it is. Real distances only (your speed turns yards into time, which gives the same answer).
  N.onWay = nil
  if here and not N.locked then
    local function dest(st) return st.dest or st.point end
    local yd = V.Yards
    local path = {}
    for _, st in ipairs(steps) do
      yld()
      local d = dest(st)
      if d and not st.noLocation and not st.dropped and not st.tooHigh and not st.groupHold and yd(here, d) then path[#path + 1] = st end
      if #path >= N.ONWAY_DEPTH then break end
    end
    local inPath = {}
    for i, st in ipairs(path) do inPath[st] = i end
    local function eligible(st)
      if st.noLocation or st.dropped or st.sweepIndex or st.tooHigh then return false end
      -- unranked pickups (cost can't be measured) are never inserted on the way. A group quest's pickup can
      -- be (you'll want it when you group); its objectives can't while you're solo.
      if st.kind == "PICKUP" then return not logFull and not st.dungeonQuest and st.score ~= nil end
      if st.kind == "TURNIN" then return true end
      -- log work you'll do anyway; includes quests left unranked only because the turn-in is across water
      if st.kind == "DO" then return not st.groupHold end
      if st.kind == "GET" then return IsInGroup() end -- mallet stops are elite areas
      if st.kind == "TRAIN" then return true end
      return false
    end
    local function extra(a, p, b)
      local ap = yd(a, p); if not ap then return nil end
      if not b then return ap end
      local pb, ab = yd(p, b), yd(a, b)
      if not (pb and ab) then return nil end
      return ap + pb - ab
    end
    -- cheapest place for point p in your path without st: returns slot (0 = before path[1]), its extra,
    -- and the extra of doing it right now (slot 0)
    local function bestSlot(st, p)
      local seq, owner = { here }, { false }
      for _, ps in ipairs(path) do if ps ~= st then seq[#seq + 1] = dest(ps); owner[#owner + 1] = ps end end
      local slot, best, now
      for i = 1, #seq do
        local e = extra(seq[i], p, seq[i + 1])
        if e then
          if i == 1 then now = e end
          if not best or e < best then slot, best = i - 1, e end
        end
      end
      return slot, best, now, owner, #seq
    end
    local inserts = {} -- slot -> { {st=, extra=} }
    local function ct(y) local c, u = V.Cost(y); return V.CostText(c, u) end
    local cands = {}
    for _, st in ipairs(steps) do cands[#cands + 1] = st end
    if train then cands[#cands + 1] = train end
    for _, st in ipairs(cands) do
      yld()
      local p = dest(st)
      if p and path[1] and eligible(st) and yd(here, p) then
        local slot, best, now, owner, n = bestSlot(st, p)
        if slot then
          local atEnd = (slot == n - 1)
          local movesUp = (inPath[st] == nil and not atEnd) or (inPath[st] and slot == 0 and st ~= path[1])
          if movesUp then
            local nextStep = owner[slot + 2]
            local endExtra = extra(dest(owner[n]) or here, p, nil)
            if slot == 0 then
              st.onWayNote = ("On the way to %s: %s extra now."):format((nextStep and nextStep.title) or "your next step", ct(best))
            else
              st.onWayNote = ("On the way from %s to %s: %s extra%s."):format(owner[slot + 1].title or "?",
                (nextStep and nextStep.title) or "your last step", ct(best), endExtra and (" vs " .. ct(endExtra) .. " if left for last") or "")
            end
            st.onWay = true
            inserts[slot] = inserts[slot] or {}
            table.insert(inserts[slot], { st = st, extra = best })
          end
        end
      end
    end
    -- flight paths you don't have: worth it when the detour is less than the riding it saves you on the steps
    -- already in your list (same fly-or-ride rule the directions use; flight time itself isn't counted)
    if path[1] then
      local dests = {}
      for _, st in ipairs(steps) do
        yld()
        local d = dest(st)
        if d and not st.noLocation and not st.dropped then dests[#dests + 1] = d end
      end
      for _, node in ipairs(WP.Travel.UnlearnedNodes()) do
        yld()
        if not WP.sessionSkip["fp" .. node.name] then
          local fake = {}
          local slot, best, _, owner = bestSlot(fake, node.point)
          local saved, used = WP.Travel.RideSaved(node, here, dests)
          if slot and saved and best < saved then
            local st = { key = "fp" .. node.name, kind = "FLIGHT", title = "Grab the " .. node.name .. " flight path",
              points = { node.point }, point = node.point, onWay = true }
            st.sub = ("%s extra travel; saves %s of riding to %d step%s in your list (flight time not counted)."):format(
              ct(best), ct(saved), used, used == 1 and "" or "s")
            inserts[slot] = inserts[slot] or {}
            table.insert(inserts[slot], { st = st, extra = best })
          end
        end
      end
    end
    if next(inserts) then
      local moved = {}
      for _, list in pairs(inserts) do for _, e in ipairs(list) do moved[e.st] = true end end
      local rest = {}
      for _, st in ipairs(steps) do if not moved[st] then rest[#rest + 1] = st end end
      local function sorted(slot)
        local list = inserts[slot] or {}
        table.sort(list, function(x, y) return x.extra < y.extra end)
        return list
      end
      local out, done = {}, {}
      local function emit(st)
        out[#out + 1] = st
        local i = inPath[st]
        if i and not done[i] then
          done[i] = true
          for _, e in ipairs(sorted(i)) do if e.st ~= train then out[#out + 1] = e.st end end
        end
      end
      for _, e in ipairs(sorted(0)) do if e.st ~= train then emit(e.st) end end
      for _, st in ipairs(rest) do emit(st) end
      steps = out
      local first = sorted(0)[1]
      if first then N.onWay = first.st end
      for _, list in pairs(inserts) do
        for _, e in ipairs(list) do
          if e.st.onWayNote and not (e.st.sub or ""):find(e.st.onWayNote, 1, true) then
            e.st.sub = e.st.onWayNote .. "  " .. (e.st.sub or "")
          end
        end
      end
    end
  end

  mark("10 on the way + flight paths")
  -- Target: your click wins; otherwise keep the current one unless something is clearly better
  local chosen
  if N.locked then
    for _, s in ipairs(steps) do if s.key == N.locked then chosen = s end end
    if train and train.key == N.locked then chosen = train end
    if not chosen then N.locked = nil end
  end
  if not chosen and N.onWay then chosen = N.onWay end
  if not chosen and N.sweep then chosen = steps[1] end
  if not chosen then
    local first = steps[1]
    local cur = N.target and N.target.step
    if cur and first and cur.key ~= first.key and first.score and not (zoneStep and first == zoneStep and zoneStep.forced) then
      for _, s in ipairs(steps) do
        if s.key == cur.key and s.score and s.score <= first.score * 1.25 and not s.tooHigh and not s.groupHold then chosen = s end
      end
    end
    if not chosen then
      -- never point the arrow at a held quest (too high, or needs a group while you're solo)
      for _, s in ipairs(steps) do if not s.tooHigh and not s.groupHold then chosen = s break end end
    end
  end
  if chosen and chosen.noLocation then chosen = nil end

  -- Directions + arrow to the first leg when the target is in another zone
  N.route = nil
  if chosen and chosen.kind ~= "ZONE" and chosen.point and here then
    local czone = zoneOfPoint(chosen.point)
    if czone ~= curZone then
      local lines, first = WP.Travel.Route(chosen.point, WP.MapName(czone), nil)
      N.route = { lines = lines, point = first }
    end
  elseif chosen and chosen.route then
    N.route = { lines = chosen.route, point = chosen.point }
  end

  local display = {}
  if train then display[1] = train end
  for _, s in ipairs(steps) do display[#display + 1] = s end
  N.steps = steps
  N.display = display
  N.train = train
  N.target = chosen and { step = chosen, point = (N.route and N.route.point) or chosen.point } or nil
  N.noPos = not here
  mark("11 target + directions")
  if WP.UI then WP.UI.Update() end
  mark("12 panel redraw")
  if WP.Pins then WP.Pins.Update() end
  mark("13 map pins + waypoint")
end

function N.Lock(key)
  if N.locked == key then N.locked = nil else N.locked = key end
  N.Refresh()
end

-- A skipped PICK UP is saved on this character. If the data says you already meet its required level,
-- a new level can't be why it's missing, so it stays skipped until you restore it. Only a quest whose
-- required level is above the level you skipped it at, or that has no required level in the data, comes
-- back at your next level. Other skips last the session.
local function savedSkips()
  WarriorPathCharDB = WarriorPathCharDB or {}
  WarriorPathCharDB.skipPickup = WarriorPathCharDB.skipPickup or {}
  return WarriorPathCharDB.skipPickup
end
local function keepsPastLevelUp(e)
  return e.rl and e.rl <= (e.lvl or 0)
end
-- returns "restore" (stays until you restore it), the level it comes back at, or nil (not saved)
function N.SkipSavedUntil(key)
  local e = savedSkips()[key]
  if not e then return nil end
  if keepsPastLevelUp(e) then return "restore" end
  return (e.lvl or 0) + 1
end
function N.LoadSkips()
  local db, lvl = savedSkips(), UnitLevel("player")
  for key, e in pairs(db) do
    if keepsPastLevelUp(e) or e.lvl == lvl then WP.sessionSkip[key] = e.title or key else db[key] = nil end
  end
end
function N.ClearSavedSkips()
  local db, n = savedSkips(), 0
  for key in pairs(db) do db[key] = nil; WP.sessionSkip[key] = nil; n = n + 1 end
  return n
end
WP.On("PLAYER_LOGIN", function() N.LoadSkips() end)
WP.On("PLAYER_LEVEL_UP", function(_, newLevel)
  local db, n = savedSkips(), 0
  for key, e in pairs(db) do
    if not keepsPastLevelUp(e) then db[key] = nil; WP.sessionSkip[key] = nil; n = n + 1 end
  end
  if n > 0 then
    WP.Print("level %s: %d skipped pickup%s back in the list.", tostring(newLevel), n, n == 1 and " is" or "s are")
    WP.RequestRefresh(0.5)
  end
end)

function N.Skip(step)
  if not step then return end
  WP.sessionSkip[step.key] = step.title or step.key
  if step.kind == "PICKUP" then
    savedSkips()[step.key] = { lvl = UnitLevel("player"), title = step.title or step.key,
      rl = step.questID and WP.QuestData.RequiredLevel(step.questID) or nil }
  end
  if N.locked == step.key then N.locked = nil end
  N.Refresh()
end

function N.SkipCurrent()
  local t = N.target and N.target.step
  if not t then WP.Print("nothing to skip.") return end
  N.Skip(t)
  local untilLvl = N.SkipSavedUntil(t.key)
  if untilLvl == "restore" then
    WP.Print("skipping '%s' on this character (you meet its level already). Restore it from the Skipped tab or /wpath unskip.", t.title)
  elseif untilLvl then
    WP.Print("skipping '%s' until level %d. Restore it from the Skipped tab or /wpath unskip.", t.title, untilLvl)
  else
    WP.Print("skipping '%s' this session. Restore it from the Skipped tab or /wpath unskip.", t.title)
  end
end

function N.Unskip(key)
  WP.sessionSkip[key] = nil
  savedSkips()[key] = nil
  N.Refresh()
end

-- Opens the game's own Abandon Quest confirmation; nothing is dropped unless you click Accept there.
function N.AskAbandon(questID)
  if QuestMapQuestOptions_AbandonQuest then
    QuestMapQuestOptions_AbandonQuest(questID)
    return
  end
  local last = C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
  C_QuestLog.SetSelectedQuest(questID)
  C_QuestLog.SetAbandonQuest()
  local title = C_QuestLog.GetTitleForQuestID(questID) or ""
  local items = GetAbandonQuestItems and GetAbandonQuestItems()
  if items then StaticPopup_Show("ABANDON_QUEST_WITH_ITEMS", title, items) else StaticPopup_Show("ABANDON_QUEST", title) end
  if last then C_QuestLog.SetSelectedQuest(last) end
end

function N.KeepQuest(questID, on)
  WarriorPathCharDB.keepQuest = WarriorPathCharDB.keepQuest or {}
  WarriorPathCharDB.keepQuest[questID] = on or nil
  N.Refresh()
end

-- What the "typical now" figure is made of: every available quest whose whole trip from where you are
-- (ride to the giver + the quest) is known, best first. Same numbers as the last list update.
function N.PrintEffort()
  N.WhenReady(function()
    local list = {}
    for _, rec in ipairs(QD.Available()) do
      if rec.trip and not rec.dungeon and not (rec.v and rec.v.elite) then list[#list + 1] = { title = QD.QuestName(rec.id), rec = rec } end
    end
    table.sort(list, function(a, b) return a.rec.trip > b.rec.trip end)
    WP.Print("typical now: %s (median of %d quests, ride to the giver included; %s)", V.EffText(N.ref), #list,
      V.Mode() == "time" and "your pace is learned" or "not used until your pace is learned")
    for i, e in ipairs(list) do
      if i > 30 then WP.Print("  ...and %d more", #list - 30) break end
      local v = e.rec.v
      WP.Print("  %s  %s XP%s -> %s", e.title, V.Short(v.chainXP or v.xp),
        (v.chainSteps or 1) > 1 and (" (" .. v.chainSteps .. "-quest chain)") or "", V.EffText(e.rec.trip))
    end
  end)
end

function N.PrintDrops()
  N.WhenReady(function()
    if #(N.drops or {}) == 0 then WP.Print("nothing in your log is worth dropping right now.") return end
    WP.Print("%d quest(s) you could drop (open the Drop tab to abandon with a click):", #N.drops)
    for i, d in ipairs(N.drops) do WP.Print("  %d. %s - %s", i, d.title, table.concat(d.reasons, "; ")) end
  end)
end

function N.ForceInclude(questID, on)
  WarriorPathCharDB.forceInclude = WarriorPathCharDB.forceInclude or {}
  WarriorPathCharDB.forceInclude[questID] = on or nil
  N.Refresh()
end

---------------------------------------------------------------------------
-- Chat reports
---------------------------------------------------------------------------
local function fmtStep(i, st)
  local where = st.noLocation and "no known location" or (st.point and WP.MapName(st.point.map)) or ""
  local costTxt = st.score and V.CostText(st.cost, st.unit) or "not ranked"
  return ("  %d. %s %s  |cff888888[%s | %s XP | %s]|r"):format(i, KIND[st.kind].tag, st.title or "", where,
    V.Short(st.xp), costTxt)
end

function N.PrintAll()
  N.WhenReady(function()
    WP.Print("all %d steps (%s):", #N.display, N.mode == "time" and "ranked by your pace" or "ranked by XP and distance - still learning your pace")
    for i, st in ipairs(N.display) do WP.Print(fmtStep(i, st)) end
  end)
end

function N.PrintSkipped()
  N.WhenReady(function()
    WP.Print("%d quests skipped as low for the effort (typical now: %s):", #N.filtered, V.EffText(N.ref))
    for i, f in ipairs(N.filtered) do
      WP.Print("  %d. %s - %s", i, f.title, f.why or "")
    end
  end)
end

function N.PrintZones()
  N.WhenReady(function()
    WP.Print("zones in your pool at level %d (their level range fits yours), by XP worth doing there:", UnitLevel("player"))
    for i, r in ipairs(N.zoneRanking or {}) do
      local z = r.zone
      WP.Print("  %d. %s (%d-%d)%s: %s XP across %d quests%s", i, z.name, z.min, z.max, r.locked and " |cff69ccf0[locked]|r" or "",
        V.Short(r.xp), r.quests, z.note and (" - " .. z.note) or "")
    end
  end)
end

function N.PrintDungeons()
  N.WhenReady(function()
    WP.Print("dungeons for level %d:", UnitLevel("player"))
    for _, r in ipairs(N.dungeonRanking or {}) do
      local d = r.dungeon
      WP.Print("  |cffa335ee%s|r (%d-%d): %d quest(s) in log, %d to pick up (%s quest XP)", d.name, d.min, d.max, #r.inLog, #r.available, V.Short(r.questXP))
      for _, rec in ipairs(r.available) do
        local pts = QD.StarterPoints(rec)
        local p = pts[1]
        WP.Print("     - %s%s", QD.QuestName(rec.id),
          p and (" from %s, %s %.0f,%.0f"):format(pts.giver or "?", WP.MapName(p.map), p.x * 100, p.y * 100) or "")
      end
      if d.prep then WP.Print("     Prep: %s", d.prep) end
      local cn = WP.ClassDungeonNote(d.name)
      if cn then WP.Print("     %s", cn) end
      if d.route then WP.Print("     Getting there: %s", d.route) end
    end
  end)
end
