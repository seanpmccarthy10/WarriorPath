-- Alliance zone section: Redridge Mountains.
-- Level range 13-30: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Hub: the Alliance flight master's name as in Classic; the addon matches it against the game's own
-- flight map and falls back to another Alliance flight path in the zone, or the best quest giver.
local _, WP = ...

WP.AddZone({
  area = 44, name = "Redridge Mountains", faction = "Alliance",
  min = 13, max = 30,
  hub = "Lakeshire",
})
