-- WarriorPath: learns YOUR pace from how you actually play. No assumed numbers.
--  * travel speed  : sampled once a second while you're moving (not on a flight path)
--  * kill / item / object time : seconds between quest-objective progress ticks (gaps over 4 min are breaks, ignored)
--  * dungeon runs  : time spent and XP gained inside each dungeon visit
-- Until enough samples exist, WarriorPath ranks by real XP and real distance only.
local _, WP = ...
local Pace = {}
WP.Pace = Pace

local NEED = { speed = 30, kill = 8, item = 8, object = 5 }
local MAX_GAP = 240
local KEEP = { speed = 300, kill = 60, item = 60, object = 40 }
local TYPE = { monster = "kill", item = "item", object = "object" }

local function store()
  WarriorPathCharDB.pace = WarriorPathCharDB.pace or { speed = {}, kill = {}, item = {}, object = {}, runs = {} }
  return WarriorPathCharDB.pace
end

local function median(list)
  if not list or #list == 0 then return nil end
  local c = {}
  for i, v in ipairs(list) do c[i] = v end
  table.sort(c)
  return c[math.floor(#c / 2) + 1]
end

local function add(kind, v)
  local s = store()
  local l = s[kind]
  l[#l + 1] = v
  while #l > KEEP[kind] do table.remove(l, 1) end
end

function Pace.Count(kind) return #(store()[kind] or {}) end
function Pace.Has(kind) return Pace.Count(kind) >= NEED[kind] end
function Pace.Get(kind) if Pace.Has(kind) then return median(store()[kind]) end end

-- "time" once speed, kill and item pace are learned; otherwise "distance"
local announced = false
function Pace.Mode()
  local ready = Pace.Has("speed") and Pace.Has("kill") and Pace.Has("item")
  if ready and not announced and WarriorPathCharDB.paceAnnounced ~= true then
    announced = true
    WarriorPathCharDB.paceAnnounced = true
    WP.Print("learned your pace - ranking now uses your real times.")
  end
  return ready and "time" or "distance"
end

function Pace.Progress()
  return ("speed %d/%d, kills %d/%d, loot %d/%d, objects %d/%d"):format(
    math.min(Pace.Count("speed"), NEED.speed), NEED.speed, math.min(Pace.Count("kill"), NEED.kill), NEED.kill,
    math.min(Pace.Count("item"), NEED.item), NEED.item, math.min(Pace.Count("object"), NEED.object), NEED.object)
end

-- Dungeon runs you've done (time + XP), optionally for one dungeon
function Pace.Runs(name)
  local out = {}
  for _, r in ipairs(store().runs or {}) do
    if not name or r.name == name then out[#out + 1] = r end
  end
  return out
end
function Pace.RunMedian(name)
  local runs = Pace.Runs(name)
  if #runs == 0 then runs = Pace.Runs(nil) end
  if #runs == 0 then return nil end
  local t, x = {}, {}
  for i, r in ipairs(runs) do t[i], x[i] = r.sec, r.xp end
  return median(t), median(x), #runs
end

---------------------------------------------------------------------------
-- Sampling
---------------------------------------------------------------------------
WP.On("PLAYER_LOGIN", function()
  C_Timer.NewTicker(1, function()
    if UnitOnTaxi and UnitOnTaxi("player") then return end
    if UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then return end
    local cur = GetUnitSpeed and GetUnitSpeed("player")
    if WP.Usable(cur) and cur > 0 and cur < 40 then add("speed", cur) end
  end)
end)

local lastTick, lastCount = {}, {}
WP.On("QUEST_LOG_UPDATE", function()
  local now = GetTime()
  for _, e in ipairs((WP.QuestData and WP.QuestData.log) or {}) do
    for i, o in ipairs(e.objectives or {}) do
      local key = e.id .. ":" .. i
      local n = o.numFulfilled or 0
      local prev = lastCount[key]
      if prev and n > prev then
        local kind = TYPE[o.type or ""]
        local since = lastTick[e.id]
        if kind and since and (now - since) <= MAX_GAP then
          add(kind, (now - since) / (n - prev))
        end
        lastTick[e.id] = now
      elseif prev == nil and n > 0 then
        lastTick[e.id] = lastTick[e.id] or now
      end
      lastCount[key] = n
    end
  end
end)
WP.On("QUEST_ACCEPTED", function(_, questID) lastTick[questID] = nil end)

-- Dungeon runs: entering a 5-player instance starts a run; leaving ends it.
-- XP gained = what the XP bar moved, using UnitXPMax for each level you pass.
local run
local function xpNeeded(lvl)
  if lvl == UnitLevel("player") then
    local m = UnitXPMax("player")
    if WP.Usable(m) and m > 0 then return m end
  end
  return WP.XPToLevel[lvl] or (WarriorPathDB.xpMax and WarriorPathDB.xpMax[lvl])
end
WP.On("PLAYER_ENTERING_WORLD", function()
  local inInstance, kind = IsInInstance()
  local xp = UnitXP("player")
  if not WP.Usable(xp) then return end
  if inInstance and kind == "party" then
    if not run then run = { name = GetInstanceInfo(), start = GetTime(), lvl = UnitLevel("player"), xp = xp } end
  elseif run then
    local sec = GetTime() - run.start
    local lvl = UnitLevel("player")
    local gained
    if lvl == run.lvl then
      gained = xp - run.xp
    else
      local first = xpNeeded(run.lvl)
      if first then
        gained = first - run.xp + xp
        for l = run.lvl + 1, lvl - 1 do
          local n = xpNeeded(l)
          if not n then gained = nil break end
          gained = gained + n
        end
      end
    end
    if gained and sec > 300 then
      local runs = store().runs
      runs[#runs + 1] = { name = run.name, sec = math.floor(sec), xp = gained, lvl = lvl }
      while #runs > 30 do table.remove(runs, 1) end
      WP.Print("recorded your %s run: %d min, %s XP.", run.name or "dungeon", math.floor(sec / 60), WP.Value.Short(gained))
    end
    run = nil
  end
end)
