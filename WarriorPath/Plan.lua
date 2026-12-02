-- WarriorPath: projected route from your current level to 60.
--
-- A simulation, not a script: starting from what's in your log and what you've already done,
-- it repeatedly picks the zone (or dungeon) with the most worthwhile XP available at the level
-- you'd be at, "does" those quests (unlocking their follow-ups), levels you up, and moves on.
-- Same keep/skip rules as the live guide. Re-run it any time; it changes as you play.
local _, WP = ...
local P = {}
WP.Plan = P
P.state = "idle"
P.segments = {}

-- XP from level L to L+1: the game's own number for your current level, else Forever's published table
local function xpToLevel(lvl)
  if lvl == UnitLevel("player") then
    local m = UnitXPMax("player")
    if WP.Usable(m) and m > 0 then return m end
  end
  return WP.XPToLevel[lvl] or (WarriorPathDB.xpMax and WarriorPathDB.xpMax[lvl])
end

local lastUI = 0
local function progress(text)
  P.progress = text
  local now = GetTime()
  if WP.UI and now - lastUI > 0.5 then lastUI = now; WP.UI.Update() end
end

local build
function P.Build()
  if P.state == "running" then return end
  P.startedAt, P.progress = GetTime(), nil
  local ok, err = pcall(build)
  if not ok then
    P.state, P.segments = "done", { { header = "Couldn't build the plan: " .. tostring(err) } }
    if WP.UI then WP.UI.Update() end
  end
end

build = function()
  local QD, V, N = WP.QuestData, WP.Value, WP.Navigator
  if not QD.HasDB() then
    P.state, P.segments = "done", { { header = "The plan needs QuestieDB (not loaded)." } }
    if WP.UI then WP.UI.Update() end
    return
  end
  P.state = "running"
  if WP.UI then WP.UI.Update() end
  N.Refresh()

  -- show the database scan's progress while it runs
  local watch
  watch = C_Timer.NewTicker(0.25, function()
    if P.state ~= "running" or P.progress then watch:Cancel() return end
    local i, n = QD.PlanScanProgress()
    if i and n and n > 0 then progress(("reading QuestieDB: %d%%"):format(math.floor(i / n * 100))) end
  end)
  QD.ScanToMax(function(pool)
    local work = (function()
      local lvl = UnitLevel("player")
      local cur = (UnitXP and UnitXP("player")) or 0
      if not WP.Usable(cur) then cur = 0 end
      local simDone = {}
      local heldLog = {}
      local function done(id) return simDone[id] or QD.IsDone(id) end
      local segments = {}
      local simLvl, simXP = lvl, cur

      local function gain(xp)
        if not xp then return end
        simXP = simXP + xp
        while simLvl < 60 and xpToLevel(simLvl) and simXP >= xpToLevel(simLvl) do
          simXP = simXP - xpToLevel(simLvl)
          simLvl = simLvl + 1
        end
      end
      local function levelF()
        local need = xpToLevel(simLvl)
        return simLvl + ((simLvl < 60 and need) and simXP / need or 0)
      end
      local timed = V.Mode() == "time"

      -- Time bookkeeping (only in time mode, i.e. once your pace is learned). Nothing is estimated:
      -- a quest or trip that can't be timed from your own pace is counted in P.untimed, not guessed.
      local here = (function() local m, x, y = WP.PlayerPos(); return (m and x) and { map = m, x = x, y = y } or nil end)()
      local pos = here
      local untimed = { quests = 0, travel = 0, dungeons = 0, partial = 0 }
      local totalSec = timed and 0 or nil
      local speed = V.Speed()
      local function walk(a, b)
        -- getting between two stops on one continent the way the directions go: riding at your speed, or
        -- riding to a flight path you have + the flight from your flight-time table + riding from the landing.
        -- nil when it needs a boat, or a flight that hasn't been timed yet
        if not (a and b and speed) then return nil end
        return (WP.Travel.HopSeconds(a, b, speed))
      end
      local function addTime(seg, sec)
        if not timed then return end
        seg.sec = (seg.sec or 0) + sec
        totalSec = totalSec + sec
      end

      -- 1) Finish what's already in your log (skipping low-value ones); nearest quest next
      do
        local seg = { header = "Finish your current quests", from = levelF(), quests = {}, xp = 0 }
        local todo = {}
        for _, e in ipairs(QD.log or {}) do
          if not WP.DungeonForArea(QD.QuestZoneArea(e.id)) and not e.lowXP then
            -- too high for you now (3+ levels): done later, once the simulation reaches its level
            local need = (not e.complete) and QD.ReadyLevel(e.id, e) or nil
            if need and need > simLvl then heldLog[#heldLog + 1] = { e = e, need = need } else todo[#todo + 1] = e end
          end
        end
        while #todo > 0 do
          local bi, by, bu, bfin = 1, nil, nil, nil
          if timed and pos then
            for i, e in ipairs(todo) do
              local y, u, fin = V.Path(e.id, pos, e.objectives)
              if y and (not by or y < by) then bi, by, bu, bfin = i, y, u, fin end
            end
          end
          local e = table.remove(todo, bi)
          local xp = V.XP(e.id, simLvl)
          seg.quests[#seg.quests + 1] = e.title .. (xp and "" or " (XP unknown)")
          seg.xp = seg.xp + (xp or 0)
          if timed then
            if by then
              local c, _, partial = V.Cost(by, bu)
              addTime(seg, c)
              if partial then untimed.partial = untimed.partial + 1 end
              pos = bfin or pos
            else
              untimed.quests = untimed.quests + 1
            end
          end
          simDone[e.id] = true
          gain(xp)
        end
        seg.to = levelF()
        if #seg.quests > 0 then segments[#segments + 1] = seg end
      end
      coroutine.yield()

      -- 2) Judge the pool once (keep/skip at today's reference rate) - after the step list's own rebuild
      while N.Busy and N.Busy() do coroutine.yield() end
      local kept = {}
      for i, rec in ipairs(pool) do
        if i % 25 == 1 then progress(("judging quests: %d of %d"):format(i, #pool)) end
        if not QD.InLog(rec.id) and QD.QuestieAllows(rec.id) then
          local v = V.Evaluate(rec.id)
          local keep = rec.dungeon ~= nil or (V.Judge(v, N.ref, rec.classQuest))
          if keep then
            rec.v = v
            local pts = QD.StarterPoints(rec)
            rec.zone = pts[1] and WP.ZoneOf(pts[1].map)
            kept[#kept + 1] = rec
          end
        end
        WP.MaybeYield()
      end

      local zoneByMap = {}
      for _, z in ipairs(WP.Zones) do if z.map then zoneByMap[z.map] = z end end
      local ranDungeon = {}
      local lastZone
      local guard = 0

      -- 3) Simulate zone by zone
      while simLvl < 60 and guard < 60 do
        guard = guard + 1
        progress(("simulating: level %.1f"):format(levelF()))
        -- quests from your log that were too high: do them once you've reached their level
        do
          local seg = { header = "Quests in your log you're now ready for", from = levelF(), quests = {}, xp = 0 }
          for i = #heldLog, 1, -1 do
            local h = heldLog[i]
            if h.need <= simLvl and not simDone[h.e.id] then
              table.remove(heldLog, i)
              local e = h.e
              local xp = V.XP(e.id, simLvl)
              seg.quests[#seg.quests + 1] = e.title .. (xp and "" or " (XP unknown)")
              seg.xp = seg.xp + (xp or 0)
              if timed then
                local y, u, fin = pos and V.Path(e.id, pos, e.objectives)
                if y then
                  local c, _, partial = V.Cost(y, u)
                  addTime(seg, c)
                  if partial then untimed.partial = untimed.partial + 1 end
                  pos = fin or pos
                else
                  untimed.quests = untimed.quests + 1
                end
              end
              simDone[e.id] = true
              gain(xp)
            end
          end
          seg.to = levelF()
          if #seg.quests > 0 then segments[#segments + 1] = seg end
        end
        local L = simLvl
        local byZone, dungeonQs = {}, {}
        for _, rec in ipairs(kept) do
          if not simDone[rec.id] and rec.rlvl <= L and (QD.ReadyLevel(rec.id) or 0) <= L and QD.PrereqsMet(rec, done) then
            if rec.dungeon then
              local d = rec.dungeon
              if not ranDungeon[d] and L >= d.min and L <= d.max then
                dungeonQs[d] = dungeonQs[d] or {}
                table.insert(dungeonQs[d], rec)
              end
            else
              local z = rec.zone and zoneByMap[rec.zone]
              if z and L >= z.min and L <= z.max then
                local b = byZone[z] or { zone = z, recs = {}, xp = 0 }
                byZone[z] = b
                b.recs[#b.recs + 1] = rec
                b.xp = b.xp + (V.XP(rec.id, L) or 0)
              end
            end
          end
        end

        -- a dungeon with 2+ quests ready? run it
        local dPick
        for d, qs in pairs(dungeonQs) do
          if #qs >= 2 and (not dPick or #qs > #dungeonQs[dPick]) then dPick = d end
        end
        if dPick then
          local seg = { header = "Run " .. dPick.name, dungeon = true, from = levelF(), quests = {}, xp = 0 }
          for _, rec in ipairs(dungeonQs[dPick]) do
            local xp = V.XP(rec.id, simLvl)
            seg.quests[#seg.quests + 1] = QD.QuestName(rec.id) .. (xp and "" or " (XP unknown)")
            seg.xp = seg.xp + (xp or 0)
            simDone[rec.id] = true
            gain(xp)
          end
          local runSec, runXP, nRuns = WP.Pace.RunMedian(dPick.name)
          if runSec then
            seg.xp = seg.xp + runXP
            addTime(seg, runSec)
            gain(runXP)
            seg.note = ("includes mob XP from your own runs (%d run%s)"):format(nRuns, nRuns == 1 and "" or "s")
          else
            seg.note = "quest XP only - mob XP and run time are added once you've done a run"
            if timed then untimed.dungeons = untimed.dungeons + 1 end
          end
          -- getting to the dungeon entrance
          if timed then
            local ent = dPick.entranceX and { map = dPick.entranceMap, x = dPick.entranceX, y = dPick.entranceY }
            local w = ent and walk(pos, ent)
            if w then addTime(seg, w); pos = ent else untimed.travel = untimed.travel + 1 end
          end
          seg.to = levelF()
          ranDungeon[dPick] = true
          segments[#segments + 1] = seg
        else
          -- best zone (stay put if your current one is still close to the best: saves travel)
          local best
          for _, b in pairs(byZone) do if not best or b.xp > best.xp then best = b end end
          if lastZone and byZone[lastZone] and best and byZone[lastZone].xp >= best.xp * 0.6 then best = byZone[lastZone] end
          -- your zone lock wins while it has quests
          local lz = WP.LockedZone()
          if lz and byZone[lz] and byZone[lz].xp > 0 then best = byZone[lz] end
          if not best then
            segments[#segments + 1] = { header = ("Out of worthwhile quests at level %.1f"):format(levelF()),
              note = "The rest has to come from dungeons, grinding, or quests you add back from the Skipped tab.", from = levelF(), to = levelF(), quests = {} }
            break
          end
          local seg = { header = best.zone.name, zoneSeg = best.zone, from = levelF(), quests = {}, xp = 0 }
          local recs = best.recs
          -- quests in visiting order: nearest giver next (from where the previous one was turned in)
          local left = {}
          for _, r in ipairs(recs) do left[#left + 1] = r end
          table.sort(left, function(a, b) return (a.v.bestEff or 0) > (b.v.bestEff or 0) end)
          while #left > 0 do
            local bi = 1
            if timed and pos then
              local by
              for i, r in ipairs(left) do
                local y = r.v.startPoint and V.Yards(pos, r.v.startPoint)
                if y and (not by or y < by) then bi, by = i, y end
              end
            end
            local rec = table.remove(left, bi)
            local xp = V.XP(rec.id, simLvl)
            seg.quests[#seg.quests + 1] = QD.QuestName(rec.id) .. (xp and "" or " (XP unknown)")
            seg.xp = seg.xp + (xp or 0)
            if timed then
              local w = walk(pos, rec.v.startPoint)
              -- a hop that needs a boat, or a flight not timed yet, isn't timed
              if not w and pos and rec.v.startPoint then untimed.travel = untimed.travel + 1 end
              if rec.v.cost and rec.v.unit == "sec" then
                addTime(seg, rec.v.cost + (w or 0))
                if rec.v.partial then untimed.partial = untimed.partial + 1 end
              else
                untimed.quests = untimed.quests + 1
              end
              pos = rec.v.finPoint or rec.v.startPoint or pos
            end
            simDone[rec.id] = true
            gain(xp)
            if simLvl >= 60 then break end
          end
          seg.to = levelF()
          if lastZone ~= best.zone then seg.travel = true end
          lastZone = best.zone
          -- merge with the previous segment if it's the same zone (follow-ups unlocked)
          local prev = segments[#segments]
          if prev and prev.zoneSeg == best.zone then
            for _, q in ipairs(seg.quests) do prev.quests[#prev.quests + 1] = q end
            prev.xp, prev.to = prev.xp + seg.xp, seg.to
            if seg.sec then prev.sec = (prev.sec or 0) + seg.sec end
          else
            segments[#segments + 1] = seg
          end
        end
        coroutine.yield()
      end
      if simLvl >= 60 then segments[#segments + 1] = { header = "Level 60 reached", from = 60, to = 60, quests = {} } end
      -- running total after each segment
      local run = 0
      for _, sg in ipairs(segments) do
        if sg.sec then run = run + sg.sec end
        sg.cum = timed and run or nil
      end
      P.segments = segments
      P.totalSec, P.untimed, P.endLevel, P.timed = totalSec, untimed, levelF(), timed
    end)
    local function finish(err)
      if err then
        WP.Debug("plan error: %s", tostring(err))
        P.segments = { { header = "Couldn't build the plan: " .. tostring(err) } }
      end
      P.state = "done"
      P.progress = nil
      P.builtAt = UnitLevel("player")
      P.took = GetTime() - (P.startedAt or GetTime())
      if WP.UI then WP.UI.Update() end
    end
    WP.StartJob("plan", work, function() finish() end, function(_, err) finish(err) end)
  end)
end

WP.On("PLAYER_LEVEL_UP", function() if P.state == "done" then P.state = "stale" end end)
