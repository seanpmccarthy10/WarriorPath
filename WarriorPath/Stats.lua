-- WarriorPath: stats measured from your XP bar and the clock. Nothing assumed.
--
-- Active time (the clock): you're playing while you move, fight, cast, gain XP, loot or have an NPC window
-- open. After IDLE_SECS (2 minutes) with none of those - or once the game marks you AFK - the clock stops,
-- back-dated to your last activity. A pause shorter than that counts as play.
--
-- Your XP/hour: from your recorded play within RATE_LEVELS (2) levels of your current level, newest first,
-- up to RATE_SECS (5 hours) of it. Play is recorded in chunks of at most CHUNK_SECS (15 minutes) at one
-- level. A rate is quoted once there are MIN_SECS (5 minutes) of such play with some XP gained.
-- Until then, the game's /played figure for this level is used: XP into this level / time played at it.
-- That one includes idle time (the game counts every logged-in second), so it runs low; it says so.
--
-- Time to level / to 60 = XP still needed / that XP per hour.
local _, WP = ...
local S = {}
WP.Stats = S

S.IDLE_SECS = 120
S.RATE_LEVELS = 2
S.RATE_SECS = 5 * 3600
S.MIN_SECS = 300
S.CHUNK_SECS = 900
local MAX_CHUNKS = 600 -- 150 hours of play at 15-minute chunks
local TICK = 5

local session

local function xpNeeded(lvl)
  if lvl == UnitLevel("player") then
    local m = UnitXPMax("player")
    if WP.Usable(m) and m > 0 then return m end
  end
  return WP.XPToLevel[lvl] or (WarriorPathDB.xpMax and WarriorPathDB.xpMax[lvl])
end

local function totals()
  local t = WarriorPathCharDB.totals
  if not t then
    t = { since = time(), lvl0 = UnitLevel("player"), active = 0, xp = 0, questXP = 0, quests = 0 }
    WarriorPathCharDB.totals = t
  end
  return t
end

local function chunks()
  WarriorPathCharDB.rateLog = WarriorPathCharDB.rateLog or {}
  return WarriorPathCharDB.rateLog
end

-- the chunk play is being recorded into: same session, same level, under CHUNK_SECS
local function chunk()
  local log, lvl = chunks(), UnitLevel("player")
  local c = log[#log]
  if not (c and c.sid == session.sid and c.lvl == lvl and c.secs < S.CHUNK_SECS) then
    c = { sid = session.sid, lvl = lvl, secs = 0, xp = 0, t = time() }
    log[#log + 1] = c
    while #log > MAX_CHUNKS do table.remove(log, 1) end
  end
  return c
end

local function start()
  local xp, now = UnitXP("player"), GetTime()
  session = {
    sid = time(), t0 = now, active = 0, xp = 0, questXP = 0, quests = 0,
    lvl0 = UnitLevel("player"), lastLvl = UnitLevel("player"), lastXP = WP.Usable(xp) and xp or 0,
    lastActive = now, counted = now,
  }
end

---------------------------------------------------------------------------
-- The clock
---------------------------------------------------------------------------
-- add active seconds up to time t
local function commit(t)
  if t <= session.counted then return end
  local d = t - session.counted
  session.counted = t
  session.active = session.active + d
  local c = chunk()
  c.secs = c.secs + d
  local tot = totals()
  tot.active = tot.active + d
  local lt = WarriorPathCharDB.levelTime
  if lt then lt[c.lvl] = (lt[c.lvl] or 0) + d end
end

-- something you did: a short pause before it counts as play, a long one doesn't
function S.Active(now)
  if not session then return end
  now = now or GetTime()
  if now - session.lastActive <= S.IDLE_SECS then commit(now) else session.counted = now end
  session.lastActive = now
end

local function busy()
  if UnitIsAFK and UnitIsAFK("player") then return false end
  if GetUnitSpeed and (GetUnitSpeed("player") or 0) > 0 then return true end
  if UnitAffectingCombat and UnitAffectingCombat("player") then return true end
  if UnitOnTaxi and UnitOnTaxi("player") then return true end
  if UnitCastingInfo and UnitCastingInfo("player") then return true end
  if UnitChannelInfo and UnitChannelInfo("player") then return true end
  return false
end

function S.Tick(now)
  if not session then return end
  now = now or GetTime()
  if UnitIsAFK and UnitIsAFK("player") then
    commit(math.min(now, session.lastActive)) -- the game says AFK: nothing after your last activity counts
    session.lastActive = math.min(session.lastActive, now - S.IDLE_SECS - 1)
    return
  end
  if busy() then S.Active(now) return end
  commit(session.lastActive) -- still within the pause window: hold the rest until you act (or go idle)
end

function S.IsIdle(now)
  return session and ((now or GetTime()) - session.lastActive > S.IDLE_SECS) or false
end

-- active seconds so far, counting a pause still under IDLE_SECS as play
local function activeNow(now)
  if not session then return 0 end
  local pending = 0
  if now - session.lastActive <= S.IDLE_SECS and now > session.counted then pending = now - session.counted end
  return session.active + pending
end

for _, ev in ipairs({ "PLAYER_STARTED_MOVING", "PLAYER_STOPPED_MOVING", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
  "LOOT_OPENED", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE", "QUEST_ACCEPTED", "GOSSIP_SHOW", "MERCHANT_SHOW",
  "TAXIMAP_OPENED", "TRAINER_SHOW", "BANKFRAME_OPENED" }) do
  WP.On(ev, function() S.Active() end)
end
WP.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit) if unit == "player" then S.Active() end end)

---------------------------------------------------------------------------
-- /played: the game's time at this level (includes idle time)
---------------------------------------------------------------------------
local playedWait
WP.On("TIME_PLAYED_MSG", function(_, total, atLevel)
  if WP.Usable(atLevel) and type(atLevel) == "number" then
    S.played = { atLevel = atLevel, total = total, at = GetTime(), lvl = UnitLevel("player") }
  end
  if playedWait then
    -- we asked quietly: give the chat frames back their /played message
    local frames = playedWait
    playedWait = nil
    C_Timer.After(0, function() for _, f in ipairs(frames) do f:RegisterEvent("TIME_PLAYED_MSG") end end)
  end
end)

-- ask the game for /played without printing it in chat (only if nothing else already asked)
function S.RequestPlayed()
  if S.played or not RequestTimePlayed then return end
  local frames = {}
  for i = 1, (NUM_CHAT_WINDOWS or 10) do
    local f = _G["ChatFrame" .. i]
    if f and f.IsEventRegistered and f:IsEventRegistered("TIME_PLAYED_MSG") then
      f:UnregisterEvent("TIME_PLAYED_MSG")
      frames[#frames + 1] = f
    end
  end
  playedWait = frames
  RequestTimePlayed()
  C_Timer.After(10, function() -- no answer: never leave the chat frames without it
    if playedWait == frames then
      playedWait = nil
      for _, f in ipairs(frames) do f:RegisterEvent("TIME_PLAYED_MSG") end
    end
  end)
end

---------------------------------------------------------------------------
-- XP
---------------------------------------------------------------------------
WP.On("PLAYER_LOGIN", function()
  start()
  totals()
  WarriorPathCharDB.levelTime = WarriorPathCharDB.levelTime or {}
  C_Timer.NewTicker(TICK, function() S.Tick() end)
  C_Timer.After(5, S.RequestPlayed)
end)

WP.On("PLAYER_LEVEL_UP", function()
  if S.played then S.played = { atLevel = 0, at = GetTime(), lvl = (S.played.lvl or 0) + 1 } end
end)

WP.On("PLAYER_XP_UPDATE", function()
  if not session then return end
  local xp, lvl = UnitXP("player"), UnitLevel("player")
  if not WP.Usable(xp) then return end
  local gained
  if lvl == session.lastLvl then
    gained = xp - session.lastXP
  elseif lvl > session.lastLvl then
    local first = xpNeeded(session.lastLvl)
    if first then
      gained = first - session.lastXP + xp
      for l = session.lastLvl + 1, lvl - 1 do
        local n = xpNeeded(l)
        if not n then gained = nil break end
        gained = gained + n
      end
    end
  end
  if gained and gained > 0 then
    S.Active()
    session.xp = session.xp + gained
    chunk().xp = chunk().xp + gained
    local t = totals()
    t.xp = t.xp + gained
  end
  session.lastXP, session.lastLvl = xp, lvl
end)

WP.On("QUEST_TURNED_IN", function(_, _, xpReward)
  if not session then return end
  S.Active()
  local t = totals()
  session.quests = session.quests + 1
  t.quests = t.quests + 1
  if WP.Usable(xpReward) and xpReward then
    session.questXP = session.questXP + xpReward
    t.questXP = t.questXP + xpReward
  end
end)

---------------------------------------------------------------------------
-- Your XP/hour
---------------------------------------------------------------------------
-- From recorded play near your level. Returns rate, basis (or nil, basis with .secs so far).
function S.Rate(lvl)
  lvl = lvl or UnitLevel("player")
  local log = chunks()
  local secs, xp, lo, hi, sids, nsid = 0, 0, nil, nil, {}, 0
  for i = #log, 1, -1 do
    local c = log[i]
    if c.secs > 0 and math.abs(c.lvl - lvl) <= S.RATE_LEVELS then
      secs, xp = secs + c.secs, xp + c.xp
      lo, hi = math.min(lo or c.lvl, c.lvl), math.max(hi or c.lvl, c.lvl)
      if not sids[c.sid] then sids[c.sid] = true; nsid = nsid + 1 end
      if secs >= S.RATE_SECS then break end
    end
  end
  local basis = { source = "play", secs = secs, lo = lo, hi = hi, sessions = nsid }
  if secs >= S.MIN_SECS and xp > 0 then return xp / secs * 3600, basis end
  return nil, basis
end

-- From /played at this level (includes idle time)
function S.PlayedRate()
  local p = S.played
  if not (p and p.lvl == UnitLevel("player")) then return nil end
  local xp = UnitXP("player")
  if not (WP.Usable(xp) and xp > 0) then return nil end
  local secs = p.atLevel + (GetTime() - p.at)
  if secs < S.MIN_SECS then return nil end
  return xp / secs * 3600, { source = "played", secs = secs }
end

-- Everything the Stats tab shows. Values that can't be measured yet are nil.
function S.Get()
  if not session then start() end
  local now = GetTime()
  local secs = now - session.t0
  local active = activeNow(now)
  local lvl = UnitLevel("player")
  local xp, max = UnitXP("player"), UnitXPMax("player")
  local out = {
    secs = secs, active = active, idle = S.IsIdle(now), xp = session.xp, questXP = session.questXP,
    killXP = math.max(0, session.xp - session.questXP), quests = session.quests, lvl = lvl, lvl0 = session.lvl0,
  }
  if WP.Usable(xp) and WP.Usable(max) and max > 0 then
    out.toNext = max - xp
    local to60 = out.toNext
    for l = lvl + 1, 59 do
      local n = xpNeeded(l)
      if not n then to60 = nil break end
      to60 = to60 + n
    end
    out.to60 = (lvl < 60) and to60 or 0
  end
  local rested = GetXPExhaustion and GetXPExhaustion()
  out.rested = WP.Usable(rested) and rested or 0
  if active >= S.MIN_SECS and session.xp > 0 then out.xph = session.xp / active * 3600 end
  local t = totals()
  out.total = { since = t.since, lvl0 = t.lvl0, active = t.active, xp = t.xp, questXP = t.questXP,
    killXP = math.max(0, t.xp - t.questXP), quests = t.quests }
  if t.active >= S.MIN_SECS and t.xp > 0 then out.total.xph = t.xp / t.active * 3600 end

  local rate, basis = S.Rate(lvl)
  out.progress = basis -- how much near-level play there is so far
  if not rate then rate, basis = S.PlayedRate() end
  out.rate, out.basis = rate, rate and basis or nil
  out.rateFrom = rate and basis.source or nil
  if rate then
    if out.toNext then out.etaNext = out.toNext / rate * 3600 end
    if out.to60 then out.eta60 = out.to60 / rate * 3600 end
  end
  out.levelTime = WarriorPathCharDB.levelTime or {}
  return out
end

-- One line saying where the XP/hour comes from
function S.BasisText(st)
  local b = st.basis
  if not b then
    local p = st.progress
    return ("needs %s of play near your level with some XP (%s so far)"):format(S.Duration(S.MIN_SECS), S.Duration(p and p.secs or 0))
  end
  if b.source == "played" then return "from /played at this level (includes idle time, so it runs low)" end
  local lv = (b.lo == b.hi) and ("level " .. b.lo) or ("levels " .. b.lo .. "-" .. b.hi)
  return ("from %s of play at %s, %d session%s"):format(S.Duration(b.secs), lv, b.sessions, b.sessions == 1 and "" or "s")
end

function S.Reset() start() end
function S.ResetTotal() WarriorPathCharDB.totals = nil; totals() end

function S.Duration(sec)
  if not sec then return "-" end
  local h = math.floor(sec / 3600)
  local m = math.floor((sec % 3600) / 60)
  if h > 0 then return ("%dh %02dm"):format(h, m) end
  return ("%dm"):format(m)
end

function S.Print()
  local st = S.Get()
  local V = WP.Value
  if st.rate then
    WP.Print("%s XP/hour (%s)", V.Short(st.rate), S.BasisText(st))
    WP.Print("  next level in %s, level 60 in %s", S.Duration(st.etaNext), S.Duration(st.eta60))
  else
    WP.Print("XP/hour: %s", S.BasisText(st))
  end
  WP.Print("this session: %s played (%s active), %s XP (%s from %d quests, %s from kills/exploring)",
    S.Duration(st.secs), S.Duration(st.active), V.Short(st.xp), V.Short(st.questXP), st.quests, V.Short(st.killXP))
end
