-- WarriorPath: arrow + resizable, scrollable panel with tabs (Next / Plan / Skipped / Done)
local _, WP = ...
local UI = {}
WP.UI = UI

local ROW_H = 16
local TOP_PAD = 56          -- tabs + header (2 lines) inside the panel
local frame, arrow, title, sub, dist
local panel, header, grip, scrollBar
local tabs, rows = {}, {}
local items = {}            -- current tab's rows: { text, right, onClick(button), tooltip(fn), hl, color }
local offset = 0
local activeTab = "next"

local function fmtDist(d)
  if not d then return "" end
  if d >= 1000 then return ("%.1fk yd"):format(d / 1000) end
  return ("%d yd"):format(d)
end
local function fmtMin(sec)
  if not sec then return "" end
  local m = sec / 60
  if m >= 90 then return ("%.1f h"):format(m / 60) end
  return ("%d min"):format(math.max(1, math.floor(m + 0.5)))
end

local function savePos()
  local p, _, rp, x, y = frame:GetPoint()
  WP.SetOpt("point", { p, "UIParent", rp, x, y })
end

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
local function makeTab(key, label, x, w)
  local b = CreateFrame("Button", nil, panel)
  b:SetSize(w or 70, 18)
  b:SetPoint("TOPLEFT", x, -4)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("CENTER")
  b.text:SetText(label)
  b:SetScript("OnClick", function() UI.ShowTab(key) end)
  tabs[key] = b
end

UI._buttons = rows -- for tests
local function getRow(i)
  if rows[i] then return rows[i] end
  local b = CreateFrame("Button", nil, panel)
  b:SetHeight(ROW_H)
  b:SetPoint("TOPLEFT", 4, -TOP_PAD - (i - 1) * ROW_H)
  b:SetPoint("RIGHT", -12, 0)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b.hl = b:CreateTexture(nil, "BACKGROUND")
  b.hl:SetAllPoints()
  b.hl:SetColorTexture(0.78, 0.61, 0.43, 0.25)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("LEFT", 2, 0)
  b.text:SetPoint("RIGHT", -70, 0)
  b.text:SetJustifyH("LEFT")
  b.text:SetWordWrap(false)
  b.right = b:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  b.right:SetPoint("RIGHT", -2, 0)
  -- Plain clicks don't change anything (hover reads a step). Ctrl+click = the row's action, Alt+click = skip/keep.
  -- Rows marked free (e.g. "calculate the plan") work with a plain click.
  -- Quest rows: a plain left-click only opens Questie's Quest Details window (read-only, changes nothing).
  b:SetScript("OnClick", function(self, button)
    local it = self.item
    if not it then return end
    if it.free and it.onClick then it.onClick(button) return end
    local ctrl = IsControlKeyDown and IsControlKeyDown()
    local alt = IsAltKeyDown and IsAltKeyDown()
    if ctrl and it.onClick then it.onClick(button)
    elseif alt and it.onAlt then it.onAlt(button)
    elseif not ctrl and not alt and button == "LeftButton" and it.onPlain then it.onPlain(button) end
  end)
  b:SetScript("OnEnter", function(self)
    if not (self.item and self.item.tooltip) then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    self.item.tooltip(GameTooltip)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rows[i] = b
  return b
end

---------------------------------------------------------------------------
-- Zone dropdown (the "Zone" button by the tabs): Auto, the zones that fit your level (with the XP
-- waiting there), then every other zone. Picking one locks the guide there, like /wpath zone <name>.
---------------------------------------------------------------------------
function UI.SetZone(z)
  local was = WP.LockedZone()
  WP.SetZoneLock(z)
  if z then WP.Print("locked on %s: the guide stays there until you pick Auto (or /wpath zone).", z.name)
  elseif was then WP.Print("zone lock on %s removed - back to the best zone for your level.", was.name) end
  WP.RequestRefresh(0)
end

-- { text, zone (nil = Auto), checked, header = true for section titles }
function UI.ZoneMenuItems()
  local lvl = UnitLevel("player")
  local lock = WP.LockedZone()
  local xpByZone = {}
  for _, r in ipairs((WP.Navigator and WP.Navigator.zoneRanking) or {}) do xpByZone[r.zone] = r.xp end
  local out = { { text = "Auto - the best zone for your level", checked = lock == nil } }
  local pool, other = {}, {}
  for _, z in ipairs(WP.Zones) do
    if z.map then
      if lvl >= z.min and lvl <= z.max then pool[#pool + 1] = z else other[#other + 1] = z end
    end
  end
  table.sort(pool, function(a, b)
    local xa, xb = xpByZone[a] or 0, xpByZone[b] or 0
    if xa ~= xb then return xa > xb end
    return a.name < b.name
  end)
  table.sort(other, function(a, b) if a.min ~= b.min then return a.min < b.min end return a.name < b.name end)
  local V = WP.Value
  if #pool > 0 then
    out[#out + 1] = { header = true, text = ("Fits your level (%d)"):format(lvl) }
    for _, z in ipairs(pool) do
      local xp = xpByZone[z]
      out[#out + 1] = { zone = z, checked = lock == z,
        text = ("%s  |cff888888%d-%d%s|r"):format(z.name, z.min, z.max,
          (xp and xp > 0 and V) and ("  " .. V.Short(xp) .. " XP waiting") or "") }
    end
  end
  if #other > 0 then
    out[#out + 1] = { header = true, text = "Other zones" }
    for _, z in ipairs(other) do
      out[#out + 1] = { zone = z, checked = lock == z, text = ("|cffaaaaaa%s  %d-%d|r"):format(z.name, z.min, z.max) }
    end
  end
  return out
end

local zoneBtn, zoneMenu
local MENU_ROWS = 20
local function showZoneMenu()
  if not zoneMenu then
    zoneMenu = CreateFrame("Frame", "WarriorPathZoneMenu", zoneBtn, "BackdropTemplate")
    zoneMenu:SetFrameStrata("DIALOG")
    zoneMenu:SetPoint("TOPRIGHT", zoneBtn, "BOTTOMRIGHT", 0, -2)
    zoneMenu:SetWidth(250)
    zoneMenu:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    zoneMenu:SetBackdropColor(0, 0, 0, 0.92)
    zoneMenu:SetBackdropBorderColor(0.78, 0.61, 0.43, 0.8)
    zoneMenu:EnableMouse(true)
    zoneMenu:EnableMouseWheel(true)
    zoneMenu.rows, zoneMenu.offset = {}, 0
    zoneMenu:SetScript("OnMouseWheel", function(self, delta)
      local maxOff = math.max(0, #self.items - MENU_ROWS)
      self.offset = math.max(0, math.min(maxOff, self.offset - delta * 3))
      self:Draw()
    end)
    function zoneMenu:Draw()
      local shown = math.min(MENU_ROWS, #self.items)
      self:SetHeight(shown * ROW_H + 6)
      for i = 1, MENU_ROWS do
        local b = self.rows[i]
        if not b then
          b = CreateFrame("Button", nil, self)
          b:SetHeight(ROW_H)
          b:SetPoint("TOPLEFT", 3, -3 - (i - 1) * ROW_H)
          b:SetPoint("RIGHT", -3, 0)
          b.hl = b:CreateTexture(nil, "BACKGROUND")
          b.hl:SetAllPoints()
          b.hl:SetColorTexture(0.78, 0.61, 0.43, 0.25)
          b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
          b.text:SetPoint("LEFT", 4, 0)
          b.text:SetPoint("RIGHT", -4, 0)
          b.text:SetJustifyH("LEFT")
          b.text:SetWordWrap(false)
          b:SetScript("OnEnter", function(btn) if btn.item and not btn.item.header then btn.hl:Show() end end)
          b:SetScript("OnLeave", function(btn) btn.hl:Hide() end)
          b:SetScript("OnClick", function(btn)
            local it = btn.item
            if not it or it.header then return end
            zoneMenu:Hide()
            UI.SetZone(it.zone)
          end)
          self.rows[i] = b
        end
        local it = self.items[i + self.offset]
        b.item = it
        b.hl:Hide()
        if it and i <= shown then
          if it.header then b.text:SetText("|cffc79c6e" .. it.text .. "|r")
          else b.text:SetText((it.checked and "|cff40ff40> |r" or "   ") .. it.text) end
          b:Show()
        else
          b:Hide()
        end
      end
    end
    tinsert(UISpecialFrames, "WarriorPathZoneMenu") -- Escape closes it
  end
  zoneMenu.items = UI.ZoneMenuItems()
  zoneMenu.offset = 0
  zoneMenu:Draw()
  zoneMenu:Show()
end

function UI.Init()
  if frame then return end
  frame = CreateFrame("Frame", "WarriorPathFrame", UIParent)
  frame:SetSize(240, 100)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetClampedToScreen(true)
  frame:SetHitRectInsets(-60, -60, 0, 0)
  frame:SetScript("OnDragStart", function(self) if not WP.Opt("locked") then self:StartMoving() end end)
  frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); savePos() end)

  arrow = frame:CreateTexture(nil, "ARTWORK")
  arrow:SetTexture(WP.MEDIA .. "arrow.tga")
  arrow:SetSize(48, 48)
  arrow:SetPoint("TOP", frame, "TOP", 0, 0)

  dist = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  dist:SetPoint("TOP", arrow, "BOTTOM", 0, -1)

  title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOP", dist, "BOTTOM", 0, -2)
  title:SetWordWrap(true)
  title:SetMaxLines(2)

  sub = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sub:SetPoint("TOP", title, "BOTTOM", 0, -1)
  sub:SetWordWrap(true)
  sub:SetMaxLines(4)

  -- panel
  panel = CreateFrame("Frame", "WarriorPathPanel", frame, "BackdropTemplate")
  panel:SetPoint("TOP", sub, "BOTTOM", 0, -6)
  panel:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  panel:SetBackdropColor(0, 0, 0, 0.6)
  panel:SetBackdropBorderColor(0.78, 0.61, 0.43, 0.6)
  panel:EnableMouse(true)
  panel:EnableMouseWheel(true)
  panel:RegisterForDrag("LeftButton")
  panel:SetScript("OnDragStart", function() if not WP.Opt("locked") then frame:StartMoving() end end)
  panel:SetScript("OnDragStop", function() frame:StopMovingOrSizing(); savePos() end)
  panel:SetScript("OnMouseWheel", function(_, delta) UI.Scroll(-delta * 3) end)

  makeTab("next", "Next", 4, 40)
  makeTab("plan", "Plan", 46, 40)
  makeTab("drop", "Drop", 88, 56)
  makeTab("skipped", "Skipped", 146, 56)
  makeTab("done", "Done", 204, 40)
  makeTab("stats", "Stats", 246, 44)

  zoneBtn = CreateFrame("Button", nil, panel)
  zoneBtn:SetSize(62, 18)
  zoneBtn:SetPoint("TOPLEFT", 292, -4)
  zoneBtn.bg = zoneBtn:CreateTexture(nil, "BACKGROUND")
  zoneBtn.bg:SetAllPoints()
  zoneBtn.bg:SetColorTexture(0.41, 0.8, 0.94, 0.25)
  zoneBtn.text = zoneBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  zoneBtn.text:SetPoint("CENTER")
  zoneBtn.text:SetText("Zone v")
  zoneBtn:SetScript("OnClick", function()
    if zoneMenu and zoneMenu:IsShown() then zoneMenu:Hide() else showZoneMenu() end
  end)
  zoneBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local z = WP.LockedZone()
    GameTooltip:AddLine("Choose a zone", 0.41, 0.8, 0.94)
    GameTooltip:AddLine(z and ("Locked on " .. z.name .. ". Pick Auto to unlock.") or "Auto: the best zone for your level.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  zoneBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local gear = CreateFrame("Button", nil, panel)
  gear:SetSize(18, 18)
  gear:SetPoint("TOPLEFT", 358, -4)
  gear:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
  gear:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  gear:SetScript("OnClick", function() UI.ToggleOptions() end)
  gear:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Options", 1, 0.82, 0)
    GameTooltip:AddLine("Every WarriorPath setting in one window.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  gear:SetScript("OnLeave", function() GameTooltip:Hide() end)

  header = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  header:SetPoint("TOPLEFT", 6, -25)
  header:SetPoint("RIGHT", -6, 0)
  header:SetJustifyH("LEFT")
  header:SetWordWrap(true)
  header:SetMaxLines(2)

  scrollBar = panel:CreateTexture(nil, "OVERLAY")
  scrollBar:SetColorTexture(0.78, 0.61, 0.43, 0.7)
  scrollBar:SetWidth(4)

  -- resize grip (bottom-right). Width grows symmetrically since the panel is centered under the arrow.
  grip = CreateFrame("Button", nil, panel)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -1, 1)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function(self)
    local scale = panel:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    self.start = { cx / scale, cy / scale, panel:GetWidth(), panel:GetHeight() }
    self:SetScript("OnUpdate", function(g)
      local x, y = GetCursorPosition()
      x, y = x / scale, y / scale
      local s = g.start
      local w = math.max(380, math.min(900, s[3] + 2 * (x - s[1])))
      local h = math.max(120, math.min(1000, s[4] + (s[2] - y)))
      panel:SetSize(w, h)
      UI.Layout()
    end)
  end)
  grip:SetScript("OnMouseUp", function(self)
    self:SetScript("OnUpdate", nil)
    WP.SetOpt("panelW", math.floor(panel:GetWidth()))
    WP.SetOpt("panelH", math.floor(panel:GetHeight()))
  end)

  local elapsed = 0
  frame:SetScript("OnUpdate", function(_, e)
    elapsed = elapsed + e
    if elapsed < 0.04 then return end
    elapsed = 0
    UI.UpdateArrow()
  end)

  UI.ApplyVisibility()
end

function UI.ApplyVisibility()
  if not (frame and panel) then return end
  frame:SetScale(WP.Opt("scale"))
  frame:ClearAllPoints()
  local p = WP.Opt("point") or { "TOP", "UIParent", "TOP", 0, -120 }
  frame:SetPoint(p[1], UIParent, p[3], p[4], p[5])
  frame:SetShown(WP.Opt("shown"))
  panel:SetSize(math.max(380, WP.Opt("panelW") or 380), WP.Opt("panelH") or 220)
  panel:SetShown(WP.Opt("showList"))
  UI.Layout()
end

---------------------------------------------------------------------------
-- Arrow
---------------------------------------------------------------------------
function UI.UpdateArrow()
  local N = WP.Navigator
  local t = N.target
  if not t or not t.point then arrow:Hide(); dist:SetText("") return end
  local _, _, _, pc, px, py = WP.PlayerPos()
  local tc, tx, ty = WP.WorldPos(t.point.map, t.point.x, t.point.y)
  if not (pc and tc and pc == tc) then
    arrow:Hide()
    if N.noPos then dist:SetText("|cff888888no map position here (instance) - arrow resumes outside|r")
    else dist:SetText("|cff69ccf0other continent - follow the directions below|r") end
    return
  end
  local dx, dy = tx - px, ty - py             -- world: x = north, y = west
  local d = math.sqrt(dx * dx + dy * dy)
  local facing = GetPlayerFacing and GetPlayerFacing()
  if not WP.Usable(facing) then
    arrow:Hide()
    dist:SetText(fmtDist(d) .. " |cff888888(arrow paused)|r")
    return
  end
  if d < 10 then
    arrow:SetRotation(0); arrow:SetVertexColor(0.3, 1, 0.3); arrow:Show()
    dist:SetText("|cff40ff40here|r")
    return
  end
  local rel = math.atan2(dy, dx) - facing
  arrow:SetRotation(rel)
  local off = math.abs(((rel + math.pi) % (2 * math.pi)) - math.pi) / math.pi
  if off < 0.5 then arrow:SetVertexColor(off * 2, 1, 0.2) else arrow:SetVertexColor(1, 2 - off * 2, 0.2) end
  arrow:Show()
  local label = t.point.label and ("  " .. t.point.label) or ""
  dist:SetText(fmtDist(d) .. label)
end

---------------------------------------------------------------------------
-- Tabs -> items
---------------------------------------------------------------------------
local function stepTooltip(s)
  return function(tt)
    local V = WP.Value
    tt:AddLine(s.title, 1, 0.82, 0)
    if s.sub and s.sub ~= "" then tt:AddLine(s.sub, 1, 1, 1, true) end
    if s.stopSummary then tt:AddLine(("Hub stop %d of %d - %s"):format(s.sweepStop, s.sweepStops, s.stopSummary), 0.41, 0.8, 0.94) end
    tt:AddLine(("XP: %s"):format(s.xp and V.Short(s.xp) or "unknown"), 0.6, 1, 0.6)
    if s.score then
      tt:AddLine(("Cost: %s (%s) = %s"):format(V.CostText(s.cost, s.unit),
        s.unit == "sec" and "your pace" or "map distance", V.EffText(s.xp / s.cost)), 0.6, 1, 0.6)
    else
      tt:AddLine("Not ranked: " .. (s.xp and "cost can't be measured from here" or "XP unknown"), 0.8, 0.8, 0.8)
    end
    local ut = V.UnitsText(s.units)
    if ut ~= "" then tt:AddLine("Left to do: " .. ut, 0.8, 0.8, 0.8) end
    if s.partial then tt:AddLine(s.partial, 1, 0.8, 0.4, true) end
    if s.v and (s.v.chainSteps or 1) > 1 then
      tt:AddLine(("Chain: %d quests, %s XP total%s"):format(s.v.chainSteps, V.Short(s.v.chainXP),
        s.v.leadsTo and (", leads to " .. s.v.leadsTo) or ""), 0.8, 0.8, 1)
    elseif s.v and s.v.leadsTo then
      tt:AddLine("Leads to a " .. s.v.leadsTo .. " quest", 0.8, 0.8, 1)
    end
    if s.v and s.v.leadsToLater then tt:AddLine("Chain continues into " .. s.v.leadsToLater .. " (later level)", 0.7, 0.7, 0.7) end
    if s.route then for _, l in ipairs(s.route) do tt:AddLine("- " .. l, 0.7, 0.85, 1, true) end end
    if s.zoneQuests then
      tt:AddLine(" ")
      tt:AddLine("XP waiting there:", 1, 0.82, 0)
      table.sort(s.zoneQuests, function(a, b) return a.xp > b.xp end)
      for i, q in ipairs(s.zoneQuests) do
        if i > 15 then tt:AddLine(("...and %d more"):format(#s.zoneQuests - 15), 0.7, 0.7, 0.7) break end
        tt:AddDoubleLine(q.title .. " |cff888888(" .. q.tag .. ")|r", V.Short(q.xp), 0.9, 0.9, 0.9, 0.9, 0.9, 0.9)
      end
    end
    if s.point then
      tt:AddLine(("%s %.1f, %.1f%s"):format(WP.MapName(s.point.map), s.point.x * 100, s.point.y * 100,
        s.point.learned and "  (learned spot)" or ""), 0.7, 0.7, 0.7)
    end
    local d = s.dungeon
    if d then
      if d.prep then tt:AddLine(" "); tt:AddLine("Prep: " .. d.prep, 0.8, 0.8, 1, true) end
      local cn = WP.ClassDungeonNote(d.name)
      if cn then tt:AddLine(cn, 0.78, 0.61, 0.43, true) end
      if d.route then tt:AddLine(d.route, 0.7, 0.7, 0.7, true) end
      if s.ranking then
        for _, e in ipairs(s.ranking.inLog) do tt:AddLine("  in log: " .. e.title, 0.6, 1, 0.6) end
        for _, r in ipairs(s.ranking.available) do tt:AddLine("  pick up: " .. WP.QuestData.QuestName(r.id), 1, 1, 0.4) end
      end
    end
    if s.zone and s.zone.note then tt:AddLine(s.zone.note, 0.8, 0.8, 1, true) end
    if s.noLocation then tt:AddLine("No known location yet - it will be learned as you progress.", 1, 0.5, 0.5, true) end
    tt:AddLine(" ")
    if s.questID then tt:AddLine("Click: open in Questie (Quest Details, incl. \"Doable\")", 0.6, 0.6, 0.6) end
    tt:AddLine("Ctrl+click: lock the arrow on this step (Ctrl+click again to release)", 0.6, 0.6, 0.6)
    tt:AddLine("Alt+click: skip it (restore from the Skipped tab)", 0.6, 0.6, 0.6)
  end
end

-- Title in the game's own quest difficulty colour (gray/green/yellow/orange/red, as in your quest log)
local function diffTitle(s)
  local t = s.title or ""
  if not (s.questID and GetQuestDifficultyColor) then return t end
  local lv = WP.QuestData.QuestLevel(s.questID)
  if not lv then return t end
  local ok, c = pcall(GetQuestDifficultyColor, lv)
  if not (ok and type(c) == "table" and c.r) then return t end
  return ("|cff%02x%02x%02x%s|r"):format(math.floor(c.r * 255), math.floor(c.g * 255), math.floor(c.b * 255), t)
end

local function buildNext()
  local N, V = WP.Navigator, WP.Value
  local list = {}
  local tkey = N.target and N.target.step and N.target.step.key
  if N.sweep then
    list[#list + 1] = { text = ("|cff69ccf0Hub sweep: %d quest(s) at %d stop(s) - done in order before you leave|r"):format(N.sweep.count, #N.sweep.stops) }
  end
  -- party: quests in your log someone in the group doesn't have (Ctrl+click shares it when the game allows)
  local alerts = N.partyAlerts or {}
  for i, a in ipairs(alerts) do
    if i > 3 then
      list[#list + 1] = { text = ("|cffff8040PARTY|r  %d more - /wpath party lists them all"):format(#alerts - 3) }
      break
    end
    local names = {}
    for _, w in ipairs(a.missing) do names[#names + 1] = w.name end
    list[#list + 1] = {
      text = ("|cffff8040PARTY|r %s %s %s%s"):format(table.concat(names, ", "), #names == 1 and "doesn't have" or "don't have",
        a.title or ("quest " .. a.questID), a.share and "  |cff888888(Ctrl+click: share)|r" or ""),
      onClick = a.share and function() WP.Party.Share(a.questID) end or nil,
      tooltip = function(tt)
        tt:AddLine(a.title or ("Quest " .. a.questID), 1, 0.82, 0)
        for _, w in ipairs(a.missing) do tt:AddLine(w.name .. ": " .. WP.Party.ReasonText(w), 1, 1, 1, true) end
        tt:AddLine(" ")
        tt:AddLine(a.share and "Ctrl+click: share it with your group" or "This quest can't be shared - they need the quest giver.", 0.6, 0.6, 0.6, true)
      end,
    }
  end
  for _, s in ipairs(N.display or {}) do
    local right = (s.xp and (V.Short(s.xp) .. " xp") or "? xp") .. "  " ..
      (s.noLocation and "no location" or (s.score and V.CostText(s.cost, s.unit) or (s.pinned and "" or "unranked")))
    list[#list + 1] = {
      text = (s.pinned and "|cffc79c6e>|r " or "") .. (s.sweepIndex and ("|cff69ccf0hub %d/%d|r "):format(s.sweepStop, s.sweepStops) or "")
        .. N.KIND[s.kind].tag .. " " .. diffTitle(s) .. (s.tooHigh and " |cffff4040(too high)|r" or "")
        .. (s.groupHold and " |cffff8040(needs a group)|r" or "")
        .. (s.dropped and " |cffff8040(drop?)|r" or (s.low and " |cff888888(low)|r" or "")),
      right = right, hl = (s.key == tkey) or (N.locked == s.key),
      onClick = function() N.Lock(s.key) end, onAlt = function() N.Skip(s) end,
      onPlain = s.questID and function()
        local ok, why = WP.QuestData.OpenInQuestie(s.questID)
        if not ok then WP.Print("Can't open this quest in Questie: " .. why) end
      end or nil,
      tooltip = stepTooltip(s),
    }
  end
  if #list == 0 then list[1] = { text = "|cff888888Nothing to do nearby yet - see the Plan tab.|r" } end
  return list
end

local function buildPlan()
  local P, V = WP.Plan, WP.Value
  local list = {}
  if P.state == "idle" or P.state == "stale" then
    list[#list + 1] = { text = (P.state == "stale" and "|cffffd100Plan is out of date.|r " or "") .. "|cff69ccf0Click to calculate your route to 60|r",
      onClick = function() P.Build() end, free = true }
    return list
  end
  if P.state == "running" then
    local secs = P.startedAt and math.floor(GetTime() - P.startedAt) or 0
    list[#list + 1] = { text = ("|cff888888Calculating your route... %s (%ds)|r"):format(P.progress or "starting", secs) }
    list[#list + 1] = { text = "|cff888888This reads every quest up to level 60, so it can take a little while. You can keep playing.|r" }
    return list
  end
  list[#list + 1] = { text = "|cff69ccf0Recalculate|r  |cff888888(projection: your log + QuestieDB XP + Forever XP table; times only once your pace is learned"
      .. (P.took and (("; took %ds"):format(math.floor(P.took + 0.5))) or "") .. ")|r",
    onClick = function() P.Build() end, free = true }
  -- time left: from your own pace (step by step), and from your measured XP/hour as a cross-check
  if P.timed and P.totalSec then
    local u = P.untimed or {}
    local reach = (P.endLevel and P.endLevel < 60) and ("level %.1f"):format(P.endLevel) or "60"
    list[#list + 1] = { text = ("|cffffd100Time to %s at your pace: %s|r"):format(reach, WP.Stats.Duration(P.totalSec)),
      right = "step by step",
      tooltip = function(tt)
        tt:AddLine("How this is added up", 1, 0.82, 0)
        tt:AddLine("Each quest: riding giver -> objectives -> turn-in at your travel speed, plus its kills / loot / objects at your measured time per kill / item / object. Plus getting between quests the way the directions go (riding, or riding + a flight from your flight-time table) and your own dungeon run times.", 0.9, 0.9, 0.9, true)
        tt:AddLine("Not in the total (can't be timed from your play yet):", 1, 0.6, 0.6)
        tt:AddLine(("- %d quests with no timeable path (turn-in across water, or no map location)"):format(u.quests or 0), 0.9, 0.9, 0.9, true)
        tt:AddLine(("- %d trips that need a boat, or a flight not in your flight-time table (Kalimdor only so far)"):format(u.travel or 0), 0.9, 0.9, 0.9, true)
        tt:AddLine(("- %d dungeon runs you haven't done yet"):format(u.dungeons or 0), 0.9, 0.9, 0.9, true)
        if (u.partial or 0) > 0 then tt:AddLine(("- part of %d quests: an objective type whose pace isn't learned yet"):format(u.partial), 0.9, 0.9, 0.9, true) end
      end }
    local parts = {}
    if (u.quests or 0) > 0 then parts[#parts + 1] = u.quests .. " quests" end
    if (u.travel or 0) > 0 then parts[#parts + 1] = u.travel .. " flights/boat trips" end
    if (u.dungeons or 0) > 0 then parts[#parts + 1] = u.dungeons .. " dungeon runs" end
    if (u.partial or 0) > 0 then parts[#parts + 1] = "part of " .. u.partial .. " quests" end
    if #parts > 0 then
      list[#list + 1] = { text = "   |cff888888Not counted yet: " .. table.concat(parts, ", ") .. " (hover the line above)|r" }
    end
  else
    list[#list + 1] = { text = "|cffffd100Time to 60|r  |cff888888shows once your pace is learned (" .. WP.Pace.Progress() .. ")|r" }
  end
  local st = WP.Stats.Get()
  if st.eta60 then
    list[#list + 1] = { text = ("   |cff888888At your XP/hour (%s): %s to 60|r"):format(WP.Stats.BasisText(st), WP.Stats.Duration(st.eta60)) }
  end
  for _, seg in ipairs(P.segments) do
    local lvls = (seg.from and seg.to) and ("|cffc79c6eLvl %.1f-%.1f|r  "):format(seg.from, seg.to) or ""
    local color = seg.dungeon and "|cffa335ee" or "|cffffd100"
    list[#list + 1] = {
      text = lvls .. color .. seg.header .. "|r" .. (seg.travel and " |cff69ccf0(travel)|r" or ""),
      right = (seg.xp and seg.xp > 0 and (V.Short(seg.xp) .. " xp") or "")
        .. (seg.sec and ("  " .. WP.Stats.Duration(seg.sec)) or "")
        .. (seg.cum and seg.sec and ("  |cff888888(" .. WP.Stats.Duration(seg.cum) .. ")|r") or ""),
      tooltip = function(tt)
        tt:AddLine(seg.header, 1, 0.82, 0)
        if seg.note then tt:AddLine(seg.note, 0.8, 0.8, 0.8, true) end
        if seg.zoneSeg and seg.zoneSeg.note then tt:AddLine(seg.zoneSeg.note, 0.8, 0.8, 1, true) end
        for _, q in ipairs(seg.quests or {}) do tt:AddLine("  " .. q, 1, 1, 1) end
      end,
    }
    for _, q in ipairs(seg.quests or {}) do list[#list + 1] = { text = "     |cffcccccc" .. q .. "|r" } end
  end
  return list
end

local function buildSkipped()
  local N, V, QD = WP.Navigator, WP.Value, WP.QuestData
  local list = {}
  local any = false
  list[#list + 1] = { text = "|cffffd100You skipped|r  |cff888888(Ctrl+click to restore)|r" }
  for key, titleText in pairs(WP.sessionSkip) do
    any = true
    local untilLvl = N.SkipSavedUntil(key)
    list[#list + 1] = { text = "   " .. (type(titleText) == "string" and titleText or key)
        .. (untilLvl == "restore" and "  |cff888888until you restore it|r"
          or untilLvl and ("  |cff888888until level " .. untilLvl .. "|r") or ""), right = "restore",
      onClick = function() N.Unskip(key) end }
  end
  if not any then list[#list + 1] = { text = "   |cff888888none|r" } end
  local forced = WarriorPathCharDB.forceInclude or {}
  local fAny = false
  for id in pairs(forced) do
    if not fAny then list[#list + 1] = { text = "|cffffd100Added back by you|r  |cff888888(Ctrl+click to drop again)|r" }; fAny = true end
    list[#list + 1] = { text = "   " .. QD.QuestName(id), right = "remove", onClick = function() N.ForceInclude(id, false) end }
  end
  list[#list + 1] = { text = ("|cffffd100Low for the effort|r  |cff888888(typical now: %s; Ctrl+click to add back)|r"):format(V.EffText(N.ref)) }
  for _, f in ipairs(N.filtered or {}) do
    list[#list + 1] = {
      text = "   " .. f.title, right = f.v and (V.Short(f.v.xp) .. " xp") or "",
      onClick = function() N.ForceInclude(f.id, true) end,
      tooltip = function(tt)
        tt:AddLine(f.title, 1, 0.82, 0)
        tt:AddLine("Skipped: " .. (f.why or ""), 1, 0.6, 0.6, true)
        if f.v then
          tt:AddLine(("%s XP, cost %s = %s"):format(V.Short(f.v.xp), V.CostText(f.v.cost, f.v.unit), V.EffText(f.v.eff)), 0.8, 0.8, 0.8)
          if (f.v.chainSteps or 1) > 1 then tt:AddLine(("Chain: %d quests = %s overall"):format(f.v.chainSteps, V.EffText(f.v.chainEff)), 0.8, 0.8, 0.8) end
        end
        tt:AddLine("Ctrl+click to add it back.", 0.6, 0.6, 0.6)
      end,
    }
  end
  return list
end

local function buildDrop()
  local N, V = WP.Navigator, WP.Value
  local list = {}
  local drops = N.drops or {}
  list[#list + 1] = { text = ("|cffffd100%d quest(s) worth dropping|r  |cff888888(Ctrl+click: abandon - the game asks you to confirm; Alt+click: keep it)|r"):format(#drops) }
  if N.mode ~= "time" then
    list[#list + 1] = { text = "   |cff888888\"Low for the effort\" suggestions start once your pace is learned (" .. WP.Pace.Progress() .. ").|r" }
  end
  for _, d in ipairs(drops) do
    list[#list + 1] = {
      text = "   " .. (d.title or "") .. "  |cff888888- " .. d.reasons[1] .. "|r",
      right = (d.xp and V.Short(d.xp) or "?") .. " xp",
      onClick = function() N.AskAbandon(d.id) end, onAlt = function() N.KeepQuest(d.id, true) end,
      tooltip = function(tt)
        tt:AddLine(d.title, 1, 0.82, 0)
        for _, r in ipairs(d.reasons) do tt:AddLine("- " .. r, 1, 0.7, 0.7, true) end
        tt:AddLine(("XP if you finish it: %s"):format(d.xp and V.Short(d.xp) or "unknown"), 0.8, 0.8, 0.8)
        tt:AddLine(" ")
        tt:AddLine("Ctrl+click: abandon (game confirmation)", 0.6, 0.6, 0.6)
        tt:AddLine("Alt+click: keep it - stop suggesting this one", 0.6, 0.6, 0.6)
      end,
    }
  end
  local kept = WarriorPathCharDB.keepQuest or {}
  local any = false
  for id in pairs(kept) do
    if WP.QuestData.InLog(id) then
      if not any then list[#list + 1] = { text = "|cffffd100You chose to keep|r  |cff888888(Ctrl+click to allow suggestions again)|r" }; any = true end
      list[#list + 1] = { text = "   " .. WP.QuestData.QuestName(id), right = "undo", onClick = function() N.KeepQuest(id, false) end }
    end
  end
  return list
end

local function buildStats()
  local V, S = WP.Value, WP.Stats
  local st = S.Get()
  local list = {}
  local function row(label, value) list[#list + 1] = { text = "   " .. label, right = value } end
  -- To 60 first: the numbers you came for, with where the XP/hour comes from
  local function rateTip(tt)
    tt:AddLine("Where your XP/hour comes from", 1, 0.82, 0)
    tt:AddLine(("Your play within %d levels of your level, newest first, up to the last %s of it."):format(S.RATE_LEVELS,
      S.Duration(S.RATE_SECS)), 0.9, 0.9, 0.9, true)
    tt:AddLine(("Only active time counts: the clock stops after %d minutes with no movement, fighting, casting, XP, looting "
      .. "or NPC window (or when the game marks you AFK), back-dated to your last action."):format(S.IDLE_SECS / 60), 0.9, 0.9, 0.9, true)
    tt:AddLine(("Until there's %s of that with some XP, the game's /played time at this level is used instead. "
      .. "It counts idle time too, so that rate runs low."):format(S.Duration(S.MIN_SECS)), 0.9, 0.9, 0.9, true)
  end
  list[#list + 1] = { text = "|cffffd100To level 60|r", right = st.idle and "|cff888888clock paused (idle)|r" or nil, tooltip = rateTip }
  row("XP to level " .. math.min(st.lvl + 1, 60), st.toNext and V.Short(st.toNext) or "?")
  row("XP to 60", st.to60 and V.Short(st.to60) or "?")
  row("Your XP per hour", st.rate and V.Short(st.rate) or "-")
  list[#list + 1] = { text = "      |cff888888" .. S.BasisText(st) .. "|r", tooltip = rateTip }
  row("Next level in", st.etaNext and S.Duration(st.etaNext) or "-")
  row("Level 60 in", st.eta60 and S.Duration(st.eta60) or "-")
  row("Rested XP", V.Short(st.rested))
  local P = WP.Plan
  if P and P.timed and P.totalSec then
    row("Plan tab, quest by quest", S.Duration(P.totalSec) .. ((P.endLevel and P.endLevel < 60) and (" to %.1f"):format(P.endLevel) or ""))
  end

  list[#list + 1] = { text = "|cffffd100This session|r  |cff888888(resets when you log in, or Ctrl+click here)|r", onClick = function() S.Reset(); WP.UI.Update() end }
  row("Time played", S.Duration(st.secs) .. "  (" .. S.Duration(st.active) .. " active)")
  row("XP gained", V.Short(st.xp))
  row("   from quests (" .. st.quests .. " turned in)", V.Short(st.questXP))
  row("   from kills / exploring", V.Short(st.killXP))
  row("XP per hour", st.xph and V.Short(st.xph) or ("after " .. S.Duration(S.MIN_SECS) .. " active"))
  local t = st.total
  list[#list + 1] = { text = ("|cffffd100Since %s (level %d)|r  |cff888888(saved across logins; /wpath stats resettotal to restart)|r"):format(date("%m/%d", t.since), t.lvl0) }
  row("Active time played", S.Duration(t.active))
  row("XP gained", V.Short(t.xp))
  row("   from quests (" .. t.quests .. " turned in)", V.Short(t.questXP))
  row("   from kills / exploring", V.Short(t.killXP))
  list[#list + 1] = { text = "|cffffd100Your pace|r  |cff888888(" .. (WP.Pace.Mode() == "time" and "learned - steps ranked by your real times" or "still learning - steps ranked by XP + distance") .. ")|r" }
  row("Samples", WP.Pace.Progress())
  local spd = WP.Pace.Get("speed")
  if spd then row("Travel speed", ("%.1f yd/s"):format(spd)) end
  for _, k in ipairs({ "kill", "item", "object" }) do
    local r = WP.Pace.Get(k)
    if r then row("Time per " .. (k == "item" and "looted item" or k), ("%.0f s"):format(r)) end
  end
  row("Flight paths learned", tostring(WP.Travel.KnownCount()))
  row("Boat trips timed", tostring(WP.Boats.LearnedCount()))
  list[#list + 1] = { text = "|cffffd100Time spent per level|r  |cff888888(active time recorded by WarriorPath)|r" }
  local levels = {}
  for l in pairs(st.levelTime) do levels[#levels + 1] = l end
  table.sort(levels, function(a, b) return a > b end)
  for _, l in ipairs(levels) do row("Level " .. l, S.Duration(st.levelTime[l])) end
  return list
end

UI.BuildStats = buildStats -- for the tests

local function buildDone()
  local list = {}
  local h = WarriorPathCharDB.history or {}
  local total = 0
  for _, e in ipairs(h) do total = total + (e.xp or 0) end
  list[#list + 1] = { text = ("|cffffd100%d quests turned in|r  |cff888888(newest first)|r"):format(#h), right = WP.Value.Short(total) .. " xp" }
  for i = #h, 1, -1 do
    local e = h[i]
    if e.levelUp then
      list[#list + 1] = { text = ("|cffc79c6e--- reached level %d ---|r"):format(e.lvl), right = date("%m/%d %H:%M", e.t) }
    else
      list[#list + 1] = { text = ("|cff888888%d|r  %s"):format(e.lvl or 0, e.title or ("Quest " .. tostring(e.id))),
        right = (e.xp and e.xp > 0) and ("+" .. WP.Value.Short(e.xp)) or "" }
    end
  end
  return list
end

function UI.ShowTab(key)
  if not frame then return end
  activeTab = key
  offset = 0
  WP.SetOpt("showList", true)
  panel:Show()
  if key == "plan" and (WP.Plan.state == "idle") then WP.Plan.Build() end
  UI.Update()
end

---------------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------------
function UI.Scroll(delta)
  local visible = math.floor((panel:GetHeight() - TOP_PAD - 6) / ROW_H)
  offset = math.max(0, math.min(offset + delta, #items - visible))
  UI.Layout()
end

function UI.Layout()
  if not panel then return end
  local w = panel:GetWidth()
  title:SetWidth(w); sub:SetWidth(w)
  local visible = math.max(1, math.floor((panel:GetHeight() - TOP_PAD - 6) / ROW_H))
  if offset > math.max(0, #items - visible) then offset = math.max(0, #items - visible) end
  for i = 1, math.max(visible, #rows) do
    local b = (i <= visible) and getRow(i) or rows[i]
    local item = items[i + offset]
    if b then
      if i <= visible and item then
        b.item = item
        b.text:SetText(item.text or "")
        b.right:SetText(item.right or "")
        -- keep the left text clear of the right column, however wide it is
        local rw = (item.right and item.right ~= "" and b.right.GetStringWidth) and b.right:GetStringWidth() or 0
        b.text:SetPoint("RIGHT", -(math.max(70, (tonumber(rw) or 0) + 10)), 0)
        b.hl:SetShown(item.hl and true or false)
        b:Show()
      else
        b.item = nil
        b:Hide()
      end
    end
  end
  -- scroll indicator
  if #items > visible then
    local trackH = panel:GetHeight() - TOP_PAD - 8
    local barH = math.max(12, trackH * visible / #items)
    local y = (trackH - barH) * offset / (#items - visible)
    scrollBar:ClearAllPoints()
    scrollBar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -3, -TOP_PAD - y)
    scrollBar:SetHeight(barH)
    scrollBar:Show()
  else
    scrollBar:Hide()
  end
  for key, b in pairs(tabs) do
    if key == activeTab then b.bg:SetColorTexture(0.78, 0.61, 0.43, 0.45) else b.bg:SetColorTexture(0.2, 0.2, 0.2, 0.6) end
  end
end

function UI.Update()
  if not frame then return end
  local N, V = WP.Navigator, WP.Value
  local t = N.target and N.target.step
  if t then
    title:SetText(N.KIND[t.kind].tag .. "  " .. diffTitle(t) .. (N.locked == t.key and " |cff888888(locked)|r" or ""))
    local s = t.sub or ""
    if t.stopSummary then s = ("hub stop %d/%d - %s"):format(t.sweepStop, t.sweepStops, t.stopSummary) end
    if N.route and N.route.lines then s = table.concat(N.route.lines, "  ") end
    sub:SetText(s)
  else
    title:SetText("|cffc79c6eWarriorPath|r")
    sub:SetText(WP.QuestData.HasDB() and "Nothing nearby - check the Plan tab" or "Pick up a quest to get started (QuestieDB not found)")
  end

  -- header (wraps to the panel width; never cut off)
  local lvl = UnitLevel("player")
  local parts = { "|cffc79c6eLvl " .. lvl .. "|r" }
  local z = N.zoneRanking and N.zoneRanking[1]
  if z then parts[#parts + 1] = z.zone.name .. (z.locked and " |cff69ccf0(locked)|r" or "") end
  for _, r in ipairs(N.dungeonRanking or {}) do
    if #r.inLog + #r.available >= 2 then parts[#parts + 1] = "|cffa335ee" .. r.dungeon.name .. "|r" break end
  end
  local ls = N.logStats
  if ls then parts[#parts + 1] = ("|cff40ff40%d ready|r/%d"):format(ls.ready, ls.open) end
  if N.logFull then parts[#parts + 1] = "|cffff8040log full - see Drop|r" end
  parts[#parts + 1] = (N.mode == "time") and "|cff40ff40pace: yours|r" or "|cff888888pace: learning|r"
  header:SetText(table.concat(parts, "  |  "))

  if tabs.drop then tabs.drop.text:SetText(("Drop (%d)"):format(#(N.drops or {}))) end
  if activeTab == "next" then items = buildNext()
  elseif activeTab == "plan" then items = buildPlan()
  elseif activeTab == "skipped" then items = buildSkipped()
  elseif activeTab == "drop" then items = buildDrop()
  elseif activeTab == "stats" then items = buildStats()
  else items = buildDone() end
  UI.Layout()
end

---------------------------------------------------------------------------
-- Options window: every setting in one place (gear button on the panel, /wpath options,
-- or the game's Options > AddOns > WarriorPath)
---------------------------------------------------------------------------
local function rowsFromHeight(h) return math.floor(((h or 220) - 70) / 16 + 0.5) end

-- each entry: kind = "header" | "check" | "number" | "button"
UI.OPTIONS = {
  { kind = "header", label = "Panel" },
  { kind = "check", key = "shown", label = "Show the arrow and panel",
    tip = "Off hides WarriorPath. Open this window again with /wpath options or the game's Options > AddOns.",
    apply = function() UI.ApplyVisibility() end },
  { kind = "check", key = "showList", label = "Show the step list under the arrow", apply = function() UI.ApplyVisibility() end },
  { kind = "check", key = "locked", label = "Lock position", tip = "Stops the arrow and panel from being dragged." },
  { kind = "number", label = "Rows in the list", min = 3, max = 40, step = 1,
    get = function() return rowsFromHeight(WP.Opt("panelH")) end,
    set = function(n) WP.SetOpt("panelH", 70 + n * 16); UI.ApplyVisibility() end },
  { kind = "number", label = "Size", min = 0.5, max = 2, step = 0.1, fmt = "%.1f",
    get = function() return WP.Opt("scale") end,
    set = function(n) WP.SetOpt("scale", n); UI.ApplyVisibility() end },
  { kind = "button", label = "Reset position", run = function() WP.SetOpt("point", nil); UI.ApplyVisibility() end },

  { kind = "header", label = "Quests" },
  { kind = "check", key = "autoAccept", label = "Auto-accept quests", tip = "Hold Shift while talking to an NPC to pause it." },
  { kind = "check", key = "autoTurnIn", label = "Auto turn-in quests",
    tip = "Hold Shift while talking to an NPC to pause it. When a quest has a reward choice, WarriorPath leaves it to you." },

  { kind = "header", label = "Guide" },
  { kind = "check", key = "pins", label = "Numbered pins on the world map and minimap", apply = function() WP.Navigator.Refresh() end },
  { kind = "check", key = "waypoint", label = "Game waypoint on the current step",
    tip = "Sets the game's own map waypoint on the step the arrow points to. Never replaces one you placed.",
    apply = function() WP.Navigator.Refresh() end },
  { kind = "check", key = "sweep", label = "Do nearby pickups and turn-ins in one pass",
    tip = "When several are close together, the list does them in one walk instead of one by one.",
    apply = function() WP.Navigator.Refresh() end },

  { kind = "header", label = "Reset and troubleshooting" },
  { kind = "button", label = "Restore all skipped steps",
    run = function() wipe(WP.sessionSkip); WP.Navigator.ClearSavedSkips(); WP.Print("cleared skipped targets."); WP.RequestRefresh(0) end },
  { kind = "button", label = "Rescan available quests", run = function() WP.QuestData.Rescan(true) end },
  { kind = "button", label = "Restart saved stats", confirm = "Restart WarriorPath's saved stats total (time played, XP, quests since you started)? "
      .. "Your XP/hour history near your level is kept.",
    run = function() WP.Stats.ResetTotal(); WP.Print("saved stats total restarted.") end },
  { kind = "check", label = "Debug messages in chat",
    get = function() return WarriorPathDB.debug and true or false end,
    set = function(v) WarriorPathDB.debug = v or nil end },
}

-- read / change one option (used by the window and by the tests)
function UI.OptionValue(o)
  if o.get then return o.get() end
  if o.key then return WP.Opt(o.key) end
end
function UI.SetOption(o, value)
  if o.kind == "number" then
    value = math.max(o.min, math.min(o.max, math.floor(value / o.step + 0.5) * o.step))
  end
  if o.set then o.set(value) elseif o.key then WP.SetOpt(o.key, value) end
  if o.apply then o.apply() end
  return value
end
function UI.RunOption(o)
  if o.confirm and StaticPopup_Show then
    StaticPopupDialogs.WARRIORPATH_CONFIRM = StaticPopupDialogs.WARRIORPATH_CONFIRM or {
      button1 = YES or "Yes", button2 = NO or "No", timeout = 0, whileDead = true, hideOnEscape = true,
    }
    local d = StaticPopupDialogs.WARRIORPATH_CONFIRM
    d.text, d.OnAccept = o.confirm, function() o.run() end
    StaticPopup_Show("WARRIORPATH_CONFIRM")
  else
    o.run()
  end
end

local optFrame
local function buildOptions()
  local f = CreateFrame("Frame", "WarriorPathOptions", UIParent, "BackdropTemplate")
  f:SetFrameStrata("DIALOG")
  f:SetSize(360, 100)
  f:SetPoint("CENTER")
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  f:SetBackdropColor(0, 0, 0, 0.9)
  f:SetBackdropBorderColor(0.78, 0.61, 0.43, 0.8)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  tinsert(UISpecialFrames, "WarriorPathOptions") -- Escape closes it

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 10, -8)
  title:SetText("|cffc79c6eWarriorPath|r options  |cff888888v" .. tostring(WP.version) .. "|r")
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)

  local refreshers = {}
  local function tip(w, o)
    if not o.tip then return end
    w:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(o.label, 1, 0.82, 0)
      GameTooltip:AddLine(o.tip, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    w:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end

  local y = -30
  for _, o in ipairs(UI.OPTIONS) do
    if o.kind == "header" then
      y = y - 6
      local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      h:SetPoint("TOPLEFT", 10, y)
      h:SetText("|cffffd100" .. o.label .. "|r")
      y = y - 16
    elseif o.kind == "check" then
      local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
      cb:SetSize(22, 22)
      cb:SetPoint("TOPLEFT", 14, y + 2)
      local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
      fs:SetText(o.label)
      cb:SetScript("OnClick", function(self) UI.SetOption(o, self:GetChecked() and true or false) end)
      tip(cb, o)
      refreshers[#refreshers + 1] = function() cb:SetChecked(UI.OptionValue(o) and true or false) end
      y = y - 22
    elseif o.kind == "number" then
      local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      fs:SetPoint("TOPLEFT", 20, y - 4)
      fs:SetText(o.label)
      local val = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      val:SetPoint("TOPLEFT", 230, y - 4)
      val:SetWidth(40)
      local function show() val:SetText((o.fmt or "%d"):format(UI.OptionValue(o))) end
      local minus = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      minus:SetSize(24, 18)
      minus:SetPoint("TOPLEFT", 200, y - 1)
      minus:SetText("-")
      minus:SetScript("OnClick", function() UI.SetOption(o, UI.OptionValue(o) - o.step); show() end)
      local plus = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      plus:SetSize(24, 18)
      plus:SetPoint("TOPLEFT", 274, y - 1)
      plus:SetText("+")
      plus:SetScript("OnClick", function() UI.SetOption(o, UI.OptionValue(o) + o.step); show() end)
      refreshers[#refreshers + 1] = show
      y = y - 22
    elseif o.kind == "button" then
      local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      b:SetSize(200, 20)
      b:SetPoint("TOPLEFT", 18, y)
      b:SetText(o.label)
      b:SetScript("OnClick", function() UI.RunOption(o) end)
      tip(b, o)
      y = y - 24
    end
  end
  local foot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  foot:SetPoint("TOPLEFT", 10, y - 6)
  foot:SetPoint("RIGHT", -10, 0)
  foot:SetJustifyH("LEFT")
  foot:SetText("Zone: the Zone v button on the panel. Reports: /wpath help.")
  f:SetHeight(-y + 30)
  f:SetScript("OnShow", function() for _, r in ipairs(refreshers) do r() end end)
  f:Hide()
  return f
end

function UI.ToggleOptions()
  optFrame = optFrame or buildOptions()
  if optFrame:IsShown() then optFrame:Hide() else optFrame:Show() end
end

-- a page in the game's Options > AddOns that opens the window
WP.On("PLAYER_LOGIN", function()
  pcall(function()
    local page = CreateFrame("Frame")
    page.name = "WarriorPath"
    local t = page:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    t:SetPoint("TOPLEFT", 16, -16)
    t:SetText("WarriorPath")
    local b = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    b:SetSize(200, 24)
    b:SetPoint("TOPLEFT", 16, -48)
    b:SetText("Open WarriorPath options")
    b:SetScript("OnClick", function()
      if SettingsPanel and SettingsPanel:IsShown() then HideUIPanel(SettingsPanel) end
      if InterfaceOptionsFrame and InterfaceOptionsFrame:IsShown() then HideUIPanel(InterfaceOptionsFrame) end
      optFrame = optFrame or buildOptions()
      optFrame:Show()
    end)
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
      Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(page, "WarriorPath"))
    elseif InterfaceOptions_AddCategory then
      InterfaceOptions_AddCategory(page)
    end
  end)
end)
