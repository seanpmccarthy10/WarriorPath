-- Alliance zone section: Stonetalon Mountains.
-- Level range 13-32: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Hub: the Alliance flight master's name as in Classic; the addon matches it against the game's own
-- flight map and falls back to another Alliance flight path in the zone, or the best quest giver.
local _, WP = ...

WP.AddZone({
  area = 406, name = "Stonetalon Mountains", faction = "Alliance",
  min = 13, max = 32,
  hub = "Stonetalon Peak",
})
