-- minimal WoW API mock (only what loading + the cases below need)
WP = {}
MOCK = { level = 9, faction = "Alliance", class = { "Night Elf Warrior", "WARRIOR", 1 }, race = 4 }
local noop = function() end
local frameMT = { __index = function() return noop end }
function CreateFrame()
  local f = setmetatable({ scripts = {} }, frameMT)
  f.SetScript = function(self, k, fn) self.scripts[k] = fn end
  return f
end
function FIRE(event, ...) local fn = WP.eventFrame and WP.eventFrame.scripts.OnEvent if fn then fn(WP.eventFrame, event, ...) end end
HOOKS = {}
function hooksecurefunc(name, fn) HOOKS[name] = fn end
function TakeTaxiNode() end
MOCK.now = 0
C_Timer = { After = function(_, fn) fn() end, NewTicker = function() return { Cancel = noop } end, NewTimer = function() return { Cancel = noop } end }
C_Map = { GetMapInfo = function(m) return { mapType = 3, name = "map" .. m, parentMapID = 0 } end,
  GetBestMapForUnit = function() return MOCK.map end, GetPlayerMapPosition = noop, GetAreaInfo = noop, GetWorldPosFromMapPos = noop }
C_AddOns = { GetAddOnMetadata = function() return "test" end }
function UnitLevel() return MOCK.level end
function UnitClass() return MOCK.class[1], MOCK.class[2], MOCK.class[3] end
function UnitRace() return "Night Elf", "NightElf", MOCK.race end
function UnitFactionGroup() return MOCK.faction end
function UnitXPMax() return 6500 end
function UnitXP() return 0 end
function UnitGUID() return nil end
function GetTime() return MOCK.now end
date = date or os.date
time = time or function() return 1700000000 + math.floor(MOCK.now) end
function GetLocale() return "enUS" end
function strsplit(sep, s) local t = {} for p in (s .. sep):gmatch("(.-)" .. sep) do t[#t + 1] = p end return unpack(t) end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
RAID_CLASS_COLORS = { WARRIOR = { colorStr = "ffc69b6d" }, MAGE = { colorStr = "ff3fc7eb" } }
SlashCmdList = {}
DEFAULT_CHAT_FRAME = { AddMessage = noop }
UIParent = CreateFrame()
Enum = {}
bit = bit or { band = function(a, b) local r, p = 0, 1 while a > 0 and b > 0 do if a % 2 == 1 and b % 2 == 1 then r = r + p end a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2 end return r end }
WarriorPathDB, WarriorPathCharDB = {}, {}
local function lenient() return setmetatable({}, { __index = function() return function() return nil end end }) end
C_QuestLog = lenient()
C_TaxiMap = nil
C_Item = lenient()
function IsInGroup() return false end
