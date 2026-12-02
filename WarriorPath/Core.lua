-- WarriorPath: core (namespace, saved variables, events, position math, slash commands)
local ADDON, WP = ...
_G.WarriorPath = WP

WP.version = "2.2.0"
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
  C_Timer.NewTicker(2.5, function() WP.RequestRefresh(0) end) -- distances change as you move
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
  elseif cmd == "unskip" then wipe(WP.sessionSkip); WP.Print("cleared skipped targets."); WP.RequestRefresh(0)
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
  elseif cmd == "debug" then WarriorPathDB.debug = not WarriorPathDB.debug; WP.Print("debug %s", WarriorPathDB.debug and "on" or "off")
  else for _, l in ipairs(HELP) do WP.Print(l) end end
end
