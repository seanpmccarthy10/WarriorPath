-- WarriorPath: stats measured from your XP bar and the clock. No estimates:
-- "time to level" is simply XP still needed / your XP per hour.
-- Two blocks: this session (resets at login) and a saved total since you started (never resets on its own).
local _, WP = ...
local S = {}
WP.Stats = S

local session
local AFK_TICK = 10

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

local function start()
  local xp = UnitXP("player")
  session = {
    t0 = GetTime(), afk = 0, xp = 0, questXP = 0, quests = 0,
    lvl0 = UnitLevel("player"), lastLvl = UnitLevel("player"), lastXP = WP.Usable(xp) and xp or 0,
  }
end

WP.On("PLAYER_LOGIN", function()
  start()
  totals()
  WarriorPathCharDB.levelTime = WarriorPathCharDB.levelTime or {}
  -- time at each level (active time only: AFK is not counted)
  C_Timer.NewTicker(AFK_TICK, function()
    if UnitIsAFK and UnitIsAFK("player") then session.afk = session.afk + AFK_TICK return end
    local lvl = UnitLevel("player")
    WarriorPathCharDB.levelTime[lvl] = (WarriorPathCharDB.levelTime[lvl] or 0) + AFK_TICK
    local t = totals()
    t.active = t.active + AFK_TICK
  end)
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
    session.xp = session.xp + gained
    local t = totals()
    t.xp = t.xp + gained
  end
  session.lastXP, session.lastLvl = xp, lvl
end)

WP.On("QUEST_TURNED_IN", function(_, _, xpReward)
  if not session then return end
  local t = totals()
  session.quests = session.quests + 1
  t.quests = t.quests + 1
  if WP.Usable(xpReward) and xpReward then
    session.questXP = session.questXP + xpReward
    t.questXP = t.questXP + xpReward
  end
end)

-- Everything the Stats tab shows. Values that can't be measured yet are nil.
function S.Get()
  if not session then start() end
  local now = GetTime()
  local secs = now - session.t0
  local active = secs - session.afk
  local lvl = UnitLevel("player")
  local xp, max = UnitXP("player"), UnitXPMax("player")
  local out = {
    secs = secs, active = active, xp = session.xp, questXP = session.questXP,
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
  if active >= 300 and session.xp > 0 then -- at least 5 minutes of play before quoting a rate
    out.xph = session.xp / active * 3600
  end
  local t = totals()
  out.total = { since = t.since, lvl0 = t.lvl0, active = t.active, xp = t.xp, questXP = t.questXP,
    killXP = math.max(0, t.xp - t.questXP), quests = t.quests }
  if t.active >= 300 and t.xp > 0 then out.total.xph = t.xp / t.active * 3600 end
  -- time-to-level uses your saved total rate (more play behind it); this session's rate until that exists
  local rate = out.total.xph or out.xph
  out.rateFrom = out.total.xph and "total" or (out.xph and "session") or nil
  if rate then
    if out.toNext then out.etaNext = out.toNext / rate * 3600 end
    if out.to60 then out.eta60 = out.to60 / rate * 3600 end
  end
  out.levelTime = WarriorPathCharDB.levelTime or {}
  return out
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
  WP.Print("this session: %s played (%s active), %s XP (%s from %d quests, %s from kills/exploring)",
    S.Duration(st.secs), S.Duration(st.active), V.Short(st.xp), V.Short(st.questXP), st.quests, V.Short(st.killXP))
  if st.xph then WP.Print("  %s XP/hour this session", V.Short(st.xph))
  else WP.Print("  XP/hour shows after 5 minutes of play with some XP gained.") end
  local t = st.total
  WP.Print("since %s (level %d): %s active, %s XP (%s from %d quests, %s from kills/exploring)%s",
    date("%m/%d/%Y", t.since), t.lvl0, S.Duration(t.active), V.Short(t.xp), V.Short(t.questXP), t.quests, V.Short(t.killXP),
    t.xph and (", " .. V.Short(t.xph) .. " XP/hour") or "")
  if st.etaNext then
    WP.Print("  next level in %s, level 60 in %s at your %s rate", S.Duration(st.etaNext), S.Duration(st.eta60), st.rateFrom == "total" and "overall" or "session")
  end
end
