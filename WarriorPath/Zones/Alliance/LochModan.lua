-- Alliance zone section: Loch Modan.
-- Level range 8-24: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Hub: the Alliance flight master's name as in Classic; the addon matches it against the game's own
-- flight map and falls back to another Alliance flight path in the zone, or the best quest giver.
local _, WP = ...

WP.AddZone({
  area = 38, name = "Loch Modan", faction = "Alliance",
  min = 8, max = 24,
  hub = "Thelsamar",
})
