-- Alliance zone section: Stranglethorn Vale.
-- Level range 28-50: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Hub: the Alliance flight master's name as in Classic; the addon matches it against the game's own
-- flight map and falls back to another Alliance flight path in the zone, or the best quest giver.
local _, WP = ...

WP.AddZone({
  area = 33, name = "Stranglethorn Vale", faction = "Alliance",
  min = 28, max = 50,
  hub = "Booty Bay",
})
