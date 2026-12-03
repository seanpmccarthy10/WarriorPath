RESULTS = {}
local function T(name, ok, info) RESULTS[#RESULTS + 1] = { name, ok and true or false, info and tostring(info) or nil } end

-- Zones registered, mapped
local byName = {}
for _, z in ipairs(WP.Zones) do byName[z.name] = z end
T("31 Alliance zone sections (17 for 1-30 + 14 for 50-60)", #WP.Zones == 31, #WP.Zones)
local allMapped = true
for _, z in ipairs(WP.Zones) do if not z.map then allMapped = false end end
T("every zone has a map", allMapped)
T("Elwynn map 1429, Westfall 1436, Duskwood 1431", byName["Elwynn Forest"].map == 1429 and byName["Westfall"].map == 1436 and byName["Duskwood"].map == 1431)
local function poolNames(l) local t = {} for _, z in ipairs(WP.ZonePool(l)) do t[#t + 1] = z.name end table.sort(t) return table.concat(t, ", ") end
T("pool at 1 = the three starting zones", poolNames(1) == "Dun Morogh, Elwynn Forest, Teldrassil", poolNames(1))
T("pool at 9 adds Westfall, Loch Modan, Darkshore", #WP.ZonePool(9) == 6, poolNames(9))
T("pool at 22 = 9 zones", #WP.ZonePool(22) == 9, poolNames(22))
T("zone by name, partial and any case", WP.ZoneByName("stranglethorn") == byName["Stranglethorn Vale"] and WP.ZoneByName("DUSKWOOD") == byName["Duskwood"])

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

-- Zone ranking
local N = WP.Navigator
MOCK.level = 52
local m = {}
for _, z in ipairs(WP.Zones) do m[z.map] = 100 end
m[byName["Western Plaguelands"].map] = 9000
local r = N.RankZones(m, {})
T("lvl 52: most XP first", r[1] and r[1].zone.name == "Western Plaguelands", r[1] and r[1].zone.name)
T("lvl 52: Stranglethorn (28-50) not in pool", (function() for _, x in ipairs(r) do if x.zone.name == "Stranglethorn Vale" then return false end end return true end)())
MOCK.level = 20
WP.SetZoneLock(byName["Desolace"])
r = N.RankZones({ [byName["Duskwood"].map] = 5000 }, {})
T("lock goes first even outside its level range", r[1] and r[1].zone.name == "Desolace" and r[1].locked)
WP.SetZoneLock(nil)

-- Faction filter
MOCK.faction = "Horde"
local saveZ = {}
for i, z in ipairs(WP.Zones) do saveZ[i] = z end
WP.FilterZonesForFaction()
T("Horde: Alliance sections dropped", #WP.Zones == 0)
for i, z in ipairs(saveZ) do WP.Zones[i] = z end
MOCK.faction = "Alliance"
WP.FilterZonesForFaction()
T("Alliance: all sections kept", #WP.Zones == 31)

-- Live Next list (stubbed quest data; real Navigator logic)
do
  local QD, V = WP.QuestData, WP.Value
  local saved = {}
  local function stub(t, k, f) saved[#saved + 1] = { t, k, t[k] }; t[k] = f end
  local quests = {}   -- id -> { zone map, x, y, xp }
  local logQ = {}
  local function pt(q) return { map = q.map, x = q.x, y = q.y } end
  stub(WP, "PlayerPos", function() return MOCK.map, MOCK.x or 0.42, MOCK.y or 0.65 end) -- Goldshire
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
  local OFF = { [1429] = 0, [1436] = -1.2, [1431] = 0.2, [1426] = 4.0 } -- Westfall west, Duskwood south, Dun Morogh far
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
    WarriorPathCharDB.forceInclude = WarriorPathCharDB.forceInclude or {}
    for k in pairs(quests) do quests[k] = nil end
    for i = #logQ, 1, -1 do logQ[i] = nil end
    setup()
    WP.sessionSkip = {}
    local ok, err = pcall(WP.Navigator.Refresh)
    if not ok then return nil, err end
    -- the rebuild is a background job (a slice per frame): run it to the end before reading results
    if not WP.FinishJobs() then return nil, "rebuild never finished" end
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

  local function stepMap(s) local d = s and (s.dest or s.point) return d and d.map end
  local function has(steps, id) for _, s in ipairs(steps or {}) do if s.questID == id or (s.key and s.key:find(tostring(id))) then return true end end end

  -- Night Elf at level 9 who hearthed to Goldshire
  local steps, err = run(9, stdQuests)
  T("NE lvl 9 in Goldshire: Next list builds", steps ~= nil, err)
  T("NE lvl 9: first step is an Elwynn quest (nearby beats far)", stepMap(steps and steps[1]) == 1429, firstKind(steps))
  T("NE lvl 9: no forced move while Elwynn has work", not (hasZone(steps) and hasZone(steps).forced))

  -- Dwarf who started in Elwynn instead of Dun Morogh
  steps, err = run(1, function()
    quests[301] = { map = 1429, x = 0.48, y = 0.40, xp = 80, area = 12, qlvl = 1 }   -- Northshire
    quests[302] = { map = 1426, x = 0.29, y = 0.71, xp = 90, area = 1, qlvl = 1 }    -- Coldridge Valley, far away
  end)
  T("Dwarf lvl 1 in Elwynn: list builds", steps ~= nil, err)
  T("Dwarf lvl 1 in Elwynn: Elwynn quest first, not Dun Morogh", steps and steps[1] and steps[1].questID == 301 or (steps and stepMap(steps[1]) == 1429), firstKind(steps))

  -- Quests in another pool zone are offered (Westfall at 10 while standing in Elwynn)
  steps = run(10, stdQuests)
  T("lvl 10: Westfall pickups are in the list", has(steps, 201))
  T("lvl 10: Elwynn pickups too", has(steps, 101))

  -- Zone lock
  WP.SetZoneLock(WP.ZoneByName("duskwood"))
  steps, err = run(20, function()
    stdQuests()
    quests[401] = { map = 1431, x = 0.74, y = 0.46, xp = 1500, area = 10, qlvl = 20 }
  end)
  T("lock Duskwood at 20 from Elwynn: list builds", steps ~= nil, err)
  local zs = hasZone(steps)
  T("lock: forced move to Duskwood", zs and zs.forced and zs.zone.name == "Duskwood", zs and zs.zone.name)
  T("lock: Elwynn pickups left out", not has(steps, 101) and not has(steps, 102))
  T("lock: travel step says it's your lock", zs and zs.sub:find("You locked this zone") ~= nil)
  WP.SetZoneLock(nil)
  steps = run(20, function() stdQuests(); quests[401] = { map = 1431, x = 0.74, y = 0.46, xp = 1500, area = 10, qlvl = 20 } end)
  T("unlocked: Elwynn pickups back", has(steps, 101))

  -- A quest in your log that sends you to another zone is followed there
  steps = run(12, function()
    stdQuests()
    logQ[1] = { id = 201, title = "Quest 201", complete = true }
  end)
  T("log quest turned in in Westfall: turn-in step points to Westfall", (function()
    for _, s in ipairs(steps or {}) do if s.kind == "TURNIN" and s.questID == 201 then return stepMap(s) == 1436 end end end)())

  -- Too high is held, not hidden: Elwynn done, Westfall's quests all 3+ levels up at 9 -> listed at the bottom
  stub(QD, "TooHigh", function(id) local q = quests[id] if q and q.high then return true, "too high: test - ready at level 11", 11 end return false end)
  steps = run(9, function()
    quests[201] = { map = 1436, x = 0.56, y = 0.47, xp = 900, area = 40, high = true }
    quests[202] = { map = 1436, x = 0.50, y = 0.30, xp = 850, area = 40, high = true }
  end)
  local held
  for _, s in ipairs(steps or {}) do if s.questID == 201 and s.kind == "PICKUP" then held = s end end
  T("held pickups in a zone that fits your level are listed", held ~= nil)
  T("...as too high and unranked", held and held.tooHigh and held.score == nil)
  T("...and never the arrow target", not (WP.Navigator.target and WP.Navigator.target.step and WP.Navigator.target.step.tooHigh))
  local f = WP.Navigator.pickupFunnel
  T("why: per-zone breakdown counts them", f and f.byZone and f.byZone["Westfall"] and f.byZone["Westfall"].available == 2
    and f.byZone["Westfall"].held == 2 and f.byZone["Westfall"].listed == 2, f and f.byZone and f.byZone["Westfall"] and
    (f.byZone["Westfall"].available .. "/" .. f.byZone["Westfall"].held .. "/" .. f.byZone["Westfall"].listed))
  WP.SetZoneLock(WP.ZoneByName("elwynn"))
  steps = run(9, function()
    quests[201] = { map = 1436, x = 0.56, y = 0.47, xp = 900, area = 40, high = true }
  end)
  T("with Elwynn locked, held Westfall pickups stay out", not has(steps, 201))
  WP.SetZoneLock(nil)

  -- Party mode in the Next list: Bro (WarriorPath) has 202 (you can pick it up) and 203 (you need 204 first);
  -- 101 is in your log and Bro can pick it up but hasn't
  local Party = WP.Party
  stub(Party, "Group", function() return { { unit = "party1", name = "Bro" } } end)
  Party.members = { Bro = { log = { [202] = false, [203] = false }, status = { [101] = { "ok" } } } }
  stub(QD, "Explain", function(id)
    if id == 202 or id == 204 then return "ok" end
    if id == 203 then return "prereq", { 204 } end
    return "log"
  end)
  stub(QD, "RecFor", function(id) return quests[id] and { id = id, rlvl = 1, qlvl = 9 } end)
  stub(Party, "CanShare", function(id) return id == 101 end)
  local fullAvailable = QD.Available
  stub(QD, "Available", function()
    local out = {}
    for _, r in ipairs(fullAvailable()) do if QD.Explain(r.id) ~= "prereq" then out[#out + 1] = r end end
    return out
  end)
  steps = run(9, function()
    quests[101] = { map = 1429, x = 0.40, y = 0.60, xp = 300, area = 12 }
    quests[202] = { map = 1436, x = 0.56, y = 0.47, xp = 900, area = 40 }   -- Westfall: not a zone in use for you
    quests[203] = { map = 1429, x = 0.70, y = 0.70, xp = 500, area = 12 }
    quests[204] = { map = 1431, x = 0.74, y = 0.46, xp = 400, area = 10 }   -- Duskwood
    logQ[1] = { id = 101, title = "Quest 101", complete = true }
  end)
  local function stepFor(id, kind) for _, st in ipairs(steps or {}) do if st.questID == id and st.kind == kind then return st end end end
  local s202, s204, s203 = stepFor(202, "PICKUP"), stepFor(204, "PICKUP"), stepFor(203, "PICKUP")
  T("party: a quest Bro has that you can take is a pickup, any zone", s202 ~= nil)
  T("party: ...tagged with who has it", s202 and s202.sub:find("party: Bro has it", 1, true) ~= nil, s202 and s202.sub)
  T("party: the prerequisite you're missing is a pickup", s204 ~= nil)
  T("party: ...tagged with the quest it unlocks", s204 and s204.sub:find("unlocks Quest 203", 1, true) ~= nil, s204 and s204.sub)
  T("party: the quest you can't take yet isn't offered as a pickup", s203 == nil)
  local t101 = stepFor(101, "TURNIN")
  T("party: your quest shows who has it", t101 and t101.sub:find("party 1/2: Bro can pick it up", 1, true) ~= nil, t101 and t101.sub)
  local al = WP.Navigator.partyAlerts or {}
  T("party: alert for your quest Bro is missing, shareable", al[1] and al[1].questID == 101 and al[1].share and al[1].missing[1].name == "Bro")
  Party.members = {}

  -- "Low for the effort" must not come from costs that leave out an unlearned pace (seen in game:
  -- "168 XP/min vs 180000 XP/min typical now" put Riverpaw Gnoll Bounty on the Drop list)
  Party.Group = function() return {} end
  stub(QD, "TooHigh", function() return false end)
  stub(QD, "Explain", function() return "ok" end)
  stub(V, "Mode", function() return "time" end)
  for _, e in ipairs(saved) do if e[1] == V and e[2] == "Reference" then stub(V, "Reference", e[3]) break end end
  for _, e in ipairs(saved) do if e[1] == V and e[2] == "Judge" then stub(V, "Judge", e[3]) break end end
  stub(V, "Evaluate", function(id)
    local q = quests[id]
    local cost = q.cost or 300
    return { xp = q.xp, cost = cost, partial = q.partial and "your object pace isn't learned yet; not counted" or nil,
      eff = q.xp / cost, bestEff = q.xp / cost, unit = "sec", startPoint = pt(q), finPoint = pt(q) }
  end)
  steps = run(11, function()
    for i = 0, 5 do quests[500 + i] = { map = 1429, x = 0.40 + i * 0.01, y = 0.60, xp = 900, area = 12, cost = 1, partial = true } end
    for i = 0, 5 do quests[520 + i] = { map = 1429, x = 0.45 + i * 0.01, y = 0.62, xp = 600, area = 12, cost = 300 } end
    quests[540] = { map = 1429, x = 0.30, y = 0.70, xp = 850, area = 12 }
    logQ[1] = { id = 540, title = "Quest 540", objectives = {} }
  end)
  local dropped = false
  for _, d in ipairs(WP.Navigator.drops or {}) do if d.id == 540 then dropped = true end end
  T("effort: a normal quest in your log isn't dropped because of quests with an unlearned pace", not dropped)
  T("effort: 'typical' leaves out costs with an unlearned pace", WP.Navigator.ref and WP.Navigator.ref < 100 / 60, tostring(WP.Navigator.ref))
  T("effort: a pickup with an unlearned pace isn't judged (kept)", (function()
    for _, st in ipairs(steps or {}) do if st.questID == 500 then return true end end end)())

  -- Group (elite) quests while solo: listed, held at the bottom, never the arrow's target; not dropped for it.
  -- In a group, or once the game colours it green/gray for you, they're ranked like any quest.
  stub(V, "IsElite", function(id) return quests[id] and quests[id].elite or false end)
  local easy = {}
  stub(QD, "EasyForYou", function(id) return easy[id] or false end)
  local function eliteSetup()
    quests[601] = { map = 1429, x = 0.41, y = 0.61, xp = 5000, area = 12, cost = 10, elite = true } -- right next to you, big XP
    quests[602] = { map = 1429, x = 0.60, y = 0.70, xp = 400, area = 12, cost = 300 }
    quests[603] = { map = 1429, x = 0.42, y = 0.66, xp = 3000, area = 12, cost = 10, elite = true }
    logQ[1] = { id = 603, title = "Quest 603", objectives = {} }
  end
  local function find(st, kind, id) for _, s in ipairs(st or {}) do if s.kind == kind and s.questID == id then return s end end end
  steps = run(50, eliteSetup)
  local ep, ed = find(steps, "PICKUP", 601), find(steps, "DO", 603)
  T("group quest solo: pickup is listed (not skipped)", ep ~= nil)
  T("group quest solo: pickup held and tagged 'needs a group'", ep and ep.groupHold and (ep.sub or ""):find("needs a group", 1, true) ~= nil, ep and ep.sub)
  T("group quest solo: not in the low-for-the-effort list", (function()
    for _, f in ipairs(WP.Navigator.filtered or {}) do if f.id == 601 then return false end end return true end)())
  T("group quest solo: the kill step is held and unranked", ed and ed.groupHold and ed.score == nil)
  local tgt = WP.Navigator.target and WP.Navigator.target.step
  T("group quest solo: neither is the arrow's target", tgt and tgt.questID ~= 603 and not (tgt.questID == 601 and not tgt.onWay and not tgt.sweepIndex),
    tgt and (tgt.kind .. " " .. tostring(tgt.questID)))
  T("group quest solo: held steps sort below the rest (a pickup slipped in on the way/at your hub aside)", (function()
    local seenHeld = false
    for _, s in ipairs(steps or {}) do
      if s.sweepIndex or s.onWay then -- moved up because you pass it
      elseif s.groupHold then seenHeld = true
      elseif seenHeld and not s.tooHigh and not s.dropped and not s.noLocation then return false end
    end
    return seenHeld end)(), (function() local t = {} for _, s in ipairs(steps or {}) do t[#t + 1] = s.kind .. tostring(s.questID) .. (s.groupHold and "H" or "") .. (s.sweepIndex and "S" or "") .. (s.onWay and "W" or "") end return table.concat(t, " ") end)())
  T("group quest solo: its pickup can be done in passing (it's at your hub)", ep and (ep.sweepIndex or ep.onWay) and true or false)
  local dropped603 = false
  for _, d in ipairs(WP.Navigator.drops or {}) do if d.id == 603 then dropped603 = true end end
  T("group quest in your log is never on the Drop list for being elite", not dropped603)
  easy[601], easy[603] = true, true
  steps = run(50, eliteSetup)
  ep, ed = find(steps, "PICKUP", 601), find(steps, "DO", 603)
  T("group quest green/gray for you: not held", ep and not ep.groupHold and ed and not ed.groupHold)
  easy[601], easy[603] = nil, nil
  stub(_G, "IsInGroup", function() return true end)
  steps = run(50, eliteSetup)
  ep, ed = find(steps, "PICKUP", 601), find(steps, "DO", 603)
  T("group quest in a group: not held", ep and not ep.groupHold and ed and not ed.groupHold and ed.score ~= nil)

  for i = #saved, 1, -1 do local s = saved[i] s[1][s[2]] = s[3] end
end

-- The real judge keeps group quests while solo (the Navigator holds them); the game's colour decides "easy"
do
  local V, QD = WP.Value, WP.QuestData
  local keep = V.Judge({ elite = true, bestEff = 0.0001, xp = 10 }, 1, false)
  T("judge: a group quest while solo is kept, not skipped", keep == true)
  local sGDC, sQDC, sQL = _G.GetQuestDifficultyColor, _G.QuestDifficultyColors, QD.QuestLevel
  _G.QuestDifficultyColors = { standard = { r = 0.25, g = 0.75, b = 0.25 }, trivial = { r = 0.5, g = 0.5, b = 0.5 },
    difficult = { r = 1, g = 1, b = 0 }, verydifficult = { r = 1, g = 0.5, b = 0.25 } }
  local col = { [1] = "standard", [2] = "trivial", [3] = "difficult", [4] = "verydifficult" }
  _G.GetQuestDifficultyColor = function(lv) return { r = QuestDifficultyColors[col[lv]].r, g = QuestDifficultyColors[col[lv]].g, b = QuestDifficultyColors[col[lv]].b } end
  QD.QuestLevel = function(id) return id end
  T("easy: green and gray count, yellow and orange don't", QD.EasyForYou(1) and QD.EasyForYou(2) and not QD.EasyForYou(3) and not QD.EasyForYou(4))
  _G.GetQuestDifficultyColor = nil
  T("easy: the game can't tell -> not easy", QD.EasyForYou(1) == false)
  _G.GetQuestDifficultyColor, _G.QuestDifficultyColors, QD.QuestLevel = sGDC, sQDC, sQL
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

-- Background jobs: work is cut into slices of at most WP.BUDGET_MS per frame (no skips)
do
  local units, frames = 100, 0
  local done = false
  local longest, sliceStart = 0, nil
  WP.StartJob("test job", function()
    for _ = 1, units do
      MOCK.now = MOCK.now + 0.0003 -- 0.3 ms of work per unit (GetTime is in seconds)
      WP.MaybeYield()
    end
  end, function() done = true end)
  -- run frame by frame and measure how much work each frame got
  for _ = 1, 1000 do
    if done then break end
    local t0 = MOCK.now
    WP.FinishJobs(1)
    frames = frames + 1
    local ms = (MOCK.now - t0) * 1000
    if ms > longest then longest = ms end
  end
  T("job: finishes", done)
  T("job: 30 ms of work is spread over many frames", frames >= 14, frames)
  T("job: no frame gets more than the budget + one unit", longest <= WP.BUDGET_MS + 0.3 + 1e-6, longest)
  local okOutside = pcall(WP.MaybeYield)
  T("MaybeYield outside a job does nothing", okOutside)
  local errSeen = false
  WP.StartJob("failing job", function() error("boom") end, nil, function() errSeen = true end)
  WP.FinishJobs()
  T("job: an error ends only that job and is reported", errSeen)
end

-- Rebuild requests while one is running: exactly one more rebuild, and WhenReady waits for it
do
  local saved = WP.QuestData.Available
  local calls = 0
  WP.QuestData.Available = function() calls = calls + 1 return {} end
  local seen
  WP.Navigator.Refresh(); WP.Navigator.Refresh(); WP.Navigator.Refresh()
  WP.Navigator.WhenReady(function() seen = calls end)
  WP.FinishJobs()
  T("3 requests during a rebuild = 2 rebuilds", calls == 2, calls)
  T("WhenReady runs after the last rebuild", seen == 2, seen)
  WP.QuestData.Available = saved
end

-- Map waypoint: this client returns position as a plain {x, y} table (no :GetXY) - must not error
do
  local savedMap = C_Map
  local set
  C_Map = setmetatable({
    HasUserWaypoint = function() return true end,
    GetUserWaypoint = function() return { uiMapID = 1436, position = { x = 0.5, y = 0.5 } } end,
    SetUserWaypoint = function(p) set = p end,
    CanSetUserWaypointOnMap = function() return true end,
  }, { __index = savedMap })
  local savedUMP = UiMapPoint
  UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m, x, y } end }
  local N = WP.Navigator
  local savedT = N.target
  N.target = { step = { key = "x" }, point = { map = 1436, x = 0.4, y = 0.4 } }
  local ok, err = pcall(WP.Pins.Update)
  T("pins/waypoint with a plain {x, y} position", ok, err)
  N.target = savedT
  C_Map = savedMap
  UiMapPoint = savedUMP
end

-- Zone dropdown: Auto, zones that fit your level (most XP waiting first), then the rest; picking locks
do
  local UI = WP.UI
  MOCK.level = 52
  local byName2 = {}
  for _, z in ipairs(WP.Zones) do byName2[z.name] = z end
  local savedRank = WP.Navigator.zoneRanking
  WP.Navigator.zoneRanking = { { zone = byName2["Western Plaguelands"], xp = 9000 }, { zone = byName2["Burning Steppes"] or byName2["Western Plaguelands"], xp = 100 } }
  WP.SetZoneLock(nil)
  local items = UI.ZoneMenuItems()
  T("zone menu: Auto first, checked when nothing is locked", items[1] and items[1].zone == nil and items[1].checked)
  local idx, firstPool, sawOther, elwynnIdx, otherHeaderIdx = {}, nil, false, nil, nil
  for i, it in ipairs(items) do
    if it.header and it.text:find("Fits your level %(52%)") then firstPool = items[i + 1] end
    if it.header and it.text == "Other zones" then otherHeaderIdx = i end
    if it.zone == byName2["Elwynn Forest"] then elwynnIdx = i end
    if it.zone then idx[it.zone] = i end
  end
  T("zone menu: the zone with the most XP waiting heads 'fits your level'", firstPool and firstPool.zone == byName2["Western Plaguelands"], firstPool and firstPool.text)
  T("zone menu: XP waiting is shown", firstPool and firstPool.text:find("9.0k XP waiting", 1, true) ~= nil, firstPool and firstPool.text)
  T("zone menu: Elwynn is under 'Other zones' at 52", elwynnIdx and otherHeaderIdx and elwynnIdx > otherHeaderIdx)
  local n = 0 for _ in pairs(idx) do n = n + 1 end
  T("zone menu: every zone is listed once", n == #WP.Zones, n)
  UI.SetZone(byName2["Elwynn Forest"])
  T("picking Elwynn locks it", WP.LockedZone() == byName2["Elwynn Forest"])
  items = UI.ZoneMenuItems()
  T("menu shows Elwynn checked, Auto not", items[idx[byName2["Elwynn Forest"]]].checked and not items[1].checked)
  UI.SetZone(nil)
  T("picking Auto unlocks", WP.LockedZone() == nil)
  WP.FinishJobs()
  WP.Navigator.zoneRanking = savedRank
end

-- Unlearned flight paths: the slow game lookup runs once, and again only after you learn a flight path
do
  local TR = WP.Travel
  local savedPos, savedWorld, savedTaxi, savedFlights = WP.PlayerPos, WP.WorldPos, C_TaxiMap, WarriorPathCharDB.flights
  WP.PlayerPos = function() return 1429, 0.5, 0.5, 0, 0, 0 end
  WP.WorldPos = function(m, x, y) return 0, x * 1000, y * 1000 end
  local calls = 0
  local pos = { GetXY = function() return 0.4, 0.4 end }
  C_TaxiMap = { GetTaxiNodesForMap = function(m)
    calls = calls + 1
    return { { name = "Sentinel Hill", position = pos, faction = 0 }, { name = "Stormwind", position = pos, faction = 0 } }
  end }
  WarriorPathCharDB.flights = { ["Stormwind"] = { name = "Stormwind", cont = 0 } }
  local first = TR.UnlearnedNodes()
  local afterFirst = calls
  local second = TR.UnlearnedNodes()
  T("unlearned flight paths: found Sentinel Hill, not the one you know", #first == 1 and first[1].name == "Sentinel Hill", #first)
  T("unlearned flight paths: second call doesn't ask the game again", calls == afterFirst and second == first, calls - afterFirst)
  WarriorPathCharDB.flights["Sentinel Hill"] = { name = "Sentinel Hill", cont = 0 }
  local third = TR.UnlearnedNodes()
  T("unlearned flight paths: learning one makes it look again", calls > afterFirst and #third == 0, #third)
  WP.PlayerPos, WP.WorldPos, C_TaxiMap, WarriorPathCharDB.flights = savedPos, savedWorld, savedTaxi, savedFlights
end

-- Party messages: split to fit the 255-byte limit, reassembled in any order, statuses parsed
do
  local Party = WP.Party
  Party.members = {}
  local items = {}
  for i = 1, 80 do items[#items + 1] = tostring(10000 + i) .. (i % 3 == 0 and "+" or "") end
  local msgs = Party.Encode("L", items)
  local fits = true
  for _, m in ipairs(msgs) do if #m > 255 then fits = false end end
  T("party: a long quest log is split into messages that fit", #msgs > 1 and fits, #msgs)
  local done
  for i = #msgs, 1, -1 do done = Party.Receive("Bro", msgs[i]) end -- arrives out of order
  local m = Party.members.Bro
  local n = 0 for _ in pairs(m and m.log or {}) do n = n + 1 end
  T("party: reassembled - every quest, ready flags kept", done and n == 80 and m.log[10003] == true and m.log[10001] == false, n)
  Party.Receive("Bro", "S|7|1|1|201=ok,202=prereq:45.67,203=level:12,204=done")
  local st = Party.members.Bro.status
  T("party: statuses parsed", st[201][1] == "ok" and st[202][1] == "prereq" and st[202][2][2] == 67 and st[203][2] == 12 and st[204][1] == "done")
  local savedGroup = Party.Group
  Party.Group = function() return { { unit = "party1", name = "Bro" } } end
  local w = Party.WhoHas(10003)[1]
  T("party: WhoHas - Bro has it, ready to turn in", w.has and w.complete and w.addon)
  w = Party.WhoHas(203)[1]
  T("party: WhoHas - Bro doesn't, with his reason", w.has == false and Party.ReasonText(w) == "needs level 12", Party.ReasonText(w))
  Party.Group = savedGroup
  Party.members = {}
end

-- A skipped PICK UP is saved on the character. Met its level already (by the data): stays until restored.
-- No required level in the data: comes back at the next level. Other skips last the session.
do
  local N, QD = WP.Navigator, WP.QuestData
  local savedRefresh, savedRL = N.Refresh, QD.RequiredLevel
  N.Refresh = function() end
  local rl = { [9001] = 8 } -- An Apple Treat: required level 8, you're 11; 9004 has none in the data
  QD.RequiredLevel = function(id) return rl[id] end
  WarriorPathCharDB.skipPickup = nil
  WP.sessionSkip = {}
  MOCK.level = 11
  N.Skip({ key = "q9001", kind = "PICKUP", questID = 9001, title = "An Apple Treat" })
  N.Skip({ key = "q9004", kind = "PICKUP", questID = 9004, title = "No Level Data" })
  N.Skip({ key = "t9002", kind = "TURNIN", questID = 9002, title = "Some Turn-in" })
  WP.sessionSkip = {} -- /reload: the session list is gone
  FIRE("PLAYER_LOGIN")
  T("skip: skipped pickups survive a reload", WP.sessionSkip.q9001 == "An Apple Treat" and WP.sessionSkip.q9004 == "No Level Data")
  T("skip: other skips don't survive a reload", WP.sessionSkip.t9002 == nil)
  T("skip: level already met -> held until you restore it", N.SkipSavedUntil("q9001") == "restore", N.SkipSavedUntil("q9001"))
  T("skip: no level in the data -> held until the next level", N.SkipSavedUntil("q9004") == 12, N.SkipSavedUntil("q9004"))
  MOCK.level = 12
  FIRE("PLAYER_LEVEL_UP", 12)
  T("skip: level-up keeps the one you already met the level for", WP.sessionSkip.q9001 == "An Apple Treat")
  T("skip: level-up brings back the one with no level data", WP.sessionSkip.q9004 == nil and N.SkipSavedUntil("q9004") == nil)
  WP.sessionSkip = {}
  FIRE("PLAYER_LOGIN")
  T("skip: after a reload at the new level, still the same", WP.sessionSkip.q9001 == "An Apple Treat" and WP.sessionSkip.q9004 == nil)
  N.Unskip("q9001")
  WP.sessionSkip = {}
  FIRE("PLAYER_LOGIN")
  T("skip: restoring a skipped pickup forgets it", WP.sessionSkip.q9001 == nil and N.SkipSavedUntil("q9001") == nil)
  N.Refresh, QD.RequiredLevel = savedRefresh, savedRL
  WP.sessionSkip = {}
  WarriorPathCharDB.skipPickup = nil
end

-- Stats: the idle clock, XP/hour from play near your level, /played as the starting figure
do
  local S = WP.Stats
  local sXP, sAFK, sRTP = UnitXP, UnitIsAFK, RequestTimePlayed
  MOCK.xp = 0
  UnitXP = function() return MOCK.xp end
  WarriorPathCharDB.rateLog, WarriorPathCharDB.totals, WarriorPathCharDB.levelTime = nil, nil, {}
  S.played = nil
  MOCK.level, MOCK.now = 50, 1000
  FIRE("PLAYER_LOGIN")
  -- a 60 s pause after acting counts as play once you act again; until then it's held
  S.Active(1000)
  MOCK.now = 1060; S.Tick(1060)
  T("clock: a pause under 2 min shows as play", math.abs(S.Get().active - 60) < 0.01, S.Get().active)
  S.Active(1060)
  -- 5 minutes idle: none of it counts, back-dated to your last action
  MOCK.now = 1360; S.Tick(1360)
  T("clock: idle over 2 min stops the clock", math.abs(S.Get().active - 60) < 0.01 and S.Get().idle, S.Get().active)
  S.Active(1360)
  MOCK.now = 1400; S.Active(1400)
  T("clock: back to play, the idle gap stays out", math.abs(S.Get().active - 100) < 0.01, S.Get().active)
  -- the game's AFK flag stops it straight away
  UnitIsAFK = function() return true end
  MOCK.now = 1430; S.Tick(1430)
  UnitIsAFK = sAFK
  MOCK.now = 1460; S.Active(1460)
  T("clock: AFK flag stops it at your last action", math.abs(S.Get().active - 100) < 0.01, S.Get().active)
  -- XP lands in the current chunk at your level
  MOCK.xp = 500; FIRE("PLAYER_XP_UPDATE")
  local log = WarriorPathCharDB.rateLog
  T("rate: XP gained is recorded at your level", log[#log].lvl == 50 and log[#log].xp == 500, log[#log].xp)

  -- XP/hour from play within 2 levels, newest first, up to 5 hours
  WarriorPathCharDB.rateLog = {
    { sid = 1, lvl = 47, secs = 3600, xp = 999999 },   -- too far below: ignored
    { sid = 2, lvl = 48, secs = 1800, xp = 20000 },
    { sid = 3, lvl = 50, secs = 3600, xp = 40000 },
    { sid = 3, lvl = 52, secs = 900,  xp = 15000 },
    { sid = 4, lvl = 53, secs = 3600, xp = 999999 },   -- too far above: ignored
  }
  local r, b = S.Rate(50)
  T("rate: only play within 2 levels counts", r and math.abs(r - 75000 / 6300 * 3600) < 0.01, r)
  T("rate: basis says how much play, which levels, how many sessions", b.secs == 6300 and b.lo == 48 and b.hi == 52 and b.sessions == 2,
    b.secs .. " " .. tostring(b.lo) .. "-" .. tostring(b.hi) .. " " .. b.sessions)
  WarriorPathCharDB.rateLog = {}
  for i = 1, 30 do WarriorPathCharDB.rateLog[i] = { sid = i, lvl = 50, secs = 900, xp = (i <= 10) and 1000 or 9000 } end
  r, b = S.Rate(50)
  T("rate: newest play first, stops at 5 hours", b.secs == 18000 and math.abs(r - 9000 / 900 * 3600) < 0.01, b.secs .. " " .. tostring(r))
  WarriorPathCharDB.rateLog = { { sid = 1, lvl = 50, secs = 240, xp = 4000 } }
  T("rate: under 5 minutes of play near your level -> none yet", S.Rate(50) == nil)

  -- /played at this level fills in until then, labelled as including idle time
  MOCK.now = 5000; MOCK.xp = 3000
  FIRE("TIME_PLAYED_MSG", 99999, 1800)
  local st = S.Get()
  T("played: rate from XP into this level / time played at it", st.rate and math.abs(st.rate - 3000 / 1800 * 3600) < 0.01 and st.rateFrom == "played", st.rate)
  T("played: says it includes idle time", S.BasisText(st):find("idle", 1, true) ~= nil, S.BasisText(st))
  T("played: time to next level uses it", st.etaNext and math.abs(st.etaNext - (6500 - 3000) / st.rate * 3600) < 0.01)
  WarriorPathCharDB.rateLog = { { sid = 1, lvl = 50, secs = 600, xp = 10000 } }
  st = S.Get()
  T("played: replaced once there's enough real play", st.rateFrom == "play" and math.abs(st.rate - 60000) < 0.01, st.rateFrom)
  S.played = nil
  FIRE("PLAYER_LEVEL_UP", 51)

  -- asking for /played quietly: the chat frames get the message back afterwards
  local cf = { reg = true }
  cf.IsEventRegistered = function(self) return self.reg end
  cf.UnregisterEvent = function(self) self.reg = false end
  cf.RegisterEvent = function(self) self.reg = true end
  ChatFrame1 = cf
  local wasOff
  RequestTimePlayed = function() wasOff = (cf.reg == false); FIRE("TIME_PLAYED_MSG", 99999, 600) end
  S.played = nil
  S.RequestPlayed()
  T("played: chat frame is quiet while we ask, then gets it back", wasOff and cf.reg == true and S.played ~= nil)

  -- the Stats tab builds and leads with the to-60 block and where the rate comes from
  WarriorPathCharDB.rateLog = { { sid = 1, lvl = 50, secs = 3600, xp = 36000 } }
  MOCK.level = 50
  local okB, rows = pcall(WP.UI.BuildStats)
  local text = {}
  for _, r in ipairs(okB and rows or {}) do text[#text + 1] = (r.text or "") .. " = " .. tostring(r.right) end
  text = table.concat(text, "\n")
  T("stats tab builds", okB, not okB and tostring(rows) or nil)
  T("stats tab: XP/hour with its basis", text:find("Your XP per hour = 36.0k", 1, true) ~= nil and text:find("from 1h 00m of play at level 50, 1 session", 1, true) ~= nil, text)
  T("stats tab: time to 60 shown", text:find("Level 60 in = ", 1, true) ~= nil and not text:find("Level 60 in = -", 1, true), text)
  ChatFrame1, RequestTimePlayed, UnitXP = nil, sRTP, sXP
  S.played = nil
  WarriorPathCharDB.rateLog, WarriorPathCharDB.totals = nil, nil
  MOCK.level = 9
end

-- Options window: every setting the slash commands had is in the menu, and changing one works
do
  local UI = WP.UI
  local byKey, byLabel = {}, {}
  for _, o in ipairs(UI.OPTIONS) do if o.key then byKey[o.key] = o end byLabel[o.label] = o end
  local missing = {}
  for _, k in ipairs({ "shown", "showList", "locked", "autoAccept", "autoTurnIn", "pins", "waypoint", "sweep" }) do
    if not byKey[k] then missing[#missing + 1] = k end
  end
  T("options: every on/off setting is in the menu", #missing == 0, table.concat(missing, ", "))
  T("options: rows, size, reset position, restore skipped, rescan, restart stats, debug are in the menu",
    byLabel["Rows in the list"] and byLabel["Size"] and byLabel["Reset position"] and byLabel["Restore all skipped steps"]
    and byLabel["Rescan available quests"] and byLabel["Restart saved stats"] and byLabel["Debug messages in chat"] and true or false)
  local saved = {}
  for _, k in ipairs({ "autoAccept", "panelH", "scale", "sweep" }) do saved[k] = WarriorPathDB[k] end
  UI.SetOption(byKey.autoAccept, false)
  T("options: a checkbox changes the setting", WP.Opt("autoAccept") == false)
  UI.SetOption(byKey.autoAccept, true)
  local rows = byLabel["Rows in the list"]
  T("options: rows are clamped to 3-40", UI.SetOption(rows, 99) == 40 and WP.Opt("panelH") == 70 + 40 * 16 and UI.OptionValue(rows) == 40)
  local size = byLabel["Size"]
  T("options: size steps by 0.1 within 0.5-2", math.abs(UI.SetOption(size, 0.73) - 0.7) < 1e-9 and UI.SetOption(size, 5) == 2)
  local refreshed = false
  local sRefresh = WP.Navigator.Refresh
  WP.Navigator.Refresh = function() refreshed = true end
  UI.SetOption(byKey.sweep, false)
  WP.Navigator.Refresh = sRefresh
  T("options: guide settings rebuild the list", refreshed and WP.Opt("sweep") == false)
  WP.sessionSkip = { q1 = "x" }
  WarriorPathCharDB.skipPickup = { q1 = { lvl = 9, title = "x" } }
  UI.RunOption(byLabel["Restore all skipped steps"])
  T("options: restore skipped clears this session's and saved skips", next(WP.sessionSkip) == nil and next(WarriorPathCharDB.skipPickup) == nil)
  -- restarting stats asks first
  local shown, ran = nil, false
  local sRT = WP.Stats.ResetTotal
  WP.Stats.ResetTotal = function() ran = true end
  StaticPopupDialogs, StaticPopup_Show = {}, function(name) shown = name end
  UI.RunOption(byLabel["Restart saved stats"])
  T("options: restart stats asks for confirmation first", shown == "WARRIORPATH_CONFIRM" and not ran)
  StaticPopupDialogs.WARRIORPATH_CONFIRM.OnAccept()
  T("options: ...and restarts after Yes", ran)
  WP.Stats.ResetTotal, StaticPopupDialogs, StaticPopup_Show = sRT, nil, nil
  -- /wpath options opens it
  local opened = false
  local sTog = UI.ToggleOptions
  UI.ToggleOptions = function() opened = true end
  SlashCmdList.WARRIORPATH("options")
  UI.ToggleOptions = sTog
  T("options: /wpath options opens the window", opened)
  for k, v in pairs(saved) do WarriorPathDB[k] = v end
  for _, k in ipairs({ "autoAccept", "panelH", "scale", "sweep" }) do WarriorPathDB[k] = saved[k] end
  WP.FinishJobs()
end
