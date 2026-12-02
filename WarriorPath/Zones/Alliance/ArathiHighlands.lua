-- Alliance zone section: Arathi Highlands.
-- Level range 28-44: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Hub: the Alliance flight master's name as in Classic; the addon matches it against the game's own
-- flight map and falls back to another Alliance flight path in the zone, or the best quest giver.
local _, WP = ...

WP.AddZone({
  area = 45, name = "Arathi Highlands", faction = "Alliance",
  min = 28, max = 44,
  hub = "Refuge Pointe",
})
