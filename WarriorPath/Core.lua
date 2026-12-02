-- WarriorPath: core (namespace, saved variables, events, position math, slash commands)
local ADDON, WP = ...
_G.WarriorPath = WP

WP.version = "2.4.6"
WP.MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\"

local DEFAULTS = {
  shown = true,
  locked = false,
  showList = true,
  autoAccept = true,
  autoTurnIn = true,
  pins = true,              -- numbered pins on the world map + minimap
  waypoint = true,          -- Blizzard waypoint on the current target (never replaces yours)
  sweep = true,             -- do nearby pickups/turn-ins in one pass
  listSize = 7,
  scale = 1.0,
  point = { "TOP", "UIParent", "TOP", 0, -120 },
}

---------------------------------------------------------------------------
-- Utilities
---------------------------------------------------------------------------
function WP.Print(msg, ...)
  if select("#", ...) > 0 then msg = msg:format(...) end
  DEFAULT_CHAT_FRAME:AddMessage("|cffc79c6eWarriorPath:|r " .. tostring(msg))
end

function WP.Debug(msg, ...)
  if not (WarriorPathDB and WarriorPathDB.debug) then return end
  if select("#", ...) > 0 then msg = msg:format(...) end
  DEFAULT_CHAT_FRAME:AddMessage("|cff888888WP debug:|r " .. tostring(msg))
end

-- Midnight-era clients can hand addons "secret" values in some situations.
-- Never do arithmetic on one; treat it as unavailable.
local issecret = _G.issecretvalue or function() return false end
function WP.Usable(v)
  return v ~= nil and not issecret(v)
end

function WP.Opt(key)
  local v = WarriorPathDB and WarriorPathDB[key]
  if v == nil then return DEFAULTS[key] end
  return v
end

function WP.SetOpt(key, value)
  WarriorPathDB[key] = value
end

---------------------------------------------------------------------------
-- Map / position helpers. Points are {map = uiMapID, x = 0..1, y = 0..1}
---------------------------------------------------------------------------
local worldCache = {}

-- Returns continentID, worldX, worldY (yards; x grows north, y grows west)
function WP.WorldPos(map, x, y)
  if not (map and x and y) then return end
  local key = map * 1e8 + math.floor(x * 1e4) * 1e4 + math.floor(y * 1e4)
  local c = worldCache[key]
  if c then return c[1], c[2], c[3] end
  if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return end
  local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x, y))
  if not ok or not cont or not pos then return end
  local wx, wy = pos:GetXY()
  worldCache[key] = { cont, wx, wy }
  return cont, wx, wy
end

-- Player's current map + normalized position + world position (nil inside instances)
function WP.PlayerPos()
  local map = C_Map.GetBestMapForUnit("player")
  if not WP.Usable(map) then return end
  local ok, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
  if not ok or not pos then return map end
  local x, y = pos:GetXY()
  if not (WP.Usable(x) and WP.Usable(y)) or (x == 0 and y == 0) then return map end
  local ok2, cont, wpos = pcall(C_Map.GetWorldPosFromMapPos, map, pos)
  if not ok2 or not cont or not wpos then return map, x, y end
  local wx, wy = wpos:GetXY()
  return map, x, y, cont, wx, wy
end

-- Climb the map tree to the zone (Enum.UIMapType.Zone = 3) and continent (= 2)
local zoneMemo = {}
function WP.ZoneOf(map)
  if not map then return end
  local m = zoneMemo[map]
  if m then return m[1], m[2] end
  local z, n = WP.ZoneOfUncached(map)
  zoneMemo[map] = { z or false, n }
  return z or nil, n
end

function WP.ZoneOfUncached(map)
  local guard = 0
  while map and guard < 10 do
    local info = C_Map.GetMapInfo(map)
    if not info then return end
    if info.mapType == 3 or info.mapType == 2 then return map, info.name end
    map = info.parentMapID
    guard = guard + 1
  end
end

function WP.ContinentOf(map)
  local guard = 0
  while map and guard < 10 do
    local info = C_Map.GetMapInfo(map)
    if not info then return end
    if info.mapType == 2 then return map, info.name end
    map = info.parentMapID
    guard = guard + 1
  end
end

function WP.MapName(map)
  local info = map and C_Map.GetMapInfo(map)
  return info and info.name or ("map " .. tostring(map))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
WP.eventFrame = frame
local handlers = {}

function WP.On(event, fn)
  if not handlers[event] then
    handlers[event] = {}
    frame:RegisterEvent(event)
  end
  table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for i = 1, #list do
    local ok, err = pcall(list[i], event, ...)
    if not ok then
      WP.Debug("%s handler error: %s", event, tostring(err))
      if WarriorPathDB and WarriorPathDB.debug then geterrorhandler()(err) end
    end
  end
end)

-- Coalesced refresh requests (quest log churns many events at once)
local pending = false
function WP.RequestRefresh(delay)
  if pending then return end
  pending = true
  C_Timer.After(delay or 0.3, function()
    pending = false
    if WP.Navigator then WP.Navigator.Refresh() end
  end)
end

WP.On("ADDON_LOADED", function(_, name)
  if name ~= ADDON then return end
  WarriorPathDB = WarriorPathDB or {}
  WarriorPathCharDB = WarriorPathCharDB or {}
  WarriorPathCharDB.learned = WarriorPathCharDB.learned or {}
  WarriorPathCharDB.trainedAt = WarriorPathCharDB.trainedAt or 0
  WarriorPathCharDB.history = WarriorPathCharDB.history or {}
  WarriorPathCharDB.forceInclude = WarriorPathCharDB.forceInclude or {}
end)


---------------------------------------------------------------------------
-- Background work, sliced so the game never waits on WarriorPath.
-- Every heavy job (rebuilding the step list, scanning QuestieDB, the Plan) runs as a coroutine. Each
-- frame, all jobs together get at most BUDGET_MS of work; a job hands control back (WP.MaybeYield) as
-- soon as its slice is used up and carries on next frame. Bigger jobs take more frames, never longer frames.
---------------------------------------------------------------------------
WP.BUDGET_MS = 2
local jobs = {}
local spent, sliceT0, sliceEnd, currentCo = 0, nil, 0, nil
local workClock = 0
local now = debugprofilestop or function() return GetTime() * 1000 end

-- work time (ms) used by background jobs so far; inside a job it includes the running slice
function WP.WorkNow()
  return workClock + (sliceT0 and (now() - sliceT0) or 0)
end
function WP.InJob() return currentCo ~= nil and coroutine.running() == currentCo end

-- Call inside loops of anything a job runs. Outside a job (or inside someone else's coroutine) it does nothing.
function WP.MaybeYield()
  if currentCo and coroutine.running() == currentCo and now() >= sliceEnd then coroutine.yield() end
end

-- name: label for /wpath perf; fn: the work; onDone(job) / onError(job, err): called when it ends
function WP.StartJob(name, fn, onDone, onError)
  local job = { name = name, co = coroutine.create(fn), onDone = onDone, onError = onError, work = 0, frames = 0 }
  jobs[#jobs + 1] = job
  return job
end
function WP.CancelJob(job)
  for i, j in ipairs(jobs) do if j == job then table.remove(jobs, i) return end end
end

local Perf = { stats = {}, since = 0, sections = {}, jobs = {} }
WP.Perf = Perf
local HITCH_MS = 16.7

local function step()
  spent = 0
  if #jobs == 0 then return end
  local i = 1
  while i <= #jobs and spent < WP.BUDGET_MS do
    local job = jobs[i]
    sliceT0 = now()
    sliceEnd = sliceT0 + (WP.BUDGET_MS - spent)
    currentCo = job.co
    local ok, err = coroutine.resume(job.co)
    local dt = now() - sliceT0
    sliceT0, currentCo = nil, nil
    workClock, spent = workClock + dt, spent + dt
    job.work, job.frames = job.work + dt, job.frames + 1
    if not ok or coroutine.status(job.co) == "dead" then
      table.remove(jobs, i)
      Perf.JobEnded(job, ok and nil or err)
      if ok then
        if job.onDone then job.onDone(job) end
      else
        WP.Debug("%s error: %s", job.name, tostring(err))
        if job.onError then job.onError(job, err) end
      end
    else
      i = i + 1
    end
  end
  Perf.Frame(spent)
end
local driver = CreateFrame("Frame")
driver:SetScript("OnUpdate", step)

-- Run every queued job to the end now, one frame's slice at a time (offline tests; never called in game)
function WP.FinishJobs(maxFrames)
  for _ = 1, maxFrames or 100000 do
    if #jobs == 0 then return true end
    step()
  end
  return #jobs == 0
end

---------------------------------------------------------------------------
-- Performance meter (/wpath perf). Times WarriorPath's own work with debugprofilestop(), which costs
-- almost nothing, so it stays on. A "skip" is a frame where WarriorPath alone used more than a 60 fps
-- frame (16.7 ms): the game can't draw while it runs.
---------------------------------------------------------------------------
local frameStat = { n = 0, total = 0, max = 0, over = 0, skips = 0 }
function Perf.Frame(ms)
  if not Perf.installed then return end
  frameStat.n, frameStat.total = frameStat.n + 1, frameStat.total + ms
  if ms > frameStat.max then frameStat.max = ms end
  if ms > WP.BUDGET_MS * 1.5 then frameStat.over = frameStat.over + 1 end
  if ms > HITCH_MS then frameStat.skips = frameStat.skips + 1 end
end

function Perf.JobEnded(job, err)
  if not Perf.installed then return end
  local st = Perf.jobs[job.name]
  if not st then st = { n = 0, work = 0, maxWork = 0, frames = 0, maxFrames = 0, errors = 0 }; Perf.jobs[job.name] = st end
  st.n, st.work, st.frames = st.n + 1, st.work + job.work, st.frames + job.frames
  if job.work > st.maxWork then st.maxWork = job.work end
  if job.frames > st.maxFrames then st.maxFrames = job.frames end
  if err then st.errors, st.err = st.errors + 1, tostring(err) end
end

-- inside a job, time = work time (waiting frames don't count); outside, wall time
local function clock() if sliceT0 then return WP.WorkNow() end return now() end

local function record(st, t0, ...)
  local ms = clock() - t0
  st.n, st.total = st.n + 1, st.total + ms
  if ms > st.max then st.max = ms end
  return ...
end

local function wrap(tbl, key, label)
  local fn = tbl and tbl[key]
  if type(fn) ~= "function" then return end
  local st = { n = 0, total = 0, max = 0 }
  Perf.stats[label] = st
  -- no pcall here: a job must be able to yield through these
  tbl[key] = function(...) return record(st, clock(), fn(...)) end
end

-- Parts of one rebuild: Begin() at the start, Mark("name") after each part (work time only).
local secT
function Perf.Begin() if Perf.installed then secT = WP.WorkNow() end end
function Perf.Mark(name)
  if not (Perf.installed and secT) then return end
  local t = WP.WorkNow()
  local label = "    part: " .. name
  local st = Perf.stats[label]
  if not st then
    st = { n = 0, total = 0, max = 0 }
    Perf.stats[label] = st
    Perf.sections[#Perf.sections + 1] = label
  end
  local ms = t - secT
  st.n, st.total = st.n + 1, st.total + ms
  if ms > st.max then st.max = ms end
  secT = t
end

function Perf.Install()
  if Perf.installed or not debugprofilestop then return end
  Perf.installed = true
  Perf.since = GetTime()
  wrap(WP.QuestData, "Available", "  available-quest check")
  wrap(WP.Value, "Evaluate", "  judge one quest")
  wrap(WP.QuestData, "ReadLog", "  read quest log")
  wrap(WP.Travel, "Route", "  travel directions")
  wrap(WP.Travel, "UnlearnedNodes", "  unlearned flight paths")
  wrap(WP.Travel, "RideSaved", "  flight path riding saved")
  wrap(WP.Boats, "Best", "  boat routes")
  wrap(WP.Value, "Path", "  quest path (objectives)")
  wrap(WP.UI, "Update", "Panel redraw")
  wrap(WP.Pins, "Update", "Map pins")
  wrap(WP.UI, "UpdateArrow", "Arrow (25x a second)")
end

function Perf.Reset()
  Perf.skipped = 0
  for _, st in pairs(Perf.stats) do st.n, st.total, st.max = 0, 0, 0 end
  wipe(Perf.jobs)
  frameStat.n, frameStat.total, frameStat.max, frameStat.over, frameStat.skips = 0, 0, 0, 0, 0
  Perf.since = GetTime()
end

function Perf.Print()
  if not Perf.installed then WP.Print("performance meter isn't running (debugprofilestop missing).") return end
  local secs = math.max(1, GetTime() - Perf.since)
  WP.Print("performance over the last %d s (/wpath perf reset to restart):", secs)
  if frameStat.n > 0 then
    WP.Print("background work: longest frame %.2f ms (limit %d ms), %d frames over the limit, |cff%s%d skips|r (frames over 16.7 ms), %.1f ms/s overall",
      frameStat.max, WP.BUDGET_MS, frameStat.over, frameStat.skips > 0 and "ff4040" or "40ff40", frameStat.skips, frameStat.total / secs)
  else
    WP.Print("background work: none ran")
  end
  for name, st in pairs(Perf.jobs) do
    WP.Print("job %s: %d done, avg %.1f ms of work over %.0f frames, longest %.1f ms over %d frames%s",
      name, st.n, st.work / st.n, st.frames / st.n, st.maxWork, st.maxFrames,
      st.errors > 0 and ("|cffff4040, %d ERRORS (last: %s)|r"):format(st.errors, st.err) or "")
  end
  if Perf.skipped then WP.Print("timer rebuilds skipped because you hadn't moved: %d", Perf.skipped) end
  local order = {}
  for _, l in ipairs(Perf.sections) do order[#order + 1] = l end
  for _, l in ipairs({ "  available-quest check", "  judge one quest", "  read quest log", "  quest path (objectives)",
    "  travel directions", "  unlearned flight paths", "  flight path riding saved", "  boat routes",
    "Panel redraw", "Map pins", "Arrow (25x a second)" }) do order[#order + 1] = l end
  for _, label in ipairs(order) do
    local st = Perf.stats[label]
    if st and st.n > 0 then
      WP.Print("%s: %d calls, avg %.2f ms, max %.1f ms, %.1f ms/s", label, st.n, st.total / st.n, st.max, st.total / secs)
    end
  end
  if UpdateAddOnMemoryUsage and GetAddOnMemoryUsage then
    pcall(UpdateAddOnMemoryUsage)
    local ok, kb = pcall(GetAddOnMemoryUsage, ADDON)
    if ok and type(kb) == "number" then WP.Print("WarriorPath memory: %.1f MB", kb / 1024) end
  end
  local P = C_AddOnProfiler
  local M = Enum and Enum.AddOnProfilerMetric
  if P and P.GetAddOnMetric and M then
    local function m(metric) local ok, v = pcall(P.GetAddOnMetric, ADDON, metric) return ok and v or nil end
    local avg, peak = M.RecentAverageTime and m(M.RecentAverageTime), M.PeakTime and m(M.PeakTime)
    if avg or peak then
      WP.Print("game profiler (all WarriorPath code): recent avg %s ms per frame, peak %s ms (peak is since login, not since reset)",
        avg and ("%.2f"):format(avg) or "?", peak and ("%.1f"):format(peak) or "?")
    end
  end
end

WP.On("PLAYER_LOGIN", function()
  WP.FilterZonesForFaction()
  if #WP.Zones == 0 then
    WP.Print("no zone sections for your faction yet - quests near you and in your log still work.")
  end
  if WP.UI then WP.UI.Init() end
  if WP.QuestData then WP.QuestData.Init() end
  -- remember XP needed per level (used by the projection)
  WarriorPathDB.xpMax = WarriorPathDB.xpMax or {}
  local mx = UnitXPMax and UnitXPMax("player")
  if WP.Usable(mx) and mx > 0 then WarriorPathDB.xpMax[UnitLevel("player")] = mx end
  C_Timer.After(2, function() WP.RequestRefresh(0) end)
  WP.Print("v%s loaded. /wpath help for commands.", WP.version)
  Perf.Install()
  -- distances change as you move: the timer rebuilds only after you've moved MOVE_YARDS, or every 30 s
  -- anyway. Quest, level, bag, group and map events still rebuild right away on their own.
  local MOVE_YARDS, lastC, lastX, lastY, lastT = 20, nil, nil, nil, 0
  C_Timer.NewTicker(2.5, function()
    local _, _, _, c, x, y = WP.PlayerPos()
    local now = GetTime()
    local moved = not (c and lastC and c == lastC) or math.sqrt((x - lastX) ^ 2 + (y - lastY) ^ 2) >= MOVE_YARDS
    if moved or now - lastT >= 30 then
      lastC, lastX, lastY, lastT = c, x, y, now
      WP.RequestRefresh(0)
    else
      Perf.skipped = (Perf.skipped or 0) + 1
    end
  end)
end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local HELP = {
  "/wpath  - show/hide",
  "/wpath lock | unlock  - lock the arrow in place",
  "/wpath list  - toggle the step list",
  "/wpath next | skip  - skip the current target for this session",
  "/wpath unskip  - clear skipped targets",
  "/wpath steps  - print every step in chat, best first, with its score",
  "/wpath skipped  - quests left out as not worth the time, and why",
  "/wpath plan  - projected route to 60 (also the Plan tab)",
  "/wpath drop  - quests in your log worth abandoning, and why (also the Drop tab)",
  "/wpath stats  - session + saved total XP, XP/hour, time to level (also the Stats tab)",
  "/wpath stats resettotal  - restart the saved total",
  "/wpath pins | waypoint | sweep  - toggle map pins / Blizzard waypoint / hub sweeps",
  "/wpath flights  - the flight paths WarriorPath knows you have",
  "/wpath effort  - the quests behind the 'typical now' figure, with their XP and trip",
  "Drag the panel's bottom-right corner to resize it; scroll with the mouse wheel.",
  "/wpath zones  - zone recommendations for your level",
  "/wpath zone <name>  - lock the guide on one zone; /wpath zone alone unlocks",
  "/wpath dungeons  - dungeon recommendations and their quests",
  "/wpath auto  - toggle auto accept + auto turn-in",
  "/wpath scale 0.8  - resize",
  "/wpath rescan  - rebuild the available-quest list",
  "/wpath reset  - reset position",
  "/wpath status  - what data sources are active",
  "/wpath perf  - how much time WarriorPath is taking (perf reset to restart the count)",
  "/wpath why  - why quests near your level are or aren't in the list (counts per reason, with examples)",
  "/wpath party  - who in your group has which quest, and which of theirs you can pick up",
  "/wpath check <quest id or name>  - everything WarriorPath and Questie say about one quest",
}

SLASH_WARRIORPATH1 = "/wpath"
SLASH_WARRIORPATH2 = "/warriorpath"
SlashCmdList.WARRIORPATH = function(msg)
  local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
  if cmd == "" then
    WP.SetOpt("shown", not WP.Opt("shown")); WP.UI.ApplyVisibility()
  elseif cmd == "lock" then WP.SetOpt("locked", true); WP.Print("locked.")
  elseif cmd == "unlock" then WP.SetOpt("locked", false); WP.Print("unlocked - drag the arrow to move it.")
  elseif cmd == "list" then WP.SetOpt("showList", not WP.Opt("showList")); WP.UI.ApplyVisibility()
  elseif cmd == "next" or cmd == "skip" then WP.Navigator.SkipCurrent()
  elseif cmd == "unskip" then wipe(WP.sessionSkip); WP.Navigator.ClearSavedSkips(); WP.Print("cleared skipped targets."); WP.RequestRefresh(0)
  elseif cmd == "steps" or cmd == "all" then WP.Navigator.PrintAll()
  elseif cmd == "rows" then
    local n = tonumber(arg)
    if n and n >= 3 and n <= 40 then WP.SetOpt("panelH", 70 + math.floor(n) * 16); WP.UI.ApplyVisibility() end
  elseif cmd == "skipped" then WP.Navigator.PrintSkipped()
  elseif cmd == "drop" then WP.Navigator.PrintDrops()
  elseif cmd == "stats" and arg == "resettotal" then WP.Stats.ResetTotal(); WP.Print("saved stats total restarted.")
  elseif cmd == "stats" then WP.Stats.Print()
  elseif cmd == "effort" then WP.Navigator.PrintEffort()
  elseif cmd == "flights" then
    local list = WP.Travel.List()
    if #list == 0 then WP.Print("no flight paths learned yet - open any flight master's map.")
    else
      WP.Print("%d flight paths you have (as the game listed them when you last opened a flight map):", #list)
      for _, f in ipairs(list) do WP.Print("  %s", f.name) end
    end
    local n = 0
    for _, l in pairs(WP.FlightTimes or {}) do n = n + #l end
    WP.Print("flight times: %d routes timed on your own flights%s%s", WP.Travel.TimedCount(),
      n > 0 and (", %d from a flight-time table"):format(n) or "",
      (IsPlayerSpell and IsPlayerSpell(1225490)) and " - Frequent Flier: 20% faster" or "")
  elseif cmd == "pins" or cmd == "waypoint" or cmd == "sweep" then
    WP.SetOpt(cmd, not WP.Opt(cmd))
    WP.Print("%s %s.", cmd, WP.Opt(cmd) and "ON" or "OFF")
    WP.Navigator.Refresh()
  elseif cmd == "plan" then WP.UI.ShowTab("plan")
  elseif cmd == "zones" then WP.Navigator.PrintZones()
  elseif cmd == "zone" then
    if not arg or arg == "" then
      local was = WP.LockedZone()
      WP.SetZoneLock(nil)
      WP.Print(was and ("zone lock on %s removed - back to the zone pool."):format(was.name) or "no zone locked. /wpath zone <name> locks one.")
    else
      local z = WP.ZoneByName(arg)
      if z then WP.SetZoneLock(z); WP.Print("locked on %s: the guide stays there until you type /wpath zone.", z.name)
      else WP.Print("no zone called '%s'. /wpath zones lists the zones for your level.", arg) end
    end
    WP.RequestRefresh(0)
  elseif cmd == "dungeons" then WP.Navigator.PrintDungeons()
  elseif cmd == "auto" then
    local on = not (WP.Opt("autoAccept") and WP.Opt("autoTurnIn"))
    WP.SetOpt("autoAccept", on); WP.SetOpt("autoTurnIn", on)
    WP.Print("auto accept/turn-in %s. Hold Shift while talking to an NPC to pause it.", on and "ON" or "OFF")
  elseif cmd == "scale" then
    local s = tonumber(arg)
    if s and s >= 0.5 and s <= 2 then WP.SetOpt("scale", s); WP.UI.ApplyVisibility() end
  elseif cmd == "rescan" then WP.QuestData.Rescan(true)
  elseif cmd == "reset" then WP.SetOpt("point", nil); WP.UI.ApplyVisibility()
  elseif cmd == "status" then
    WP.Print("version %s", WP.version)
    WP.QuestData.PrintStatus()
    WP.Print("pace: %s (%s)", WP.Pace.Mode() == "time" and "learned - ranking by your real times" or "learning - ranking by XP and distance", WP.Pace.Progress())
  elseif cmd == "check" then WP.QuestData.Check(arg)
  elseif cmd == "party" then WP.Party.Print()
  elseif cmd == "why" then
    local QD, N = WP.QuestData, WP.Navigator
    local order, total, state = QD.WhyNot()
    WP.Print("why these pickups: level %d, %d quests found around your level (scan: %s)%s", UnitLevel("player"), total, tostring(state),
      WP.LockedZone() and (", zone locked on " .. WP.LockedZone().name) or "")
    table.sort(order, function(a, b) return a.count > b.count end)
    for _, r in ipairs(order) do
      WP.Print("  %s: %d  |cff888888(%s)|r", r.reason, r.count, table.concat(r.examples, ", "))
    end
    local f = N.pickupFunnel
    if f then
      WP.Print("of the %d available (last list update):", f.available)
      for _, k in ipairs({ "low for the effort (Skipped tab)", "giver in a zone not being used now", "no known giver location", "listed", "listed but too high" }) do
        WP.Print("  %s: %d", k, f[k] or 0)
      end
      local zl = {}
      for name, z in pairs(f.byZone or {}) do zl[#zl + 1] = { name = name, z = z } end
      table.sort(zl, function(a, b) return a.z.available > b.z.available end)
      if #zl > 0 then WP.Print("by the giver's zone (available / too high / listed):") end
      for i, e in ipairs(zl) do
        if i > 12 then WP.Print("  ...and %d more zones", #zl - 12) break end
        WP.Print("  %s: %d / %d / %d%s", e.name, e.z.available, e.z.held, e.z.listed, e.z.inUse and "  |cff40ff40(in use)|r" or "")
      end
    end
  elseif cmd == "perf" then if arg == "reset" then Perf.Reset(); WP.Print("performance meter reset.") else Perf.Print() end
  elseif cmd == "debug" then WarriorPathDB.debug = not WarriorPathDB.debug; WP.Print("debug %s", WarriorPathDB.debug and "on" or "off")
  else for _, l in ipairs(HELP) do WP.Print(l) end end
end
