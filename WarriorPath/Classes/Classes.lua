-- WarriorPath: class modules.
--
-- Works for every class out of the box: class quests come from QuestieDB's class requirements, and the
-- trainer reminder finds QuestieDB NPCs titled "<Class> Trainer". A file in Classes/ can add more for
-- one class (dungeon chain notes and so on); Warrior.lua is the first.
local _, WP = ...

WP.Classes = WP.Classes or {}

-- English class names, as used in QuestieDB's NPC titles ("Warrior Trainer")
local ENGLISH = {
  WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest",
  SHAMAN = "Shaman", MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid",
}

function WP.ClassToken()
  local _, token = UnitClass("player")
  return token
end

-- English name, for matching QuestieDB data
function WP.ClassEnglish()
  return ENGLISH[WP.ClassToken() or ""] or "?"
end

-- Your client's name for the class, for display
function WP.ClassDisplay()
  local name = UnitClass("player")
  return name or WP.ClassEnglish()
end

-- "|cffRRGGBB" from the game's own class colors
function WP.ClassColor()
  local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[WP.ClassToken() or ""]
  if c and c.colorStr then return "|c" .. c.colorStr end
  return "|cffffffff"
end

function WP.ClassModule()
  return WP.Classes[WP.ClassToken() or ""] or {}
end

function WP.TrainerTitle()
  return (WP.ClassModule().trainerTitle) or (WP.ClassEnglish() .. " Trainer")
end

-- Class-specific note for a dungeon (nil if your class has none)
function WP.ClassDungeonNote(dungeonName)
  local notes = WP.ClassModule().dungeonNotes
  return notes and notes[dungeonName]
end
