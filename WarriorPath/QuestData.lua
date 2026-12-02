-- WarriorPath: quest knowledge.
--  * Your live quest log (always).
--  * QuestieDB's Forever database when installed (quest givers, objectives, turn-ins, prerequisites).
--  * What this addon learns while you play (where you picked up / turned in / progressed quests).
local _, WP = ...
local QD = {}
WP.QuestData = QD

local DB_CONTRACT = 1          -- LibQuestieDB public contract this file was written against
local QDB, NDB, ODB, IDB       -- QuestDB / NpcDB / ObjectDB / ItemDB globals from QuestieDB
local ZoneDB                   -- Questie's ZoneDB module, if Questie itself is loaded
local raceMask, classMask = 0, 0
local completed = {}           -- [questID] = true
local inLog = {}               -- [questID] = log entry
local candidates = {}          -- static scan result: quests that could be offered to you around this level
local scanState = "idle"       -- idle | running | done | nodb
local scanLevel = 0
local cache = { starters = {}, finishers = {}, objectives = {} }

local band = bit and bit.band or function(a, b) -- tiny fallback, never expected to run
  local r, p = 0, 1
  while a > 0 and b > 0 do
    if a % 2 == 1 and b % 2 == 1 then r = r + p end
    a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2
  end
  return r
end

local function safe(fn, ...)
  if not fn then return end
  local ok, a = pcall(fn, ...)
  if ok then return a end
end

---------------------------------------------------------------------------
-- Questie's own "can I do this quest?" check (same one behind "Doable: ..." in Questie's search).
-- Covers inactive holiday events, quests you hid in Questie, blacklisted quests, reputation and
-- profession requirements. Only used if Questie has finished loading; otherwise we fall back to ours.
---------------------------------------------------------------------------
local questieDB, questieGate = nil, "not loaded"
local function questieDoable(id)
  if not questieDB then
    local L = _G.QuestieLoader
    if not (L and L.ImportModule and _G.Questie and _G.Questie.db) then return nil end
    local ok, mod = pcall(L.ImportModule, L, "QuestieDB")
    if not (ok and mod and mod.IsDoable) then return nil end
    questieDB = mod
  end
  local ok, res = pcall(questieDB.IsDoable, id)
  if ok and type(res) == "boolean" then
    questieGate = "active"
    -- Questie can say no for your race when its own data says yes (seen on a Gnome: "Faction requirement"
    -- for quests their givers then offered). When Questie's only reason is the race check and the quest's
    -- race data includes your race, that "no" is ignored; everything else is still checked by WarriorPath.
    if res == false and QD.QuestieRaceWrong(id) then return nil end
    return res
  end
  questieGate = "waiting for Questie to finish loading"
  return nil
end

local raceWrong = {}   -- [questID] = true/false, worked out once per session
QD.raceOverrides = 0
function QD.QuestieRaceWrong(id)
  local v = raceWrong[id]
  if v ~= nil then return v end
  v = false
  local races = QDB and QDB.requiredRaces and select(2, pcall(QDB.requiredRaces, id))
  if type(races) == "number" and races ~= 0 and raceMask and raceMask > 0
     and races % (2 * raceMask) >= raceMask -- arithmetic: QuestieDB's bits above 32 don't survive bit.band
     and questieDB and questieDB.IsDoableVerbose then
    local ok, txt = pcall(questieDB.IsDoableVerbose, id, false, true, true)
    if ok and type(txt) == "string" and (txt:find("Race requirement", 1, true) or txt:find("Faction requirement", 1, true)) then
      v = true
      QD.raceOverrides = QD.raceOverrides + 1
    end
  end
  raceWrong[id] = v
  return v
end

-- Quests a giver has actually offered you (per character). The game showing you the quest is the final
-- word: such a quest skips the race/class data and Questie's "not available" verdict, which can be wrong
-- for a character (seen: a Gnome told "Faction requirement" for a quest Hamish Bergwort offered).
local function offeredDB()
  WarriorPathCharDB = WarriorPathCharDB or {}
  WarriorPathCharDB.offered = WarriorPathCharDB.offered or {}
  return WarriorPathCharDB.offered
end

-- Not worth an arrow while leveling even when available (reputation cloth turn-ins).
local function isJunkQuest(name)
  return name and name:find("^A Donation of ") ~= nil
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
function QD.HasDB() return QDB ~= nil end

function QD.Init()
  local lib = _G.LibQuestieDB
  if lib and lib.RequireContract then
    local ok, msg = lib.RequireContract(DB_CONTRACT)
    if ok then
      QDB, NDB, ODB, IDB = lib.Quest or _G.QuestDB, lib.Npc or _G.NpcDB, lib.Object or _G.ObjectDB, lib.Item or _G.ItemDB
    else
      WP.Print(msg or "QuestieDB version mismatch - running on your quest log only.")
    end
  end
  if _G.QuestieLoader and _G.QuestieLoader.ImportModule then
    ZoneDB = safe(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "ZoneDB")
  end

  local _, _, raceId = UnitRace("player")
  if QDB and lib.Enum and lib.Enum.raceMaskById then raceMask = lib.Enum.raceMaskById[raceId] or 0 end
  if raceMask == 0 and raceId then raceMask = 2 ^ (raceId - 1) end
  local _, classToken, classId = UnitClass("player")
  local keys = QDB and lib.Enum and lib.Enum.classKeys
  classMask = (keys and classToken and keys[classToken]) or 2 ^ ((classId or 1) - 1)

  QD.RebuildCompleted()
  QD.ReadLog()
  if QDB then QD.Rescan() else scanState = "nodb" end
end

function QD.PrintStatus()
  WP.Print("QuestieDB: %s | Questie availability check: %s | Questie ZoneDB: %s | scan: %s (%d quests near your level) | learned spots: %d quests",
    QDB and "yes" or "NOT FOUND (arrow uses your quest log + learned spots only)", questieGate,
    ZoneDB and "yes" or "no (using built-in map table)", scanState, #candidates,
    (function() local n = 0 for _ in pairs(WarriorPathCharDB.learned) do n = n + 1 end return n end)())
  if QD.raceOverrides and QD.raceOverrides > 0 then
    WP.Print("Questie said 'not your race' for %d quest(s) whose own race data includes you - those were kept.", QD.raceOverrides)
  end
end

---------------------------------------------------------------------------
-- Zones
---------------------------------------------------------------------------
function QD.AreaToMap(areaId)
  if not areaId then return end
  if ZoneDB and ZoneDB.GetUiMapIdByAreaId then
    local m = safe(ZoneDB.GetUiMapIdByAreaId, ZoneDB, areaId)
    if m and m ~= 0 then return m end
  end
  return WP.AreaToUiMap[areaId]
end

-- spawns: { [areaId] = { {x, y}, ... } } in 0-100 percentages
local function addSpawns(out, spawns, label, limit)
  if type(spawns) ~= "table" then return end
  local added = 0
  for areaId, list in pairs(spawns) do
    local map = QD.AreaToMap(areaId)
    if map and type(list) == "table" then
      local step = math.max(1, math.floor(#list / (limit or 40)))
      for i = 1, #list, step do
        local c = list[i]
        if c and c[1] and c[1] >= 0 and c[2] >= 0 then
          out[#out + 1] = { map = map, x = c[1] / 100, y = c[2] / 100, label = label }
          added = added + 1
        end
      end
    end
  end
  return added
end

local function npcPoints(out, npcId, limit)
  local name = safe(NDB.name, npcId)
  addSpawns(out, safe(NDB.spawns, npcId), name, limit)
  return name
end

function QD.NpcPoints(npcId, limit)
  local out = {}
  local name = npcPoints(out, npcId, limit)
  return out, name
end

local function objectPoints(out, objId, limit)
  local name = safe(ODB.name, objId)
  addSpawns(out, safe(ODB.spawns, objId), name, limit)
  return name
end

---------------------------------------------------------------------------
-- Completed quests + quest log
---------------------------------------------------------------------------
function QD.RebuildCompleted()
  wipe(completed)
  local ids = safe(C_QuestLog.GetAllCompletedQuestIDs)
  if ids then for _, id in ipairs(ids) do completed[id] = true end end
end

function QD.IsDone(id)
  if completed[id] then return true end
  if C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(id) then
    completed[id] = true
    return true
  end
  return false
end

function QD.InLog(id) return inLog[id] end

local trivialCache
local function trivialRangeCached()
  if not trivialCache then
    local ok, r = pcall(UnitQuestTrivialLevelRange or function() end, "player")
    trivialCache = (ok and type(r) == "number" and r > 0) and r or 8
  end
  return trivialCache
end

function QD.ReadLog()
  wipe(inLog)
  local list, header = {}, nil
  local n = C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or 0
  for i = 1, n do
    local info = C_QuestLog.GetInfo(i)
    if info then
      if info.isHeader then
        header = info.title
      elseif not info.isHidden and info.questID and info.questID > 0 then
        local id = info.questID
        local e = {
          id = id, title = info.title, header = header, level = info.level,
          complete = (C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(id)) or C_QuestLog.IsComplete(id) or false,
          failed = C_QuestLog.IsFailed and C_QuestLog.IsFailed(id) or false,
          objectives = C_QuestLog.GetQuestObjectives(id) or {},
        }
        local lvl = UnitLevel("player")
        e.lowXP = info.level and info.level > 0 and info.level < lvl - trivialRangeCached()
        inLog[id] = e
        list[#list + 1] = e
      end
    end
  end
  QD.log = list
  return list
end

---------------------------------------------------------------------------
-- Static scan of QuestieDB (coroutine, spread over frames)
---------------------------------------------------------------------------
local function trivialRange()
  local r = UnitQuestTrivialLevelRange and safe(UnitQuestTrivialLevelRange, "player")
  return (type(r) == "number" and r > 0) and r or 8
end
QD.TrivialRange = trivialRange

local function isClassOnly(cls)
  if not cls or cls == 0 or band(cls, classMask) == 0 then return false end
  local lib = _G.LibQuestieDB
  local all = lib and lib.Enum and lib.Enum.classKeys and lib.Enum.classKeys.ALL_CLASSES
  return cls ~= all and cls == classMask -- class quest only when it's for your class alone
end

-- "has a real value": not nil, not 0, not an empty table
local function has(v)
  if v == nil or v == 0 or v == false then return false end
  if type(v) == "table" then return next(v) ~= nil end
  return true
end

local function scanQuest(id, lvl, gray, maxReq)
  local rlvl = safe(QDB.requiredLevel, id) or 0
  if rlvl > (maxReq or lvl + 2) then return end
  local qlvl = safe(QDB.questLevel, id) or rlvl
  if qlvl > 0 and qlvl < lvl - gray then return end -- gray at this level: little XP
  if qlvl <= 0 and rlvl < lvl - gray then return end
  local offered = offeredDB()[id]
  local races = safe(QDB.requiredRaces, id) or 0
  if not offered and races ~= 0 and band(races, raceMask) == 0 then return end
  local cls = safe(QDB.requiredClasses, id) or 0
  if not offered and cls ~= 0 and band(cls, classMask) == 0 then return end
  -- profession / reputation / spell / item gates: only offered when Questie can confirm you qualify
  local gated = not offered and (has(safe(QDB.requiredSkill, id)) or has(safe(QDB.requiredMinRep, id)) or has(safe(QDB.requiredMaxRep, id))
     or has(safe(QDB.requiredSpell, id)) or has(safe(QDB.requiredSourceItems, id)))
  if isJunkQuest(safe(QDB.name, id)) then return end
  local sflags = safe(QDB.specialFlags, id) or 0
  if band(sflags, 1) ~= 0 then return end -- repeatable
  local starts = safe(QDB.startedBy, id)
  if not starts then return end
  local npcs, objs = starts[1], starts[2]
  if not ((npcs and #npcs > 0) or (objs and #objs > 0)) then return end
  local zoneOrSort = safe(QDB.zoneOrSort, id)
  return {
    id = id, rlvl = rlvl, qlvl = qlvl, npcs = npcs, objs = objs,
    zoneOrSort = zoneOrSort, classQuest = isClassOnly(cls), gated = gated,
    dungeon = zoneOrSort and zoneOrSort > 0 and WP.DungeonForArea(zoneOrSort) or nil,
  }
end

function QD.Rescan(verbose)
  if not QDB then scanState = "nodb"; if verbose then QD.PrintStatus() end return end
  if scanState == "running" then return end
  scanState = "running"
  local lvl = UnitLevel("player")
  local gray = trivialRange()
  local ids = safe(QDB.GetAllIds) or {}
  local found = {}
  WP.StartJob("QuestieDB scan", function()
    for i = 1, #ids do
      WP.MaybeYield()
      local ok, rec = pcall(scanQuest, ids[i], lvl, gray)
      if ok and rec then found[#found + 1] = rec end
    end
  end, function()
    candidates = found
    scanState, scanLevel = "done", lvl
    wipe(cache.starters)
    if verbose then WP.Print("found %d quests around level %d in QuestieDB.", #found, lvl) end
    WP.RequestRefresh(0)
  end, function() scanState = "done" end)
end

-- Wider scan for the projection: every quest you could still do up to level 60.
local planScan = { state = "idle", recs = nil }
function QD.ScanToMax(onDone)
  if not QDB then onDone({}) return end
  if planScan.state == "done" and planScan.level == UnitLevel("player") then onDone(planScan.recs) return end
  if planScan.state == "running" then table.insert(planScan.waiting, onDone) return end
  planScan.state, planScan.waiting = "running", { onDone }
  local lvl, gray = UnitLevel("player"), trivialRange()
  local ids = safe(QDB.GetAllIds) or {}
  local found = {}
  planScan.i, planScan.n = 0, #ids
  local function finish()
    planScan.state, planScan.recs, planScan.level = "done", found, lvl
    for _, cb in ipairs(planScan.waiting) do cb(found) end
  end
  WP.StartJob("plan scan", function()
    for i = 1, #ids do
      WP.MaybeYield()
      planScan.i = i
      local id = ids[i]
      if not completed[id] then
        local ok, rec = pcall(scanQuest, id, lvl, gray, 60)
        if ok and rec then found[#found + 1] = rec end
      end
    end
  end, finish, finish)
end

function QD.PlanScanProgress() return planScan.i, planScan.n end

function QD.PrereqsMet(rec, doneFn)
  if rec.pre == nil then
    local id = rec.id
    rec.pre = {
      group = safe(QDB.preQuestGroup, id), single = safe(QDB.preQuestSingle, id),
      excl = safe(QDB.exclusiveTo, id), crumbFor = safe(QDB.breadcrumbForQuestId, id),
      maxLvl = safe(QDB.requiredMaxLevel, id), untilDone = safe(QDB.availableUntilCompleted, id),
    }
  end
  local p = rec.pre
  for _, q in ipairs(p.group or {}) do if not doneFn(q) then return false end end
  if p.single and #p.single > 0 then
    local any = false
    for _, q in ipairs(p.single) do if doneFn(q) then any = true end end
    if not any then return false end
  end
  for _, q in ipairs(p.excl or {}) do if doneFn(q) then return false end end
  return true
end

function QD.QuestieAllows(id) return questieDoable(id) ~= false end

-- Open Questie's own "Quest Details" window for a quest (the same window as clicking a quest in
-- Questie's Journey search): giver, levels, prerequisites and Questie's "Doable:" verdict.
-- Returns true if it opened, or false plus the reason.
function QD.OpenInQuestie(id)
  if not id then return false, "no quest id on this row" end
  local L, Q = _G.QuestieLoader, _G.Questie
  if not (L and L.ImportModule and Q) then return false, "Questie isn't loaded" end
  if not Q.started then return false, "Questie is still loading - try again in a moment" end
  local ok, mod = pcall(L.ImportModule, L, "QuestieSearchResults")
  if not (ok and mod and mod.GetDetailFrame) then return false, "this Questie version has no quest details window" end
  local ok2, err = pcall(mod.GetDetailFrame, mod, "quest", id)
  if not ok2 then return false, "Questie error: " .. tostring(err) end
  return true
end

---------------------------------------------------------------------------
-- Availability (dynamic: depends on what you've done and what you hold)
---------------------------------------------------------------------------
local function allDone(list)
  if not list then return true end
  for _, q in ipairs(list) do if not QD.IsDone(q) then return false end end
  return true
end
local function anyDone(list)
  if not list or #list == 0 then return true end
  for _, q in ipairs(list) do if QD.IsDone(q) then return true end end
  return false
end
local function noneTaken(list)
  if not list then return true end
  for _, q in ipairs(list) do if QD.IsDone(q) or inLog[q] then return false end end
  return true
end

---------------------------------------------------------------------------
-- What givers actually offer (measured, per character)
-- When you talk to an NPC, the game lists every quest it offers you. A quest QuestieDB says this NPC
-- starts, that we'd otherwise call available, but that isn't in the list, is marked "not offered at
-- level X" and hidden until you level up or turn in one of its prerequisite quests. Seeing it offered
-- again removes the mark. Quests in the game's low-level (trivial) range are never marked, because the
-- game can hide those from the list.
---------------------------------------------------------------------------
local function notOfferedDB()
  WarriorPathCharDB = WarriorPathCharDB or {}
  WarriorPathCharDB.notOffered = WarriorPathCharDB.notOffered or {}
  return WarriorPathCharDB.notOffered
end
function QD.NotOffered(id) return notOfferedDB()[id] end

local isAvailable -- defined below

-- remember quests the game showed you as offered; add any the level-window scan left out
function QD.RememberOffered(ids)
  local db, added = offeredDB(), false
  local lvl, gray = UnitLevel("player"), trivialRange()
  for id in pairs(ids) do
    if not db[id] then
      db[id] = true
      added = true
      if QDB then
        local known = false
        for _, rec in ipairs(candidates) do if rec.id == id then known = true; rec.gated = false break end end
        if not known then
          local ok, rec = pcall(scanQuest, id, lvl, gray)
          if ok and rec then candidates[#candidates + 1] = rec end
        end
      end
    end
  end
  if added then WP.RequestRefresh(0.2) end
end
function QD.WasOffered(id) return offeredDB()[id] == true end

local function learnOffers(offered)
  QD.RememberOffered(offered)
  local guid = UnitGUID("npc")
  if not (guid and WP.Usable(guid)) then return end
  local unitType, _, _, _, _, idStr = strsplit("-", guid)
  if unitType ~= "Creature" then return end
  local npcId = tonumber(idStr or "")
  if not npcId then return end
  local lvl, gray = UnitLevel("player"), trivialRange()
  local db, changed = notOfferedDB(), false
  for _, rec in ipairs(candidates) do
    local starts = false
    for _, n in ipairs(rec.npcs or {}) do if n == npcId then starts = true break end end
    if starts then
      if offered[rec.id] then
        if db[rec.id] then db[rec.id] = nil; changed = true end
      elseif not db[rec.id]
          and not (rec.qlvl > 0 and rec.qlvl < lvl - gray) and isAvailable(rec, lvl, true) then
        db[rec.id] = { lvl = lvl, npc = UnitName("npc") }
        changed = true
        local rl = safe(QDB.requiredLevel, rec.id)
        WP.Print("%s doesn't offer %s to you at level %d - %s.", UnitName("npc") or "This NPC", QD.QuestName(rec.id) or ("quest " .. rec.id), lvl,
          (rl and rl > 0 and rl <= lvl) and "hidden until they offer it (you meet its level already)" or "hidden until you level up")
      end
    end
  end
  if changed then WP.RequestRefresh(0.2) end
end

-- The quest window itself: the quest it shows is offered to you (from an NPC, an object, an item or a party
-- member sharing it). Runs before AutoQuest's accept (QuestData.lua loads first).
WP.On("QUEST_DETAIL", function()
  local id = GetQuestID and GetQuestID()
  if id and WP.Usable(id) and id > 0 then QD.RememberOffered({ [id] = true }) end
end)

-- Runs before AutoQuest's handlers (QuestData.lua loads first), so the lists are read before anything is picked.
WP.On("GOSSIP_SHOW", function()
  if not (C_GossipInfo and C_GossipInfo.GetAvailableQuests) then return end
  local offered = {}
  for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
    if not q.questID then return end -- can't tell which quests these are: learn nothing
    offered[q.questID] = true
  end
  learnOffers(offered)
end)
WP.On("QUEST_GREETING", function()
  if not (GetNumAvailableQuests and GetAvailableQuestInfo) then return end
  local offered = {}
  for i = 1, (GetNumAvailableQuests() or 0) do
    local qid = select(5, GetAvailableQuestInfo(i))
    if not qid then return end
    offered[qid] = true
  end
  learnOffers(offered)
end)

function isAvailable(rec, lvl, ignoreOffers)
  local id = rec.id
  if rec.rlvl > lvl or inLog[id] or QD.IsDone(id) then return false end
  if not ignoreOffers then
    local no = notOfferedDB()[id]
    if no then return false end
  end
  if WP.sessionSkip and WP.sessionSkip["q" .. id] then return false end
  local doable = offeredDB()[id] and true or questieDoable(id) -- a giver offered it to you: that's the answer
  if doable == false then return false end
  if doable == nil and rec.gated then return false end -- can't verify without Questie
  if rec.pre == nil then
    rec.pre = {
      group = safe(QDB.preQuestGroup, id), single = safe(QDB.preQuestSingle, id),
      excl = safe(QDB.exclusiveTo, id), crumbFor = safe(QDB.breadcrumbForQuestId, id),
      maxLvl = safe(QDB.requiredMaxLevel, id), untilDone = safe(QDB.availableUntilCompleted, id),
    }
  end
  local p = rec.pre
  if p.maxLvl and p.maxLvl > 0 and lvl > p.maxLvl then return false end
  if not allDone(p.group) or not anyDone(p.single) or not noneTaken(p.excl) then return false end
  if has(p.crumbFor) and (QD.IsDone(p.crumbFor) or inLog[p.crumbFor]) then return false end
  if has(p.untilDone) and QD.IsDone(p.untilDone) then return false end
  return true
end

-- One quest, any level: can YOU pick it up now, and if not, why? (party mode: "Sean has X - can you?")
-- Same checks as isAvailable, plus race/class. Returns code, extra:
--   "log" in your log | "done" | "race" / "class" not for you | "level", required level |
--   "offered", level it wasn't offered at | "questie" Questie says no | "prereq", { missing quest ids } |
--   "exclusive" an alternative was taken | "maxlevel" | "ok" you can pick it up | "nodb"
function QD.Explain(id)
  if not QDB then return "nodb" end
  local lvl = UnitLevel("player")
  if inLog[id] then return "log" end
  if QD.IsDone(id) then return "done" end
  local offered = offeredDB()[id]
  local races = safe(QDB.requiredRaces, id) or 0
  if not offered and races ~= 0 and band(races, raceMask) == 0 then return "race" end
  local cls = safe(QDB.requiredClasses, id) or 0
  if not offered and cls ~= 0 and band(cls, classMask) == 0 then return "class" end
  local rlvl = safe(QDB.requiredLevel, id) or 0
  if rlvl > lvl then return "level", rlvl end
  local no = notOfferedDB()[id]
  if no then return "offered", no.lvl end
  local maxLvl = safe(QDB.requiredMaxLevel, id)
  if maxLvl and maxLvl > 0 and lvl > maxLvl then return "maxlevel", maxLvl end
  local missing = {}
  for _, q in ipairs(safe(QDB.preQuestGroup, id) or {}) do if not QD.IsDone(q) then missing[#missing + 1] = q end end
  local single = safe(QDB.preQuestSingle, id)
  if single and #single > 0 and not anyDone(single) then
    for _, q in ipairs(single) do missing[#missing + 1] = q end
  end
  if #missing > 0 then return "prereq", missing end
  if not noneTaken(safe(QDB.exclusiveTo, id)) then return "exclusive" end
  if not offered and questieDoable(id) == false then return "questie" end
  return "ok"
end

-- /wpath check <quest id or name>: everything WarriorPath and Questie say about one quest, for diagnosis
function QD.Check(arg)
  local id = tonumber(arg or "")
  if not id and arg and arg ~= "" then
    local f = arg:lower()
    for _, e in ipairs(QD.log or {}) do if (e.title or ""):lower():find(f, 1, true) then id = e.id break end end
    if not id then for _, rec in ipairs(candidates) do if (QD.QuestName(rec.id) or ""):lower():find(f, 1, true) then id = rec.id break end end end
  end
  local raceName, raceFile, raceId = UnitRace("player")
  local lib = _G.LibQuestieDB
  local libMask = lib and lib.Enum and lib.Enum.raceMaskById and lib.Enum.raceMaskById[raceId]
  WP.Print("you: %s (%s, race ID %s) - race value in QuestieDB: %s, WarriorPath uses: %s", tostring(raceName), tostring(raceFile),
    tostring(raceId), tostring(libMask), tostring(raceMask))
  if not id then WP.Print("no quest found for '%s' - use the quest ID (Questie's quest window shows it) or part of its name.", tostring(arg)) return end
  WP.Print("quest %d: %s", id, tostring(QD.QuestName(id)))
  if not QDB then WP.Print("  QuestieDB not loaded") return end
  local races = safe(QDB.requiredRaces, id)
  WP.Print("  required races value: %s | required level %s | quest level %s", tostring(races), tostring(safe(QDB.requiredLevel, id)), tostring(safe(QDB.questLevel, id)))
  if races and races ~= 0 and raceMask then
    WP.Print("  race check: WarriorPath %s, by arithmetic %s", band(races, raceMask) ~= 0 and "pass" or "FAIL",
      (races % (2 * raceMask) >= raceMask) and "pass" or "FAIL")
  end
  local L = _G.QuestieLoader
  if L and L.ImportModule and _G.Questie then
    local okP, qp = pcall(L.ImportModule, L, "QuestiePlayer")
    if okP and qp and qp.HasRequiredRace and races then
      local okR, r = pcall(qp.HasRequiredRace, races)
      WP.Print("  Questie race check (fresh): %s", okR and tostring(r) or ("error: " .. tostring(r)))
    end
    local okD, qdb = pcall(L.ImportModule, L, "QuestieDB")
    if okD and qdb then
      if qdb.IsDoable then local ok, r = pcall(qdb.IsDoable, id) WP.Print("  Questie IsDoable: %s", ok and tostring(r) or ("error: " .. tostring(r))) end
      if qdb.IsDoableVerbose then local ok, r = pcall(qdb.IsDoableVerbose, id, false, true, true) WP.Print("  Questie says: %s", ok and tostring(r) or ("error: " .. tostring(r))) end
    end
  else
    WP.Print("  Questie not loaded")
  end
  WP.Print("  Questie's race verdict overridden (it contradicts the quest's own race data): %s", QD.QuestieRaceWrong(id) and "yes" or "no")
  local code, extra = QD.Explain(id)
  WP.Print("  WarriorPath: %s%s | offered to you before: %s | in the scan: %s", code,
    type(extra) == "table" and (" " .. table.concat(extra, ",")) or (extra and (" " .. tostring(extra)) or ""),
    offeredDB()[id] and "yes" or "no",
    (function() for _, rec in ipairs(candidates) do if rec.id == id then return "yes" end end return "no" end)())
  local high, why = QD.TooHigh(id, QD.InLog(id), UnitLevel("player"))
  if high then WP.Print("  %s", why) end
end

-- A pickup record for any quest (not just the ones the level-window scan kept), for party mode
function QD.RecFor(id)
  if not QDB then return nil end
  for _, rec in ipairs(candidates) do if rec.id == id then return rec end end
  local starts = safe(QDB.startedBy, id)
  if not starts then return nil end
  local zoneOrSort = safe(QDB.zoneOrSort, id)
  local rlvl = safe(QDB.requiredLevel, id) or 0
  return { id = id, rlvl = rlvl, qlvl = safe(QDB.questLevel, id) or rlvl, npcs = starts[1], objs = starts[2],
    zoneOrSort = zoneOrSort, dungeon = zoneOrSort and zoneOrSort > 0 and WP.DungeonForArea(zoneOrSort) or nil }
end

-- /wpath why: for every quest the scan found around your level, the first reason it isn't available
-- (same checks, same order as isAvailable). Returns { {reason, count, examples}... }, total
function QD.WhyNot()
  local lvl = UnitLevel("player")
  local order, byReason = {}, {}
  local function note(reason, rec)
    local r = byReason[reason]
    if not r then r = { reason = reason, count = 0, examples = {} }; byReason[reason] = r; order[#order + 1] = r end
    r.count = r.count + 1
    if #r.examples < 3 then r.examples[#r.examples + 1] = QD.QuestName(rec.id) end
  end
  for _, rec in ipairs(candidates) do
    local id = rec.id
    local no = notOfferedDB()[id]
    local doable
    if rec.rlvl > lvl then note("needs a higher level", rec)
    elseif inLog[id] then note("already in your quest log", rec)
    elseif QD.IsDone(id) then note("already done", rec)
    elseif no then note("not offered by its giver when you talked to them", rec)
    elseif WP.sessionSkip and WP.sessionSkip["q" .. id] then note("skipped this session", rec)
    else
      doable = offeredDB()[id] and true or questieDoable(id)
      if doable == false then note("Questie says not available to you now", rec)
      elseif doable == nil and rec.gated then note("can't check without Questie", rec)
      elseif not isAvailable(rec, lvl) then note("prerequisite / exclusive / level cap", rec)
      else note("AVAILABLE", rec) end
    end
  end
  return order, #candidates, scanState
end

-- Quests you can pick up now: { rec, name } (static candidates filtered by your history + log)
function QD.Available()
  local out = {}
  if scanState ~= "done" then return out end
  local lvl = UnitLevel("player")
  if lvl ~= scanLevel then QD.Rescan() end
  for _, rec in ipairs(candidates) do
    WP.MaybeYield()
    if isAvailable(rec, lvl) then out[#out + 1] = rec end
  end
  return out
end

function QD.QuestName(id)
  local e = inLog[id]
  if e then return e.title end
  return (QDB and safe(QDB.name, id)) or (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) or ("Quest " .. id)
end

function QD.QuestZoneArea(id)
  return QDB and safe(QDB.zoneOrSort, id) or nil
end

function QD.IsClassQuest(id)
  local cls = QDB and safe(QDB.requiredClasses, id)
  return isClassOnly(cls)
end

---------------------------------------------------------------------------
-- Points: where to go for a quest
---------------------------------------------------------------------------
local function learnedPoints(id, kind)
  local l = WarriorPathCharDB.learned[id]
  local src = l and l[kind]
  if not src then return {} end
  local out = {}
  for _, p in ipairs(src) do out[#out + 1] = { map = p[1], x = p[2], y = p[3], label = p[4], learned = true } end
  return out
end

function QD.StarterPoints(rec)
  local pts = cache.starters[rec.id]
  if pts then return pts end
  pts = {}
  local names = {}
  for _, npc in ipairs(rec.npcs or {}) do
    local friendly = safe(NDB.friendlyToFaction, npc)
    if not friendly or friendly:find("A", 1, true) then
      names[#names + 1] = npcPoints(pts, npc, 10)
    end
  end
  for _, obj in ipairs(rec.objs or {}) do names[#names + 1] = objectPoints(pts, obj, 10) end
  pts.giver = names[1]
  cache.starters[rec.id] = pts
  return pts
end

function QD.FinisherPoints(id)
  local pts = cache.finishers[id]
  if pts then return pts end
  pts = {}
  if QDB then
    local fin = safe(QDB.finishedBy, id)
    if fin then
      for _, npc in ipairs(fin[1] or {}) do pts.npc = pts.npc or npcPoints(pts, npc, 10) end
      for _, obj in ipairs(fin[2] or {}) do pts.npc = pts.npc or objectPoints(pts, obj, 10) end
    end
  end
  if #pts == 0 then
    for _, p in ipairs(learnedPoints(id, "finisher")) do pts[#pts + 1] = p end -- where you actually turned it in before
  end
  if #pts > 0 then cache.finishers[id] = pts end -- don't cache "unknown": a learned spot may appear later
  return pts
end

-- Static objective groups from QuestieDB: { {name=, points={...}}, ... }
local function objectiveGroups(id)
  local g = cache.objectives[id]
  if g then return g end
  g = {}
  local obj = QDB and safe(QDB.objectives, id)
  if obj then
    for _, c in ipairs(obj[1] or {}) do
      local pts = {}; local n = npcPoints(pts, c[1], 30)
      g[#g + 1] = { name = c[2] or n, alt = n, points = pts, kind = "kill", count = c[3] or 1, npcs = { c[1] } }
    end
    for _, o in ipairs(obj[2] or {}) do
      local pts = {}; local n = objectPoints(pts, o[1], 30)
      g[#g + 1] = { name = o[2] or n, alt = n, points = pts, kind = "object", count = o[3] or 1 }
    end
    -- the quest's own zone: item sources outside it are only used if none are inside it
    local qzone = QD.AreaToMap(safe(QDB.zoneOrSort, id))
    qzone = qzone and WP.ZoneOf(qzone)
    for _, it in ipairs(obj[3] or {}) do
      local pts = {}
      local itemName = IDB and safe(IDB.name, it[1])
      local drops = IDB and safe(IDB.npcDrops, it[1]) or {}
      local odrops = IDB and safe(IDB.objectDrops, it[1]) or {}
      -- common items (cloth etc.) come from all over the world: not a place to go
      local generic = (#drops + #odrops) > 10
      if not generic then
        for i = 1, #drops do npcPoints(pts, drops[i], 12) end
        for i = 1, #odrops do objectPoints(pts, odrops[i], 12) end
        if qzone then
          local inZone = {}
          for _, p in ipairs(pts) do if WP.ZoneOf(p.map) == qzone then inZone[#inZone + 1] = p end end
          if #inZone > 0 then pts = inZone end
        end
      end
      g[#g + 1] = { name = it[2] or itemName, alt = itemName, points = pts, count = it[3] or 1, generic = generic,
        kind = (#drops == 0 and #odrops > 0) and "object" or "item", npcs = drops, fromObjects = #odrops > 0 }
    end
    for _, kc in ipairs(obj[5] or {}) do
      local pts = {}
      for i, npc in ipairs(kc[1] or {}) do if i <= 6 then npcPoints(pts, npc, 15) end end
      g[#g + 1] = { name = kc[3] or (safe(NDB.name, kc[2])), points = pts, kind = "kill", count = kc[4] or 1, npcs = kc[1] }
    end
  end
  local trig = QDB and safe(QDB.triggerEnd, id)
  if trig and trig[2] then
    local pts = {}; addSpawns(pts, trig[2], trig[1], 10)
    g[#g + 1] = { name = trig[1], points = pts, kind = "explore", count = 1 }
  end
  cache.objectives[id] = g
  return g
end

local function textMatches(live, name)
  if not (live and name) then return false end
  return live:lower():find(name:lower(), 1, true) ~= nil
end

QD.ObjectiveGroups = objectiveGroups

---------------------------------------------------------------------------
-- Too high for you yet? (user rule: hold anything 3+ levels above you)
--  * objectives on real (hostile) monsters - kill them or loot from them: the lowest-level monster that
--    can do it (QuestieDB minLevel) must be less than 3 levels above you
--  * everything else - objects, places, friendly "credit" NPCs like the Andorhal towers, items from
--    objects: the quest's own level must be less than 3 above you (orange/red quests are held)
--  * deliveries and talk-to quests (no objectives): never held
-- Only objectives you haven't finished count. Returns the level you can do it at (nil = no limit) + why.
---------------------------------------------------------------------------
QD.TOO_HIGH = 3
local npcLvl = {}
local function hostileMinLevel(npcs)
  local best, who
  for _, npc in ipairs(npcs or {}) do
    local c = npcLvl[npc]
    if c == nil then
      local friendly = safe(NDB.friendlyToFaction, npc)
      local hostile = not (friendly and friendly:find("A", 1, true))
      local lv = hostile and safe(NDB.minLevel, npc) or nil
      c = (lv and lv > 0) and { lv, safe(NDB.name, npc) } or false
      npcLvl[npc] = c
    end
    if c and (not best or c[1] < best) then best, who = c[1], c[2] end
  end
  return best, who
end

-- the quest's required level from the data, or nil when the data has none
function QD.RequiredLevel(id)
  local rl = QDB and safe(QDB.requiredLevel, id)
  if type(rl) == "number" and rl > 0 then return rl end
end

function QD.ReadyLevel(id, entry)
  if not QDB then return nil end
  local groups = objectiveGroups(id)
  if #groups == 0 then return nil end
  local qlvl = (entry and entry.level and entry.level > 0 and entry.level) or safe(QDB.questLevel, id)
  local need, why
  local function raise(lv, text)
    if lv and (not need or lv > need) then need, why = lv, text end
  end
  for _, grp in ipairs(groups) do
    local finished = false
    if entry then
      for _, lo in ipairs(entry.objectives or {}) do
        if (textMatches(lo.text, grp.name) or textMatches(lo.text, grp.alt)) and lo.finished then finished = true end
      end
    end
    if not finished and not grp.generic then
      local mob, who = nil, nil
      if grp.kind == "kill" or grp.kind == "item" then mob, who = hostileMinLevel(grp.npcs) end
      if mob and not grp.fromObjects then
        raise(mob - (QD.TOO_HIGH - 1), ("%s is level %d"):format(who or grp.name or "the monster", mob))
      elseif qlvl and qlvl > 0 then
        raise(qlvl - (QD.TOO_HIGH - 1), ("level %d quest"):format(qlvl))
      end
    end
  end
  return need, why
end

-- Green or gray for you, by the game's own difficulty colour (the one on the quest's title). False when
-- the game can't tell.
function QD.EasyForYou(id)
  local lv = QD.QuestLevel(id)
  if not (lv and GetQuestDifficultyColor and QuestDifficultyColors) then return false end
  local ok, c = pcall(GetQuestDifficultyColor, lv)
  if not (ok and type(c) == "table") then return false end
  for _, name in ipairs({ "standard", "trivial" }) do
    local d = QuestDifficultyColors[name]
    if d and (c == d or (c.r == d.r and c.g == d.g and c.b == d.b)) then return true end
  end
  return false
end

-- The quest's level (your log's value first, else QuestieDB) - for the game's difficulty colour
function QD.QuestLevel(id)
  local e = inLog[id]
  if e and e.level and e.level > 0 then return e.level end
  local l = QDB and safe(QDB.questLevel, id)
  if l and l > 0 then return l end
end

-- true + text when the quest is held for now at your level
function QD.TooHigh(id, entry, lvl)
  local need, why = QD.ReadyLevel(id, entry)
  if need and need > (lvl or UnitLevel("player")) then
    return true, ("too high: %s - ready at level %d"):format(why, need), need
  end
  return false
end

-- Raw field read (nil-safe) for the value model
function QD.Field(id, field)
  if not (QDB and QDB[field]) then return nil end
  return safe(QDB[field], id)
end

-- Questie's QuestieDB module (tags like Elite/Dungeon), if Questie is loaded
function QD.QuestieModule()
  if questieDB then return questieDB end
  local L = _G.QuestieLoader
  if L and L.ImportModule and _G.Questie then
    local ok, mod = pcall(L.ImportModule, L, "QuestieDB")
    if ok and mod and mod.IsDoable then questieDB = mod end
  end
  return questieDB
end

function QD.Candidates() return candidates end
function QD.ScanState() return scanState end

-- Points for the unfinished parts of a quest in your log.
function QD.ObjectivePoints(entry)
  local id = entry.id
  local out = {}
  local groups = objectiveGroups(id)
  for _, grp in ipairs(groups) do
    local finished = false
    for _, lo in ipairs(entry.objectives) do
      if (textMatches(lo.text, grp.name) or textMatches(lo.text, grp.alt)) and lo.finished then finished = true end
    end
    if not finished then
      for _, p in ipairs(grp.points) do out[#out + 1] = p end
    end
  end
  -- The game's own waypoint data (Forever may or may not supply it for a given quest)
  if #out == 0 and C_QuestLog.GetNextWaypoint then
    local map, x, y = safe(C_QuestLog.GetNextWaypoint, id)
    if map and x and y then out[#out + 1] = { map = map, x = x, y = y, label = "quest waypoint" } end
  end
  if #out == 0 then
    for _, p in ipairs(learnedPoints(id, "progress")) do out[#out + 1] = p end
  end
  return out
end

-- Objective lines still to do, for display
function QD.OpenObjectiveText(entry)
  local parts = {}
  for _, lo in ipairs(entry.objectives) do
    if not lo.finished and lo.text and lo.text ~= "" then parts[#parts + 1] = lo.text end
  end
  return table.concat(parts, ", ")
end

-- Unfinished item objectives that drop all over the world (e.g. cloth): "collect anywhere"
function QD.GenericOpen(entry)
  local out = {}
  for _, grp in ipairs(objectiveGroups(entry.id)) do
    if grp.generic then
      local done = false
      for _, lo in ipairs(entry.objectives) do
        if (textMatches(lo.text, grp.name) or textMatches(lo.text, grp.alt)) and lo.finished then done = true end
      end
      if not done then out[#out + 1] = grp.alt or grp.name end
    end
  end
  return out
end

---------------------------------------------------------------------------
-- Learning (fills gaps for brand-new Forever quests QuestieDB doesn't know yet)
---------------------------------------------------------------------------
local function remember(id, kind, label, cap)
  local map, x, y = WP.PlayerPos()
  if not (map and x and y) then return end
  local l = WarriorPathCharDB.learned[id] or {}
  WarriorPathCharDB.learned[id] = l
  l[kind] = l[kind] or {}
  local list = l[kind]
  for _, p in ipairs(list) do
    if p[1] == map and math.abs(p[2] - x) < 0.01 and math.abs(p[3] - y) < 0.01 then return end
  end
  if #list >= (cap or 1) then table.remove(list, 1) end
  list[#list + 1] = { map, math.floor(x * 1e4) / 1e4, math.floor(y * 1e4) / 1e4, label }
end

local lastProgress = {}
WP.On("QUEST_ACCEPTED", function(_, questID)
  remember(questID, "giver", UnitName("npc"), 1)
  WP.RequestRefresh(0.2)
end)
WP.On("QUEST_TURNED_IN", function(_, questID, xpReward)
  local h = WarriorPathCharDB.history
  h[#h + 1] = { t = time(), lvl = UnitLevel("player"), id = questID, title = QD.QuestName(questID),
    xp = (WP.Usable(xpReward) and xpReward) or 0 }
  while #h > 600 do table.remove(h, 1) end
  completed[questID] = true
  -- quests marked "not offered" that needed this one first may be offered now
  local db = notOfferedDB()
  for id in pairs(db) do
    local g, s1 = safe(QDB and QDB.preQuestGroup, id), safe(QDB and QDB.preQuestSingle, id)
    for _, list in ipairs({ g or {}, s1 or {} }) do
      for _, q in ipairs(list) do if q == questID then db[id] = nil end end
    end
  end
  remember(questID, "finisher", UnitName("npc"), 1)
  cache.finishers[questID] = nil
  WP.RequestRefresh(0.2)
end)
WP.On("QUEST_REMOVED", function() WP.RequestRefresh(0.2) end)
WP.On("QUEST_LOG_UPDATE", function()
  QD.ReadLog()
  for id, e in pairs(inLog) do
    local sum = 0
    for _, o in ipairs(e.objectives) do sum = sum + (o.numFulfilled or 0) end
    if lastProgress[id] and sum > lastProgress[id] then remember(id, "progress", nil, 12) end
    lastProgress[id] = sum
  end
  WP.RequestRefresh(0.3)
end)
WP.On("PLAYER_LEVEL_UP", function(_, newLevel)
  trivialCache = nil
  -- a new level can unlock a quest only if level was the reason: one you already met the required level
  -- for (by the data) when its giver didn't offer it stays hidden. Quests with no required level in the
  -- data come back. Seeing it offered or finishing a prerequisite still brings any quest back.
  local db = notOfferedDB()
  for id, e in pairs(db) do
    local rl = QDB and safe(QDB.requiredLevel, id)
    if not (rl and rl > 0 and rl <= (e.lvl or 0)) then db[id] = nil end
  end
  local h = WarriorPathCharDB.history
  h[#h + 1] = { t = time(), lvl = newLevel, levelUp = true }
  C_Timer.After(1, function()
    local mx = UnitXPMax and UnitXPMax("player")
    if WP.Usable(mx) and mx > 0 then WarriorPathDB.xpMax[UnitLevel("player")] = mx end
    QD.Rescan()
  end)
end)
