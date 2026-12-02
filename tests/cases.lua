RESULTS = {}
local function T(name, ok, info) RESULTS[#RESULTS + 1] = { name, ok and true or false, info and tostring(info) or nil } end

-- Zones registered, mapped, ordered
local byName = {}
for _, z in ipairs(WP.Zones) do byName[z.name] = z end
T("Elwynn registered with map 1429", byName["Elwynn Forest"] and byName["Elwynn Forest"].map == 1429)
T("Westfall registered with map 1436", byName["Westfall"] and byName["Westfall"].map == 1436)
T("16 zone sections (2 route + 14 for 50-60)", #WP.Zones == 16, #WP.Zones)
T("route is Elwynn then Westfall", #WP.Route == 2 and WP.Route[1].name == "Elwynn Forest" and WP.Route[2].name == "Westfall")
T("level 1 -> Elwynn", WP.RouteSectionFor(1) == byName["Elwynn Forest"])
T("level 9 -> Elwynn", WP.RouteSectionFor(9) == byName["Elwynn Forest"])
T("level 10 -> Westfall", WP.RouteSectionFor(10) == byName["Westfall"])
T("level 15 -> Westfall", WP.RouteSectionFor(15) == byName["Westfall"])
T("level 16 -> no route section yet", WP.RouteSectionFor(16) == nil)
T("level 55 -> no route section", WP.RouteSectionFor(55) == nil)
T("route section by map", WP.RouteSectionByMap(1429) == byName["Elwynn Forest"] and WP.RouteSectionByMap(1440) == nil)

-- XP table 1-59 complete and increasing
local okxp = true
for l = 1, 59 do if not WP.XPToLevel[l] or (l > 1 and WP.XPToLevel[l] <= WP.XPToLevel[l - 1]) then okxp = false end end
T("XP table covers 1-59 and increases", okxp)
T("XP 9->10 is 6500", WP.XPToLevel[9] == 6500)

-- Class module
T("warrior trainer title", WP.TrainerTitle() == "Warrior Trainer")
T("warrior Sunken Temple note", WP.ClassDungeonNote("Sunken Temple") ~= nil)
MOCK.class = { "Mage", "MAGE", 8 }
T("mage trainer title", WP.TrainerTitle() == "Mage Trainer")
T("mage has no Sunken Temple warrior note", WP.ClassDungeonNote("Sunken Temple") == nil)
T("mage display/color", WP.ClassDisplay() == "Mage" and WP.ClassColor() == "|cff3fc7eb")
MOCK.class = { "Warrior", "WARRIOR", 1 }

-- Zone ranking with the route rule
local N = WP.Navigator
local E, W, WPL = byName["Elwynn Forest"], byName["Westfall"], byName["Western Plaguelands"]
MOCK.level = 9
local r = N.RankZones({ [1436] = 5000, [1429] = 1200 }, { [1436] = 6, [1429] = 3 })
T("lvl 9: Elwynn first even with less XP than Westfall", r[1] and r[1].zone == E, r[1] and r[1].zone.name)
T("lvl 9: Westfall still listed", r[2] and r[2].zone == W)
T("lvl 9: only zones in LFG range", #r == 2, #r)
r = N.RankZones({ [1436] = 0, [1429] = 1200 }, {})
T("lvl 9: Elwynn first", r[1].zone == E)
MOCK.level = 10
r = N.RankZones({ [1436] = 800, [1429] = 3000 }, {})
T("lvl 10: Westfall first even with less XP than Elwynn", r[1] and r[1].zone == W, r[1] and r[1].zone.name)
r = N.RankZones({ [1436] = 0, [1429] = 3000 }, {})
T("lvl 10: Westfall with nothing waiting doesn't jump ahead", r[1] and r[1].zone == E)
MOCK.level = 52
local m = {}
for _, z in ipairs(WP.Zones) do m[z.map] = 100 end
m[WPL.map] = 9000
r = N.RankZones(m, {})
T("lvl 52: XP ranking unchanged (most XP first)", r[1] and r[1].zone == WPL, r[1] and r[1].zone.name)
local inRange = 0
for _, z in ipairs(WP.Zones) do if 52 >= z.min and 52 <= z.max then inRange = inRange + 1 end end
T("lvl 52: every 50-60 zone in range is ranked (11)", #r == inRange and inRange == 11, #r)

-- Faction filter
MOCK.faction = "Horde"
local saveZ, saveR = {}, {}
for i, z in ipairs(WP.Zones) do saveZ[i] = z end
for i, z in ipairs(WP.Route) do saveR[i] = z end
WP.FilterZonesForFaction()
T("Horde: Alliance sections dropped", #WP.Zones == 0 and #WP.Route == 0)
for i, z in ipairs(saveZ) do WP.Zones[i] = z end
for i, z in ipairs(saveR) do WP.Route[i] = z end
MOCK.faction = "Alliance"
WP.FilterZonesForFaction()
T("Alliance: all sections kept", #WP.Zones == 16 and #WP.Route == 2)

-- Live Next list, Night Elf warrior arriving in Elwynn (stubbed quest data; real Navigator logic)
do
  local QD, V = WP.QuestData, WP.Value
  local saved = {}
  local function stub(t, k, f) saved[#saved + 1] = { t, k, t[k] }; t[k] = f end
  local quests = {}   -- id -> { zone map, x, y, xp }
  local logQ = {}
  local function pt(q) return { map = q.map, x = q.x, y = q.y } end
  stub(WP, "PlayerPos", function() return 1429, 0.42, 0.65 end) -- Goldshire
  stub(QD, "ReadLog", function() QD.log = logQ return logQ end)
  stub(QD, "Available", function()
    local out = {}
    for id, q in pairs(quests) do if not QD.InLog(id) then out[#out + 1] = { id = id, rlvl = 1, qlvl = q.qlvl or 9 } end end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
  end)
  stub(QD, "StarterPoints", function(rec) return { pt(quests[rec.id]) } end)
  stub(QD, "QuestName", function(id) return "Quest " .. id end)
  stub(QD, "QuestZoneArea", function(id) return quests[id] and quests[id].area end)
  stub(QD, "AreaToMap", function(a) return WP.AreaToUiMap[a] end)
  stub(QD, "InLog", function(id) for _, e in ipairs(logQ) do if e.id == id then return e end end end)
  stub(QD, "FinisherPoints", function(id) return { pt(quests[id]) } end)
  stub(QD, "ObjectivePoints", function(e) return { pt(quests[type(e) == "table" and e.id or e]) } end)
  stub(QD, "NpcPoints", function() return {} end)
  stub(QD, "OpenObjectiveText", function() return "kill things" end)
  stub(QD, "GenericOpen", function() return {} end)
  stub(V, "Path", function(id, from) return V.Yards(from, pt(quests[id])) end)
  stub(V, "IsElite", function() return false end)
  local OFF = { [1429] = 0, [1436] = -1.2 } -- Westfall is west of Elwynn
  stub(V, "Yards", function(a, b)
    if not (a and b and OFF[a.map] and OFF[b.map]) then return nil end
    local dx, dy = (a.x + OFF[a.map]) - (b.x + OFF[b.map]), a.y - b.y
    return math.sqrt(dx * dx + dy * dy) * 1500
  end)
  stub(V, "NearestTo", function(from, pts) local p = pts[1] return p, from and V.Yards(from, p) end)
  stub(V, "Mode", function() return "distance" end)
  stub(V, "Cost", function(y) return y end)
  stub(V, "Evaluate", function(id) local q = quests[id] if not q then error("Evaluate unknown id " .. tostring(id)) end return { xp = q.xp, cost = 300, eff = q.xp / 300, bestEff = q.xp / 300, unit = "yd",
    startPoint = pt(q), finPoint = pt(q) } end)
  stub(V, "Reference", function() return nil end)
  stub(V, "Judge", function() return true end)
  stub(V, "XP", function(id) return quests[id] and quests[id].xp end)
  stub(WP.Travel, "Route", function(dest) return { "ride there" }, dest end)
  stub(WP.Boats, "Best", function() return nil end)
  local function run(lvl, setup)
    MOCK.level, MOCK.map = lvl, 1429
    for k in pairs(quests) do quests[k] = nil end
    for i = #logQ, 1, -1 do logQ[i] = nil end
    setup()
    WP.sessionSkip = {}
    local ok, err = pcall(WP.Navigator.Refresh)
    if not ok then return nil, err end
    return WP.Navigator.steps
  end
  local function firstKind(steps) local s = steps and steps[1] return s and (s.kind .. ":" .. tostring(s.title)) end
  local function hasZone(steps) for _, s in ipairs(steps or {}) do if s.kind == "ZONE" then return s end end end
  local function stdQuests()
    quests[101] = { map = 1429, x = 0.40, y = 0.60, xp = 300, area = 12 }   -- Elwynn, near Goldshire
    quests[102] = { map = 1429, x = 0.80, y = 0.70, xp = 350, area = 12 }   -- Elwynn, east
    quests[201] = { map = 1436, x = 0.56, y = 0.47, xp = 900, area = 40 }   -- Westfall (Sentinel Hill area)
    quests[202] = { map = 1436, x = 0.50, y = 0.30, xp = 850, area = 40 }
  end

  local steps, err = run(9, stdQuests)
  T("NE lvl 9 in Goldshire: Next list builds", steps ~= nil, err)
  local zs = hasZone(steps)
  T("NE lvl 9: no 'Go to Westfall' yet (Elwynn work first)", not zs, zs and zs.title)
  T("NE lvl 9: first step is an Elwynn quest", steps and steps[1] and steps[1].point and steps[1].point.map == 1429, firstKind(steps))

  steps, err = run(10, stdQuests)
  T("NE lvl 10: Next list builds", steps ~= nil, err)
  zs = hasZone(steps)
  T("NE lvl 10, log empty: move to Westfall is forced", zs and zs.forced and zs.zone.name == "Westfall")
  local d1 = steps and steps[1] and (steps[1].dest or steps[1].point)
  T("NE lvl 10, log empty: first step takes you to Westfall", d1 and d1.map == 1436, firstKind(steps))
  T("NE lvl 10: travel step names the route handoff", zs and zs.sub and zs.sub:find("Route: Elwynn Forest 1%-10 done") ~= nil, zs and zs.sub)

  steps, err = run(10, function()
    stdQuests()
    quests[103] = { map = 1429, x = 0.45, y = 0.62, xp = 400, area = 12 }
    logQ[1] = { id = 103, title = "Quest 103", complete = false }
  end)
  T("NE lvl 10 with an Elwynn quest in log: list builds", steps ~= nil, err)
  zs = hasZone(steps)
  T("NE lvl 10 with log work: Westfall step offered but not forced first", zs and not zs.forced and steps[1] ~= zs, firstKind(steps))

  for i = #saved, 1, -1 do local s = saved[i] s[1][s[2]] = s[3] end
end

-- Self-timed flights
do
  local TR = WP.Travel
  local onTaxi = false
  UnitOnTaxi = function() return onTaxi end
  GetTaxiMapID = function() return 1414 end
  local ffOn = false
  IsPlayerSpell = function(id) return id == 1225490 and ffOn end
  Enum.FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 }
  local pos = { GetXY = function() return 0.5, 0.5 end }
  C_TaxiMap = { GetAllTaxiNodes = function() return {
    { name = "Gadgetzan, Tanaris", state = 0, slotIndex = 3, position = pos },
    { name = "Ratchet, The Barrens", state = 1, slotIndex = 7, position = pos } } end }
  local savedWorld = WP.WorldPos
  WP.WorldPos = function() return 1, 0, 0 end
  local function fly(slot, secs)
    HOOKS.TakeTaxiNode(slot)
    MOCK.now = 100; onTaxi = true; FIRE("PLAYER_CONTROL_LOST")
    MOCK.now = 100 + secs; onTaxi = false; FIRE("PLAYER_CONTROL_GAINED")
  end
  T("no flight timed yet", TR.FlightSeconds(1, "Gadgetzan", "Ratchet") == nil)
  fly(7, 180)
  T("flight Gadgetzan -> Ratchet timed at 180 s", TR.FlightSeconds(1, "Gadgetzan", "Ratchet") == 180, TR.FlightSeconds(1, "Gadgetzan", "Ratchet"))
  T("timed count is 1", TR.TimedCount() == 1)
  ffOn = true
  T("Frequent Flier applies to a timing taken without it", math.abs(TR.FlightSeconds(1, "Gadgetzan", "Ratchet") - 150) < 0.01)
  fly(7, 150)
  T("timing taken with Frequent Flier is stored as base time", math.abs(WarriorPathDB.flightTimed[1]["Gadgetzan|Ratchet"].base - 180) < 0.01)
  ffOn = false
  fly(7, 5)
  T("a 5-second 'flight' (cancelled) isn't recorded", WarriorPathDB.flightTimed[1]["Gadgetzan|Ratchet"].n == 2)
  T("other direction not assumed", TR.FlightSeconds(1, "Ratchet", "Gadgetzan") == nil)
  WP.WorldPos = savedWorld
  C_TaxiMap = nil
end
