-- WarriorPath: party mode. Who in your group has which quest, and helping everyone pick up the same ones.
--  * WarriorPath users in your group swap their quest logs over hidden addon messages, and each one tells
--    the others, for every quest someone else has, whether they can pick it up themselves and if not why
--    (done, needs level N, needs prerequisite X...). Everything is worked out on the player's own client
--    from their own quest history - nothing is guessed about anyone else.
--  * Group members without WarriorPath: the game's own check (C_QuestLog.IsUnitOnQuest) shows whether
--    they have a quest that's in YOUR log. It can't tell why they don't (done already, or never picked up).
local _, WP = ...
local P = {}
WP.Party = P

local PREFIX = "WarriorPath"
local MAX_MSG = 240
P.members = {}      -- short name -> { log = { [id] = complete }, status = { [id] = { code, extra } }, seen = time }
local partial = {}  -- name .. kind -> { n, parts }
local lastLog, lastStatus

local function short(name)
  if not name then return nil end
  if Ambiguate then return Ambiguate(name, "none") end
  return (name:match("^[^-]+"))
end
local function myName() return short(UnitName("player")) end

-- Group members other than you: { unit, name }
function P.Group()
  local out = {}
  if not (IsInGroup and IsInGroup()) then return out end
  local raid = IsInRaid and IsInRaid()
  local n = GetNumGroupMembers and GetNumGroupMembers() or 0
  local count = raid and n or (n - 1)
  for i = 1, count do
    local u = (raid and "raid" or "party") .. i
    if UnitExists(u) and not UnitIsUnit(u, "player") then out[#out + 1] = { unit = u, name = short(UnitName(u)) } end
  end
  return out
end
function P.Active() return #P.Group() > 0 end

local function channel()
  if IsInRaid and IsInRaid() then return "RAID" end
  if IsInGroup and IsInGroup() then return "PARTY" end
end

---------------------------------------------------------------------------
-- Messages: "<kind>|<set>|<part>|<parts>|<items>", items comma-separated, split to fit the 255-byte
-- limit; <set> numbers each send so parts of different sends never get mixed.
--  L = my quest log: "123" or "123+" (+ = ready to turn in)
--  S = my status for quests in other members' logs: "123=ok", "123=prereq:45.67", "123=level:12"
--  H = hello (asks the others to send their log again)
---------------------------------------------------------------------------
local setNo = 0
function P.Encode(kind, items)
  setNo = setNo % 9999 + 1
  local msgs, cur = {}, {}
  local len = 0
  for _, it in ipairs(items) do
    if len + #it + 1 > MAX_MSG and #cur > 0 then msgs[#msgs + 1] = cur; cur, len = {}, 0 end
    cur[#cur + 1] = it
    len = len + #it + 1
  end
  msgs[#msgs + 1] = cur
  local out = {}
  for i, m in ipairs(msgs) do out[i] = ("%s|%d|%d|%d|%s"):format(kind, setNo, i, #msgs, table.concat(m, ",")) end
  return out
end

local function send(kind, items)
  local ch = channel()
  if not (ch and C_ChatInfo and C_ChatInfo.SendAddonMessage) then return end
  for _, msg in ipairs(P.Encode(kind, items)) do pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, ch) end
end

local function logItems()
  local items = {}
  for _, e in ipairs((WP.QuestData and WP.QuestData.log) or {}) do
    items[#items + 1] = tostring(e.id) .. (e.complete and "+" or "")
  end
  table.sort(items)
  return items
end

-- my status for every quest another member has that isn't in my log
local function statusItems()
  local QD = WP.QuestData
  local want = {}
  for _, m in pairs(P.members) do
    for id in pairs(m.log or {}) do if not QD.InLog(id) then want[id] = true end end
  end
  local items = {}
  for id in pairs(want) do
    local code, extra = QD.Explain(id)
    local it = id .. "=" .. code
    if type(extra) == "table" then it = it .. ":" .. table.concat(extra, ".")
    elseif extra then it = it .. ":" .. tostring(extra) end
    items[#items + 1] = it
  end
  table.sort(items)
  return items
end

function P.SendLog(force)
  local items = logItems()
  local key = table.concat(items, ",")
  if force or key ~= lastLog then lastLog = key; send("L", items) end
end
function P.SendStatus(force)
  local items = statusItems()
  local key = table.concat(items, ",")
  if force or key ~= lastStatus then lastStatus = key; send("S", items) end
end

local pendingSend = false
function P.Schedule(delay)
  if pendingSend then return end
  pendingSend = true
  C_Timer.After(delay or 2, function()
    pendingSend = false
    if not P.Active() then return end
    P.SendLog(); P.SendStatus()
  end)
end

-- apply a complete message set from one member
function P.Apply(name, kind, payload)
  local m = P.members[name]
  if not m then m = { log = {}, status = {} }; P.members[name] = m end
  m.seen = GetTime()
  if kind == "L" then
    m.log = {}
    for it in payload:gmatch("[^,]+") do
      local id, plus = it:match("^(%d+)(%+?)$")
      if id then m.log[tonumber(id)] = (plus == "+") end
    end
  elseif kind == "S" then
    m.status = {}
    for it in payload:gmatch("[^,]+") do
      local id, code, extra = it:match("^(%d+)=(%a+):?(.*)$")
      if id then
        local ex
        if extra and extra ~= "" then
          if extra:find("%.") or code == "prereq" then
            ex = {}
            for n in extra:gmatch("%d+") do ex[#ex + 1] = tonumber(n) end
          else ex = tonumber(extra) or extra end
        end
        m.status[tonumber(id)] = { code, ex }
      end
    end
  end
end

-- one raw message; returns true when a full set was applied
function P.Receive(name, msg)
  local kind, set, part, parts, items = msg:match("^(%u)|(%d+)|(%d+)|(%d+)|(.*)$")
  if not kind then return false end
  if kind == "H" then return true end
  part, parts = tonumber(part), tonumber(parts)
  local key = name .. kind .. set
  local p = partial[key]
  if not p then
    -- a newer set from this member replaces any unfinished older one
    for k in pairs(partial) do if k:sub(1, #name + 1) == name .. kind then partial[k] = nil end end
    p = { n = parts, parts = {} }
    partial[key] = p
  end
  p.parts[part] = items
  for i = 1, parts do if not p.parts[i] then return false end end
  partial[key] = nil
  local all = {}
  for i = 1, parts do if p.parts[i] ~= "" then all[#all + 1] = p.parts[i] end end
  P.Apply(name, kind, table.concat(all, ","))
  return true
end

---------------------------------------------------------------------------
-- What Navigator / UI ask
---------------------------------------------------------------------------
-- For a quest in your log: every group member, whether they have it, and (WarriorPath users) why not.
-- { name, has = true/false/nil (nil = unknown), complete, code, extra, addon = true/false }
function P.WhoHas(id)
  local out = {}
  for _, g in ipairs(P.Group()) do
    local m = P.members[g.name]
    local e = { name = g.name, addon = m ~= nil }
    if m then
      if m.log[id] ~= nil then e.has, e.complete = true, m.log[id]
      else
        e.has = false
        local st = m.status[id]
        if st then e.code, e.extra = st[1], st[2] end
      end
    elseif C_QuestLog and C_QuestLog.IsUnitOnQuest then
      local ok, on = pcall(C_QuestLog.IsUnitOnQuest, g.unit, id)
      if ok and on ~= nil then e.has = on and true or false end
    end
    out[#out + 1] = e
  end
  return out
end

-- quests WarriorPath users in your group have: { [id] = { names } }
function P.PartnerQuests()
  local out = {}
  local inGroup = {}
  for _, g in ipairs(P.Group()) do inGroup[g.name] = true end
  for name, m in pairs(P.members) do
    if inGroup[name] then
      for id in pairs(m.log or {}) do
        out[id] = out[id] or {}
        table.insert(out[id], name)
      end
    end
  end
  for _, names in pairs(out) do table.sort(names) end
  return out
end

local REASON = {
  ok = "can pick it up", done = "already done", race = "not for their race", class = "not for their class",
  level = "needs level %s", offered = "not offered to them", questie = "Questie says not available to them",
  prereq = "needs %s first", exclusive = "took an alternative quest", maxlevel = "too high level for it",
}
function P.ReasonText(e)
  if e.has then return e.complete and "ready to turn in" or "has it" end
  if not e.addon then return e.has == false and "doesn't have it (no WarriorPath: can't tell why)" or "unknown" end
  local fmt = REASON[e.code or ""]
  if not fmt then return "doesn't have it" end
  if e.code == "prereq" then
    local names = {}
    for i, q in ipairs(e.extra or {}) do if i <= 2 then names[#names + 1] = WP.QuestData.QuestName(q) end end
    return fmt:format(table.concat(names, " / "))
  end
  if fmt:find("%%s") then return fmt:format(tostring(e.extra or "?")) end
  return fmt
end

-- Short tag for a step: "party 1/2: Brother needs Furlbrow's Deed first"
function P.Tag(id)
  if not P.Active() then return nil end
  local who = P.WhoHas(id)
  local have, total, missing = 1, 1 + #who, {}
  for _, e in ipairs(who) do
    if e.has then have = have + 1 else missing[#missing + 1] = e.name .. " " .. P.ReasonText(e) end
  end
  if #missing == 0 then return ("|cff40ff40party %d/%d have it|r"):format(have, total), 0 end
  return ("|cffff8040party %d/%d: %s|r"):format(have, total, table.concat(missing, "; ")), #missing
end

-- Share a quest from your log with the group (the game's own Share Quest)
function P.CanShare(id)
  return C_QuestLog and C_QuestLog.IsPushableQuest and (select(2, pcall(C_QuestLog.IsPushableQuest, id))) == true
end
function P.Share(id)
  if not P.CanShare(id) then WP.Print("that quest can't be shared - they need to get it from the quest giver.") return end
  if C_QuestLog.SetSelectedQuest then pcall(C_QuestLog.SetSelectedQuest, id) end
  if QuestLogPushQuest then QuestLogPushQuest() end
end

function P.Print()
  local g = P.Group()
  if #g == 0 then WP.Print("party mode: you're not in a group.") return end
  local names = {}
  for _, e in ipairs(g) do names[#names + 1] = e.name .. (P.members[e.name] and " (WarriorPath)" or "") end
  WP.Print("party: %s", table.concat(names, ", "))
  local any = false
  for _, e in ipairs((WP.QuestData and WP.QuestData.log) or {}) do
    local tag, missing = P.Tag(e.id)
    if tag and missing and missing > 0 then any = true; WP.Print("  %s - %s", e.title or e.id, tag) end
  end
  for id, names2 in pairs(P.PartnerQuests()) do
    if not WP.QuestData.InLog(id) then
      any = true
      local code, extra = WP.QuestData.Explain(id)
      local e = { has = false, addon = true, code = code, extra = extra }
      WP.Print("  %s (%s has it) - you: %s", WP.QuestData.QuestName(id), table.concat(names2, ", "),
        code == "ok" and "can pick it up" or P.ReasonText(e):gsub("their", "your"):gsub("them", "you"))
    end
  end
  if not any then WP.Print("  everyone has the same quests.") end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end

WP.On("CHAT_MSG_ADDON", function(_, prefix, msg, _, sender)
  if prefix ~= PREFIX or not msg then return end
  local name = short(sender)
  if not name or name == myName() then return end
  local inGroup = false
  for _, g in ipairs(P.Group()) do if g.name == name then inGroup = true break end end
  if not inGroup then return end
  local kind = msg:sub(1, 1)
  if kind == "H" then P.SendLog(true); P.SendStatus(true) return end
  if P.Receive(name, msg) then
    if kind == "L" then P.Schedule(0.5) end -- tell them which of their quests I can pick up
    WP.RequestRefresh(0.3)
  end
end)

WP.On("GROUP_ROSTER_UPDATE", function()
  local now = {}
  for _, g in ipairs(P.Group()) do now[g.name] = true end
  for name in pairs(P.members) do if not now[name] then P.members[name] = nil end end
  if next(now) then
    lastLog, lastStatus = nil, nil
    send("H", { "1" })
    P.Schedule(1)
  end
  WP.RequestRefresh(0.5)
end)
WP.On("QUEST_LOG_UPDATE", function() if P.Active() then P.Schedule(2) end end)
WP.On("QUEST_TURNED_IN", function() if P.Active() then P.Schedule(2) end end)
WP.On("PLAYER_LEVEL_UP", function() if P.Active() then P.Schedule(2) end end)
