-- WarriorPath: map pins for your next stops + Blizzard's own waypoint for the current target.
--  * World map and minimap pins use HereBeDragons-Pins (loaded by Questie). Without it, only the
--    Blizzard waypoint is used.
--  * The Blizzard waypoint is only set if you don't already have one of your own on the map.
local _, WP = ...
local Pins = {}
WP.Pins = Pins

local REF = "WarriorPath"
local MAX_PINS = 8
local HBDP
local worldIcons, miniIcons = {}, {}
local ourWaypoint      -- { map, x, y } of the waypoint WarriorPath set
local lastTargetKey

local COLORS = {
  TURNIN = { 0.25, 1, 0.25 }, DO = { 1, 0.82, 0 }, PICKUP = { 1, 1, 0.2 },
  DUNGEON = { 0.64, 0.21, 0.93 }, TRAIN = { 0.78, 0.61, 0.43 }, ZONE = { 0.41, 0.8, 0.94 },
}

local function hbd()
  if HBDP == nil then
    HBDP = (LibStub and LibStub("HereBeDragons-Pins-2.0", true)) or false
  end
  return HBDP or nil
end

local function makeIcon(size)
  local f = CreateFrame("Frame", nil, UIParent)
  f:SetSize(size, size)
  f.dot = f:CreateTexture(nil, "ARTWORK")
  f.dot:SetAllPoints()
  f.dot:SetTexture("Interface\\COMMON\\Indicator-Yellow")
  f.num = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  f.num:SetPoint("CENTER", 0, 0)
  f:EnableMouse(true)
  f:SetScript("OnEnter", function(self)
    local s = self.step
    if not s then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(("WarriorPath #%d"):format(self.index or 0), 0.78, 0.61, 0.43)
    GameTooltip:AddLine(s.title or "", 1, 0.82, 0)
    if s.sub and s.sub ~= "" then GameTooltip:AddLine(s.sub, 1, 1, 1, true) end
    GameTooltip:Show()
  end)
  f:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f:Hide()
  return f
end

local function style(icon, step, i)
  local c = COLORS[step.kind] or { 1, 1, 1 }
  icon.dot:SetVertexColor(c[1], c[2], c[3])
  icon.num:SetText(i)
  icon.step, icon.index = step, i
end

function Pins.Clear()
  local lib = hbd()
  if lib then
    lib:RemoveAllWorldMapIcons(REF)
    lib:RemoveAllMinimapIcons(REF)
  end
  for _, f in ipairs(worldIcons) do f:Hide() end
  for _, f in ipairs(miniIcons) do f:Hide() end
end

-- Blizzard waypoint for the current target (never replaces a waypoint you placed yourself)
local function sameSpot(a, b)
  return a and b and a[1] == b[1] and math.abs(a[2] - b[2]) < 0.0005 and math.abs(a[3] - b[3]) < 0.0005
end

local function currentUserWaypoint()
  if not (C_Map and C_Map.HasUserWaypoint and C_Map.HasUserWaypoint()) then return nil end
  local wp = C_Map.GetUserWaypoint()
  if not (wp and wp.position) then return nil end
  -- this client returns a plain {x, y} table here (no :GetXY method)
  local pos = wp.position
  local x, y
  if pos.GetXY then x, y = pos:GetXY() else x, y = pos.x, pos.y end
  if not (x and y) then return nil end
  return { wp.uiMapID, x, y }
end

local function setWaypoint(point, key)
  if not (C_Map and C_Map.SetUserWaypoint and UiMapPoint) then return end
  local existing = currentUserWaypoint()
  if existing and not sameSpot(existing, ourWaypoint) then return end -- yours: leave it alone
  if not point then
    if existing and sameSpot(existing, ourWaypoint) then C_Map.ClearUserWaypoint() end
    ourWaypoint, lastTargetKey = nil, nil
    return
  end
  if key == lastTargetKey and existing then return end
  if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(point.map) then return end
  local ok = pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(point.map, point.x, point.y))
  if ok then
    ourWaypoint, lastTargetKey = { point.map, point.x, point.y }, key
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true) end
  end
end

function Pins.Update()
  local N = WP.Navigator
  -- Blizzard waypoint
  if WP.Opt("waypoint") then
    local t = N.target
    setWaypoint(t and t.point or nil, t and t.step and t.step.key or nil)
  elseif ourWaypoint then
    setWaypoint(nil)
  end

  Pins.Clear()
  if not WP.Opt("pins") then return end
  local lib = hbd()
  if not lib then return end
  local showParent = _G.HBD_PINS_WORLDMAP_SHOW_PARENT or 1
  local n = 0
  for _, s in ipairs(N.display or {}) do
    if n >= MAX_PINS then break end
    local p = s.point
    if p and p.map and (s.score or s.pinned or s.sweepIndex or s == (N.target and N.target.step)) then
      n = n + 1
      worldIcons[n] = worldIcons[n] or makeIcon(16)
      miniIcons[n] = miniIcons[n] or makeIcon(12)
      style(worldIcons[n], s, n)
      style(miniIcons[n], s, n)
      pcall(lib.AddWorldMapIconMap, lib, REF, worldIcons[n], p.map, p.x, p.y, showParent)
      pcall(lib.AddMinimapIconMap, lib, REF, miniIcons[n], p.map, p.x, p.y, true, n == 1)
    end
  end
end
